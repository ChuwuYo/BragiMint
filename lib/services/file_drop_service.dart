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

  Stream<List<String>> get onFilesDropped => _droppedController.stream;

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
    _channel.setMethodCallHandler(null);
    _droppedController.close();
    isDragging.dispose();
  }
}
