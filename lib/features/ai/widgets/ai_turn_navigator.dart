import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';

class AiTurnEntry {
  const AiTurnEntry({
    required this.turnIndex,
    required this.messageIndex,
    required this.prompt,
    required this.anchorKey,
    this.createdAt,
  });

  final int turnIndex;
  final int messageIndex;
  final String prompt;
  final GlobalKey anchorKey;
  final DateTime? createdAt;
}

class AiTurnPill {
  const AiTurnPill({
    required this.index,
    required this.start,
    required this.end,
    required this.count,
  });

  final int index;
  final int start;
  final int end;
  final int count;
}

class AiTurnRailModel {
  const AiTurnRailModel({
    required this.totalTurns,
    required this.windowStart,
    required this.topPills,
    required this.dots,
    required this.bottomPills,
  });

  final int totalTurns;
  final int windowStart;
  final List<AiTurnPill> topPills;
  final List<int> dots;
  final List<AiTurnPill> bottomPills;

  bool get isVisible => totalTurns >= AiTurnNavigator.minTurns;

  int get visibleStart => dots.isEmpty ? 0 : dots.first;

  int get visibleEnd => dots.isEmpty ? -1 : dots.last;
}

List<AiTurnPill> _partitionPills({
  required int start,
  required int end,
  required int pillBatch,
  required int maxPills,
}) {
  final count = end - start + 1;
  if (count <= 0) return const [];
  final pillCount = math.min(maxPills, (count / pillBatch).ceil());
  final base = count ~/ pillCount;
  final remainder = count % pillCount;
  var cursor = start;
  final pills = <AiTurnPill>[];
  for (var i = 0; i < pillCount; i++) {
    final size = base + (i < remainder ? 1 : 0);
    pills.add(
      AiTurnPill(
        index: i,
        start: cursor,
        end: cursor + size - 1,
        count: size,
      ),
    );
    cursor += size;
  }
  return List.unmodifiable(pills);
}

AiTurnRailModel buildTurnRailModel(
  int totalTurns,
  int requestedWindowStart, {
  int maxVisibleDots = AiTurnNavigator.maxVisibleDots,
  int pillBatch = AiTurnNavigator.defaultPillBatch,
  int maxSidePills = AiTurnNavigator.maxSidePills,
}) {
  if (totalTurns <= 0) {
    return const AiTurnRailModel(
      totalTurns: 0,
      windowStart: 0,
      topPills: [],
      dots: [],
      bottomPills: [],
    );
  }
  if (totalTurns <= maxVisibleDots) {
    return AiTurnRailModel(
      totalTurns: totalTurns,
      windowStart: 0,
      topPills: const [],
      dots: List.unmodifiable([for (var i = 0; i < totalTurns; i++) i]),
      bottomPills: const [],
    );
  }

  final maxStart = totalTurns - maxVisibleDots;
  final windowStart = requestedWindowStart.clamp(0, maxStart);
  final windowEnd = windowStart + maxVisibleDots - 1;

  return AiTurnRailModel(
    totalTurns: totalTurns,
    windowStart: windowStart,
    topPills: _partitionPills(
      start: 0,
      end: windowStart - 1,
      pillBatch: pillBatch,
      maxPills: maxSidePills,
    ),
    dots: List.unmodifiable([
      for (var i = windowStart; i <= windowEnd; i++) i,
    ]),
    bottomPills: _partitionPills(
      start: windowEnd + 1,
      end: totalTurns - 1,
      pillBatch: pillBatch,
      maxPills: maxSidePills,
    ),
  );
}

Future<void> scrollToAiTurn({
  required ScrollController scrollController,
  required List<AiTurnEntry> turns,
  required int turnIndex,
  required int totalMessages,
  bool Function()? isMounted,
}) async {
  if (turnIndex < 0 || turnIndex >= turns.length) return;
  final turn = turns[turnIndex];
  final ctx = turn.anchorKey.currentContext;
  if (ctx != null && ctx.mounted) {
    await Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      alignment: 0.06,
    );
    return;
  }

  if (!scrollController.hasClients) return;
  final maxExtent = scrollController.position.maxScrollExtent;
  final denom = math.max(1, totalMessages - 1);
  final estimatedOffset = (maxExtent * (turn.messageIndex / denom)).clamp(
    0.0,
    maxExtent,
  );
  await scrollController.animateTo(
    estimatedOffset,
    duration: const Duration(milliseconds: 260),
    curve: Curves.easeOutCubic,
  );
  if (isMounted != null && !isMounted()) return;
  await WidgetsBinding.instance.endOfFrame;
  if (isMounted != null && !isMounted()) return;

  final resolvedCtx = turn.anchorKey.currentContext;
  if (resolvedCtx != null && resolvedCtx.mounted) {
    await Scrollable.ensureVisible(
      resolvedCtx,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      alignment: 0.06,
    );
  }
}

class AiTurnNavigator extends StatefulWidget {
  const AiTurnNavigator({
    super.key,
    required this.turns,
    required this.scrollController,
    required this.totalMessages,
    this.stageKey,
    this.onJumpToTurn,
    this.previewDuration = const Duration(milliseconds: 1600),
  });

  static const int minTurns = 3;
  static const int maxVisibleDots = 7;
  static const int defaultPillBatch = 5;
  static const int maxSidePills = 2;
  static const double railWidth = 20;
  static const double listRightPadding = 22;

  final List<AiTurnEntry> turns;
  final ScrollController scrollController;
  final int totalMessages;
  final GlobalKey? stageKey;
  final Future<void> Function(int turnIndex)? onJumpToTurn;
  final Duration previewDuration;

  @override
  State<AiTurnNavigator> createState() => _AiTurnNavigatorState();
}

class _AiTurnNavigatorState extends State<AiTurnNavigator> {
  final _trackKey = GlobalKey();
  final Map<String, GlobalKey> _itemKeys = {};

  int _windowStart = 0;
  int _activeTurnIndex = 0;
  int _lastTurnCount = 0;
  bool _userPinnedWindow = false;
  bool _isDragging = false;
  int? _previewTurnIndex;
  String? _previewRangeOverride;
  String? _previewSubtitleOverride;
  double _previewAnchorDy = 0;
  Timer? _hideTimer;
  bool _scrollSpyScheduled = false;

  @override
  void initState() {
    super.initState();
    _syncWindowForTurnCount(resetToLatest: true);
    widget.scrollController.addListener(_onScrollChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateActiveTurnFromScroll();
    });
  }

  @override
  void didUpdateWidget(covariant AiTurnNavigator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_onScrollChanged);
      widget.scrollController.addListener(_onScrollChanged);
    }
    if (widget.turns.length != _lastTurnCount) {
      final reset = _lastTurnCount < AiTurnNavigator.minTurns ||
          widget.turns.length < _lastTurnCount;
      _syncWindowForTurnCount(resetToLatest: reset || !_userPinnedWindow);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updateActiveTurnFromScroll();
      });
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    widget.scrollController.removeListener(_onScrollChanged);
    super.dispose();
  }

  void _syncWindowForTurnCount({required bool resetToLatest}) {
    final total = widget.turns.length;
    _lastTurnCount = total;
    if (total <= AiTurnNavigator.maxVisibleDots) {
      _windowStart = 0;
      _userPinnedWindow = false;
    } else {
      final maxStart = total - AiTurnNavigator.maxVisibleDots;
      if (resetToLatest) {
        _windowStart = maxStart;
      } else {
        _windowStart = _windowStart.clamp(0, maxStart);
      }
    }
    if (total == 0) {
      _activeTurnIndex = 0;
      _hidePreview();
    } else {
      _activeTurnIndex = _activeTurnIndex.clamp(0, total - 1);
    }
  }

  void _onScrollChanged() {
    if (!mounted || _isDragging || _scrollSpyScheduled) return;
    _scrollSpyScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollSpyScheduled = false;
      if (mounted) _updateActiveTurnFromScroll();
    });
  }

  void _updateActiveTurnFromScroll() {
    final total = widget.turns.length;
    if (total < AiTurnNavigator.minTurns || !widget.scrollController.hasClients) {
      return;
    }
    final position = widget.scrollController.position;
    if (!position.hasContentDimensions) return;

    int nextActive;
    if (position.maxScrollExtent <= 0 || position.extentAfter <= 48) {
      nextActive = total - 1;
    } else if (position.pixels <= 16) {
      nextActive = 0;
    } else {
      nextActive = _resolveVisibleTurnIndex() ??
          ((position.pixels / position.maxScrollExtent) * (total - 1))
              .round()
              .clamp(0, total - 1);
    }

    var nextWindowStart = _windowStart;
    if (total > AiTurnNavigator.maxVisibleDots && !_userPinnedWindow) {
      final maxStart = total - AiTurnNavigator.maxVisibleDots;
      if (nextActive < _windowStart) {
        nextWindowStart = nextActive.clamp(0, maxStart);
      } else if (nextActive >= _windowStart + AiTurnNavigator.maxVisibleDots) {
        nextWindowStart = (nextActive - AiTurnNavigator.maxVisibleDots + 1)
            .clamp(0, maxStart);
      }
    }

    if (nextActive != _activeTurnIndex || nextWindowStart != _windowStart) {
      setState(() {
        _activeTurnIndex = nextActive;
        _windowStart = nextWindowStart;
      });
    }
  }

  int? _resolveVisibleTurnIndex() {
    final stageBox =
        widget.stageKey?.currentContext?.findRenderObject() as RenderBox?;
    if (stageBox == null || !stageBox.hasSize) return null;
    final stageTop = stageBox.localToGlobal(Offset.zero).dy;
    final probeY = stageTop + math.min(180.0, stageBox.size.height * 0.3);

    int? candidate;
    for (final turn in widget.turns) {
      final box =
          turn.anchorKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      if (top <= probeY) {
        candidate = turn.turnIndex;
      } else {
        candidate ??= turn.turnIndex;
        break;
      }
    }
    return candidate;
  }

  GlobalKey _keyFor(String id) => _itemKeys.putIfAbsent(id, GlobalKey.new);

  void _showTurnPreview(
    int turnIndex,
    String itemKeyId, {
    bool scheduleHide = true,
  }) {
    if (turnIndex < 0 || turnIndex >= widget.turns.length) return;
    final anchorY = _resolveLocalCenterY(itemKeyId);
    _hideTimer?.cancel();
    setState(() {
      _previewTurnIndex = turnIndex;
      _previewRangeOverride = null;
      _previewSubtitleOverride = null;
      if (anchorY != null) _previewAnchorDy = anchorY;
    });
    if (scheduleHide) {
      _scheduleAutoHide();
    }
  }

  void _showPillExpansionPreview(AiTurnRailModel nextModel) {
    final anchorId = nextModel.dots.isNotEmpty
        ? 'dot-${nextModel.dots.first}'
        : 'pill-top-0';
    _hideTimer?.cancel();
    setState(() {
      _previewTurnIndex = nextModel.dots.isNotEmpty ? nextModel.dots.first : 0;
      _previewSubtitleOverride =
          'Menampilkan pesan ${nextModel.visibleStart + 1}–${nextModel.visibleEnd + 1}';
      _previewRangeOverride =
          '${nextModel.visibleStart + 1}–${nextModel.visibleEnd + 1} dari ${nextModel.totalTurns}';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final dy = _resolveLocalCenterY(anchorId);
      if (dy != null) {
        setState(() => _previewAnchorDy = dy);
      }
    });
    _scheduleAutoHide();
  }

  double? _resolveLocalCenterY(String itemKeyId) {
    final stageBox = _stageRenderBox();
    final itemBox =
        _itemKeys[itemKeyId]?.currentContext?.findRenderObject() as RenderBox?;
    if (stageBox == null || itemBox == null || !itemBox.hasSize) return null;
    final itemCenterGlobal = itemBox.localToGlobal(
      Offset(0, itemBox.size.height / 2),
    );
    return stageBox.globalToLocal(itemCenterGlobal).dy;
  }

  RenderBox? _stageRenderBox() {
    final explicit =
        widget.stageKey?.currentContext?.findRenderObject() as RenderBox?;
    if (explicit != null && explicit.hasSize) return explicit;
    return context.findRenderObject() as RenderBox?;
  }

  void _scheduleAutoHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(widget.previewDuration, () {
      if (mounted) _hidePreview();
    });
  }

  void _hidePreview() {
    _hideTimer?.cancel();
    if (_previewTurnIndex == null &&
        _previewRangeOverride == null &&
        _previewSubtitleOverride == null) {
      return;
    }
    setState(() {
      _previewTurnIndex = null;
      _previewRangeOverride = null;
      _previewSubtitleOverride = null;
    });
  }

  Future<void> _jumpToTurn(int turnIndex, {String? itemKeyId}) async {
    if (turnIndex < 0 || turnIndex >= widget.turns.length) return;
    _userPinnedWindow = false;
    setState(() {
      _activeTurnIndex = turnIndex;
      if (widget.turns.length > AiTurnNavigator.maxVisibleDots) {
        final maxStart = widget.turns.length - AiTurnNavigator.maxVisibleDots;
        if (turnIndex < _windowStart) {
          _windowStart = turnIndex.clamp(0, maxStart);
        } else if (turnIndex >= _windowStart + AiTurnNavigator.maxVisibleDots) {
          _windowStart = (turnIndex - AiTurnNavigator.maxVisibleDots + 1)
              .clamp(0, maxStart);
        }
      }
    });
    _showTurnPreview(turnIndex, itemKeyId ?? 'dot-$turnIndex');
    if (widget.onJumpToTurn != null) {
      await widget.onJumpToTurn!(turnIndex);
    } else {
      await scrollToAiTurn(
        scrollController: widget.scrollController,
        turns: widget.turns,
        turnIndex: turnIndex,
        totalMessages: widget.totalMessages,
        isMounted: () => mounted,
      );
    }
  }

  void _expandTopPill(AiTurnPill pill, AiTurnRailModel model) {
    final total = model.totalTurns;
    if (total <= AiTurnNavigator.maxVisibleDots) return;
    final maxStart = total - AiTurnNavigator.maxVisibleDots;
    final isNearestTopDot = pill.index == model.topPills.length - 1;
    final rawNext = isNearestTopDot
        ? math.max(0, model.windowStart - AiTurnNavigator.defaultPillBatch)
        : pill.start;
    // Avoid leaving a 1-2 turn remnant pill at the top.
    final nextStart = (rawNext <= 2 ? 0 : rawNext).clamp(0, maxStart);
    _userPinnedWindow = true;
    setState(() {
      _windowStart = nextStart;
    });
    final nextModel = buildTurnRailModel(total, nextStart);
    _showPillExpansionPreview(nextModel);
  }

  void _expandBottomPill(AiTurnPill pill, AiTurnRailModel model) {
    final total = model.totalTurns;
    if (total <= AiTurnNavigator.maxVisibleDots) return;
    final maxStart = total - AiTurnNavigator.maxVisibleDots;
    final isNearestBottomDot = pill.index == 0;
    final candidate = isNearestBottomDot
        ? model.windowStart + AiTurnNavigator.defaultPillBatch
        : pill.end - AiTurnNavigator.maxVisibleDots + 1;
    // Avoid leaving a 1-2 turn remnant pill at the bottom.
    final nextStart =
        (maxStart - candidate <= 2 ? maxStart : candidate).clamp(0, maxStart);
    _userPinnedWindow = true;
    setState(() {
      _windowStart = nextStart;
    });
    final nextModel = buildTurnRailModel(total, nextStart);
    _showPillExpansionPreview(nextModel);
  }

  _DragHit? _hitTestRail(Offset globalPosition, AiTurnRailModel model) {
    final candidates = <_DragHit>[];
    for (final pill in model.topPills) {
      final id = 'pill-top-${pill.index}';
      final box = _itemKeys[id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        final top = box.localToGlobal(Offset.zero).dy;
        candidates.add(
          _DragHit(
            turnIndex: pill.end,
            itemKeyId: id,
            centerY: top + box.size.height / 2,
          ),
        );
      }
    }
    for (final index in model.dots) {
      final id = 'dot-$index';
      final box = _itemKeys[id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        final top = box.localToGlobal(Offset.zero).dy;
        candidates.add(
          _DragHit(
            turnIndex: index,
            itemKeyId: id,
            centerY: top + box.size.height / 2,
          ),
        );
      }
    }
    for (final pill in model.bottomPills) {
      final id = 'pill-bottom-${pill.index}';
      final box = _itemKeys[id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        final top = box.localToGlobal(Offset.zero).dy;
        candidates.add(
          _DragHit(
            turnIndex: pill.start,
            itemKeyId: id,
            centerY: top + box.size.height / 2,
          ),
        );
      }
    }
    if (candidates.isEmpty) return null;

    var best = candidates.first;
    var bestDist = (globalPosition.dy - best.centerY).abs();
    for (final item in candidates.skip(1)) {
      final dist = (globalPosition.dy - item.centerY).abs();
      if (dist < bestDist) {
        best = item;
        bestDist = dist;
      }
    }
    return best;
  }

  void _handleDragUpdate(Offset globalPosition, AiTurnRailModel model) {
    final hit = _hitTestRail(globalPosition, model);
    if (hit == null) return;
    if (_previewTurnIndex != hit.turnIndex) {
      HapticFeedback.selectionClick();
    }
    _showTurnPreview(hit.turnIndex, hit.itemKeyId, scheduleHide: false);
  }

  void _handleDragEnd() {
    if (!_isDragging) return;
    final target = _previewTurnIndex;
    setState(() => _isDragging = false);
    if (target != null) {
      unawaited(_jumpToTurn(target));
    } else {
      _scheduleAutoHide();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.turns.length < AiTurnNavigator.minTurns) {
      return const SizedBox.shrink();
    }
    final model = buildTurnRailModel(widget.turns.length, _windowStart);

    return LayoutBuilder(
      builder: (context, constraints) {
        final stageWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final stageHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : MediaQuery.sizeOf(context).height;
        final maxBubbleWidth = math.max(140.0, math.min(220.0, stageWidth - 44));
        const estimatedBubbleHeight = 76.0;
        final maxBubbleTop = math.max(8.0, stageHeight - estimatedBubbleHeight - 8);
        final bubbleTop = (_previewAnchorDy - estimatedBubbleHeight / 2).clamp(
          8.0,
          maxBubbleTop,
        );

        final previewTurn =
            _previewTurnIndex != null && _previewTurnIndex! < widget.turns.length
            ? widget.turns[_previewTurnIndex!]
            : null;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: GestureDetector(
                key: _trackKey,
                behavior: HitTestBehavior.translucent,
                onVerticalDragStart: (details) {
                  _isDragging = true;
                  _handleDragUpdate(details.globalPosition, model);
                },
                onVerticalDragUpdate: (details) =>
                    _handleDragUpdate(details.globalPosition, model),
                onVerticalDragEnd: (_) => _handleDragEnd(),
                onVerticalDragCancel: _handleDragEnd,
                child: SizedBox(
                  width: AiTurnNavigator.railWidth,
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final pill in model.topPills)
                            _RailPillButton(
                              key: _keyFor('pill-top-${pill.index}'),
                              active:
                                  _activeTurnIndex >= pill.start &&
                                  _activeTurnIndex <= pill.end,
                              tooltip:
                                  'Buka pesan ${pill.start + 1} sampai ${pill.end + 1}',
                              onTap: () => _expandTopPill(pill, model),
                            ),
                          for (final index in model.dots)
                            _RailDotButton(
                              key: _keyFor('dot-$index'),
                              active: index == _activeTurnIndex,
                              scrubbed: _isDragging && index == _previewTurnIndex,
                              label:
                                  'Lompat ke pesan ${index + 1} dari ${model.totalTurns}',
                              onTap: () =>
                                  _jumpToTurn(index, itemKeyId: 'dot-$index'),
                            ),
                          for (final pill in model.bottomPills)
                            _RailPillButton(
                              key: _keyFor('pill-bottom-${pill.index}'),
                              active:
                                  _activeTurnIndex >= pill.start &&
                                  _activeTurnIndex <= pill.end,
                              tooltip:
                                  'Buka pesan ${pill.start + 1} sampai ${pill.end + 1}',
                              onTap: () => _expandBottomPill(pill, model),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (previewTurn != null)
              Positioned(
                right: AiTurnNavigator.railWidth + 6,
                top: bubbleTop,
                child: IgnorePointer(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxBubbleWidth),
                    child: _TurnPreviewBubble(
                      excerpt:
                          _previewSubtitleOverride ??
                          _compactPromptExcerpt(previewTurn.prompt),
                      counterLabel:
                          _previewRangeOverride ??
                          '${previewTurn.turnIndex + 1} dari ${model.totalTurns}',
                      timeLabel: _previewSubtitleOverride == null
                          ? _formatTime(previewTurn.createdAt)
                          : null,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DragHit {
  const _DragHit({
    required this.turnIndex,
    required this.itemKeyId,
    required this.centerY,
  });

  final int turnIndex;
  final String itemKeyId;
  final double centerY;
}

class _RailPillButton extends StatelessWidget {
  const _RailPillButton({
    super.key,
    required this.active,
    required this.tooltip,
    required this.onTap,
  });

  final bool active;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pillColor = active
        ? context.appPrimary
        : context.appMuted.withValues(alpha: context.isDarkMode ? 0.52 : 0.42);
    return Semantics(
      button: true,
      label: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: AiTurnNavigator.railWidth,
          height: 18,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 4,
              height: 13,
              decoration: BoxDecoration(
                color: pillColor,
                borderRadius: BorderRadius.circular(999),
                boxShadow: active
                    ? [
                        BoxShadow(
                          color: context.appPrimary.withValues(alpha: 0.28),
                          blurRadius: 4,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RailDotButton extends StatelessWidget {
  const _RailDotButton({
    super.key,
    required this.active,
    required this.scrubbed,
    required this.label,
    required this.onTap,
  });

  final bool active;
  final bool scrubbed;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final highlighted = active || scrubbed;
    final dotColor = scrubbed
        ? context.appPrimary
        : active
        ? context.appText
        : context.appMuted.withValues(alpha: context.isDarkMode ? 0.5 : 0.4);
    final size = scrubbed
        ? 9.0
        : active
        ? 8.0
        : 6.0;

    return Semantics(
      button: true,
      selected: active,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: AiTurnNavigator.railWidth,
          height: 16,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
                boxShadow: highlighted
                    ? [
                        BoxShadow(
                          color: context.appPrimary.withValues(alpha: 0.3),
                          blurRadius: 0,
                          spreadRadius: 2.5,
                        ),
                      ]
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TurnPreviewBubble extends StatelessWidget {
  const _TurnPreviewBubble({
    required this.excerpt,
    required this.counterLabel,
    this.timeLabel,
  });

  final String excerpt;
  final String counterLabel;
  final String? timeLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.appBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: context.isDarkMode ? 0.38 : 0.12,
            ),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            excerpt,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              height: 1.32,
              fontWeight: FontWeight.w600,
              color: context.appText,
            ),
          ),
          const SizedBox(height: 5),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  counterLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: context.appMuted,
                  ),
                ),
              ),
              if (timeLabel != null) ...[
                const SizedBox(width: 8),
                Text(
                  timeLabel!,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: context.appFaint,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

String _compactPromptExcerpt(String prompt) {
  final collapsed = prompt.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) return 'Pesan pengguna';
  if (collapsed.length <= 120) return collapsed;
  return '${collapsed.substring(0, 119).trimRight()}…';
}

String? _formatTime(DateTime? timestamp) {
  if (timestamp == null) return null;
  final local = timestamp.toLocal();
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}
