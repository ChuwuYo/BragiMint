import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bragimint/constants.dart';
import 'package:bragimint/l10n/app_localizations.dart';
import 'package:bragimint/models/app_update_info.dart';
import 'package:bragimint/providers/update_provider.dart';
import 'package:bragimint/services/update/update_service.dart';
import 'package:bragimint/widgets/settings/update_settings_section.dart';
import 'package:bragimint/widgets/update/update_banner.dart';
import 'package:bragimint/widgets/update/update_dialog.dart';

class _WidgetFakeLauncher extends UpdatePlatformLauncher {
  @override
  Future<bool> launchWindowsInstaller(String installerPath) async => true;

  @override
  Future<bool> revealFile(String filePath) async => true;

  @override
  void exitApp() {}
}

class _WidgetFakeService extends UpdateService {
  _WidgetFakeService(this.channel, this.release)
    : super(launcher: _WidgetFakeLauncher(), channelOverride: channel);

  final InstallChannel channel;
  final AppUpdateRelease release;

  @override
  Future<AppUpdateRelease> fetchLatestRelease() async => release;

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
  }) async => '/tmp/${asset.name}';
}

AppUpdateRelease _release({bool includeSha256 = true}) {
  final sha = includeSha256 ? 'c' * 64 : null;
  return AppUpdateRelease(
    version: AppVersion.tryParse('0.4.0')!,
    tagName: 'v0.4.0',
    name: 'BragiMint v0.4.0',
    body: '## Highlights\n- In-app updater',
    htmlUrl: Uri.parse(
      'https://github.com/ChuwuYo/BragiMint/releases/tag/v0.4.0',
    ),
    assets: [
      UpdateAsset(
        name: 'BragiMint-windows-x64-0.4.0-setup.exe',
        downloadUrl: Uri.parse(
          'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/setup.exe',
        ),
        size: 16 * 1024 * 1024,
        sha256: sha,
      ),
      UpdateAsset(
        name: 'BragiMint-linux-x64-0.4.0.deb',
        downloadUrl: Uri.parse(
          'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/app.deb',
        ),
        size: 20 * 1024 * 1024,
        sha256: sha,
      ),
    ],
  );
}

Widget _wrap(UpdateProvider provider, Widget child) {
  return ChangeNotifierProvider.value(
    value: provider,
    child: MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets('UpdateSettingsSection checks updates and opens dialog', (
    tester,
  ) async {
    final provider = UpdateProvider(
      service: _WidgetFakeService(InstallChannel.windowsInstaller, _release()),
      currentVersion: '0.3.3',
    );
    await tester.pumpWidget(_wrap(provider, const UpdateSettingsSection()));
    await tester.pumpAndSettle();

    expect(find.text('当前版本：v0.3.3'), findsOneWidget);
    expect(find.text('Windows 安装版'), findsOneWidget);

    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本：v0.4.0'), findsOneWidget);

    await tester.tap(find.text('查看更新'));
    await tester.pumpAndSettle();
    expect(find.text('v0.3.3 → v0.4.0'), findsOneWidget);
    expect(find.text('下载并安装'), findsOneWidget);
  });

  testWidgets('UpdateBanner dismisses cleanly', (tester) async {
    final provider = UpdateProvider(
      service: _WidgetFakeService(InstallChannel.windowsInstaller, _release()),
      currentVersion: '0.3.3',
    );
    await provider.checkForUpdates(manual: true);

    await tester.pumpWidget(_wrap(provider, const UpdateBanner()));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 BragiMint v0.4.0'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 BragiMint v0.4.0'), findsNothing);
  });

  testWidgets('UpdateDialog shows deb install command after download', (
    tester,
  ) async {
    final provider = UpdateProvider(
      service: _WidgetFakeService(InstallChannel.linuxDeb, _release()),
      currentVersion: '0.3.3',
    );
    await provider.checkForUpdates(manual: true);

    await tester.pumpWidget(_wrap(provider, const UpdateDialog()));
    await tester.pumpAndSettle();
    expect(find.text('下载安装包'), findsOneWidget);

    await tester.tap(find.text('下载安装包'));
    await tester.pumpAndSettle();
    expect(
      find.text("sudo apt install '/tmp/BragiMint-linux-x64-0.4.0.deb'"),
      findsOneWidget,
    );
    expect(find.text('打开文件夹'), findsOneWidget);
  });

  testWidgets('UpdateDialog disables direct install when SHA-256 is missing', (
    tester,
  ) async {
    final provider = UpdateProvider(
      service: _WidgetFakeService(
        InstallChannel.windowsInstaller,
        _release(includeSha256: false),
      ),
      currentVersion: '0.3.3',
    );
    await provider.checkForUpdates(manual: true);

    await tester.pumpWidget(_wrap(provider, const UpdateDialog()));
    await tester.pumpAndSettle();
    expect(find.text('下载并安装'), findsNothing);
    expect(find.textContaining('未提供校验值'), findsOneWidget);
  });
}
