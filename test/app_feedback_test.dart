import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jerry_suite/core/services/app_feedback.dart';
import 'package:jerry_suite/core/services/incremental_sync_service.dart';

void main() {
  test('production pages do not create default SnackBars', () {
    final lib = Directory('lib');
    final offenders = <String>[];
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      if (source.contains('showSnackBar(') || source.contains('SnackBar(')) {
        offenders.add(file.path);
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('publishes page feedback through the shared toast stream', () async {
    final eventFuture = IncrementalSyncService().toastStream.first;

    publishAppFeedback(success: true, message: '已复制到剪贴板');

    final event = await eventFuture;
    expect(event.success, isTrue);
    expect(event.message, '已复制到剪贴板');
  });
}
