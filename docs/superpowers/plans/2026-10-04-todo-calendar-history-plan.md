# 待办月视图与历史未完成实施计划

> 目标：在 Windows/Android 共享待办业务层上增加低内存的月视图、历史未完成页和批量顺延能力，不改变现有待办首页的视觉与核心交互。

## 1. 数据查询与领域操作（先测试）

**文件：**

- `lib/core/services/database_service.dart`
- `lib/core/services/todo_calendar_service.dart`（新增）
- `test/todo_calendar_query_test.dart`（新增）
- `test/todo_batch_reschedule_test.dart`（新增）

**步骤：**

1. 为月度日期边界、历史未完成筛选、未指定日期筛选、跨月/跨年目标日期编写失败测试。
2. 为批量顺延编写测试：只更新未完成任务、保留 `id/syncId`、保留时间部分、跳过已完成/不存在任务、空集合无副作用。
3. 在 Isar QueryBuilder 内实现有界查询：月度每日计数、日期分页、历史分页、未指定日期分页。
4. 在单个事务中实现 `rescheduleTodos`，提交后集中发送增量变更事件并返回实际更新数量。
5. 运行新增服务测试和现有数据库/同步测试，确认先红后绿。

## 2. Riverpod 状态与刷新边界（先测试）

**文件：**

- `lib/core/providers/todo_calendar_provider.dart`（新增）
- `lib/core/providers/providers.dart`
- `test/todo_calendar_provider_test.dart`（新增）

**步骤：**

1. 为月视图状态定义当前月份、选中日期、日期计数、日期任务页和选中 ID。
2. 为历史页定义分页状态、按月分组数据、未指定日期页和选中 ID。
3. 订阅 `cloudDataChanged`，只失效当前查询并重新读一页，不叠加旧快照。
4. 将页大小固定在有限范围，滚动加载前释放已离开的页缓存。
5. 为云端刷新、重复加载、顺延成功/失败编写状态测试。

## 3. 全屏月视图页面（先测试）

**文件：**

- `lib/features/todo/todo_calendar_page.dart`（新增）
- `lib/features/todo/todo_page.dart`
- `test/todo_calendar_widget_test.dart`（新增）

**步骤：**

1. 添加待办工具栏的月视图入口，并使用与设置页相同的右侧滑入全屏路由。
2. 实现轻量月历网格，只绑定日期计数 DTO。
3. 实现日期详情分页、未指定日期分组、任务勾选和“顺延当天/顺延已勾选”。
4. 目标日期选择器默认今天并禁止过去日期；顺延后等待事务及刷新完成再更新 UI。
5. Widget 测试覆盖路由入口、日期切换、勾选、批量按钮、空状态和 Android/Windows 尺寸。

## 4. 全屏历史未完成页面（先测试）

**文件：**

- `lib/features/todo/todo_history_page.dart`（新增）
- `lib/features/todo/todo_page.dart`
- `test/todo_history_widget_test.dart`（新增）

**步骤：**

1. 添加历史未完成入口及全屏二级路由。
2. 以 `yyyy-MM` 降序渲染可折叠分组，滚动到底部才查询更早页。
3. 显示未指定日期分组，支持选中、顺延本组和顺延已勾选。
4. Widget 测试覆盖月份分组顺序、未完成过滤、分页和顺延反馈。

## 5. 性能与回归验证

**文件：**

- `test/todo_large_dataset_test.dart`（新增）
- `docs/superpowers/verification/2026-10-04-todo-calendar-history-verification.md`（新增）

**步骤：**

1. 构造 10,000 条待办，验证月视图首次查询不返回全表对象，历史页按页增长。
2. 验证批量顺延只产生选中 ID 对应的增量事件，不触发全量同步路径。
3. 运行 `flutter test`、`flutter analyze`、格式检查和相关 Widget 测试。
4. 在 Windows 和 Android release 构建中验证页面可编译；不覆盖现有用户数据和输出文件。
5. 记录测试结果、已知限制和构建产物路径。

## 提交顺序

1. `test: add todo calendar query and batch reschedule coverage`
2. `feat: add bounded todo calendar data APIs`
3. `feat: add todo calendar and history providers`
4. `feat: add full-screen todo calendar page`
5. `feat: add full-screen todo history page`
6. `test: verify todo views stay bounded for large datasets`
7. `docs: record todo calendar verification`

每一步只提交对应范围，保留工作树中既有的生成文件和未跟踪运行时资产，不执行清理或重置。
