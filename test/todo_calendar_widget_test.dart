import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jerry_suite/core/models/todo_item.dart';
import 'package:jerry_suite/features/todo/todo_calendar_page.dart';

void main() {
  testWidgets(
    'reschedule controls keep the selected action disabled when empty',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TodoRescheduleControls(
              targetDate: DateTime(2026, 10, 4),
              selectedCount: 0,
              busy: false,
              onPickTarget: () {},
              onRescheduleSelected: () {},
            ),
          ),
        ),
      );

      expect(find.text('顺延已勾选 (0)'), findsOneWidget);
      final button = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(button.onPressed, isNull);
    },
  );

  testWidgets('selectable todo exposes a checkbox for unfinished work', (
    tester,
  ) async {
    var selected = false;
    final todo = TodoItem.create(title: 'Review calendar');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodoSelectableTile(
            todo: todo,
            selected: false,
            onSelected: (value) => selected = value,
          ),
        ),
      ),
    );

    expect(find.byType(Checkbox), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    expect(selected, isTrue);
  });
}
