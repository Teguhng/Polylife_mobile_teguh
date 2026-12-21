import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';
import 'package:mobile_ver/features/ai/services/ai_chat_service.dart';
import 'package:mobile_ver/features/ai/widgets/ai_chat_widgets.dart';
import 'package:mobile_ver/features/ai/widgets/ai_turn_navigator.dart';

import '../models/ai_assistant_preferences.dart';
import '../models/ai_chat_models.dart';
import '../services/ai_thinking_sync.dart';
import 'ai_assistant_settings_sheet.dart';

class AiChatScreen extends StatefulWidget {
  const AiChatScreen({super.key, this.service});

  final AiChatService? service;

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen>
    with WidgetsBindingObserver {
  late final _service = widget.service ?? AiChatService();
  late final AiThinkingSyncController _thinkingSync = AiThinkingSyncController(
    syncRemote: _service.syncThinkingEffort,
  );
  final _focus = FocusNode();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  Timer? _previewTimer;
  String? _previewTarget;
  final _stageKey = GlobalKey();
  final Map<int, GlobalKey> _turnKeys = {};
  final Set<int> _expandedProcessKeys = {};
  final List<AiChatMessage> _messages = [];
  List<Map<String, dynamic>> _sessions = [];
  int? _sessionId;
  String _assistantName = 'PolyBot';
  AiWelcomePrompt _welcomePrompt = AiWelcomePrompt.fallback;
  final ValueNotifier<String?> _partialReplyNotifier = ValueNotifier<String?>(
    null,
  );
  final ValueNotifier<AiRunProcess?> _liveProcessNotifier =
      ValueNotifier<AiRunProcess?>(null);
  bool _loading = true;
  bool _sending = false;
  bool _deletingSession = false;
  bool _liveProcessExpanded = false;
  bool _autoFollowPaused = false;
  String? _error;
  bool _errorNeedsUpgrade = false;
  String? _lastThinkingError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _thinkingSync.addListener(_handleThinkingSyncUpdate);
    unawaited(_loadInitialWorkspace());
    unawaited(_loadAssistantPreferences());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_thinkingSync.flush(respectRateLimit: true));
    }
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _thinkingSync.removeListener(_handleThinkingSyncUpdate);
    unawaited(_thinkingSync.flushOnDispose());
    _thinkingSync.dispose();
    if (widget.service == null) _service.closeScience();
    _partialReplyNotifier.dispose();
    _liveProcessNotifier.dispose();
    _focus.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _handleThinkingSyncUpdate() {
    final nextError = _thinkingSync.errorMessage;
    if (nextError == _lastThinkingError) return;
    _lastThinkingError = nextError;
    if (!mounted || nextError == null) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(nextError)));
  }

  Future<void> _loadInitialWorkspace() async {
    try {
      final bootstrap = await _service.loadInitialWorkspace();
      if (!mounted) return;
      setState(() {
        _sessions = bootstrap.sessions;
        if (_sessionId == null && _messages.isEmpty) {
          _welcomePrompt = bootstrap.welcomePrompt;
        }
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _messageFor(error);
      });
    }
  }

  Future<void> _loadSessions() async {
    try {
      final sessions = await _service.sessions();
      if (!mounted) return;
      setState(() {
        _sessions = sessions;
      });
    } catch (_) {
      // Session list refresh after a reply is non-fatal.
    }
  }

  Future<void> _loadAssistantPreferences() async {
    try {
      final prefs = await _service.assistantPreferences();
      if (!mounted) return;
      final nextName = prefs.name.trim();
      if (nextName.isNotEmpty && nextName != _assistantName) {
        setState(() {
          _assistantName = nextName;
        });
      }
      await _thinkingSync.configureFromPreferences(prefs);
    } catch (_) {
      // Assistant settings & thinking controls remain optional on older servers.
    }
  }

  Future<void> _refreshWelcomePrompt() async {
    final prompt = await _service.welcomePrompt();
    if (!mounted || _sessionId != null || _messages.isNotEmpty) return;
    setState(() {
      _welcomePrompt = prompt;
    });
  }

  Future<void> _openSession(Map<String, dynamic> session) async {
    final id = (session['id'] as num?)?.toInt();
    if (id == null || _sending || _loading || _deletingSession) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _service.messages(id);
      final rows = (result['messages'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => AiChatMessage.fromJson(Map<String, dynamic>.from(row)))
          .toList();
      if (!mounted) return;
      setState(() {
        _sessionId = id;
        _turnKeys.clear();
        _expandedProcessKeys.clear();
        _autoFollowPaused = false;
        _messages
          ..clear()
          ..addAll(rows);
        _loading = false;
      });
      _scrollToEnd();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _messageFor(error);
      });
    }
  }

  void _newConversation() {
    setState(() {
      _sessionId = null;
      _messages.clear();
      _turnKeys.clear();
      _expandedProcessKeys.clear();
      _liveProcessExpanded = false;
      _autoFollowPaused = false;
      _error = null;
      _errorNeedsUpgrade = false;
    });
    unawaited(_refreshWelcomePrompt());
  }

  GlobalKey _turnKeyFor(int messageIndex) =>
      _turnKeys.putIfAbsent(messageIndex, GlobalKey.new);

  List<AiTurnEntry> _buildTurns() {
    final turns = <AiTurnEntry>[];
    for (var i = 0; i < _messages.length; i++) {
      final message = _messages[i];
      if (message.isUser) {
        turns.add(
          AiTurnEntry(
            turnIndex: turns.length,
            messageIndex: i,
            prompt: message.content,
            createdAt: message.createdAt,
            anchorKey: _turnKeyFor(i),
          ),
        );
      }
    }
    return turns;
  }

  void _showPreview(String? target, {bool animate = true}) {
    if (target == _previewTarget) return;
    _previewTarget = target;
    _previewTimer?.cancel();
    if (target == null || !animate || MediaQuery.disableAnimationsOf(context)) {
      _partialReplyNotifier.value = target;
      return;
    }
    var shown = _partialReplyNotifier.value ?? '';
    if (!target.startsWith(shown)) shown = '';
    var remaining = target.substring(shown.length).characters;
    void advance() {
      final follow = _nearEnd && !_autoFollowPaused;
      final count = (remaining.length / 3).ceil();
      shown += remaining.take(count).toString();
      remaining = remaining.skip(count);
      _partialReplyNotifier.value = shown;
      if (follow) _scrollToEnd();
      if (remaining.isNotEmpty) {
        _previewTimer = Timer(const Duration(milliseconds: 24), advance);
      }
    }

    advance();
  }

  Future<void> _send() async {
    final prompt = _input.text.trim();
    if (prompt.isEmpty || _sending || _loading || _deletingSession) return;
    _input.clear();
    _partialReplyNotifier.value = null;
    _liveProcessNotifier.value = null;

    final isFirstTurn = _sessionId == null;
    final welcomeKey = isFirstTurn ? _welcomePrompt.requestKey : null;
    final thinkingEffort = _thinkingSync.prepareForChatSend();

    setState(() {
      _sending = true;
      _liveProcessExpanded = false;
      _autoFollowPaused = false;
      _error = null;
      _errorNeedsUpgrade = false;
      _messages.add(
        AiChatMessage(role: 'user', content: prompt, createdAt: DateTime.now()),
      );
    });
    _scrollToEnd();
    try {
      final accepted = await _service.send(
        prompt,
        sessionId: _sessionId,
        thinkingEffort: thinkingEffort,
        welcomePromptKey: welcomeKey,
      );
      if (!mounted) return;
      _sessionId = (accepted['session_id'] as num?)?.toInt();
      if (isFirstTurn) {
        _welcomePrompt = AiWelcomePrompt.fallback;
      }
      unawaited(_thinkingSync.confirmChatSubmitted(thinkingEffort));
      final runId = (accepted['run_id'] as num?)?.toInt();
      if (runId == null) {
        throw Exception('AI tidak mengembalikan status proses.');
      }
      Map<String, dynamic> result = const {};
      await for (final status in _service.watchRun(
        runId,
        stream: accepted['stream_available'] == true,
      )) {
        result = status;
        if (!mounted) return;
        if (result['status'] == 'success') break;
        if (result['status'] == 'failed' || result['status'] == 'cancelled') {
          throw Exception(
            result['message']?.toString() ?? 'AI gagal menjawab.',
          );
        }
        final liveProcess = AiRunProcess.tryParse(result['process']);
        final partial = result['partial_reply'];
        final preview = result['science_execution'] != null
            ? 'Memproses hasil perhitungan lokal…'
            : partial is String
            ? partial
            : null;
        final processChanged = liveProcess != _liveProcessNotifier.value;
        final previewChanged = preview != _previewTarget;
        if (processChanged || previewChanged) {
          final follow = _nearEnd && !_autoFollowPaused;
          _liveProcessNotifier.value = liveProcess;
          final animate =
              accepted['stream_available'] == true && partial == preview;
          _showPreview(preview, animate: animate);
          if (follow && (!previewChanged || !animate)) _scrollToEnd();
        }
      }
      if (!mounted) return;
      if (result['status'] != 'success') {
        throw Exception('Respons AI belum selesai. Coba buka percakapan lagi.');
      }
      final reply = result['reply'];
      if (accepted['stream_available'] == true &&
          _previewTarget == null &&
          reply is String &&
          reply.isNotEmpty &&
          reply.length < 2000 &&
          !reply.contains('```') &&
          !MediaQuery.disableAnimationsOf(context)) {
        _showPreview(reply);
        await Future<void>.delayed(const Duration(milliseconds: 180));
        if (!mounted) return;
      }
      final follow = _nearEnd && !_autoFollowPaused;
      final finalProcess =
          AiRunProcess.tryParse(result['process']) ??
          _liveProcessNotifier.value;
      _showPreview(null);
      _liveProcessNotifier.value = null;
      setState(() {
        final replyIndex = _messages.length;
        if (_liveProcessExpanded) {
          _expandedProcessKeys.add(replyIndex);
        }
        _messages.add(
          AiChatMessage(
            role: 'assistant',
            content:
                result['reply']?.toString() ?? 'AI tidak memberikan jawaban.',
            createdAt: DateTime.now(),
            process: finalProcess,
          ),
        );
      });
      if (follow) _scrollToEnd();
      await _loadSessions();
    } on TimeoutException {
      _thinkingSync.restorePendingAfterChatError();
      if (!mounted) return;
      setState(() {
        _errorNeedsUpgrade = false;
        _error =
            'Koneksi ke $_assistantName terlalu lama. Buka Riwayat untuk memeriksa jawaban.';
      });
    } catch (error) {
      _thinkingSync.restorePendingAfterChatError(
        error: error is AiChatApiException ? error : null,
      );
      if (!mounted) return;
      setState(() {
        _errorNeedsUpgrade =
            error is AiChatApiException && error.isEntitlementBlocked;
        _error = _messageFor(error);
      });
    } finally {
      if (mounted && _sending) {
        _showPreview(null);
        _liveProcessNotifier.value = null;
        setState(() {
          _sending = false;
          _liveProcessExpanded = false;
        });
      }
    }
  }

  String _messageFor(Object error) => error is TimeoutException
      ? 'Percakapan belum bisa dimuat. Coba lagi sebentar.'
      : error.toString().replaceFirst('Exception: ', '');

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  bool get _nearEnd => !_scroll.hasClients || _scroll.position.extentAfter < 96;

  Future<void> _history() async {
    _focus.unfocus();
    final selected = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => AiHistorySheet(
        sessions: _sessions,
        activeId: _sessionId,
        onDelete: _deleteSession,
      ),
    );
    if (mounted && selected != null) await _openSession(selected);
  }

  Future<void> _deleteSession(int sessionId) async {
    setState(() => _deletingSession = true);
    try {
      await _service.deleteSession(sessionId);
      if (!mounted) return;
      setState(() {
        _sessions = _sessions.where((row) => row['id'] != sessionId).toList();
      });
      if (_sessionId == sessionId) _newConversation();
    } finally {
      if (mounted) setState(() => _deletingSession = false);
    }
  }

  Future<void> _openAssistantSettings() async {
    _focus.unfocus();
    final saved = await showModalBottomSheet<AiAssistantPreferences>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: context.appSurface,
      constraints: const BoxConstraints(maxWidth: 520),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (_) => AiAssistantSettingsSheet(
        service: _service,
        pendingThinkingEffort: _thinkingSync.isDirty
            ? _thinkingSync.currentEffort
            : null,
      ),
    );
    if (!mounted || saved == null) return;
    final nextName = saved.name.trim();
    setState(() {
      if (nextName.isNotEmpty) {
        _assistantName = nextName;
      }
    });
    _thinkingSync.applyServerPreferences(saved);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Pengaturan asisten tersimpan.')),
    );
  }

  void _useSuggestion(String text) {
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final busy = _loading || _sending || _deletingSession;
    final waiting =
        _sending && _messages.isNotEmpty && _messages.last.role == 'user';
    final turns = _buildTurns();
    final showTurnNavigator = turns.length >= AiTurnNavigator.minTurns;
    final isCompactWidth = MediaQuery.sizeOf(context).width < 360;

    return Scaffold(
      backgroundColor: context.appBackground,
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 0,
        backgroundColor: context.appSurface,
        surfaceTintColor: Colors.transparent,
        toolbarHeight: 64,
        title: Tooltip(
          message: 'Pengaturan asisten',
          child: TextButton(
            onPressed: _openAssistantSettings,
            style: TextButton.styleFrom(
              foregroundColor: context.appText,
              padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
              minimumSize: const Size(0, 48),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const PolyBotMark(size: 34),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _assistantName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isCompactWidth ? 18 : 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.expand_more_rounded,
                  color: context.appMuted,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Riwayat percakapan',
            icon: const Icon(Icons.history_rounded),
            onPressed: busy ? null : _history,
          ),
          IconButton(
            tooltip: 'Percakapan baru',
            icon: const Icon(Icons.edit_square),
            onPressed: busy ? null : _newConversation,
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: context.appBorder),
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(
                        semanticsLabel: 'Memuat percakapan',
                      ),
                    )
                  : _messages.isEmpty
                  ? AiChatWelcome(
                      onSelect: _useSuggestion,
                      prompt: _welcomePrompt,
                    )
                  : Stack(
                      key: _stageKey,
                      children: [
                        Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 720),
                            child: ListView.builder(
                              controller: _scroll,
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: EdgeInsets.fromLTRB(
                                18,
                                20,
                                showTurnNavigator
                                    ? AiTurnNavigator.listRightPadding
                                    : 18,
                                12,
                              ),
                              itemCount: _messages.length + (waiting ? 1 : 0),
                              itemBuilder: (_, index) {
                                if (index == _messages.length) {
                                  return ValueListenableBuilder<String?>(
                                    valueListenable: _partialReplyNotifier,
                                    builder: (_, partial, _) =>
                                        ValueListenableBuilder<AiRunProcess?>(
                                          valueListenable: _liveProcessNotifier,
                                          builder: (_, liveProcess, _) =>
                                              AiChatReply(
                                                text: partial,
                                                process: liveProcess,
                                                assistantName: _assistantName,
                                                processInitiallyExpanded:
                                                    _liveProcessExpanded,
                                                onProcessExpandedChanged:
                                                    (expanded) {
                                                      setState(() {
                                                        _liveProcessExpanded =
                                                            expanded;
                                                        if (expanded) {
                                                          _autoFollowPaused =
                                                              true;
                                                        }
                                                      });
                                                    },
                                              ),
                                        ),
                                  );
                                }
                                final message = _messages[index];
                                if (message.isUser) {
                                  return KeyedSubtree(
                                    key: _turnKeyFor(index),
                                    child: AiUserMessage(text: message.content),
                                  );
                                }
                                return AiChatReply(
                                  text: message.content,
                                  process: message.process,
                                  assistantName: _assistantName,
                                  processInitiallyExpanded: _expandedProcessKeys
                                      .contains(index),
                                  onProcessExpandedChanged: (expanded) {
                                    setState(() {
                                      if (expanded) {
                                        _expandedProcessKeys.add(index);
                                        _autoFollowPaused = true;
                                      } else {
                                        _expandedProcessKeys.remove(index);
                                      }
                                    });
                                  },
                                );
                              },
                            ),
                          ),
                        ),
                        if (showTurnNavigator)
                          Positioned.fill(
                            child: AiTurnNavigator(
                              turns: turns,
                              scrollController: _scroll,
                              totalMessages:
                                  _messages.length + (waiting ? 1 : 0),
                              stageKey: _stageKey,
                            ),
                          ),
                      ],
                    ),
            ),
            if (_error != null)
              _errorNeedsUpgrade
                  ? AiUpgradeNotice(message: _error!)
                  : Container(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(context).height * .14,
                        maxWidth: 720,
                      ),
                      margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: context.appDangerSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline,
                            color: context.appDanger,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SingleChildScrollView(
                              child: Text(
                                _error!,
                                style: TextStyle(color: context.appText),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
            AiChatComposer(
              controller: _input,
              focus: _focus,
              enabled: !busy,
              onSend: _send,
              thinkingSync: _thinkingSync,
              assistantName: _assistantName,
            ),
          ],
        ),
      ),
    );
  }
}
