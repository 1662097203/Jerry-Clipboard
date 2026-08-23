import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jerry_suite/core/models/models.dart';
import 'package:jerry_suite/core/services/cloud_sync_factory.dart';
import 'package:jerry_suite/core/services/cloud_sync_service.dart';
import 'package:jerry_suite/core/services/database_service.dart';
import 'package:jerry_suite/core/services/incremental_sync_service.dart';
import 'package:jerry_suite/core/services/manual_pull_action.dart';
import 'package:jerry_suite/features/shell/main_shell.dart';

void main() {
  testWidgets(
    'Windows pull button queues behind the shared coordinator and disables while waiting',
    (tester) async {
      final releaseCoordinator = Completer<void>();
      final coordinatorStarted = Completer<void>();
      final fakeSync = _PullRecordingSyncService();
      final productionSync = getCloudSyncService();
      CloudSyncService? suppliedSync;
      final blockingOperation = CloudSyncCoordinator.shared.run(() async {
        coordinatorStarted.complete();
        await releaseCoordinator.future;
      });
      await coordinatorStarted.future;

      await tester.pumpWidget(
        _shell(
          isWindows: true,
          actionFactory:
              ({
                required getCurrentSync,
                required runSerialized,
                required feedback,
              }) {
                suppliedSync = getCurrentSync();
                return ManualPullAction(
                  getCurrentSync: () => fakeSync,
                  runSerialized: runSerialized,
                  feedback: feedback,
                );
              },
        ),
      );
      await tester.pump();

      expect(suppliedSync, same(productionSync));

      final button = find.widgetWithText(FilledButton, '同步');
      expect(button, findsOneWidget);
      expect(find.byIcon(Icons.cloud_download_rounded), findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);

      final feedbackEvent = IncrementalSyncService().toastStream.first;
      await tester.tap(button);
      await tester.pump();

      expect(fakeSync.pullCalls, 0);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);

      releaseCoordinator.complete();
      await blockingOperation;
      await tester.pumpAndSettle();

      expect(fakeSync.pullCalls, 1);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      final event = await feedbackEvent;
      expect(event.success, isTrue);
      expect(event.message, '同步至本地成功：拉取完成');
    },
  );

  testWidgets('Android shell does not render the Windows pull button', (
    tester,
  ) async {
    await tester.pumpWidget(_shell(isWindows: false));
    await tester.pump();

    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('同步'), findsNothing);
    expect(find.byIcon(Icons.cloud_download_rounded), findsNothing);
  });
}

Widget _shell({
  required bool isWindows,
  ManualPullActionFactory? actionFactory,
}) {
  return ProviderScope(
    child: MaterialApp(
      home: MainShell(
        isWindowsOverride: isWindows,
        manualPullActionFactory: actionFactory,
        applyWindowsBackdropOverride: ({required darkMode}) async {},
        windowTitleBarBuilder: (child) => SizedBox(height: 36, child: child),
        tabPagesBuilder: () =>
            List<Widget>.generate(7, (_) => const SizedBox()),
        settingsOverride: AppSettings.defaults(),
      ),
    ),
  );
}

class _PullRecordingSyncService extends CloudSyncService {
  var pullCalls = 0;

  @override
  bool get isSyncing => false;

  @override
  Future<bool> commitAndPush({required String message}) async => true;

  @override
  Future<bool> deleteSingle(String dataType, String? syncId) async => true;

  @override
  Future<bool> ensureRepository({SyncProgressCallback? onProgress}) async =>
      true;

  @override
  Future<bool> isBackendAvailable() async => true;

  @override
  Future<SyncResult> pullOnly({SyncProgressCallback? onProgress}) async =>
      SyncResult.ok(message: 'unused');

  @override
  Future<SyncResult> pullToLocal({SyncProgressCallback? onProgress}) async {
    pullCalls++;
    return SyncResult.ok(message: '拉取完成');
  }

  @override
  Future<IncrementalPushResult> pushSingle(DataChangeEvent event) async =>
      const IncrementalPushResult.uploaded('unused');

  @override
  Future<bool> pushTombstone(String dataType, String syncId) async => true;

  @override
  Future<SyncResult> pushToCloud({SyncProgressCallback? onProgress}) async =>
      SyncResult.ok(message: 'unused');

  @override
  Future<SyncResult> syncOnce({SyncProgressCallback? onProgress}) async =>
      SyncResult.ok(message: 'unused');
}
