import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:isar/isar.dart';

import '../../core/models/todo_item.dart';
import '../../core/providers/providers.dart';
import '../../core/services/services.dart';

Future<DateTime?> pickTodoTargetDate(
  BuildContext context, {
  DateTime? initialDate,
}) {
  final today = startOfTodoDay(DateTime.now());
  final initial =
      initialDate == null || startOfTodoDay(initialDate).isBefore(today)
      ? today
      : startOfTodoDay(initialDate);
  return showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: today,
    lastDate: today.add(const Duration(days: 3650)),
  );
}

class TodoSelectableTile extends StatelessWidget {
  const TodoSelectableTile({
    super.key,
    required this.todo,
    required this.selected,
    required this.onSelected,
    this.onToggleCompleted,
  });

  final TodoItem todo;
  final bool selected;
  final ValueChanged<bool> onSelected;
  final VoidCallback? onToggleCompleted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final due = todo.dueDate;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        dense: true,
        leading: todo.isCompleted
            ? Icon(Icons.check_circle_rounded, color: theme.colorScheme.primary)
            : Checkbox(
                value: selected,
                onChanged: (value) => onSelected(value ?? false),
              ),
        title: Text(
          todo.title.trim().isEmpty ? '未命名待办' : todo.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            decoration: todo.isCompleted ? TextDecoration.lineThrough : null,
          ),
        ),
        subtitle: due == null
            ? const Text('未指定日期')
            : Text(DateFormat('yyyy-MM-dd HH:mm').format(due)),
        trailing: todo.isCompleted
            ? null
            : IconButton(
                tooltip: '标记完成',
                icon: const Icon(Icons.done_rounded),
                onPressed: onToggleCompleted,
              ),
      ),
    );
  }
}

class TodoRescheduleControls extends StatelessWidget {
  const TodoRescheduleControls({
    super.key,
    required this.targetDate,
    required this.selectedCount,
    required this.busy,
    required this.onPickTarget,
    required this.onRescheduleSelected,
    this.onRescheduleGroup,
    this.groupLabel,
  });

  final DateTime targetDate;
  final int selectedCount;
  final bool busy;
  final VoidCallback onPickTarget;
  final VoidCallback onRescheduleSelected;
  final VoidCallback? onRescheduleGroup;
  final String? groupLabel;

  @override
  Widget build(BuildContext context) {
    final dateLabel = DateFormat('yyyy-MM-dd').format(targetDate);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Icon(Icons.low_priority_rounded, size: 18),
            Text('目标日期：$dateLabel'),
            OutlinedButton.icon(
              onPressed: busy ? null : onPickTarget,
              icon: const Icon(Icons.event_rounded, size: 18),
              label: const Text('选择日期'),
            ),
            FilledButton.tonalIcon(
              onPressed: busy || selectedCount == 0
                  ? null
                  : onRescheduleSelected,
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.arrow_forward_rounded, size: 18),
              label: Text('顺延已勾选 ($selectedCount)'),
            ),
            if (onRescheduleGroup != null)
              OutlinedButton.icon(
                onPressed: busy ? null : onRescheduleGroup,
                icon: const Icon(Icons.select_all_rounded, size: 18),
                label: Text(groupLabel ?? '顺延当前范围'),
              ),
          ],
        ),
      ),
    );
  }
}

class TodoCalendarPage extends ConsumerStatefulWidget {
  const TodoCalendarPage({super.key});

  @override
  ConsumerState<TodoCalendarPage> createState() => _TodoCalendarPageState();
}

class _TodoCalendarPageState extends ConsumerState<TodoCalendarPage> {
  DateTime _targetDate = startOfTodoDay(DateTime.now());

  Future<void> _pickTargetDate() async {
    final picked = await pickTodoTargetDate(context, initialDate: _targetDate);
    if (picked != null && mounted) setState(() => _targetDate = picked);
  }

  Future<void> _reschedule({required bool selectedDate}) async {
    final notifier = ref.read(todoCalendarNotifierProvider.notifier);
    try {
      final count = selectedDate
          ? await notifier.rescheduleSelectedDate(_targetDate)
          : await notifier.rescheduleSelected(_targetDate);
      if (!mounted) return;
      publishAppFeedback(
        success: true,
        message: count == 0 ? '没有可顺延的待办' : '已顺延 $count 条待办',
      );
    } catch (error) {
      if (!mounted) return;
      publishAppFeedback(success: false, message: '顺延失败：$error');
    }
  }

  Future<void> _toggleTodo(TodoItem todo) async {
    await ref.read(todoNotifierProvider.notifier).toggle(todo);
    if (mounted) {
      await ref.read(todoCalendarNotifierProvider.notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(todoCalendarNotifierProvider);
    final notifier = ref.read(todoCalendarNotifierProvider.notifier);
    final compact = MediaQuery.sizeOf(context).width < 720;
    return Scaffold(
      appBar: AppBar(
        title: const Text('待办月视图'),
        actions: [
          IconButton(
            tooltip: '回到本月',
            onPressed: () {
              final now = DateTime.now();
              notifier.loadMonth(now, selectedDate: now);
            },
            icon: const Icon(Icons.today_rounded),
          ),
          IconButton(
            tooltip: '刷新',
            onPressed: notifier.refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              compact ? 10 : 20,
              12,
              compact ? 10 : 20,
              24,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _MonthHeader(
                  month: state.month,
                  onPrevious: () => notifier.loadMonth(
                    DateTime(state.month.year, state.month.month - 1),
                  ),
                  onNext: () => notifier.loadMonth(
                    DateTime(state.month.year, state.month.month + 1),
                  ),
                ),
                const SizedBox(height: 10),
                _buildMonthGrid(context, state, notifier, compact),
                const SizedBox(height: 12),
                TodoRescheduleControls(
                  targetDate: _targetDate,
                  selectedCount: state.selectedIds.length,
                  busy: state.actionInProgress,
                  onPickTarget: _pickTargetDate,
                  onRescheduleSelected: () => _reschedule(selectedDate: false),
                  onRescheduleGroup: () => _reschedule(selectedDate: true),
                  groupLabel: '顺延当天未完成',
                ),
                _buildDateTasks(context, state, notifier),
                const SizedBox(height: 12),
                _buildUndatedTasks(context, state, notifier),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMonthGrid(
    BuildContext context,
    TodoCalendarState state,
    TodoCalendarNotifier notifier,
    bool compact,
  ) {
    return state.summaries.when(
      loading: () => const SizedBox(
        height: 220,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => _InlineError(message: '月份加载失败：$error'),
      data: (summaries) {
        final byDate = {for (final summary in summaries) summary.date: summary};
        final first = startOfTodoMonth(state.month);
        final leading = first.weekday - 1;
        final dayCount = endOfTodoMonth(first).difference(first).inDays;
        final cellCount = leading + dayCount;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                for (final label in ['一', '二', '三', '四', '五', '六', '日'])
                  Expanded(
                    child: Center(
                      child: Text(
                        label,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: cellCount,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                crossAxisSpacing: compact ? 4 : 8,
                mainAxisSpacing: compact ? 4 : 8,
                childAspectRatio: compact ? 1.15 : 1.5,
              ),
              itemBuilder: (context, index) {
                if (index < leading) return const SizedBox.shrink();
                final date = first.add(Duration(days: index - leading));
                final summary = byDate[date];
                final selected = isTodoSameDay(date, state.selectedDate);
                final inMonth = date.month == first.month;
                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => notifier.selectDate(date),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: selected
                          ? Theme.of(context).colorScheme.primaryContainer
                          : Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest
                                .withValues(alpha: inMonth ? 0.8 : 0.35),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).dividerColor,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${date.day}',
                            style: TextStyle(
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: inMonth
                                  ? null
                                  : Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const Spacer(),
                          if (summary != null && summary.hasTasks)
                            Text(
                              '${summary.activeCount}/${summary.totalCount}',
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildDateTasks(
    BuildContext context,
    TodoCalendarState state,
    TodoCalendarNotifier notifier,
  ) {
    return state.items.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => _InlineError(message: '任务加载失败：$error'),
      data: (items) => _TaskSection(
        title: '${DateFormat('yyyy年MM月dd日').format(state.selectedDate)} 的任务',
        items: items,
        selectedIds: state.selectedIds,
        hasMore: state.hasMore,
        onLoadMore: notifier.loadMoreSelectedDate,
        onToggle: (todo, selected) =>
            notifier.toggleSelection(todo.id, selected),
        onToggleCompleted: _toggleTodo,
      ),
    );
  }

  Widget _buildUndatedTasks(
    BuildContext context,
    TodoCalendarState state,
    TodoCalendarNotifier notifier,
  ) {
    return state.undated.when(
      loading: () => const SizedBox.shrink(),
      error: (error, _) => _InlineError(message: '未指定日期任务加载失败：$error'),
      data: (items) {
        if (items.isEmpty) return const SizedBox.shrink();
        return _TaskSection(
          title: '未指定日期',
          items: items,
          selectedIds: state.selectedIds,
          hasMore: state.hasMoreUndated,
          onLoadMore: notifier.loadMoreUndated,
          onToggle: (todo, selected) =>
              notifier.toggleSelection(todo.id, selected),
          onToggleCompleted: _toggleTodo,
        );
      },
    );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({
    required this.month,
    required this.onPrevious,
    required this.onNext,
  });

  final DateTime month;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(onPressed: onPrevious, icon: const Icon(Icons.chevron_left)),
        Expanded(
          child: Text(
            DateFormat('yyyy年MM月').format(month),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        IconButton(onPressed: onNext, icon: const Icon(Icons.chevron_right)),
      ],
    );
  }
}

class _TaskSection extends StatelessWidget {
  const _TaskSection({
    required this.title,
    required this.items,
    required this.selectedIds,
    required this.hasMore,
    required this.onLoadMore,
    required this.onToggle,
    required this.onToggleCompleted,
  });

  final String title;
  final List<TodoItem> items;
  final Set<Id> selectedIds;
  final bool hasMore;
  final VoidCallback onLoadMore;
  final void Function(TodoItem todo, bool selected) onToggle;
  final ValueChanged<TodoItem> onToggleCompleted;

  @override
  Widget build(BuildContext context) {
    return SelectionArea(
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (items.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('没有待办'),
                ),
              for (final todo in items)
                TodoSelectableTile(
                  todo: todo,
                  selected: selectedIds.contains(todo.id),
                  onSelected: (value) => onToggle(todo, value),
                  onToggleCompleted: () => onToggleCompleted(todo),
                ),
              if (hasMore)
                Align(
                  alignment: Alignment.center,
                  child: TextButton.icon(
                    onPressed: onLoadMore,
                    icon: const Icon(Icons.expand_more_rounded),
                    label: const Text('加载更多'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(padding: const EdgeInsets.all(16), child: Text(message)),
    );
  }
}
