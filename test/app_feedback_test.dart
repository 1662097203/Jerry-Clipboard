import 'package:flutter_test/flutter_test.dart';
import 'package:jerry_suite/core/services/app_feedback.dart';
import 'package:jerry_suite/core/services/incremental_sync_service.dart';

void main() {
  test('publishes page feedback through the shared toast stream', () async {
    final eventFuture = IncrementalSyncService().toastStream.first;

    publishAppFeedback(success: true, message: '已复制到剪贴板');

    final event = await eventFuture;
    expect(event.success, isTrue);
    expect(event.message, '已复制到剪贴板');
  });
}
