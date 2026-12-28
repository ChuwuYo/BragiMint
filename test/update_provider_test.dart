import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bragimint/constants.dart';
import 'package:bragimint/models/app_update_info.dart';
import 'package:bragimint/providers/update_provider.dart';
import 'package:bragimint/services/update/update_service.dart';

class _FakeLauncher extends UpdatePlatformLauncher {
  final List<String> events = [];
  bool exited = false;
  bool launchInstallerResult = true;
  bool launchExecutableResult = true;
  String? launchedInstaller;
  String? launchedExecutable;
  String? revealedPath;
  Uri? openedUrl;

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
    return launchExecutableResult;
  }

  @override
  Future<bool> revealFile(String filePath) async {
    revealedPath = filePath;
    return true;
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
  int fetchCount = 0;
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
    lastRequireSha256 = requireSha256;
    lastTargetFileName = targetFileName;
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
    'throttles automatic checks to 24h and stays silent on failure',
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

      provider.setLastUpdateCheckAt(
        now.subtract(const Duration(hours: 25)).toIso8601String(),
      );
      service.errorToThrow = const UpdateException(UpdateErrorKind.network);
      await provider.maybeAutoCheckOnStartup();
      expect(service.fetchCount, 1);
      expect(provider.status, UpdateCheckStatus.idle);
      expect(provider.errorKind, isNull);

      await provider.checkForUpdates(manual: true);
      expect(provider.status, UpdateCheckStatus.error);
      expect(provider.errorKind, UpdateErrorKind.network);
    },
  );

  test(
    'windows installer flushes settings before exit and handles launch failure',
    () async {
      final launcher = _FakeLauncher();
      final service = _FakeUpdateService(
        channel: InstallChannel.windowsInstaller,
        launcherFake: launcher,
        releaseToReturn: _makeRelease('0.4.0'),
      );
      final provider = UpdateProvider(
        service: service,
        currentVersion: '0.3.3',
        beforeExit: () async => launcher.events.add('flush'),
      );

      await provider.checkForUpdates(manual: true);
      expect(provider.hasUnseenUpdate, isTrue);
      expect(provider.shouldShowUpdateBanner, isTrue);
      expect(provider.supportsDirectApply, isTrue);
      expect(provider.availableReleaseNotes, contains('Faster updates'));

      launcher.launchInstallerResult = false;
      await provider.startDownloadAndApply();
      expect(provider.actionState, UpdateActionState.error);
      expect(provider.errorKind, UpdateErrorKind.launchFailed);
      expect(launcher.exited, isFalse);

      launcher.launchInstallerResult = true;
      await provider.startDownloadAndApply();
      expect(service.lastRequireSha256, isTrue);
      expect(launcher.events, [
        'launchInstaller',
        'launchInstaller',
        'flush',
        'exitApp',
      ]);
      expect(launcher.exited, isTrue);
    },
  );

  test(
    'blocks checkForUpdates while download is active and supports cancellation',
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
    },
  );

  test(
    'linux AppImage stages separately when writable and degrades cleanly when read-only',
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
      expect(await provider.relaunchAppImage(), isTrue);
      expect(launcher.launchedExecutable, '/home/u/Apps/BragiMint.AppImage');
      expect(launcher.exited, isTrue);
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
      expect(await provider.openDownloadedLocation(), isTrue);
      expect(launcher.revealedPath, '/tmp/BragiMint-linux-x64-0.4.0.deb');
    },
  );

  test('skip and restore update control badge and banner visibility', () async {
    final launcher = _FakeLauncher();
    final service = _FakeUpdateService(
      channel: InstallChannel.windowsInstaller,
      launcherFake: launcher,
      releaseToReturn: _makeRelease('0.4.0'),
    );
    final provider = UpdateProvider(service: service, currentVersion: '0.3.3');

    await provider.checkForUpdates(manual: true);
    provider.dismissBanner();
    expect(provider.shouldShowUpdateBanner, isFalse);
    expect(provider.hasUnseenUpdate, isTrue);

    provider.skipCurrentUpdate();
    expect(provider.skippedUpdateVersion, '0.4.0');
    expect(provider.hasUnseenUpdate, isFalse);

    provider.clearSkippedVersion();
    expect(provider.skippedUpdateVersion, isNull);
    expect(provider.shouldShowUpdateBanner, isTrue);
  });
}
