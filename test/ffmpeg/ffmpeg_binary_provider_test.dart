import 'dart:async';
import 'dart:io';

import 'package:bragimint/constants.dart';
import 'package:bragimint/providers/audio_provider.dart';
import 'package:bragimint/providers/ffmpeg_binary_provider.dart';
import 'package:bragimint/providers/spectrogram_provider.dart';
import 'package:bragimint/providers/transcode_provider.dart';
import 'package:bragimint/services/ffmpeg_binary_service.dart';
import 'package:bragimint/services/ffmpeg_installer_service.dart';
import 'package:bragimint/services/http_download_support.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/process_fakes.dart';

FfmpegBinaryResolution _validatingResolve(
  String? customFfmpegPath,
  String? customFfprobePath,
) {
  if (customFfmpegPath == 'bad_ffmpeg') {
    return const FfmpegBinaryResolution.error(
      FfmpegBinaryErrorKind.customFfmpegInvalid,
      errorPath: 'bad_ffmpeg',
    );
  }
  return FfmpegBinaryResolution.found(
    FfmpegBinaryPaths(
      ffmpegPath: customFfmpegPath ?? 'auto_ffmpeg',
      ffprobePath: customFfprobePath ?? 'auto_ffprobe',
      ffmpegSource: customFfmpegPath != null
          ? FfmpegBinarySource.custom
          : FfmpegBinarySource.systemPath,
      ffprobeSource: customFfprobePath != null
          ? FfmpegBinarySource.custom
          : FfmpegBinarySource.systemPath,
    ),
  );
}

FakeBinaryService _validatingBinaryService({
  bool valid = true,
  ({String? ffmpegPath, String? ffprobePath}) folderMatch = (
    ffmpegPath: null,
    ffprobePath: null,
  ),
  List<String>? expectedTools,
}) => FakeBinaryService(
  resolveCallback: _validatingResolve,
  valid: valid,
  folderMatch: folderMatch,
  expectedTools: expectedTools,
);

class _FakeInstallerService extends FfmpegInstallerService {
  _FakeInstallerService({
    required this.onInstall,
    this.linuxCommand,
    this.onCopy,
    this.onCommittingCallback,
  });

  final Future<FfmpegBinaryPaths> Function(
    CancelToken? cancelToken,
    void Function(FfmpegInstallStage stage)? onStage,
    void Function(int received, int total)? onProgress,
  )
  onInstall;
  final String? linuxCommand;
  final Future<bool> Function(String text)? onCopy;
  final void Function(void Function()? onCommitting)? onCommittingCallback;

  @override
  bool get supportsOneClickInstall => true;

  @override
  String? resolveLinuxInstallCommand() => linuxCommand;

  @override
  Future<bool> copyTextToClipboard(String text) async =>
      onCopy != null ? onCopy!(text) : true;

  @override
  Future<FfmpegBinaryPaths> installWindowsBuild({
    CancelToken? cancelToken,
    bool preferChinaMirror = false,
    void Function(FfmpegInstallStage stage)? onStage,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    void Function()? onCommitting,
  }) {
    onCommittingCallback?.call(onCommitting);
    return onInstall(cancelToken, onStage, onProgress);
  }
}

class _SequencedBinaryService extends FfmpegBinaryService {
  _SequencedBinaryService(this._next);

  final Future<FfmpegBinaryResolution> Function() _next;

  @override
  Future<FfmpegBinaryResolution> resolveDetailed({
    String? customFfmpegPath,
    String? customFfprobePath,
    FfmpegSourceMode sourceMode = AppConstants.defaultFfmpegSourceMode,
    Future<Process> Function(String executable, List<String> arguments)?
    startProcess,
    Duration pathLookupTimeout = AppConstants.ffmpegPathLookupTimeout,
    bool validateExecutables = false,
    bool probeCapabilities = false,
    bool bypassValidationCache = false,
  }) => _next();
}

void main() {
  test('sets and resets custom paths and surfaces invalid error', () async {
    final provider = FfmpegBinaryProvider(
      binaryService: _validatingBinaryService(),
    );
    addTearDown(provider.dispose);

    await provider.refreshBinaryStatus();
    expect(provider.hasCustomBinaryPath, isFalse);
    expect(provider.binaryPaths?.ffmpegSource, FfmpegBinarySource.systemPath);

    await provider.setCustomBinaryPaths(ffmpegPath: 'custom_ffmpeg');
    expect(provider.hasCustomBinaryPath, isTrue);
    expect(provider.customFfmpegPath, 'custom_ffmpeg');
    expect(provider.binaryPaths?.ffmpegSource, FfmpegBinarySource.custom);

    await provider.setCustomBinaryPaths(ffmpegPath: 'bad_ffmpeg');
    expect(provider.binaryError, AppConstants.ffmpegCustomFfmpegInvalid);
    expect(provider.binaryErrorPath, 'bad_ffmpeg');
    expect(provider.binaryPaths, isNull);

    await provider.resetCustomBinaryPaths();
    expect(provider.hasCustomBinaryPath, isFalse);
    expect(provider.binaryError, isNull);
    expect(provider.binaryPaths?.ffmpegSource, FfmpegBinarySource.systemPath);
  });

  test('rejects invalid binary selected by picker', () async {
    final expectedTools = <String>[];
    final provider = FfmpegBinaryProvider(
      binaryService: _validatingBinaryService(
        valid: false,
        expectedTools: expectedTools,
      ),
      pickExecutableFile: () async => 'C:/not_ffmpeg.exe',
    );
    addTearDown(provider.dispose);

    final result = await provider.pickAndSetCustomFfmpeg();
    expect(result, CustomBinaryPickResult.invalidBinary);
    expect(provider.customFfmpegPath, isNull);
    expect(expectedTools, [AppConstants.ffmpegBaseName]);
  });

  test(
    'applies valid binaries found in chosen folder and rejects incomplete/empty',
    () async {
      final expectedTools = <String>[];
      final provider = FfmpegBinaryProvider(
        binaryService: _validatingBinaryService(
          folderMatch: (
            ffmpegPath: 'C:/ff/ffmpeg.exe',
            ffprobePath: 'C:/ff/ffprobe.exe',
          ),
          expectedTools: expectedTools,
        ),
        pickDirectory: () async => 'C:/ff',
      );
      addTearDown(provider.dispose);

      final result = await provider.pickAndSetCustomBinaryFolder();
      expect(result, CustomBinaryPickResult.applied);
      expect(provider.customFfmpegPath, 'C:/ff/ffmpeg.exe');
      expect(provider.customFfprobePath, 'C:/ff/ffprobe.exe');
      expect(expectedTools, [
        AppConstants.ffmpegBaseName,
        AppConstants.ffprobeBaseName,
      ]);

      final incomplete = FfmpegBinaryProvider(
        binaryService: _validatingBinaryService(
          folderMatch: (ffmpegPath: 'C:/ff/ffmpeg.exe', ffprobePath: null),
        ),
        pickDirectory: () async => 'C:/ff',
      );
      addTearDown(incomplete.dispose);
      expect(
        await incomplete.pickAndSetCustomBinaryFolder(),
        CustomBinaryPickResult.incompleteFolder,
      );

      final empty = FfmpegBinaryProvider(
        binaryService: _validatingBinaryService(
          folderMatch: (ffmpegPath: null, ffprobePath: null),
        ),
        pickDirectory: () async => 'C:/empty',
      );
      addTearDown(empty.dispose);
      expect(
        await empty.pickAndSetCustomBinaryFolder(),
        CustomBinaryPickResult.notFoundInFolder,
      );
    },
  );

  test('superseded refreshBinaryStatus awaits the latest refresh', () async {
    final first = Completer<FfmpegBinaryResolution>();
    final second = Completer<FfmpegBinaryResolution>();
    var call = 0;
    final provider = FfmpegBinaryProvider(
      binaryService: _SequencedBinaryService(() {
        call++;
        if (call == 1) {
          return Future.value(
            const FfmpegBinaryResolution.error(FfmpegBinaryErrorKind.missing),
          );
        }
        return call == 2 ? first.future : second.future;
      }),
    );
    addTearDown(provider.dispose);
    await Future<void>.delayed(Duration.zero);

    final firstRefresh = provider.refreshBinaryStatus();
    final secondRefresh = provider.refreshBinaryStatus();

    first.complete(
      const FfmpegBinaryResolution.error(FfmpegBinaryErrorKind.missing),
    );
    var firstFinished = false;
    unawaited(firstRefresh.then((_) => firstFinished = true));
    await Future<void>.delayed(Duration.zero);
    expect(firstFinished, isFalse);

    second.complete(
      const FfmpegBinaryResolution.found(
        FfmpegBinaryPaths(ffmpegPath: 'ffmpeg', ffprobePath: 'ffprobe'),
      ),
    );
    await Future.wait([firstRefresh, secondRefresh]);
    expect(firstFinished, isTrue);
    expect(provider.binaryPaths?.ffmpegPath, 'ffmpeg');
  });

  test(
    'setCustomBinaryPaths with null paths skips redundant refresh',
    () async {
      var resolveCalls = 0;
      final provider = FfmpegBinaryProvider(
        binaryService: _SequencedBinaryService(() {
          resolveCalls++;
          return Future.value(
            const FfmpegBinaryResolution.found(
              FfmpegBinaryPaths(ffmpegPath: 'ffmpeg', ffprobePath: 'ffprobe'),
            ),
          );
        }),
      );
      addTearDown(provider.dispose);
      await Future<void>.delayed(Duration.zero);
      expect(resolveCalls, 1);

      await provider.setCustomBinaryPaths(
        ffmpegPath: null,
        ffprobePath: null,
        validateExecutable: true,
      );
      expect(resolveCalls, 1);
    },
  );

  test(
    'one-click install guards busy tasks, tracks progress, clears custom paths, and supports cancel',
    () async {
      var busy = true;
      final gate = Completer<void>();
      CancelToken? capturedToken;
      String? copied;

      final installer = _FakeInstallerService(
        linuxCommand: 'sudo apt install ffmpeg',
        onCopy: (text) async {
          copied = text;
          return true;
        },
        onInstall: (token, onStage, onProgress) async {
          capturedToken = token;
          onStage?.call(FfmpegInstallStage.downloading);
          onProgress?.call(50, 100);
          await gate.future;
          if (token?.isCancelled == true) {
            throw const FfmpegInstallException(
              FfmpegInstallErrorKind.cancelled,
            );
          }
          onProgress?.call(100, 100);
          return const FfmpegBinaryPaths(
            ffmpegPath: 'installed_ffmpeg',
            ffprobePath: 'installed_ffprobe',
          );
        },
      );

      final provider = FfmpegBinaryProvider(
        binaryService: _validatingBinaryService(),
        installerService: installer,
        hasActiveTasks: () => busy,
        autoRefresh: false,
      );
      addTearDown(provider.dispose);

      expect(await provider.copyLinuxInstallCommand(), isTrue);
      expect(copied, 'sudo apt install ffmpeg');

      await provider.startOneClickInstall();
      expect(provider.installState, FfmpegInstallState.error);
      expect(provider.installErrorKind, FfmpegInstallErrorKind.busyTasks);

      busy = false;
      await provider.setCustomBinaryPaths(ffmpegPath: 'custom_ffmpeg');
      expect(provider.customFfmpegPath, 'custom_ffmpeg');

      final installFuture = provider.startOneClickInstall();
      expect(provider.isInstalling, isTrue);
      expect(provider.installProgress, 0.5);
      gate.complete();
      await installFuture;

      expect(provider.installState, FfmpegInstallState.installed);
      expect(provider.customFfmpegPath, isNull);
      expect(provider.resolvedFfmpegPath, 'auto_ffmpeg');
      expect(capturedToken, isNotNull);
    },
  );

  test(
    'shared provider fans out cleanly to Transcode, Spectrogram, and Audio',
    () async {
      final shared = FfmpegBinaryProvider(
        binaryService: _validatingBinaryService(),
      );
      addTearDown(shared.dispose);

      final transcode = TranscodeProvider(ffmpegProvider: shared);
      final spectrogram = SpectrogramProvider(ffmpegProvider: shared);
      final audio = AudioProvider(ffmpegPathResolver: shared.ensureFfmpegPath);
      addTearDown(transcode.dispose);
      addTearDown(spectrogram.dispose);
      addTearDown(audio.dispose);

      expect(await shared.ensureFfmpegPath(), 'auto_ffmpeg');
      expect(transcode.binaryPaths?.ffmpegPath, 'auto_ffmpeg');
      expect(spectrogram.binaryPaths?.ffmpegPath, 'auto_ffmpeg');
    },
  );

  test(
    'flags unexecutable persisted custom binary when validateExecutable is true',
    () async {
      final calls = <(bool validate, bool bypass)>[];
      final service = _RecordingValidatingBinaryService(
        onResolve:
            ({
              required String? customFfmpegPath,
              required String? customFfprobePath,
              required bool validateExecutables,
              required bool bypassValidationCache,
            }) async {
              calls.add((validateExecutables, bypassValidationCache));
              if (customFfmpegPath != null && validateExecutables) {
                return FfmpegBinaryResolution.error(
                  FfmpegBinaryErrorKind.customFfmpegInvalid,
                  errorPath: customFfmpegPath,
                );
              }
              return const FfmpegBinaryResolution.found(
                FfmpegBinaryPaths(
                  ffmpegPath: 'auto_ffmpeg',
                  ffprobePath: 'auto_ffprobe',
                ),
              );
            },
      );
      final provider = FfmpegBinaryProvider(
        binaryService: service,
        autoRefresh: false,
      );
      addTearDown(provider.dispose);

      await provider.setCustomBinaryPaths(
        ffmpegPath: 'custom_ffmpeg',
        validateExecutable: true,
      );
      expect(provider.binaryPaths, isNull);
      expect(provider.binaryError, AppConstants.ffmpegCustomFfmpegInvalid);
      expect(provider.binaryErrorPath, 'custom_ffmpeg');
      expect(calls.last, (true, true));
    },
  );

  test('sets custom ffprobe path via pickAndSetCustomFfprobe', () async {
    final expectedTools = <String>[];
    final provider = FfmpegBinaryProvider(
      binaryService: _validatingBinaryService(
        valid: true,
        expectedTools: expectedTools,
      ),
      pickExecutableFile: () async => 'C:/ff/ffprobe.exe',
    );
    addTearDown(provider.dispose);

    final picked = await provider.pickAndSetCustomFfprobe();
    expect(picked, CustomBinaryPickResult.applied);
    expect(provider.customFfprobePath, 'C:/ff/ffprobe.exe');
    expect(expectedTools, [AppConstants.ffprobeBaseName]);
  });

  test(
    'retains custom binary invalid state across ordinary refresh and recovers on explicit revalidation',
    () async {
      var isExecutableValid = false;
      var cachedValid = false;
      final service = _RecordingValidatingBinaryService(
        onResolve:
            ({
              required String? customFfmpegPath,
              required String? customFfprobePath,
              required bool validateExecutables,
              required bool bypassValidationCache,
            }) async {
              if (bypassValidationCache) {
                cachedValid = isExecutableValid;
              }
              if (customFfmpegPath != null && !cachedValid) {
                return FfmpegBinaryResolution.error(
                  FfmpegBinaryErrorKind.customFfmpegInvalid,
                  errorPath: customFfmpegPath,
                );
              }
              return FfmpegBinaryResolution.found(
                FfmpegBinaryPaths(
                  ffmpegPath: customFfmpegPath ?? 'ffmpeg',
                  ffprobePath: customFfprobePath ?? 'ffprobe',
                  ffmpegSource: customFfmpegPath != null
                      ? FfmpegBinarySource.custom
                      : FfmpegBinarySource.systemPath,
                  ffprobeSource: customFfprobePath != null
                      ? FfmpegBinarySource.custom
                      : FfmpegBinarySource.systemPath,
                ),
              );
            },
      );
      final provider = FfmpegBinaryProvider(
        binaryService: service,
        autoRefresh: false,
      );
      addTearDown(provider.dispose);

      await provider.setCustomBinaryPaths(
        ffmpegPath: 'C:/custom/ffmpeg.exe',
        validateExecutable: true,
      );
      expect(
        provider.binaryErrorKind,
        FfmpegBinaryErrorKind.customFfmpegInvalid,
      );
      expect(provider.binaryPaths, isNull);

      isExecutableValid = true;
      await provider.refreshBinaryStatus();
      expect(
        provider.binaryErrorKind,
        FfmpegBinaryErrorKind.customFfmpegInvalid,
      );
      expect(provider.binaryPaths, isNull);

      await provider.refreshBinaryStatus(validateCustom: true);
      expect(provider.binaryErrorKind, isNull);
      expect(provider.binaryPaths?.ffmpegPath, 'C:/custom/ffmpeg.exe');
    },
  );

  test(
    'ordinary refresh during in-flight custom validation still bypasses cache and enforces invalid result',
    () async {
      final firstGate = Completer<void>();
      final seenBypassFlags = <bool>[];
      var callCount = 0;
      final service = _RecordingValidatingBinaryService(
        onResolve:
            ({
              required String? customFfmpegPath,
              required String? customFfprobePath,
              required bool validateExecutables,
              required bool bypassValidationCache,
            }) async {
              callCount++;
              seenBypassFlags.add(bypassValidationCache);
              if (callCount == 1) {
                await firstGate.future;
              }
              if (customFfmpegPath != null && bypassValidationCache) {
                return FfmpegBinaryResolution.error(
                  FfmpegBinaryErrorKind.customFfmpegInvalid,
                  errorPath: customFfmpegPath,
                );
              }
              return FfmpegBinaryResolution.found(
                FfmpegBinaryPaths(
                  ffmpegPath: customFfmpegPath ?? 'ffmpeg',
                  ffprobePath: customFfprobePath ?? 'ffprobe',
                ),
              );
            },
      );
      final provider = FfmpegBinaryProvider(
        binaryService: service,
        autoRefresh: false,
      );
      addTearDown(provider.dispose);

      final setFuture = provider.setCustomBinaryPaths(
        ffmpegPath: 'C:/custom/ffmpeg.exe',
        validateExecutable: true,
      );
      await Future<void>.delayed(Duration.zero);
      final ordinaryRefresh = provider.refreshBinaryStatus();

      firstGate.complete();
      await Future.wait([setFuture, ordinaryRefresh]);

      expect(seenBypassFlags, [true, true]);
      expect(
        provider.binaryErrorKind,
        FfmpegBinaryErrorKind.customFfmpegInvalid,
      );
      expect(provider.binaryPaths, isNull);
    },
  );

  test('cancelInstall cancels active token and sets cancelled state', () async {
    final gate = Completer<void>();
    CancelToken? activeToken;
    final installer = _FakeInstallerService(
      onInstall: (token, onStage, onProgress) async {
        activeToken = token;
        onStage?.call(FfmpegInstallStage.downloading);
        await gate.future;
        if (token?.isCancelled == true) {
          throw const FfmpegInstallException(FfmpegInstallErrorKind.cancelled);
        }
        return const FfmpegBinaryPaths(
          ffmpegPath: 'installed_ffmpeg',
          ffprobePath: 'installed_ffprobe',
        );
      },
    );
    final provider = FfmpegBinaryProvider(
      binaryService: _validatingBinaryService(),
      installerService: installer,
      autoRefresh: false,
    );
    addTearDown(provider.dispose);

    final installFuture = provider.startOneClickInstall();
    expect(provider.isInstalling, isTrue);

    provider.cancelInstall();
    expect(activeToken?.isCancelled, isTrue);
    expect(provider.installState, FfmpegInstallState.cancelled);

    gate.complete();
    await installFuture;
    expect(provider.installState, FfmpegInstallState.cancelled);
    expect(provider.installErrorKind, isNull);
  });

  test(
    'openContainingFolder selects existing file, falls back to parent dir, and rejects missing',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'bragimint_open_containing_',
      );
      addTearDown(() => tempDir.delete(recursive: true));

      final existingFile = File('${tempDir.path}${Platform.pathSeparator}ff');
      await existingFile.writeAsBytes(const [1, 2, 3]);
      final missingInExistingDir =
          '${tempDir.path}${Platform.pathSeparator}missing_tool';
      final missingDirPath =
          '${tempDir.path}${Platform.pathSeparator}no_such_dir${Platform.pathSeparator}tool';

      final calls = <(String, bool)>[];
      const service = FfmpegBinaryService();

      expect(
        await service.openContainingFolder(
          existingFile.path,
          openInFileManager: (target, {selectFile = false}) async {
            calls.add((target, selectFile));
            return true;
          },
        ),
        isTrue,
      );
      expect(calls, [(existingFile.path, true)]);

      calls.clear();
      expect(
        await service.openContainingFolder(
          missingInExistingDir,
          openInFileManager: (target, {selectFile = false}) async {
            calls.add((target, selectFile));
            return true;
          },
        ),
        isTrue,
      );
      expect(calls, [(tempDir.path, false)]);

      calls.clear();
      expect(
        await service.openContainingFolder(
          '   ',
          openInFileManager: (target, {selectFile = false}) async {
            calls.add((target, selectFile));
            return true;
          },
        ),
        isFalse,
      );
      expect(
        await service.openContainingFolder(
          missingDirPath,
          openInFileManager: (target, {selectFile = false}) async {
            calls.add((target, selectFile));
            return true;
          },
        ),
        isFalse,
      );
      expect(calls, isEmpty);
    },
  );

  test(
    'openBinaryContainingFolder delegates normalized path and rejects blanks',
    () async {
      final openedPaths = <String>[];
      final provider = FfmpegBinaryProvider(
        binaryService: _RecordingOpenFolderBinaryService(
          onOpenContainingFolder: (path) async {
            openedPaths.add(path);
            return true;
          },
        ),
        autoRefresh: false,
      );
      addTearDown(provider.dispose);

      expect(await provider.openBinaryContainingFolder(null), isFalse);
      expect(await provider.openBinaryContainingFolder('   '), isFalse);
      expect(openedPaths, isEmpty);

      expect(
        await provider.openBinaryContainingFolder(
          r'  E:\ffmpeg\bin\ffmpeg.exe  ',
        ),
        isTrue,
      );
      expect(openedPaths, [r'E:\ffmpeg\bin\ffmpeg.exe']);
    },
  );

  test(
    'clearInstallFeedback resets terminal states, ignores active install, and custom path change clears stale feedback',
    () async {
      final gate = Completer<void>();
      var failWithError = false;
      final provider = FfmpegBinaryProvider(
        binaryService: _validatingBinaryService(),
        installerService: _FakeInstallerService(
          onInstall: (cancelToken, onStage, onProgress) async {
            onStage?.call(FfmpegInstallStage.downloading);
            await gate.future;
            if (cancelToken?.isCancelled ?? false) {
              throw const FfmpegInstallException(
                FfmpegInstallErrorKind.cancelled,
              );
            }
            if (failWithError) {
              throw const FfmpegInstallException(
                FfmpegInstallErrorKind.network,
              );
            }
            return const FfmpegBinaryPaths(
              ffmpegPath: 'bundled_ffmpeg',
              ffprobePath: 'bundled_ffprobe',
              ffmpegSource: FfmpegBinarySource.bundled,
              ffprobeSource: FfmpegBinarySource.bundled,
            );
          },
        ),
        autoRefresh: false,
      );
      addTearDown(provider.dispose);

      // Ignored while installing, clears cancelled afterwards.
      final cancelRun = provider.startOneClickInstall();
      expect(provider.isInstalling, isTrue);
      provider.clearInstallFeedback();
      expect(provider.isInstalling, isTrue);
      provider.cancelInstall();
      gate.complete();
      await cancelRun;
      expect(provider.installState, FfmpegInstallState.cancelled);

      provider.clearInstallFeedback();
      expect(provider.installState, FfmpegInstallState.idle);
      expect(provider.installErrorKind, isNull);

      // Clears installed state on setCustomBinaryPaths.
      failWithError = false;
      await provider.startOneClickInstall();
      expect(provider.installState, FfmpegInstallState.installed);

      await provider.setCustomBinaryPaths(ffmpegPath: 'custom_ffmpeg');
      expect(provider.installState, FfmpegInstallState.idle);

      // Clears error state explicitly.
      failWithError = true;
      await provider.startOneClickInstall();
      expect(provider.installState, FfmpegInstallState.error);
      expect(provider.installErrorKind, FfmpegInstallErrorKind.network);

      provider.clearInstallFeedback();
      expect(provider.installState, FfmpegInstallState.idle);
      expect(provider.installErrorKind, isNull);
    },
  );

  test(
    'FfmpegBinaryService.removeBundledBinaries deletes matching executables only',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'bragimint_remove_bundled_test_',
      );
      addTearDown(() => tempDir.delete(recursive: true));

      final ffmpegFile = File(
        '${tempDir.path}${Platform.pathSeparator}${FfmpegBinaryService.executableName(AppConstants.ffmpegBaseName)}',
      );
      final ffprobeFile = File(
        '${tempDir.path}${Platform.pathSeparator}${FfmpegBinaryService.executableName(AppConstants.ffprobeBaseName)}',
      );
      final unrelatedFile = File(
        '${tempDir.path}${Platform.pathSeparator}notes.txt',
      );
      await ffmpegFile.writeAsString('ffmpeg');
      await ffprobeFile.writeAsString('ffprobe');
      await unrelatedFile.writeAsString('keep');

      final service = FfmpegBinaryService(candidateDirectories: [tempDir.path]);
      expect(await service.removeBundledBinaries(), isTrue);
      expect(await ffmpegFile.exists(), isFalse);
      expect(await ffprobeFile.exists(), isFalse);
      expect(await unrelatedFile.exists(), isTrue);
      expect(await service.removeBundledBinaries(), isFalse);
    },
  );

  test(
    'removeBundledBinaries clears feedback, falls back to system PATH, and respects lock',
    () async {
      var hasActiveTasks = false;
      var bundledPresent = true;
      var removeCalls = 0;

      final provider = FfmpegBinaryProvider(
        hasActiveTasks: () => hasActiveTasks,
        binaryService: _RemoveBundledTestBinaryService(
          onResolve: () async => bundledPresent
              ? const FfmpegBinaryResolution.found(
                  FfmpegBinaryPaths(
                    ffmpegPath: 'bundled_ffmpeg',
                    ffprobePath: 'bundled_ffprobe',
                    ffmpegSource: FfmpegBinarySource.bundled,
                    ffprobeSource: FfmpegBinarySource.bundled,
                  ),
                )
              : const FfmpegBinaryResolution.found(
                  FfmpegBinaryPaths(
                    ffmpegPath: 'system_ffmpeg',
                    ffprobePath: 'system_ffprobe',
                    ffmpegSource: FfmpegBinarySource.systemPath,
                    ffprobeSource: FfmpegBinarySource.systemPath,
                  ),
                ),
          onRemoveBundledBinaries: () async {
            removeCalls++;
            bundledPresent = false;
            return true;
          },
        ),
        installerService: _FakeInstallerService(
          onInstall: (_, _, _) async => const FfmpegBinaryPaths(
            ffmpegPath: 'bundled_ffmpeg',
            ffprobePath: 'bundled_ffprobe',
            ffmpegSource: FfmpegBinarySource.bundled,
            ffprobeSource: FfmpegBinarySource.bundled,
          ),
        ),
        autoRefresh: false,
      );
      addTearDown(provider.dispose);

      await provider.refreshBinaryStatus();
      expect(provider.hasBundledBinary, isTrue);
      expect(provider.ffmpegStatus.source, FfmpegBinarySource.bundled);

      hasActiveTasks = true;
      expect(await provider.removeBundledBinaries(), isFalse);
      expect(removeCalls, 0);
      expect(provider.hasBundledBinary, isTrue);

      hasActiveTasks = false;
      await provider.startOneClickInstall();
      expect(provider.installState, FfmpegInstallState.installed);

      expect(await provider.removeBundledBinaries(), isTrue);
      expect(removeCalls, 1);
      expect(provider.installState, FfmpegInstallState.idle);
      expect(provider.hasBundledBinary, isFalse);
      expect(provider.ffmpegStatus.source, FfmpegBinarySource.systemPath);
      expect(provider.resolvedFfmpegPath, 'system_ffmpeg');
    },
  );

  test(
    'systemPath sourceMode skips bundled candidates while preserving hasBundledBinary',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'bragimint_source_mode_test_',
      );
      addTearDown(() => tempDir.delete(recursive: true));

      final ffmpegFile = File(
        '${tempDir.path}${Platform.pathSeparator}${FfmpegBinaryService.executableName(AppConstants.ffmpegBaseName)}',
      );
      final ffprobeFile = File(
        '${tempDir.path}${Platform.pathSeparator}${FfmpegBinaryService.executableName(AppConstants.ffprobeBaseName)}',
      );
      await ffmpegFile.writeAsString('ffmpeg');
      await ffprobeFile.writeAsString('ffprobe');

      final service = FfmpegBinaryService(candidateDirectories: [tempDir.path]);
      final autoResolution = await service.resolveDetailed(
        sourceMode: FfmpegSourceMode.auto,
        pathLookupTimeout: const Duration(milliseconds: 500),
      );
      expect(autoResolution.isFound, isTrue);
      expect(autoResolution.hasBundledBinaries, isTrue);
      expect(autoResolution.paths?.ffmpegSource, FfmpegBinarySource.bundled);

      final systemResolution = await service.resolveDetailed(
        sourceMode: FfmpegSourceMode.systemPath,
        startProcess: (executable, arguments) async => FakeProcess(exitCode: 1),
      );
      expect(systemResolution.isFound, isFalse);
      expect(systemResolution.hasBundledBinaries, isTrue);

      final recordedModes = <FfmpegSourceMode>[];
      final provider = FfmpegBinaryProvider(
        binaryService: _RecordingSourceModeBinaryService(
          onResolve: (sourceMode) async {
            recordedModes.add(sourceMode);
            return const FfmpegBinaryResolution.found(
              FfmpegBinaryPaths(
                ffmpegPath: 'system_ffmpeg',
                ffprobePath: 'system_ffprobe',
                ffmpegSource: FfmpegBinarySource.systemPath,
                ffprobeSource: FfmpegBinarySource.systemPath,
              ),
              hasBundledBinaries: true,
            );
          },
        ),
        autoRefresh: false,
      );
      addTearDown(provider.dispose);

      await provider.setCustomBinaryPaths(ffmpegPath: 'custom_ffmpeg');
      expect(provider.hasCustomBinaryPath, isTrue);

      await provider.setSourceMode(FfmpegSourceMode.systemPath);
      expect(provider.hasCustomBinaryPath, isFalse);
      expect(provider.sourceMode, FfmpegSourceMode.systemPath);
      expect(provider.hasBundledBinary, isTrue);
      expect(recordedModes.last, FfmpegSourceMode.systemPath);

      await provider.resetCustomBinaryPaths();
      expect(provider.sourceMode, FfmpegSourceMode.auto);
    },
  );

  test(
    'hasBundledBinaries and removeBundledBinaries ignore directories with binary names',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'bragimint_dir_guard_test_',
      );
      addTearDown(() => tempDir.delete(recursive: true));

      final ffmpegDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}${FfmpegBinaryService.executableName(AppConstants.ffmpegBaseName)}',
      )..createSync();
      final service = FfmpegBinaryService(candidateDirectories: [tempDir.path]);
      expect(await service.hasBundledBinaries(), isFalse);
      expect(await service.removeBundledBinaries(), isFalse);
      expect(ffmpegDir.existsSync(), isTrue);
    },
  );

  test(
    'removeBundledBinaries locks startOneClickInstall and cancelled install stays locked until settled',
    () async {
      final removeGate = Completer<void>();
      final installGate = Completer<void>();
      var installCalls = 0;

      final provider = FfmpegBinaryProvider(
        binaryService: _RemoveBundledTestBinaryService(
          onResolve: () async => const FfmpegBinaryResolution.found(
            FfmpegBinaryPaths(
              ffmpegPath: 'system_ffmpeg',
              ffprobePath: 'system_ffprobe',
              ffmpegSource: FfmpegBinarySource.systemPath,
              ffprobeSource: FfmpegBinarySource.systemPath,
            ),
            hasBundledBinaries: true,
          ),
          onRemoveBundledBinaries: () async {
            await removeGate.future;
            return true;
          },
        ),
        installerService: _FakeInstallerService(
          onInstall: (cancelToken, onStage, onProgress) async {
            installCalls++;
            onStage?.call(FfmpegInstallStage.downloading);
            await installGate.future;
            if (cancelToken?.isCancelled == true) {
              throw const FfmpegInstallException(
                FfmpegInstallErrorKind.cancelled,
              );
            }
            return const FfmpegBinaryPaths(
              ffmpegPath: 'bundled_ffmpeg',
              ffprobePath: 'bundled_ffprobe',
              ffmpegSource: FfmpegBinarySource.bundled,
              ffprobeSource: FfmpegBinarySource.bundled,
            );
          },
        ),
        autoRefresh: false,
      );
      addTearDown(provider.dispose);

      await provider.setSourceMode(FfmpegSourceMode.systemPath);
      final removeFuture = provider.removeBundledBinaries();
      expect(provider.isLocked, isTrue);
      await provider.startOneClickInstall();
      expect(installCalls, 0);
      removeGate.complete();
      expect(await removeFuture, isTrue);

      final installFuture = provider.startOneClickInstall();
      expect(provider.isLocked, isTrue);
      expect(provider.cancelInstall(), isTrue);
      expect(provider.cancelInstall(), isFalse);
      expect(provider.isLocked, isTrue);
      installGate.complete();
      await installFuture;
      expect(provider.isLocked, isFalse);
      expect(provider.installState, FfmpegInstallState.cancelled);
      expect(provider.sourceMode, FfmpegSourceMode.systemPath);
    },
  );

  test(
    'ensureFfmpegPath awaits in-flight refresh even after hasResolvedOnce',
    () async {
      final refreshGate = Completer<void>();
      var callCount = 0;
      final provider = FfmpegBinaryProvider(
        binaryService: _SequencedBinaryService(() async {
          callCount++;
          if (callCount == 2) {
            await refreshGate.future;
            return const FfmpegBinaryResolution.found(
              FfmpegBinaryPaths(
                ffmpegPath: 'system_ffmpeg',
                ffprobePath: 'system_ffprobe',
                ffmpegSource: FfmpegBinarySource.systemPath,
                ffprobeSource: FfmpegBinarySource.systemPath,
              ),
            );
          }
          return const FfmpegBinaryResolution.found(
            FfmpegBinaryPaths(
              ffmpegPath: 'bundled_ffmpeg',
              ffprobePath: 'bundled_ffprobe',
              ffmpegSource: FfmpegBinarySource.bundled,
              ffprobeSource: FfmpegBinarySource.bundled,
            ),
          );
        }),
        autoRefresh: false,
      );
      addTearDown(provider.dispose);

      await provider.refreshBinaryStatus();
      expect(provider.hasResolvedOnce, isTrue);
      expect(provider.resolvedFfmpegPath, 'bundled_ffmpeg');

      final modeSwitch = provider.setSourceMode(FfmpegSourceMode.systemPath);
      final ensureFuture = provider.ensureFfmpegPath();
      refreshGate.complete();
      await modeSwitch;
      expect(await ensureFuture, 'system_ffmpeg');
    },
  );

  test(
    'rejects cancel once commit starts, reconciles committed installs, and tracks external busy transitions',
    () async {
      final commitGate = Completer<void>();
      var resolveCount = 0;
      var externalBusy = false;

      final installer = _FakeInstallerService(
        onCommittingCallback: (onCommitting) => onCommitting?.call(),
        onInstall: (token, onStage, onProgress) async {
          onStage?.call(FfmpegInstallStage.validating);
          await commitGate.future;
          return const FfmpegBinaryPaths(
            ffmpegPath: 'installed_ffmpeg',
            ffprobePath: 'installed_ffprobe',
            ffmpegSource: FfmpegBinarySource.bundled,
            ffprobeSource: FfmpegBinarySource.bundled,
          );
        },
      );
      final provider = FfmpegBinaryProvider(
        binaryService: _SequencedBinaryService(() async {
          resolveCount++;
          return const FfmpegBinaryResolution.found(
            FfmpegBinaryPaths(
              ffmpegPath: 'installed_ffmpeg',
              ffprobePath: 'installed_ffprobe',
              ffmpegSource: FfmpegBinarySource.bundled,
              ffprobeSource: FfmpegBinarySource.bundled,
            ),
          );
        }),
        installerService: installer,
        hasActiveTasks: () => externalBusy,
        autoRefresh: false,
      );
      addTearDown(provider.dispose);

      var notifications = 0;
      provider.addListener(() => notifications++);

      externalBusy = true;
      provider.notifyExternalTasksChanged();
      expect(provider.isLocked, isTrue);
      expect(notifications, 1);

      provider.notifyExternalTasksChanged();
      expect(notifications, 1);

      externalBusy = false;
      provider.notifyExternalTasksChanged();
      expect(provider.isLocked, isFalse);
      expect(notifications, 2);

      final installFuture = provider.startOneClickInstall();
      await Future<void>.delayed(Duration.zero);
      expect(provider.hasActiveBinaryOperation, isTrue);
      expect(provider.cancelInstall(), isFalse);

      final ensureFuture = provider.ensureFfmpegPath();
      commitGate.complete();
      await installFuture;

      expect(provider.installState, FfmpegInstallState.installed);
      expect(provider.hasActiveBinaryOperation, isFalse);
      expect(resolveCount, 1);
      expect(await ensureFuture, 'installed_ffmpeg');
    },
  );
}

class _RecordingSourceModeBinaryService extends FfmpegBinaryService {
  _RecordingSourceModeBinaryService({required this.onResolve});

  final Future<FfmpegBinaryResolution> Function(FfmpegSourceMode sourceMode)
  onResolve;

  @override
  Future<FfmpegBinaryResolution> resolveDetailed({
    String? customFfmpegPath,
    String? customFfprobePath,
    FfmpegSourceMode sourceMode = AppConstants.defaultFfmpegSourceMode,
    Future<Process> Function(String executable, List<String> arguments)?
    startProcess,
    Duration pathLookupTimeout = AppConstants.ffmpegPathLookupTimeout,
    bool validateExecutables = false,
    bool probeCapabilities = false,
    bool bypassValidationCache = false,
  }) => onResolve(sourceMode);
}

class _RemoveBundledTestBinaryService extends FfmpegBinaryService {
  _RemoveBundledTestBinaryService({
    required this.onResolve,
    required this.onRemoveBundledBinaries,
  });

  final Future<FfmpegBinaryResolution> Function() onResolve;
  final Future<bool> Function() onRemoveBundledBinaries;

  @override
  Future<FfmpegBinaryResolution> resolveDetailed({
    String? customFfmpegPath,
    String? customFfprobePath,
    FfmpegSourceMode sourceMode = AppConstants.defaultFfmpegSourceMode,
    Future<Process> Function(String executable, List<String> arguments)?
    startProcess,
    Duration pathLookupTimeout = AppConstants.ffmpegPathLookupTimeout,
    bool validateExecutables = false,
    bool probeCapabilities = false,
    bool bypassValidationCache = false,
  }) => onResolve();

  @override
  Future<bool> removeBundledBinaries() => onRemoveBundledBinaries();
}

class _RecordingOpenFolderBinaryService extends FfmpegBinaryService {
  _RecordingOpenFolderBinaryService({required this.onOpenContainingFolder});

  final Future<bool> Function(String path) onOpenContainingFolder;

  @override
  Future<bool> openContainingFolder(
    String binaryPath, {
    Future<bool> Function(String targetPath, {bool selectFile})?
    openInFileManager,
  }) => onOpenContainingFolder(binaryPath);
}

class _RecordingValidatingBinaryService extends FfmpegBinaryService {
  _RecordingValidatingBinaryService({required this.onResolve});

  final Future<FfmpegBinaryResolution> Function({
    required String? customFfmpegPath,
    required String? customFfprobePath,
    required bool validateExecutables,
    required bool bypassValidationCache,
  })
  onResolve;

  @override
  Future<FfmpegBinaryResolution> resolveDetailed({
    String? customFfmpegPath,
    String? customFfprobePath,
    FfmpegSourceMode sourceMode = AppConstants.defaultFfmpegSourceMode,
    Future<Process> Function(String executable, List<String> arguments)?
    startProcess,
    Duration pathLookupTimeout = AppConstants.ffmpegPathLookupTimeout,
    bool validateExecutables = false,
    bool probeCapabilities = false,
    bool bypassValidationCache = false,
  }) => onResolve(
    customFfmpegPath: customFfmpegPath,
    customFfprobePath: customFfprobePath,
    validateExecutables: validateExecutables,
    bypassValidationCache: bypassValidationCache,
  );
}
