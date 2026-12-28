import 'package:bragimint/constants.dart';
import 'package:bragimint/services/file_drop_service.dart';
import 'package:bragimint/widgets/common/file_drop_target.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const codec = StandardMethodCodec();

  Future<void> dispatchPlatformCall(
    WidgetTester tester,
    String channelName,
    String method,
    Object? arguments,
  ) async {
    final data = codec.encodeMethodCall(MethodCall(method, arguments));
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channelName,
      data,
      (_) {},
    );
  }

  group('FileDropService MethodChannel deserialization', () {
    testWidgets('handles onDragStateChanged and ignores invalid argument', (
      WidgetTester tester,
    ) async {
      const channelName = '${AppConstants.fileDropChannelName}_drag_test';
      final service = FileDropService(
        channel: const MethodChannel(channelName),
      );
      addTearDown(service.dispose);

      expect(service.isDragging.value, isFalse);

      await dispatchPlatformCall(
        tester,
        channelName,
        'onDragStateChanged',
        true,
      );
      expect(service.isDragging.value, isTrue);

      await dispatchPlatformCall(
        tester,
        channelName,
        'onDragStateChanged',
        'not-a-bool',
      );
      expect(service.isDragging.value, isTrue);

      await dispatchPlatformCall(
        tester,
        channelName,
        'onDragStateChanged',
        false,
      );
      expect(service.isDragging.value, isFalse);
    });

    testWidgets(
      'handles onFilesDropped, filters non-String items, and ignores empty',
      (WidgetTester tester) async {
        const channelName = '${AppConstants.fileDropChannelName}_drop_test';
        final service = FileDropService(
          channel: const MethodChannel(channelName),
        );
        addTearDown(service.dispose);

        final received = <List<String>>[];
        final sub = service.onFilesDropped.listen(received.add);
        addTearDown(sub.cancel);

        await dispatchPlatformCall(
          tester,
          channelName,
          'onDragStateChanged',
          true,
        );
        await dispatchPlatformCall(
          tester,
          channelName,
          'onFilesDropped',
          'invalid',
        );
        await dispatchPlatformCall(tester, channelName, 'onFilesDropped', [
          42,
          null,
        ]);
        expect(received, isEmpty);
        expect(service.isDragging.value, isTrue);

        await dispatchPlatformCall(tester, channelName, 'onFilesDropped', [
          '/music/a.flac',
          123,
          '/music/b.wav',
        ]);
        await tester.pump();
        expect(service.isDragging.value, isFalse);
        expect(received, [
          ['/music/a.flac', '/music/b.wav'],
        ]);
      },
    );
  });

  group('FileDropTarget gating', () {
    testWidgets('enabled: false suppresses drops and overlay', (
      WidgetTester tester,
    ) async {
      final service = FileDropService(
        channel: const MethodChannel(
          '${AppConstants.fileDropChannelName}_disabled_target',
        ),
      );
      addTearDown(service.dispose);
      final dropped = <List<String>>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FileDropTarget(
              dropService: service,
              enabled: false,
              overlayLabel: 'Drop here',
              onPathsDropped: dropped.add,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );

      service.setDragging(true);
      await tester.pump();
      expect(find.text('Drop here'), findsNothing);

      service.emitDroppedPaths(['/music/a.flac']);
      await tester.pump();
      expect(dropped, isEmpty);
    });

    testWidgets('suppresses drops when a modal route covers the target', (
      WidgetTester tester,
    ) async {
      final service = FileDropService(
        channel: const MethodChannel(
          '${AppConstants.fileDropChannelName}_modal_target',
        ),
      );
      addTearDown(service.dispose);
      final dropped = <List<String>>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FileDropTarget(
              dropService: service,
              overlayLabel: 'Drop here',
              onPathsDropped: dropped.add,
              child: const Center(child: Text('Base')),
            ),
          ),
        ),
      );

      final context = tester.element(find.text('Base'));
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('Modal')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Modal'), findsOneWidget);

      service.emitDroppedPaths(['/music/blocked.flac']);
      await tester.pump();
      expect(dropped, isEmpty);

      Navigator.of(context).pop();
      await tester.pumpAndSettle();

      service.emitDroppedPaths(['/music/allowed.flac']);
      await tester.pump();
      expect(dropped, [
        ['/music/allowed.flac'],
      ]);
    });

    testWidgets(
      'ref-counts native setDropEnabled across mount, toggle, and dispose',
      (WidgetTester tester) async {
        const channelName = '${AppConstants.fileDropChannelName}_refcount_test';
        const channel = MethodChannel(channelName);
        final calls = <bool>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (MethodCall call) async {
            if (call.method == 'setDropEnabled' && call.arguments is bool) {
              calls.add(call.arguments as bool);
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );

        final service = FileDropService(channel: channel);
        addTearDown(service.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Expanded(
                    child: FileDropTarget(
                      key: const ValueKey('first'),
                      dropService: service,
                      overlayLabel: 'A',
                      onPathsDropped: (_) {},
                      child: const SizedBox.expand(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        expect(service.isNativeDropEnabled, isTrue);
        expect(calls, [true]);

        // Mounting a second enabled target does not emit a duplicate call.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Expanded(
                    child: FileDropTarget(
                      key: const ValueKey('first'),
                      dropService: service,
                      overlayLabel: 'A',
                      onPathsDropped: (_) {},
                      child: const SizedBox.expand(),
                    ),
                  ),
                  Expanded(
                    child: FileDropTarget(
                      key: const ValueKey('second'),
                      dropService: service,
                      overlayLabel: 'B',
                      onPathsDropped: (_) {},
                      child: const SizedBox.expand(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        expect(calls, [true]);

        // Disabling one target leaves native drop enabled while the other lives.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Expanded(
                    child: FileDropTarget(
                      key: const ValueKey('first'),
                      dropService: service,
                      enabled: false,
                      overlayLabel: 'A',
                      onPathsDropped: (_) {},
                      child: const SizedBox.expand(),
                    ),
                  ),
                  Expanded(
                    child: FileDropTarget(
                      key: const ValueKey('second'),
                      dropService: service,
                      overlayLabel: 'B',
                      onPathsDropped: (_) {},
                      child: const SizedBox.expand(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        expect(service.isNativeDropEnabled, isTrue);
        expect(calls, [true]);

        // Disposing the last active target disables native drop and clears drag.
        service.setDragging(true);
        await tester.pumpWidget(const MaterialApp(home: Scaffold()));
        expect(service.isNativeDropEnabled, isFalse);
        expect(service.isDragging.value, isFalse);
        expect(calls, [true, false]);
      },
    );
  });
}
