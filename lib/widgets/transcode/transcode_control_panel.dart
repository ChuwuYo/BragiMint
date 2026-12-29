import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/transcode_provider.dart';
import '../../services/error_message_mapper.dart';
import '../common/app_dropdown_menu.dart';
import '../common/control_panel_card.dart';
import '../common/ffmpeg_binary_banner.dart';
import '../common/file_import_buttons.dart';
import '../common/number_setting_field.dart';
import '../common/bragimint_snack_bar.dart';
import '../common/sort_filter_buttons.dart';

class TranscodeControlPanel extends StatelessWidget {
  const TranscodeControlPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final state = context
        .select<
          TranscodeProvider,
          ({
            TranscodeOutputMode outputMode,
            bool isBusy,
            String? binaryError,
            String? binaryErrorPath,
            TranscodeItemFilter filter,
            String sortCriteria,
            bool sortAscending,
            String? outputDirectory,
            bool isOutputDirectoryMissing,
            TranscodeOutputFormat outputFormat,
            int mp3BitRateKbps,
            TranscodeLosslessPreset losslessPreset,
            int concurrency,
          })
        >(
          (p) => (
            outputMode: p.outputMode,
            isBusy: p.isBusy,
            binaryError: p.binaryError,
            binaryErrorPath: p.binaryErrorPath,
            filter: p.filter,
            sortCriteria: p.sortCriteria,
            sortAscending: p.sortAscending,
            outputDirectory: p.outputDirectory,
            isOutputDirectoryMissing: p.isOutputDirectoryMissing,
            outputFormat: p.outputFormat,
            mp3BitRateKbps: p.mp3BitRateKbps,
            losslessPreset: p.losslessPreset,
            concurrency: p.concurrency,
          ),
        );
    final provider = context.read<TranscodeProvider>();
    final outputMode = state.outputMode;
    final controlsLocked = state.isBusy;

    Future<void> handleAddFiles() async {
      await context.read<TranscodeProvider>().pickAndAddFiles();
    }

    Future<void> handleScanDirectory() async {
      final result = await context
          .read<TranscodeProvider>()
          .pickAndScanDirectory();
      if (!context.mounted) return;
      if (!result.cancelled && result.foundCount == 0) {
        BragiMintSnackBar.showFloating(
          context,
          message: l10n.scanDirectoryEmpty,
        );
      }
    }

    Future<void> handlePickOutputDirectory() async {
      await context.read<TranscodeProvider>().pickOutputDirectory();
    }

    Future<void> handleOpenDownloadPage() async {
      final ok = await context
          .read<TranscodeProvider>()
          .ffmpegProvider
          .openBinaryDownloadPage();
      if (!context.mounted) return;
      BragiMintSnackBar.showFloating(
        context,
        message: ok
            ? l10n.ffmpegOpenDownloadPageSuccess
            : l10n.ffmpegOpenDownloadPageFailed,
      );
    }

    Future<void> handleOpenBinaryFolder() async {
      final ok = await context
          .read<TranscodeProvider>()
          .ffmpegProvider
          .openBinaryFolder();
      if (!context.mounted) return;
      BragiMintSnackBar.showFloating(
        context,
        message: ok
            ? l10n.ffmpegOpenBinaryFolderSuccess
            : l10n.ffmpegOpenBinaryFolderFailed,
      );
    }

    Future<void> handleRefreshBinaryStatus() async {
      await context.read<TranscodeProvider>().refreshBinaryStatus(force: true);
      if (!context.mounted) return;
      final message = ErrorMessageMapper.formatBinaryRefreshMessage(
        l10n,
        context.read<TranscodeProvider>().binaryErrorKind,
      );
      BragiMintSnackBar.showFloating(context, message: message);
    }

    return ControlPanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (state.binaryError != null)
            FfmpegBinaryBanner(
              binaryError: state.binaryError!,
              binaryErrorPath: state.binaryErrorPath,
              enabled: !controlsLocked,
              onRefresh: handleRefreshBinaryStatus,
              onConfigurePath: () => context
                  .read<NavigationController>()
                  .navigateToSettings(SettingsCategory.ffmpeg),
              onOpenDownloadPage: handleOpenDownloadPage,
              onOpenBinaryFolder: handleOpenBinaryFolder,
            ),
          if (state.binaryError != null)
            const SizedBox(height: AppConstants.spacingMedium),
          Row(
            children: [
              Expanded(
                child: FileImportButtonGroup(
                  enabled: !controlsLocked && state.binaryError == null,
                  onAddFiles: handleAddFiles,
                  onScanDirectory: handleScanDirectory,
                  extraActions: [
                    if (outputMode == TranscodeOutputMode.outputDirectory)
                      OutlinedButton.icon(
                        onPressed: controlsLocked
                            ? null
                            : handlePickOutputDirectory,
                        icon: const Icon(Icons.folder_open),
                        label: Text(l10n.transcodeChooseOutputDirectory),
                      ),
                  ],
                ),
              ),
              FilterMenuButton<TranscodeItemFilter>(
                tooltip: l10n.filter,
                currentValue: state.filter,
                defaultValue: TranscodeItemFilter.all,
                options: [
                  MenuOption(
                    value: TranscodeItemFilter.all,
                    label: l10n.transcodeShowAll,
                  ),
                  MenuOption(
                    value: TranscodeItemFilter.ready,
                    label: l10n.transcodeShowReady,
                  ),
                  MenuOption(
                    value: TranscodeItemFilter.skipped,
                    label: l10n.transcodeShowSkipped,
                  ),
                  MenuOption(
                    value: TranscodeItemFilter.success,
                    label: l10n.transcodeShowSuccess,
                  ),
                  MenuOption(
                    value: TranscodeItemFilter.error,
                    label: l10n.transcodeShowError,
                  ),
                ],
                onSelected: provider.setFilter,
              ),
              const SizedBox(width: AppConstants.spacingSmall),
              SortMenuButton(
                tooltip: l10n.sort,
                currentCriteria: state.sortCriteria,
                options: [
                  MenuOption(value: 'name', label: l10n.transcodeSortByName),
                  MenuOption(
                    value: 'format',
                    label: l10n.transcodeSortByFormat,
                  ),
                  MenuOption(
                    value: 'sampleRate',
                    label: l10n.transcodeSortBySampleRate,
                  ),
                  MenuOption(
                    value: 'status',
                    label: l10n.transcodeSortByStatus,
                  ),
                ],
                onSelected: provider.setSortCriteria,
              ),
              const SizedBox(width: AppConstants.spacingSmall),
              SortOrderButton(
                ascending: state.sortAscending,
                ascendingTooltip: l10n.sortAscending,
                descendingTooltip: l10n.sortDescending,
                onToggle: () => provider.setSortAscending(!state.sortAscending),
              ),
            ],
          ),
          if (outputMode == TranscodeOutputMode.outputDirectory)
            Padding(
              padding: const EdgeInsets.only(top: AppConstants.spacingSmall),
              child: Tooltip(
                message:
                    state.outputDirectory ??
                    l10n.transcodeOutputDirectoryRequired,
                child: Text(
                  state.outputDirectory == null
                      ? l10n.transcodeOutputDirectoryRequired
                      : state.isOutputDirectoryMissing
                      ? '${l10n.transcodeOutputDirectoryMissing}: ${state.outputDirectory!}'
                      : state.outputDirectory!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color:
                        state.outputDirectory == null ||
                            state.isOutputDirectoryMissing
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          const SizedBox(height: AppConstants.spacingMedium),
          Wrap(
            spacing: AppConstants.spacingMedium,
            runSpacing: AppConstants.spacingMedium,
            crossAxisAlignment: WrapCrossAlignment.start,
            children: [
              AppDropdownMenu<TranscodeOutputFormat>(
                width: AppConstants.transcodeSettingFieldWidth,
                label: Text(l10n.transcodeOutputFormat),
                initialSelection: state.outputFormat,
                enabled: !controlsLocked,
                entries: [
                  DropdownMenuEntry(
                    value: TranscodeOutputFormat.flac,
                    label: l10n.transcodeFormatFlac,
                  ),
                  DropdownMenuEntry(
                    value: TranscodeOutputFormat.wav,
                    label: l10n.transcodeFormatWav,
                  ),
                  DropdownMenuEntry(
                    value: TranscodeOutputFormat.alac,
                    label: l10n.transcodeFormatAlac,
                  ),
                  DropdownMenuEntry(
                    value: TranscodeOutputFormat.mp3,
                    label: l10n.transcodeFormatMp3,
                  ),
                ],
                onSelected: (value) {
                  if (value != null) {
                    context.read<TranscodeProvider>().setOutputFormat(value);
                  }
                },
              ),
              if (state.outputFormat == TranscodeOutputFormat.mp3)
                AppDropdownMenu<int>(
                  width: AppConstants.transcodeSettingFieldWidth,
                  label: Text(l10n.transcodeMp3Bitrate),
                  initialSelection: state.mp3BitRateKbps,
                  enabled: !controlsLocked,
                  entries: [
                    for (final bitrate
                        in AppConstants.transcodeMp3BitRateOptions)
                      DropdownMenuEntry<int>(
                        value: bitrate,
                        label: '$bitrate kbps',
                      ),
                  ],
                  onSelected: (value) {
                    if (value != null) {
                      context.read<TranscodeProvider>().setMp3BitRateKbps(
                        value,
                      );
                    }
                  },
                )
              else
                AppDropdownMenu<TranscodeLosslessPreset>(
                  width: AppConstants.transcodeSettingFieldWidth,
                  label: Text(l10n.transcodePreset),
                  initialSelection: state.losslessPreset,
                  enabled: !controlsLocked,
                  entries: [
                    DropdownMenuEntry(
                      value: TranscodeLosslessPreset.studio24,
                      label: l10n.transcodePresetStudio24,
                    ),
                    DropdownMenuEntry(
                      value: TranscodeLosslessPreset.cd24,
                      label: l10n.transcodePresetCd24,
                    ),
                    DropdownMenuEntry(
                      value: TranscodeLosslessPreset.cd16,
                      label: l10n.transcodePresetCd16,
                    ),
                  ],
                  onSelected: (value) {
                    if (value != null) {
                      context.read<TranscodeProvider>().setLosslessPreset(
                        value,
                      );
                    }
                  },
                ),
              NumberSettingField(
                label: l10n.transcodeConcurrencyLabel(
                  AppConstants.transcodeConcurrencyMin,
                  AppConstants.transcodeConcurrencyMax,
                ),
                value: state.concurrency,
                errorText: l10n.transcodeInvalidNumber,
                enabled: !controlsLocked,
                maxDigits: 2,
                onSubmit: (text) =>
                    context.read<TranscodeProvider>().trySetConcurrency(text),
              ),
            ],
          ),
          const SizedBox(height: AppConstants.spacingMediumSmall),
          _buildOutputModeSelector(
            context: context,
            l10n: l10n,
            outputMode: outputMode,
            controlsLocked: controlsLocked,
          ),
        ],
      ),
    );
  }

  Widget _buildOutputModeSelector({
    required BuildContext context,
    required AppLocalizations l10n,
    required TranscodeOutputMode outputMode,
    required bool controlsLocked,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final useDropdown = constraints.maxWidth < 640;
        if (useDropdown) {
          return AppDropdownMenu<TranscodeOutputMode>(
            label: Text(l10n.transcodeTaskOutput),
            initialSelection: outputMode,
            leadingIcon: const Icon(Icons.folder_copy_outlined),
            enabled: !controlsLocked,
            entries: [
              DropdownMenuEntry(
                value: TranscodeOutputMode.keepOriginal,
                label: l10n.transcodeKeepOriginal,
              ),
              DropdownMenuEntry(
                value: TranscodeOutputMode.replaceOriginal,
                label: l10n.transcodeReplaceOriginal,
              ),
              DropdownMenuEntry(
                value: TranscodeOutputMode.outputDirectory,
                label: l10n.transcodeOutputDirectory,
              ),
            ],
            onSelected: (value) {
              if (value != null) {
                context.read<TranscodeProvider>().setOutputMode(value);
              }
            },
          );
        }

        return SegmentedButton<TranscodeOutputMode>(
          segments: [
            ButtonSegment(
              value: TranscodeOutputMode.keepOriginal,
              label: Text(l10n.transcodeKeepOriginal),
              icon: const Icon(Icons.copy_all_outlined),
            ),
            ButtonSegment(
              value: TranscodeOutputMode.replaceOriginal,
              label: Text(l10n.transcodeReplaceOriginal),
              icon: const Icon(Icons.swap_horiz),
            ),
            ButtonSegment(
              value: TranscodeOutputMode.outputDirectory,
              label: Text(l10n.transcodeOutputDirectory),
              icon: const Icon(Icons.folder_copy_outlined),
            ),
          ],
          selected: {outputMode},
          onSelectionChanged: controlsLocked
              ? null
              : (selection) {
                  context.read<TranscodeProvider>().setOutputMode(
                    selection.first,
                  );
                },
        );
      },
    );
  }
}
