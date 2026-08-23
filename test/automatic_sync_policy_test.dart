import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jerry_suite/core/models/models.dart';
import 'package:jerry_suite/core/services/cloud_sync_config_service.dart';
import 'package:jerry_suite/core/services/cloud_sync_service.dart';
import 'package:jerry_suite/core/services/database_service.dart';
import 'package:jerry_suite/core/services/incremental_sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory support;

  setUpAll(() async {
    support = await Directory.systemTemp.createTemp('incremental-toast-skip-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pathProviderChannel,
          (call) async => support.path,
        );
    await DatabaseService().initialize();
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    await DatabaseService().close();
    if (await support.exists()) await support.delete(recursive: true);
  });

  test('disabled image sync rejects clipboard image events', () {
    final image = ClipboardItem.withData(
      type: ClipboardItemType.image,
      imageData: [1],
    );

    expect(
      shouldQueueIncrementalEvent(
        const DataChangeEvent(
          dataType: 'clipboard',
          op: DataOp.create,
          localId: 1,
        ),
        syncClipboardImages: false,
        clipboardItem: image,
      ),
      isFalse,
    );
  });

  test('enabled image sync accepts clipboard image events', () {
    final image = ClipboardItem.withData(
      type: ClipboardItemType.image,
      imageData: [1],
    );

    expect(
      shouldQueueIncrementalEvent(
        const DataChangeEvent(
          dataType: 'clipboard',
          op: DataOp.update,
          localId: 1,
        ),
        syncClipboardImages: true,
        clipboardItem: image,
      ),
      isTrue,
    );
  });

  test('text events remain eligible when image sync is disabled', () {
    expect(
      shouldQueueIncrementalEvent(
        const DataChangeEvent(
          dataType: 'clipboard',
          op: DataOp.create,
          localId: 1,
        ),
        syncClipboardImages: false,
        clipboardItem: ClipboardItem.withData(
          type: ClipboardItemType.text,
          textContent: 'x',
        ),
      ),
      isTrue,
    );
  });

  test('clipboard deletes remain eligible when image sync is disabled', () {
    expect(
      shouldQueueIncrementalEvent(
        const DataChangeEvent(
          dataType: 'clipboard',
          op: DataOp.delete,
          syncId: 'deleted-image',
        ),
        syncClipboardImages: false,
      ),
      isTrue,
    );
  });

  test('non-clipboard events remain eligible when image sync is disabled', () {
    expect(
      shouldQueueIncrementalEvent(
        const DataChangeEvent(dataType: 'todo', op: DataOp.create, localId: 1),
        syncClipboardImages: false,
      ),
      isTrue,
    );
  });

  test(
    'disabled image queue dispatch skips transport, commit, and toast',
    () async {
      final sync = _RecordingSyncService();
      final toasts = <String>[];
      final queue = ImmediateSyncEventQueue(
        onFlush: (events) async {
          var uploaded = 0;
          for (final event in events) {
            final result = await dispatchQueuedIncrementalPush(
              sync: sync,
              event: event,
              syncClipboardImages: false,
              findClipboardItem: (_) async => ClipboardItem.withData(
                type: ClipboardItemType.image,
                imageData: [1],
              ),
            );
            if (result.isUploaded) uploaded++;
          }
          if (uploaded > 0) {
            await sync.commitAndPush(message: 'incremental');
            toasts.add('同步成功');
          }
        },
      );

      queue.enqueue(
        const DataChangeEvent(
          dataType: 'clipboard',
          op: DataOp.create,
          localId: 1,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(sync.pushSingleCalls, 0);
      expect(sync.commitCalls, 0);
      expect(toasts, isEmpty);
    },
  );

  test(
    'production incremental flush emits no toast for a disabled image',
    () async {
      await CloudSyncConfigService().save(
        CloudSyncConfig(
          repoUrl: 'https://example.test/owner/repo.git',
          token: 'test-token',
          aesKeyPath: '${support.path}${Platform.pathSeparator}unused.key',
          syncClipboardImages: false,
        ),
      );
      final image = ClipboardItem.withData(
        type: ClipboardItemType.image,
        imageData: [1],
      );
      await DatabaseService().addItem(image);
      final sync = _RecordingSyncService();
      final service = IncrementalSyncService.forTesting(sync: sync);
      final toasts = <SyncToastEvent>[];
      final subscription = service.toastStream.listen(toasts.add);
      addTearDown(subscription.cancel);

      service.enqueueForTesting(
        DataChangeEvent(
          dataType: 'clipboard',
          op: DataOp.create,
          localId: image.id,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(sync.ensureRepositoryCalls, 1);
      expect(sync.pushSingleCalls, 0);
      expect(sync.commitCalls, 0);
      expect(toasts, isEmpty);
    },
  );

  test(
    'event-loop queue coalesces an update into the immediate push batch',
    () async {
      final delivered = <List<DataChangeEvent>>[];
      final queue = ImmediateSyncEventQueue(
        onFlush: (events) async => delivered.add(events),
      );

      queue.enqueue(
        const DataChangeEvent(dataType: 'todo', op: DataOp.create, localId: 7),
      );
      queue.enqueue(
        const DataChangeEvent(dataType: 'todo', op: DataOp.update, localId: 7),
      );

      expect(delivered, isEmpty);
      await Future<void>.delayed(Duration.zero);

      expect(delivered, hasLength(1));
      expect(delivered.single, hasLength(1));
      expect(delivered.single.single.op, DataOp.update);
    },
  );

  test(
    'coordinator serializes an immediate push behind an active poll',
    () async {
      final coordinator = CloudSyncCoordinator();
      final order = <String>[];
      final pollingStarted = Completer<void>();
      final releasePolling = Completer<void>();

      final polling = coordinator.run(() async {
        order.add('poll-start');
        pollingStarted.complete();
        await releasePolling.future;
        order.add('poll-end');
      });
      await pollingStarted.future;
      final push = coordinator.run(() async => order.add('push'));

      releasePolling.complete();
      await Future.wait([polling, push]);

      expect(order, ['poll-start', 'poll-end', 'push']);
    },
  );

  test('delete events are also flushed without a time debounce', () async {
    final delivered = <DataChangeEvent>[];
    final queue = ImmediateSyncEventQueue(
      onFlush: (events) async => delivered.addAll(events),
    );

    queue.enqueue(
      const DataChangeEvent(
        dataType: 'todo',
        op: DataOp.delete,
        syncId: 'todo-7',
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(delivered.single.op, DataOp.delete);
    expect(delivered.single.syncId, 'todo-7');
  });

  test('repository-style batch failure retains events for a retry', () async {
    var attempts = 0;
    final delivered = <DataChangeEvent>[];
    final queue = ImmediateSyncEventQueue(
      retryBaseDelay: const Duration(milliseconds: 1),
      onFlush: (events) async {
        attempts++;
        if (attempts == 1) throw StateError('repository unavailable');
        delivered.addAll(events);
      },
    );

    queue.enqueue(
      const DataChangeEvent(dataType: 'todo', op: DataOp.create, localId: 9),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(attempts, 2);
    expect(delivered.single.localId, 9);
  });

  test(
    'commit-style batch failure retries only the unresolved events',
    () async {
      var attempts = 0;
      final delivered = <DataChangeEvent>[];
      final failed = const DataChangeEvent(
        dataType: 'todo',
        op: DataOp.update,
        localId: 2,
      );
      final queue = ImmediateSyncEventQueue(
        retryBaseDelay: const Duration(milliseconds: 1),
        onFlush: (events) async {
          attempts++;
          if (attempts == 1) {
            throw SyncEventBatchFailure([failed]);
          }
          delivered.addAll(events);
        },
      );

      queue.enqueue(failed);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(attempts, 2);
      expect(delivered, [failed]);
    },
  );
}

class _RecordingSyncService extends CloudSyncService {
  var pushSingleCalls = 0;
  var commitCalls = 0;
  var ensureRepositoryCalls = 0;

  @override
  bool get isSyncing => false;

  @override
  Future<bool> commitAndPush({required String message}) async {
    commitCalls++;
    return true;
  }

  @override
  Future<bool> deleteSingle(String dataType, String? syncId) async => true;

  @override
  Future<bool> ensureRepository({SyncProgressCallback? onProgress}) async {
    ensureRepositoryCalls++;
    return true;
  }

  @override
  Future<bool> isBackendAvailable() async => true;

  @override
  Future<SyncResult> pullOnly({SyncProgressCallback? onProgress}) async =>
      SyncResult.ok(message: 'unused');

  @override
  Future<SyncResult> pullToLocal({SyncProgressCallback? onProgress}) async =>
      SyncResult.ok(message: 'unused');

  @override
  Future<IncrementalPushResult> pushSingle(DataChangeEvent event) async {
    pushSingleCalls++;
    return const IncrementalPushResult.uploaded('uploaded');
  }

  @override
  Future<bool> pushTombstone(String dataType, String syncId) async => true;

  @override
  Future<SyncResult> pushToCloud({SyncProgressCallback? onProgress}) async =>
      SyncResult.ok(message: 'unused');

  @override
  Future<SyncResult> syncOnce({SyncProgressCallback? onProgress}) async =>
      SyncResult.ok(message: 'unused');
}
