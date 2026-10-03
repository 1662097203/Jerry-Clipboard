import 'cloud_sync_service.dart';

/// Runs a user-triggered pull without competing with other sync operations.
class ManualPullAction {
  ManualPullAction({
    required CloudSyncService Function() getCurrentSync,
    required Future<T> Function<T>(Future<T> Function()) runSerialized,
    required void Function({required bool success, required String message})
    feedback,
  }) : _getCurrentSync = getCurrentSync,
       _runSerialized = runSerialized,
       _feedback = feedback;

  final CloudSyncService Function() _getCurrentSync;
  final Future<T> Function<T>(Future<T> Function()) _runSerialized;
  final void Function({required bool success, required String message})
  _feedback;

  bool _isRunning = false;

  bool get isRunning => _isRunning;

  /// Returns null when another pull is already in progress.
  Future<SyncResult?> run() async {
    if (_isRunning) return null;

    _isRunning = true;
    try {
      final result = await _runSerialized(
        () => _getCurrentSync().pullToLocal(),
      );
      _feedback(
        success: result.success,
        message: '同步至本地${result.success ? '成功' : '失败'}：${result.message}',
      );
      return result;
    } catch (error) {
      _feedback(success: false, message: '同步至本地失败：$error');
      rethrow;
    } finally {
      _isRunning = false;
    }
  }
}
