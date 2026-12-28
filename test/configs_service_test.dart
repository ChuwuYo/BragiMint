import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bragimint/models/app_configs.dart';
import 'package:bragimint/services/configs_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('AppConfigsStore.load', () {
    test('prefers current exe config over current user config', () async {
      final dir = await Directory.systemTemp.createTemp('configs_test_');
      addTearDown(() => dir.delete(recursive: true));
      final exeFile = File(p.join(dir.path, 'exe.json'));
      final userFile = File(p.join(dir.path, 'user.json'));
      await exeFile.writeAsString(jsonEncode({'sidebarExpanded': false}));
      await userFile.writeAsString(jsonEncode({'sidebarExpanded': true}));

      final store = AppConfigsStore(
        currentConfigFiles: [exeFile, userFile],
        legacyConfigFiles: const [],
      );
      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.sidebarExpanded, isFalse);
    });

    test(
      'falls back to current user config when exe config is absent',
      () async {
        final dir = await Directory.systemTemp.createTemp('configs_test_');
        addTearDown(() => dir.delete(recursive: true));
        final exeFile = File(p.join(dir.path, 'missing_exe.json'));
        final userFile = File(p.join(dir.path, 'user.json'));
        await userFile.writeAsString(jsonEncode({'sidebarExpanded': false}));

        final store = AppConfigsStore(
          currentConfigFiles: [exeFile, userFile],
          legacyConfigFiles: const [],
        );
        final loaded = await store.load();
        expect(loaded, isNotNull);
        expect(loaded!.sidebarExpanded, isFalse);
      },
    );

    test(
      'does not fall back to legacy ReMusic config when a current config file exists but is corrupt',
      () async {
        final dir = await Directory.systemTemp.createTemp('configs_test_');
        addTearDown(() => dir.delete(recursive: true));
        final currentFile = File(p.join(dir.path, 'current.json'));
        final legacyFile = File(p.join(dir.path, 'legacy.json'));
        await currentFile.writeAsString('{corrupt json');
        await legacyFile.writeAsString(jsonEncode({'sidebarExpanded': false}));

        final store = AppConfigsStore(
          currentConfigFiles: [currentFile],
          legacyConfigFiles: [legacyFile],
        );
        expect(await store.load(), isNull);
      },
    );

    test(
      'migrates from legacy ReMusic config when no current config file exists',
      () async {
        final dir = await Directory.systemTemp.createTemp('configs_test_');
        addTearDown(() => dir.delete(recursive: true));
        final currentFile = File(p.join(dir.path, 'missing_current.json'));
        final legacyFile = File(p.join(dir.path, 'legacy.json'));
        await legacyFile.writeAsString(jsonEncode({'sidebarExpanded': false}));

        final store = AppConfigsStore(
          currentConfigFiles: [currentFile],
          legacyConfigFiles: [legacyFile],
        );
        final loaded = await store.load();
        expect(loaded, isNotNull);
        expect(loaded!.sidebarExpanded, isFalse);
      },
    );

    test(
      'returns null when neither current nor legacy configs are valid',
      () async {
        final dir = await Directory.systemTemp.createTemp('configs_test_');
        addTearDown(() => dir.delete(recursive: true));
        final missingCurrent = File(p.join(dir.path, 'missing_current.json'));
        final corruptLegacy = File(p.join(dir.path, 'corrupt_legacy.json'));
        await corruptLegacy.writeAsString('[]');

        final store = AppConfigsStore(
          currentConfigFiles: [missingCurrent],
          legacyConfigFiles: [corruptLegacy],
        );
        expect(await store.load(), isNull);
      },
    );
  });

  group('AppConfigsStore installed vs portable precedence', () {
    test(
      'installed mode prefers user config on load and migrates saves from exe config',
      () async {
        final dir = await Directory.systemTemp.createTemp('configs_inst_');
        addTearDown(() => dir.delete(recursive: true));
        final exeFile = File(p.join(dir.path, 'exe.json'));
        final userFile = File(p.join(dir.path, 'user.json'));
        await exeFile.writeAsString(jsonEncode({'sidebarExpanded': false}));

        final store = AppConfigsStore(
          exeConfigFile: exeFile,
          userConfigFile: userFile,
          legacyConfigFiles: const [],
          isSystemLocationOverride: true,
        );

        // Falls back to existing exe config when user config does not exist yet.
        expect((await store.load())?.sidebarExpanded, isFalse);

        // Writes new settings to user config even though exe config exists.
        final saved = await store.saveForTesting(AppConfigs.defaults());
        expect(saved, isTrue);
        expect(userFile.existsSync(), isTrue);

        // Subsequent loads prefer user config over stale exe config.
        expect((await store.load())?.sidebarExpanded, isTrue);
      },
    );

    test('portable mode prefers exe config on save and load', () async {
      final dir = await Directory.systemTemp.createTemp('configs_port_');
      addTearDown(() => dir.delete(recursive: true));
      final exeFile = File(p.join(dir.path, 'exe.json'));
      final userFile = File(p.join(dir.path, 'user.json'));

      final store = AppConfigsStore(
        exeConfigFile: exeFile,
        userConfigFile: userFile,
        legacyConfigFiles: const [],
        isSystemLocationOverride: false,
      );

      final saved = await store.saveForTesting(AppConfigs.defaults());
      expect(saved, isTrue);
      expect(exeFile.existsSync(), isTrue);
      expect(userFile.existsSync(), isFalse);
    });

    test('flush returns false instead of looping when writes fail', () async {
      final dir = await Directory.systemTemp.createTemp('configs_fail_');
      addTearDown(() => dir.delete(recursive: true));
      // Use directories as file targets so writes deterministically fail on all OSes.
      final badExe = File(p.join(dir.path, 'exe_dir'));
      final badUser = File(p.join(dir.path, 'user_dir'));
      await Directory(badExe.path).create();
      await Directory(badUser.path).create();

      final store = AppConfigsStore(
        exeConfigFile: badExe,
        userConfigFile: badUser,
        legacyConfigFiles: const [],
        isSystemLocationOverride: false,
      );
      store.scheduleSave(
        AppConfigs.fromJson({
          ...AppConfigs.defaults().toJson(),
          'sidebarExpanded': false,
        }),
      );

      final result = await store.flush();
      expect(result, isFalse);
    });

    test(
      'flush persists debounced settings immediately and atomically',
      () async {
        final dir = await Directory.systemTemp.createTemp('configs_flush_');
        addTearDown(() => dir.delete(recursive: true));
        final exeFile = File(p.join(dir.path, 'exe.json'));
        final userFile = File(p.join(dir.path, 'user.json'));
        await exeFile.writeAsString(jsonEncode(AppConfigs.defaults().toJson()));
        final updated = AppConfigs.fromJson({
          ...AppConfigs.defaults().toJson(),
          'sidebarExpanded': false,
          'autoCheckUpdates': false,
        });

        final store = AppConfigsStore(
          exeConfigFile: exeFile,
          userConfigFile: userFile,
          legacyConfigFiles: const [],
          isSystemLocationOverride: false,
        );

        store.scheduleSave(updated);
        expect(await store.load(), AppConfigs.defaults());

        expect(await store.flush(), isTrue);
        expect(exeFile.existsSync(), isTrue);
        expect(await store.load(), updated);
        expect(dir.listSync().map((e) => p.basename(e.path)).toList(), [
          'exe.json',
        ]);
      },
    );

    test(
      'flush waits for concurrent scheduleSave queued during in-flight write',
      () async {
        final firstWrite = Completer<bool>();
        final secondWrite = Completer<bool>();
        final written = <String>[];
        final dir = await Directory.systemTemp.createTemp('configs_conc_');
        addTearDown(() => dir.delete(recursive: true));

        final store = AppConfigsStore(
          exeConfigFile: File(p.join(dir.path, 'exe.json')),
          userConfigFile: File(p.join(dir.path, 'user.json')),
          legacyConfigFiles: const [],
          isSystemLocationOverride: false,
          writeOverride: (file, content) {
            written.add(content);
            return written.length == 1 ? firstWrite.future : secondWrite.future;
          },
        );

        final firstConfig = AppConfigs.fromJson({
          ...AppConfigs.defaults().toJson(),
          'sidebarExpanded': false,
        });
        final secondConfig = AppConfigs.fromJson({
          ...AppConfigs.defaults().toJson(),
          'sidebarExpanded': false,
          'autoCheckUpdates': false,
        });

        store.scheduleSave(firstConfig);
        final flushFuture = store.flush();
        await Future<void>.delayed(Duration.zero);
        expect(written, hasLength(1));

        store.scheduleSave(secondConfig);
        firstWrite.complete(true);
        await Future<void>.delayed(Duration.zero);
        expect(written, hasLength(2));
        expect(jsonDecode(written.last)['autoCheckUpdates'], isFalse);

        secondWrite.complete(true);
        expect(await flushFuture, isTrue);
      },
    );
  });
}
