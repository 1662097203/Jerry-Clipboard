import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jerry_suite/core/models/models.dart';
import 'package:jerry_suite/core/services/cloud_sync_config_service.dart';
import 'package:jerry_suite/core/services/cloud_sync_service.dart';
import 'package:jerry_suite/core/services/database_service.dart';
import 'package:jerry_suite/core/services/git_protocol.dart';
import 'package:jerry_suite/core/services/ssh_git_sync_service.dart';
import 'package:path_provider/path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory support;

  setUpAll(() async {
    support = await Directory.systemTemp.createTemp('ssh-image-skip-');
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

  test('disabled image SSH push does not leave a pending commit', () async {
    await CloudSyncConfigService().save(
      CloudSyncConfig(
        repoUrl: 'git@example.test:owner/repo.git',
        useSsh: true,
        aesKeyPath: '${support.path}${Platform.pathSeparator}unused.key',
        syncClipboardImages: false,
      ),
    );
    final image = ClipboardItem.withData(
      type: ClipboardItemType.image,
      imageData: [1],
    );
    await DatabaseService().addItem(image);
    final service = SshGitSyncService();

    final result = await service.pushSingle(
      DataChangeEvent(
        dataType: 'clipboard',
        op: DataOp.create,
        localId: image.id,
      ),
    );

    expect(result.kind, IncrementalPushKind.skipped);
    expect(await service.commitAndPush(message: 'must be a no-op'), isTrue);
  });

  test('unchanged digest retains the remote blob without creating one', () {
    final plan = GitSyncIndexPlanner.planEntry(
      remoteBlobSha: 'a' * 40,
      remoteDigest: 'same',
      localDigest: 'same',
    );

    expect(plan.reuseRemoteBlob, isTrue);
    expect(plan.createBlob, isFalse);
    expect(plan.blobSha, 'a' * 40);
  });

  test(
    'changed digest preserves path identity but requires a replacement blob',
    () {
      final plan = GitSyncIndexPlanner.planEntry(
        remoteBlobSha: 'a' * 40,
        remoteDigest: 'before',
        localDigest: 'after',
      );

      expect(plan.reuseRemoteBlob, isFalse);
      expect(plan.createBlob, isTrue);
      expect(plan.blobSha, isNull);
    },
  );
}
