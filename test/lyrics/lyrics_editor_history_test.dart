import 'package:bragimint/constants.dart';
import 'package:bragimint/services/lyrics/lyrics_editor_history.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

LyricsEditorSnapshot _snap(
  String text, {
  LyricOutputFormat format = LyricOutputFormat.lineLrc,
  LyricTranslationLayout layout = LyricTranslationLayout.sameTimestamp,
  TextSelection? selection,
  bool hasDecodingWarning = false,
}) {
  return LyricsEditorSnapshot(
    text: text,
    outputFormat: format,
    translationLayout: layout,
    selection: selection ?? TextSelection.collapsed(offset: text.length),
    hasDecodingWarning: hasDecodingWarning,
  );
}

void main() {
  group('LyricsEditorHistoryStack', () {
    test('reset establishes baseline and undo/redo traverse cleanly', () {
      final stack = LyricsEditorHistoryStack();
      expect(stack.isInitialized, isFalse);
      expect(stack.canUndo, isFalse);
      expect(stack.canRedo, isFalse);

      final s0 = _snap('[00:01.00]Hello');
      final s1 = _snap(
        '[00:01.50]Hello',
        format: LyricOutputFormat.enhancedLrc,
      );
      final s2 = _snap(
        '[00:01.50]Hello / 你好',
        format: LyricOutputFormat.enhancedLrc,
        layout: LyricTranslationLayout.slashInline,
      );

      stack.reset(s0);
      expect(stack.isInitialized, isTrue);
      expect(stack.canUndo, isFalse);
      expect(stack.canRedo, isFalse);
      expect(stack.current, s0);

      expect(stack.commit(s1), isTrue);
      expect(stack.commit(s2), isTrue);
      expect(stack.canUndo, isTrue);
      expect(stack.canRedo, isFalse);
      expect(stack.length, 3);

      expect(stack.undo(), s1);
      expect(stack.canUndo, isTrue);
      expect(stack.canRedo, isTrue);

      expect(stack.undo(), s0);
      expect(stack.canUndo, isFalse);
      expect(stack.canRedo, isTrue);
      expect(stack.undo(), isNull);

      expect(stack.redo(), s1);
      expect(stack.redo(), s2);
      expect(stack.canRedo, isFalse);
      expect(stack.redo(), isNull);
    });

    test(
      'commit truncates redo branch and skips no-op semantic duplicates',
      () {
        final stack = LyricsEditorHistoryStack();
        stack.reset(_snap('A'));
        stack.commit(_snap('B'));
        stack.commit(_snap('C'));

        expect(stack.undo(), _snap('B'));
        expect(stack.canRedo, isTrue);

        // No-op commit with same content does not push a duplicate entry.
        expect(
          stack.commit(
            _snap('B', selection: const TextSelection.collapsed(offset: 0)),
          ),
          isFalse,
        );
        expect(stack.canRedo, isTrue);

        // Divergent commit truncates C.
        expect(stack.commit(_snap('D')), isTrue);
        expect(stack.canRedo, isFalse);
        expect(stack.length, 3);
        expect(
          stack.undo(),
          _snap('B', selection: const TextSelection.collapsed(offset: 0)),
        );
      },
    );

    test('evicts oldest entries when exceeding maxEntries', () {
      final stack = LyricsEditorHistoryStack(maxEntries: 3);
      stack.reset(_snap('0'));
      stack.commit(_snap('1'));
      stack.commit(_snap('2'));
      stack.commit(_snap('3'));

      expect(stack.length, 3);
      expect(stack.current?.text, '3');
      expect(stack.undo()?.text, '2');
      expect(stack.undo()?.text, '1');
      expect(stack.undo(), isNull);
    });

    test(
      'recordManualEdit coalesces rapid single-char typing without overwriting baseline or discrete commits',
      () {
        final stack = LyricsEditorHistoryStack(
          manualEditCoalesceWindow: const Duration(milliseconds: 500),
        );
        final t0 = DateTime(2027, 1, 1, 12, 0, 0);
        stack.reset(_snap('a'));

        // First manual keystroke pushes a new entry (never overwrites baseline).
        expect(stack.recordManualEdit(_snap('ab'), now: t0), isTrue);
        expect(stack.length, 2);

        // Rapid consecutive keystrokes coalesce into the same manual entry.
        expect(
          stack.recordManualEdit(
            _snap('abc'),
            now: t0.add(const Duration(milliseconds: 100)),
          ),
          isFalse,
        );
        expect(stack.length, 2);
        expect(stack.current?.text, 'abc');

        // Pause beyond coalesce window starts a new entry.
        expect(
          stack.recordManualEdit(
            _snap('abcd'),
            now: t0.add(const Duration(milliseconds: 700)),
          ),
          isTrue,
        );
        expect(stack.length, 3);

        // Inserting a newline starts a new entry even within the window.
        expect(
          stack.recordManualEdit(
            _snap('abcd\n'),
            now: t0.add(const Duration(milliseconds: 750)),
          ),
          isTrue,
        );
        expect(stack.length, 4);

        // Multi-character paste starts a new entry even within the window.
        expect(
          stack.recordManualEdit(
            _snap('abcd\nhello world'),
            now: t0.add(const Duration(milliseconds: 800)),
          ),
          isTrue,
        );
        expect(stack.length, 5);

        // Discrete commit boundary is never overwritten by rapid typing afterward.
        expect(stack.commit(_snap('abcd\nformatted')), isTrue);
        expect(stack.length, 6);
        expect(
          stack.recordManualEdit(
            _snap('abcd\nformatted!'),
            now: t0.add(const Duration(milliseconds: 850)),
          ),
          isTrue,
        );
        expect(stack.length, 7);

        expect(stack.undo()?.text, 'abcd\nformatted');
        expect(stack.undo()?.text, 'abcd\nhello world');
        expect(stack.undo()?.text, 'abcd\n');
        expect(stack.undo()?.text, 'abcd');
        expect(stack.undo()?.text, 'abc');
        expect(stack.undo()?.text, 'a');
      },
    );

    test(
      'recordManualEdit does not coalesce same-length or multi-char replacements within window',
      () {
        final stack = LyricsEditorHistoryStack(
          manualEditCoalesceWindow: const Duration(milliseconds: 500),
        );
        final t0 = DateTime(2027, 1, 1, 12, 0, 0);
        stack.reset(_snap('hello'));

        // Start a coalesceable single-char typing burst.
        expect(stack.recordManualEdit(_snap('hello!'), now: t0), isTrue);
        expect(stack.length, 2);

        // Same-length replacement within window must push a new entry.
        expect(
          stack.recordManualEdit(
            _snap('world!'),
            now: t0.add(const Duration(milliseconds: 100)),
          ),
          isTrue,
        );
        expect(stack.length, 3);

        // Multi-character replacement whose net length delta is +1 must also push.
        expect(
          stack.recordManualEdit(
            _snap('goodbye'),
            now: t0.add(const Duration(milliseconds: 200)),
          ),
          isTrue,
        );
        expect(stack.length, 4);

        expect(stack.undo()?.text, 'world!');
        expect(stack.undo()?.text, 'hello!');
        expect(stack.undo()?.text, 'hello');
      },
    );

    test(
      'updateCurrentSelection breaks typing coalesce window and updateCurrentMetadata edits tip in place',
      () {
        final stack = LyricsEditorHistoryStack(
          manualEditCoalesceWindow: const Duration(milliseconds: 500),
        );
        final t0 = DateTime(2027, 1, 1, 12, 0, 0);
        stack.reset(_snap('hello'));

        expect(
          stack.recordManualEdit(
            _snap(
              'ahello',
            ).copyWith(selection: const TextSelection.collapsed(offset: 1)),
            now: t0,
          ),
          isTrue,
        );
        expect(stack.length, 2);

        // Moving cursor to end ends the coalesce window even within 500 ms.
        stack.updateCurrentSelection(const TextSelection.collapsed(offset: 6));
        expect(
          stack.recordManualEdit(
            _snap('ahellob'),
            now: t0.add(const Duration(milliseconds: 100)),
          ),
          isTrue,
        );
        expect(stack.length, 3);
        expect(stack.undo()?.text, 'ahello');
        expect(stack.undo()?.text, 'hello');

        // Updating metadata in place does not push a new undo entry.
        stack.updateCurrentMetadata(
          outputFormat: LyricOutputFormat.verbatimLrc,
          translationLayout: LyricTranslationLayout.slashInline,
        );
        expect(stack.canUndo, isFalse);
        expect(stack.current?.outputFormat, LyricOutputFormat.verbatimLrc);
        expect(
          stack.current?.translationLayout,
          LyricTranslationLayout.slashInline,
        );
      },
    );

    test('clampedSelection bounds out-of-range offsets safely', () {
      const snap = LyricsEditorSnapshot(
        text: 'hi',
        outputFormat: LyricOutputFormat.lineLrc,
        translationLayout: LyricTranslationLayout.none,
        selection: TextSelection(baseOffset: 10, extentOffset: 20),
      );
      expect(snap.clampedSelection(), const TextSelection.collapsed(offset: 2));
    });
  });
}
