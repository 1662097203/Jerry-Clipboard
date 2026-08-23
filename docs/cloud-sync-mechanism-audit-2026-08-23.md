# 云同步机制审计（2026-08-23）

本文按当前代码审计，不定义新的协议或行为。行号以审计时工作树中的文件为准。

## 入口与后端

`CloudSyncService` 是三种传输的共同契约：仓库初始化、完整双向同步、全量推送、全量拉取、仅拉取、单条推送、墓碑推送以及 `commitAndPush` 均在 [`lib/core/services/cloud_sync_service.dart:75-128`](../lib/core/services/cloud_sync_service.dart) 声明。清空能力是独立的可选操作：默认实现返回“不支持”；接口还区分清空数据、清空数据并重写历史、按类型清空（同文件 `:136-157`）。

- Windows/桌面非 SSH 使用 `GitSyncService`（Git CLI）；它在本地工作树写文件，随后 fetch、处理远端领先关系并 commit/push（[`lib/core/services/git_sync_service.dart:2255-2310`](../lib/core/services/git_sync_service.dart)）。
- REST 后端使用 `RestCloudSyncService`（Contents API + Token）。每条 PUT/删除已经是远端提交，`commitAndPush` 明确是 no-op true（[`lib/core/services/rest_cloud_sync_service.dart:1034-1044`](../lib/core/services/rest_cloud_sync_service.dart)、`:1231-1237`）。
- SSH 后端使用 `SshGitSyncService`，通过 Dart SSH 直接调用 `git-upload-pack`/`git-receive-pack`，不依赖系统 Git CLI（[`lib/core/services/ssh_git_sync_service.dart:1-5`](../lib/core/services/ssh_git_sync_service.dart)、`:260-375`）。其增量事件先在内存中置 `_hasPendingPush`，由一次 `commitAndPush` 重建并推送整棵同步树（`:819-874`）。

生产调用方应将同步入口经 `CloudSyncCoordinator` 排队；协调器以 future tail 保证同一 isolate 内严格串行，避免 Git 锁、索引和状态文件互相覆盖（[`lib/core/services/cloud_sync_coordinator.dart:3-38`](../lib/core/services/cloud_sync_coordinator.dart)）。这是调用方约束而非传输层内部锁，各后端的公共同步操作还会通过 `DatabaseService.runCloudSyncBatch` 包住远端写入。

Windows 顶部手动拉取持有的是 `getCloudSyncService` 解析器，而不是初始化时的后端实例；`ManualPullAction` 在 coordinator 实际开始该操作时解析服务后再调用 `pullToLocal`（[`lib/features/shell/main_shell.dart:24-113`](../lib/features/shell/main_shell.dart)、[`lib/core/services/manual_pull_action.dart:5-32`](../lib/core/services/manual_pull_action.dart)）。因此设置页切换或重置后端而 shell 仍存活时，下一次手动拉取会使用当前服务，同时仍保持队列串行化。

## 本地变更路径

业务写入由 `DatabaseService` 发出 `changes` 流中的 `DataChangeEvent`（类型、create/update/delete、可选 `syncId` 和本地 Isar id；[`lib/core/services/database_service.dart:24-55`](../lib/core/services/database_service.dart)）。云端回写期间 `_isSyncingFromCloud` 会抑制再次发出增量事件（`:325-385`），因此不会形成 pull→push 循环。

实际即时路径是：

`DatabaseService.changes` → `IncrementalSyncService._onEvent` → `IncrementalEventIngress` → `ImmediateSyncEventQueue` → `_flushQueuedEvents` → create/update 调 `pushSingle`，delete 调 `pushTombstone` → 有成功项时调 `commitAndPush`（[`lib/core/services/incremental_sync_service.dart:272-355`](../lib/core/services/incremental_sync_service.dart)、`:410-505`）。

队列以微任务合并同一对象的连续事件；delete 优先于后续同对象写入。批次开始前先等待删除状态持久化，随后经 coordinator 执行。失败批次按指数退避重试，初始 250ms、最大 30s；异常时原始事件重新入队（同文件 `:56-141`、`:292-309`）。成功提交后才更新同步时间、完成墓碑状态并发出成功提示；部分失败或无成功项会发失败提示。

## 稳定文件名、序列化与加密包络

每个业务对象有稳定的业务 `syncId`。首次单条推送在对象缺少 ID 时生成 UUID、回写本地，然后以 `<数据类型>/<syncId>.json` 写入；后续更新复用同一文件名（Git 实现 [`lib/core/services/git_sync_service.dart:380-415`](../lib/core/services/git_sync_service.dart)；文件名规则 [`lib/core/services/sync_digest_service.dart:19-34`](../lib/core/services/sync_digest_service.dart)）。REST 使用相同的 key/path 语义。没有远端身份的新对象被删除时不生成墓碑（[`lib/core/services/database_service.dart:48-50`](../lib/core/services/database_service.dart)）。

文件内容是 `EncryptedEnvelope` JSON：version、messageId、timestamp、dataType、syncId、`encryption.algorithm/iv/authTag` 和 base64 密文（[`lib/core/models/encrypted_envelope.dart:3-43`](../lib/core/models/encrypted_envelope.dart)）。`CryptoService` 当前统一 AES-256-GCM，每次加密生成新的 nonce；密钥从用户选择/生成的文件加载并缓存（[`lib/core/services/crypto_service.dart:9-22`](../lib/core/services/crypto_service.dart)、`:66-99`）。因此密文不能直接做变更检测；各后端使用明文 JSON 的 SHA-256 digest（[`lib/core/services/sync_digest_service.dart:9-17`](../lib/core/services/sync_digest_service.dart)）。

## 墓碑、索引与 30 天清理

删除不是立即删除云端业务文件，而是向同一稳定路径写入加密 `{deleted:true}` 墓碑；其他设备拉取后删除本地对象（[`lib/core/services/cloud_sync_service.dart:95-104`](../lib/core/services/cloud_sync_service.dart)、[`lib/core/services/git_sync_service.dart:441-455`](../lib/core/services/git_sync_service.dart)）。墓碑只有在远端文件及索引成功提交后才标记 `uploadedAt`；提交失败仍保持 pending，供后续重试（[`lib/core/services/incremental_sync_service.dart:12-25`](../lib/core/services/incremental_sync_service.dart)、`:370-385`）。

`meta/sync_index.json` 是紧凑索引，记录每个 `dataType/syncId` 的 digest、更新时间和 deleted 列表。Git 将 payload、墓碑和加密索引放在同一个 commit 事务边界（[`lib/core/services/git_protocol.dart:16-53`](../lib/core/services/git_protocol.dart)）；Git/SSH 生成索引时会移除已删除条目并保留 tombstone 列表（Git：[`lib/core/services/git_sync_service.dart:1377-1412`](../lib/core/services/git_sync_service.dart)；SSH：[`lib/core/services/ssh_git_sync_service.dart:1451-1501`](../lib/core/services/ssh_git_sync_service.dart)）。REST 先比较远端 digest；相同则跳过 data PUT，仅确认本地 digest，否则 PUT 数据后再更新索引（[`lib/core/services/rest_cloud_sync_service.dart:99-164`](../lib/core/services/rest_cloud_sync_service.dart)）。

本地 `SyncStateStore` 持久化 digest 与删除记录。删除保留期固定为 30 天（[`lib/core/services/sync_state_store.dart:9-13`](../lib/core/services/sync_state_store.dart)）；`DatabaseService.maintainCloudDeletionState` 只清理“已被远端确认且早于 30 天”的本地业务记录，并在本地清理完成后移除状态记录（[`lib/core/services/database_service.dart:1514-1538`](../lib/core/services/database_service.dart)）。REST 的远端过期墓碑清理同样在索引轮询中执行；pending、较新的墓碑和未上传的本地墓碑不能被 GC。

## 完整同步、仅拉取与索引轮询

- `syncOnce` 是完整双向操作：先确保仓库并拉取远端增量，再推送本地数据。REST 明确按“拉取→推送”执行（[`lib/core/services/rest_cloud_sync_service.dart:503-553`](../lib/core/services/rest_cloud_sync_service.dart)）；SSH 复用一次 fetch 的对象集完成拉取和推送（[`lib/core/services/ssh_git_sync_service.dart:632-697`](../lib/core/services/ssh_git_sync_service.dart)）。
- `pullOnly` 只把远端数据应用到本地，不上传本地变更；Windows 顶部“同步”按钮调用 `pullToLocal`，同样不执行本地上传（契约声明见 [`lib/core/services/cloud_sync_service.dart:87-108`](../lib/core/services/cloud_sync_service.dart)，按钮控制器见 [`lib/core/services/manual_pull_action.dart:5-32`](../lib/core/services/manual_pull_action.dart)）。各后端入口仍使用 cloud-sync batch（REST [`lib/core/services/rest_cloud_sync_service.dart:634-660`](../lib/core/services/rest_cloud_sync_service.dart)；Git/SSH 分别在各自 `pullOnly` 实现）。
- 自动调度使用 `RemoteIndexPollingPolicy`：先做墓碑维护，再调用 `syncRemoteIndex`，不会升级为完整同步；默认配置间隔为 30 分钟。Android WorkManager 受平台最小 15 分钟周期及联网约束影响（[`lib/core/services/cloud_sync_scheduler.dart:68-95`](../lib/core/services/cloud_sync_scheduler.dart)、`:121-158`）。
- REST 索引轮询读取加密 `meta/sync_index.json`，只拉取 digest 不同的路径并在完成后清理过期墓碑（[`lib/core/services/rest_cloud_sync_service.dart:174-180`](../lib/core/services/rest_cloud_sync_service.dart)、`:571-631`）。Git 的轮询先 fetch、比较远端 HEAD/已同步 commit cursor，再按 diff 读取 Added/Modified/Deleted 文件（[`lib/core/services/git_sync_service.dart:1451-1525`](../lib/core/services/git_sync_service.dart)）；SSH/Git 当前共享完整 Git transport 路径，不能使用 REST Contents 索引 API，契约默认安全回退到 `syncOnce`（[`lib/core/services/cloud_sync_service.dart:66-74`](../lib/core/services/cloud_sync_service.dart)）。

## 图片关闭语义与云端刷新

`CloudSyncConfig.syncClipboardImages` 默认 false（[`lib/core/models/cloud_sync_config.dart:83-84`](../lib/core/models/cloud_sync_config.dart)）。关闭时图片仍保存本地，但不应进入增量队列、不上传，也不产生该图片的同步成功/失败提示；删除事件仍须传播墓碑。后端入口还保留防御性过滤：Git 在读取 clipboard 行时跳过图片（[`lib/core/services/git_sync_service.dart:259-279`](../lib/core/services/git_sync_service.dart)）；REST 的批量/索引逻辑忽略被策略排除的 clipboard 数据（[`lib/core/services/rest_cloud_sync_service.dart:72-85`](../lib/core/services/rest_cloud_sync_service.dart)）。因此配置在队列入口和单条推送入口都必须生效，不能仅依赖 UI 开关。

一次完整云端 pull 写入 Isar 后，`DatabaseService` 只发出一个 `cloudDataChanged` 边界事件，不按每条记录刷新；provider 订阅该流重新查询（[`lib/core/services/database_service.dart:319-323`](../lib/core/services/database_service.dart)、`:348-380`；例如 [`lib/core/providers/note_provider.dart:1-14`](../lib/core/providers/note_provider.dart)）。这保证 UI 看到完整快照而不是部分 pull。

## 已知服务商、网络与清空限制

网络失败、认证失败、仓库不存在、AES 密钥路径失效都会使同步返回失败并保留可重试状态。SSH fetch/push 有 180 秒超时，并明确提示仓库过大或网络不稳定（[`lib/core/services/ssh_git_sync_service.dart:325-350`](../lib/core/services/ssh_git_sync_service.dart)）。Git CLI 依赖本机 Git 和远端 fetch/push；REST 依赖服务商 Contents API、Token、限流和单文件请求成功。索引更新与 payload 更新不是 REST 的单一事务：payload 成功但索引失败时本地 digest 不确认，下一次会重试。

服务商的 Git 对象 GC、缓存、审计日志可能在历史被重写后仍暂时保留不可达对象；接口注释明确说明 `clearCloudDataAndHistory` 不能保证立即物理擦除（[`lib/core/services/cloud_sync_service.dart:122-128`](../lib/core/services/cloud_sync_service.dart)）。普通 `clearCloudData`/`clearCloudDataType` 只清理云端文件，不改本地数据库；当前 Git CLI 提供实现（[`lib/core/services/git_sync_service.dart:642-706`](../lib/core/services/git_sync_service.dart)），其他后端可返回“不支持”。

结论：同步一致性的关键边界是稳定 `syncId` 文件名、明文 digest 索引、墓碑先持久化后确认、单批次 commit（Git）或 data/index 有序确认（REST）、coordinator 串行化，以及 pull 完成后的单次 `cloudDataChanged` 刷新；上述任一边界因网络或服务商限制失败，都应保留状态并在下一次同步重试。
