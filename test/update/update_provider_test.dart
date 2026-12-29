import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bragimint/constants.dart';
import 'package:bragimint/models/app_update_info.dart';
import 'package:bragimint/providers/update_provider.dart';
import 'package:bragimint/services/update_service.dart';

class _FakeLauncher extends UpdatePlatformLauncher {
  final List<String> events = [];
  bool exited = false;
  bool launchInstallerResult = true;
  bool launchExecutableResult = true;
  bool copyResult = true;
  String? launchedInstaller;
  String? launchedExecutable;
  String? revealedPath;
  String? copiedText;
  Uri? openedUrl;
  Completer<bool>? pendingLaunchExecutable;

  @override
  Future<bool> launchWindowsInstaller(String installerPath) async {
    launchedInstaller = installerPath;
    events.add('launchInstaller');
    return launchInstallerResult;
  }

  @override
  Future<bool> launchExecutable(String executablePath) async {
    launchedExecutable = executablePath;
    events.add('launchExecutable');
    if (pendingLaunchExecutable != null) {
      return pendingLaunchExecutable!.future;
    }
    return launchExecutableResult;
  }

  @override
  Future<bool> revealFile(String filePath) async {
    revealedPath = filePath;
    return true;
  }

  @override
  Future<bool> copyToClipboard(String text) async {
    copiedText = text;
    return copyResult;
  }

  @override
  Future<bool> openUrl(Uri uri) async {
    openedUrl = uri;
    return true;
  }

  @override
  void exitApp() {
    exited = true;
    events.add('exitApp');
  }
}

class _FakeUpdateService extends UpdateService {
  _FakeUpdateService({
    required this.channel,
    required this.launcherFake,
    this.releaseToReturn,
    this.appImagePath,
    this.appImageDirWritable = true,
  }) : super(launcher: launcherFake, channelOverride: channel);

  final InstallChannel channel;
  final _FakeLauncher launcherFake;
  AppUpdateRelease? releaseToReturn;
  UpdateException? errorToThrow;
  String? appImagePath;
  bool appImageDirWritable;
  bool destinationWritableAtDownload = true;
  Completer<String>? pendingDownload;
  Completer<AppUpdateRelease>? pendingFetch;
  bool cancelBeforeReturn = false;
  int fetchCount = 0;
  int downloadCount = 0;
  String? downloadedPathOverride;
  bool appliedAppImage = false;
  bool? lastRequireSha256;
  String? lastTargetFileName;

  @override
  String? currentAppImagePath({Map<String, String>? environment}) =>
      appImagePath;

  @override
  Future<bool> isDirectoryWritable(String dirPath) async => appImageDirWritable;

  @override
  Future<AppUpdateRelease> fetchLatestRelease() async {
    fetchCount++;
    if (pendingFetch != null) return await pendingFetch!.future;
    if (errorToThrow != null) throw errorToThrow!;
    return releaseToReturn!;
  }

  @override
  Future<DownloadDestination> resolveDownloadDirectory({
    required InstallChannel channel,
    String? appImagePath,
  }) async => (
    directory: Directory.systemTemp,
    canDirectApplyAppImage:
        channel == InstallChannel.linuxAppImage &&
        appImagePath != null &&
        destinationWritableAtDownload,
  );

  @override
  Future<String> downloadAsset(
    UpdateAsset asset, {
    required Directory targetDirectory,
    required bool requireSha256,
    String? targetFileName,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    void Function()? onVerifying,
    UpdateCancelToken? cancelToken,
  }) async {
    downloadCount++;
    lastRequireSha256 = requireSha256;
    lastTargetFileName = targetFileName;
    if (downloadedPathOverride != null) {
      onProgress?.call(asset.size, asset.size);
      onVerifying?.call();
      return downloadedPathOverride!;
    }
    if (cancelBeforeReturn) {
      cancelToken?.cancel();
      return '/tmp/${targetFileName ?? asset.name}';
    }
    if (pendingDownload != null) {
      final detach = cancelToken?.onCancel(() {
        if (!pendingDownload!.isCompleted) {
          pendingDownload!.completeError(
            const UpdateException(UpdateErrorKind.cancelled),
          );
        }
      });
      try {
        return await pendingDownload!.future;
      } finally {
        detach?.call();
      }
    }
    onProgress?.call(asset.size ~/ 2, asset.size);
    onVerifying?.call();
    return '/tmp/${targetFileName ?? asset.name}';
  }

  @override
  Future<void> applyAppImageUpdate({
    required String downloadedPath,
    required String appImagePath,
    Future<ProcessResult> Function(String executable, List<String> arguments)?
    runProcess,
  }) async {
    appliedAppImage = true;
  }
}

AppUpdateRelease _makeRelease(String version) {
  final sha = 'b' * 64;
  return AppUpdateRelease(
    version: AppVersion.tryParse(version)!,
    body: '## Highlights\n- Faster updates',
    htmlUrl: Uri.parse(
      'https://github.com/ChuwuYo/BragiMint/releases/tag/v$version',
    ),
    assets: [
      UpdateAsset(
        name: 'BragiMint-windows-x64-$version-setup.exe',
        downloadUrl: Uri.parse(
          'https://github.com/ChuwuYo/BragiMint/releases/download/v$version/setup.exe',
        ),
        size: 1000,
        sha256: sha,
      ),
      UpdateAsset(
        name: 'BragiMint-linux-x64-$version.AppImage',
        downloadUrl: Uri.parse(
          'https://github.com/ChuwuYo/BragiMint/releases/download/v$version/app.AppImage',
        ),
        size: 2000,
        sha256: sha,
      ),
      UpdateAsset(
        name: 'BragiMint-linux-x64-$version.deb',
        downloadUrl: Uri.parse(
          'https://github.com/ChuwuYo/BragiMint/releases/download/v$version/app.deb',
        ),
        size: 3000,
        sha256: sha,
      ),
    ],
  );
}

void main() {
  test(
    'throttles automatic checks to 24h including failures and stays silent',
    () async {
      final now = DateTime.utc(2026, 12, 28, 12);
      final launcher = _FakeLauncher();
      final service = _FakeUpdateService(
        channel: InstallChannel.windowsInstaller,
        launcherFake: launcher,
        releaseToReturn: _makeRelease('0.4.0'),
      );
      final provider = UpdateProvider(
        service: service,
        currentVersion: '0.3.3',
        clock: () => now,
      );

      provider.setAutoCheckUpdates(false);
      await provider.maybeAutoCheckOnStartup();
      expect(service.fetchCount, 0);

      provider.setAutoCheckUpdates(true);
      provider.setLastUpdateCheckAt(
        now.subtract(const Duration(hours: 2)).toIso8601String(),
      );
      await provider.maybeAutoCheckOnStartup();
      expect(service.fetchCount, 0);

      final staleTimestamp = now
          .subtract(const Duration(hours: 25))
          .toIso8601String();
      provider.setLastUpdateCheckAt(staleTimestamp);
      service.errorToThrow = const UpdateException(UpdateErrorKind.network);
      await provider.maybeAutoCheckOnStartup();
      expect(service.fetchCount, 1);
      expect(provider.status, UpdateCheckStatus.idle);
      expect(provider.errorKind, isNull);
      expect(provider.lastUpdateCheckAt, staleTimestamp);

      // Transient failures allow the next startup check to retry.
      service.errorToThrow = const UpdateException(UpdateErrorKind.rateLimited);
      await provider.maybeAutoCheckOnStartup();
      expect(service.fetchCount, 2);
      expect(provider.lastUpdateCheckAt, now.toIso8601String());

      // Rate-limited failures back off for the full interval.
      service.errorToThrow = const UpdateException(UpdateErrorKind.network);
      await provider.maybeAutoCheckOnStartup();
      expect(service.fetchCount, 2);

      // A timestamp in the future (clock moved backward) does not lock checks.
      provider.setLastUpdateCheckAt(
        now.add(const Duration(hours: 2)).toIso8601String(),
      );
      await provider.maybeAutoCheckOnStartup();
      expect(service.fetchCount, 3);

      await provider.checkForUpdates(manual: true);
      expect(provider.status, UpdateCheckStatus.error);
      expect(provider.errorKind, UpdateErrorKind.network);
    },
  );

  test(
    'windows installer flushes before launch and handles flush/launch failure',
    () async {
      final launcher = _FakeLauncher();
      var flushResult = false;
      final service = _FakeUpdateService(
        channel: InstallChannel.windowsInstaller,
        launcherFake: launcher,
        releaseToReturn: _makeRelease('0.4.0'),
      );
      final provider = UpdateProvider(
        service: service,
        currentVersion: '0.3.3',
        beforeExit: () async {
          launcher.events.add('flush');
          return flushResult;
        },
      );

      await provider.checkForUpdates(manual: true);
      expect(provider.hasUnseenUpdate, isTrue);
      expect(provider.supportsDirectApply, isTrue);
      expect(provider.availableReleaseNotes, contains('Faster updates'));

      await provider.startDownloadAndApply();
      expect(provider.actionState, UpdateActionState.error);
      expect(provider.errorKind, UpdateErrorKind.fileSystem);
      expect(launcher.launchedInstaller, isNull);
      expect(launcher.exited, isFalse);

      flushResult = true;
      launcher.launchInstallerResult = false;
      await provider.startDownloadAndApply();
      expect(provider.actionState, UpdateActionState.error);
      expect(provider.errorKind, UpdateErrorKind.launchFailed);
      expect(launcher.exited, isFalse);

      launcher.events.clear();
      launcher.launchInstallerResult = true;
      await provider.startDownloadAndApply();
      expect(service.lastRequireSha256, isTrue);
      expect(launcher.events, ['flush', 'launchInstaller', 'exitApp']);
      expect(launcher.exited, isTrue);
    },
  );

  test(
    'blocks checkForUpdates while downloading and honours late cancellation',
    () async {
      final launcher = _FakeLauncher();
      final service = _FakeUpdateService(
        channel: InstallChannel.windowsInstaller,
        launcherFake: launcher,
        releaseToReturn: _makeRelease('0.4.0'),
      )..pendingDownload = Completer<String>();
      final provider = UpdateProvider(
        service: service,
        currentVersion: '0.3.3',
      );

      await provider.checkForUpdates(manual: true);
      final initialFetchCount = service.fetchCount;

      final downloadFuture = provider.startDownloadAndApply();
      await Future<void>.delayed(Duration.zero);
      expect(provider.isActionBusy, isTrue);

      await provider.checkForUpdates(manual: true);
      expect(service.fetchCount, initialFetchCount);
      expect(provider.actionState, UpdateActionState.downloading);

      provider.cancelDownload();
      await downloadFuture;
      expect(provider.actionState, UpdateActionState.cancelled);

      // Even if downloadAsset returns after cancellation, installer must not launch.
      service.pendingDownload = null;
      service.cancelBeforeReturn = true;
      await provider.startDownloadAndApply();
      expect(provider.actionState, UpdateActionState.cancelled);
      expect(launcher.launchedInstaller, isNull);
      expect(launcher.exited, isFalse);
    },
  );

  test(
    'linux AppImage preserves readyToRestart across re-check, guards relaunch, and flushes first',
    () async {
      final launcher = _FakeLauncher();
      final service = _FakeUpdateService(
        channel: InstallChannel.linuxAppImage,
        launcherFake: launcher,
        releaseToReturn: _makeRelease('0.4.0'),
        appImagePath: '/home/u/Apps/BragiMint.AppImage',
        appImageDirWritable: true,
      );
      final provider = UpdateProvider(
        service: service,
        currentVersion: '0.3.3',
        beforeExit: () async {
          launcher.events.add('flush');
          return true;
        },
      );

      await provider.checkForUpdates(manual: true);
      expect(provider.canAutoApplyAppImage, isTrue);

      // Simulate directory becoming read-only between check and download.
      service.destinationWritableAtDownload = false;
      await provider.startDownloadAndApply();
      expect(service.appliedAppImage, isFalse);
      expect(provider.canAutoApplyAppImage, isFalse);
      expect(provider.actionState, UpdateActionState.downloaded);

      // Writable path enforces SHA-256 and uses a separate staging filename.
      service.destinationWritableAtDownload = true;
      await provider.checkForUpdates(manual: true);
      await provider.startDownloadAndApply();
      expect(service.lastRequireSha256, isTrue);
      expect(
        service.lastTargetFileName,
        'BragiMint-linux-x64-0.4.0.AppImage.download',
      );
      expect(service.appliedAppImage, isTrue);
      expect(provider.actionState, UpdateActionState.readyToRestart);

      // Re-checking even when a newer release appears keeps readyToRestart on 0.4.0.
      service.releaseToReturn = _makeRelease('0.5.0');
      await provider.checkForUpdates(manual: true);
      expect(provider.actionState, UpdateActionState.readyToRestart);
      expect(provider.availableRelease?.version.normalized, '0.4.0');

      // Launch failure retains readyToRestart so user can retry.
      launcher.launchExecutableResult = false;
      expect(await provider.relaunchAppImage(), isFalse);
      expect(provider.actionState, UpdateActionState.readyToRestart);
      expect(provider.errorKind, UpdateErrorKind.launchFailed);
      expect(launcher.exited, isFalse);

      // Concurrent relaunch clicks only start one executable.
      launcher.events.clear();
      launcher.pendingLaunchExecutable = Completer<bool>();
      final first = provider.relaunchAppImage();
      final second = provider.relaunchAppImage();
      await Future<void>.delayed(Duration.zero);
      expect(provider.isRestarting, isTrue);
      expect(await second, isFalse);
      launcher.pendingLaunchExecutable!.complete(true);
      expect(await first, isTrue);
      expect(launcher.events, ['flush', 'launchExecutable', 'exitApp']);
      expect(launcher.launchedExecutable, '/home/u/Apps/BragiMint.AppImage');
    },
  );

  test(
    'linux deb finishes in downloaded state with copyable apt command',
    () async {
      final launcher = _FakeLauncher();
      final service = _FakeUpdateService(
        channel: InstallChannel.linuxDeb,
        launcherFake: launcher,
        releaseToReturn: _makeRelease('0.4.0'),
      );
      final provider = UpdateProvider(
        service: service,
        currentVersion: '0.3.3',
      );

      await provider.checkForUpdates(manual: true);
      expect(provider.supportsDirectApply, isFalse);
      await provider.startDownloadAndApply();

      expect(service.lastRequireSha256, isFalse);
      expect(provider.actionState, UpdateActionState.downloaded);
      expect(
        provider.debInstallCommand,
        "sudo apt install '/tmp/BragiMint-linux-x64-0.4.0.deb'",
      );
      expect(await provider.copyDebInstallCommand(), isTrue);
      expect(
        launcher.copiedText,
        "sudo apt install '/tmp/BragiMint-linux-x64-0.4.0.deb'",
      );
      expect(await provider.openDownloadedLocation(), isTrue);
      expect(launcher.revealedPath, '/tmp/BragiMint-linux-x64-0.4.0.deb');
    },
  );

  test(
    'stale check completing mid-download does not clobber download and busy tasks block install',
    () async {
      final launcher = _FakeLauncher();
      var tasksBusy = true;
      final service = _FakeUpdateService(
        channel: InstallChannel.windowsInstaller,
        launcherFake: launcher,
        releaseToReturn: _makeRelease('0.4.0'),
      );
      final provider = UpdateProvider(
        service: service,
        currentVersion: '0.3.3',
        hasActiveTasks: () => tasksBusy,
        beforeExit: () async {
          launcher.events.add('flush');
          return true;
        },
      );

      await provider.checkForUpdates(manual: true);
      expect(provider.availableRelease?.version.normalized, '0.4.0');

      final staleFetch = Completer<AppUpdateRelease>();
      final pendingDownload = Completer<String>();
      service.pendingFetch = staleFetch;
      service.pendingDownload = pendingDownload;

      final staleCheck = provider.checkForUpdates(manual: true);
      await Future<void>.delayed(Duration.zero);
      expect(provider.status, UpdateCheckStatus.checking);

      final downloadFuture = provider.startDownloadAndApply();
      await Future<void>.delayed(Duration.zero);
      expect(provider.actionState, UpdateActionState.downloading);
      expect(provider.status, isNot(UpdateCheckStatus.checking));

      // Stale check returns up-to-date while download is running.
      staleFetch.complete(_makeRelease('0.3.3'));
      await staleCheck;
      expect(provider.status, isNot(UpdateCheckStatus.upToDate));
      expect(provider.actionState, UpdateActionState.downloading);
      expect(provider.availableRelease?.version.normalized, '0.4.0');

      pendingDownload.complete('/tmp/BragiMint-windows-x64-0.4.0-setup.exe');
      await downloadFuture;
      expect(provider.actionState, UpdateActionState.error);
      expect(provider.errorKind, UpdateErrorKind.busyTasks);
      expect(launcher.launchedInstaller, isNull);
      expect(launcher.exited, isFalse);

      tasksBusy = false;
      service.pendingDownload = null;
      await provider.startDownloadAndApply();
      expect(launcher.events, ['flush', 'launchInstaller', 'exitApp']);
      expect(launcher.exited, isTrue);
    },
  );

  test('skip and restore update control settings badge visibility', () async {
    final launcher = _FakeLauncher();
    final service = _FakeUpdateService(
      channel: InstallChannel.windowsInstaller,
      launcherFake: launcher,
      releaseToReturn: _makeRelease('0.4.0'),
    );
    final provider = UpdateProvider(service: service, currentVersion: '0.3.3');

    await provider.checkForUpdates(manual: true);
    expect(provider.hasUnseenUpdate, isTrue);

    provider.skipCurrentUpdate();
    expect(provider.skippedUpdateVersion, '0.4.0');
    expect(provider.hasUnseenUpdate, isFalse);

    provider.clearSkippedVersion();
    expect(provider.skippedUpdateVersion, isNull);
    expect(provider.hasUnseenUpdate, isTrue);

    provider.setSkippedUpdateVersion('0.3.3');
    expect(provider.skippedUpdateVersion, isNull);
    provider.setSkippedUpdateVersion('0.3.2');
    expect(provider.skippedUpdateVersion, isNull);
    provider.setSkippedUpdateVersion('0.4.0');
    expect(provider.skippedUpdateVersion, '0.4.0');
  });

  test(
    'windows installer reuses verified download after busyTasks and detects tampering or deletion',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('bragimint_reuse_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final payload = 'fake-installer-bytes'.codeUnits;
      final digest = sha256.convert(payload).toString();
      final installerFile = File(
        '${tempDir.path}/BragiMint-windows-x64-0.4.0-setup.exe',
      );
      await installerFile.writeAsBytes(payload);

      final launcher = _FakeLauncher();
      var busy = true;
      final release = AppUpdateRelease(
        version: AppVersion.tryParse('0.4.0')!,
        body: 'Notes',
        htmlUrl: Uri.parse(
          'https://github.com/ChuwuYo/BragiMint/releases/tag/v0.4.0',
        ),
        assets: [
          UpdateAsset(
            name: 'BragiMint-windows-x64-0.4.0-setup.exe',
            downloadUrl: Uri.parse(
              'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/BragiMint-windows-x64-0.4.0-setup.exe',
            ),
            size: payload.length,
            sha256: digest,
          ),
        ],
      );
      final service = _FakeUpdateService(
        channel: InstallChannel.windowsInstaller,
        launcherFake: launcher,
        releaseToReturn: release,
      )..downloadedPathOverride = installerFile.path;
      final provider = UpdateProvider(
        service: service,
        currentVersion: '0.3.3',
        hasActiveTasks: () => busy,
      );

      await provider.checkForUpdates(manual: true);
      await provider.startDownloadAndApply();
      expect(service.downloadCount, 1);
      expect(provider.actionState, UpdateActionState.error);
      expect(provider.errorKind, UpdateErrorKind.busyTasks);
      expect(launcher.launchedInstaller, isNull);

      // Retry while still busy skips re-download immediately.
      await provider.startDownloadAndApply();
      expect(service.downloadCount, 1);
      expect(provider.errorKind, UpdateErrorKind.busyTasks);

      // Once idle, retry verifies and launches the cached installer.
      busy = false;
      await provider.startDownloadAndApply();
      expect(service.downloadCount, 1);
      expect(launcher.launchedInstaller, installerFile.path);
      expect(launcher.exited, isTrue);

      // Fresh provider verifies tampering detection removes the file cleanly.
      final tamperLauncher = _FakeLauncher();
      final tamperService = _FakeUpdateService(
        channel: InstallChannel.windowsInstaller,
        launcherFake: tamperLauncher,
        releaseToReturn: release,
      )..downloadedPathOverride = installerFile.path;
      busy = true;
      final tamperProvider = UpdateProvider(
        service: tamperService,
        currentVersion: '0.3.3',
        hasActiveTasks: () => busy,
      );
      await tamperProvider.checkForUpdates(manual: true);
      await tamperProvider.startDownloadAndApply();
      expect(tamperService.downloadCount, 1);
      expect(tamperProvider.errorKind, UpdateErrorKind.busyTasks);

      busy = false;
      await installerFile.writeAsBytes('tampered'.codeUnits);
      await tamperProvider.startDownloadAndApply();
      expect(tamperService.downloadCount, 1);
      expect(tamperProvider.actionState, UpdateActionState.error);
      expect(tamperProvider.errorKind, UpdateErrorKind.checksumMismatch);
      expect(await installerFile.exists(), isFalse);

      // Missing cached file clears the cache and falls back to re-downloading.
      busy = true;
      await installerFile.writeAsBytes(payload);
      await tamperProvider.startDownloadAndApply();
      expect(tamperService.downloadCount, 2);
      expect(tamperProvider.errorKind, UpdateErrorKind.busyTasks);

      await installerFile.delete();
      busy = false;
      await tamperProvider.startDownloadAndApply();
      expect(tamperService.downloadCount, 3);
      expect(tamperLauncher.launchedInstaller, installerFile.path);
      expect(tamperLauncher.exited, isTrue);
    },
  );

  test(
    'cancelDownload returns false when idle and clearActionFeedback handles cancelled and error states',
    () async {
      final service = _FakeUpdateService(
        channel: InstallChannel.windowsInstaller,
        launcherFake: _FakeLauncher(),
        releaseToReturn: AppUpdateRelease(
          version: AppVersion.tryParse('0.4.0')!,
          body: 'Notes',
          htmlUrl: Uri.parse(
            'https://github.com/ChuwuYo/BragiMint/releases/tag/v0.4.0',
          ),
          assets: [
            UpdateAsset(
              name: 'BragiMint-windows-x64-0.4.0-setup.exe',
              downloadUrl: Uri.parse(
                'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/BragiMint-windows-x64-0.4.0-setup.exe',
              ),
              size: 10,
              sha256: 'a' * 64,
            ),
          ],
        ),
      );
      final provider = UpdateProvider(
        service: service,
        currentVersion: '0.3.3',
        hasActiveTasks: () => true,
      );
      expect(provider.cancelDownload(), isFalse);

      await provider.checkForUpdates(manual: true);
      await provider.startDownloadAndApply();
      expect(provider.actionState, UpdateActionState.error);
      expect(provider.errorKind, UpdateErrorKind.busyTasks);

      provider.clearActionFeedback();
      expect(provider.actionState, UpdateActionState.idle);
      expect(provider.errorKind, isNull);
    },
  );
}
