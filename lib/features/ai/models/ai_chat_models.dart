import 'dart:math' as math;

class AiWelcomePrompt {
  const AiWelcomePrompt({required this.key, required this.text});

  static const String defaultKey = 'default';
  static const String defaultText = 'Apa yang ingin kamu bereskan?';
  static const AiWelcomePrompt fallback = AiWelcomePrompt(
    key: defaultKey,
    text: defaultText,
  );

  final String key;
  final String text;

  bool get isDefault => key == defaultKey;

  String? get requestKey => isDefault ? null : key;

  static AiWelcomePrompt? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final nested = raw['welcome_prompt'];
    final source = nested is Map ? nested : raw;
    final rawText = source['text']?.toString().trim();
    if (rawText == null || rawText.isEmpty) return null;
    final rawKey = source['key']?.toString().trim();
    return AiWelcomePrompt(
      key: (rawKey == null || rawKey.isEmpty) ? defaultKey : rawKey,
      text: rawText,
    );
  }

  factory AiWelcomePrompt.fromJson(Map<String, dynamic> json) =>
      tryParse(json) ?? fallback;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiWelcomePrompt && other.key == key && other.text == text;

  @override
  int get hashCode => Object.hash(key, text);
}

class AiProcessStep {
  const AiProcessStep({
    required this.kind,
    required this.status,
    required this.label,
    this.executionMode,
    this.durationMs,
  });

  final String kind;
  final String status;
  final String label;
  final String? executionMode;
  final int? durationMs;

  bool get isToolCall => kind == 'tool_call';

  bool get isClientScript => executionMode == 'client_script';

  bool get isFailed => status == 'failed';

  bool get isRunning => status == 'running';

  static AiProcessStep? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final label = raw['label']?.toString().trim();
    if (label == null || label.isEmpty) return null;
    final kind = raw['kind']?.toString().trim();
    final status = raw['status']?.toString().trim();
    final mode = raw['execution_mode']?.toString().trim();
    final duration = (raw['duration_ms'] as num?)?.toInt();
    return AiProcessStep(
      kind: (kind == null || kind.isEmpty) ? 'thinking' : kind,
      status: (status == null || status.isEmpty) ? 'done' : status,
      label: label,
      executionMode: (mode == null || mode.isEmpty) ? null : mode,
      durationMs: duration != null && duration >= 0 ? duration : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiProcessStep &&
          other.kind == kind &&
          other.status == status &&
          other.label == label &&
          other.executionMode == executionMode &&
          other.durationMs == durationMs;

  @override
  int get hashCode => Object.hash(kind, status, label, executionMode, durationMs);
}

class AiRunProcess {
  const AiRunProcess({
    this.phase,
    this.durationMs,
    required this.steps,
  });

  final String? phase;
  final int? durationMs;
  final List<AiProcessStep> steps;

  bool get hasSteps => steps.isNotEmpty;

  int get scriptCount => steps.where((step) => step.isClientScript).length;

  int get failedScriptCount =>
      steps.where((step) => step.isClientScript && step.isFailed).length;

  String get summaryLabel {
    final buffer = StringBuffer('Proses AI');
    if (durationMs != null) {
      final seconds = math.max(1, (durationMs! / 1000).ceil());
      buffer.write(' · $seconds dtk');
    }
    if (scriptCount > 0) {
      buffer.write(' · $scriptCount skrip');
    }
    if (failedScriptCount > 0) {
      buffer.write(' · $failedScriptCount gagal');
    }
    return buffer.toString();
  }

  static AiRunProcess? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final rawPhase = raw['phase']?.toString().trim();
    final phase = (rawPhase == null || rawPhase.isEmpty) ? null : rawPhase;
    final rawDuration = (raw['duration_ms'] as num?)?.toInt();
    final durationMs =
        rawDuration != null && rawDuration >= 0 ? rawDuration : null;
    final rawSteps = raw['steps'];
    final parsedSteps = rawSteps is List
        ? rawSteps.map(AiProcessStep.tryParse).nonNulls.toList()
        : const <AiProcessStep>[];
    if (parsedSteps.isEmpty && phase == null) return null;
    return AiRunProcess(
      phase: phase,
      durationMs: durationMs,
      steps: List.unmodifiable(parsedSteps),
    );
  }
}

class AiChatMessage {
  const AiChatMessage({
    this.id,
    required this.role,
    required this.content,
    this.createdAt,
    this.process,
  });

  final int? id;
  final String role;
  final String content;
  final DateTime? createdAt;
  final AiRunProcess? process;

  bool get isUser => role == 'user';

  bool get isAssistant => role == 'assistant';

  factory AiChatMessage.fromJson(Map<String, dynamic> json) {
    final rawCreated = json['created_at']?.toString();
    return AiChatMessage(
      id: (json['id'] as num?)?.toInt(),
      role: json['role']?.toString() ?? 'assistant',
      content: json['content']?.toString() ?? '',
      createdAt: rawCreated != null ? DateTime.tryParse(rawCreated) : null,
      process: AiRunProcess.tryParse(json['process']),
    );
  }
}

class AiWorkspaceBootstrap {
  const AiWorkspaceBootstrap({
    required this.sessions,
    required this.welcomePrompt,
  });

  final List<Map<String, dynamic>> sessions;
  final AiWelcomePrompt welcomePrompt;
}
