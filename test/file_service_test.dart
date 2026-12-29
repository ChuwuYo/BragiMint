import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:bragimint/services/file_service.dart';

void main() {
  test(
    'renameFile strips directory components and keeps file in original dir',
    () async {
      final dir = await Directory.systemTemp.createTemp('BRAGIMINT_test_');
      try {
        for (final (inputName, expectedName) in const [
          (r'..\evil.txt', 'evil.txt'),
          ('../evil2.txt', 'evil2.txt'),
          ('/tmp/evil3.txt', 'evil3.txt'),
          (r'sub/..\evil4.txt', 'evil4.txt'),
        ]) {
          final currentPath = p.join(dir.path, 'a.txt');
          await File(currentPath).writeAsString('x');

          final ok = await FileService.renameFile(currentPath, inputName);
          expect(ok, isTrue, reason: 'input=$inputName');

          final expectedNewPath = p.join(dir.path, expectedName);
          expect(await File(expectedNewPath).exists(), isTrue);
          expect(await File(currentPath).exists(), isFalse);
          await File(expectedNewPath).delete();
        }
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );

  test('renameFile rejects empty/dot names', () async {
    final dir = await Directory.systemTemp.createTemp('BRAGIMINT_test_');
    try {
      final oldPath = p.join(dir.path, 'a.txt');
      await File(oldPath).writeAsString('x');

      for (final bad in [' ', '', '.', '..', '  ..  ']) {
        final ok = await FileService.renameFile(oldPath, bad);
        expect(ok, isFalse);
        expect(await File(oldPath).exists(), isTrue);
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('renameFile returns true when the target path is unchanged', () async {
    final dir = await Directory.systemTemp.createTemp('BRAGIMINT_test_');
    try {
      final oldPath = p.join(dir.path, 'a.txt');
      await File(oldPath).writeAsString('x');

      final ok = await FileService.renameFile(oldPath, 'a.txt');
      expect(ok, isTrue);
      expect(await File(oldPath).exists(), isTrue);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('replaceFileAtomically keeps unrelated existing .bak file', () async {
    final dir = await Directory.systemTemp.createTemp('BRAGIMINT_test_');
    try {
      final targetPath = p.join(dir.path, 'song.flac');
      final tempPath = p.join(dir.path, 'song.tmp.flac');
      final existingBackupPath = '$targetPath.bak';

      await File(targetPath).writeAsString('original');
      await File(tempPath).writeAsString('new-content');
      await File(existingBackupPath).writeAsString('do-not-touch');

      await FileService.replaceFileAtomically(tempPath, targetPath);

      expect(await File(targetPath).readAsString(), 'new-content');
      expect(await File(existingBackupPath).readAsString(), 'do-not-touch');
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('renameFile refuses to overwrite an existing different file', () async {
    final dir = await Directory.systemTemp.createTemp('BRAGIMINT_test_');
    try {
      final aPath = p.join(dir.path, 'a.mp3');
      final bPath = p.join(dir.path, 'b.mp3');
      await File(aPath).writeAsString('AAA');
      await File(bPath).writeAsString('BBB');

      final ok = await FileService.renameFile(aPath, 'b.mp3');
      expect(ok, isFalse);
      expect(await File(aPath).readAsString(), 'AAA');
      expect(await File(bPath).readAsString(), 'BBB');
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('renameFile handles case-only renames', () async {
    final dir = await Directory.systemTemp.createTemp('BRAGIMINT_test_');
    try {
      final oldPath = p.join(dir.path, 'a.mp3');
      await File(oldPath).writeAsString('AAA');

      final ok = await FileService.renameFile(oldPath, 'A.mp3');
      expect(ok, isTrue);
      expect(await File(p.join(dir.path, 'A.mp3')).readAsString(), 'AAA');

      final tempFiles = dir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(tempFiles, isEmpty);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test(
    'expandDroppedAudioPaths expands folders, filters, and deduplicates',
    () async {
      final dir = await Directory.systemTemp.createTemp('bragimint_drop_test_');
      try {
        final sub = await Directory(p.join(dir.path, 'album')).create();
        final flac = File(p.join(dir.path, 'root.flac'));
        final mp3 = File(p.join(sub.path, 'nested.mp3'));
        final txt = File(p.join(sub.path, 'notes.txt'));
        await flac.writeAsString('a');
        await mp3.writeAsString('b');
        await txt.writeAsString('c');

        final result = await FileService.expandDroppedAudioPaths([
          flac.path,
          dir.path,
          p.join(dir.path, 'missing.wav'),
        ]);
        expect(result, hasLength(2));
        expect(result.map(p.basename).toSet(), {'root.flac', 'nested.mp3'});
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'expandDroppedAudioPaths preserves leading and trailing spaces in paths',
    () async {
      final dir = await Directory.systemTemp.createTemp('bragimint_space_');
      try {
        final leadingDir = await Directory(p.join(dir.path, ' album')).create();
        final plainDir = await Directory(p.join(dir.path, 'album')).create();
        await File(p.join(leadingDir.path, 'leading.flac')).writeAsString('a');
        await File(p.join(plainDir.path, 'plain.flac')).writeAsString('b');

        final leadingResult = await FileService.expandDroppedAudioPaths([
          leadingDir.path,
        ]);
        expect(leadingResult.map(p.basename).toList(), ['leading.flac']);

        if (!Platform.isWindows) {
          final trailingDir = await Directory(
            p.join(dir.path, 'album '),
          ).create();
          await File(
            p.join(trailingDir.path, 'trailing.flac'),
          ).writeAsString('c');
          final trailingResult = await FileService.expandDroppedAudioPaths([
            trailingDir.path,
          ]);
          expect(trailingResult.map(p.basename).toList(), ['trailing.flac']);
        }
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'FileService.scanDirectory finds nested audio files and handles missing roots',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('bragimint_scan_');
      addTearDown(() => tempDir.delete(recursive: true));

      final subDir = Directory(p.join(tempDir.path, 'sub'));
      await subDir.create();
      final mp3 = File(p.join(subDir.path, 'track.mp3'));
      final txt = File(p.join(subDir.path, 'notes.txt'));
      await mp3.writeAsBytes(const [1, 2, 3]);
      await txt.writeAsString('ignore');

      final found = await FileService.scanDirectory(tempDir.path);
      expect(found, [mp3.path]);

      final missing = await FileService.scanDirectory(
        p.join(tempDir.path, 'does_not_exist'),
      );
      expect(missing, isEmpty);
    },
  );

  test(
    'FileService.filterByExtensions matches case-insensitively and preserves order',
    () {
      final paths = [
        '/music/a.FLAC',
        '/music/notes.txt',
        '/music/no_ext',
        '',
        '/music/b.wav',
        '/music/c.dsf',
      ];
      expect(FileService.filterByExtensions(paths, const ['flac', 'dsf']), [
        '/music/a.FLAC',
        '/music/c.dsf',
      ]);
      expect(FileService.filterByExtensions(paths, const ['wav', 'FLAC']), [
        '/music/a.FLAC',
        '/music/b.wav',
      ]);
      expect(FileService.filterByExtensions(paths, const ['.flac', ' .DSF ']), [
        '/music/a.FLAC',
        '/music/c.dsf',
      ]);
    },
  );
}
