import 'package:flutter_test/flutter_test.dart';
import 'package:jerry_suite/core/models/todo_item.dart';
import 'package:jerry_suite/core/providers/todo_calendar_provider.dart';
import 'package:jerry_suite/core/services/todo_calendar_service.dart';

void main() {
  test('large historical input stays grouped deterministically', () {
    final items = [
      for (var index = 0; index < 10000; index++)
        (TodoItem.create(
          title: 'task-$index',
          dueDate: DateTime(2026, 1 + (index % 9), 1 + (index % 20)),
        )..createdAt = DateTime(2026, 1, 1).add(Duration(minutes: index))),
    ];

    final groups = groupHistoricalTodos(items, today: DateTime(2026, 10, 4));

    expect(groups.months.keys.first, DateTime(2026, 9));
    expect(groups.months.values.expand((items) => items).length, 10000);
    expect(todoCalendarPageSize, lessThanOrEqualTo(60));
  });
}
