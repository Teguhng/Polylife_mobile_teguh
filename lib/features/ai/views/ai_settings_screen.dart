import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';

import '../models/ai_settings.dart';
import '../services/ai_chat_service.dart';

final aiSettingsProvider = FutureProvider.autoDispose.family<AiSettings, int>(
  (ref, userId) => AiChatService().settings(),
);

class AiSettingsScreen extends ConsumerWidget {
  const AiSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(userProvider.select((user) => user?.id));
    final provider = userId == null ? null : aiSettingsProvider(userId);
    final settings = provider == null ? null : ref.watch(provider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pengaturan AI'),
        actions: [
          if (provider != null)
            IconButton(
              tooltip: 'Muat ulang',
              onPressed: settings!.isLoading
                  ? null
                  : () => ref.invalidate(provider),
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child:
            settings?.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, stackTrace) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 12,
                    children: [
                      const Icon(Icons.cloud_off_outlined),
                      const Text(
                        'Pengaturan AI belum bisa dimuat.',
                        textAlign: TextAlign.center,
                      ),
                      OutlinedButton(
                        onPressed: () => ref.invalidate(provider!),
                        child: const Text('Coba lagi'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (data) => _SettingsContent(
                settings: data,
                onRefresh: () async {
                  if (!ref.read(provider!).isLoading) {
                    ref.invalidate(provider);
                  }
                  try {
                    await ref.read(provider.future);
                  } catch (_) {
                    // The provider reports the error in the screen above.
                  }
                },
              ),
            ) ??
            const Center(child: Text('Masuk untuk melihat pengaturan AI.')),
      ),
    );
  }
}

class _SettingsContent extends StatelessWidget {
  const _SettingsContent({required this.settings, required this.onRefresh});

  final AiSettings settings;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: RefreshIndicator(
          onRefresh: onRefresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              _SettingsCard(
                title: 'Paket AI aktif',
                icon: Icons.auto_awesome_outlined,
                children: [
                  Text(
                    settings.planName,
                    style: context.appTheme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (settings.sourceLabel case final source?)
                    _SettingRow(label: 'Sumber akses', value: source),
                  if (settings.startsAt case final startsAt?)
                    _SettingRow(label: 'Mulai berlaku', value: _date(startsAt)),
                  if (settings.endsAt case final endsAt?)
                    _SettingRow(label: 'Berlaku sampai', value: _date(endsAt)),
                ],
              ),
              const SizedBox(height: 14),
              _SettingsCard(
                title: 'Kuota pemakaian',
                icon: Icons.data_usage_rounded,
                children: [
                  if (settings.bypassLimits)
                    const Text('Paket ini memiliki akses tanpa batas kuota.')
                  else if (settings.quotas.isEmpty)
                    const Text('Data batas kuota belum tersedia.')
                  else
                    for (final quota in settings.quotas) _QuotaDetails(quota),
                ],
              ),
              const SizedBox(height: 14),
              _ResetBankCard(bank: settings.resetBank),
              const SizedBox(height: 14),
              _SettingsCard(
                title: 'Parameter AI',
                icon: Icons.tune_rounded,
                children: [
                  _SettingRow(
                    label: 'Mode bawaan',
                    value: _modeLabel(settings.defaultMode),
                  ),
                  _SettingRow(
                    label: 'Mode yang tersedia',
                    value: settings.allowedModes.isEmpty
                        ? '—'
                        : settings.allowedModes.map(_modeLabel).join(', '),
                  ),
                  _SettingRow(
                    label: 'Thinking maksimal',
                    value: settings.maxThinkingEffort ?? '—',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuotaDetails extends StatelessWidget {
  const _QuotaDetails(this.quota);

  final AiUsageQuota quota;

  @override
  Widget build(BuildContext context) {
    final usedPercent = (quota.usedFraction * 100).round();
    final remainingPercent = 100 - usedPercent;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        _SettingRow(label: quota.label, value: 'Sisa $remainingPercent%'),
        _ProgressBar(value: quota.usedFraction, label: quota.label),
        Text(
          'Terpakai $usedPercent%',
          style: TextStyle(color: context.appMuted),
        ),
        if (quota.resetsAt case final reset?)
          Text(
            'Reset ${_date(reset)}',
            style: TextStyle(color: context.appMuted),
          ),
      ],
    );
  }
}

class _ResetBankCard extends StatelessWidget {
  const _ResetBankCard({required this.bank});

  final AiResetBankSummary? bank;

  @override
  Widget build(BuildContext context) {
    final bank = this.bank;
    return _SettingsCard(
      title: 'Bank Reset',
      icon: Icons.savings_outlined,
      children: [
        if (bank == null)
          const Text('Data Bank Reset belum tersedia dari server.')
        else if (!bank.enabled)
          const Text('Bank Reset belum aktif untuk akun ini.')
        else ...[
          if (bank.sourceWindowLabel case final source?)
            _SettingRow(label: 'Sumber tabungan', value: source),
          if (bank.capacityPercent case final percent?) ...[
            _SettingRow(label: 'Kapasitas terisi', value: '$percent%'),
            _ProgressBar(value: percent / 100, label: 'Kapasitas Bank Reset'),
          ],
          if (bank.availableTickets case final tickets?)
            _SettingRow(
              label: 'Tiket tersedia',
              value: _numberFormat.format(tickets),
            ),
          for (final checkpoint in bank.checkpoints)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                _SettingRow(
                  label: checkpoint.title,
                  value: checkpoint.progressPercent == null
                      ? '—'
                      : '${checkpoint.progressPercent}%',
                ),
                if (checkpoint.canClaim)
                  Text(
                    'Siap diklaim',
                    style: TextStyle(color: context.appSuccess),
                  )
                else if (checkpoint.cooldownUntil case final until?)
                  Text(
                    'Klaim tersedia kembali $until',
                    style: TextStyle(color: context.appMuted),
                  ),
              ],
            ),
        ],
      ],
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.appBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Row(
            spacing: 10,
            children: [
              Icon(icon, size: 20, color: context.appPrimary),
              Expanded(
                child: Text(
                  title,
                  style: context.appTheme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          ...children,
        ],
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: 12,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(label, style: TextStyle(color: context.appMuted)),
        ),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.value, required this.label});

  final double value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return LinearProgressIndicator(
      value: value,
      minHeight: 5,
      borderRadius: BorderRadius.circular(8),
      backgroundColor: context.appSubtle,
      semanticsLabel: label,
    );
  }
}

final _numberFormat = NumberFormat.decimalPattern('id_ID');
final _dateFormat = DateFormat('dd MMM y, HH:mm', 'id_ID');

String _date(DateTime date) => _dateFormat.format(date.toLocal());

String _modeLabel(String? mode) => switch (mode) {
  'eco' => 'Eco',
  'default' => 'Default',
  null => '—',
  _ => mode,
};
