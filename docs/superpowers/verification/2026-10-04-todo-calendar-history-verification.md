# 待办月视图与历史未完成验证记录

## 功能验证

- 月视图按月份显示日期网格，日期数量通过有界 Isar `count` 查询获得，不加载整月任务正文。
- 点击日期后按页查询当天任务，默认页大小为 50。
- 历史未完成按 `dueDate < 今天 && isCompleted == false` 查询，并在 UI 中按月份降序分组。
- 无截止日期的未完成任务单独进入“未指定日期”分组。
- 顺延目标日期默认今天，日期选择器拒绝过去日期。
- “顺延当天未完成”按日期范围查询 ID；“顺延已勾选”按本地 ID 集合处理；历史页支持整月或勾选顺延。
- 批量顺延在单个 Isar 事务中更新，保留本地 ID、云端 `syncId` 和原有时分秒，并在提交后发出增量变更事件。
- 完成任务、云端刷新和顺延完成后，二级页面重新查询，避免旧快照继续显示。
- Windows 与 Android 入口使用相同页面和状态层，二级页面采用右侧滑入的全屏路由。

## 自动化测试

执行命令：

```text
flutter test
```

结果：243 个测试全部通过。

新增覆盖：

- `test/todo_calendar_query_test.dart`
- `test/todo_batch_reschedule_test.dart`
- `test/todo_calendar_widget_test.dart`
- `test/todo_large_dataset_test.dart`

## 静态分析

执行命令：

```text
flutter analyze
```

结果：新增代码无错误。仓库仍有两个既有测试文件的未使用导入警告：

- `test/git_incremental_push_test.dart`
- `test/ssh_sync_index_test.dart`

本次没有修改无关测试文件。

## Release 编译

### Windows

```text
flutter build windows --release
```

结果：成功。

产物：

`build/windows/x64/runner/Release/jerry_suite.exe`

SHA-256：`1AF54F33F1DAAB52251B32873666B0CA72FA9451D10534EE3704A28EC63E7291`

### Android

```text
flutter build apk --release
```

结果：成功，APK 约 71.7 MB。

产物：

`build/app/outputs/flutter-apk/app-release.apk`

SHA-256：`9B5D0ADF2108A0B77C9D0583ED526C1ECCD1C72E47B952705CE57F56721E2629`

APK 签名校验：v2 scheme `true`，签名者数量为 1。

## 性能边界说明

- 月视图只保留 31 个日期计数 DTO、当前日期页和选中 ID。
- 历史和未指定日期列表按 50 条分页，只有用户主动加载更多时才增长。
- 批量顺延不会把整个月或整个历史表复制到 UI 内存；日期/月份范围先取 ID，再在事务内逐条读取和写入。
- 10,000 条待办的分组稳定性和页大小上限已由 `todo_large_dataset_test.dart` 覆盖。

## 未执行项

- 本次只完成 release 编译验证，没有安装到实体 Android 手机，也没有生成 Inno Setup 安装包；如需交付安装包，可在该工作树上继续执行既有安装脚本。
