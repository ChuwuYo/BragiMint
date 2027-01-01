import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../models/lyric_document.dart';
import '../../models/lyric_task_item.dart';
import '../../providers/lyrics_provider.dart';
import '../../services/error_message_mapper.dart';
import '../../services/lyrics/lyric_source_registry.dart';
import '../../services/lyrics/lyrics_source.dart';
import '../common/bragimint_snack_bar.dart';
import '../common/dialog_helpers.dart';
import '../common/search_split_dialog_shell.dart';

typedef SaveLyricTextFileCallback =
    Future<String?> Function({
      required String fileName,
      required String content,
      String? dialogTitle,
      String? initialDirectory,
      List<String>? allowedExtensions,
    });

/// 单曲手动搜词、候选切换、预览应用与另存下载对话框。
class LyricsSearchDialog extends StatefulWidget {
  const LyricsSearchDialog({super.key, required this.item, this.saveTextFile});

  final LyricTaskItem item;
  final SaveLyricTextFileCallback? saveTextFile;

  @override
  State<LyricsSearchDialog> createState() => _LyricsSearchDialogState();
}

class _LyricsSearchDialogState extends State<LyricsSearchDialog>
    with DeferredDialogLoadMixin {
  late final TextEditingController _keywordController;
  late final String _initialKeyword;
  LyricSearchSnapshot? _snapshot;
  bool _isSearching = true;
  LyricMatchResult? _selected;
  LyricDocument? _previewDocument;
  bool _isLoadingPreview = false;
  bool _isSaving = false;
  bool _isConfirmingDiscard = false;
  int _searchSeq = 0;
  int _previewSeq = 0;
  bool _hasUserModifiedSelection = false;
  bool _userHasManuallySelected = false;
  bool _lastDirty = false;
  bool _isKeywordEmpty = false;
  bool _showEmptyKeywordError = false;

  List<LyricMatchResult> get _candidates => _snapshot?.candidates ?? const [];
  Set<LyricSourceId> get _failedSources =>
      _snapshot?.failedSources ?? const <LyricSourceId>{};
  int get _activeSourceCount => _snapshot?.activeSources.length ?? 0;
  bool get _allSourcesFailed => _snapshot?.allSourcesFailed ?? false;
  bool get _hasSettledSource {
    final snapshot = _snapshot;
    return snapshot != null &&
        (snapshot.fetchedSources.isNotEmpty ||
            snapshot.failedSources.isNotEmpty);
  }

  bool get _hasUnsavedChanges =>
      !_isSaving &&
      (_keywordController.text.trim() != _initialKeyword ||
          _hasUserModifiedSelection);

  LyricTaskItem? _cachedPreviewItem;
  LyricDocument? _cachedPreviewDoc;
  LyricSourceId? _cachedPreviewSourceId;
  LyricFormatOptions? _cachedPreviewOptions;
  String? _cachedPreviewText;

  @override
  void initState() {
    super.initState();
    _initialKeyword = [
      widget.item.displayTitle.trim(),
      ...widget.item.artists.map((a) => a.trim()).take(2),
    ].where((s) => s.isNotEmpty).join(' ');
    _keywordController = TextEditingController(text: _initialKeyword)
      ..addListener(_onKeywordChanged);
    _isKeywordEmpty = _initialKeyword.isEmpty;
  }

  void _onKeywordChanged() {
    if (!mounted) return;
    final nextDirty = _hasUnsavedChanges;
    final nextEmpty = _keywordController.text.trim().isEmpty;
    final clearError = !nextEmpty && _showEmptyKeywordError;
    if (nextDirty != _lastDirty || nextEmpty != _isKeywordEmpty || clearError) {
      setState(() {
        _lastDirty = nextDirty;
        _isKeywordEmpty = nextEmpty;
        if (clearError) {
          _showEmptyKeywordError = false;
        }
      });
    }
  }

  @override
  void runDeferredInitialLoad() => _runSearch(useStructuredMetadata: true);

  @override
  void dispose() {
    _keywordController.removeListener(_onKeywordChanged);
    _keywordController.dispose();
    super.dispose();
  }

  Future<void> _runSearch({bool useStructuredMetadata = false}) async {
    if (_isSaving) return;
    final trimmed = _keywordController.text.trim();
    if (!useStructuredMetadata && trimmed.isEmpty) {
      setState(() => _showEmptyKeywordError = true);
      return;
    }
    final requestSeq = ++_searchSeq;
    _previewSeq++;
    setState(() {
      _showEmptyKeywordError = false;
      _isSearching = true;
      _snapshot = null;
      _selected = null;
      _previewDocument = null;
      _isLoadingPreview = false;
      _userHasManuallySelected = false;
    });
    final provider = context.read<LyricsProvider>();
    final customKeyword = useStructuredMetadata || trimmed == _initialKeyword
        ? null
        : trimmed;
    if (customKeyword != null) _hasUserModifiedSelection = true;
    try {
      await provider.searchCandidatesForItem(
        widget.item,
        customKeyword: customKeyword,
        onSnapshot: (snapshot) => _applySearchSnapshot(requestSeq, snapshot),
      );
      if (!mounted || requestSeq != _searchSeq) return;
      if (_isSearching) {
        setState(() => _isSearching = false);
      }
    } catch (error) {
      if (!mounted || requestSeq != _searchSeq) return;
      final l10n = AppLocalizations.of(context)!;
      _previewSeq++;
      setState(() {
        _snapshot = null;
        _isSearching = false;
        _selected = null;
        _previewDocument = null;
        _isLoadingPreview = false;
        _userHasManuallySelected = false;
      });
      BragiMintSnackBar.showFloating(
        context,
        message: ErrorMessageMapper.format(error, l10n),
      );
    }
  }

  void _applySearchSnapshot(int requestSeq, LyricSearchSnapshot snapshot) {
    if (!mounted || requestSeq != _searchSeq) return;
    setState(() {
      _snapshot = snapshot;
      _isSearching = snapshot.isSearching;
    });
    _syncAutoSelection();
  }

  void _syncAutoSelection() {
    if (!mounted || _isSaving || _userHasManuallySelected) return;
    final candidates = _snapshot?.candidates ?? const [];
    if (candidates.isEmpty) return;
    final top = candidates.first;
    if (_selected == top) return;
    unawaited(_selectCandidate(top));
  }

  void _handleCandidateTap(LyricMatchResult match) {
    if (_isSaving) return;
    setState(() {
      _userHasManuallySelected = true;
      if (_selected != match) {
        _hasUserModifiedSelection = true;
      }
    });
    unawaited(_selectCandidate(match));
  }

  Future<void> _selectCandidate(LyricMatchResult match) async {
    if (_isSaving) return;
    final requestSeq = ++_previewSeq;
    setState(() {
      _selected = match;
      _previewDocument = null;
      _isLoadingPreview = true;
    });
    final provider = context.read<LyricsProvider>();
    LyricDocument? doc;
    try {
      doc = await provider.fetchCandidateDocument(match.candidate);
    } catch (_) {
      doc = null;
    }
    if (!mounted || requestSeq != _previewSeq) return;
    setState(() {
      _previewDocument = doc;
      _isLoadingPreview = false;
    });
  }

  Future<void> _downloadSelected() async {
    final doc = _previewDocument;
    final selected = _selected;
    if (doc == null || doc.isEmpty || selected == null || _isSaving) return;
    setState(() => _isSaving = true);
    final provider = context.read<LyricsProvider>();
    final l10n = AppLocalizations.of(context)!;
    try {
      final savedPath = await provider.exportPreviewLyrics(
        doc,
        item: widget.item,
        sourceId: selected.candidate.sourceId,
        dialogTitle: l10n.lyricsDownloadDialogTitle,
        saveTextFile: widget.saveTextFile,
      );
      if (!mounted) return;
      setState(() => _isSaving = false);
      _syncAutoSelection();
      if (savedPath != null && savedPath.isNotEmpty) {
        BragiMintSnackBar.showFloating(
          context,
          message: l10n.lyricsDownloadSuccess(p.basename(savedPath)),
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      _syncAutoSelection();
      BragiMintSnackBar.showFloating(
        context,
        message: ErrorMessageMapper.format(error, l10n),
      );
    }
  }

  Future<void> _applySelected() async {
    final doc = _previewDocument;
    final selected = _selected;
    if (doc == null || selected == null || _isSaving) return;
    setState(() => _isSaving = true);
    final provider = context.read<LyricsProvider>();
    final l10n = AppLocalizations.of(context)!;
    final navigator = Navigator.of(context);
    try {
      final applied = await provider.applyDocumentToItem(
        widget.item.filePath,
        doc,
        sourceId: selected.candidate.sourceId,
        score: selected.score,
      );
      if (!mounted) return;
      if (!applied) {
        setState(() => _isSaving = false);
        _syncAutoSelection();
        BragiMintSnackBar.showFloating(
          context,
          message: l10n.errorOperationFailed,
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
      debugPrint('Error applying lyrics for ${widget.item.filePath}: $error');
      if (!mounted) return;
      setState(() => _isSaving = false);
      _syncAutoSelection();
      BragiMintSnackBar.showFloating(
        context,
        message: ErrorMessageMapper.format(error, l10n),
      );
    }
  }

  Future<void> _confirmClose() async {
    if (_isSaving || _isConfirmingDiscard) return;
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final formatOptions = context.select<LyricsProvider, LyricFormatOptions>(
      (p) => p.formatOptions,
    );

    return PopScope(
      canPop: !_isSaving && !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmClose();
      },
      child: SearchSplitDialogShell(
        title: l10n.lyricsSearchDialogTitle,
        closeTooltip: l10n.close,
        onClose: _isSaving ? null : _confirmClose,
        maxWidth: AppConstants.metadataDialogMaxWidth,
        maxHeight: AppConstants.metadataDialogMaxHeight,
        keywordController: _keywordController,
        keywordHint: l10n.lyricsSearchKeywordHint,
        keywordErrorText: _showEmptyKeywordError
            ? l10n.lyricsSearchKeywordRequired
            : null,
        searchActionLabel: l10n.lyricsSearchAction,
        isBusy: _isSaving,
        isSearching: _isSearching,
        allowSearchWhileSearching: _hasSettledSource,
        isKeywordEmpty: _isKeywordEmpty,
        onSearch: () => _runSearch(),
        subHeader:
            _failedSources.isNotEmpty && !_isSearching && !_allSourcesFailed
            ? Padding(
                padding: const EdgeInsets.only(top: AppConstants.spacingSmall),
                child: Text(
                  l10n.lyricsSearchPartialFailed(
                    _failedSources.length,
                    _activeSourceCount,
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            : null,
        resultsPane: _buildResultsPane(context, l10n, theme, scheme),
        previewPane: _buildPreviewPane(context, l10n, formatOptions),
        footer: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppConstants.spacingSmall,
            runSpacing: AppConstants.spacingSmall,
            children: [
              OutlinedButton.icon(
                onPressed:
                    _previewDocument != null &&
                        _previewDocument!.isNotEmpty &&
                        !_isSaving
                    ? _downloadSelected
                    : null,
                icon: const Icon(Icons.download_outlined),
                label: Text(l10n.lyricsDownloadFile),
              ),
              Wrap(
                spacing: AppConstants.spacingSmall,
                runSpacing: AppConstants.spacingSmall,
                children: [
                  TextButton(
                    onPressed: _isSaving ? null : _confirmClose,
                    child: Text(l10n.cancel),
                  ),
                  FilledButton.icon(
                    onPressed:
                        _previewDocument != null &&
                            _previewDocument!.isNotEmpty &&
                            !_isSaving
                        ? _applySelected
                        : null,
                    icon: const Icon(Icons.check),
                    label: Text(l10n.lyricsApplyAndSave),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResultsPane(
    BuildContext context,
    AppLocalizations l10n,
    ThemeData theme,
    ColorScheme scheme,
  ) {
    final candidates = _candidates;
    if (_isSearching && candidates.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (candidates.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppConstants.spacingMedium),
          child: Text(
            _allSourcesFailed
                ? l10n.lyricsSearchAllFailed
                : l10n.lyricsSearchEmpty,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final itemIndexByKey = <Key, int>{
      for (var i = 0; i < candidates.length; i++)
        ValueKey((
          candidates[i].candidate.sourceId,
          candidates[i].candidate.id,
        )): i,
    };
    final list = ListView.separated(
      findItemIndexCallback: (key) => itemIndexByKey[key],
      itemCount: candidates.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final match = candidates[index];
        final candidate = match.candidate;
        final isSelected = _selected == match;
        final detail = _candidateDetail(candidate);
        return ListTile(
          key: ValueKey((candidate.sourceId, candidate.id)),
          dense: true,
          isThreeLine: detail.isNotEmpty,
          selected: isSelected,
          selectedColor: scheme.primary,
          title: Text(
            candidate.title,
            style: isSelected
                ? const TextStyle(fontWeight: FontWeight.w600)
                : null,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  if (candidate.artists.isNotEmpty)
                    candidate.artists.join(' / '),
                  LyricSourceRegistry.labelOf(candidate.sourceId, l10n),
                  '${(match.score * 100).round()}%',
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (detail.isNotEmpty)
                Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          ),
          onTap: _isSaving ? null : () => _handleCandidateTap(match),
        );
      },
    );
    return Column(
      children: [
        if (_isSearching) const LinearProgressIndicator(minHeight: 2),
        Expanded(child: list),
      ],
    );
  }

  String _resolvePreviewText(
    LyricsProvider provider,
    LyricDocument document,
    LyricSourceId? sourceId,
    LyricFormatOptions formatOptions,
  ) {
    if (_cachedPreviewItem == widget.item &&
        identical(_cachedPreviewDoc, document) &&
        _cachedPreviewSourceId == sourceId &&
        _cachedPreviewOptions == formatOptions &&
        _cachedPreviewText != null) {
      return _cachedPreviewText!;
    }
    final formatted = provider.formatPreview(
      document,
      item: widget.item,
      sourceId: sourceId,
    );
    _cachedPreviewItem = widget.item;
    _cachedPreviewDoc = document;
    _cachedPreviewSourceId = sourceId;
    _cachedPreviewOptions = formatOptions;
    _cachedPreviewText = formatted;
    return formatted;
  }

  Widget _buildPreviewPane(
    BuildContext context,
    AppLocalizations l10n,
    LyricFormatOptions formatOptions,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (_isLoadingPreview) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: AppConstants.spacingSmall),
            Text(l10n.lyricsPreviewLoading),
          ],
        ),
      );
    }
    if (_selected == null) {
      return Center(
        child: Text(
          l10n.lyricsPreviewPlaceholder,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      );
    }
    if (_previewDocument == null || _previewDocument!.isEmpty) {
      return Center(
        child: Text(
          l10n.lyricsPreviewUnavailable,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      );
    }

    final formatted = _resolvePreviewText(
      context.read<LyricsProvider>(),
      _previewDocument!,
      _selected?.candidate.sourceId,
      formatOptions,
    );
    return SingleChildScrollView(
      child: SelectableText(
        formatted,
        style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
      ),
    );
  }
}

/// Secondary line (album and duration) that tells same-titled candidates apart.
String _candidateDetail(LyricCandidate candidate) {
  final ms = candidate.durationMs;
  final seconds = ms == null ? null : ms ~/ 1000;
  return [
    if (candidate.album.isNotEmpty) candidate.album,
    if (seconds != null)
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
  ].join(' · ');
}
