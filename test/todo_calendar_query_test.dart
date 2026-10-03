import 'package:flutter_test/flutter_test.dart';
import 'package:jerry_suite/core/models/todo_item.dart';
import 'package:jerry_suite/core/services/todo_calendar_service.dart';

void main() {
  final today = DateTime(2026, 10, 4, 14, 30);

  test('calendar ranges are local-day and local-month bounded', () {
    expect(startOfTodoDay(today), DateTime(2026, 10, 4));
    expect(startOfTodoMonth(today), DateTime(2026, 10));
    expect(endOfTodoMonth(today), DateTime(2026, 11));
  });

  test('historical todos only include incomplete due dates before today', () {
    final items = [
      TodoItem.create(title: 'old')..dueDate = DateTime(2026, 10, 3, 9),
      TodoItem.create(title: 'today')..dueDate = DateTime(2026, 10, 4, 9),
      TodoItem.create(title: 'future')..dueDate = DateTime(2026, 10, 5, 9),
      TodoItem.create(title: 'done')
        ..dueDate = DateTime(2026, 10, 1, 9)
        ..isCompleted = true,
      TodoItem.create(title: 'undated'),
    ];

    final result = filterHistoricalIncompleteTodos(items, today: today);

    expect(result.map((item) => item.title), ['old']);
  });

  test(
    'historical todos group newest month first and keep undated separate',
    () {
      final items = [
        TodoItem.create(title: 'aug')..dueDate = DateTime(2026, 8, 1, 9),
        TodoItem.create(title: 'sep')..dueDate = DateTime(2026, 9, 1, 9),
        TodoItem.create(title: 'undated'),
      ];

      final grouped = groupHistoricalTodos(items, today: DateTime(2026, 10, 4));

      expect(grouped.months.keys, [DateTime(2026, 9), DateTime(2026, 8)]);
      expect(grouped.months[DateTime(2026, 9)]!.single.title, 'sep');
      expect(grouped.undated.single.title, 'undated');
    },
  );

  test('rescheduling keeps time and identities while changing the day', () {
    final original =
        TodoItem.create(
            title: 'carry',
            dueDate: DateTime(2026, 10, 3, 17, 20, 5),
          )
          ..id = 42
          ..syncId = 'remote-42';

    final moved = prepareTodoForDate(original, DateTime(2026, 10, 6));

    expect(moved.id, 42);
    expect(moved.syncId, 'remote-42');
    expect(moved.dueDate, DateTime(2026, 10, 6, 17, 20, 5));
    expect(original.dueDate, DateTime(2026, 10, 3, 17, 20, 5));
  });

  test('undated rescheduling uses the target day and current time', () {
    final moved = prepareTodoForDate(
      TodoItem.create(title: 'undated'),
      DateTime(2026, 10, 6),
      defaultTime: DateTime(2026, 10, 4, 14, 30, 12),
    );

    expect(moved.dueDate, DateTime(2026, 10, 6, 14, 30, 12));
  });
}
