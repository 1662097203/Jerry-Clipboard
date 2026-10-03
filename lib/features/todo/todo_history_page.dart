import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:isar/isar.dart';

import '../../core/models/todo_item.dart';
import '../../core/providers/providers.dart';
import '../../core/services/services.dart';
import 'todo_calendar_page.dart';

class TodoHistoryPage extends ConsumerStatefulWidget {
  const TodoHistoryPage({super.key});

  @override
  ConsumerState<TodoHistoryPage> createState() => _TodoHistoryPageState();
}

class _TodoHistoryPageState extends ConsumerState<TodoHistoryPage> {
  DateTime _targetDate = startOfTodoDay(DateTime.now());

  Future<void> _pickTargetDate() async {
    final picked = await pickTodoTargetDate(context, initialDate: _targetDate);
    if (picked != null && mounted) setState(() => _targetDate = picked);
  }

  Future<void> _rescheduleSelected() async {
    try {
      final count = await ref
          .read(todoHistoryNotifierProvider.notifier)
          .rescheduleSelected(_targetDate);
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

  Future<void> _rescheduleMonth(DateTime month) async {
    try {
      final count = await ref
          .read(todoHistoryNotifierProvider.notifier)
          .rescheduleMonth(month, _targetDate);
      if (!mounted) return;
      publishAppFeedback(
        success: true,
        message: count == 0 ? '该月份没有可顺延的待办' : '已顺延 $count 条待办',
      );
    } catch (error) {
      if (!mounted) return;
      publishAppFeedback(success: false, message: '顺延失败：$error');
    }
  }

  Future<void> _toggleTodo(TodoItem todo) async {
    await ref.read(todoNotifierProvider.notifier).toggle(todo);
    if (mounted) {
      await ref.read(todoHistoryNotifierProvider.notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(todoHistoryNotifierProvider);
    final notifier = ref.read(todoHistoryNotifierProvider.notifier);
    final compact = MediaQuery.sizeOf(context).width < 720;
    return Scaffold(
      appBar: AppBar(
        title: const Text('历史未完成'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: notifier.refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            compact ? 10 : 20,
            12,
            compact ? 10 : 20,
            24,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TodoRescheduleControls(
                targetDate: _targetDate,
                selectedCount: state.selectedIds.length,
                busy: state.actionInProgress,
                onPickTarget: _pickTargetDate,
                onRescheduleSelected: _rescheduleSelected,
              ),
              _buildDatedGroups(context, state, notifier),
              const SizedBox(height: 12),
              _buildUndatedGroup(context, state, notifier),
              if (state.hasMore)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: OutlinedButton.icon(
                    onPressed: state.loadingMore ? null : notifier.loadMore,
                    icon: state.loadingMore
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.expand_more_rounded),
                    label: const Text('加载更早月份'),
                  ),
                ),
              if (state.hasMoreUndated)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton.icon(
                    onPressed: state.loadingMoreUndated
                        ? null
                        : notifier.loadMoreUndated,
                    icon: const Icon(Icons.expand_more_rounded),
                    label: const Text('加载更多未指定日期任务'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDatedGroups(
    BuildContext context,
    TodoHistoryState state,
    TodoHistoryNotifier notifier,
  ) {
    return state.items.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => _HistoryError(message: '历史任务加载失败：$error'),
      data: (items) {
        final groups = groupHistoricalTodos(
          items,
          today: DateTime.now(),
        ).months;
        if (groups.isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(child: Text('没有历史未完成任务')),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final entry in groups.entries)
              _HistoryMonthGroup(
                month: entry.key,
                items: entry.value,
                selectedIds: state.selectedIds,
                actionInProgress: state.actionInProgress,
                onRescheduleMonth: () => _rescheduleMonth(entry.key),
                onToggle: (todo, selected) =>
                    notifier.toggleSelection(todo.id, selected),
                onToggleCompleted: _toggleTodo,
              ),
          ],
        );
      },
    );
  }

  Widget _buildUndatedGroup(
    BuildContext context,
    TodoHistoryState state,
    TodoHistoryNotifier notifier,
  ) {
    return state.undated.when(
      loading: () => const SizedBox.shrink(),
      error: (error, _) => _HistoryError(message: '未指定日期任务加载失败：$error'),
      data: (items) {
        if (items.isEmpty) return const SizedBox.shrink();
        return _HistoryMonthGroup(
          month: null,
          items: items,
          selectedIds: state.selectedIds,
          actionInProgress: state.actionInProgress,
          onToggle: (todo, selected) =>
              notifier.toggleSelection(todo.id, selected),
          onToggleCompleted: _toggleTodo,
        );
      },
    );
  }
}

class _HistoryMonthGroup extends StatelessWidget {
  const _HistoryMonthGroup({
    required this.month,
    required this.items,
    required this.selectedIds,
    required this.actionInProgress,
    required this.onToggle,
    required this.onToggleCompleted,
    this.onRescheduleMonth,
  });

  final DateTime? month;
  final List<TodoItem> items;
  final Set<Id> selectedIds;
  final bool actionInProgress;
  final VoidCallback? onRescheduleMonth;
  final void Function(TodoItem todo, bool selected) onToggle;
  final ValueChanged<TodoItem> onToggleCompleted;

  @override
  Widget build(BuildContext context) {
    final title = month == null
        ? '未指定日期'
        : DateFormat('yyyy年MM月').format(month!);
    return SelectionArea(
      child: Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$title（${items.length}）',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (onRescheduleMonth != null)
                    TextButton.icon(
                      onPressed: actionInProgress ? null : onRescheduleMonth,
                      icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                      label: const Text('顺延本月'),
                    ),
                ],
              ),
              const Divider(height: 8),
              for (final todo in items)
                TodoSelectableTile(
                  todo: todo,
                  selected: selectedIds.contains(todo.id),
                  onSelected: (value) => onToggle(todo, value),
                  onToggleCompleted: () => onToggleCompleted(todo),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HistoryError extends StatelessWidget {
  const _HistoryError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: const EdgeInsets.all(16), child: Text(message)),
  );
}
