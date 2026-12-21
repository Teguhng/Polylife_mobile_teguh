import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_ver/core/config/app_mode.dart';
import 'package:mobile_ver/core/sync/sync_models.dart';
import 'package:mobile_ver/core/sync/sync_service.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';
import 'package:mobile_ver/features/catatan/providers/catatan_provider.dart';
import 'package:mobile_ver/features/jadwal/providers/jadwal_provider.dart';
import 'package:mobile_ver/features/keuangan/providers/keuangan_provider.dart';
import 'package:mobile_ver/features/reminder/providers/reminder_list_provider.dart';
import 'package:mobile_ver/features/reminder/providers/upcoming_reminder_provider.dart';
import 'package:mobile_ver/features/todo/providers/todo_provider.dart';

enum SyncConflictResolutionOutcome { resolved, stillConflict, queued, failed }

class SyncConflictResolutionResult {
  final SyncConflictResolutionOutcome outcome;
  final String message;

  const SyncConflictResolutionResult({
    required this.outcome,
    required this.message,
  });
}

class SyncConflictsNotifier extends StateNotifier<List<SyncConflictItem>> {
  SyncConflictsNotifier({
    required this.userId,
    SyncService syncService = const SyncService(),
    Future<void> Function(String entityType)? onEntityResolved,
  }) : _syncService = syncService,
       _onEntityResolved = onEntityResolved,
       super(const []) {
    if (!AppMode.uiOnly && userId > 0) {
      _subscription = SyncService.conflictEvents.listen((eventUserId) {
        if (eventUserId == userId) {
          unawaited(refresh());
        }
      });
      unawaited(refresh());
    }
  }

  final int userId;
  final SyncService _syncService;
  final Future<void> Function(String entityType)? _onEntityResolved;
  StreamSubscription<int>? _subscription;

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  Future<List<SyncConflictItem>> refresh() async {
    if (AppMode.uiOnly || userId <= 0) {
      if (mounted) state = const [];
      return const [];
    }
    try {
      final items = await _syncService.listConflicts(userId);
      if (mounted) state = items;
      return items;
    } catch (_) {
      return state;
    }
  }

  Future<SyncConflictServerSummary> fetchServerSummary(
    SyncConflictItem item,
  ) {
    return _syncService.fetchConflictServerSummary(
      userId,
      item.entityType,
      item.entityLocalUuid,
      hidePreview: item.localHiddenPreview,
    );
  }

  Future<SyncConflictResolutionResult> acceptServer(
    SyncConflictItem item,
  ) async {
    try {
      await _syncService.resolveConflictAcceptServer(
        userId,
        item.entityType,
        item.entityLocalUuid,
      );
      await refresh();
      await _onEntityResolved?.call(item.entityType);
      return const SyncConflictResolutionResult(
        outcome: SyncConflictResolutionOutcome.resolved,
        message: 'Versi server diterapkan.',
      );
    } on FormatException catch (error) {
      await refresh();
      return SyncConflictResolutionResult(
        outcome: SyncConflictResolutionOutcome.failed,
        message: error.message,
      );
    } catch (_) {
      await refresh();
      return const SyncConflictResolutionResult(
        outcome: SyncConflictResolutionOutcome.failed,
        message: 'Gagal mengambil versi server. Periksa koneksi lalu coba lagi.',
      );
    }
  }

  Future<SyncConflictResolutionResult> keepLocal(SyncConflictItem item) async {
    try {
      await _syncService.resolveConflictKeepLocal(
        userId,
        item.entityType,
        item.entityLocalUuid,
      );
      await refresh();
      final outboxStatus = await _syncService.latestOutboxStatus(
        userId,
        item.entityType,
        item.entityLocalUuid,
      );
      await _onEntityResolved?.call(item.entityType);
      if (outboxStatus == SyncStatus.conflict.wireName) {
        return const SyncConflictResolutionResult(
          outcome: SyncConflictResolutionOutcome.stillConflict,
          message:
              'Data di server berubah lagi. Tinjau ulang lalu pilih versi yang diinginkan.',
        );
      }
      if (outboxStatus == SyncStatus.failed.wireName ||
          outboxStatus == 'pending') {
        return const SyncConflictResolutionResult(
          outcome: SyncConflictResolutionOutcome.queued,
          message: 'Versi lokal dipilih dan diantrekan untuk dikirim ulang.',
        );
      }
      if (outboxStatus == SyncStatus.authRequired.wireName) {
        return const SyncConflictResolutionResult(
          outcome: SyncConflictResolutionOutcome.failed,
          message: 'Sesi berakhir. Silakan login kembali.',
        );
      }
      if (outboxStatus == SyncStatus.rejected.wireName) {
        return const SyncConflictResolutionResult(
          outcome: SyncConflictResolutionOutcome.failed,
          message: 'Perubahan lokal ditolak server.',
        );
      }
      return const SyncConflictResolutionResult(
        outcome: SyncConflictResolutionOutcome.resolved,
        message: 'Versi lokal diterapkan ke server.',
      );
    } on FormatException catch (error) {
      await refresh();
      return SyncConflictResolutionResult(
        outcome: SyncConflictResolutionOutcome.failed,
        message: error.message,
      );
    } catch (_) {
      await refresh();
      return const SyncConflictResolutionResult(
        outcome: SyncConflictResolutionOutcome.failed,
        message: 'Gagal mengirim versi lokal. Periksa koneksi lalu coba lagi.',
      );
    }
  }
}

final syncConflictsProvider =
    StateNotifierProvider<SyncConflictsNotifier, List<SyncConflictItem>>((ref) {
      final userId = ref.watch(userProvider.select((user) => user?.id ?? 0));
      return SyncConflictsNotifier(
        userId: userId,
        onEntityResolved: (entityType) async {
          switch (entityType) {
            case 'catatan':
              await ref
                  .read(catatanProvider.notifier)
                  .fetchCatatan(showLoader: false);
              break;
            case 'keuangan':
              await ref
                  .read(keuanganProvider.notifier)
                  .fetchKeuangan(showLoader: false);
              break;
            case 'todolist':
              await ref.read(todoProvider.notifier).load();
              break;
            case 'jadwal':
              await ref.read(jadwalProvider.notifier).load();
              break;
            case 'reminder':
              await Future.wait([
                ref.read(reminderListProvider.notifier).load(),
                ref
                    .read(upcomingReminderProvider.notifier)
                    .fetchReminder(showLoader: false, force: true),
              ]);
              break;
          }
        },
      );
    });
