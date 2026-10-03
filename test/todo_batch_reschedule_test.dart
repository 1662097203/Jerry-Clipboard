import 'package:flutter_test/flutter_test.dart';
import 'package:jerry_suite/core/models/todo_item.dart';
import 'package:jerry_suite/core/services/todo_calendar_service.dart';

void main() {
  test('batch preparation skips completed todos and missing IDs', () {
    final active = TodoItem.create(
      title: 'active',
      dueDate: DateTime(2026, 10, 1, 9),
    )..id = 1;
    final done =
        TodoItem.create(title: 'done', dueDate: DateTime(2026, 10, 1, 10))
          ..id = 2
          ..isCompleted = true;

    final result = prepareTodoBatchForDate(
      [active, done],
      ids: {1, 2, 99},
      targetDate: DateTime(2026, 10, 4),
    );

    expect(result, hasLength(1));
    expect(result.single.id, 1);
    expect(result.single.dueDate, DateTime(2026, 10, 4, 9));
  });
}
