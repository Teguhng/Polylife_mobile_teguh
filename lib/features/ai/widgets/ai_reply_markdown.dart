import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';

/// Native formatting for the Markdown commonly used in PolyBot replies.
/// Text outside the supported syntax stays selectable as plain text.
class AiReplyMarkdown extends StatelessWidget {
  const AiReplyMarkdown({super.key, required this.source});

  final String source;

  static final _listItem = RegExp(r'^ {0,3}([-+*]|\d{1,9}[.)])[ \t]+(\S.*)$');
  static final _heading = RegExp(r'^ {0,3}#{1,6}[ \t]+(\S.*)$');
  static final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})[^`~]*$');
  static final _inline = RegExp(
    r'\\([\\`*_{}\[\]()#+.!<>~|\-])'
    r'|(?<!`)(`{1,2})([^`\n]+)\2(?!`)'
    r'|(?<!\*)(\*{1,3})([^\s*](?:[^*\n]*[^\s*])?)\4(?!\*)'
    r'|(?<![\p{L}\p{N}_])(_{1,3})([^\s_](?:[^_\n]*[^\s_])?)\6(?![\p{L}\p{N}_])',
    unicode: true,
  );

  @override
  Widget build(BuildContext context) {
    final lines = const LineSplitter().convert(source);
    final style = TextStyle(fontSize: 16, height: 1.5, color: context.appText);
    final blocks = <Widget>[];
    final paragraph = <String>[];

    void flushParagraph() {
      if (paragraph.isEmpty) return;
      blocks.add(_richText(paragraph.join('\n'), style));
      paragraph.clear();
    }

    var index = 0;
    while (index < lines.length) {
      final line = lines[index];
      if (line.trim().isEmpty) {
        flushParagraph();
        index++;
        continue;
      }

      final fence = _fence.firstMatch(line);
      if (fence != null) {
        flushParagraph();
        final marker = fence[1]!;
        final closing = RegExp(
          '^ {0,3}${marker[0]}{${marker.length},}[ \\t]*\$',
        );
        final code = <String>[];
        index++;
        while (index < lines.length && !closing.hasMatch(lines[index])) {
          code.add(lines[index++]);
        }
        if (index < lines.length) index++;
        blocks.add(
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.appSubtle,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              code.join('\n'),
              style: style.copyWith(fontFamily: 'monospace', fontSize: 14),
            ),
          ),
        );
        continue;
      }

      final heading = _heading.firstMatch(line);
      if (heading != null) {
        flushParagraph();
        blocks.add(
          _richText(
            heading[1]!,
            style.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        );
        index++;
        continue;
      }

      var item = _listItem.firstMatch(line);
      if (item != null) {
        flushParagraph();
        final rows = <Widget>[];
        do {
          final marker = item![1]!;
          rows.add(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(marker.length == 1 ? '•' : marker, style: style),
                const SizedBox(width: 8),
                Expanded(child: _richText(item[2]!, style)),
              ],
            ),
          );
          index++;
          item = index < lines.length
              ? _listItem.firstMatch(lines[index])
              : null;
        } while (item != null);
        blocks.add(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: rows,
          ),
        );
        continue;
      }

      paragraph.add(line);
      index++;
    }
    flushParagraph();

    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: blocks,
      ),
    );
  }

  Text _richText(String text, TextStyle style) {
    final spans = <TextSpan>[];
    var offset = 0;
    for (final match in _inline.allMatches(text)) {
      if (match.start > offset) {
        spans.add(TextSpan(text: text.substring(offset, match.start)));
      }
      final escaped = match[1];
      final code = match[3];
      if (escaped != null) {
        spans.add(TextSpan(text: escaped));
      } else if (code != null) {
        spans.add(
          TextSpan(
            text: code,
            style: const TextStyle(fontFamily: 'monospace'),
          ),
        );
      } else {
        final marker = match[4] ?? match[6]!;
        spans.add(
          TextSpan(
            text: match[5] ?? match[7],
            style: TextStyle(
              fontWeight: marker.length >= 2 ? FontWeight.w700 : null,
              fontStyle: marker.length.isOdd ? FontStyle.italic : null,
            ),
          ),
        );
      }
      offset = match.end;
    }
    if (offset < text.length) {
      spans.add(TextSpan(text: text.substring(offset)));
    }
    return Text.rich(TextSpan(children: spans), style: style);
  }
}
