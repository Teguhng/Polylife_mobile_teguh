import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import 'package:mobile_ver/core/theme/app_theme_tokens.dart';
import 'package:mobile_ver/core/widgets/poly_markdown_view.dart';
import 'package:mobile_ver/features/ai/widgets/ai_app_bar_action.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';
import 'package:mobile_ver/features/catatan/models/catatan_model.dart';
import 'package:mobile_ver/features/catatan/providers/catatan_provider.dart';
import 'package:mobile_ver/features/catatan/views/catatan_form_screen.dart';
import 'package:mobile_ver/features/profile/widgets/profile_avatar.dart';

class CatatanListScreen extends ConsumerStatefulWidget {
  const CatatanListScreen({super.key});

  @override
  ConsumerState<CatatanListScreen> createState() => _CatatanListScreenState();
}

class _CatatanListScreenState extends ConsumerState<CatatanListScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String? _successMessage;
  bool _isTrashActionInFlight = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _searchQuery = '');
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(userProvider);
    final catatanAsyncValue = ref.watch(catatanProvider);

    return Scaffold(
      backgroundColor: context.appBackground,
      body: SafeArea(
        child: catatanAsyncValue.when(
          data: (rows) {
            final activeNotes =
                rows.where((item) => !item.statusSampah).toList()
                  ..sort((a, b) => b.tanggalAsDate.compareTo(a.tanggalAsDate));
            final trashNotes = rows.where((item) => item.statusSampah).toList()
              ..sort((a, b) => b.tanggalAsDate.compareTo(a.tanggalAsDate));
            final normalizedQuery = _searchQuery.trim().toLowerCase();
            final filteredNotes = normalizedQuery.isEmpty
                ? activeNotes
                : activeNotes
                      .where(
                        (item) => _matchesCatatanQuery(item, normalizedQuery),
                      )
                      .toList();

            return RefreshIndicator(
              color: context.appPrimary,
              onRefresh: () async {
                await ref
                    .read(catatanProvider.notifier)
                    .fetchCatatan(showLoader: false);
              },
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _TopBar(
                            user: user,
                            userName: user?.displayName ?? 'Pengguna',
                            onOpenProfile: () => context.push('/profile'),
                            onOpenNotifications: () =>
                                context.go('/pengumuman'),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            'Catatan',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: context.appText,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: _OutlineActionButton(
                                  label: 'Sampah (${trashNotes.length})',
                                  icon: Icons.delete_outline_rounded,
                                  onTap: () => _openTrashSheet(trashNotes),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _PrimaryActionButton(
                                  label: 'Catatan Baru',
                                  icon: Icons.add_rounded,
                                  onTap: _openCreateForm,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          _CatatanSearchBar(
                            controller: _searchController,
                            hasQuery: _searchQuery.isNotEmpty,
                            onChanged: (value) =>
                                setState(() => _searchQuery = value),
                            onClear: _clearSearch,
                          ),
                          if (_successMessage != null) ...[
                            const SizedBox(height: 14),
                            _SuccessBanner(
                              message: _successMessage!,
                              onClose: () =>
                                  setState(() => _successMessage = null),
                            ),
                          ],
                          const SizedBox(height: 16),
                        ],
                      ),
                    ),
                  ),
                  if (activeNotes.isEmpty)
                    const SliverPadding(
                      padding: EdgeInsets.fromLTRB(16, 0, 16, 28),
                      sliver: SliverToBoxAdapter(
                        child: _CatatanEmptyStateCard(),
                      ),
                    )
                  else if (filteredNotes.isEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                      sliver: SliverToBoxAdapter(
                        child: _CatatanSearchEmptyStateCard(
                          query: _searchQuery.trim(),
                          onReset: _clearSearch,
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate((context, index) {
                          final note = filteredNotes[index];
                          return Padding(
                            padding: EdgeInsets.only(
                              bottom: index == filteredNotes.length - 1 ? 0 : 14,
                            ),
                            child: _CatatanFeedCard(
                              item: note,
                              onTap: () => _openNoteForm(note),
                              onLongPress: () => _openNoteActions(note),
                            ),
                          );
                        }, childCount: filteredNotes.length),
                      ),
                    ),
                ],
              ),
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, _) => _ErrorState(
            message: 'Gagal memuat catatan.',
            onRetry: () => ref.read(catatanProvider.notifier).fetchCatatan(),
          ),
        ),
      ),
    );
  }

  Future<void> _openCreateForm() async {
    final result = await Navigator.of(context).push<CatatanFormResult>(
      MaterialPageRoute(builder: (_) => const CatatanFormScreen()),
    );
    if (!mounted) {
      return;
    }

    if (result == CatatanFormResult.created) {
      setState(() {
        _successMessage = 'Catatan berhasil ditambahkan.';
      });
    }
  }

  Future<void> _openNoteForm(
    Catatan catatan, {
    bool startInEditMode = false,
  }) async {
    Catatan target = catatan;

    if (!catatan.hasFullIsi) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );

      final detail = await ref
          .read(catatanProvider.notifier)
          .fetchCatatanDetail(catatan.id);

      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }

      if (detail == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Gagal memuat isi penuh catatan.')),
          );
        }
        return;
      }

      target = detail;
    }

    if (!mounted) {
      return;
    }

    final result = await Navigator.of(context).push<CatatanFormResult>(
      MaterialPageRoute(
        builder: (_) => CatatanFormScreen(
          catatan: target,
          startInEditMode: startInEditMode,
        ),
      ),
    );
    if (!mounted) {
      return;
    }

    if (result == CatatanFormResult.updated) {
      setState(() {
        _successMessage = 'Catatan berhasil diperbarui.';
      });
    } else if (result == CatatanFormResult.deleted) {
      setState(() {
        _successMessage = 'Catatan dipindahkan ke sampah.';
      });
    }
  }

  Future<void> _openNoteActions(Catatan catatan) async {
    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: ctx.appBorder,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 10),
              ListTile(
                leading: Icon(Icons.edit_outlined, color: ctx.appText),
                title: Text(
                  'Edit catatan',
                  style: GoogleFonts.plusJakartaSans(
                    color: ctx.appText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openNoteForm(catatan, startInEditMode: true);
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: ctx.appDanger,
                ),
                title: Text(
                  'Pindahkan ke sampah',
                  style: GoogleFonts.plusJakartaSans(
                    color: ctx.appDanger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _confirmMoveToTrash(catatan);
                },
              ),
              const SizedBox(height: 10),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmMoveToTrash(Catatan catatan) async {
    final move = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Pindahkan ke Sampah'),
          content: Text('Pindahkan "${catatan.judul}" ke sampah?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Pindahkan'),
            ),
          ],
        );
      },
    );

    if (move != true || !mounted) {
      return;
    }

    final success = await ref
        .read(catatanProvider.notifier)
        .deleteCatatan(catatan.id);
    if (!mounted) {
      return;
    }

    if (success) {
      setState(() {
        _successMessage = 'Catatan dipindahkan ke sampah.';
      });
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Gagal memindahkan catatan ke sampah.')),
    );
  }

  Future<void> _openTrashSheet(List<Catatan> trashNotes) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        final sheetRoute = ModalRoute.of(ctx);
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Sampah Catatan',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: sheetCtx.appText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${trashNotes.length} item',
                          style: GoogleFonts.plusJakartaSans(
                            color: sheetCtx.appMuted,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (trashNotes.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          'Belum ada catatan di sampah.',
                          style: GoogleFonts.plusJakartaSans(
                            color: sheetCtx.appMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      )
                    else
                      SizedBox(
                        height: MediaQuery.of(sheetCtx).size.height * 0.56,
                        child: ListView.separated(
                          itemCount: trashNotes.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final item = trashNotes[index];
                            final tone = _resolveCatatanTone(context, item);

                            return Container(
                              padding: const EdgeInsets.fromLTRB(
                                14,
                                14,
                                14,
                                14,
                              ),
                              decoration: BoxDecoration(
                                color: context.appSurface,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: context.appBorder),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 4,
                                    height: 58,
                                    decoration: BoxDecoration(
                                      color: tone.accentColor,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.judul,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                            color: context.appText,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          _catatanPreviewLabel(item),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: context.appMuted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Column(
                                    children: [
                                      IconButton(
                                        tooltip: 'Pulihkan',
                                        onPressed: _isTrashActionInFlight
                                            ? null
                                            : () => _restoreFromTrash(
                                                sheetCtx: sheetCtx,
                                                sheetRoute: sheetRoute,
                                                setSheetState: setSheetState,
                                                item: item,
                                              ),
                                        icon: Icon(
                                          Icons.restore_rounded,
                                          color: context.appText,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Hapus permanen',
                                        onPressed: _isTrashActionInFlight
                                            ? null
                                            : () => _forceDelete(
                                                sheetCtx: sheetCtx,
                                                sheetRoute: sheetRoute,
                                                setSheetState: setSheetState,
                                                item: item,
                                              ),
                                        icon: Icon(
                                          Icons.delete_forever_rounded,
                                          color: context.appDanger,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _closeTrashSheetIfCurrent(
    BuildContext sheetCtx,
    ModalRoute<void>? sheetRoute,
  ) {
    if (!sheetCtx.mounted) {
      return;
    }
    final activeRoute = sheetRoute ?? ModalRoute.of(sheetCtx);
    if (activeRoute != null && activeRoute.isCurrent) {
      Navigator.of(sheetCtx).pop();
    }
  }

  Future<void> _restoreFromTrash({
    required BuildContext sheetCtx,
    required ModalRoute<void>? sheetRoute,
    required StateSetter setSheetState,
    required Catatan item,
  }) {
    return _runTrashMutation(
      sheetCtx: sheetCtx,
      sheetRoute: sheetRoute,
      setSheetState: setSheetState,
      errorMessage: 'Gagal memulihkan catatan.',
      action: () async {
        final success = await ref
            .read(catatanProvider.notifier)
            .restoreCatatan(item.id);
        return success ? 'Catatan dipulihkan dari sampah.' : null;
      },
    );
  }

  Future<void> _forceDelete({
    required BuildContext sheetCtx,
    required ModalRoute<void>? sheetRoute,
    required StateSetter setSheetState,
    required Catatan item,
  }) {
    return _runTrashMutation(
      sheetCtx: sheetCtx,
      sheetRoute: sheetRoute,
      setSheetState: setSheetState,
      errorMessage: 'Gagal menghapus catatan.',
      action: () async {
        final result = await ref
            .read(catatanProvider.notifier)
            .purgeCatatan(item.id);
        if (result == CatatanPurgeResult.failed) {
          return null;
        }
        return result == CatatanPurgeResult.queued
            ? 'Penghapusan permanen menunggu sinkronisasi.'
            : 'Catatan dihapus permanen.';
      },
    );
  }

  Future<void> _runTrashMutation({
    required BuildContext sheetCtx,
    required ModalRoute<void>? sheetRoute,
    required StateSetter setSheetState,
    required Future<String?> Function() action,
    required String errorMessage,
  }) async {
    if (_isTrashActionInFlight) {
      return;
    }
    _isTrashActionInFlight = true;
    if (sheetCtx.mounted) {
      setSheetState(() {});
    }

    try {
      final successMessage = await action();
      if (!mounted) {
        return;
      }

      if (successMessage != null) {
        if (sheetCtx.mounted) {
          _closeTrashSheetIfCurrent(sheetCtx, sheetRoute);
        }
        setState(() {
          _successMessage = successMessage;
        });
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage)));
    } finally {
      _isTrashActionInFlight = false;
      if (sheetCtx.mounted && (sheetRoute?.isCurrent ?? false)) {
        setSheetState(() {});
      }
    }
  }
}

class _CatatanSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final bool hasQuery;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  const _CatatanSearchBar({
    required this.controller,
    required this.hasQuery,
    required this.onChanged,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: GoogleFonts.plusJakartaSans(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: context.appText,
      ),
      decoration: InputDecoration(
        hintText: 'Cari catatan…',
        hintStyle: GoogleFonts.plusJakartaSans(
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
          color: context.appMuted,
        ),
        filled: true,
        fillColor: context.appSurface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 11,
        ),
        prefixIcon: Icon(
          Icons.search_rounded,
          size: 20,
          color: context.appMuted,
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 42,
          minHeight: 40,
        ),
        suffixIcon: hasQuery
            ? IconButton(
                tooltip: 'Hapus pencarian',
                onPressed: onClear,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: context.appMuted,
                ),
              )
            : null,
        suffixIconConstraints: const BoxConstraints(
          minWidth: 38,
          minHeight: 38,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: context.appBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: context.appBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: context.appPrimary, width: 1.5),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  final User? user;
  final String userName;
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenNotifications;

  const _TopBar({
    required this.user,
    required this.userName,
    required this.onOpenProfile,
    required this.onOpenNotifications,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;

    return Row(
      children: [
        Expanded(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: onOpenProfile,
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(
                  children: [
                    ProfileAvatar(
                      user: user,
                      fallbackName: userName,
                      size: 46,
                      borderWidth: 2,
                      gradientColors: isDark
                          ? [
                              context.appPrimarySoft,
                              context.appPrimary.withValues(alpha: 0.35),
                            ]
                          : const [Color(0xFFE3E8FF), Color(0xFFB9C6FF)],
                      boxShadow: context.appCardShadow,
                      initialsStyle: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: isDark
                            ? context.appOnPrimarySoft
                            : const Color(0xFF3440C8),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: isDark
                              ? context.appOnPrimarySoft
                              : context.appPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        _IconCapsuleButton(
          icon: Icons.notifications_none_rounded,
          showDot: true,
          onTap: onOpenNotifications,
        ),
        const SizedBox(width: 4),
        const AiAppBarAction(),
      ],
    );
  }
}

class _CatatanFeedCard extends StatelessWidget {
  final Catatan item;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _CatatanFeedCard({
    required this.item,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final tone = _resolveCatatanTone(context, item);
    final preview = _catatanPreviewLabel(item);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          decoration: BoxDecoration(
            color: context.appSurface,
            borderRadius: BorderRadius.circular(20),
            border: context.isDarkMode
                ? Border.all(color: context.appBorder)
                : null,
            boxShadow: context.appCardShadow,
          ),
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                child: Container(
                  width: 5,
                  decoration: BoxDecoration(
                    color: tone.accentColor,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            item.judul,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: context.appText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: tone.badgeBackground,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            tone.label,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: tone.badgeForeground,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      preview,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13.5,
                        height: 1.5,
                        fontWeight: FontWeight.w600,
                        color: context.appMuted,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Icon(
                          Icons.schedule_rounded,
                          size: 15,
                          color: context.appFaint,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _catatanTimeLabel(item),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: context.appFaint,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrimaryActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _PrimaryActionButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: context.appPrimary,
        foregroundColor: context.appScheme.onPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        elevation: 0,
      ),
      icon: Icon(icon, size: 18),
      label: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 12.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _OutlineActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _OutlineActionButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: context.appPrimary,
        side: BorderSide(color: context.appBorder),
        backgroundColor: context.appSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      ),
      icon: Icon(icon, size: 18),
      label: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 12.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _SuccessBanner extends StatelessWidget {
  final String message;
  final VoidCallback onClose;

  const _SuccessBanner({required this.message, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    final foreground = isDark ? context.appSuccess : const Color(0xFF166534);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: context.appSuccessSoft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: context.appSuccess.withValues(alpha: isDark ? 0.45 : 0.35),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle_rounded, color: context.appSuccess, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.plusJakartaSans(
                color: foreground,
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
              ),
            ),
          ),
          IconButton(
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded, size: 18),
            color: foreground,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _CatatanEmptyStateCard extends StatelessWidget {
  const _CatatanEmptyStateCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
      decoration: BoxDecoration(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(20),
        border: context.isDarkMode
            ? Border.all(color: context.appBorder)
            : null,
        boxShadow: context.appCardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Belum ada catatan aktif.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: context.appText,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Tambahkan catatan baru untuk menyimpan ide, materi, atau daftar belanja harianmu.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12.5,
              height: 1.45,
              fontWeight: FontWeight.w600,
              color: context.appMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _CatatanSearchEmptyStateCard extends StatelessWidget {
  final String query;
  final VoidCallback onReset;

  const _CatatanSearchEmptyStateCard({
    required this.query,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
      decoration: BoxDecoration(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(20),
        border: context.isDarkMode
            ? Border.all(color: context.appBorder)
            : null,
        boxShadow: context.appCardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Tidak ada catatan yang cocok',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: context.appText,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Tidak ditemukan catatan untuk "$query".',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12.5,
              height: 1.45,
              fontWeight: FontWeight.w600,
              color: context.appMuted,
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onReset,
            icon: const Icon(Icons.close_rounded, size: 16),
            label: Text(
              'Reset pencarian',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: context.appPrimary,
              side: BorderSide(color: context.appBorder),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: context.appMuted,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: onRetry,
              style: FilledButton.styleFrom(
                backgroundColor: context.appPrimary,
                foregroundColor: context.appScheme.onPrimary,
              ),
              child: const Text('Coba Lagi'),
            ),
          ],
        ),
      ),
    );
  }
}

class _IconCapsuleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool showDot;

  const _IconCapsuleButton({
    required this.icon,
    required this.onTap,
    this.showDot = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appSurface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(
          height: 40,
          width: 40,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Center(child: Icon(icon, color: context.appText, size: 22)),
              if (showDot)
                Positioned(
                  top: 9,
                  right: 10,
                  child: Container(
                    height: 8,
                    width: 8,
                    decoration: BoxDecoration(
                      color: context.appDanger,
                      shape: BoxShape.circle,
                      border: Border.all(color: context.appSurface, width: 1.5),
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

class _CatatanTone {
  final String label;
  final Color accentColor;
  final Color badgeBackground;
  final Color badgeForeground;

  const _CatatanTone({
    required this.label,
    required this.accentColor,
    required this.badgeBackground,
    required this.badgeForeground,
  });
}

_CatatanTone _resolveCatatanTone(BuildContext context, Catatan item) {
  final text = '${item.judul} ${item.listPreview}'.toLowerCase();
  final isDark = context.isDarkMode;

  if (_containsAny(text, [
    'belanja',
    'uang',
    'budget',
    'makan',
    'tagihan',
    'beli',
  ])) {
    return _CatatanTone(
      label: 'BELANJA',
      accentColor: context.appPrimary,
      badgeBackground: isDark
          ? context.appPrimarySoft
          : const Color(0xFFF0EEFF),
      badgeForeground: isDark
          ? context.appOnPrimarySoft
          : const Color(0xFF5A50E8),
    );
  }

  if (_containsAny(text, [
    'kuliah',
    'materi',
    'kelas',
    'dosen',
    'tugas',
    'uts',
    'uas',
    'praktikum',
  ])) {
    return _CatatanTone(
      label: 'KULIAH',
      accentColor: const Color(0xFFFF8A2A),
      badgeBackground: isDark
          ? context.appWarningSoft
          : const Color(0xFFFFF1E5),
      badgeForeground: isDark ? context.appWarning : const Color(0xFFD46F18),
    );
  }

  if (_containsAny(text, [
    'ide',
    'proyek',
    'project',
    'konsep',
    'startup',
    'riset',
  ])) {
    final badge = isDark
        ? context.appDarkAccent(const Color(0xFFB34BEF))
        : (
            background: const Color(0xFFF8ECFF),
            foreground: const Color(0xFFB34BEF),
          );
    return _CatatanTone(
      label: 'IDE',
      accentColor: const Color(0xFFC15EFF),
      badgeBackground: badge.background,
      badgeForeground: badge.foreground,
    );
  }

  return _CatatanTone(
    label: 'UMUM',
    accentColor: isDark ? context.appMuted : const Color(0xFFD9E4F0),
    badgeBackground: isDark ? context.appSubtle : const Color(0xFFF3F6F9),
    badgeForeground: isDark ? context.appMuted : const Color(0xFF7B8794),
  );
}

bool _containsAny(String text, List<String> keywords) {
  return keywords.any(text.contains);
}

bool _matchesCatatanQuery(Catatan item, String normalizedQuery) {
  if (normalizedQuery.isEmpty) {
    return true;
  }
  if (item.judul.toLowerCase().contains(normalizedQuery)) {
    return true;
  }
  if (!item.showPreview) {
    return false;
  }
  final rawPreview = item.listPreview;
  if (rawPreview.toLowerCase().contains(normalizedQuery)) {
    return true;
  }
  return stripMarkdownForPreview(
    rawPreview,
  ).toLowerCase().contains(normalizedQuery);
}

String _catatanPreviewLabel(Catatan item) {
  if (!item.showPreview) {
    return 'Preview disembunyikan';
  }

  final stripped = stripMarkdownForPreview(item.listPreview);
  return stripped.isEmpty ? 'Catatan tanpa isi.' : stripped;
}

String _catatanTimeLabel(Catatan item) {
  final now = DateTime.now();
  final noteDate = item.tanggalAsDate;
  final dayLabel = _relativeDayLabel(noteDate, now);
  final createdAt = item.createdAt;

  if (createdAt != null) {
    return '$dayLabel, ${_formatDate(createdAt, 'HH:mm')}';
  }

  return dayLabel;
}

String _relativeDayLabel(DateTime value, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(value.year, value.month, value.day);
  final difference = today.difference(target).inDays;

  if (difference == 0) {
    return 'Hari ini';
  }

  if (difference == 1) {
    return 'Kemarin';
  }

  return _formatDate(value, 'dd MMM yyyy');
}

String _formatDate(DateTime value, String pattern) {
  try {
    return DateFormat(pattern, 'id_ID').format(value);
  } catch (_) {
    return DateFormat(pattern).format(value);
  }
}
