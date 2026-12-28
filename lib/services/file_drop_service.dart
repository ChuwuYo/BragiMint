import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../constants.dart';

/// Receives native OS file drag-and-drop events from the desktop runner.
class FileDropService {
  FileDropService({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel(AppConstants.fileDropChannelName) {
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  static final FileDropService instance = FileDropService();

  final MethodChannel _channel;
  final StreamController<List<String>> _droppedController =
      StreamController<List<String>>.broadcast();
  final ValueNotifier<bool> isDragging = ValueNotifier<bool>(false);
  int _activeTargetCount = 0;
  bool _nativeDropEnabled = false;

  @visibleForTesting
  bool get isNativeDropEnabled => _nativeDropEnabled;

  Stream<List<String>> get onFilesDropped => _droppedController.stream;

  void registerTarget() {
    _activeTargetCount++;
    _syncNativeDropEnabled();
  }

  void unregisterTarget() {
    if (_activeTargetCount > 0) {
      _activeTargetCount--;
    }
    _syncNativeDropEnabled();
  }

  void _syncNativeDropEnabled() {
    final shouldEnable = _activeTargetCount > 0;
    if (shouldEnable == _nativeDropEnabled) return;
    _nativeDropEnabled = shouldEnable;
    if (!shouldEnable) {
      isDragging.value = false;
    }
    unawaited(
      _channel
          .invokeMethod<void>('setDropEnabled', shouldEnable)
          .catchError((Object _) {}),
    );
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'onFilesDropped':
        final args = call.arguments;
        if (args is List) {
          final paths = args.whereType<String>().toList(growable: false);
          if (paths.isNotEmpty) {
            isDragging.value = false;
            _droppedController.add(paths);
          }
        }
      case 'onDragStateChanged':
        final args = call.arguments;
        if (args is bool) {
          isDragging.value = args;
        }
    }
  }

  @visibleForTesting
  void emitDroppedPaths(List<String> paths) {
    isDragging.value = false;
    _droppedController.add(paths);
  }

  @visibleForTesting
  void setDragging(bool dragging) {
    isDragging.value = dragging;
  }

  @visibleForTesting
  void dispose() {
    _activeTargetCount = 0;
    _nativeDropEnabled = false;
    _channel.setMethodCallHandler(null);
    _droppedController.close();
    isDragging.dispose();
  }
}
