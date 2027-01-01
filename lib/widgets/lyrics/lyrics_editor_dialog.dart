import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../models/lyric_task_item.dart';
import '../../providers/lyrics_provider.dart';
import '../../services/error_message_mapper.dart';
import '../../services/lyrics/lyrics_editor_history.dart';
import '../../services/lyrics/lyrics_io_service.dart';
import '../common/bragimint_snack_bar.dart';
import '../common/dialog_helpers.dart';
import 'lyrics_editor_toolbar.dart';

/// 离线查看、编辑、即时转换、偏移调整与导入保存本地歌词对话框。
class _LyricsEditorUndoIntent extends Intent {
  const _LyricsEditorUndoIntent();
}

class _LyricsEditorRedoIntent extends Intent {
  const _LyricsEditorRedoIntent();
}

class LyricsEditorDialog extends StatefulWidget {
  const LyricsEditorDialog({super.key, required this.item});

  final LyricTaskItem item;

  @override
  State<LyricsEditorDialog> createState() => _LyricsEditorDialogState();
}

class _LyricsEditorDialogState extends State<LyricsEditorDialog>
    with DeferredDialogLoadMixin {
  final TextEditingController _textController = TextEditingController();
  final TextEditingController _offsetController = TextEditingController();
  final FocusNode _offsetFocusNode = FocusNode();
  final UndoHistoryController _offsetUndoController = UndoHistoryController();

  LocalLyricInspection? _inspection;
  LocalLyricSource _activeSource = LocalLyricSource.embedded;
  final Map<LocalLyricSource, String> _draftBySource = {};
  final Map<LocalLyricSource, String> _initialDraftBySource = {};
  final Map<LocalLyricSource, bool> _warningBySource = {};
  final Map<LocalLyricSource, LyricsEditorHistoryStack> _historyBySource = {};
  late LyricOutputFormat _outputFormat;
  LyricTranslationLayout _translationLayout = LyricTranslationLayout.none;
  bool _isLoading = true;
  String? _loadErrorMessage;
  bool _isSaving = false;
  bool _isImporting = false;
  bool _isConfirmingDiscard = false;
  bool _hasDecodingWarning = false;
  bool _isApplyingProgrammaticEdit = false;
  bool _hadActiveComposing = false;
  bool _lastDirty = false;
  bool _lastCanUndo = false;
  bool _lastCanRedo = false;
  String _lastText = '';
  bool _hasContent = false;
  LyricSyncType _syncType = LyricSyncType.none;

  bool get _isBusy => _isSaving || _isImporting;

  LyricsEditorHistoryStack _historyFor(LocalLyricSource source) {
    return _historyBySource.putIfAbsent(source, LyricsEditorHistoryStack.new);
  }

  LyricsEditorHistoryStack get _activeHistory => _historyFor(_activeSource);

  bool get _canUndoActive => _activeHistory.canUndo;

  bool get _canRedoActive => _activeHistory.canRedo;

  bool get _hasUnsavedChanges {
    if (_isLoading || _loadErrorMessage != null) return false;
    if (_textController.text != (_initialDraftBySource[_activeSource] ?? '')) {
      return true;
    }
    return _draftBySource.entries.any(
      (entry) =>
          entry.key != _activeSource &&
          entry.value != (_initialDraftBySource[entry.key] ?? ''),
    );
  }

  LyricSaveTarget _effectiveSaveTarget(LyricsProvider provider) {
    final inspection = _inspection;
    final hasEmbedded = inspection?.embeddedText?.trim().isNotEmpty ?? false;
    final hasSidecar = inspection?.sidecarText?.trim().isNotEmpty ?? false;
    if (hasEmbedded && hasSidecar) {
      return _activeSource == LocalLyricSource.embedded
          ? LyricSaveTarget.embedded
          : LyricSaveTarget.sidecar;
    }
    return provider.saveTarget;
  }

  Timer? _classifyTimer;

  @override
  void runDeferredInitialLoad() => _loadLocalLyrics();

  @override
  void initState() {
    super.initState();
    final provider = context.read<LyricsProvider>();
    _outputFormat = provider.outputFormat;
    _textController.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _classifyTimer?.cancel();
    _textController.removeListener(_onTextChanged);
    _textController.dispose();
    _offsetController.dispose();
    _offsetFocusNode.dispose();
    _offsetUndoController.dispose();
    super.dispose();
  }

  void _applyEditorText(String text, {TextSelection? selection}) {
    _classifyTimer?.cancel();
    _isApplyingProgrammaticEdit = true;
    _hadActiveComposing = false;
    try {
      _lastText = text;
      _hasContent = text.trim().isNotEmpty;
      _syncType = context.read<LyricsProvider>().classifyLyricsText(text);
      final clampedSelection = LyricsEditorSnapshot.clampSelection(
        selection ?? TextSelection.collapsed(offset: text.length),
        text.length,
      );
      _textController.value = TextEditingValue(
        text: text,
        selection: clampedSelection,
      );
      _draftBySource[_activeSource] = text;
      _lastDirty = _hasUnsavedChanges;
      _lastCanUndo = _canUndoActive;
      _lastCanRedo = _canRedoActive;
    } finally {
      _isApplyingProgrammaticEdit = false;
    }
  }

  LyricsEditorSnapshot _buildSnapshot({
    required String text,
    required LyricOutputFormat outputFormat,
    required LyricTranslationLayout translationLayout,
    required bool hasDecodingWarning,
    TextSelection? selection,
  }) {
    return LyricsEditorSnapshot(
      text: text,
      outputFormat: outputFormat,
      translationLayout: translationLayout,
      selection: selection ?? TextSelection.collapsed(offset: text.length),
      hasDecodingWarning: hasDecodingWarning,
    );
  }

  void _applySnapshot(LyricsEditorSnapshot snapshot) {
    _outputFormat = snapshot.outputFormat;
    _translationLayout = snapshot.translationLayout;
    _hasDecodingWarning = snapshot.hasDecodingWarning;
    _warningBySource[_activeSource] = snapshot.hasDecodingWarning;
    _applyEditorText(snapshot.text, selection: snapshot.selection);
  }

  void _onTextChanged() {
    if (!mounted || _isApplyingProgrammaticEdit) return;
    final value = _textController.value;
    final text = value.text;
    final isComposing = value.composing.isValid && !value.composing.isCollapsed;
    final finishedComposing = _hadActiveComposing && !isComposing;
    _hadActiveComposing = isComposing;

    // Ignore cursor/selection-only updates to avoid redundant full parses,
    // while still recording IME commits whose final text matches the last
    // composing frame.
    if (text == _lastText && !finishedComposing) {
      if (_activeHistory.isInitialized) {
        _activeHistory.updateCurrentSelection(value.selection);
      }
      return;
    }
    _lastText = text;
    _draftBySource[_activeSource] = text;

    final provider = context.read<LyricsProvider>();
    final hasContent = text.trim().isNotEmpty;
    var nextSync = _syncType;
    var formatOrLayoutChanged = false;

    if (!hasContent) {
      _classifyTimer?.cancel();
      nextSync = LyricSyncType.none;
    } else if (text.length <=
        AppConstants.lyricsEditorClassifyDebounceThresholdChars) {
      _classifyTimer?.cancel();
      final detected = _detectSyncAndFormat(provider, text);
      nextSync = detected.syncType;
      if (detected.outputFormat != _outputFormat ||
          detected.translationLayout != _translationLayout) {
        _outputFormat = detected.outputFormat;
        _translationLayout = detected.translationLayout;
        formatOrLayoutChanged = true;
      }
    }

    if (!isComposing && _activeHistory.isInitialized) {
      _activeHistory.recordManualEdit(
        _buildSnapshot(
          text: text,
          outputFormat: _outputFormat,
          translationLayout: _translationLayout,
          hasDecodingWarning: _hasDecodingWarning,
          selection: value.selection,
        ),
      );
    }

    final nextDirty = _hasUnsavedChanges;
    final nextCanUndo = _canUndoActive;
    final nextCanRedo = _canRedoActive;
    final metaChanged =
        nextDirty != _lastDirty ||
        nextCanUndo != _lastCanUndo ||
        nextCanRedo != _lastCanRedo;

    if (!hasContent) {
      if (_hasContent || _syncType != LyricSyncType.none || metaChanged) {
        setState(() {
          _hasContent = false;
          _syncType = LyricSyncType.none;
          _lastDirty = nextDirty;
          _lastCanUndo = nextCanUndo;
          _lastCanRedo = nextCanRedo;
        });
      }
      return;
    }

    if (text.length <=
        AppConstants.lyricsEditorClassifyDebounceThresholdChars) {
      if (hasContent != _hasContent ||
          nextSync != _syncType ||
          formatOrLayoutChanged ||
          metaChanged) {
        setState(() {
          _hasContent = hasContent;
          _syncType = nextSync;
          _lastDirty = nextDirty;
          _lastCanUndo = nextCanUndo;
          _lastCanRedo = nextCanRedo;
        });
      }
      return;
    }

    if (hasContent != _hasContent || metaChanged) {
      setState(() {
        _hasContent = hasContent;
        _lastDirty = nextDirty;
        _lastCanUndo = nextCanUndo;
        _lastCanRedo = nextCanRedo;
      });
    }
    _classifyTimer?.cancel();
    _classifyTimer = Timer(
      AppConstants.lyricsEditorClassifyDebounceDuration,
      () {
        if (!mounted) return;
        final current = _textController.text;
        final detected = _detectSyncAndFormat(provider, current);
        final changed =
            detected.syncType != _syncType ||
            detected.outputFormat != _outputFormat ||
            detected.translationLayout != _translationLayout;
        if (changed) {
          setState(() {
            _syncType = detected.syncType;
            _outputFormat = detected.outputFormat;
            _translationLayout = detected.translationLayout;
          });
          if (_activeHistory.isInitialized) {
            _activeHistory.updateCurrentMetadata(
              outputFormat: _outputFormat,
              translationLayout: _translationLayout,
            );
          }
        }
      },
    );
  }

  ({
    LyricSyncType syncType,
    LyricOutputFormat outputFormat,
    LyricTranslationLayout translationLayout,
  })
  _detectSyncAndFormat(LyricsProvider provider, String text) {
    final syncType = provider.classifyLyricsText(text);
    if (syncType == LyricSyncType.none || syncType == LyricSyncType.plain) {
      return (
        syncType: syncType,
        outputFormat: _outputFormat,
        translationLayout: _translationLayout,
      );
    }
    return (
      syncType: syncType,
      outputFormat: provider.detectPreferredOutputFormat(text),
      translationLayout: provider.detectPreferredTranslationLayout(text),
    );
  }

  void _flushPendingFormatDetection(LyricsProvider provider, String text) {
    if (!(_classifyTimer?.isActive ?? false)) return;
    _classifyTimer?.cancel();
    final detected = _detectSyncAndFormat(provider, text);
    final changed =
        detected.syncType != _syncType ||
        detected.outputFormat != _outputFormat ||
        detected.translationLayout != _translationLayout;
    if (!changed) return;
    _syncType = detected.syncType;
    _outputFormat = detected.outputFormat;
    _translationLayout = detected.translationLayout;
    if (_activeHistory.isInitialized) {
      _activeHistory.updateCurrentMetadata(
        outputFormat: _outputFormat,
        translationLayout: _translationLayout,
      );
    }
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadLocalLyrics() async {
    final provider = context.read<LyricsProvider>();
    try {
      final inspection = await provider.inspectItemLyrics(widget.item.filePath);
      if (!mounted) return;
      final hasEmbedded =
          inspection.embeddedText != null &&
          inspection.embeddedText!.trim().isNotEmpty;
      final hasSidecar =
          inspection.sidecarText != null &&
          inspection.sidecarText!.trim().isNotEmpty;

      var initialSource = LocalLyricSource.embedded;
      var initialText = '';
      var initialWarning = false;

      if (hasEmbedded && hasSidecar) {
        final embeddedSync = provider.classifyLyricsText(
          inspection.embeddedText!,
        );
        final sidecarSync = provider.classifyLyricsText(
          inspection.sidecarText!,
        );
        if (sidecarSync.index > embeddedSync.index) {
          initialSource = LocalLyricSource.sidecar;
          initialText = inspection.sidecarText!;
          initialWarning = inspection.hasDecodingWarning;
        } else {
          initialSource = LocalLyricSource.embedded;
          initialText = inspection.embeddedText!;
          initialWarning = false;
        }
      } else if (hasEmbedded) {
        initialSource = LocalLyricSource.embedded;
        initialText = inspection.embeddedText!;
      } else if (hasSidecar) {
        initialSource = LocalLyricSource.sidecar;
        initialText = inspection.sidecarText!;
        initialWarning = inspection.hasDecodingWarning;
      }

      _historyBySource.clear();
      _draftBySource.clear();
      _warningBySource.clear();
      _initialDraftBySource[LocalLyricSource.embedded] =
          inspection.embeddedText ?? '';
      _initialDraftBySource[LocalLyricSource.sidecar] =
          inspection.sidecarText ?? '';
      if (hasEmbedded) {
        _draftBySource[LocalLyricSource.embedded] = inspection.embeddedText!;
        _warningBySource[LocalLyricSource.embedded] = false;
      }
      if (hasSidecar) {
        _draftBySource[LocalLyricSource.sidecar] = inspection.sidecarText!;
        _warningBySource[LocalLyricSource.sidecar] =
            inspection.hasDecodingWarning;
      }

      final detectedFormat = provider.detectPreferredOutputFormat(initialText);
      final detectedLayout = provider.detectPreferredTranslationLayout(
        initialText,
      );

      _activeSource = initialSource;
      _outputFormat = detectedFormat;
      _translationLayout = detectedLayout;
      _hasDecodingWarning = initialWarning;
      _historyFor(initialSource).reset(
        _buildSnapshot(
          text: initialText,
          outputFormat: detectedFormat,
          translationLayout: detectedLayout,
          hasDecodingWarning: initialWarning,
        ),
      );
      _applyEditorText(initialText);

      setState(() {
        _inspection = inspection;
        _loadErrorMessage = null;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context)!;
      final message = ErrorMessageMapper.format(error, l10n);
      setState(() {
        _isLoading = false;
        _loadErrorMessage = message;
      });
      BragiMintSnackBar.showFloating(context, message: message);
    }
  }

  void _retryLoad() {
    if (_isLoading || _isBusy) return;
    setState(() {
      _isLoading = true;
      _loadErrorMessage = null;
    });
    _loadLocalLyrics();
  }

  void _switchSource(LocalLyricSource source) {
    final inspection = _inspection;
    if (inspection == null ||
        source == _activeSource ||
        _isBusy ||
        _loadErrorMessage != null) {
      return;
    }
    _draftBySource[_activeSource] = _textController.text;
    _warningBySource[_activeSource] = _hasDecodingWarning;
    if (_activeHistory.isInitialized) {
      _activeHistory.updateCurrentSelection(_textController.selection);
    }

    final provider = context.read<LyricsProvider>();
    _activeSource = source;
    final targetHistory = _historyFor(source);
    if (!targetHistory.isInitialized) {
      final nextText =
          _draftBySource[source] ??
          (source == LocalLyricSource.embedded
              ? (inspection.embeddedText ?? '')
              : (inspection.sidecarText ?? ''));
      final nextWarning =
          _warningBySource[source] ??
          (source == LocalLyricSource.sidecar && inspection.hasDecodingWarning);
      final detectedFormat = provider.detectPreferredOutputFormat(nextText);
      final detectedLayout = provider.detectPreferredTranslationLayout(
        nextText,
      );
      targetHistory.reset(
        _buildSnapshot(
          text: nextText,
          outputFormat: detectedFormat,
          translationLayout: detectedLayout,
          hasDecodingWarning: nextWarning,
        ),
      );
    }

    _offsetController.clear();
    _applySnapshot(targetHistory.current!);
    setState(() {});
  }

  Future<void> _importFromFile() async {
    if (_isBusy || _isLoading || _loadErrorMessage != null) return;
    setState(() => _isImporting = true);
    final provider = context.read<LyricsProvider>();
    try {
      final loaded = await provider.pickAndReadExternalLyricFile();
      if (!mounted || loaded == null) return;
      final detectedFormat = provider.detectPreferredOutputFormat(loaded.text);
      final detectedLayout = provider.detectPreferredTranslationLayout(
        loaded.text,
      );
      final snapshot = _buildSnapshot(
        text: loaded.text,
        outputFormat: detectedFormat,
        translationLayout: detectedLayout,
        hasDecodingWarning: loaded.hasDecodingWarning,
      );
      _activeHistory.commit(snapshot);
      _applySnapshot(snapshot);
      setState(() {});
    } catch (error) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context)!;
      BragiMintSnackBar.showFloating(
        context,
        message: ErrorMessageMapper.format(error, l10n),
      );
    } finally {
      if (mounted) {
        setState(() => _isImporting = false);
      }
    }
  }

  void _onOutputFormatChanged(LyricOutputFormat nextFormat) {
    if (_isBusy || _isLoading || _loadErrorMessage != null) return;
    final provider = context.read<LyricsProvider>();
    final raw = _textController.text;
    _flushPendingFormatDetection(provider, raw);
    if (raw.trim().isNotEmpty &&
        provider.classifyLyricsText(raw) == LyricSyncType.plain) {
      return;
    }

    final result = raw.trim().isEmpty
        ? (text: raw, translationLayout: _translationLayout)
        : provider.formatLocalLyricsText(
            raw,
            outputFormat: nextFormat,
            translationLayout: _translationLayout,
            preserveDetectedWhenNone: true,
          );

    if (result.text == raw) {
      if (nextFormat == _outputFormat &&
          result.translationLayout == _translationLayout) {
        return;
      }
      _outputFormat = nextFormat;
      _translationLayout = result.translationLayout;
      if (_activeHistory.isInitialized) {
        _activeHistory.updateCurrentMetadata(
          outputFormat: nextFormat,
          translationLayout: result.translationLayout,
        );
      }
      setState(() {});
      return;
    }

    final snapshot = _buildSnapshot(
      text: result.text,
      outputFormat: nextFormat,
      translationLayout: result.translationLayout,
      hasDecodingWarning: _hasDecodingWarning,
    );
    _activeHistory.commit(snapshot);
    _applySnapshot(snapshot);
    setState(() {});
  }

  void _onTranslationLayoutChanged(LyricTranslationLayout nextLayout) {
    if (_isBusy || _isLoading || _loadErrorMessage != null) {
      return;
    }
    final provider = context.read<LyricsProvider>();
    final raw = _textController.text;
    _flushPendingFormatDetection(provider, raw);
    if (_outputFormat == LyricOutputFormat.ttml) {
      return;
    }
    if (raw.trim().isNotEmpty &&
        provider.classifyLyricsText(raw) == LyricSyncType.plain) {
      return;
    }

    final result = raw.trim().isEmpty
        ? (text: raw, translationLayout: nextLayout)
        : provider.formatLocalLyricsText(
            raw,
            outputFormat: _outputFormat,
            translationLayout: nextLayout,
          );

    if (result.text == raw) {
      if (result.translationLayout == _translationLayout) {
        return;
      }
      _translationLayout = result.translationLayout;
      if (_activeHistory.isInitialized) {
        _activeHistory.updateCurrentMetadata(
          translationLayout: result.translationLayout,
        );
      }
      setState(() {});
      return;
    }

    final snapshot = _buildSnapshot(
      text: result.text,
      outputFormat: _outputFormat,
      translationLayout: result.translationLayout,
      hasDecodingWarning: _hasDecodingWarning,
    );
    _activeHistory.commit(snapshot);
    _applySnapshot(snapshot);
    setState(() {});
  }

  bool _applyOffsetDelta(int deltaMs) {
    if (_isBusy || _isLoading || _loadErrorMessage != null || deltaMs == 0) {
      return false;
    }
    final l10n = AppLocalizations.of(context)!;
    final provider = context.read<LyricsProvider>();
    final raw = _textController.text;
    _flushPendingFormatDetection(provider, raw);
    final syncType = provider.classifyLyricsText(raw);
    if (syncType == LyricSyncType.none || syncType == LyricSyncType.plain) {
      BragiMintSnackBar.showFloating(
        context,
        message: l10n.lyricsEditorOffsetNoSynced,
      );
      return false;
    }
    final result = provider.shiftLocalLyricsText(
      raw,
      deltaMs,
      outputFormat: _outputFormat,
      translationLayout: _translationLayout,
    );
    final snapshot = _buildSnapshot(
      text: result.text,
      outputFormat: _outputFormat,
      translationLayout: result.translationLayout,
      hasDecodingWarning: _hasDecodingWarning,
    );
    _activeHistory.commit(snapshot);
    _applySnapshot(snapshot);
    setState(() {});
    BragiMintSnackBar.showFloating(
      context,
      message: l10n.lyricsEditorOffsetApplied(deltaMs),
    );
    return true;
  }

  void _applyCustomOffset() {
    final l10n = AppLocalizations.of(context)!;
    final parsed = int.tryParse(_offsetController.text.trim());
    if (parsed == null ||
        parsed == 0 ||
        parsed < -AppConstants.lyricOffsetMaxAbsMs ||
        parsed > AppConstants.lyricOffsetMaxAbsMs) {
      BragiMintSnackBar.showFloating(
        context,
        message: l10n.lyricsEditorOffsetInvalid(
          AppConstants.lyricOffsetMaxAbsMs,
        ),
      );
      return;
    }
    if (_applyOffsetDelta(parsed)) {
      _offsetController.clear();
    }
  }

  void _undo() {
    if (_isBusy || _isLoading || _loadErrorMessage != null) return;
    final previous = _activeHistory.undo();
    if (previous == null) return;
    _applySnapshot(previous);
    setState(() {});
  }

  void _redo() {
    if (_isBusy || _isLoading || _loadErrorMessage != null) return;
    final next = _activeHistory.redo();
    if (next == null) return;
    _applySnapshot(next);
    setState(() {});
  }

  Future<void> _save() async {
    final content = _textController.text;
    if (_isBusy ||
        _isLoading ||
        _loadErrorMessage != null ||
        content.trim().isEmpty) {
      return;
    }
    setState(() => _isSaving = true);
    final provider = context.read<LyricsProvider>();
    final l10n = AppLocalizations.of(context)!;
    final navigator = Navigator.of(context);
    final effectiveTarget = _effectiveSaveTarget(provider);
    try {
      final saved = await provider.saveRawLyricsToItem(
        widget.item.filePath,
        content,
        saveTarget: effectiveTarget,
        outputFormat: _outputFormat,
      );
      if (!mounted) return;
      if (!saved) {
        setState(() => _isSaving = false);
        BragiMintSnackBar.showFloating(
          context,
          message: l10n.errorOperationFailed,
        );
        return;
      }
      final savedSource = _activeSource;
      _initialDraftBySource[savedSource] = content;
      _draftBySource[savedSource] = content;
      if (effectiveTarget == LyricSaveTarget.both) {
        for (final source in LocalLyricSource.values) {
          _initialDraftBySource[source] = content;
          _draftBySource[source] = content;
        }
      }
      final currentInspection = _inspection;
      final hadDualCarriers =
          (currentInspection?.embeddedText?.trim().isNotEmpty ?? false) &&
          (currentInspection?.sidecarText?.trim().isNotEmpty ?? false);
      if (currentInspection != null) {
        _inspection = provider.buildInspectionAfterSave(
          currentInspection: currentInspection,
          filePath: widget.item.filePath,
          content: content,
          effectiveTarget: effectiveTarget,
          outputFormat: _outputFormat,
          syncType: _syncType,
          savedSidecarTab: savedSource == LocalLyricSource.sidecar,
          hasDecodingWarning: _hasDecodingWarning,
        );
      }
      final otherSource = savedSource == LocalLyricSource.embedded
          ? LocalLyricSource.sidecar
          : LocalLyricSource.embedded;
      final hasOtherUnsaved =
          hadDualCarriers &&
          effectiveTarget != LyricSaveTarget.both &&
          _draftBySource.containsKey(otherSource) &&
          _draftBySource[otherSource] !=
              (_initialDraftBySource[otherSource] ?? '');
      if (hasOtherUnsaved) {
        _isSaving = false;
        _switchSource(otherSource);
        BragiMintSnackBar.showFloating(
          context,
          message: l10n.lyricsAppliedSuccess(widget.item.displayTitle),
        );
        return;
      }
      BragiMintSnackBar.showFloating(
        context,
        message: l10n.lyricsAppliedSuccess(widget.item.displayTitle),
        coversWindow: false,
      );
      navigator.pop();
    } catch (error) {
      if (!mounted) return;
      if (error is LyricPartialSaveException && error.embeddedSaved) {
        _initialDraftBySource[LocalLyricSource.embedded] = content;
        _draftBySource[LocalLyricSource.embedded] = content;
        final currentInspection = _inspection;
        if (currentInspection != null) {
          _inspection = provider.buildInspectionAfterSave(
            currentInspection: currentInspection,
            filePath: widget.item.filePath,
            content: content,
            effectiveTarget: LyricSaveTarget.embedded,
            outputFormat: _outputFormat,
            syncType: _syncType,
            savedSidecarTab: false,
            hasDecodingWarning: _hasDecodingWarning,
          );
        }
      }
      setState(() => _isSaving = false);
      BragiMintSnackBar.showFloating(
        context,
        message: ErrorMessageMapper.format(error, l10n),
      );
    }
  }

  Future<void> _confirmClose() async {
    if (_isBusy || _isConfirmingDiscard) return;
    if (!_hasUnsavedChanges) {
      Navigator.of(context).pop();
      return;
    }
    _isConfirmingDiscard = true;
    try {
      final shouldDiscard = await confirmDiscardChanges(
        context,
        AppLocalizations.of(context)!,
      );
      if (shouldDiscard && mounted) Navigator.of(context).pop();
    } finally {
      _isConfirmingDiscard = false;
    }
  }

  String _syncLabel(AppLocalizations l10n, LyricSyncType type) {
    return switch (type) {
      LyricSyncType.none => l10n.lyricsSyncNone,
      LyricSyncType.plain => l10n.lyricsSyncPlain,
      LyricSyncType.line => l10n.lyricsSyncLine,
      LyricSyncType.verbatim => l10n.lyricsSyncVerbatim,
    };
  }

  Map<ShortcutActivator, Intent> _buildEditorShortcuts() {
    final isMacOS = defaultTargetPlatform == TargetPlatform.macOS;
    return <ShortcutActivator, Intent>{
      SingleActivator(
        LogicalKeyboardKey.keyZ,
        control: !isMacOS,
        meta: isMacOS,
      ): const _LyricsEditorUndoIntent(),
      SingleActivator(
        LogicalKeyboardKey.keyY,
        control: !isMacOS,
        meta: isMacOS,
      ): const _LyricsEditorRedoIntent(),
      SingleActivator(
        LogicalKeyboardKey.keyZ,
        control: !isMacOS,
        meta: isMacOS,
        shift: true,
      ): const _LyricsEditorRedoIntent(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasEmbedded =
        _inspection?.embeddedText != null &&
        _inspection!.embeddedText!.trim().isNotEmpty;
    final hasSidecar =
        _inspection?.sidecarText != null &&
        _inspection!.sidecarText!.trim().isNotEmpty;
    final syncType = _syncType;
    final hasLoadError = _loadErrorMessage != null;
    final canEdit = !_isLoading && !_isBusy && !hasLoadError;
    final canSave = canEdit && _hasContent;

    final provider = context.watch<LyricsProvider>();
    final targetLabel = switch (_effectiveSaveTarget(provider)) {
      LyricSaveTarget.embedded => l10n.lyricsSaveTargetEmbedded,
      LyricSaveTarget.sidecar => l10n.lyricsSaveTargetSidecar,
      LyricSaveTarget.both => l10n.lyricsSaveTargetBoth,
    };

    return PopScope(
      canPop: !_isBusy && !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmClose();
      },
      child: Shortcuts(
        shortcuts: _buildEditorShortcuts(),
        child: Actions(
          actions: <Type, Action<Intent>>{
            _LyricsEditorUndoIntent: CallbackAction<_LyricsEditorUndoIntent>(
              onInvoke: (_) {
                if (_offsetFocusNode.hasFocus) {
                  _offsetUndoController.undo();
                } else if (canEdit && _canUndoActive) {
                  _undo();
                }
                return null;
              },
            ),
            _LyricsEditorRedoIntent: CallbackAction<_LyricsEditorRedoIntent>(
              onInvoke: (_) {
                if (_offsetFocusNode.hasFocus) {
                  _offsetUndoController.redo();
                } else if (canEdit && _canRedoActive) {
                  _redo();
                }
                return null;
              },
            ),
          },
          child: Dialog(
            insetPadding: const EdgeInsets.all(
              AppConstants.dialogHorizontalPadding,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppConstants.metadataDialogMaxWidth,
                maxHeight: AppConstants.metadataDialogMaxHeight,
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppConstants.dialogPadding),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.lyricsEditorTitle,
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: AppConstants.spacingTiny),
                              Text(
                                widget.item.displayTitle,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.close,
                          onPressed: _isBusy ? null : _confirmClose,
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppConstants.spacingMediumSmall),
                    LyricsEditorToolbar(
                      hasDualSources: hasEmbedded && hasSidecar,
                      activeSource: _activeSource,
                      outputFormat: _outputFormat,
                      translationLayout: _translationLayout,
                      canEdit: canEdit,
                      canSave: canSave,
                      canUndo: _canUndoActive,
                      canRedo: _canRedoActive,
                      offsetController: _offsetController,
                      offsetFocusNode: _offsetFocusNode,
                      offsetUndoController: _offsetUndoController,
                      onSwitchSource: _switchSource,
                      onImportFile: _importFromFile,
                      onOutputFormatChanged: _onOutputFormatChanged,
                      onTranslationLayoutChanged: _onTranslationLayoutChanged,
                      onUndo: _undo,
                      onRedo: _redo,
                      onApplyOffsetDelta: _applyOffsetDelta,
                      onApplyCustomOffset: _applyCustomOffset,
                    ),
                    if (_hasDecodingWarning) ...[
                      const SizedBox(height: AppConstants.spacingSmall),
                      const LyricsEditorDecodingWarningBanner(),
                    ],
                    const SizedBox(height: AppConstants.spacingMediumSmall),
                    Expanded(
                      child: _isLoading
                          ? const Center(child: CircularProgressIndicator())
                          : hasLoadError
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.error_outline,
                                    size: AppConstants.iconSizeDefault,
                                    color: scheme.error,
                                  ),
                                  const SizedBox(
                                    height: AppConstants.spacingSmall,
                                  ),
                                  Text(
                                    _loadErrorMessage!,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(
                                    height: AppConstants.spacingMediumSmall,
                                  ),
                                  FilledButton.tonalIcon(
                                    onPressed: _retryLoad,
                                    icon: const Icon(Icons.refresh),
                                    label: Text(l10n.retry),
                                  ),
                                ],
                              ),
                            )
                          : TextField(
                              controller: _textController,
                              enabled: canEdit,
                              expands: true,
                              maxLines: null,
                              minLines: null,
                              textAlignVertical: TextAlignVertical.top,
                              style: theme.textTheme.bodySmall?.copyWith(
                                height: 1.5,
                              ),
                              decoration: InputDecoration(
                                hintText: l10n.lyricsEditorEmptyHint,
                                filled: true,
                                fillColor: scheme.surfaceContainerLowest,
                                contentPadding: const EdgeInsets.all(
                                  AppConstants.spacingMediumSmall,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(
                                    AppConstants.borderRadiusMedium,
                                  ),
                                  borderSide: BorderSide(
                                    color: scheme.outlineVariant.withValues(
                                      alpha: 0.6,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(height: AppConstants.spacingMedium),
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: AppConstants.spacingSmall,
                        runSpacing: AppConstants.spacingSmall,
                        children: [
                          Chip(
                            label: Text(_syncLabel(l10n, syncType)),
                            visualDensity: VisualDensity.compact,
                          ),
                          Wrap(
                            spacing: AppConstants.spacingSmall,
                            runSpacing: AppConstants.spacingSmall,
                            children: [
                              TextButton(
                                onPressed: _isBusy ? null : _confirmClose,
                                child: Text(l10n.cancel),
                              ),
                              FilledButton.icon(
                                onPressed: canSave ? _save : null,
                                icon: const Icon(Icons.save_outlined),
                                label: Text(
                                  l10n.lyricsEditorSaveToTarget(targetLabel),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
