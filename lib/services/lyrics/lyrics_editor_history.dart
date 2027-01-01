import 'package:flutter/widgets.dart' show TextSelection, immutable;

import '../../constants.dart';

/// Immutable snapshot of a single lyric source's editor state.
@immutable
class LyricsEditorSnapshot {
  const LyricsEditorSnapshot({
    required this.text,
    required this.outputFormat,
    required this.translationLayout,
    this.selection = const TextSelection.collapsed(offset: -1),
    this.hasDecodingWarning = false,
  });

  final String text;
  final LyricOutputFormat outputFormat;
  final LyricTranslationLayout translationLayout;
  final TextSelection selection;
  final bool hasDecodingWarning;

  /// Returns true when the semantic document state (excluding cursor/selection)
  /// matches [other].
  bool hasSameContentAs(LyricsEditorSnapshot other) {
    return text == other.text &&
        outputFormat == other.outputFormat &&
        translationLayout == other.translationLayout &&
        hasDecodingWarning == other.hasDecodingWarning;
  }

  /// Clamps [selection] within `0..textLength`, falling back to the end of text
  /// when [selection] is invalid.
  static TextSelection clampSelection(TextSelection selection, int textLength) {
    if (!selection.isValid) {
      return TextSelection.collapsed(offset: textLength);
    }
    return TextSelection(
      baseOffset: selection.baseOffset.clamp(0, textLength),
      extentOffset: selection.extentOffset.clamp(0, textLength),
      affinity: selection.affinity,
      isDirectional: selection.isDirectional,
    );
  }

  /// Returns a [TextSelection] clamped within `0..text.length`.
  TextSelection clampedSelection() => clampSelection(selection, text.length);

  LyricsEditorSnapshot copyWith({
    String? text,
    LyricOutputFormat? outputFormat,
    LyricTranslationLayout? translationLayout,
    TextSelection? selection,
    bool? hasDecodingWarning,
  }) {
    return LyricsEditorSnapshot(
      text: text ?? this.text,
      outputFormat: outputFormat ?? this.outputFormat,
      translationLayout: translationLayout ?? this.translationLayout,
      selection: selection ?? this.selection,
      hasDecodingWarning: hasDecodingWarning ?? this.hasDecodingWarning,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is LyricsEditorSnapshot &&
            other.text == text &&
            other.outputFormat == outputFormat &&
            other.translationLayout == translationLayout &&
            other.selection == selection &&
            other.hasDecodingWarning == hasDecodingWarning;
  }

  @override
  int get hashCode => Object.hash(
    text,
    outputFormat,
    translationLayout,
    selection,
    hasDecodingWarning,
  );
}

/// Bounded undo/redo history stack for a single local lyric source.
///
/// Covers both discrete actions (format conversion, translation layout
/// conversion, time offset, file import) and coalesced manual typing edits.
class LyricsEditorHistoryStack {
  LyricsEditorHistoryStack({
    this.maxEntries = AppConstants.lyricsEditorMaxHistoryEntries,
    this.manualEditCoalesceWindow =
        AppConstants.lyricsEditorManualEditCoalesceWindow,
  }) : assert(maxEntries >= 2);

  final int maxEntries;
  final Duration manualEditCoalesceWindow;

  final List<LyricsEditorSnapshot> _entries = [];
  int _index = -1;
  bool _tipIsCoalesceableManualEdit = false;
  DateTime? _lastManualEditAt;

  bool get isInitialized => _index >= 0;

  bool get canUndo => _index > 0;

  bool get canRedo => _index >= 0 && _index < _entries.length - 1;

  int get length => _entries.length;

  int get currentIndex => _index;

  LyricsEditorSnapshot? get current => _index >= 0 ? _entries[_index] : null;

  /// Initializes or resets the stack with [initial] as the sole baseline entry.
  void reset(LyricsEditorSnapshot initial) {
    _entries
      ..clear()
      ..add(initial);
    _index = 0;
    _tipIsCoalesceableManualEdit = false;
    _lastManualEditAt = null;
  }

  /// Updates the cursor/selection stored on the active snapshot without
  /// creating a new history entry, and ends any active typing coalesce window
  /// so edits after a cursor jump become a separate undo step.
  void updateCurrentSelection(TextSelection selection) {
    if (_index < 0) return;
    final tip = _entries[_index];
    if (tip.selection == selection) return;
    _entries[_index] = tip.copyWith(selection: selection);
    _tipIsCoalesceableManualEdit = false;
    _lastManualEditAt = null;
  }

  /// Updates the format/layout metadata on the active snapshot in place
  /// without pushing a new undo entry (used for no-op label changes or
  /// debounced format re-detection).
  void updateCurrentMetadata({
    LyricOutputFormat? outputFormat,
    LyricTranslationLayout? translationLayout,
  }) {
    if (_index < 0) return;
    final tip = _entries[_index];
    final nextFormat = outputFormat ?? tip.outputFormat;
    final nextLayout = translationLayout ?? tip.translationLayout;
    if (tip.outputFormat == nextFormat && tip.translationLayout == nextLayout) {
      return;
    }
    _entries[_index] = tip.copyWith(
      outputFormat: nextFormat,
      translationLayout: nextLayout,
    );
  }

  /// Commits a discrete, non-coalesceable operation (conversion, offset, import).
  /// Returns true if a new history entry was pushed.
  bool commit(LyricsEditorSnapshot next) {
    if (_index < 0) {
      reset(next);
      return true;
    }
    if (_entries[_index].hasSameContentAs(next)) {
      _entries[_index] = next;
      _tipIsCoalesceableManualEdit = false;
      _lastManualEditAt = null;
      return false;
    }
    _push(next);
    _tipIsCoalesceableManualEdit = false;
    _lastManualEditAt = null;
    return true;
  }

  /// Records a manual text edit. Rapid single-character insertions/deletions
  /// without newlines within [manualEditCoalesceWindow] coalesce into the
  /// current manual entry, while never overwriting the baseline, discrete
  /// commits, or multi-character / same-length replacements.
  bool recordManualEdit(LyricsEditorSnapshot next, {DateTime? now}) {
    final timestamp = now ?? DateTime.now();
    if (_index < 0) {
      reset(next);
      return true;
    }
    final prev = _entries[_index];
    if (prev.hasSameContentAs(next)) {
      _entries[_index] = next;
      return false;
    }

    final isWithinWindow =
        _tipIsCoalesceableManualEdit &&
        _index > 0 &&
        _index == _entries.length - 1 &&
        _lastManualEditAt != null &&
        timestamp.difference(_lastManualEditAt!) <= manualEditCoalesceWindow;

    final isSmallSingleStep = _isSingleCharStepWithoutNewline(
      prev.text,
      next.text,
      next.selection,
    );

    if (isWithinWindow && isSmallSingleStep) {
      _entries[_index] = next;
      _lastManualEditAt = timestamp;
      return false;
    }

    _push(next);
    _tipIsCoalesceableManualEdit = isSmallSingleStep;
    _lastManualEditAt = timestamp;
    return true;
  }

  /// Steps backward to the previous snapshot, or returns null when unavailable.
  LyricsEditorSnapshot? undo() {
    if (!canUndo) return null;
    _index--;
    _tipIsCoalesceableManualEdit = false;
    _lastManualEditAt = null;
    return _entries[_index];
  }

  /// Steps forward to the next snapshot, or returns null when unavailable.
  LyricsEditorSnapshot? redo() {
    if (!canRedo) return null;
    _index++;
    _tipIsCoalesceableManualEdit = false;
    _lastManualEditAt = null;
    return _entries[_index];
  }

  void _push(LyricsEditorSnapshot snapshot) {
    if (_index < _entries.length - 1) {
      _entries.removeRange(_index + 1, _entries.length);
    }
    _entries.add(snapshot);
    if (_entries.length > maxEntries) {
      final overflow = _entries.length - maxEntries;
      _entries.removeRange(0, overflow);
    }
    _index = _entries.length - 1;
  }

  static bool _isSingleCharStepWithoutNewline(
    String prev,
    String next,
    TextSelection nextSelection,
  ) {
    if (!nextSelection.isCollapsed) return false;
    if ((next.length - prev.length).abs() != 1) return false;

    final minLen = prev.length < next.length ? prev.length : next.length;
    var prefix = 0;
    while (prefix < minLen &&
        prev.codeUnitAt(prefix) == next.codeUnitAt(prefix)) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < minLen - prefix &&
        prev.codeUnitAt(prev.length - 1 - suffix) ==
            next.codeUnitAt(next.length - 1 - suffix)) {
      suffix++;
    }

    final removedLen = prev.length - prefix - suffix;
    final insertedLen = next.length - prefix - suffix;
    if (removedLen == 0 && insertedLen == 1) {
      return next.codeUnitAt(prefix) != 0x0A;
    }
    if (insertedLen == 0 && removedLen == 1) {
      return prev.codeUnitAt(prefix) != 0x0A;
    }
    return false;
  }
}
