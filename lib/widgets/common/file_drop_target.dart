import 'dart:async';

import 'package:flutter/material.dart';

import '../../constants.dart';
import '../../services/file_drop_service.dart';
import 'floating_panel_surface.dart';

/// Listens for native OS file drops on the current route and renders a subtle
/// drag highlight overlay while files hover over the window.
class FileDropTarget extends StatefulWidget {
  const FileDropTarget({
    super.key,
    required this.onPathsDropped,
    required this.overlayLabel,
    required this.child,
    this.enabled = true,
    this.dropService,
  });

  final ValueChanged<List<String>> onPathsDropped;
  final String overlayLabel;
  final Widget child;
  final bool enabled;
  final FileDropService? dropService;

  @override
  State<FileDropTarget> createState() => _FileDropTargetState();
}

class _FileDropTargetState extends State<FileDropTarget> {
  StreamSubscription<List<String>>? _subscription;
  late FileDropService _service;
  bool _registered = false;

  @override
  void initState() {
    super.initState();
    _service = widget.dropService ?? FileDropService.instance;
    _subscribe();
    _syncRegistration();
  }

  @override
  void didUpdateWidget(covariant FileDropTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextService = widget.dropService ?? FileDropService.instance;
    if (!identical(nextService, _service)) {
      if (_registered) {
        _service.unregisterTarget();
        _registered = false;
      }
      _subscription?.cancel();
      _service = nextService;
      _subscribe();
    }
    _syncRegistration();
  }

  void _syncRegistration() {
    if (widget.enabled && !_registered) {
      _registered = true;
      _service.registerTarget();
    } else if (!widget.enabled && _registered) {
      _registered = false;
      _service.unregisterTarget();
    }
  }

  void _subscribe() {
    _subscription = _service.onFilesDropped.listen((paths) {
      if (!mounted || !widget.enabled || paths.isEmpty) return;
      final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
      if (!isCurrent) return;
      widget.onPathsDropped(paths);
    });
  }

  @override
  void dispose() {
    if (_registered) {
      _service.unregisterTarget();
      _registered = false;
    }
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        ValueListenableBuilder<bool>(
          valueListenable: _service.isDragging,
          builder: (context, isDragging, _) {
            if (!isDragging || !widget.enabled) {
              return const SizedBox.shrink();
            }
            return Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(AppConstants.spacingSmall),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(
                      AppConstants.borderRadiusLarge,
                    ),
                    border: Border.all(color: scheme.primary, width: 2),
                  ),
                  child: Center(
                    child: FloatingPanelSurface(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppConstants.spacingLarge,
                          vertical: AppConstants.spacingMedium,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.file_upload_outlined,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: AppConstants.spacingSmall),
                            Text(
                              widget.overlayLabel,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(color: scheme.primary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
