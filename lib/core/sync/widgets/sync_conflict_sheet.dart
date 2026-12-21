import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobile_ver/core/sync/sync_conflict_provider.dart';
import 'package:mobile_ver/core/sync/sync_models.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';

class SyncConflictBanner extends ConsumerWidget {
  const SyncConflictBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conflicts = ref.watch(syncConflictsProvider);
    if (conflicts.isEmpty) {
      return const SizedBox.shrink();
    }

    final isDark = context.isDarkMode;
    final bgColor = isDark ? context.appWarningSoft : const Color(0xFFFFF7ED);
    final borderColor = isDark
        ? const Color(0xFF92400E)
        : const Color(0xFFFED7AA);
    final textColor = isDark
        ? const Color(0xFFFDE68A)
        : const Color(0xFF9A3412);

    return Material(
      color: bgColor,
      child: InkWell(
        onTap: () => showSyncConflictSheet(context),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: borderColor)),
          ),
          child: Row(
            children: [
              Icon(
                Icons.sync_problem_rounded,
                size: 18,
                color: context.appWarning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${conflicts.length} konflik sinkronisasi perlu dipilih',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    color: textColor,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: context.appWarning.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: context.appWarning.withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  'Tinjau',
                  style: GoogleFonts.plusJakartaSans(
                    color: textColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showSyncConflictSheet(BuildContext context) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.appSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => _SyncConflictSheet(parentMessenger: messenger),
  );
}

class _SyncConflictSheet extends ConsumerStatefulWidget {
  const _SyncConflictSheet({required this.parentMessenger});

  final ScaffoldMessengerState? parentMessenger;

  @override
  ConsumerState<_SyncConflictSheet> createState() => _SyncConflictSheetState();
}

class _SyncConflictSheetState extends ConsumerState<_SyncConflictSheet> {
  final Set<String> _busyOps = <String>{};
  final Set<String> _expandedOps = <String>{};
  final Set<String> _loadingCompareOps = <String>{};
  final Map<String, SyncConflictServerSummary> _serverSummaries = {};
  final Map<String, String> _compareErrors = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(syncConflictsProvider.notifier).refresh();
      }
    });
  }

  Future<void> _toggleCompare(SyncConflictItem item) async {
    final opId = item.operationId;
    if (_expandedOps.contains(opId)) {
      setState(() => _expandedOps.remove(opId));
      return;
    }
    setState(() {
      _expandedOps.add(opId);
      _compareErrors.remove(opId);
    });
    if (_serverSummaries.containsKey(opId) ||
        _loadingCompareOps.contains(opId)) {
      return;
    }
    await _loadServerSummary(item);
  }

  Future<void> _loadServerSummary(SyncConflictItem item) async {
    final opId = item.operationId;
    setState(() {
      _loadingCompareOps.add(opId);
      _compareErrors.remove(opId);
    });
    try {
      final summary = await ref
          .read(syncConflictsProvider.notifier)
          .fetchServerSummary(item);
      if (!mounted) return;
      setState(() {
        _serverSummaries[opId] = summary;
      });
    } on FormatException catch (error) {
      if (!mounted) return;
      setState(() {
        _compareErrors[opId] = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _compareErrors[opId] = 'Gagal memuat versi server. Periksa koneksi.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _loadingCompareOps.remove(opId);
        });
      }
    }
  }

  Future<void> _resolve(
    SyncConflictItem item, {
    required bool keepLocal,
  }) async {
    final opId = item.operationId;
    if (_busyOps.contains(opId)) return;
    setState(() => _busyOps.add(opId));

    final notifier = ref.read(syncConflictsProvider.notifier);
    final result = keepLocal
        ? await notifier.keepLocal(item)
        : await notifier.acceptServer(item);

    if (!mounted) return;
    setState(() {
      _busyOps.remove(opId);
      if (result.outcome == SyncConflictResolutionOutcome.resolved ||
          result.outcome == SyncConflictResolutionOutcome.queued) {
        _serverSummaries.remove(opId);
        _compareErrors.remove(opId);
        _expandedOps.remove(opId);
      }
    });

    final messenger = widget.parentMessenger ?? ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(SnackBar(content: Text(result.message)));

    final remaining = ref.read(syncConflictsProvider);
    if (remaining.isEmpty && mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final conflicts = ref.watch(syncConflictsProvider);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.82;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 42,
            height: 4,
            decoration: BoxDecoration(
              color: context.appBorder,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Konflik Sinkronisasi',
                        style: GoogleFonts.plusJakartaSans(
                          color: context.appText,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Item berubah di perangkat ini dan server. Pilih versi yang dipakai.',
                        style: GoogleFonts.plusJakartaSans(
                          color: context.appMuted,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close_rounded, color: context.appMuted),
                  tooltip: 'Tutup',
                ),
              ],
            ),
          ),
          Divider(height: 1, color: context.appBorder),
          if (conflicts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.check_circle_outline_rounded,
                    size: 40,
                    color: context.appSuccess,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Tidak ada konflik tersisa.',
                    style: GoogleFonts.plusJakartaSans(
                      color: context.appText,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                itemCount: conflicts.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (ctx, index) {
                  final item = conflicts[index];
                  final opId = item.operationId;
                  return _ConflictCard(
                    item: item,
                    isBusy: _busyOps.contains(opId),
                    isExpanded: _expandedOps.contains(opId),
                    isLoadingCompare: _loadingCompareOps.contains(opId),
                    serverSummary: _serverSummaries[opId],
                    compareError: _compareErrors[opId],
                    onToggleCompare: () => _toggleCompare(item),
                    onRetryCompare: () => _loadServerSummary(item),
                    onAcceptServer: () => _resolve(item, keepLocal: false),
                    onKeepLocal: () => _resolve(item, keepLocal: true),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _ConflictCard extends StatelessWidget {
  const _ConflictCard({
    required this.item,
    required this.isBusy,
    required this.isExpanded,
    required this.isLoadingCompare,
    required this.serverSummary,
    required this.compareError,
    required this.onToggleCompare,
    required this.onRetryCompare,
    required this.onAcceptServer,
    required this.onKeepLocal,
  });

  final SyncConflictItem item;
  final bool isBusy;
  final bool isExpanded;
  final bool isLoadingCompare;
  final SyncConflictServerSummary? serverSummary;
  final String? compareError;
  final VoidCallback onToggleCompare;
  final VoidCallback onRetryCompare;
  final VoidCallback onAcceptServer;
  final VoidCallback onKeepLocal;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.appSurfaceAlt,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.appBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: context.appPrimarySoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  item.entityLabel,
                  style: GoogleFonts.plusJakartaSans(
                    color: context.appOnPrimarySoft,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                item.actionLabel,
                style: GoogleFonts.plusJakartaSans(
                  color: context.appMuted,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (item.serverVersion > 0)
                Text(
                  'v${item.serverVersion}',
                  style: GoogleFonts.plusJakartaSans(
                    color: context.appFaint,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              color: context.appText,
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (item.subtitle.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              item.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                color: context.appMuted,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          if ((item.errorMessage ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              item.errorMessage!.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                color: context.appWarning,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 8),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: isBusy ? null : onToggleCompare,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.compare_arrows_rounded,
                    size: 16,
                    color: context.appPrimary,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      isExpanded ? 'Tutup perbandingan' : 'Bandingkan versi',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        color: context.appPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    isExpanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 16,
                    color: context.appPrimary,
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded) ...[
            const SizedBox(height: 8),
            _ComparisonPanel(
              localTitle: item.title,
              localDetail: item.localDetail,
              isLoading: isLoadingCompare,
              serverSummary: serverSummary,
              error: compareError,
              onRetry: onRetryCompare,
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: isBusy ? null : onAcceptServer,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(40),
                    side: BorderSide(color: context.appBorder),
                    foregroundColor: context.appText,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: Text(
                    'Pakai Server',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: isBusy ? null : onKeepLocal,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(40),
                    backgroundColor: context.appPrimary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: isBusy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          'Pakai Lokal',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ComparisonPanel extends StatelessWidget {
  const _ComparisonPanel({
    required this.localTitle,
    required this.localDetail,
    required this.isLoading,
    required this.serverSummary,
    required this.error,
    required this.onRetry,
  });

  final String localTitle;
  final String localDetail;
  final bool isLoading;
  final SyncConflictServerSummary? serverSummary;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.appBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _VersionRow(label: 'Lokal', title: localTitle, detail: localDetail),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Divider(height: 1, color: context.appBorder),
          ),
          if (isLoading)
            Row(
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.appPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Memuat versi server...',
                  style: GoogleFonts.plusJakartaSans(
                    color: context.appMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            )
          else if (error != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    error!,
                    style: GoogleFonts.plusJakartaSans(
                      color: context.appDanger,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onRetry,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('Coba lagi'),
                ),
              ],
            )
          else if (serverSummary != null)
            _VersionRow(
              label: serverSummary!.serverVersion > 0
                  ? 'Server (v${serverSummary!.serverVersion})'
                  : 'Server',
              title: serverSummary!.title,
              detail: serverSummary!.detail,
              isDeleted: serverSummary!.deleted,
            ),
        ],
      ),
    );
  }
}

class _VersionRow extends StatelessWidget {
  const _VersionRow({
    required this.label,
    required this.title,
    required this.detail,
    this.isDeleted = false,
  });

  final String label;
  final String title;
  final String detail;
  final bool isDeleted;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            color: isDeleted ? context.appDanger : context.appMuted,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.plusJakartaSans(
            color: isDeleted ? context.appDanger : context.appText,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (detail.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            detail,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              color: context.appMuted,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );
  }
}
