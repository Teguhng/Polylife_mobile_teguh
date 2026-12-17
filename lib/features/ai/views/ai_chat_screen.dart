import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';
import 'package:mobile_ver/features/ai/services/ai_chat_service.dart';

import 'package:mobile_ver/features/ai/widgets/ai_chat_widgets.dart';

import '../models/ai_assistant_preferences.dart';
import 'ai_assistant_settings_sheet.dart';

class AiChatScreen extends StatefulWidget {
  const AiChatScreen({super.key, this.service});

  final AiChatService? service;

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  late final _service = widget.service ?? AiChatService();
  final _focus = FocusNode();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_ChatMessage> _messages = [];
  List<Map<String, dynamic>> _sessions = [];
  int? _sessionId;
  final ValueNotifier<String?> _partialReplyNotifier = ValueNotifier<String?>(
    null,
  );
  bool _loading = true;
  bool _sending = false;
  bool _deletingSession = false;
  String? _error;
  bool _errorNeedsUpgrade = false;

  @override
  void initState() {
    super.initState();
    _loadSessions();
  }

  @override
  void dispose() {
    _partialReplyNotifier.dispose();
    _focus.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadSessions() async {
    try {
      final sessions = await _service.sessions();
      if (!mounted) return;
      setState(() {
        _sessions = sessions;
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
          .map(
            (row) => _ChatMessage(
              role: row['role']?.toString() ?? 'assistant',
              content: row['content']?.toString() ?? '',
            ),
          )
          .toList();
      if (!mounted) return;
      setState(() {
        _sessionId = id;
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
      _error = null;
    });
  }

  Future<void> _send() async {
    final prompt = _input.text.trim();
    if (prompt.isEmpty || _sending || _loading || _deletingSession) return;
    _input.clear();
    _partialReplyNotifier.value = null;
    setState(() {
      _sending = true;
      _error = null;
      _errorNeedsUpgrade = false;
      _messages.add(_ChatMessage(role: 'user', content: prompt));
    });
    _scrollToEnd();
    try {
      final accepted = await _service.send(prompt, sessionId: _sessionId);
      if (!mounted) return;
      _sessionId = (accepted['session_id'] as num?)?.toInt();
      final runId = (accepted['run_id'] as num?)?.toInt();
      if (runId == null) {
        throw Exception('AI tidak mengembalikan status proses.');
      }
      Map<String, dynamic> result = const {};
      var transientErrors = 0;
      for (var attempt = 0; attempt < 360; attempt++) {
        final delayMs = attempt < 15 ? 1000 : 1500;
        await Future<void>.delayed(Duration(milliseconds: delayMs));
        if (!mounted) return;
        try {
          result = await _service.run(runId);
          transientErrors = 0;
        } catch (error) {
          transientErrors++;
          if (transientErrors >= 3) {
            rethrow;
          }
          continue;
        }
        if (!mounted) return;
        if (result['status'] == 'success') break;
        if (result['status'] == 'failed' || result['status'] == 'cancelled') {
          throw Exception(
            result['message']?.toString() ?? 'AI gagal menjawab.',
          );
        }
        final partial = result['partial_reply'];
        final preview = partial is String ? partial : null;
        if (preview != _partialReplyNotifier.value) {
          final follow = _nearEnd;
          _partialReplyNotifier.value = preview;
          if (follow) _scrollToEnd();
        }
      }
      if (result['status'] != 'success') {
        throw Exception('Respons AI belum selesai. Coba buka percakapan lagi.');
      }
      if (!mounted) return;
      final follow = _nearEnd;
      _partialReplyNotifier.value = null;
      setState(() {
        _messages.add(
          _ChatMessage(
            role: 'assistant',
            content:
                result['reply']?.toString() ?? 'AI tidak memberikan jawaban.',
          ),
        );
      });
      if (follow) _scrollToEnd();
      await _loadSessions();
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _errorNeedsUpgrade = false;
        _error =
            'Koneksi ke PolyBot terlalu lama. Buka Riwayat untuk memeriksa jawaban.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorNeedsUpgrade =
            error is AiChatApiException && error.isEntitlementBlocked;
        _error = _messageFor(error);
      });
    } finally {
      if (mounted && _sending) {
        _partialReplyNotifier.value = null;
        setState(() {
          _sending = false;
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
      builder: (_) => AiAssistantSettingsSheet(service: _service),
    );
    if (!mounted || saved == null) return;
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
                    'PolyBot',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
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
                  ? AiChatWelcome(onSelect: _useSuggestion)
                  : Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: ListView.builder(
                          controller: _scroll,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(18, 20, 18, 12),
                          itemCount: _messages.length + (waiting ? 1 : 0),
                          itemBuilder: (_, index) {
                            if (index == _messages.length) {
                              return ValueListenableBuilder<String?>(
                                valueListenable: _partialReplyNotifier,
                                builder: (_, partial, _) =>
                                    AiChatReply(text: partial),
                              );
                            }
                            final message = _messages[index];
                            return message.role == 'user'
                                ? AiUserMessage(text: message.content)
                                : AiChatReply(text: message.content);
                          },
                        ),
                      ),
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
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatMessage {
  final String role;
  final String content;
  const _ChatMessage({required this.role, required this.content});
}
