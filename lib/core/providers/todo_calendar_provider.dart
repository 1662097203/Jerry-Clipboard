import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:isar/isar.dart';

import '../models/todo_item.dart';
import '../services/database_service.dart';
import '../services/todo_calendar_service.dart';
import 'providers.dart' show databaseProvider;

const todoCalendarPageSize = 50;

class TodoCalendarState {
  TodoCalendarState({
    required this.month,
    required this.selectedDate,
    this.summaries = const AsyncValue.loading(),
    this.items = const AsyncValue.loading(),
    this.undated = const AsyncValue.loading(),
    this.hasMore = false,
    this.hasMoreUndated = false,
    this.loadingMore = false,
    this.loadingMoreUndated = false,
    this.actionInProgress = false,
    Set<Id>? selectedIds,
  }) : selectedIds = selectedIds ?? <Id>{};

  factory TodoCalendarState.initial() {
    final now = DateTime.now();
    final day = startOfTodoDay(now);
    return TodoCalendarState(month: startOfTodoMonth(day), selectedDate: day);
  }

  final DateTime month;
  final DateTime selectedDate;
  final AsyncValue<List<TodoDaySummary>> summaries;
  final AsyncValue<List<TodoItem>> items;
  final AsyncValue<List<TodoItem>> undated;
  final bool hasMore;
  final bool hasMoreUndated;
  final bool loadingMore;
  final bool loadingMoreUndated;
  final bool actionInProgress;
  final Set<Id> selectedIds;

  TodoCalendarState copyWith({
    DateTime? month,
    DateTime? selectedDate,
    AsyncValue<List<TodoDaySummary>>? summaries,
    AsyncValue<List<TodoItem>>? items,
    AsyncValue<List<TodoItem>>? undated,
    bool? hasMore,
    bool? hasMoreUndated,
    bool? loadingMore,
    bool? loadingMoreUndated,
    bool? actionInProgress,
    Set<Id>? selectedIds,
  }) => TodoCalendarState(
    month: month ?? this.month,
    selectedDate: selectedDate ?? this.selectedDate,
    summaries: summaries ?? this.summaries,
    items: items ?? this.items,
    undated: undated ?? this.undated,
    hasMore: hasMore ?? this.hasMore,
    hasMoreUndated: hasMoreUndated ?? this.hasMoreUndated,
    loadingMore: loadingMore ?? this.loadingMore,
    loadingMoreUndated: loadingMoreUndated ?? this.loadingMoreUndated,
    actionInProgress: actionInProgress ?? this.actionInProgress,
    selectedIds: selectedIds ?? this.selectedIds,
  );
}

class TodoCalendarNotifier extends StateNotifier<TodoCalendarState> {
  TodoCalendarNotifier(this._db) : super(TodoCalendarState.initial()) {
    _cloudSub = _db.cloudDataChanged.listen((_) => refresh());
    refresh();
  }

  final DatabaseService _db;
  StreamSubscription<void>? _cloudSub;
  int _generation = 0;

  Future<void> refresh() =>
      loadMonth(state.month, selectedDate: state.selectedDate);

  Future<void> loadMonth(DateTime month, {DateTime? selectedDate}) async {
    final request = ++_generation;
    final normalizedMonth = startOfTodoMonth(month);
    final selected = selectedDate == null
        ? (_sameMonth(state.selectedDate, normalizedMonth)
              ? state.selectedDate
              : normalizedMonth)
        : startOfTodoDay(selectedDate);
    state = state.copyWith(
      month: normalizedMonth,
      selectedDate: selected,
      summaries: const AsyncValue.loading(),
      items: const AsyncValue.loading(),
      undated: const AsyncValue.loading(),
      hasMore: false,
      hasMoreUndated: false,
      loadingMore: false,
      loadingMoreUndated: false,
      selectedIds: <Id>{},
    );
    try {
      final summaries = await _db.getTodoMonthSummaries(normalizedMonth);
      if (!mounted || request != _generation) return;
      state = state.copyWith(summaries: AsyncValue.data(summaries));
      await Future.wait([
        _loadSelectedDate(request: request, date: selected),
        _loadUndated(request: request),
      ]);
    } catch (error, stackTrace) {
      if (!mounted || request != _generation) return;
      state = state.copyWith(
        summaries: AsyncValue.error(error, stackTrace),
        items: AsyncValue.error(error, stackTrace),
        undated: AsyncValue.error(error, stackTrace),
      );
    }
  }

  static bool _sameMonth(DateTime left, DateTime right) =>
      left.year == right.year && left.month == right.month;

  Future<void> selectDate(DateTime date) async {
    final selected = startOfTodoDay(date);
    if (selected.year != state.month.year ||
        selected.month != state.month.month) {
      await loadMonth(selected, selectedDate: selected);
      return;
    }
    final request = ++_generation;
    state = state.copyWith(
      selectedDate: selected,
      items: const AsyncValue.loading(),
      hasMore: false,
      loadingMore: false,
      selectedIds: <Id>{},
    );
    await _loadSelectedDate(request: request, date: selected);
  }

  Future<void> _loadSelectedDate({
    required int request,
    required DateTime date,
  }) async {
    try {
      final page = await _db.getTodosForDate(date, limit: todoCalendarPageSize);
      if (!mounted || request != _generation) return;
      state = state.copyWith(
        items: AsyncValue.data(page.items),
        hasMore: page.hasMore,
        loadingMore: false,
        selectedIds: <Id>{},
      );
    } catch (error, stackTrace) {
      if (!mounted || request != _generation) return;
      state = state.copyWith(items: AsyncValue.error(error, stackTrace));
    }
  }

  Future<void> _loadUndated({required int request}) async {
    try {
      final page = await _db.getUndatedIncompleteTodos(
        limit: todoCalendarPageSize,
      );
      if (!mounted || request != _generation) return;
      state = state.copyWith(
        undated: AsyncValue.data(page.items),
        hasMoreUndated: page.hasMore,
        loadingMoreUndated: false,
      );
    } catch (error, stackTrace) {
      if (!mounted || request != _generation) return;
      state = state.copyWith(undated: AsyncValue.error(error, stackTrace));
    }
  }

  Future<void> loadMoreSelectedDate() async {
    if (state.loadingMore || !state.hasMore || !state.items.hasValue) return;
    state = state.copyWith(loadingMore: true);
    try {
      final current = state.items.value!;
      final page = await _db.getTodosForDate(
        state.selectedDate,
        limit: todoCalendarPageSize,
        offset: current.length,
      );
      if (!mounted) return;
      state = state.copyWith(
        items: AsyncValue.data([...current, ...page.items]),
        hasMore: page.hasMore,
        loadingMore: false,
      );
    } catch (_) {
      if (mounted) state = state.copyWith(loadingMore: false);
    }
  }

  Future<void> loadMoreUndated() async {
    if (state.loadingMoreUndated ||
        !state.hasMoreUndated ||
        !state.undated.hasValue) {
      return;
    }
    state = state.copyWith(loadingMoreUndated: true);
    try {
      final current = state.undated.value!;
      final page = await _db.getUndatedIncompleteTodos(
        limit: todoCalendarPageSize,
        offset: current.length,
      );
      if (!mounted) return;
      state = state.copyWith(
        undated: AsyncValue.data([...current, ...page.items]),
        hasMoreUndated: page.hasMore,
        loadingMoreUndated: false,
      );
    } catch (_) {
      if (mounted) state = state.copyWith(loadingMoreUndated: false);
    }
  }

  void toggleSelection(Id id, bool selected) {
    final ids = {...state.selectedIds};
    if (selected) {
      ids.add(id);
    } else {
      ids.remove(id);
    }
    state = state.copyWith(selectedIds: ids);
  }

  Future<int> rescheduleSelected(DateTime targetDate) async {
    _validateTargetDate(targetDate);
    if (state.selectedIds.isEmpty) return 0;
    state = state.copyWith(actionInProgress: true);
    try {
      final count = await _db.rescheduleTodosByIds(
        state.selectedIds,
        startOfTodoDay(targetDate),
      );
      await refresh();
      return count;
    } finally {
      if (mounted) state = state.copyWith(actionInProgress: false);
    }
  }

  Future<int> rescheduleSelectedDate(DateTime targetDate) async {
    _validateTargetDate(targetDate);
    state = state.copyWith(actionInProgress: true);
    try {
      final count = await _db.rescheduleTodosForDate(
        state.selectedDate,
        startOfTodoDay(targetDate),
      );
      await refresh();
      return count;
    } finally {
      if (mounted) state = state.copyWith(actionInProgress: false);
    }
  }

  static void _validateTargetDate(DateTime targetDate) {
    final today = startOfTodoDay(DateTime.now());
    if (startOfTodoDay(targetDate).isBefore(today)) {
      throw ArgumentError('顺延目标日期不能早于今天');
    }
  }

  @override
  void dispose() {
    _cloudSub?.cancel();
    super.dispose();
  }
}

final todoCalendarNotifierProvider =
    StateNotifierProvider.autoDispose<TodoCalendarNotifier, TodoCalendarState>((
      ref,
    ) {
      return TodoCalendarNotifier(ref.watch(databaseProvider));
    });

class TodoHistoryState {
  TodoHistoryState({
    this.items = const AsyncValue.loading(),
    this.undated = const AsyncValue.loading(),
    this.hasMore = false,
    this.hasMoreUndated = false,
    this.loadingMore = false,
    this.loadingMoreUndated = false,
    this.actionInProgress = false,
    Set<Id>? selectedIds,
  }) : selectedIds = selectedIds ?? <Id>{};

  final AsyncValue<List<TodoItem>> items;
  final AsyncValue<List<TodoItem>> undated;
  final bool hasMore;
  final bool hasMoreUndated;
  final bool loadingMore;
  final bool loadingMoreUndated;
  final bool actionInProgress;
  final Set<Id> selectedIds;

  TodoHistoryState copyWith({
    AsyncValue<List<TodoItem>>? items,
    AsyncValue<List<TodoItem>>? undated,
    bool? hasMore,
    bool? hasMoreUndated,
    bool? loadingMore,
    bool? loadingMoreUndated,
    bool? actionInProgress,
    Set<Id>? selectedIds,
  }) => TodoHistoryState(
    items: items ?? this.items,
    undated: undated ?? this.undated,
    hasMore: hasMore ?? this.hasMore,
    hasMoreUndated: hasMoreUndated ?? this.hasMoreUndated,
    loadingMore: loadingMore ?? this.loadingMore,
    loadingMoreUndated: loadingMoreUndated ?? this.loadingMoreUndated,
    actionInProgress: actionInProgress ?? this.actionInProgress,
    selectedIds: selectedIds ?? this.selectedIds,
  );
}

class TodoHistoryNotifier extends StateNotifier<TodoHistoryState> {
  TodoHistoryNotifier(this._db) : super(TodoHistoryState()) {
    _cloudSub = _db.cloudDataChanged.listen((_) => refresh());
    refresh();
  }

  final DatabaseService _db;
  StreamSubscription<void>? _cloudSub;
  int _generation = 0;

  Future<void> refresh() async {
    final request = ++_generation;
    state = state.copyWith(
      items: const AsyncValue.loading(),
      undated: const AsyncValue.loading(),
      hasMore: false,
      hasMoreUndated: false,
      loadingMore: false,
      loadingMoreUndated: false,
      selectedIds: <Id>{},
    );
    try {
      final dated = await _db.getHistoricalIncompleteTodos(
        limit: todoCalendarPageSize,
      );
      final undated = await _db.getUndatedIncompleteTodos(
        limit: todoCalendarPageSize,
      );
      if (!mounted || request != _generation) return;
      state = state.copyWith(
        items: AsyncValue.data(dated.items),
        undated: AsyncValue.data(undated.items),
        hasMore: dated.hasMore,
        hasMoreUndated: undated.hasMore,
      );
    } catch (error, stackTrace) {
      if (!mounted || request != _generation) return;
      state = state.copyWith(
        items: AsyncValue.error(error, stackTrace),
        undated: AsyncValue.error(error, stackTrace),
      );
    }
  }

  Future<void> loadMore() async {
    if (state.loadingMore || !state.hasMore || !state.items.hasValue) return;
    state = state.copyWith(loadingMore: true);
    try {
      final current = state.items.value!;
      final page = await _db.getHistoricalIncompleteTodos(
        limit: todoCalendarPageSize,
        offset: current.length,
      );
      if (!mounted) return;
      state = state.copyWith(
        items: AsyncValue.data([...current, ...page.items]),
        hasMore: page.hasMore,
        loadingMore: false,
      );
    } catch (_) {
      if (mounted) state = state.copyWith(loadingMore: false);
    }
  }

  Future<void> loadMoreUndated() async {
    if (state.loadingMoreUndated ||
        !state.hasMoreUndated ||
        !state.undated.hasValue) {
      return;
    }
    state = state.copyWith(loadingMoreUndated: true);
    try {
      final current = state.undated.value!;
      final page = await _db.getUndatedIncompleteTodos(
        limit: todoCalendarPageSize,
        offset: current.length,
      );
      if (!mounted) return;
      state = state.copyWith(
        undated: AsyncValue.data([...current, ...page.items]),
        hasMoreUndated: page.hasMore,
        loadingMoreUndated: false,
      );
    } catch (_) {
      if (mounted) state = state.copyWith(loadingMoreUndated: false);
    }
  }

  void toggleSelection(Id id, bool selected) {
    final ids = {...state.selectedIds};
    if (selected) {
      ids.add(id);
    } else {
      ids.remove(id);
    }
    state = state.copyWith(selectedIds: ids);
  }

  Future<int> rescheduleSelected(DateTime targetDate) async {
    TodoCalendarNotifier._validateTargetDate(targetDate);
    if (state.selectedIds.isEmpty) return 0;
    state = state.copyWith(actionInProgress: true);
    try {
      final count = await _db.rescheduleTodosByIds(
        state.selectedIds,
        startOfTodoDay(targetDate),
      );
      await refresh();
      return count;
    } finally {
      if (mounted) state = state.copyWith(actionInProgress: false);
    }
  }

  Future<int> rescheduleMonth(DateTime month, DateTime targetDate) async {
    TodoCalendarNotifier._validateTargetDate(targetDate);
    state = state.copyWith(actionInProgress: true);
    try {
      final count = await _db.rescheduleTodosInMonth(
        month,
        startOfTodoDay(targetDate),
      );
      await refresh();
      return count;
    } finally {
      if (mounted) state = state.copyWith(actionInProgress: false);
    }
  }

  @override
  void dispose() {
    _cloudSub?.cancel();
    super.dispose();
  }
}

final todoHistoryNotifierProvider =
    StateNotifierProvider.autoDispose<TodoHistoryNotifier, TodoHistoryState>((
      ref,
    ) {
      return TodoHistoryNotifier(ref.watch(databaseProvider));
    });
