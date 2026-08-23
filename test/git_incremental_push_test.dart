import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jerry_suite/core/models/models.dart';
import 'package:jerry_suite/core/services/cloud_sync_config_service.dart';
import 'package:jerry_suite/core/services/cloud_sync_service.dart';
import 'package:jerry_suite/core/services/database_service.dart';
import 'package:jerry_suite/core/services/git_sync_service.dart';
import 'package:jerry_suite/core/services/git_protocol.dart';
import 'package:jerry_suite/core/services/sync_serializer.dart';
import 'package:path_provider/path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory support;

  setUpAll(() async {
    support = await Directory.systemTemp.createTemp('git-image-skip-');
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

  test('disabled image Git push skips repository writes', () async {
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

    final result = await GitSyncService().pushSingle(
      DataChangeEvent(
        dataType: 'clipboard',
        op: DataOp.create,
        localId: image.id,
      ),
    );

    expect(result.kind, IncrementalPushKind.skipped);
    expect(
      await Directory(
        '${support.path}${Platform.pathSeparator}cloud_sync_repo',
      ).exists(),
      isFalse,
    );
  });

  test(
    'index transaction includes data tombstone and encrypted index paths',
    () {
      final paths = GitSyncIndexPlanner.transactionPaths(
        dataPaths: const ['todo/task-1.json'],
        tombstonePaths: const ['clipboard/old-1.json'],
      );

      expect(
        paths,
        containsAll(<String>[
          'todo/task-1.json',
          'clipboard/old-1.json',
          'meta/sync_index.json',
        ]),
      );
    },
  );

  test('index keys are transport-neutral and do not carry file extensions', () {
    expect(GitSyncIndexPlanner.indexKey('todo', 'task-1'), 'todo/task-1');
  });

  test(
    'encrypted payload contract recognizes a tombstone before typed decode',
    () {
      final plaintext = SyncSerializer.serializeTombstone(
        dataType: 'todo',
        syncId: 'deleted-task',
        deletedAt: DateTime.utc(2026, 8, 10),
      );

      expect(SyncSerializer.isTombstone(plaintext), isTrue);
      final tombstone = SyncSerializer.parseTombstone(plaintext);
      expect(tombstone.syncId, 'deleted-task');
      expect(tombstone.deletedAt, DateTime.utc(2026, 8, 10));
      expect(
        GitSyncIndexPlanner.payloadPath('todo', tombstone.syncId!),
        'todo/deleted-task.json',
      );
    },
  );
}
