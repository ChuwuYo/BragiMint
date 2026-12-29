import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bragimint/constants.dart';
import 'package:bragimint/l10n/app_localizations.dart';
import 'package:bragimint/models/app_update_info.dart';
import 'package:bragimint/providers/audio_provider.dart';
import 'package:bragimint/providers/locale_provider.dart';
import 'package:bragimint/providers/lyrics_provider.dart';
import 'package:bragimint/providers/navigation_provider.dart';
import 'package:bragimint/providers/spectrogram_provider.dart';
import 'package:bragimint/providers/theme_provider.dart';
import 'package:bragimint/providers/transcode_provider.dart';
import 'package:bragimint/providers/update_provider.dart';
import 'package:bragimint/services/update_service.dart';
import 'package:bragimint/widgets/common/left_sidebar.dart';
import 'package:bragimint/widgets/settings/update_settings_section.dart';

import '../support/process_fakes.dart';

class _WidgetFakeLauncher extends UpdatePlatformLauncher {
  bool openUrlResult = true;
  bool revealFileResult = true;
  String? copiedText;

  @override
  Future<bool> openUrl(Uri uri) async => openUrlResult;

  @override
  Future<bool> launchWindowsInstaller(String installerPath) async => true;

  @override
  Future<bool> revealFile(String filePath) async => revealFileResult;

  @override
  Future<bool> copyToClipboard(String text) async {
    copiedText = text;
    return true;
  }

  @override
  void exitApp() {}
}

class _WidgetFakeService extends UpdateService {
  _WidgetFakeService(
    this.channel,
    this.release, {
    _WidgetFakeLauncher? launcherFake,
    this.appImagePath,
    this.appImageDirWritable = true,
  }) : super(
         launcher: launcherFake ?? _WidgetFakeLauncher(),
         channelOverride: channel,
       );

  final InstallChannel channel;
  final AppUpdateRelease release;
  final String? appImagePath;
  final bool appImageDirWritable;

  @override
  String? currentAppImagePath({Map<String, String>? environment}) =>
      appImagePath;

  @override
  Future<bool> isDirectoryWritable(String dirPath) async => appImageDirWritable;

  @override
  Future<AppUpdateRelease> fetchLatestRelease() async => release;

  @override
  Future<DownloadDestination> resolveDownloadDirectory({
    required InstallChannel channel,
    String? appImagePath,
  }) async => (
    directory: Directory.systemTemp,
    canDirectApplyAppImage:
        channel == InstallChannel.linuxAppImage && appImageDirWritable,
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
  }) async => '/tmp/${targetFileName ?? asset.name}';
}

AppUpdateRelease _release({bool includeSha256 = true}) {
  final sha = includeSha256 ? 'c' * 64 : null;
  return AppUpdateRelease(
    version: AppVersion.tryParse('0.4.0')!,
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
        name: 'BragiMint-linux-x64-0.4.0.AppImage',
        downloadUrl: Uri.parse(
          'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/app.AppImage',
        ),
        size: 23 * 1024 * 1024,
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

Widget _wrap(
  UpdateProvider provider,
  Widget child, {
  Locale locale = const Locale('zh'),
}) {
  return ChangeNotifierProvider.value(
    value: provider,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
}

void main() {
  testWidgets(
    'UpdateSettingsSection shows inline update card, toggles auto-check, and restores skipped',
    (tester) async {
      final provider = UpdateProvider(
        service: _WidgetFakeService(
          InstallChannel.windowsInstaller,
          _release(),
        ),
        currentVersion: '0.3.3',
      );
      await tester.pumpWidget(_wrap(provider, const UpdateSettingsSection()));
      await tester.pumpAndSettle();

      expect(find.text('当前版本：v0.3.3'), findsOneWidget);
      expect(find.text('Windows 安装版'), findsOneWidget);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(provider.autoCheckUpdates, isFalse);

      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.text('v0.3.3 → v0.4.0'), findsOneWidget);
      expect(find.text('下载并安装'), findsOneWidget);

      await tester.tap(find.text('跳过此版本'));
      await tester.pumpAndSettle();
      expect(find.text('已跳过：v0.4.0'), findsOneWidget);

      await tester.tap(find.text('恢复提示'));
      await tester.pumpAndSettle();
      expect(provider.skippedUpdateVersion, isNull);
    },
  );

  testWidgets(
    'UpdateSettingsSection shows inline deb command, copies via provider, and reports launcher failures',
    (tester) async {
      final launcher = _WidgetFakeLauncher()
        ..openUrlResult = false
        ..revealFileResult = false;
      final provider = UpdateProvider(
        service: _WidgetFakeService(
          InstallChannel.linuxDeb,
          _release(),
          launcherFake: launcher,
        ),
        currentVersion: '0.3.3',
      );
      await provider.checkForUpdates(manual: true);

      await tester.pumpWidget(_wrap(provider, const UpdateSettingsSection()));
      await tester.pumpAndSettle();
      expect(find.text('下载安装包'), findsOneWidget);

      await tester.tap(find.text('打开发布页'));
      await tester.pumpAndSettle();
      expect(find.text('无法打开发布页面。'), findsOneWidget);

      await tester.tap(find.text('下载安装包'));
      await tester.pumpAndSettle();
      expect(
        find.text("sudo apt install '/tmp/BragiMint-linux-x64-0.4.0.deb'"),
        findsOneWidget,
      );

      await tester.tap(find.byIcon(Icons.copy_outlined));
      await tester.pumpAndSettle();
      expect(
        launcher.copiedText,
        "sudo apt install '/tmp/BragiMint-linux-x64-0.4.0.deb'",
      );

      await tester.tap(find.text('打开文件夹'));
      await tester.pumpAndSettle();
      expect(find.text('无法打开下载文件夹。'), findsOneWidget);
    },
  );

  testWidgets(
    'UpdateSettingsSection disables direct install without SHA-256 and mentions chmod for manual AppImage',
    (tester) async {
      final winProvider = UpdateProvider(
        service: _WidgetFakeService(
          InstallChannel.windowsInstaller,
          _release(includeSha256: false),
        ),
        currentVersion: '0.3.3',
      );
      await winProvider.checkForUpdates(manual: true);

      await tester.pumpWidget(
        _wrap(winProvider, const UpdateSettingsSection()),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.download_outlined), findsNothing);
      expect(find.textContaining('未提供校验值'), findsOneWidget);

      final appImageProvider = UpdateProvider(
        service: _WidgetFakeService(
          InstallChannel.linuxAppImage,
          _release(includeSha256: false),
          appImagePath: '/home/u/Apps/BragiMint.AppImage',
          appImageDirWritable: true,
        ),
        currentVersion: '0.3.3',
      );
      await appImageProvider.checkForUpdates(manual: true);

      await tester.pumpWidget(
        _wrap(appImageProvider, const UpdateSettingsSection()),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.download_outlined), findsNothing);

      final manualAppImage = UpdateProvider(
        service: _WidgetFakeService(
          InstallChannel.linuxAppImage,
          _release(),
          appImagePath: '/opt/BragiMint.AppImage',
          appImageDirWritable: false,
        ),
        currentVersion: '0.3.3',
      );
      await manualAppImage.checkForUpdates(manual: true);
      await tester.pumpWidget(
        _wrap(manualAppImage, const UpdateSettingsSection()),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('下载安装包'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('/tmp/BragiMint-linux-x64-0.4.0.AppImage'),
        findsOneWidget,
      );
      expect(find.textContaining('chmod +x'), findsOneWidget);
    },
  );

  testWidgets('UpdateSettingsSection renders English copy', (tester) async {
    final provider = UpdateProvider(
      service: _WidgetFakeService(InstallChannel.windowsInstaller, _release()),
      currentVersion: '0.3.3',
    );
    await tester.pumpWidget(
      _wrap(
        provider,
        const UpdateSettingsSection(),
        locale: const Locale('en'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Software updates'), findsOneWidget);

    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(find.text('Download & install'), findsOneWidget);
    expect(find.text('Skip this version'), findsOneWidget);
  });

  testWidgets('LeftSidebar shows update badge only for unseen updates', (
    tester,
  ) async {
    final updateProvider = UpdateProvider(
      service: _WidgetFakeService(InstallChannel.windowsInstaller, _release()),
      currentVersion: '0.3.3',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AudioProvider()),
          ChangeNotifierProvider(
            create: (_) => TranscodeProvider(
              binaryService: const FakeBinaryService.found(),
            ),
          ),
          ChangeNotifierProvider(create: (_) => LyricsProvider()),
          ChangeNotifierProvider(
            create: (_) => SpectrogramProvider(
              binaryService: const FakeBinaryService.found(),
            ),
          ),
          ChangeNotifierProvider(create: (_) => LocaleController()),
          ChangeNotifierProvider(create: (_) => ThemeController()),
          ChangeNotifierProvider(create: (_) => NavigationController()),
          ChangeNotifierProvider.value(value: updateProvider),
        ],
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: LeftSidebar()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final settingsBadge = find.descendant(
      of: find.byType(Badge),
      matching: find.byIcon(Icons.settings_outlined),
    );
    expect(settingsBadge, findsNothing);

    await updateProvider.checkForUpdates(manual: true);
    await tester.pumpAndSettle();
    expect(settingsBadge, findsOneWidget);

    updateProvider.skipCurrentUpdate();
    await tester.pumpAndSettle();
    expect(settingsBadge, findsNothing);
  });

  testWidgets(
    'UpdateSettingsSection shows toast on cancel without persistent callout and dismisses error callout',
    (tester) async {
      final gate = Completer<void>();
      var failDownload = false;
      final provider = UpdateProvider(
        service: _ControllableUpdateService(
          InstallChannel.windowsInstaller,
          _release(),
          onDownload: (cancelToken) async {
            if (!gate.isCompleted) {
              await gate.future;
            }
            if (cancelToken?.isCancelled ?? false) {
              throw const UpdateException(UpdateErrorKind.cancelled);
            }
            if (failDownload) {
              throw const UpdateException(UpdateErrorKind.network);
            }
            return '/tmp/setup.exe';
          },
        ),
        currentVersion: '0.3.3',
      );
      await provider.checkForUpdates(manual: true);

      await tester.pumpWidget(_wrap(provider, const UpdateSettingsSection()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('下载并安装'));
      await tester.pump();
      expect(find.text('取消'), findsOneWidget);

      await tester.tap(find.text('取消'));
      gate.complete();
      await tester.pump();
      expect(find.text('已取消下载'), findsOneWidget);

      await tester.pump(
        AppConstants.snackBarDefaultDuration +
            const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('已取消下载'), findsNothing);

      // Error callout is dismissible via close button.
      failDownload = true;
      await tester.tap(find.text('下载并安装'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('关闭'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(provider.actionState, UpdateActionState.idle);
      expect(find.byTooltip('关闭'), findsNothing);
    },
  );
}

class _ControllableUpdateService extends UpdateService {
  _ControllableUpdateService(
    this.channel,
    this.release, {
    required this.onDownload,
  }) : super(launcher: _WidgetFakeLauncher(), channelOverride: channel);

  final InstallChannel channel;
  final AppUpdateRelease release;
  final Future<String> Function(UpdateCancelToken? cancelToken) onDownload;

  @override
  Future<AppUpdateRelease> fetchLatestRelease() async => release;

  @override
  Future<DownloadDestination> resolveDownloadDirectory({
    required InstallChannel channel,
    String? appImagePath,
  }) async => (directory: Directory.systemTemp, canDirectApplyAppImage: false);

  @override
  Future<String> downloadAsset(
    UpdateAsset asset, {
    required Directory targetDirectory,
    required bool requireSha256,
    String? targetFileName,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    void Function()? onVerifying,
    UpdateCancelToken? cancelToken,
  }) => onDownload(cancelToken);
}
