import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bragimint/constants.dart';
import 'package:bragimint/models/app_update_info.dart';
import 'package:bragimint/providers/update_provider.dart';
import 'package:bragimint/services/update/update_service.dart';

class _FakeLauncher extends UpdatePlatformLauncher {
  bool exited = false;
  String? launchedInstaller;
  String? launchedExecutable;
  String? revealedPath;
  Uri? openedUrl;

  @override
  Future<bool> launchWindowsInstaller(String installerPath) async {
    launchedInstaller = installerPath;
    return true;
  }

  @override
  Future<bool> launchExecutable(String executablePath) async {
    launchedExecutable = executablePath;
    return true;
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
  int fetchCount = 0;
  bool appliedAppImage = false;
  bool? lastRequireSha256;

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
  Future<Directory> resolveDownloadDirectory({
    required InstallChannel channel,
    String? appImagePath,
  }) async => Directory.systemTemp;

  @override
  Future<String> downloadAsset(
    UpdateAsset asset, {
    required Directory targetDirectory,
    required bool requireSha256,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    void Function()? onVerifying,
    bool Function()? isCancelled,
  }) async {
    lastRequireSha256 = requireSha256;
    onProgress?.call(asset.size ~/ 2, asset.size);
    onVerifying?.call();
    return '/tmp/${asset.name}';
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
    tagName: 'v$version',
    name: 'BragiMint v$version',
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
    'windows installer downloads with required SHA-256, launches, and exits',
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
      );

      await provider.checkForUpdates(manual: true);
      expect(provider.hasUnseenUpdate, isTrue);
      expect(provider.shouldShowUpdateBanner, isTrue);
      expect(provider.supportsDirectApply, isTrue);

      await provider.startDownloadAndApply();
      expect(service.lastRequireSha256, isTrue);
      expect(
        launcher.launchedInstaller,
        '/tmp/BragiMint-windows-x64-0.4.0-setup.exe',
      );
      expect(launcher.exited, isTrue);
    },
  );

  test(
    'linux AppImage applies atomically when writable and offers restart',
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
      await provider.startDownloadAndApply();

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
