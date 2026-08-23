# 统一提示、同步入口与性能优化实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在不改变现有页面结构的前提下，统一 Windows/Android 应用内提示、增加 Windows“同步至本地”按钮、修复禁用图片同步后的增量误同步，并用回归测试保护同步性能边界。

**Architecture:** 复用现有 `IncrementalSyncService.toastStream` 作为唯一应用内反馈总线；页面只发布事件，不直接创建 `SnackBar`。本地数据仍通过 `DatabaseService.changes` 进入即时增量队列，图片策略在队列入口和三个后端单条推送入口双重过滤；Windows 按钮调用现有 `CloudSyncService.pullToLocal`，完成后依赖 `cloudDataChanged` 刷新 provider。

**Tech Stack:** Flutter/Dart、Riverpod、Isar、Git CLI/REST/SSH 云同步后端、`flutter_test`。

**Spec:** `docs/superpowers/specs/2026-08-23-unified-feedback-and-sync-performance-design.md`

## Global Constraints

- 不改变现有 Windows/Android 页面布局、导航结构、数据模型、加密协议和云端文件格式。
- 所有应用内消息必须复用现有底部提示条；禁止新增直接 `ScaffoldMessenger.showSnackBar`。
- 图片同步开关关闭时，图片只保存本地，不入增量队列、不上传、不产生同步失败/成功提示。
- 本地新增、修改、删除继续即时增量同步；自动轮询继续使用配置间隔（默认 30 分钟）。
- 同步入口必须经 `CloudSyncCoordinator` 串行化；同步完成依赖 `DatabaseService.cloudDataChanged` 刷新业务 provider。
- 每个生产修改前必须先有会失败的测试；每个任务独立运行相关测试后再进入下一任务。

## 文件地图

- Create: `lib/core/services/app_feedback.dart` — 统一应用内反馈发布入口。
- Modify: `lib/core/services/incremental_sync_service.dart` — 图片事件入队过滤及跳过语义。
- Modify: `lib/core/services/git_sync_service.dart` — Git 增量图片防御过滤。
- Modify: `lib/core/services/rest_cloud_sync_service.dart` — REST 增量图片防御过滤。
- Modify: `lib/core/services/ssh_git_sync_service.dart` — SSH 增量图片防御过滤和跳过返回值。
- Modify: `lib/features/shell/main_shell.dart` — Windows TabBar 尾部同步按钮、统一提示调用和操作状态。
- Modify: `lib/features/clipboard/home_page.dart`, `lib/features/clipboard/clipboard_page.dart`, `lib/features/notes/notes_page.dart`, `lib/features/todo/todo_page.dart`, `lib/features/shell/cloud_sync_settings.dart` — 移除直接 SnackBar，改用统一反馈。
- Create: `test/app_feedback_test.dart` — 反馈事件测试。
- Modify: `test/automatic_sync_policy_test.dart` — 图片事件过滤和队列行为测试。
- Create: `lib/core/services/manual_pull_action.dart` — 可注入依赖的手动拉取控制器。
- Create: `test/manual_pull_action_test.dart` — 手动拉取控制器/服务行为测试。
- Create: `docs/cloud-sync-mechanism-audit-2026-08-23.md` — 云同步机制审计报告。

---

### Task 1: 建立统一应用内反馈入口

**Files:**
- Create: `lib/core/services/app_feedback.dart`
- Modify: `lib/core/services/services.dart`
- Test: `test/app_feedback_test.dart`

**Interfaces:**
- Produces `void publishAppFeedback({required bool success, required String message})`.
- Consumes `IncrementalSyncService.showToast` and exposes no `BuildContext` dependency.

- [ ] **Step 1: Write the failing test**

Add a test that subscribes to `IncrementalSyncService().toastStream`, calls the new publisher, and asserts the emitted `SyncToastEvent` fields:

```dart
test('publishes page feedback through the shared toast stream', () async {
  final eventFuture = IncrementalSyncService().toastStream.first;
  publishAppFeedback(success: true, message: '已复制到剪贴板');
  final event = await eventFuture;
  expect(event.success, isTrue);
  expect(event.message, '已复制到剪贴板');
});
```

- [ ] **Step 2: Run test to verify it fails**

Run `flutter test test/app_feedback_test.dart --reporter compact`.
Expected: compile failure because `app_feedback.dart` and `publishAppFeedback` do not exist.

- [ ] **Step 3: Write minimal implementation**

Create:

```dart
import 'incremental_sync_service.dart';

void publishAppFeedback({required bool success, required String message}) {
  IncrementalSyncService().showToast(success: success, message: message);
}
```

Export it from `lib/core/services/services.dart` using the repository's existing export style.

- [ ] **Step 4: Run test to verify it passes**

Run `flutter test test/app_feedback_test.dart --reporter compact`; expected PASS.

- [ ] **Step 5: Commit**

Run:

```powershell
git add lib/core/services/app_feedback.dart lib/core/services/services.dart test/app_feedback_test.dart
git commit -m "feat: centralize in-app feedback events"
```

### Task 2: Replace direct black SnackBars

**Files:**
- Modify: `lib/features/clipboard/home_page.dart`
- Modify: `lib/features/clipboard/clipboard_page.dart`
- Modify: `lib/features/notes/notes_page.dart`
- Modify: `lib/features/todo/todo_page.dart`
- Modify: `lib/features/shell/main_shell.dart`
- Modify: `lib/features/shell/cloud_sync_settings.dart`
- Test: `test/app_feedback_test.dart`

**Interfaces:**
- Consumes `publishAppFeedback` from Task 1.
- Produces no direct `SnackBar` construction in `lib/`.

- [ ] **Step 1: Write the failing static regression test**

Add a test that reads all Dart files under `lib` and fails if a production file contains `showSnackBar(` or `SnackBar(`. Exclude comments only by checking code lines after trimming; the expected baseline intentionally fails because the current files contain direct calls.

```dart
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
  expect(offenders, isEmpty, reason: offenders.join('\\n'));
});
```

- [ ] **Step 2: Run test to verify it fails**

Run `flutter test test/app_feedback_test.dart --reporter compact`.
Expected: FAIL listing the current page files.

- [ ] **Step 3: Replace calls with the shared publisher**

For success paths use `publishAppFeedback(success: true, message: message)`. For error paths use `success: false`. Remove `hideCurrentSnackBar()` chains; the overlay already replaces the current message and cancels its timer. Keep `mounted` guards around asynchronous callbacks.

- [ ] **Step 4: Run test to verify it passes**

Run `flutter test test/app_feedback_test.dart --reporter compact`; expected PASS. Then run `dart analyze --fatal-infos` to catch imports and context mistakes.

- [ ] **Step 5: Commit**

```powershell
git add lib/features test/app_feedback_test.dart
git commit -m "fix: route app messages through green feedback overlay"
```

### Task 3: Filter disabled image events before incremental sync

**Files:**
- Modify: `lib/core/services/incremental_sync_service.dart`
- Modify: `lib/core/services/git_sync_service.dart`
- Modify: `lib/core/services/rest_cloud_sync_service.dart`
- Modify: `lib/core/services/ssh_git_sync_service.dart`
- Test: `test/automatic_sync_policy_test.dart`

**Interfaces:**
- Consumes `CloudSyncConfig.syncClipboardImages` and `DatabaseService.getClipboardItemById`.
- Produces `bool shouldQueueIncrementalEvent(DataChangeEvent event, {required bool syncClipboardImages, ClipboardItem? clipboardItem})` as a pure helper in `incremental_sync_service.dart` for deterministic tests.

- [ ] **Step 1: Write failing pure-policy tests**

Add tests for image disabled, image enabled, and text event:

```dart
test('disabled image sync rejects clipboard image events', () {
  final image = ClipboardItem.withData(type: ClipboardItemType.image, imageData: [1]);
  expect(shouldQueueIncrementalEvent(
    const DataChangeEvent(dataType: 'clipboard', op: DataOp.create, localId: 1),
    syncClipboardImages: false,
    clipboardItem: image,
  ), isFalse);
});

test('text events remain eligible when image sync is disabled', () {
  expect(shouldQueueIncrementalEvent(
    const DataChangeEvent(dataType: 'clipboard', op: DataOp.create, localId: 1),
    syncClipboardImages: false,
    clipboardItem: ClipboardItem.withData(type: ClipboardItemType.text, textContent: 'x'),
  ), isTrue);
});
```

- [ ] **Step 2: Run test to verify it fails**

Run `flutter test test/automatic_sync_policy_test.dart --reporter compact`.
Expected: compile failure because the policy helper is missing.

- [ ] **Step 3: Implement the queue policy and use it in `_onEvent`**

Implement the pure helper so non-clipboard events return `true`, clipboard deletes return `true` (tombstones must propagate), and clipboard create/update image events return `syncClipboardImages`. In `_onEvent`, asynchronously load the clipboard row only for clipboard create/update before calling `_queue.enqueue`; if the row is missing, leave existing retry behavior unchanged for deletes and do not create a false success toast.

- [ ] **Step 4: Add backend defense tests and guards**

In each `pushSingle` implementation, short-circuit a disabled image create/update before any repository/API work. Return `null` from Git/REST and return the existing sync ID only as a no-op in SSH while ensuring `_hasPendingPush` remains false. Add a small pure helper or branch-level test demonstrating no commit/upload is requested.

- [ ] **Step 5: Run focused tests**

Run `flutter test test/automatic_sync_policy_test.dart test/rest_incremental_push_test.dart test/git_incremental_push_test.dart test/ssh_sync_index_test.dart --reporter compact`; expected PASS. Verify no “同步图片” toast is emitted by the queue tests.

- [ ] **Step 6: Commit**

```powershell
git add lib/core/services/incremental_sync_service.dart lib/core/services/git_sync_service.dart lib/core/services/rest_cloud_sync_service.dart lib/core/services/ssh_git_sync_service.dart test/automatic_sync_policy_test.dart
git commit -m "fix: skip disabled clipboard images in incremental sync"
```

### Task 4: Add Windows pull-to-local button

**Files:**
- Create: `lib/core/services/manual_pull_action.dart`
- Modify: `lib/core/services/services.dart`
- Modify: `lib/features/shell/main_shell.dart`
- Create: `test/manual_pull_action_test.dart`

**Interfaces:**
- Consumes `CloudSyncCoordinator`, `getCloudSyncService`, and `publishAppFeedback`.
- Produces a public `ManualPullAction` that serializes `pullToLocal` and reports the result; `_MainShellState` owns only the button wiring.

- [ ] **Step 1: Write the failing behavior test**

Add a testable `ManualPullAction` class in `lib/core/services/manual_pull_action.dart` with constructor dependencies `CloudSyncService sync`, `Future<T> Function<T>(Future<T> Function()) runSerialized`, and `void Function({required bool success, required String message}) feedback`. Test that a successful fake service calls `pullToLocal` once, passes through `SyncResult.pulled`, and emits a success message; a second call while busy is ignored.

- [ ] **Step 2: Run test to verify it fails**

Run `flutter test test/manual_pull_action_test.dart --reporter compact`; expected compile failure because the action class does not exist.

- [ ] **Step 3: Implement the action and button**

Instantiate `ManualPullAction` from `_MainShellState`, place a `FilledButton.tonalIcon` after the Windows `TabBar` in the existing top navigation row, use `Icons.cloud_download_rounded`, label `同步`, and disable it while `action.isRunning`. Pass `CloudSyncCoordinator.shared.run` as `runSerialized`; publish `同步至本地成功：${result.message}` or `同步至本地失败：${result.message}` through `publishAppFeedback`.

- [ ] **Step 4: Run focused tests and analyze**

Run `flutter test test/manual_pull_action_test.dart test/cloud_sync_refresh_test.dart --reporter compact` and `dart analyze --fatal-infos`; expected PASS and no diagnostics.

- [ ] **Step 5: Commit**

```powershell
git add lib/features/shell/main_shell.dart test/manual_pull_action_test.dart
git commit -m "feat: add Windows pull-to-local sync action"
```

### Task 5: Document cloud sync mechanisms

**Files:**
- Create: `docs/cloud-sync-mechanism-audit-2026-08-23.md`

- [ ] **Step 1: Write the audit document**

Document the actual code paths and invariants with file references:

```markdown
# 云同步机制审计（2026-08-23）

## 入口与后端
- `CloudSyncService`: common contract in `lib/core/services/cloud_sync_service.dart`.
- Windows Git CLI: `GitSyncService` in `lib/core/services/git_sync_service.dart`.
- REST: `RestCloudSyncService` in `lib/core/services/rest_cloud_sync_service.dart`.
- SSH wire protocol: `SshGitSyncService` in `lib/core/services/ssh_git_sync_service.dart`.

## Local change flow
DatabaseService -> DataChangeEvent -> IncrementalSyncService -> ImmediateSyncEventQueue -> pushSingle/pushTombstone -> commitAndPush.

## Remote files and index
Each data type is stored under its type directory using `<syncId>.json`; the encrypted envelope includes the data type and sync ID. The compact remote index records digest, update time, and deletion entries so polling can avoid downloading unchanged payloads.
```

The completed document must explicitly describe create/update (stable sync ID filename), deletion tombstones and 30-day cleanup, remote index/digest, full sync vs pull-only vs index polling, AES envelope, retry/serialization, image opt-out semantics, cloudDataChanged refresh, and known limits (service-provider garbage collection and network failures).

- [ ] **Step 2: Verify references and completeness**

Run `rg -n 'CloudSyncService|IncrementalSyncService|pushTombstone|syncClipboardImages|cloudDataChanged|pullToLocal|clearCloudData' docs/cloud-sync-mechanism-audit-2026-08-23.md`; expected every mechanism appears. Run `git diff --check`.

- [ ] **Step 3: Commit**

```powershell
git add docs/cloud-sync-mechanism-audit-2026-08-23.md
git commit -m "docs: audit cloud sync mechanisms"
```

### Task 6: Full verification and performance regression pass

**Files:**
- Modify only if a test exposes a regression; otherwise no production files.

- [ ] **Step 1: Run focused suites**

```powershell
flutter test test/app_feedback_test.dart test/automatic_sync_policy_test.dart test/manual_pull_action_test.dart test/cloud_sync_stability_test.dart test/cloud_sync_scheduler_test.dart test/cloud_sync_refresh_test.dart --reporter compact
```

- [ ] **Step 2: Run the complete test suite**

Run `flutter test --reporter compact`; expected all existing tests plus new tests pass.

- [ ] **Step 3: Run static analysis and formatting checks**

Run `dart analyze --fatal-infos`, `dart format --output=none --set-exit-if-changed lib test`, and `git diff --check`; expected exit code 0.

- [ ] **Step 4: Inspect direct notification calls**

Run `rg -n 'showSnackBar\\(|SnackBar\\(' lib --glob '*.dart'`; expected no matches outside comments/documentation.

- [ ] **Step 5: Commit verification-only fixes if needed**

If a focused or full test exposes a real regression, add its failing test and minimal fix before committing with `test: harden sync feedback and performance regression`.
