import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_ver/core/config/app_mode.dart';
import 'package:mobile_ver/core/sync/cache_first_list_loader.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';

import 'package:mobile_ver/features/jadwal/models/jadwal_item.dart';
import 'package:mobile_ver/features/jadwal/repositories/api_jadwal_repository.dart';
import 'package:mobile_ver/features/jadwal/repositories/in_memory_jadwal_repository.dart';
import 'package:mobile_ver/features/jadwal/repositories/jadwal_repository.dart';
import 'package:mobile_ver/features/jadwal/repositories/offline_first_jadwal_repository.dart';
import 'package:mobile_ver/features/jadwal/services/jadwal_scheduler_service.dart';

class JadwalActionResult {
  final bool success;
  final String? message;

  const JadwalActionResult({required this.success, this.message});
}

class JadwalState {
  final bool isLoading;
  final List<JadwalItem> allItems;
  final DateTime selectedDate;
  final List<JadwalItem> dayItems;
  final JadwalDayStats dayStats;
  final String? errorMessage;

  const JadwalState({
    required this.isLoading,
    required this.allItems,
    required this.selectedDate,
    required this.dayItems,
    required this.dayStats,
    required this.errorMessage,
  });

  factory JadwalState.initial() {
    final selected = DateTime.now();
    return JadwalState(
      isLoading: true,
      allItems: const <JadwalItem>[],
      selectedDate: DateTime(selected.year, selected.month, selected.day),
      dayItems: const <JadwalItem>[],
      dayStats: const JadwalDayStats(total: 0, completed: 0, upcoming: 0),
      errorMessage: null,
    );
  }

  JadwalState copyWith({
    bool? isLoading,
    List<JadwalItem>? allItems,
    DateTime? selectedDate,
    List<JadwalItem>? dayItems,
    JadwalDayStats? dayStats,
    String? errorMessage,
    bool clearError = false,
  }) {
    return JadwalState(
      isLoading: isLoading ?? this.isLoading,
      allItems: allItems ?? this.allItems,
      selectedDate: selectedDate ?? this.selectedDate,
      dayItems: dayItems ?? this.dayItems,
      dayStats: dayStats ?? this.dayStats,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class JadwalNotifier extends StateNotifier<JadwalState> {
  final JadwalRepository _repository;
  final JadwalSchedulerService _scheduler;
  Map<String, List<JadwalItem>> _itemsByDateKey = const {};
  Map<String, JadwalType?> _dominantTypeByDateKey = const {};
  late final _loader = CacheFirstListLoader<JadwalItem>(
    fetchAll: _repository.fetchAll,
    cache: switch (_repository) {
      SyncListCache<JadwalItem> cache => cache,
      _ => null,
    },
    lastSyncError: switch (_repository) {
      OfflineFirstJadwalRepository repo => () => repo.lastSyncError,
      _ => null,
    },
    isActive: () => mounted,
    onStart: () => state = state.copyWith(
      isLoading: _repository is! SyncListCache<JadwalItem> || state.isLoading,
      clearError: true,
    ),
    onData: _setAllItems,
    onError: () => state = state.copyWith(
      isLoading: false,
      errorMessage: 'Gagal memuat jadwal.',
    ),
  );

  JadwalNotifier({
    JadwalRepository? repository,
    JadwalSchedulerService? scheduler,
  }) : _repository =
           repository ??
           (AppMode.uiOnly
               ? InMemoryJadwalRepository()
               : ApiJadwalRepository()),
       _scheduler = scheduler ?? const JadwalSchedulerService(),
       super(JadwalState.initial()) {
    _recomputeDerived();
    load();
  }

  Future<void> load() => _loader.load();

  void selectDate(DateTime value) {
    final normalized = _scheduler.normalizeDate(value);
    state = state.copyWith(selectedDate: normalized);
    _recomputeDerived();
  }

  Future<JadwalActionResult> createFromInput(JadwalInput input) async {
    final draft = JadwalItem(
      id: 0,
      title: input.title.trim(),
      type: input.type,
      startAt: input.startAt,
      endAt: input.endAt,
      location: input.location.trim(),
      notes: input.notes.trim(),
      completed: input.completed,
    );

    if (_scheduler.hasConflict(allItems: state.allItems, candidate: draft)) {
      return const JadwalActionResult(
        success: false,
        message: 'Jadwal bentrok dengan agenda lain di jam yang sama.',
      );
    }

    try {
      final created = await _repository.create(draft);
      await _applyWrite((items) => [...items, created]);
      return const JadwalActionResult(success: true);
    } catch (_) {
      return const JadwalActionResult(
        success: false,
        message: 'Gagal menambahkan jadwal.',
      );
    }
  }

  Future<JadwalActionResult> updateFromInput({
    required int id,
    required JadwalInput input,
  }) async {
    final updated = JadwalItem(
      id: id,
      title: input.title.trim(),
      type: input.type,
      startAt: input.startAt,
      endAt: input.endAt,
      location: input.location.trim(),
      notes: input.notes.trim(),
      completed: input.completed,
    );

    if (_scheduler.hasConflict(
      allItems: state.allItems,
      candidate: updated,
      ignoreId: id,
    )) {
      return const JadwalActionResult(
        success: false,
        message: 'Perubahan jadwal bentrok dengan agenda lain.',
      );
    }

    try {
      final saved = await _repository.update(updated);
      await _applyWrite(
        (items) => items.map((item) => item.id == id ? saved : item).toList(),
      );
      return const JadwalActionResult(success: true);
    } catch (_) {
      return const JadwalActionResult(
        success: false,
        message: 'Gagal memperbarui jadwal.',
      );
    }
  }

  Future<void> toggleCompleted(JadwalItem item) async {
    try {
      final updated = item.copyWith(completed: !item.completed);
      final saved = await _repository.update(updated);
      await _applyWrite(
        (items) => items.map((row) => row.id == item.id ? saved : row).toList(),
      );
    } catch (_) {
      if (mounted) {
        state = state.copyWith(errorMessage: 'Gagal mengubah status jadwal.');
      }
    }
  }

  Future<void> delete(int id) async {
    try {
      await _repository.delete(id);
      await _applyWrite(
        (items) => items.where((item) => item.id != id).toList(),
      );
    } catch (_) {
      if (mounted) {
        state = state.copyWith(errorMessage: 'Gagal menghapus jadwal.');
      }
    }
  }

  Future<void> _applyWrite(
    List<JadwalItem> Function(List<JadwalItem>) update,
  ) async {
    if (!mounted) return;
    if (_loader.cache != null) {
      await _loader.reloadAfterWrite();
    } else {
      _setAllItems(update(state.allItems));
    }
  }

  String _dateKey(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  int countForDate(DateTime date) {
    return _itemsByDateKey[_dateKey(date)]?.length ?? 0;
  }

  List<DateTime> buildMonthGrid(DateTime monthAnchor) {
    return _scheduler.buildMonthGrid(monthAnchor);
  }

  List<JadwalItem> itemsForDate(DateTime date) {
    return _itemsByDateKey[_dateKey(date)] ?? const <JadwalItem>[];
  }

  JadwalType? dominantTypeForDate(DateTime date) {
    return _dominantTypeByDateKey[_dateKey(date)];
  }

  void _setAllItems(List<JadwalItem> rows, {bool keepLoading = false}) {
    final byDate = <String, List<JadwalItem>>{};
    for (final item in rows) {
      final startLocal = item.startAt.toLocal();
      final endLocal = item.endAt.toLocal();
      final startDay = _scheduler.normalizeDate(startLocal);
      final endDay = _scheduler.normalizeDate(endLocal);
      for (var d = startDay;
          !d.isAfter(endDay);
          d = DateTime(d.year, d.month, d.day + 1)) {
        final dayEnd = d.add(const Duration(days: 1));
        if (!(startLocal.isBefore(dayEnd) && endLocal.isAfter(d))) {
          continue;
        }
        if (_scheduler.isWeekendDate(d) && item.type == JadwalType.kuliah) {
          continue;
        }
        final key = _dateKey(d);
        (byDate[key] ??= <JadwalItem>[]).add(item);
      }
    }
    final dominant = <String, JadwalType?>{};
    for (final entry in byDate.entries) {
      entry.value.sort((a, b) {
        final byStart = a.startAt.toLocal().compareTo(b.startAt.toLocal());
        if (byStart != 0) return byStart;
        return a.id.compareTo(b.id);
      });
      if (entry.value.any((item) => item.type == JadwalType.personal)) {
        dominant[entry.key] = JadwalType.personal;
      } else if (entry.value.any((item) => item.type == JadwalType.ujian)) {
        dominant[entry.key] = JadwalType.ujian;
      } else if (entry.value.any((item) => item.type == JadwalType.kuliah)) {
        dominant[entry.key] = JadwalType.kuliah;
      } else {
        dominant[entry.key] = entry.value.first.type;
      }
    }
    _itemsByDateKey = byDate;
    _dominantTypeByDateKey = dominant;

    state = state.copyWith(
      allItems: rows,
      isLoading: keepLoading ? state.isLoading : false,
      clearError: true,
    );
    _recomputeDerived();
  }

  void _recomputeDerived() {
    final dayItems = itemsForDate(state.selectedDate);
    final dayStats = _scheduler.buildDayStats(dayItems);

    state = state.copyWith(dayItems: dayItems, dayStats: dayStats);
  }
}

final jadwalProvider = StateNotifierProvider<JadwalNotifier, JadwalState>((
  ref,
) {
  final userId = ref.watch(userProvider.select((u) => u?.id));
  return JadwalNotifier(
    repository: AppMode.uiOnly
        ? InMemoryJadwalRepository()
        : userId == null
        ? ApiJadwalRepository()
        : OfflineFirstJadwalRepository(userId: userId),
  );
});
