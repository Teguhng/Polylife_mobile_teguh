class AiSettings {
  const AiSettings._({
    required this.planName,
    required this.sourceLabel,
    required this.startsAt,
    required this.endsAt,
    required this.bypassLimits,
    required this.quotas,
    required this.resetBank,
    required this.defaultMode,
    required this.allowedModes,
    required this.maxThinkingEffort,
  });

  factory AiSettings.fromJson(Map<String, dynamic> json) {
    final plan = json['entitlement'];
    if (plan is! Map<String, dynamic>) {
      throw const FormatException('Ringkasan paket AI tidak tersedia.');
    }
    final planName = _text(plan['plan_name']);
    if (planName == null) {
      throw const FormatException('Nama paket AI tidak tersedia.');
    }

    final bypassLimits = plan['bypass_limits'] == true;
    final quotas = <AiUsageQuota>[];

    void addQuota(String period, String label, {String unit = 'token'}) {
      final limit = plan['${period}_${unit}_limit'];
      final used = plan['${period}_${unit}s_used'];
      if (limit is! int || limit < 0 || used is! int || used < 0) return;
      quotas.add(
        AiUsageQuota._(
          label: label,
          usedFraction: limit == 0 ? 1 : (used / limit).clamp(0, 1),
          resetsAt: _date(plan['${period}_resets_at']),
        ),
      );
    }

    if (!bypassLimits) {
      addQuota('five_hour', 'Sesi 5 jam');
      addQuota('weekly', 'Mingguan');
      // When a weekly limit is present, billing enforces the weekly window.
      if (plan['weekly_token_limit'] == null) addQuota('monthly', 'Bulanan');
      addQuota('daily', 'Chat harian', unit: 'chat');
      addQuota('daily', 'Token harian');
      addQuota('cycle', 'Siklus paket');
    }

    final bank = json['reset_bank'];
    final allowedModes = plan['allowed_modes'];
    return AiSettings._(
      planName: planName,
      sourceLabel: _text(plan['source_label']),
      startsAt: _date(plan['starts_at']),
      endsAt: _date(plan['ends_at']),
      bypassLimits: bypassLimits,
      quotas: List.unmodifiable(quotas),
      resetBank: bank is Map<String, dynamic>
          ? AiResetBankSummary._fromJson(bank)
          : null,
      defaultMode: _text(plan['default_mode']),
      allowedModes: allowedModes is List
          ? List.unmodifiable(allowedModes.map(_text).whereType<String>())
          : const [],
      maxThinkingEffort:
          _text(plan['max_thinking_effort_label']) ??
          _text(plan['max_thinking_effort']),
    );
  }

  final String planName;
  final String? sourceLabel;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final bool bypassLimits;
  final List<AiUsageQuota> quotas;
  final AiResetBankSummary? resetBank;
  final String? defaultMode;
  final List<String> allowedModes;
  final String? maxThinkingEffort;
}

class AiUsageQuota {
  const AiUsageQuota._({
    required this.label,
    required this.usedFraction,
    required this.resetsAt,
  });

  final String label;
  final double usedFraction;
  final DateTime? resetsAt;
}

class AiResetBankSummary {
  const AiResetBankSummary._({
    required this.enabled,
    required this.sourceWindowLabel,
    required this.capacityPercent,
    required this.availableTickets,
    required this.checkpoints,
  });

  factory AiResetBankSummary._fromJson(Map<String, dynamic> json) {
    final checkpoints = json['checkpoints'];
    return AiResetBankSummary._(
      enabled: json['enabled'] == true,
      sourceWindowLabel: _text(json['source_window_label']),
      capacityPercent: _percent(json['cap_pct']),
      availableTickets: _number(json['available_total'])?.toInt(),
      checkpoints: checkpoints is List
          ? List.unmodifiable(
              checkpoints.whereType<Map<String, dynamic>>().map(
                AiResetCheckpoint._fromJson,
              ),
            )
          : const [],
    );
  }

  final bool enabled;
  final String? sourceWindowLabel;
  final int? capacityPercent;
  final int? availableTickets;
  final List<AiResetCheckpoint> checkpoints;
}

class AiResetCheckpoint {
  const AiResetCheckpoint._({
    required this.title,
    required this.progressPercent,
    required this.canClaim,
    required this.cooldownUntil,
  });

  factory AiResetCheckpoint._fromJson(Map<String, dynamic> json) =>
      AiResetCheckpoint._(
        title: _text(json['title']) ?? 'Checkpoint',
        progressPercent: _percent(json['progress_pct']),
        canClaim: json['can_claim'] == true,
        cooldownUntil: _text(json['cooldown_until_label']),
      );

  final String title;
  final int? progressPercent;
  final bool canClaim;
  final String? cooldownUntil;
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

num? _number(Object? value) =>
    value is num && value.isFinite && value >= 0 ? value : null;

int? _percent(Object? value) => _number(value)?.toInt().clamp(0, 100);
