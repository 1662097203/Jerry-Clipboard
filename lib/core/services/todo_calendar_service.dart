import '../models/todo_item.dart';

class TodoDaySummary {
  const TodoDaySummary({
    required this.date,
    required this.activeCount,
    required this.completedCount,
  });

  final DateTime date;
  final int activeCount;
  final int completedCount;

  int get totalCount => activeCount + completedCount;
  bool get hasTasks => totalCount > 0;
}

class TodoPageResult {
  const TodoPageResult({required this.items, required this.hasMore});

  final List<TodoItem> items;
  final bool hasMore;
}

/// A date with a stable local-midnight representation suitable for Isar
/// range queries and map keys.
DateTime startOfTodoDay(DateTime value) =>
    DateTime(value.year, value.month, value.day);

DateTime startOfTodoMonth(DateTime value) => DateTime(value.year, value.month);

DateTime endOfTodoMonth(DateTime value) =>
    DateTime(value.year, value.month + 1);

bool isTodoSameDay(DateTime? left, DateTime right) {
  if (left == null) return false;
  return left.year == right.year &&
      left.month == right.month &&
      left.day == right.day;
}

/// Keeps the original time when a dated todo is moved to another day. For an
/// undated todo the caller-provided [defaultTime] supplies a predictable time
/// without using a second clock read during a transaction.
TodoItem prepareTodoForDate(
  TodoItem todo,
  DateTime targetDate, {
  DateTime? defaultTime,
}) {
  if (todo.isCompleted) {
    throw StateError('completed todos cannot be rescheduled');
  }
  final source = todo.dueDate ?? defaultTime ?? DateTime.now();
  return todo.copy()
    ..dueDate = DateTime(
      targetDate.year,
      targetDate.month,
      targetDate.day,
      source.hour,
      source.minute,
      source.second,
      source.millisecond,
      source.microsecond,
    );
}

List<TodoItem> prepareTodoBatchForDate(
  Iterable<TodoItem> todos, {
  required Set<int> ids,
  required DateTime targetDate,
  DateTime? defaultTime,
}) => [
  for (final todo in todos)
    if (ids.contains(todo.id) && !todo.isCompleted)
      prepareTodoForDate(todo, targetDate, defaultTime: defaultTime),
];

List<TodoItem> filterHistoricalIncompleteTodos(
  Iterable<TodoItem> todos, {
  required DateTime today,
}) {
  final day = startOfTodoDay(today);
  final result = todos
      .where(
        (todo) =>
            !todo.isCompleted &&
            todo.dueDate != null &&
            todo.dueDate!.isBefore(day),
      )
      .toList();
  result.sort((a, b) {
    final byDue = b.dueDate!.compareTo(a.dueDate!);
    if (byDue != 0) return byDue;
    return b.createdAt.compareTo(a.createdAt);
  });
  return result;
}

class TodoHistoricalGroups {
  const TodoHistoricalGroups({required this.months, required this.undated});

  final Map<DateTime, List<TodoItem>> months;
  final List<TodoItem> undated;
}

TodoHistoricalGroups groupHistoricalTodos(
  Iterable<TodoItem> todos, {
  required DateTime today,
}) {
  final day = startOfTodoDay(today);
  final months = <DateTime, List<TodoItem>>{};
  final undated = <TodoItem>[];
  for (final todo in todos) {
    if (todo.isCompleted) continue;
    final dueDate = todo.dueDate;
    if (dueDate == null) {
      undated.add(todo);
      continue;
    }
    if (!dueDate.isBefore(day)) continue;
    final month = startOfTodoMonth(dueDate);
    (months[month] ??= <TodoItem>[]).add(todo);
  }
  for (final group in months.values) {
    group.sort((a, b) {
      final byDue = b.dueDate!.compareTo(a.dueDate!);
      if (byDue != 0) return byDue;
      return b.createdAt.compareTo(a.createdAt);
    });
  }
  undated.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  final ordered = months.keys.toList()..sort((a, b) => b.compareTo(a));
  return TodoHistoricalGroups(
    months: {for (final key in ordered) key: months[key]!},
    undated: undated,
  );
}
