import 'incremental_sync_service.dart';

void publishAppFeedback({required bool success, required String message}) {
  IncrementalSyncService().showToast(success: success, message: message);
}
