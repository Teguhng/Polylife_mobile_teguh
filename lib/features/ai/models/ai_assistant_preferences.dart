enum AiAssistantTone {
  friendlyPeer('friendly_peer', 'Sahabat mahasiswa', 'Hangat dan suportif'),
  casual('casual', 'Santai', 'Akrab dan langsung'),
  formal('formal', 'Formal', 'Rapi dan terstruktur'),
  strictCoach('strict_coach', 'Mentor disiplin', 'Tegas dan fokus');

  const AiAssistantTone(this.value, this.label, this.description);

  final String value;
  final String label;
  final String description;
}

enum AiResponseMode {
  standard('default', 'Default'),
  eco('eco', 'Eco');

  const AiResponseMode(this.value, this.label);

  final String value;
  final String label;

  static AiResponseMode? parse(Object? value) =>
      values.where((mode) => mode.value == value).firstOrNull;
}

enum AiThinkingEffort {
  off('Off'),
  low('Low'),
  high('High'),
  max('Max');

  const AiThinkingEffort(this.label);

  final String label;

  String get description => switch (this) {
    off => 'Respons paling cepat untuk percakapan ringan.',
    low => 'Penalaran singkat untuk tugas sederhana.',
    high => 'Seimbang untuk sebagian besar tugas agentic.',
    max => 'Penalaran terdalam dengan waktu respons lebih lama.',
  };

  bool exceeds(AiThinkingEffort max) => index > max.index;

  AiThinkingEffort clampTo(AiThinkingEffort max) => exceeds(max) ? max : this;

  static AiThinkingEffort? parse(Object? value) =>
      values.where((effort) => effort.name == value).firstOrNull;
}

class AiAssistantPreferences {
  const AiAssistantPreferences({
    required this.name,
    required this.tone,
    required this.instructions,
    required this.allowedModes,
    required this.defaultMode,
    required this.thinkingEffort,
    required this.maxThinkingEffort,
  });

  static const _sentinel = Object();

  factory AiAssistantPreferences.fromJson(Map<String, dynamic> json) {
    final name = json['assistant_name'];
    final tone = AiAssistantTone.values
        .where((tone) => tone.value == json['personality_tone'])
        .firstOrNull;
    final rawModes = json['allowed_modes'];
    final modes = rawModes is List
        ? rawModes.map(AiResponseMode.parse).nonNulls.toSet()
        : <AiResponseMode>{};
    final defaultMode = AiResponseMode.parse(json['default_mode']);
    if (name is! String ||
        name.trim().isEmpty ||
        tone == null ||
        defaultMode == null ||
        !modes.contains(defaultMode)) {
      throw const FormatException('Pengaturan asisten tidak valid.');
    }

    return AiAssistantPreferences(
      name: name,
      tone: tone,
      instructions: json['custom_instructions'] as String?,
      allowedModes: Set.unmodifiable(modes),
      defaultMode: defaultMode,
      thinkingEffort: AiThinkingEffort.parse(json['thinking_effort']),
      maxThinkingEffort: AiThinkingEffort.parse(json['max_thinking_effort']),
    );
  }

  final String name;
  final AiAssistantTone tone;
  final String? instructions;
  final Set<AiResponseMode> allowedModes;
  final AiResponseMode defaultMode;
  final AiThinkingEffort? thinkingEffort;
  final AiThinkingEffort? maxThinkingEffort;

  AiThinkingEffort? get effectiveThinkingEffort {
    final max = maxThinkingEffort;
    if (max == null) return null;
    final current = thinkingEffort;
    if (current == null) return AiThinkingEffort.low.clampTo(max);
    return current.clampTo(max);
  }

  AiAssistantPreferences copyWith({
    String? name,
    AiAssistantTone? tone,
    Object? instructions = _sentinel,
    Set<AiResponseMode>? allowedModes,
    AiResponseMode? defaultMode,
    Object? thinkingEffort = _sentinel,
    Object? maxThinkingEffort = _sentinel,
  }) => AiAssistantPreferences(
    name: name ?? this.name,
    tone: tone ?? this.tone,
    instructions: identical(instructions, _sentinel)
        ? this.instructions
        : instructions as String?,
    allowedModes: allowedModes ?? this.allowedModes,
    defaultMode: defaultMode ?? this.defaultMode,
    thinkingEffort: identical(thinkingEffort, _sentinel)
        ? this.thinkingEffort
        : thinkingEffort as AiThinkingEffort?,
    maxThinkingEffort: identical(maxThinkingEffort, _sentinel)
        ? this.maxThinkingEffort
        : maxThinkingEffort as AiThinkingEffort?,
  );
}
