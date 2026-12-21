import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import 'package:mobile_ver/core/theme/app_theme_tokens.dart';
import 'package:mobile_ver/core/widgets/poly_markdown_view.dart';
import 'package:mobile_ver/features/catatan/models/catatan_model.dart';
import 'package:mobile_ver/features/catatan/providers/catatan_provider.dart';

enum CatatanFormResult { created, updated, deleted }

enum _EditCanvasTab { tulis, pratinjau }

enum _ReadMenuAction { copy, moveToTrash }

class CatatanFormScreen extends ConsumerStatefulWidget {
  final Catatan? catatan;
  final bool startInEditMode;

  const CatatanFormScreen({
    super.key,
    this.catatan,
    this.startInEditMode = false,
  });

  @override
  ConsumerState<CatatanFormScreen> createState() => _CatatanFormScreenState();
}

class _CatatanFormScreenState extends ConsumerState<CatatanFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _judulController;
  late final TextEditingController _isiController;
  late DateTime _selectedDate;
  late bool _showPreview;
  late bool _isEditing;
  bool _showRaw = false;
  _EditCanvasTab _editTab = _EditCanvasTab.tulis;
  bool _isLoading = false;
  bool _hasAttemptedSave = false;

  @override
  void initState() {
    super.initState();
    _judulController = TextEditingController(text: widget.catatan?.judul ?? '');
    _isiController = TextEditingController(text: widget.catatan?.isi ?? '');
    _showPreview = widget.catatan?.showPreview ?? true;
    _isEditing = widget.catatan == null || widget.startInEditMode;
    _selectedDate = _parseDate(widget.catatan?.tanggal);
  }

  DateTime _parseDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return DateTime.now();
    }
    return DateTime.tryParse(raw) ?? DateTime.now();
  }

  @override
  void dispose() {
    _judulController.dispose();
    _isiController.dispose();
    super.dispose();
  }

  String? _validateTitle(String? value) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) {
      return 'Judul wajib diisi';
    }
    if (trimmed.length > 180) {
      return 'Judul maksimal 180 karakter';
    }
    return null;
  }

  String? _validateBody(String? value) {
    final text = value ?? '';
    if (text.trim().isEmpty) {
      return 'Isi catatan wajib diisi';
    }
    if (utf8.encode(text).length > 36000) {
      return 'Isi catatan terlalu panjang (maksimal 36.000 byte)';
    }
    return null;
  }

  String _formatDateLabel(DateTime date) {
    try {
      return DateFormat('dd MMM yyyy', 'id_ID').format(date);
    } catch (_) {
      return DateFormat('dd MMM yyyy').format(date);
    }
  }

  Future<void> _selectDate(BuildContext context) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2101),
    );
    if (picked != null && picked != _selectedDate) {
      setState(() {
        _selectedDate = picked;
      });
    }
  }

  void _enterEditMode() {
    setState(() {
      _isEditing = true;
      _editTab = _EditCanvasTab.tulis;
    });
  }

  Future<void> _copyText() async {
    final text = _isiController.text.isNotEmpty
        ? _isiController.text
        : _judulController.text;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Teks catatan disalin.')));
  }

  Future<void> _confirmMoveToTrash() async {
    final catatan = widget.catatan;
    if (catatan == null || _isLoading) {
      return;
    }

    final titleText = _judulController.text.trim().isEmpty
        ? catatan.judul
        : _judulController.text.trim();
    final move = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Pindahkan ke Sampah'),
          content: Text('Pindahkan "$titleText" ke sampah?'),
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

    setState(() => _isLoading = true);
    final success = await ref
        .read(catatanProvider.notifier)
        .deleteCatatan(catatan.id);
    if (!mounted) {
      return;
    }

    if (success) {
      Navigator.of(context).pop(CatatanFormResult.deleted);
      return;
    }

    setState(() => _isLoading = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Gagal memindahkan catatan ke sampah.')),
    );
  }

  Future<void> _save() async {
    final titleError = _validateTitle(_judulController.text);
    final bodyError = _validateBody(_isiController.text);

    if (titleError != null || bodyError != null) {
      setState(() {
        _hasAttemptedSave = true;
        if (bodyError != null && _editTab != _EditCanvasTab.tulis) {
          _editTab = _EditCanvasTab.tulis;
        }
      });
      _formKey.currentState?.validate();
      return;
    }

    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() => _isLoading = true);

    final formattedDate = DateFormat('yyyy-MM-dd').format(_selectedDate);
    final notifier = ref.read(catatanProvider.notifier);

    final bool success;
    if (widget.catatan == null) {
      success = await notifier.createCatatan(
        _judulController.text,
        _isiController.text,
        formattedDate,
        _showPreview,
      );
    } else {
      success = await notifier.updateCatatan(
        widget.catatan!.id,
        _judulController.text,
        _isiController.text,
        formattedDate,
        _showPreview,
      );
    }

    if (!mounted) {
      return;
    }
    setState(() => _isLoading = false);

    if (success) {
      Navigator.pop(
        context,
        widget.catatan == null
            ? CatatanFormResult.created
            : CatatanFormResult.updated,
      );
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Gagal menyimpan catatan'),
        backgroundColor: context.appDanger,
      ),
    );
  }

  TextStyle _titleStyle(BuildContext context) {
    return GoogleFonts.plusJakartaSans(
      fontSize: 22,
      fontWeight: FontWeight.w800,
      height: 1.25,
      color: context.appText,
    );
  }

  @override
  Widget build(BuildContext context) {
    final showRawToggle = !_isEditing || _editTab == _EditCanvasTab.pratinjau;

    return Scaffold(
      backgroundColor: context.appBackground,
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _FormTopHeader(
                    isEditing: _isEditing,
                    canUseReadActions: widget.catatan != null,
                    onBack: () => Navigator.of(context).pop(),
                    onEnterEdit: _enterEditMode,
                    onSave: _save,
                    onCopyText: _copyText,
                    onMoveToTrash: _confirmMoveToTrash,
                  ),
                  Expanded(
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                            child: _isEditing
                                ? TextFormField(
                                    controller: _judulController,
                                    autovalidateMode: _hasAttemptedSave
                                        ? AutovalidateMode.always
                                        : AutovalidateMode.disabled,
                                    style: _titleStyle(context),
                                    minLines: 1,
                                    maxLines: 3,
                                    textInputAction: TextInputAction.next,
                                    decoration: InputDecoration(
                                      hintText: 'Judul catatan…',
                                      hintStyle: _titleStyle(
                                        context,
                                      ).copyWith(color: context.appFaint),
                                      filled: false,
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      errorBorder: InputBorder.none,
                                      focusedErrorBorder: InputBorder.none,
                                      errorStyle: GoogleFonts.plusJakartaSans(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: context.appDanger,
                                      ),
                                    ),
                                    validator: _validateTitle,
                                  )
                                : SelectableText(
                                    _judulController.text.trim().isEmpty
                                        ? 'Tanpa judul'
                                        : _judulController.text,
                                    style: _titleStyle(context),
                                  ),
                          ),
                          const SizedBox(height: 10),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: _MetaBar(
                              dateLabel: _formatDateLabel(_selectedDate),
                              isEditing: _isEditing,
                              showRawToggle: showRawToggle,
                              showRaw: _showRaw,
                              editTab: _editTab,
                              onPickDate: _isEditing
                                  ? () => _selectDate(context)
                                  : null,
                              onToggleRaw: () =>
                                  setState(() => _showRaw = !_showRaw),
                              onSelectTab: (tab) =>
                                  setState(() => _editTab = tab),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Divider(
                            height: 1,
                            thickness: 1,
                            color: context.appBorder,
                          ),
                          Expanded(child: _buildCanvas(context)),
                          if (_isEditing)
                            _CompactPreviewFooter(
                              showPreview: _showPreview,
                              onChanged: (value) =>
                                  setState(() => _showPreview = value),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildCanvas(BuildContext context) {
    if (_isEditing && _editTab == _EditCanvasTab.tulis) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: TextFormField(
          controller: _isiController,
          autovalidateMode: _hasAttemptedSave
              ? AutovalidateMode.always
              : AutovalidateMode.disabled,
          expands: true,
          maxLines: null,
          minLines: null,
          textAlignVertical: TextAlignVertical.top,
          keyboardType: TextInputType.multiline,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 15,
            height: 1.6,
            color: context.appText,
          ),
          decoration: InputDecoration(
            hintText:
                'Tuliskan detail catatan Anda di sini… (mendukung Markdown & LaTeX)',
            hintStyle: GoogleFonts.plusJakartaSans(
              fontSize: 14.5,
              height: 1.55,
              color: context.appFaint,
            ),
            filled: false,
            isDense: true,
            contentPadding: EdgeInsets.zero,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            errorBorder: InputBorder.none,
            focusedErrorBorder: InputBorder.none,
            errorStyle: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: context.appDanger,
            ),
          ),
          validator: _validateBody,
        ),
      );
    }

    final rawSource = _isiController.text;
    if (_showRaw) {
      if (rawSource.trim().isEmpty) {
        return _EmptyCanvasNotice(
          text: _isEditing
              ? 'Belum ada teks untuk ditampilkan.'
              : 'Catatan belum memiliki isi.',
        );
      }

      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.appSurfaceAlt,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: context.appBorder),
          ),
          child: SelectableText(
            rawSource,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 13.5,
              height: 1.55,
              color: context.appText,
            ),
          ),
        ),
      );
    }

    if (rawSource.trim().isEmpty) {
      return _EmptyCanvasNotice(
        text: _isEditing
            ? 'Belum ada teks untuk dipratinjau.'
            : 'Catatan belum memiliki isi.',
      );
    }

    return PolyMarkdownView.scrollable(
      source: rawSource,
      style: GoogleFonts.plusJakartaSans(
        fontSize: 15,
        height: 1.6,
        color: context.appText,
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      blockSpacing: 12,
    );
  }
}

class _FormTopHeader extends StatelessWidget {
  final bool isEditing;
  final bool canUseReadActions;
  final VoidCallback onBack;
  final VoidCallback onEnterEdit;
  final VoidCallback onSave;
  final VoidCallback onCopyText;
  final VoidCallback onMoveToTrash;

  const _FormTopHeader({
    required this.isEditing,
    required this.canUseReadActions,
    required this.onBack,
    required this.onEnterEdit,
    required this.onSave,
    required this.onCopyText,
    required this.onMoveToTrash,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            IconButton(
              tooltip: 'Kembali',
              onPressed: onBack,
              icon: Icon(Icons.arrow_back_rounded, color: context.appText),
            ),
            const Spacer(),
            if (!isEditing && canUseReadActions) ...[
              PopupMenuButton<_ReadMenuAction>(
                tooltip: 'Opsi catatan',
                color: context.appSurface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: context.appBorder),
                ),
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 20,
                  color: context.appMuted,
                ),
                onSelected: (action) {
                  switch (action) {
                    case _ReadMenuAction.copy:
                      onCopyText();
                    case _ReadMenuAction.moveToTrash:
                      onMoveToTrash();
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem<_ReadMenuAction>(
                    value: _ReadMenuAction.copy,
                    child: Row(
                      children: [
                        Icon(
                          Icons.copy_rounded,
                          size: 18,
                          color: context.appText,
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            'Salin teks',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: context.appText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuItem<_ReadMenuAction>(
                    value: _ReadMenuAction.moveToTrash,
                    child: Row(
                      children: [
                        Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: context.appDanger,
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            'Pindahkan ke sampah',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: context.appDanger,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 4),
            ],
            _PrimaryHeaderPill(
              key: const ValueKey('catatan-header-primary-action'),
              label: isEditing ? 'Simpan' : 'Edit',
              icon: isEditing ? Icons.check_rounded : Icons.edit_outlined,
              isSolid: isEditing,
              onTap: isEditing ? onSave : onEnterEdit,
            ),
          ],
        ),
      ),
    );
  }
}

class _PrimaryHeaderPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isSolid;
  final VoidCallback onTap;

  const _PrimaryHeaderPill({
    super.key,
    required this.label,
    required this.icon,
    required this.isSolid,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final background = isSolid ? context.appPrimary : context.appPrimarySoft;
    final foreground = isSolid
        ? context.appScheme.onPrimary
        : context.appOnPrimarySoft;
    final side = isSolid
        ? BorderSide.none
        : BorderSide(
            color: context.appPrimary.withValues(
              alpha: context.isDarkMode ? 0.35 : 0.2,
            ),
          );

    return SizedBox(
      width: 128,
      height: 36,
      child: FilledButton.icon(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: background,
          foregroundColor: foreground,
          elevation: 0,
          side: side,
          fixedSize: const Size(128, 36),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          shape: const StadiumBorder(),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: Icon(icon, size: 16),
        label: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}

class _MetaBar extends StatelessWidget {
  final String dateLabel;
  final bool isEditing;
  final bool showRawToggle;
  final bool showRaw;
  final _EditCanvasTab editTab;
  final VoidCallback? onPickDate;
  final VoidCallback onToggleRaw;
  final ValueChanged<_EditCanvasTab> onSelectTab;

  const _MetaBar({
    required this.dateLabel,
    required this.isEditing,
    required this.showRawToggle,
    required this.showRaw,
    required this.editTab,
    required this.onPickDate,
    required this.onToggleRaw,
    required this.onSelectTab,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _DateChip(
            label: dateLabel,
            editable: isEditing,
            onTap: onPickDate,
          ),
          if (showRawToggle || isEditing)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (showRawToggle)
                  _ShowRawToggleChip(active: showRaw, onTap: onToggleRaw),
                if (isEditing)
                  _EditModeSegmentedPill(
                    activeTab: editTab,
                    onSelect: onSelectTab,
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _DateChip extends StatelessWidget {
  final String label;
  final bool editable;
  final VoidCallback? onTap;

  const _DateChip({
    required this.label,
    required this.editable,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appSurfaceAlt,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: editable
                  ? context.appPrimary.withValues(alpha: 0.35)
                  : context.appBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.calendar_today_rounded,
                size: 13.5,
                color: editable ? context.appPrimary : context.appMuted,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: context.appText,
                ),
              ),
              if (editable) ...[
                const SizedBox(width: 3),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 15,
                  color: context.appMuted,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ShowRawToggleChip extends StatelessWidget {
  final bool active;
  final VoidCallback onTap;

  const _ShowRawToggleChip({required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final background = active ? context.appPrimarySoft : context.appSurfaceAlt;
    final foreground = active ? context.appOnPrimarySoft : context.appMuted;
    final borderColor = active
        ? context.appPrimary.withValues(alpha: 0.45)
        : context.appBorder;

    return Semantics(
      button: true,
      toggled: active,
      label: 'Show raw',
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: borderColor),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.code_rounded, size: 14, color: foreground),
                const SizedBox(width: 5),
                Text(
                  'Show raw',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditModeSegmentedPill extends StatelessWidget {
  final _EditCanvasTab activeTab;
  final ValueChanged<_EditCanvasTab> onSelect;

  const _EditModeSegmentedPill({
    required this.activeTab,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 32,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: context.appSubtle,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: context.appBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SegmentItem(
            label: 'Tulis',
            selected: activeTab == _EditCanvasTab.tulis,
            onTap: () => onSelect(_EditCanvasTab.tulis),
          ),
          _SegmentItem(
            label: 'Pratinjau',
            selected: activeTab == _EditCanvasTab.pratinjau,
            onTap: () => onSelect(_EditCanvasTab.pratinjau),
          ),
        ],
      ),
    );
  }
}

class _SegmentItem extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? context.appPrimary : Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: selected ? context.appScheme.onPrimary : context.appMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactPreviewFooter extends StatelessWidget {
  final bool showPreview;
  final ValueChanged<bool> onChanged;

  const _CompactPreviewFooter({
    required this.showPreview,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appSurfaceAlt,
      child: InkWell(
        onTap: () => onChanged(!showPreview),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.appBorder)),
          ),
          child: Row(
            children: [
              Icon(
                showPreview
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 17,
                color: context.appMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Tampilkan preview di daftar',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: context.appText,
                  ),
                ),
              ),
              Transform.scale(
                scale: 0.84,
                alignment: Alignment.centerRight,
                child: Switch.adaptive(
                  value: showPreview,
                  onChanged: onChanged,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyCanvasNotice extends StatelessWidget {
  final String text;

  const _EmptyCanvasNotice({required this.text});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Text(
          text,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: context.appMuted,
          ),
        ),
      ),
    );
  }
}
