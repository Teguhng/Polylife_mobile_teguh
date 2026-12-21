import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';

import '../models/ai_assistant_preferences.dart';
import '../services/ai_chat_service.dart';
import '../widgets/ai_chat_widgets.dart';

class AiAssistantSettingsSheet extends StatefulWidget {
  const AiAssistantSettingsSheet({
    super.key,
    required this.service,
    this.pendingThinkingEffort,
  });

  final AiChatService service;
  final AiThinkingEffort? pendingThinkingEffort;

  @override
  State<AiAssistantSettingsSheet> createState() =>
      _AiAssistantSettingsSheetState();
}

class _AiAssistantSettingsSheetState extends State<AiAssistantSettingsSheet> {
  final _form = GlobalKey<FormState>();
  final _nameField = GlobalKey();
  final _name = TextEditingController();
  final _instructions = TextEditingController();
  AiAssistantPreferences? _initial;
  late AiResponseMode _initialMode;
  late AiResponseMode _mode;
  late AiAssistantTone _tone;
  AiThinkingEffort? _effort;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final initial = await widget.service.assistantPreferences();
      final storedMode = await widget.service.preferredResponseMode();
      if (!mounted) return;
      _name.text = initial.name;
      _instructions.text = initial.instructions ?? '';
      setState(() {
        _initial = initial;
        _initialMode = initial.allowedModes.contains(storedMode)
            ? storedMode!
            : initial.defaultMode;
        _mode = _initialMode;
        _tone = initial.tone;
        final max = initial.maxThinkingEffort;
        final pending = widget.pendingThinkingEffort;
        _effort = max != null && pending != null
            ? pending.clampTo(max)
            : initial.effectiveThinkingEffort ?? initial.thinkingEffort;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is AiChatApiException && error.statusCode == 404
            ? 'Pengaturan asisten belum tersedia di server ini.'
            : 'Pengaturan belum bisa dimuat. Periksa koneksi lalu coba lagi.';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Map<String, String?> _changes(AiAssistantPreferences initial) {
    final name = _name.text.trim();
    final instructions = _instructions.text.trim();
    return {
      if (name != initial.name.trim()) 'assistant_name': name,
      if (_tone != initial.tone) 'personality_tone': _tone.value,
      if (_effort != null && _effort != initial.thinkingEffort)
        'thinking_effort': _effort!.name,
      if (instructions != (initial.instructions?.trim() ?? ''))
        'custom_instructions': instructions.isEmpty ? null : instructions,
    };
  }

  bool get _modeChanged => _mode != _initialMode;

  Future<void> _save() async {
    final initial = _initial;
    if (initial == null || _saving) return;
    if (!_form.currentState!.validate()) {
      final nameContext = _nameField.currentContext;
      if (nameContext != null) await Scrollable.ensureVisible(nameContext);
      return;
    }
    FocusScope.of(context).unfocus();
    final changes = _changes(initial);
    final saveMode = _modeChanged;
    setState(() {
      _saving = true;
      _error = null;
    });

    var current = initial;
    try {
      if (changes.isNotEmpty) {
        current = await widget.service.updateAssistantPreferences(changes);
      }
      if (!mounted) return;
      if (saveMode && !current.allowedModes.contains(_mode)) {
        setState(() {
          _initial = current;
          _initialMode = current.defaultMode;
          _mode = _initialMode;
          _saving = false;
          _error = 'Paket aktif berubah. Pilihan mode sudah disesuaikan.';
        });
        return;
      }
      if (saveMode) {
        await widget.service.saveResponseMode(_mode);
      }
      if (!mounted) return;
      Navigator.of(context).pop(current);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _initial = current;
        _saving = false;
        _error = switch (error) {
          AiChatApiException(:final message)
              when error.statusCode == 422 || error.statusCode == 429 =>
            message,
          TimeoutException() =>
            'Server belum mengonfirmasi penyimpanan. Coba simpan lagi.',
          _ when !identical(current, initial) =>
            'Pengaturan akun tersimpan. Mode perangkat belum tersimpan.',
          _ => 'Pengaturan belum bisa disimpan. Coba lagi.',
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final initial = _initial;
    return PopScope(
      canPop: !_saving,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: FractionallySizedBox(
          heightFactor: .9,
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
                  child: Row(
                    children: [
                      const PolyBotMark(size: 38),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Asisten, dengan gayamu',
                              style: context.appTheme.textTheme.titleLarge
                                  ?.copyWith(
                                    color: context.appText,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 18,
                                  ),
                            ),
                            Text(
                              'Atur cara PolyBot menjawab.',
                              style: context.appTheme.textTheme.bodySmall
                                  ?.copyWith(color: context.appMuted),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Tutup pengaturan asisten',
                        onPressed: _saving
                            ? null
                            : () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: context.appBorder),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : initial == null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_error!, textAlign: TextAlign.center),
                                TextButton(
                                  onPressed: _load,
                                  child: const Text('Coba lagi'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _buildForm(context, initial),
                ),
                if (initial != null) _buildFooter(context, initial),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context, AiAssistantPreferences initial) =>
      Form(
        key: _form,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _SectionTitle('Nama asisten'),
              Semantics(
                label: 'Nama asisten',
                child: TextFormField(
                  key: _nameField,
                  controller: _name,
                  enabled: !_saving,
                  maxLength: 50,
                  textInputAction: TextInputAction.done,
                  decoration: _decoration(context, hint: 'Contoh: PolyBot'),
                  validator: (value) => (value?.trim().isEmpty ?? true)
                      ? 'Masukkan nama asisten.'
                      : null,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(height: 22),
              const _SectionTitle('Gaya bicara'),
              LayoutBuilder(
                builder: (context, constraints) {
                  const tones = AiAssistantTone.values;
                  final split =
                      constraints.maxWidth >= 280 &&
                      MediaQuery.textScalerOf(context).scale(14) <= 18;
                  Widget option(AiAssistantTone tone) => _ToneOption(
                    tone: tone,
                    selected: tone == _tone,
                    onTap: _saving ? null : () => setState(() => _tone = tone),
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: split
                        ? [
                            for (var i = 0; i < tones.length; i += 2)
                              IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  spacing: 8,
                                  children: [
                                    Expanded(child: option(tones[i])),
                                    Expanded(
                                      child: i + 1 < tones.length
                                          ? option(tones[i + 1])
                                          : const SizedBox.shrink(),
                                    ),
                                  ],
                                ),
                              ),
                          ]
                        : [for (final tone in tones) option(tone)],
                  );
                },
              ),
              const SizedBox(height: 22),
              _buildResponseSettings(context, initial),
              const SizedBox(height: 22),
              const _SectionTitle('Instruksi tambahan', detail: 'Opsional'),
              Semantics(
                label: 'Instruksi tambahan (opsional)',
                child: TextFormField(
                  controller: _instructions,
                  enabled: !_saving,
                  minLines: 3,
                  maxLines: 5,
                  maxLength: 2500,
                  decoration: _decoration(
                    context,
                    hint: 'Misalnya, jawab singkat dalam bahasa Indonesia.',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _buildResponseSettings(
    BuildContext context,
    AiAssistantPreferences initial,
  ) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: context.appSurfaceAlt,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: context.appBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SectionTitle('Mode AI'),
        if (initial.allowedModes.length == 1)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, color: context.appMuted, size: 16),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: TextStyle(color: context.appMuted),
                    children: [
                      TextSpan(
                        text: initial.defaultMode.label,
                        style: TextStyle(
                          color: context.appText,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const TextSpan(text: ' sesuai paket aktif'),
                    ],
                  ),
                ),
              ),
            ],
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 2,
            children: [
              for (final mode in AiResponseMode.values)
                _ResponseChoice(
                  label: mode.label,
                  selected: mode == _mode,
                  onSelected: !_saving && initial.allowedModes.contains(mode)
                      ? (_) => setState(() => _mode = mode)
                      : null,
                ),
            ],
          ),
        if (initial.maxThinkingEffort case final max?) ...[
          const SizedBox(height: 12),
          Divider(height: 1, color: context.appBorder),
          const SizedBox(height: 12),
          const _SectionTitle('Tingkat penalaran'),
          Text(
            'Penalaran lebih dalam bisa memperlambat respons.',
            style: context.appTheme.textTheme.bodySmall?.copyWith(
              color: context.appMuted,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 2,
            children: [
              for (final effort in AiThinkingEffort.values.take(max.index + 1))
                _ResponseChoice(
                  label: effort.label,
                  selected: effort == _effort,
                  onSelected: _saving
                      ? null
                      : (_) => setState(() => _effort = effort),
                ),
            ],
          ),
        ],
      ],
    ),
  );

  InputDecoration _decoration(BuildContext context, {required String hint}) =>
      InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: context.appMuted),
        counterText: '',
        filled: true,
        fillColor: context.appSurfaceAlt,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: context.appBorder),
        ),
      );

  Widget _buildFooter(BuildContext context, AiAssistantPreferences initial) =>
      Column(
        children: [
          Divider(height: 1, color: context.appBorder),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        style: TextStyle(color: context.appDanger),
                      ),
                    ),
                  ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    disabledBackgroundColor: context.appSubtle,
                    disabledForegroundColor: context.appMuted,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed:
                      _saving || (_changes(initial).isEmpty && !_modeChanged)
                      ? null
                      : _save,
                  icon: _saving
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_rounded, size: 20),
                  label: Text(_saving ? 'Menyimpan…' : 'Simpan pengaturan'),
                ),
              ],
            ),
          ),
        ],
      );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.detail});

  final String text;
  final String? detail;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        Text(
          text,
          style: context.appTheme.textTheme.titleSmall?.copyWith(
            color: context.appText,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (detail case final detail?)
          Text(
            detail,
            style: context.appTheme.textTheme.bodySmall?.copyWith(
              color: context.appMuted,
            ),
          ),
      ],
    ),
  );
}

class _ResponseChoice extends StatelessWidget {
  const _ResponseChoice({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool>? onSelected;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    label: Text(label),
    selected: selected,
    onSelected: onSelected,
    backgroundColor: context.appSurface,
    selectedColor: context.appPrimarySoft,
    checkmarkColor: context.appOnPrimarySoft,
    labelStyle: TextStyle(
      color: selected ? context.appOnPrimarySoft : context.appText,
      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
    ),
    side: BorderSide(color: selected ? context.appPrimary : context.appBorder),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
  );
}

class _ToneOption extends StatelessWidget {
  const _ToneOption({
    required this.tone,
    required this.selected,
    required this.onTap,
  });

  final AiAssistantTone tone;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? context.appOnPrimarySoft : context.appText;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? context.appPrimarySoft : context.appSurfaceAlt,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? context.appPrimary : context.appBorder,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                  size: 16,
                  color: selected ? foreground : context.appMuted,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tone.label,
                        style: context.appTheme.textTheme.labelLarge?.copyWith(
                          color: foreground,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        tone.description,
                        style: TextStyle(color: context.appMuted, fontSize: 12),
                      ),
                    ],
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
