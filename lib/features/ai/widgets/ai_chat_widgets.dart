import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';

import '../models/ai_assistant_preferences.dart';
import '../models/ai_chat_models.dart';
import '../services/ai_chat_service.dart';
import '../services/ai_thinking_sync.dart';
import 'ai_process_accordion.dart';
import 'ai_reply_markdown.dart';

class PolyBotMark extends StatelessWidget {
  const PolyBotMark({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * .32),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            context.appPrimary,
            Color.lerp(context.appPrimary, const Color(0xFF312E81), .58)!,
          ],
        ),
      ),
      child: Icon(
        Icons.auto_awesome_rounded,
        size: size * .58,
        color: Colors.white,
      ),
    ),
  );
}

class AiChatWelcome extends StatelessWidget {
  const AiChatWelcome({
    super.key,
    required this.onSelect,
    this.prompt = AiWelcomePrompt.fallback,
  });

  final ValueChanged<String> onSelect;
  final AiWelcomePrompt prompt;

  @override
  Widget build(BuildContext context) {
    final isCompactWidth = MediaQuery.sizeOf(context).width < 360;
    final suggestions = [
      (
        Icons.calendar_month_outlined,
        context.appPrimary,
        context.appPrimarySoft,
        'Cek jadwal kuliah',
        'Apa jadwal kuliah saya berikutnya?',
      ),
      (
        Icons.checklist_rounded,
        context.appSuccess,
        context.appSuccessSoft,
        'Urutkan tugas saya',
        'Bantu urutkan tugas saya berdasarkan tenggat terdekat.',
      ),
      (
        Icons.account_balance_wallet_outlined,
        context.appWarning,
        context.appWarningSoft,
        'Ringkas pengeluaran',
        'Ringkas pengeluaran saya bulan ini.',
      ),
    ];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const PolyBotMark(size: 54),
              const SizedBox(height: 18),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, animation) =>
                    FadeTransition(opacity: animation, child: child),
                child: Align(
                  key: ValueKey('${prompt.key}:${prompt.text}'),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    prompt.text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isCompactWidth ? 28 : 32,
                      height: 1.13,
                      letterSpacing: -1.0,
                      fontWeight: FontWeight.w800,
                      color: context.appText,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              Material(
                color: context.appSurface,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(color: context.appBorder),
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < suggestions.length; i++) ...[
                      if (i != 0)
                        Divider(
                          height: 1,
                          indent: 64,
                          color: context.appBorder,
                        ),
                      InkWell(
                        onTap: () => onSelect(suggestions[i].$5),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: suggestions[i].$3,
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Icon(
                                  suggestions[i].$1,
                                  color: suggestions[i].$2,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  suggestions[i].$4,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: context.appText,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.north_west_rounded,
                                size: 16,
                                color: context.appMuted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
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

class AiUserMessage extends StatelessWidget {
  const AiUserMessage({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 42, bottom: 18),
    child: Align(
      alignment: Alignment.centerRight,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            context.appPrimary.withValues(
              alpha: context.isDarkMode ? .22 : .12,
            ),
            context.appSurface,
          ),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(20),
            bottomRight: Radius.circular(6),
          ),
        ),
        child: SelectableText(
          text,
          style: TextStyle(fontSize: 16, height: 1.45, color: context.appText),
        ),
      ),
    ),
  );
}

class AiChatReply extends StatelessWidget {
  const AiChatReply({
    super.key,
    this.text,
    this.process,
    this.assistantName = 'PolyBot',
    this.processInitiallyExpanded = false,
    this.onProcessExpandedChanged,
  });

  final String? text;
  final AiRunProcess? process;
  final String assistantName;
  final bool processInitiallyExpanded;
  final ValueChanged<bool>? onProcessExpandedChanged;

  @override
  Widget build(BuildContext context) {
    final activeProcess = process;
    final hasSteps = activeProcess != null && activeProcess.hasSteps;
    final waitingLabel = activeProcess?.phase == 'queued'
        ? 'Menunggu proses AI…'
        : 'Sedang menyiapkan jawaban…';

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const PolyBotMark(size: 23),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  assistantName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.appText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (hasSteps)
            AiProcessAccordion(
              process: activeProcess,
              initiallyExpanded: processInitiallyExpanded,
              onExpandedChanged: onProcessExpandedChanged,
            ),
          if (text != null)
            AiReplyMarkdown(source: text!)
          else
            Row(
              children: [
                SizedBox.square(
                  dimension: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.appPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    waitingLabel,
                    style: TextStyle(color: context.appMuted, fontSize: 14),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class AiChatComposer extends StatefulWidget {
  const AiChatComposer({
    super.key,
    required this.controller,
    required this.focus,
    required this.enabled,
    required this.onSend,
    this.thinkingSync,
    this.assistantName = 'PolyBot',
    this.playIntroGlow = true,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool enabled;
  final VoidCallback onSend;
  final AiThinkingSyncController? thinkingSync;
  final String assistantName;
  final bool playIntroGlow;

  @override
  State<AiChatComposer> createState() => _AiChatComposerState();
}

class _AiChatComposerState extends State<AiChatComposer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glowController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final Animation<double> _glowAnimation = CurvedAnimation(
    parent: _glowController,
    curve: Curves.easeInOut,
  );
  bool _introPulseActive = false;

  @override
  void initState() {
    super.initState();
    _glowController.addStatusListener(_handleGlowStatus);
    widget.thinkingSync?.addListener(_onThinkingSyncChanged);
    if (widget.playIntroGlow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _introPulseActive = true;
        _syncGlowTarget();
      });
    } else {
      _syncGlowTarget();
    }
  }

  @override
  void didUpdateWidget(covariant AiChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.thinkingSync != widget.thinkingSync) {
      oldWidget.thinkingSync?.removeListener(_onThinkingSyncChanged);
      widget.thinkingSync?.addListener(_onThinkingSyncChanged);
      _syncGlowTarget();
    }
  }

  @override
  void dispose() {
    widget.thinkingSync?.removeListener(_onThinkingSyncChanged);
    _glowController.removeStatusListener(_handleGlowStatus);
    _glowController.dispose();
    super.dispose();
  }

  void _handleGlowStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _introPulseActive) {
      _introPulseActive = false;
      _syncGlowTarget();
    }
  }

  void _onThinkingSyncChanged() {
    if (!mounted) return;
    _syncGlowTarget();
  }

  void _syncGlowTarget() {
    final active =
        _introPulseActive || (widget.thinkingSync?.isGlowActive ?? false);
    if (active) {
      if (_glowController.status != AnimationStatus.forward &&
          _glowController.status != AnimationStatus.completed) {
        _glowController.forward();
      }
    } else {
      if (_glowController.status != AnimationStatus.reverse &&
          _glowController.status != AnimationStatus.dismissed) {
        _glowController.reverse();
      }
    }
  }

  Future<void> _openThinkingPicker(AiThinkingSyncController sync) async {
    widget.focus.unfocus();
    sync.setInteracting(true);
    try {
      await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        backgroundColor: context.appSurface,
        constraints: const BoxConstraints(maxWidth: 520),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (sheetContext) => _AiThinkingPickerSheet(
          sync: sync,
          assistantName: widget.assistantName,
        ),
      );
    } finally {
      sync.setInteracting(false);
    }
  }

  Widget _buildInputField(
    BuildContext context, {
    required EdgeInsetsGeometry contentPadding,
  }) => TextField(
    controller: widget.controller,
    focusNode: widget.focus,
    minLines: 1,
    maxLines: 4,
    textInputAction: TextInputAction.newline,
    keyboardType: TextInputType.multiline,
    textCapitalization: TextCapitalization.sentences,
    style: TextStyle(fontSize: 16, height: 1.4, color: context.appText),
    decoration: InputDecoration(
      hintText: 'Tanya ${widget.assistantName}…',
      hintStyle: TextStyle(color: context.appMuted),
      isCollapsed: true,
      filled: false,
      contentPadding: contentPadding,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
    ),
  );

  Widget _buildSendButton(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: widget.controller,
        builder: (_, value, _) {
          final canSend = widget.enabled && value.text.trim().isNotEmpty;
          return IconButton.filled(
            tooltip: 'Kirim pesan',
            onPressed: canSend ? widget.onSend : null,
            style: IconButton.styleFrom(
              backgroundColor: context.appPrimary,
              foregroundColor: context.appScheme.onPrimary,
              disabledBackgroundColor: context.appSubtle,
              disabledForegroundColor: context.appMuted,
            ),
            icon: const Icon(Icons.arrow_upward_rounded, size: 22),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final thinkingSync = widget.thinkingSync;
    final glowListenables = <Listenable>[
      widget.focus,
      _glowAnimation,
      ?thinkingSync,
    ];

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: context.appSurface,
        border: Border(top: BorderSide(color: context.appBorder)),
      ),
      child: SafeArea(
        top: false,
        left: false,
        right: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
              child: AnimatedBuilder(
                animation: Listenable.merge(glowListenables),
                builder: (context, _) {
                  final glow = _glowAnimation.value;
                  final focused = widget.focus.hasFocus;
                  final baseBorder = focused
                      ? context.appPrimary
                      : context.appBorder;
                  final glowPurple = Color.lerp(
                    context.appPrimary,
                    const Color(0xFFA78BFA),
                    context.isDarkMode ? 0.54 : 0.36,
                  )!;
                  final borderColor = glow > 0
                      ? Color.lerp(baseBorder, glowPurple, glow)!
                      : baseBorder;
                  final borderWidth = (focused ? 1.5 : 1.0) + (0.65 * glow);
                  final showThinking =
                      thinkingSync != null && thinkingSync.isAvailable;

                  return DecoratedBox(
                    decoration: BoxDecoration(
                      color: context.appSurfaceAlt,
                      borderRadius: BorderRadius.circular(25),
                      border: Border.all(color: borderColor, width: borderWidth),
                      boxShadow: glow > 0.005
                          ? [
                              BoxShadow(
                                color: glowPurple.withValues(
                                  alpha:
                                      (context.isDarkMode ? 0.38 : 0.28) * glow,
                                ),
                                blurRadius: 14 * glow,
                                spreadRadius: 1.5 * glow,
                              ),
                            ]
                          : null,
                    ),
                    child: showThinking
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(14, 6, 4, 4),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(right: 10),
                                  child: _buildInputField(
                                    context,
                                    contentPadding: const EdgeInsets.symmetric(
                                      vertical: 8,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: _ThinkingEffortPill(
                                          effort: thinkingSync.currentEffort!,
                                          active: thinkingSync.isGlowActive,
                                          enabled: widget.enabled,
                                          onTap: () =>
                                              _openThinkingPicker(thinkingSync),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    _buildSendButton(context),
                                  ],
                                ),
                              ],
                            ),
                          )
                        : Padding(
                            padding: const EdgeInsets.fromLTRB(16, 3, 3, 3),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Expanded(
                                  child: _buildInputField(
                                    context,
                                    contentPadding: const EdgeInsets.symmetric(
                                      vertical: 13,
                                    ),
                                  ),
                                ),
                                _buildSendButton(context),
                              ],
                            ),
                          ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ThinkingEffortPill extends StatelessWidget {
  const _ThinkingEffortPill({
    required this.effort,
    required this.active,
    required this.enabled,
    required this.onTap,
  });

  final AiThinkingEffort effort;
  final bool active;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final background = active ? context.appPrimarySoft : context.appSurface;
    final borderColor = active ? context.appPrimary : context.appBorder;
    final foreground = active ? context.appOnPrimarySoft : context.appText;

    return Semantics(
      button: true,
      label: 'Atur tingkat penalaran, saat ini ${effort.label}',
      child: Material(
        color: background,
        shape: StadiumBorder(side: BorderSide(color: borderColor)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 34),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.psychology_outlined,
                    size: 15,
                    color: active ? foreground : context.appMuted,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      'Penalaran · ${effort.label}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: foreground,
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: active ? foreground : context.appMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AiThinkingPickerSheet extends StatelessWidget {
  const _AiThinkingPickerSheet({
    required this.sync,
    required this.assistantName,
  });

  final AiThinkingSyncController sync;
  final String assistantName;

  String _lockedHintFor(AiThinkingEffort effort) => switch (effort) {
    AiThinkingEffort.off => 'Tersedia untuk semua paket',
    AiThinkingEffort.low => 'Tersedia di paket lebih tinggi',
    AiThinkingEffort.high => 'Tersedia di paket Plus',
    AiThinkingEffort.max => 'Tersedia di paket Pro',
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final maxEffort = sync.maxEffort ?? AiThinkingEffort.low;
        final currentEffort = sync.currentEffort ?? AiThinkingEffort.low;
        final upsellHint = switch (maxEffort) {
          AiThinkingEffort.max => null,
          AiThinkingEffort.high => 'Penalaran Max tersedia di paket Pro.',
          _ => 'Penalaran High tersedia di paket Plus, Max di paket Pro.',
        };

        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(260, MediaQuery.sizeOf(context).height * .78),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 10, 10),
                  child: Row(
                    children: [
                      const PolyBotMark(size: 32),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Tingkat penalaran',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: context.appText,
                              ),
                            ),
                            Text(
                              'Atur kedalaman analisis $assistantName.',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: context.appMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Tutup pemilih penalaran',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: context.appBorder),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < AiThinkingEffort.values.length; i++) ...[
                          if (i != 0) const SizedBox(height: 8),
                          _ThinkingTierCard(
                            effort: AiThinkingEffort.values[i],
                            selected:
                                AiThinkingEffort.values[i] == currentEffort,
                            unlocked:
                                !AiThinkingEffort.values[i].exceeds(maxEffort),
                            lockedHint: _lockedHintFor(
                              AiThinkingEffort.values[i],
                            ),
                            onTap: () {
                              sync.select(AiThinkingEffort.values[i]);
                              Navigator.of(context).pop();
                            },
                          ),
                        ],
                        if (upsellHint != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            upsellHint,
                            style: TextStyle(
                              fontSize: 12,
                              color: context.appMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ThinkingTierCard extends StatelessWidget {
  const _ThinkingTierCard({
    required this.effort,
    required this.selected,
    required this.unlocked,
    required this.lockedHint,
    required this.onTap,
  });

  final AiThinkingEffort effort;
  final bool selected;
  final bool unlocked;
  final String lockedHint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final background = !unlocked
        ? context.appSubtle.withValues(alpha: context.isDarkMode ? 0.55 : 0.7)
        : selected
        ? context.appPrimarySoft
        : context.appSurfaceAlt;
    final border = !unlocked
        ? context.appBorder
        : selected
        ? context.appPrimary
        : context.appBorder;
    final titleColor = !unlocked
        ? context.appMuted
        : selected
        ? context.appOnPrimarySoft
        : context.appText;

    return Semantics(
      button: unlocked,
      selected: selected,
      enabled: unlocked,
      child: Material(
        color: background,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: border),
        ),
        child: InkWell(
          onTap: unlocked ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    !unlocked
                        ? Icons.lock_outline_rounded
                        : selected
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 18,
                    color: !unlocked
                        ? context.appFaint
                        : selected
                        ? context.appOnPrimarySoft
                        : context.appMuted,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            effort.label,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: titleColor,
                            ),
                          ),
                          if (!unlocked)
                            Text(
                              lockedHint,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: context.appFaint,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        effort.description,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.35,
                          color: unlocked ? context.appMuted : context.appFaint,
                        ),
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

enum _HistoryAction { delete }

class AiHistorySheet extends StatefulWidget {
  const AiHistorySheet({
    super.key,
    required this.sessions,
    required this.activeId,
    required this.onDelete,
  });

  final List<Map<String, dynamic>> sessions;
  final int? activeId;
  final Future<void> Function(int sessionId) onDelete;

  @override
  State<AiHistorySheet> createState() => _AiHistorySheetState();
}

class _AiHistorySheetState extends State<AiHistorySheet> {
  late final _sessions = [...widget.sessions];
  int? _deletingId;
  String? _deleteError;

  Future<void> _confirmDelete(int id, String title) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('Hapus percakapan?'),
        content: Text('“$title” dan semua pesannya akan dihapus permanen.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: context.appDanger,
              foregroundColor: context.isDarkMode
                  ? context.appSurface
                  : Colors.white,
            ),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    setState(() {
      _deletingId = id;
      _deleteError = null;
    });
    try {
      await widget.onDelete(id);
      if (!mounted) return;
      setState(() => _sessions.removeWhere((row) => row['id'] == id));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _deleteError = switch (error) {
          TimeoutException() => 'Penghapusan belum terkonfirmasi. Coba lagi.',
          AiChatApiException(statusCode: 405) =>
            'Penghapusan riwayat belum tersedia di server ini.',
          _ => 'Percakapan belum bisa dihapus. Coba lagi.',
        };
      });
    } finally {
      if (mounted) setState(() => _deletingId = null);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _deletingId == null,
    child: SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .65,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text(
                'Riwayat percakapan',
                style: TextStyle(
                  color: context.appText,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (_deleteError case final error?)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(color: context.appDanger),
                  ),
                ),
              ),
            if (_sessions.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                child: Text(
                  'Belum ada percakapan.',
                  style: TextStyle(color: context.appMuted),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                  itemCount: _sessions.length,
                  itemBuilder: (_, index) {
                    final session = _sessions[index];
                    final id = (session['id'] as num?)?.toInt();
                    final selected = id != null && id == widget.activeId;
                    final rawTitle = session['title']?.toString().trim() ?? '';
                    final title = rawTitle.isEmpty ? 'Percakapan' : rawTitle;
                    return ListTile(
                      enabled: _deletingId == null,
                      selected: selected,
                      selectedTileColor: context.appPrimarySoft,
                      selectedColor: context.appOnPrimarySoft,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      leading: Icon(
                        selected
                            ? Icons.check_rounded
                            : Icons.chat_bubble_outline_rounded,
                        size: 20,
                      ),
                      title: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: id == null
                          ? null
                          : _deletingId == id
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                semanticsLabel: 'Menghapus percakapan',
                              ),
                            )
                          : PopupMenuButton<_HistoryAction>(
                              enabled: _deletingId == null,
                              tooltip: 'Opsi percakapan',
                              icon: const Icon(
                                Icons.more_vert_rounded,
                                size: 20,
                              ),
                              onSelected: (_) => _confirmDelete(id, title),
                              itemBuilder: (menuContext) => [
                                PopupMenuItem(
                                  value: _HistoryAction.delete,
                                  child: Row(
                                    spacing: 10,
                                    children: [
                                      Icon(
                                        Icons.delete_outline_rounded,
                                        color: menuContext.appDanger,
                                        size: 20,
                                      ),
                                      Flexible(
                                        child: Text(
                                          'Hapus percakapan',
                                          style: TextStyle(
                                            color: menuContext.appDanger,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                      onTap: _deletingId == null
                          ? () => Navigator.of(context).pop(session)
                          : null,
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class AiUpgradeNotice extends StatelessWidget {
  const AiUpgradeNotice({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 720),
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: context.appPrimary.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.appPrimary.withValues(alpha: .28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.workspace_premium_outlined,
            color: context.appPrimary,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  message,
                  style: TextStyle(
                    color: context.appText,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Kelola atau tingkatkan paket AI Anda melalui web PolyLife.',
                  style: TextStyle(color: context.appMuted, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
