import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';

import '../models/ai_chat_models.dart';

class AiProcessAccordion extends StatefulWidget {
  const AiProcessAccordion({
    super.key,
    required this.process,
    this.initiallyExpanded = false,
    this.onExpandedChanged,
  });

  final AiRunProcess process;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpandedChanged;

  @override
  State<AiProcessAccordion> createState() => _AiProcessAccordionState();
}

class _AiProcessAccordionState extends State<AiProcessAccordion> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  void didUpdateWidget(covariant AiProcessAccordion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initiallyExpanded != oldWidget.initiallyExpanded) {
      _expanded = widget.initiallyExpanded;
    }
  }

  void _toggle() {
    final next = !_expanded;
    setState(() {
      _expanded = next;
    });
    widget.onExpandedChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.process.hasSteps) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: _toggle,
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 38),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        widget.process.summaryLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: context.appText,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: context.appMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ClipRect(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _expanded
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
                      child: _ProcessStepsList(steps: widget.process.steps),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProcessStepsList extends StatelessWidget {
  const _ProcessStepsList({required this.steps});

  final List<AiProcessStep> steps;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: context.appBorder, width: 1.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < steps.length; i++) ...[
              if (i != 0) const SizedBox(height: 10),
              _ProcessStepRow(step: steps[i]),
            ],
          ],
        ),
      ),
    );
  }
}

class _ProcessStepRow extends StatelessWidget {
  const _ProcessStepRow({required this.step});

  final AiProcessStep step;

  @override
  Widget build(BuildContext context) {
    final typeLabel = step.isToolCall ? 'Aktivitas alat' : 'Pemrosesan AI';
    final durationLabel = step.durationMs != null
        ? ' · ${math.max(1, (step.durationMs! / 1000).round())} dtk'
        : '';
    final statusLabel = step.isFailed
        ? 'Gagal'
        : step.isRunning
        ? 'Berjalan'
        : 'Selesai';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: SizedBox(
            width: 18,
            height: 18,
            child: Center(
              child: step.isToolCall
                  ? Icon(
                      step.isClientScript
                          ? Icons.terminal_rounded
                          : Icons.build_outlined,
                      size: 15,
                      color: step.isFailed
                          ? context.appDanger
                          : context.appMuted,
                    )
                  : Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: context.appSurface,
                        border: Border.all(
                          color: step.isFailed
                              ? context.appDanger
                              : context.appBorder,
                          width: 1.5,
                        ),
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                step.label,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.38,
                  fontWeight: FontWeight.w500,
                  color: step.isFailed ? context.appDanger : context.appText,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '$typeLabel$durationLabel · $statusLabel',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: context.appMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
