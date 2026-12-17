import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';

import '../services/ai_chat_service.dart';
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
  const AiChatWelcome({super.key, required this.onSelect});

  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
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
              Text(
                'Mau bahas apa\nhari ini?',
                style: TextStyle(
                  fontSize: 32,
                  height: 1.13,
                  letterSpacing: -1.0,
                  fontWeight: FontWeight.w800,
                  color: context.appText,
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
  const AiChatReply({super.key, this.text});

  final String? text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const PolyBotMark(size: 23),
            const SizedBox(width: 8),
            Text(
              'PolyBot',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: context.appText,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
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
                  'Sedang menyiapkan jawaban…',
                  style: TextStyle(color: context.appMuted, fontSize: 14),
                ),
              ),
            ],
          ),
      ],
    ),
  );
}

class AiChatComposer extends StatelessWidget {
  const AiChatComposer({
    super.key,
    required this.controller,
    required this.focus,
    required this.enabled,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool enabled;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) => Container(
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
            child: ListenableBuilder(
              listenable: focus,
              builder: (_, child) => DecoratedBox(
                decoration: BoxDecoration(
                  color: context.appSurfaceAlt,
                  borderRadius: BorderRadius.circular(25),
                  border: Border.all(
                    color: focus.hasFocus
                        ? context.appPrimary
                        : context.appBorder,
                    width: focus.hasFocus ? 1.5 : 1,
                  ),
                ),
                child: child,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 3, 3, 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: controller,
                        focusNode: focus,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.newline,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.4,
                          color: context.appText,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Tanya PolyBot…',
                          hintStyle: TextStyle(color: context.appMuted),
                          isCollapsed: true,
                          filled: false,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 13,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                      ),
                    ),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: controller,
                      builder: (_, value, _) {
                        final canSend = enabled && value.text.trim().isNotEmpty;
                        return IconButton.filled(
                          tooltip: 'Kirim pesan',
                          onPressed: canSend ? onSend : null,
                          style: IconButton.styleFrom(
                            backgroundColor: context.appPrimary,
                            foregroundColor: context.appScheme.onPrimary,
                            disabledBackgroundColor: context.appSubtle,
                            disabledForegroundColor: context.appMuted,
                          ),
                          icon: const Icon(
                            Icons.arrow_upward_rounded,
                            size: 22,
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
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
          Icon(Icons.workspace_premium_outlined, color: context.appPrimary, size: 18),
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
