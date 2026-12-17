import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class ProfileActionButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool isPrimary;
  final bool isDanger;

  const ProfileActionButton({
    super.key,
    required this.label,
    required this.onTap,
    this.isPrimary = false,
    this.isDanger = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);
    final disabled = onTap == null;
    final background = isPrimary
        ? palette.primary
        : isDanger
        ? palette.dangerSoft
        : palette.subtle;
    final foreground = isPrimary
        ? Colors.white
        : isDanger
        ? const Color(0xFFE25555)
        : palette.text;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 160),
          opacity: disabled ? 0.55 : 1,
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isPrimary
                    ? palette.primary
                    : isDanger
                    ? palette.dangerBorder
                    : palette.border,
              ),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ProfileTextField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final String? hintText;
  final int? maxLength;
  final int maxLines;
  final TextInputType? keyboardType;

  const ProfileTextField({
    super.key,
    required this.label,
    required this.controller,
    this.hintText,
    this.maxLength,
    this.maxLines = 1,
    this.keyboardType,
  });

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        maxLength: maxLength,
        maxLines: maxLines,
        keyboardType: keyboardType,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: palette.text,
        ),
        decoration: _fieldDecoration(context, label, hintText),
      ),
    );
  }
}

class ProfileSelectField extends StatelessWidget {
  final String label;
  final String value;
  final Map<String, String> items;
  final ValueChanged<String?> onChanged;

  const ProfileSelectField({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DropdownButtonFormField<String>(
        initialValue: items.containsKey(value) ? value : items.keys.first,
        isExpanded: true,
        icon: const Icon(Icons.keyboard_arrow_down_rounded),
        style: GoogleFonts.plusJakartaSans(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: palette.text,
        ),
        dropdownColor: palette.surface,
        decoration: _fieldDecoration(context, label, null),
        items: items.entries
            .map(
              (entry) => DropdownMenuItem<String>(
                value: entry.key,
                child: Text(
                  entry.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            )
            .toList(),
        onChanged: onChanged,
      ),
    );
  }
}

InputDecoration _fieldDecoration(
  BuildContext context,
  String label,
  String? hintText,
) {
  final palette = ProfilePalette.of(context);

  return InputDecoration(
    labelText: label,
    hintText: hintText,
    counterText: '',
    filled: true,
    fillColor: palette.fieldFill,
    labelStyle: GoogleFonts.plusJakartaSans(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      color: palette.muted,
    ),
    hintStyle: GoogleFonts.plusJakartaSans(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: palette.placeholder,
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: palette.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: palette.border),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: palette.primary, width: 1.4),
    ),
  );
}

class ProfilePalette {
  final Color background;
  final Color surface;
  final Color subtle;
  final Color fieldFill;
  final Color text;
  final Color muted;
  final Color placeholder;
  final Color primary;
  final Color border;
  final Color icon;
  final Color dangerSoft;
  final Color dangerBorder;
  final List<BoxShadow> cardShadow;

  const ProfilePalette({
    required this.background,
    required this.surface,
    required this.subtle,
    required this.fieldFill,
    required this.text,
    required this.muted,
    required this.placeholder,
    required this.primary,
    required this.border,
    required this.icon,
    required this.dangerSoft,
    required this.dangerBorder,
    required this.cardShadow,
  });

  factory ProfilePalette.of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    if (isDark) {
      return ProfilePalette(
        background: theme.scaffoldBackgroundColor,
        surface: scheme.surface,
        subtle: const Color(0xFF1E293B),
        fieldFill: const Color(0xFF0F172A),
        text: const Color(0xFFF8FAFC),
        muted: const Color(0xFF94A3B8),
        placeholder: const Color(0xFF64748B),
        primary: scheme.primary,
        border: const Color(0xFF334155),
        icon: const Color(0xFFCBD5E1),
        dangerSoft: const Color(0xFF3F1D2B),
        dangerBorder: const Color(0xFF7F1D1D),
        cardShadow: const [],
      );
    }

    return ProfilePalette(
      background: theme.scaffoldBackgroundColor,
      surface: scheme.surface,
      subtle: const Color(0xFFF5F4FA),
      fieldFill: const Color(0xFFF8F7FC),
      text: const Color(0xFF211C31),
      muted: const Color(0xFF7A819C),
      placeholder: const Color(0xFF9DA3B8),
      primary: scheme.primary,
      border: const Color(0xFFE7E3F3),
      icon: const Color(0xFF565C75),
      dangerSoft: const Color(0xFFFFF1F2),
      dangerBorder: const Color(0xFFFFD4D4),
      cardShadow: const [
        BoxShadow(
          color: Color(0x0F0F172A),
          blurRadius: 14,
          offset: Offset(0, 6),
        ),
      ],
    );
  }
}

String profileOptionValue(String? value, Set<String> allowed, String fallback) {
  final normalized = value?.trim() ?? '';
  return allowed.contains(normalized) ? normalized : fallback;
}
