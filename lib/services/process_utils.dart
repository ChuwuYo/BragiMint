import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../constants.dart';

/// Callback type for starting a subprocess.
typedef ProcessStarter =
    Future<Process> Function(String executable, List<String> arguments);

/// Thrown when [runProcessWithTimeout] is aborted via `cancelFuture`.
class ProcessCancelledException implements Exception {
  const ProcessCancelledException();
}

/// Collected result from [runProcessWithTimeout].
class TimedProcessResult {
  const TimedProcessResult({
    required this.exitCode,
    required this.stdoutBytes,
    required this.stderrBytes,
  });

  final int exitCode;
  final List<int> stdoutBytes;
  final List<int> stderrBytes;
}

/// Terminates a subprocess with SIGTERM, escalating to SIGKILL if it does not
/// exit within [gracePeriod], and waits briefly for OS handle release.
///
/// Note: On Windows, Dart's `Process.kill` maps both [ProcessSignal.sigterm]
/// and [ProcessSignal.sigkill] to `TerminateProcess` (immediate termination
/// without a graceful shutdown period).
Future<void> terminateProcessCallbacks({
  required bool Function([ProcessSignal signal]) kill,
  required Future<int> exitCode,
  Duration gracePeriod = AppConstants.processKillGracePeriod,
}) async {
  try {
    kill(ProcessSignal.sigterm);
  } on Object {
    return;
  }
  try {
    await exitCode.timeout(gracePeriod);
    return;
  } on TimeoutException {
    // Escalate to SIGKILL below.
  } on Object {
    return;
  }
  try {
    kill(ProcessSignal.sigkill);
  } on Object {
    return;
  }
  try {
    await exitCode.timeout(gracePeriod);
  } on Object {
    // Best-effort wait; process may already be gone or unkillable.
  }
}

/// Convenience wrapper for terminating a [Process] with escalating signals.
Future<void> terminateProcess(
  Process process, {
  Duration gracePeriod = AppConstants.processKillGracePeriod,
}) => terminateProcessCallbacks(
  kill: process.kill,
  exitCode: process.exitCode,
  gracePeriod: gracePeriod,
);

/// Runs a subprocess under a single shared [timeout] covering both startup and
/// completion, draining or capturing stdio and terminating the process (even if
/// [startProcess] completes after timeout) on timeout or error.
Future<TimedProcessResult> runProcessWithTimeout(
  String executable,
  List<String> arguments, {
  required Duration timeout,
  Duration killGracePeriod = AppConstants.shortProcessKillGracePeriod,
  bool captureStdout = true,
  bool captureStderr = false,
  Future<void>? cancelFuture,
  ProcessStarter? startProcess,
}) async {
  final stopwatch = Stopwatch()..start();
  Process? process;
  Future<int>? exitCodeFuture;
  Future<List<int>>? stdoutFuture;
  Future<List<int>>? stderrFuture;
  void ignorePendingFutures() {
    exitCodeFuture?.ignore();
    stdoutFuture?.ignore();
    stderrFuture?.ignore();
  }

  var timedOut = false;
  var cancelled = false;
  try {
    final startFuture = (startProcess ?? Process.start)(executable, arguments);
    unawaited(
      startFuture.then((lateProcess) {
        if (timedOut || cancelled) {
          unawaited(
            terminateProcess(lateProcess, gracePeriod: killGracePeriod),
          );
        }
      }, onError: (Object _) {}),
    );
    final startAttempt = startFuture.timeout(timeout);
    if (cancelFuture == null) {
      process = await startAttempt;
    } else {
      startAttempt.ignore();
      final startRace = await Future.any<Object?>([
        startAttempt,
        cancelFuture.then((_) => const ProcessCancelledException()),
      ]);
      if (startRace is ProcessCancelledException) {
        cancelled = true;
        throw startRace;
      }
      process = startRace as Process;
    }
    try {
      process.stdin.close().ignore();
    } on Object {
      // Best-effort close so subprocesses never wait on stdin.
    }
    final remaining = timeout - stopwatch.elapsed;
    if (remaining <= Duration.zero) {
      throw TimeoutException('Process timed out', timeout);
    }
    exitCodeFuture = process.exitCode;
    stdoutFuture = captureStdout
        ? _collectProcessBytes(process.stdout)
        : process.stdout.drain<void>().then((_) => const <int>[]);
    stderrFuture = captureStderr
        ? _collectProcessBytes(process.stderr)
        : process.stderr.drain<void>().then((_) => const <int>[]);

    final waitFuture = Future.wait<Object?>([
      exitCodeFuture,
      stdoutFuture,
      stderrFuture,
    ]).timeout(remaining);
    final List<Object?> results;
    if (cancelFuture == null) {
      results = await waitFuture;
    } else {
      waitFuture.ignore();
      final waitRace = await Future.any<Object?>([
        waitFuture,
        cancelFuture.then((_) => const ProcessCancelledException()),
      ]);
      if (waitRace is ProcessCancelledException) {
        cancelled = true;
        throw waitRace;
      }
      results = waitRace as List<Object?>;
    }

    return TimedProcessResult(
      exitCode: results[0] as int,
      stdoutBytes: results[1] as List<int>,
      stderrBytes: results[2] as List<int>,
    );
  } on TimeoutException {
    timedOut = true;
    ignorePendingFutures();
    if (process != null) {
      await terminateProcess(process, gracePeriod: killGracePeriod);
    }
    rethrow;
  } on Object {
    ignorePendingFutures();
    if (process != null) {
      await terminateProcess(process, gracePeriod: killGracePeriod);
    }
    rethrow;
  }
}

Future<List<int>> _collectProcessBytes(Stream<List<int>> stream) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    builder.add(chunk);
  }
  return builder.takeBytes();
}
