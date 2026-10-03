import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jerry_suite/core/services/cloud_sync_service.dart';
import 'package:jerry_suite/core/services/database_service.dart';
import 'package:jerry_suite/core/services/manual_pull_action.dart';

void main() {
  test('resolves the current service when a pull starts', () async {
    final staleSync = _PullRecordingSyncService(
      result: SyncResult.ok(message: '旧后端'),
    );
    final currentSync = _PullRecordingSyncService(
      result: SyncResult.ok(message: '新后端'),
    );
    var selectedSync = staleSync;
    final action = ManualPullAction(
      getCurrentSync: () => selectedSync,
      runSerialized: <T>(operation) => operation(),
      feedback: ({required success, required message}) {},
    );

    selectedSync = currentSync;
    final result = await action.run();

    expect(result?.message, '新后端');
    expect(staleSync.pullCalls, 0);
    expect(currentSync.pullCalls, 1);
  });

  test('pulls once, returns the remote count, and reports success', () async {
    final sync = _PullRecordingSyncService(
      result: SyncResult.ok(message: '拉取完成', pulled: 3),
    );
    final feedback = <({bool success, String message})>[];
    final action = ManualPullAction(
      getCurrentSync: () => sync,
      runSerialized: <T>(operation) => operation(),
      feedback: ({required success, required message}) {
        feedback.add((success: success, message: message));
      },
    );

    final result = await action.run();

    expect(result?.pulled, 3);
    expect(sync.pullCalls, 1);
    expect(feedback, [(success: true, message: '同步至本地成功：拉取完成')]);
    expect(action.isRunning, isFalse);
  });

  test('ignores a second pull while the first is running', () async {
    final releasePull = Completer<void>();
    final sync = _PullRecordingSyncService(
      result: SyncResult.ok(message: '拉取完成'),
      beforeResult: () => releasePull.future,
    );
    final action = ManualPullAction(
      getCurrentSync: () => sync,
      runSerialized: <T>(operation) => operation(),
      feedback: ({required success, required message}) {},
    );

    final first = action.run();
    await Future<void>.delayed(Duration.zero);
    final second = await action.run();

    expect(action.isRunning, isTrue);
    expect(second, isNull);
    expect(sync.pullCalls, 1);

    releasePull.complete();
    await first;
  });

  test('reports a failed pull', () async {
    final action = ManualPullAction(
      getCurrentSync: () =>
          _PullRecordingSyncService(result: SyncResult.failure('连接被拒绝')),
      runSerialized: <T>(operation) => operation(),
      feedback: ({required success, required message}) {
        expect(success, isFalse);
        expect(message, '同步至本地失败：连接被拒绝');
      },
    );

    final result = await action.run();

    expect(result?.success, isFalse);
  });

  test(
    'reports an unexpected pull error and releases the busy state',
    () async {
      var feedbackMessage = '';
      final action = ManualPullAction(
        getCurrentSync: () => _PullRecordingSyncService(
          result: SyncResult.ok(message: 'unused'),
          beforeResult: () => Future<void>.error(StateError('连接错误')),
        ),
        runSerialized: <T>(operation) => operation(),
        feedback: ({required success, required message}) {
          expect(success, isFalse);
          feedbackMessage = message;
        },
      );

      await expectLater(action.run(), throwsStateError);

      expect(feedbackMessage, '同步至本地失败：Bad state: 连接错误');
      expect(action.isRunning, isFalse);
    },
  );
}

class _PullRecordingSyncService extends CloudSyncService {
  _PullRecordingSyncService({required this.result, this.beforeResult});

  final SyncResult result;
  final Future<void> Function()? beforeResult;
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
    await beforeResult?.call();
    return result;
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
