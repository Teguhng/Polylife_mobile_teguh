import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import 'package:mobile_ver/core/theme/app_theme_tokens.dart';
import 'package:mobile_ver/core/widgets/poly_markdown_view.dart';
import 'package:mobile_ver/features/catatan/models/catatan_model.dart';

class CatatanNoteCard extends StatefulWidget {
  final Catatan item;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const CatatanNoteCard({
    super.key,
    required this.item,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  State<CatatanNoteCard> createState() => _CatatanNoteCardState();
}

class _CatatanNoteCardState extends State<CatatanNoteCard> {
  bool _expanded = false;

  String _formatDateLabel(DateTime value) {
    try {
      return DateFormat('dd MMM yyyy', 'id_ID').format(value);
    } catch (_) {
      return DateFormat('dd MMM yyyy').format(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateLabel = _formatDateLabel(widget.item.tanggalAsDate);
    final String content;
    if (!widget.item.showPreview) {
      content = 'Preview disembunyikan';
    } else {
      final stripped = stripMarkdownForPreview(widget.item.listPreview);
      content = stripped.isEmpty ? '(Tanpa isi)' : stripped;
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.appBorder),
        boxShadow: context.appCardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: context.appPrimarySoft,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  dateLabel,
                  style: GoogleFonts.plusJakartaSans(
                    color: context.appOnPrimarySoft,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: _expanded ? 'Ringkas preview' : 'Perluas preview',
                onPressed: () => setState(() => _expanded = !_expanded),
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  _expanded
                      ? Icons.fullscreen_exit_rounded
                      : Icons.open_in_full_rounded,
                  size: 18,
                  color: context.appMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            widget.item.judul,
            style: GoogleFonts.plusJakartaSans(
              color: context.appText,
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            content,
            maxLines: _expanded ? null : 2,
            overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              color: context.appMuted,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: context.appBorder),
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton.icon(
                onPressed: widget.onEdit,
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: Text(
                  'Edit',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: context.appPrimary,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: widget.onDelete,
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                label: Text(
                  'Hapus',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: context.appDanger,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
