import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';

const String _mathFallbackMessage = 'Rumus tidak dapat ditampilkan.';
const int _maxFormulaLength = 2048;

/// Strips Markdown and LaTeX syntax into plain single-line text suitable for
/// note list cards and compact previews while preserving literal currency values.
String stripMarkdownForPreview(String raw) {
  if (raw.trim().isEmpty) return '';

  final lines = const LineSplitter().convert(raw);
  final cleanedLines = <String>[];

  for (final rawLine in lines) {
    var line = rawLine.trim();
    if (line.isEmpty) continue;

    if (_PolyMarkdownParser.fencePattern.hasMatch(line)) {
      continue;
    }
    if (_PolyMarkdownParser.horizontalRulePattern.hasMatch(line) ||
        _PolyMarkdownParser.tableSeparatorLinePattern.hasMatch(line)) {
      continue;
    }

    line = line.replaceAll(RegExp(r'^ {0,3}(?:>[ \t]?)+'), '');
    final headingMatch = _PolyMarkdownParser.headingPattern.firstMatch(line);
    if (headingMatch != null) {
      line = headingMatch[2]!.trim();
    } else {
      line = line.replaceFirst(RegExp(r'^ {0,3}[-+*][ \t]+'), '');
    }

    if (line.contains('|')) {
      line = line.replaceAll(r'\|', '\u0000');
      line = line.replaceAll('|', ' ');
      line = line.replaceAll('\u0000', '|');
    }

    if (line.trim().isNotEmpty) {
      cleanedLines.add(line);
    }
  }

  var text = cleanedLines.join(' ');
  text = _stripInlineForPreview(text);
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _stripInlineForPreview(String input) {
  final buffer = StringBuffer();
  var offset = 0;

  while (offset < input.length) {
    final current = input[offset];

    if (current == r'\' && offset + 1 < input.length) {
      final inlineParen = _PolyMarkdownParser.inlineParenMathPrefix
          .matchAsPrefix(input, offset);
      if (inlineParen != null) {
        buffer.write(_previewMathText(inlineParen[1]!));
        offset = inlineParen.end;
        continue;
      }
      final bracketMath = _PolyMarkdownParser.inlineBracketMathPrefix
          .matchAsPrefix(input, offset);
      if (bracketMath != null) {
        buffer.write(_previewMathText(bracketMath[1]!));
        offset = bracketMath.end;
        continue;
      }
      final escaped = _PolyMarkdownParser.escapedPunctuationPrefix
          .matchAsPrefix(input, offset);
      if (escaped != null) {
        buffer.write(escaped[1]!);
        offset = escaped.end;
        continue;
      }
      if (input[offset + 1] == '(' ||
          input[offset + 1] == ')' ||
          input[offset + 1] == '[' ||
          input[offset + 1] == ']') {
        offset += 2;
        continue;
      }
    }

    if (current == '`') {
      final code = _PolyMarkdownParser.inlineCodePrefix.matchAsPrefix(
        input,
        offset,
      );
      if (code != null) {
        buffer.write(code[2]!);
        offset = code.end;
        continue;
      }
      // Handle truncated code ticks in preview snippets.
      var tickEnd = offset;
      while (tickEnd < input.length && input[tickEnd] == '`') {
        tickEnd++;
      }
      offset = tickEnd;
      continue;
    }

    if (current == r'$') {
      final displayDollar = _PolyMarkdownParser.inlineDoubleDollarPrefix
          .matchAsPrefix(input, offset);
      if (displayDollar != null) {
        buffer.write(_previewMathText(displayDollar[1]!));
        offset = displayDollar.end;
        continue;
      }
      if (offset + 1 < input.length && input[offset + 1] == r'$') {
        offset += 2;
        continue;
      }
      final inlineDollar = _PolyMarkdownParser.tryParseInlineDollarMath(
        input,
        offset,
      );
      if (inlineDollar != null) {
        buffer.write(_previewMathText(inlineDollar.body));
        offset = inlineDollar.end;
        continue;
      }
    }

    if (current == '!') {
      final image = _PolyMarkdownParser.imageLinkPrefix.matchAsPrefix(
        input,
        offset,
      );
      if (image != null) {
        buffer.write(image[1]!);
        offset = image.end;
        continue;
      }
    }

    if (current == '[') {
      final link = _PolyMarkdownParser.markdownLinkPrefix.matchAsPrefix(
        input,
        offset,
      );
      if (link != null) {
        buffer.write(_stripInlineForPreview(link[1]!));
        offset = link.end;
        continue;
      }
    }

    if (current == '*' && (offset == 0 || input[offset - 1] != '*')) {
      final emphasis = _PolyMarkdownParser.asteriskEmphasisPrefix
          .matchAsPrefix(input, offset);
      if (emphasis != null) {
        buffer.write(_stripInlineForPreview(emphasis[2]!));
        offset = emphasis.end;
        continue;
      }
    }

    if (current == '_' &&
        (offset == 0 ||
            !_PolyMarkdownParser.wordCharPattern.hasMatch(input[offset - 1]))) {
      final emphasis = _PolyMarkdownParser.underscoreEmphasisPrefix
          .matchAsPrefix(input, offset);
      if (emphasis != null) {
        buffer.write(_stripInlineForPreview(emphasis[2]!));
        offset = emphasis.end;
        continue;
      }
    }

    if (current == '~' && (offset == 0 || input[offset - 1] != '~')) {
      final strike = _PolyMarkdownParser.strikethroughPrefix.matchAsPrefix(
        input,
        offset,
      );
      if (strike != null) {
        buffer.write(_stripInlineForPreview(strike[1]!));
        offset = strike.end;
        continue;
      }
    }

    buffer.write(current);
    offset++;
  }

  return buffer.toString();
}

String _previewMathText(String formula) {
  final simple = PolyMarkdownDocument.simplifyFormula(formula);
  if (simple != null) return simple;
  return formula.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Parsed representation of a Markdown + LaTeX document backed by an LRU cache.
class PolyMarkdownDocument {
  PolyMarkdownDocument._(this.blocks);

  static const int maxCacheEntries = 64;
  static final LinkedHashMap<String, PolyMarkdownDocument> _cache =
      LinkedHashMap<String, PolyMarkdownDocument>();

  final List<PolyMarkdownBlock> blocks;

  /// Parses [source] into immutable blocks and caches up to 64 documents
  /// using least-recently-used eviction.
  factory PolyMarkdownDocument.parse(String source) {
    final cached = _cache.remove(source);
    if (cached != null) {
      _cache[source] = cached;
      return cached;
    }

    final parsed = PolyMarkdownDocument._(
      List<PolyMarkdownBlock>.unmodifiable(_PolyMarkdownParser.parse(source)),
    );
    if (_cache.length >= maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[source] = parsed;
    return parsed;
  }

  @visibleForTesting
  static void clearCacheForTest() => _cache.clear();

  @visibleForTesting
  static int get cacheLengthForTest => _cache.length;

  /// Converts familiar LaTeX expressions into clean plain-text Unicode when
  /// their meaning survives without full TeX layout.
  static String? simplifyFormula(String formula) {
    final plain = formula
        .replaceAll(RegExp(r'\\(?:d?frac|tfrac)\s*\{1\}\s*\{2\}'), '½')
        .replaceAllMapped(
          RegExp(r'\\(?:text|mathrm)\{([a-zA-Z /]+)\}'),
          (m) => m[1]!,
        )
        .replaceAll(RegExp(r'\\(?:cdot|times)\b'), ' × ')
        .replaceAll(r'\ ', ' ')
        .replaceAll(RegExp(r'\^(?:\{2\}|2)(?!\d)'), '²')
        .replaceAll(RegExp(r'\^(?:\{3\}|3)(?!\d)'), '³')
        .replaceAllMapped(
          RegExp(r'([\p{L}])_\{?k\}?(?![\p{L}])', unicode: true),
          (m) => '${m[1]}ₖ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return plain.isNotEmpty && !RegExp(r'[\\{}_^]').hasMatch(plain)
        ? plain
        : null;
  }
}

sealed class PolyMarkdownBlock {
  const PolyMarkdownBlock();
}

final class PolyHeadingBlock extends PolyMarkdownBlock {
  const PolyHeadingBlock({required this.level, required this.spans});

  final int level;
  final List<PolyInlineNode> spans;
}

final class PolyParagraphBlock extends PolyMarkdownBlock {
  const PolyParagraphBlock({required this.spans});

  final List<PolyInlineNode> spans;
}

final class PolyListItem {
  const PolyListItem({
    required this.marker,
    required this.ordered,
    required this.indentLevel,
    required this.spans,
  });

  final String marker;
  final bool ordered;
  final int indentLevel;
  final List<PolyInlineNode> spans;
}

final class PolyListBlock extends PolyMarkdownBlock {
  const PolyListBlock({required this.items});

  final List<PolyListItem> items;
}

final class PolyBlockquoteBlock extends PolyMarkdownBlock {
  const PolyBlockquoteBlock({required this.blocks});

  final List<PolyMarkdownBlock> blocks;
}

final class PolyCodeBlock extends PolyMarkdownBlock {
  const PolyCodeBlock({required this.language, required this.code});

  final String language;
  final String code;
}

final class PolyMathBlock extends PolyMarkdownBlock {
  const PolyMathBlock({required this.formula});

  final String formula;
}

final class PolyTableBlock extends PolyMarkdownBlock {
  const PolyTableBlock({
    required this.headers,
    required this.alignments,
    required this.rows,
  });

  final List<List<PolyInlineNode>> headers;
  final List<TextAlign> alignments;
  final List<List<List<PolyInlineNode>>> rows;
}

final class PolyHorizontalRuleBlock extends PolyMarkdownBlock {
  const PolyHorizontalRuleBlock();
}

sealed class PolyInlineNode {
  const PolyInlineNode();
}

final class PolyPlainTextNode extends PolyInlineNode {
  const PolyPlainTextNode(this.text);

  final String text;
}

final class PolyStyledNode extends PolyInlineNode {
  const PolyStyledNode({
    required this.children,
    this.bold = false,
    this.italic = false,
    this.strikethrough = false,
  });

  final List<PolyInlineNode> children;
  final bool bold;
  final bool italic;
  final bool strikethrough;
}

final class PolyCodeNode extends PolyInlineNode {
  const PolyCodeNode(this.code);

  final String code;
}

final class PolyMathNode extends PolyInlineNode {
  const PolyMathNode(this.formula, {required this.display});

  final String formula;
  final bool display;
}

final class PolyLinkNode extends PolyInlineNode {
  const PolyLinkNode({required this.label, required this.url});

  final String label;
  final String url;
}

/// Renders Markdown, GFM tables, fenced code blocks, blockquotes, and LaTeX
/// math using native Flutter widgets and theme tokens without HTML/WebView.
class PolyMarkdownView extends StatelessWidget {
  const PolyMarkdownView({
    super.key,
    required this.source,
    this.style,
    this.selectable = true,
    this.blockSpacing = 8,
    this.padding = EdgeInsets.zero,
  }) : _scrollable = false,
       physics = null,
       controller = null,
       shrinkWrap = false;

  const PolyMarkdownView.scrollable({
    super.key,
    required this.source,
    this.style,
    this.selectable = true,
    this.blockSpacing = 10,
    this.padding = EdgeInsets.zero,
    this.physics,
    this.controller,
    this.shrinkWrap = false,
  }) : _scrollable = true;

  final String source;
  final TextStyle? style;
  final bool selectable;
  final double blockSpacing;
  final EdgeInsetsGeometry padding;
  final bool _scrollable;
  final ScrollPhysics? physics;
  final ScrollController? controller;
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) {
    final document = PolyMarkdownDocument.parse(source);
    final baseStyle = (style ?? const TextStyle(fontSize: 16, height: 1.5))
        .copyWith(color: style?.color ?? context.appText);

    if (_scrollable) {
      final listView = ListView.builder(
        controller: controller,
        physics: physics,
        shrinkWrap: shrinkWrap,
        padding: padding,
        itemCount: document.blocks.length,
        itemBuilder: (context, index) {
          final widget = _buildBlock(context, document.blocks[index], baseStyle);
          if (index == document.blocks.length - 1 || blockSpacing <= 0) {
            return widget;
          }
          return Padding(
            padding: EdgeInsets.only(bottom: blockSpacing),
            child: widget,
          );
        },
      );
      return selectable ? SelectionArea(child: listView) : listView;
    }

    if (document.blocks.isEmpty) {
      return padding == EdgeInsets.zero
          ? const SizedBox.shrink()
          : Padding(padding: padding, child: const SizedBox.shrink());
    }

    Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: blockSpacing,
      children: [
        for (final block in document.blocks)
          _buildBlock(context, block, baseStyle),
      ],
    );

    if (padding != EdgeInsets.zero) {
      content = Padding(padding: padding, child: content);
    }

    return selectable ? SelectionArea(child: content) : content;
  }

  Widget _buildBlock(
    BuildContext context,
    PolyMarkdownBlock block,
    TextStyle baseStyle,
  ) {
    return switch (block) {
      PolyHeadingBlock() => _buildHeading(context, block, baseStyle),
      PolyParagraphBlock() => _buildRichText(context, block.spans, baseStyle),
      PolyListBlock() => _buildList(context, block, baseStyle),
      PolyBlockquoteBlock() => _buildBlockquote(context, block, baseStyle),
      PolyCodeBlock() => _PolyCodeBlockWidget(
        language: block.language,
        code: block.code,
        baseStyle: baseStyle,
      ),
      PolyMathBlock() => _buildDisplayMathBlock(block.formula, baseStyle),
      PolyTableBlock() => _buildTable(context, block, baseStyle),
      PolyHorizontalRuleBlock() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Divider(height: 1, thickness: 1, color: context.appBorder),
      ),
    };
  }

  Widget _buildHeading(
    BuildContext context,
    PolyHeadingBlock block,
    TextStyle baseStyle,
  ) {
    final baseFontSize = baseStyle.fontSize ?? 16;
    final headingSize = switch (block.level) {
      1 => baseFontSize + 6,
      2 => baseFontSize + 2,
      3 => baseFontSize + 1,
      4 => baseFontSize,
      _ => (baseFontSize - 1).clamp(13.0, baseFontSize),
    };
    final headingStyle = baseStyle.copyWith(
      fontSize: headingSize,
      height: 1.32,
      fontWeight: block.level == 1
          ? FontWeight.w800
          : block.level == 6
          ? FontWeight.w600
          : FontWeight.w700,
      color: block.level == 6 ? context.appMuted : baseStyle.color,
    );
    return _buildRichText(context, block.spans, headingStyle);
  }

  Widget _buildList(
    BuildContext context,
    PolyListBlock block,
    TextStyle baseStyle,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        for (final item in block.items)
          Padding(
            padding: EdgeInsets.only(left: item.indentLevel * 14.0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.ordered
                      ? item.marker
                      : (item.indentLevel > 0 ? '◦' : '•'),
                  style: baseStyle,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildRichText(context, item.spans, baseStyle),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildBlockquote(
    BuildContext context,
    PolyBlockquoteBlock block,
    TextStyle baseStyle,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: context.appSurfaceAlt,
        borderRadius: const BorderRadius.only(
          topRight: Radius.circular(10),
          bottomRight: Radius.circular(10),
        ),
        border: Border(
          left: BorderSide(color: context.appPrimary, width: 3.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          for (final inner in block.blocks)
            _buildBlock(context, inner, baseStyle),
        ],
      ),
    );
  }

  Widget _buildDisplayMathBlock(String formula, TextStyle baseStyle) {
    final trimmed = formula.trim();
    if (trimmed.isEmpty || formula.length > _maxFormulaLength) {
      return Text(_mathFallbackMessage, style: baseStyle);
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 4),
      alignment: Alignment.center,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Math.tex(
          trimmed,
          textStyle: baseStyle,
          mathStyle: MathStyle.display,
          onErrorFallback: (_) => Text(_mathFallbackMessage, style: baseStyle),
        ),
      ),
    );
  }

  Widget _buildTable(
    BuildContext context,
    PolyTableBlock table,
    TextStyle baseStyle,
  ) {
    final cellStyle = baseStyle.copyWith(
      fontSize: (baseStyle.fontSize ?? 16) - 1.5,
      height: 1.4,
    );
    final headerStyle = cellStyle.copyWith(fontWeight: FontWeight.w700);

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: context.appBorder),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          border: TableBorder.symmetric(
            inside: BorderSide(color: context.appBorder),
          ),
          children: [
            TableRow(
              decoration: BoxDecoration(color: context.appSurfaceAlt),
              children: [
                for (var c = 0; c < table.headers.length; c++)
                  _buildTableCell(
                    context,
                    table.headers[c],
                    headerStyle,
                    table.alignments[c],
                  ),
              ],
            ),
            for (final row in table.rows)
              TableRow(
                children: [
                  for (var c = 0; c < row.length; c++)
                    _buildTableCell(
                      context,
                      row[c],
                      cellStyle,
                      table.alignments[c],
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTableCell(
    BuildContext context,
    List<PolyInlineNode> nodes,
    TextStyle style,
    TextAlign align,
  ) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 240),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: _buildRichText(
          context,
          nodes,
          style,
          textAlign: align,
          inTableCell: true,
        ),
      ),
    );
  }

  Text _buildRichText(
    BuildContext context,
    List<PolyInlineNode> nodes,
    TextStyle baseStyle, {
    TextAlign textAlign = TextAlign.start,
    bool inTableCell = false,
  }) {
    final spans = _buildInlineSpans(
      context,
      nodes,
      baseStyle,
      inTableCell: inTableCell,
    );
    return Text.rich(
      TextSpan(children: spans),
      style: baseStyle,
      textAlign: textAlign,
    );
  }

  List<InlineSpan> _buildInlineSpans(
    BuildContext context,
    List<PolyInlineNode> nodes,
    TextStyle activeStyle, {
    required bool inTableCell,
  }) {
    final spans = <InlineSpan>[];

    for (final node in nodes) {
      switch (node) {
        case PolyPlainTextNode():
          spans.add(TextSpan(text: node.text));
        case PolyCodeNode():
          spans.add(
            TextSpan(
              text: node.code,
              style: TextStyle(
                fontFamily: 'monospace',
                backgroundColor: context.appSubtle,
              ),
            ),
          );
        case PolyLinkNode():
          spans.add(
            TextSpan(
              text: node.label,
              style: TextStyle(
                color: context.appPrimary,
                decoration: TextDecoration.underline,
                decorationColor: context.appPrimary,
              ),
            ),
          );
        case PolyMathNode():
          if (!node.display) {
            final simple = PolyMarkdownDocument.simplifyFormula(node.formula);
            if (simple != null) {
              spans.add(TextSpan(text: simple));
              continue;
            }
          }
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _inlineFormulaWidget(
                node.formula,
                activeStyle,
                display: node.display,
                inTableCell: inTableCell,
              ),
            ),
          );
        case PolyStyledNode():
          final styleDelta = TextStyle(
            fontWeight: node.bold ? FontWeight.w700 : null,
            fontStyle: node.italic ? FontStyle.italic : null,
            decoration: node.strikethrough ? TextDecoration.lineThrough : null,
          );
          if (node.children.length == 1 &&
              node.children.first is PolyPlainTextNode) {
            final plain = node.children.first as PolyPlainTextNode;
            spans.add(TextSpan(text: plain.text, style: styleDelta));
          } else {
            final mergedStyle = activeStyle.merge(styleDelta);
            spans.add(
              TextSpan(
                style: styleDelta,
                children: _buildInlineSpans(
                  context,
                  node.children,
                  mergedStyle,
                  inTableCell: inTableCell,
                ),
              ),
            );
          }
      }
    }

    return spans;
  }

  Widget _inlineFormulaWidget(
    String formula,
    TextStyle style, {
    required bool display,
    required bool inTableCell,
  }) {
    final trimmed = formula.trim();
    if (trimmed.isEmpty || formula.length > _maxFormulaLength) {
      return Text(_mathFallbackMessage, style: style);
    }

    Widget math = Math.tex(
      trimmed,
      textStyle: style,
      mathStyle: display ? MathStyle.display : MathStyle.text,
      onErrorFallback: (_) => Text(_mathFallbackMessage, style: style),
    );

    // flutter_math_fork nodes backed by LayoutBuilderPreserveBaseline return 0
    // intrinsic width during Table(IntrinsicColumnWidth) measurement.
    if (inTableCell && _usesZeroIntrinsicLayout(trimmed)) {
      final minWidth = (trimmed.length * 6.5).clamp(36.0, 180.0);
      math = ConstrainedBox(
        constraints: BoxConstraints(minWidth: minWidth),
        child: math,
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: math,
    );
  }

  bool _usesZeroIntrinsicLayout(String tex) {
    return tex.contains(
      RegExp(
        r'\\(?:sqrt|left|right|overline|underline|widehat|widetilde|xrightarrow|xleftarrow)\b',
      ),
    );
  }
}

class _PolyCodeBlockWidget extends StatefulWidget {
  const _PolyCodeBlockWidget({
    required this.language,
    required this.code,
    required this.baseStyle,
  });

  final String language;
  final String code;
  final TextStyle baseStyle;

  @override
  State<_PolyCodeBlockWidget> createState() => _PolyCodeBlockWidgetState();
}

class _PolyCodeBlockWidgetState extends State<_PolyCodeBlockWidget> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  void _handleCopy() {
    unawaited(Clipboard.setData(ClipboardData(text: widget.code)));
    _resetTimer?.cancel();
    setState(() => _copied = true);
    _resetTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) {
        setState(() => _copied = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.language.trim().isEmpty
        ? 'kode'
        : widget.language.trim();
    final codeStyle = widget.baseStyle.copyWith(
      fontFamily: 'monospace',
      fontSize: ((widget.baseStyle.fontSize ?? 16) - 2).clamp(12.0, 15.0),
      height: 1.45,
    );

    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: context.appSurfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.appBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectionContainer.disabled(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: context.appSubtle,
                border: Border(bottom: BorderSide(color: context.appBorder)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: context.appMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: _handleCopy,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _copied
                                  ? Icons.check_rounded
                                  : Icons.copy_rounded,
                              size: 14,
                              color: _copied
                                  ? context.appSuccess
                                  : context.appMuted,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              _copied ? 'Disalin' : 'Salin',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _copied
                                    ? context.appSuccess
                                    : context.appMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: Text(widget.code, style: codeStyle),
          ),
        ],
      ),
    );
  }
}

class _PolyMarkdownParser {
  static const int _maxBlockquoteDepth = 4;
  static const int _maxInlineDepth = 4;
  static const int _maxInlineMathLength = 512;

  static final backtickFencePattern = RegExp(r'^ {0,3}(`{3,})([^`\r\n]*)$');
  static final tildeFencePattern = RegExp(r'^ {0,3}(~{3,})([^\r\n]*)$');
  static final fencePattern = RegExp(
    r'^ {0,3}(?:(`{3,})([^`\r\n]*)|(~{3,})([^\r\n]*))$',
  );
  static final headingPattern = RegExp(
    r'^ {0,3}(#{1,6})[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*$',
  );
  static final horizontalRulePattern = RegExp(
    r'^ {0,3}(?:(\*[ \t]*){3,}|(-[ \t]*){3,}|(_[ \t]*){3,})$',
  );
  static final blockquotePattern = RegExp(r'^ {0,3}>[ ]?(.*)$');
  static final listItemPattern = RegExp(
    r'^( *)([-+*]|\d{1,9}[.)])[ \t]+(\S.*)$',
  );

  static final singleLineBracketMathPattern = RegExp(
    r'^ {0,3}\\\[(.+?)\\\][ \t]*$',
  );
  static final multiLineBracketOpenPattern = RegExp(r'^ {0,3}\\\[(.*)$');
  static final multiLineBracketClosePattern = RegExp(r'^(.*?)\\\][ \t]*$');

  static final singleLineDollarMathPattern = RegExp(
    r'^ {0,3}\$\$(.+?)\$\$[ \t]*$',
  );
  static final multiLineDollarOpenPattern = RegExp(r'^ {0,3}\$\$(.*)$');
  static final multiLineDollarClosePattern = RegExp(r'^(.*?)\$\$[ \t]*$');

  static final tableSeparatorCellPattern = RegExp(r'^:?-{1,}:?$');
  static final tableSeparatorLinePattern = RegExp(
    r'^\|?[ \t]*:?-{1,}:?[ \t]*(?:\|[ \t]*:?-{1,}:?[ \t]*)+\|?[ \t]*$',
  );

  static final wordCharPattern = RegExp(r'[\p{L}\p{N}_]', unicode: true);
  static final alphaNumericPattern = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static final pureNumberPattern = RegExp(r'^\d+(?:[.,]\d+)*$');
  static final leadingDelimiterPunctuationPattern = RegExp(r'^[,;.!?)\]]');
  static final currencyCommaProsePattern = RegExp(
    r'^\d+(?:[.,]\d+)*(?:[,;]\s+|[)\]])',
  );
  static final currencyWordProsePattern = RegExp(
    r'^\d+(?:[.,]\d+)*(?:[),;.!?]+|\s+)[\p{L}]{2,}',
    unicode: true,
  );

  static final escapedPunctuationPrefix = RegExp(
    r'\\([\\`*_{}\[\]()#+.!<>~|\-$])',
  );
  static final inlineCodePrefix = RegExp(r'(`{1,2})([^\n]+?)\1(?!`)');
  static final inlineParenMathPrefix = RegExp(r'\\\(([^\n]+?)\\\)');
  static final inlineBracketMathPrefix = RegExp(r'\\\[([\s\S]+?)\\\]');
  static final inlineDoubleDollarPrefix = RegExp(r'\$\$([\s\S]+?)\$\$');
  static final asteriskEmphasisPrefix = RegExp(
    r'(\*{1,3})([^\s*](?:[^*\n]*?[^\s*])?)\1(?!\*)',
  );
  static final underscoreEmphasisPrefix = RegExp(
    r'(_{1,3})([^\s_](?:[^_\n]*?[^\s_])?)\1(?![\p{L}\p{N}_])',
    unicode: true,
  );
  static final strikethroughPrefix = RegExp(
    r'~~([^\s~](?:[^~\n]*?[^\s~])?)~~(?!~)',
  );
  static final markdownLinkPrefix = RegExp(
    r'\[([^\]\n]+)\]\((https?://[^\s)]+)\)',
  );
  static final imageLinkPrefix = RegExp(
    r'!\[([^\]\n]*)\]\((https?://[^\s)]+)\)',
  );

  static List<PolyMarkdownBlock> parse(String source) {
    final lines = const LineSplitter().convert(source);
    return _parseLines(lines, depth: 0);
  }

  static List<PolyMarkdownBlock> _parseLines(
    List<String> lines, {
    required int depth,
  }) {
    final blocks = <PolyMarkdownBlock>[];
    final paragraph = <String>[];

    void flushParagraph() {
      if (paragraph.isEmpty) return;
      blocks.add(
        PolyParagraphBlock(
          spans: _parseInline(paragraph.join('\n'), depth: 0),
        ),
      );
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

      final fence = _matchFence(line);
      if (fence != null) {
        flushParagraph();
        final closing = RegExp(
          '^ {0,3}${fence.markerChar}{${fence.markerLength},}[ \\t]*\$',
        );
        final codeLines = <String>[];
        index++;
        while (index < lines.length && !closing.hasMatch(lines[index])) {
          codeLines.add(lines[index++]);
        }
        if (index < lines.length) index++;
        blocks.add(
          PolyCodeBlock(language: fence.language, code: codeLines.join('\n')),
        );
        continue;
      }

      final mathBlock = _tryConsumeDisplayMathBlock(lines, index);
      if (mathBlock != null) {
        flushParagraph();
        blocks.add(PolyMathBlock(formula: mathBlock.formula));
        index = mathBlock.nextIndex;
        continue;
      }

      if (index + 1 < lines.length) {
        final tableBlock = _tryConsumeTable(lines, index);
        if (tableBlock != null) {
          flushParagraph();
          blocks.add(tableBlock.table);
          index = tableBlock.nextIndex;
          continue;
        }
      }

      if (horizontalRulePattern.hasMatch(line)) {
        flushParagraph();
        blocks.add(const PolyHorizontalRuleBlock());
        index++;
        continue;
      }

      final heading = headingPattern.firstMatch(line);
      if (heading != null && heading[2]!.trim().isNotEmpty) {
        flushParagraph();
        blocks.add(
          PolyHeadingBlock(
            level: heading[1]!.length,
            spans: _parseInline(heading[2]!.trim(), depth: 0),
          ),
        );
        index++;
        continue;
      }

      final quoteMatch = blockquotePattern.firstMatch(line);
      if (quoteMatch != null && depth < _maxBlockquoteDepth) {
        flushParagraph();
        final quoteLines = <String>[];
        while (index < lines.length) {
          final currentQuote = blockquotePattern.firstMatch(lines[index]);
          if (currentQuote == null) break;
          quoteLines.add(currentQuote[1]!);
          index++;
        }
        blocks.add(
          PolyBlockquoteBlock(
            blocks: _parseLines(quoteLines, depth: depth + 1),
          ),
        );
        continue;
      }

      var itemMatch = listItemPattern.firstMatch(line);
      if (itemMatch != null) {
        flushParagraph();
        final items = <PolyListItem>[];
        do {
          final spaces = itemMatch![1]!;
          final marker = itemMatch[2]!;
          items.add(
            PolyListItem(
              marker: marker,
              ordered: marker.length > 1,
              indentLevel: (spaces.length ~/ 2).clamp(0, 4),
              spans: _parseInline(itemMatch[3]!, depth: 0),
            ),
          );
          index++;
          itemMatch = index < lines.length
              ? listItemPattern.firstMatch(lines[index])
              : null;
        } while (itemMatch != null);
        blocks.add(PolyListBlock(items: items));
        continue;
      }

      paragraph.add(line);
      index++;
    }

    flushParagraph();
    return blocks;
  }

  static ({String markerChar, int markerLength, String language})? _matchFence(
    String line,
  ) {
    final backtick = backtickFencePattern.firstMatch(line);
    if (backtick != null) {
      final marker = backtick[1]!;
      final info = backtick[2]!.trim();
      final lang = info.isEmpty ? '' : info.split(RegExp(r'\s+')).first;
      return (markerChar: '`', markerLength: marker.length, language: lang);
    }

    final tilde = tildeFencePattern.firstMatch(line);
    if (tilde != null) {
      final marker = tilde[1]!;
      final info = tilde[2]!.trim();
      final lang = info.isEmpty ? '' : info.split(RegExp(r'\s+')).first;
      return (markerChar: '~', markerLength: marker.length, language: lang);
    }
    return null;
  }

  static ({String formula, int nextIndex})? _tryConsumeDisplayMathBlock(
    List<String> lines,
    int startIndex,
  ) {
    final line = lines[startIndex];

    final singleBracket = singleLineBracketMathPattern.firstMatch(line);
    if (singleBracket != null) {
      return (formula: singleBracket[1]!, nextIndex: startIndex + 1);
    }

    final openBracket = multiLineBracketOpenPattern.firstMatch(line);
    if (openBracket != null && !openBracket[1]!.contains(r'\]')) {
      final parts = <String>[
        if (openBracket[1]!.trim().isNotEmpty) openBracket[1]!,
      ];
      var cursor = startIndex + 1;
      while (cursor < lines.length) {
        final closeBracket = multiLineBracketClosePattern.firstMatch(
          lines[cursor],
        );
        if (closeBracket != null) {
          if (closeBracket[1]!.trim().isNotEmpty) {
            parts.add(closeBracket[1]!);
          }
          return (formula: parts.join('\n'), nextIndex: cursor + 1);
        }
        parts.add(lines[cursor]);
        cursor++;
      }
      return null;
    }

    final singleDollar = singleLineDollarMathPattern.firstMatch(line);
    if (singleDollar != null && !singleDollar[1]!.contains(r'$$')) {
      return (formula: singleDollar[1]!, nextIndex: startIndex + 1);
    }

    final openDollar = multiLineDollarOpenPattern.firstMatch(line);
    if (openDollar != null && !openDollar[1]!.contains(r'$$')) {
      final parts = <String>[
        if (openDollar[1]!.trim().isNotEmpty) openDollar[1]!,
      ];
      var cursor = startIndex + 1;
      while (cursor < lines.length) {
        final closeDollar = multiLineDollarClosePattern.firstMatch(
          lines[cursor],
        );
        if (closeDollar != null) {
          if (closeDollar[1]!.trim().isNotEmpty) {
            parts.add(closeDollar[1]!);
          }
          return (formula: parts.join('\n'), nextIndex: cursor + 1);
        }
        parts.add(lines[cursor]);
        cursor++;
      }
    }

    return null;
  }

  static ({PolyTableBlock table, int nextIndex})? _tryConsumeTable(
    List<String> lines,
    int startIndex,
  ) {
    final headerLine = lines[startIndex];
    final separatorLine = lines[startIndex + 1];
    if (!_containsUnescapedPipe(headerLine) ||
        !_containsUnescapedPipe(separatorLine)) {
      return null;
    }

    final headerCells = _splitTableRow(headerLine);
    final alignments = _parseTableAlignments(separatorLine);
    if (headerCells.isEmpty ||
        alignments == null ||
        alignments.length != headerCells.length) {
      return null;
    }

    final parsedHeaders = <List<PolyInlineNode>>[
      for (final cell in headerCells) _parseInline(cell, depth: 0),
    ];

    final rows = <List<List<PolyInlineNode>>>[];
    var cursor = startIndex + 2;
    while (cursor < lines.length) {
      final rowLine = lines[cursor];
      if (rowLine.trim().isEmpty ||
          !_containsUnescapedPipe(rowLine) ||
          _matchFence(rowLine) != null ||
          headingPattern.hasMatch(rowLine) ||
          blockquotePattern.hasMatch(rowLine) ||
          horizontalRulePattern.hasMatch(rowLine)) {
        break;
      }

      final rawCells = _splitTableRow(rowLine);
      final normalized = <List<PolyInlineNode>>[];
      for (var i = 0; i < headerCells.length; i++) {
        final cellText = i < rawCells.length ? rawCells[i] : '';
        normalized.add(_parseInline(cellText, depth: 0));
      }
      rows.add(normalized);
      cursor++;
    }

    return (
      table: PolyTableBlock(
        headers: parsedHeaders,
        alignments: alignments,
        rows: rows,
      ),
      nextIndex: cursor,
    );
  }

  static bool _containsUnescapedPipe(String line) {
    for (var i = 0; i < line.length; i++) {
      if (line[i] == r'\') {
        i++;
        continue;
      }
      if (line[i] == '|') return true;
    }
    return false;
  }

  static List<String> _splitTableRow(String line) {
    final trimmed = line.trim();
    final start = trimmed.startsWith('|') ? 1 : 0;
    var end = trimmed.length;
    if (end > start &&
        trimmed.endsWith('|') &&
        !(trimmed.length >= 2 && trimmed[trimmed.length - 2] == r'\')) {
      end--;
    }

    final cells = <String>[];
    final current = StringBuffer();
    var inCode = false;
    var inMath = false;

    for (var i = start; i < end; i++) {
      final ch = trimmed[i];
      if (ch == r'\' && i + 1 < end) {
        if (trimmed[i + 1] == '|') {
          current.write('|');
          i++;
          continue;
        }
        current.write(ch);
        current.write(trimmed[i + 1]);
        i++;
        continue;
      }
      if (ch == '`') {
        inCode = !inCode;
        current.write(ch);
        continue;
      }
      if (!inCode && ch == r'$') {
        inMath = !inMath;
        current.write(ch);
        continue;
      }
      if (!inCode && !inMath && ch == '|') {
        cells.add(current.toString().trim());
        current.clear();
        continue;
      }
      current.write(ch);
    }

    cells.add(current.toString().trim());
    return cells;
  }

  static List<TextAlign>? _parseTableAlignments(String line) {
    final cells = _splitTableRow(line);
    if (cells.isEmpty) return null;

    final alignments = <TextAlign>[];
    for (final cell in cells) {
      if (!tableSeparatorCellPattern.hasMatch(cell)) {
        return null;
      }
      final left = cell.startsWith(':');
      final right = cell.endsWith(':');
      if (left && right) {
        alignments.add(TextAlign.center);
      } else if (right) {
        alignments.add(TextAlign.right);
      } else {
        alignments.add(TextAlign.left);
      }
    }
    return alignments;
  }

  static List<PolyInlineNode> _parseInline(
    String text, {
    required int depth,
  }) {
    if (text.isEmpty) return const [];
    if (depth >= _maxInlineDepth) return [PolyPlainTextNode(text)];

    final nodes = <PolyInlineNode>[];
    final plainBuffer = StringBuffer();
    var offset = 0;

    void flushPlain() {
      if (plainBuffer.isEmpty) return;
      nodes.add(PolyPlainTextNode(plainBuffer.toString()));
      plainBuffer.clear();
    }

    while (offset < text.length) {
      final current = text[offset];

      if (current == r'\' && offset + 1 < text.length) {
        final parenMath = inlineParenMathPrefix.matchAsPrefix(text, offset);
        if (parenMath != null) {
          flushPlain();
          nodes.add(PolyMathNode(parenMath[1]!, display: false));
          offset = parenMath.end;
          continue;
        }

        final bracketMath = inlineBracketMathPrefix.matchAsPrefix(text, offset);
        if (bracketMath != null) {
          flushPlain();
          nodes.add(PolyMathNode(bracketMath[1]!, display: true));
          offset = bracketMath.end;
          continue;
        }

        final escaped = escapedPunctuationPrefix.matchAsPrefix(text, offset);
        if (escaped != null) {
          plainBuffer.write(escaped[1]!);
          offset = escaped.end;
          continue;
        }
      }

      if (current == '`' && (offset == 0 || text[offset - 1] != '`')) {
        final code = inlineCodePrefix.matchAsPrefix(text, offset);
        if (code != null) {
          final ticks = code[1]!;
          final body = code[2]!;
          if (ticks.length == 2 || !body.contains('`')) {
            flushPlain();
            nodes.add(PolyCodeNode(body));
            offset = code.end;
            continue;
          }
        }
      }

      if (current == r'$') {
        final doubleDollar = inlineDoubleDollarPrefix.matchAsPrefix(
          text,
          offset,
        );
        if (doubleDollar != null) {
          flushPlain();
          nodes.add(PolyMathNode(doubleDollar[1]!, display: true));
          offset = doubleDollar.end;
          continue;
        }

        final inlineDollar = tryParseInlineDollarMath(text, offset);
        if (inlineDollar != null) {
          flushPlain();
          nodes.add(PolyMathNode(inlineDollar.body, display: false));
          offset = inlineDollar.end;
          continue;
        }
      }

      if (current == '*' && (offset == 0 || text[offset - 1] != '*')) {
        final emphasis = asteriskEmphasisPrefix.matchAsPrefix(text, offset);
        if (emphasis != null) {
          flushPlain();
          final marker = emphasis[1]!;
          nodes.add(
            PolyStyledNode(
              bold: marker.length >= 2,
              italic: marker.length.isOdd,
              children: _parseInline(emphasis[2]!, depth: depth + 1),
            ),
          );
          offset = emphasis.end;
          continue;
        }
      }

      if (current == '_' &&
          (offset == 0 || !wordCharPattern.hasMatch(text[offset - 1]))) {
        final emphasis = underscoreEmphasisPrefix.matchAsPrefix(text, offset);
        if (emphasis != null) {
          flushPlain();
          final marker = emphasis[1]!;
          nodes.add(
            PolyStyledNode(
              bold: marker.length >= 2,
              italic: marker.length.isOdd,
              children: _parseInline(emphasis[2]!, depth: depth + 1),
            ),
          );
          offset = emphasis.end;
          continue;
        }
      }

      if (current == '~' && (offset == 0 || text[offset - 1] != '~')) {
        final strike = strikethroughPrefix.matchAsPrefix(text, offset);
        if (strike != null) {
          flushPlain();
          nodes.add(
            PolyStyledNode(
              strikethrough: true,
              children: _parseInline(strike[1]!, depth: depth + 1),
            ),
          );
          offset = strike.end;
          continue;
        }
      }

      if (current == '[') {
        final link = markdownLinkPrefix.matchAsPrefix(text, offset);
        if (link != null) {
          flushPlain();
          nodes.add(PolyLinkNode(label: link[1]!, url: link[2]!));
          offset = link.end;
          continue;
        }
      }

      plainBuffer.write(current);
      offset++;
    }

    flushPlain();
    return nodes;
  }

  static ({String body, int end})? tryParseInlineDollarMath(
    String text,
    int start,
  ) {
    if (start + 2 >= text.length ||
        text[start] != r'$' ||
        text[start + 1] == r'$') {
      return null;
    }
    if (start > 0) {
      final prev = text[start - 1];
      if (prev == r'$' || prev == r'\' || alphaNumericPattern.hasMatch(prev)) {
        return null;
      }
    }
    if (_isWhitespace(text[start + 1])) {
      return null;
    }

    for (var i = start + 1; i < text.length; i++) {
      final ch = text[i];
      if (ch == '\n' || ch == '\r') {
        return null;
      }
      if (ch == r'\') {
        i++;
        continue;
      }
      if (ch == r'$') {
        if (i + 1 < text.length && text[i + 1] == r'$') {
          return null;
        }
        final body = text.substring(start + 1, i);
        if (body.isEmpty ||
            body.length > _maxInlineMathLength ||
            _isWhitespace(body[0]) ||
            _isWhitespace(body[body.length - 1])) {
          return null;
        }
        if (i + 1 < text.length &&
            alphaNumericPattern.hasMatch(text[i + 1])) {
          return null;
        }
        if (pureNumberPattern.hasMatch(body) ||
            leadingDelimiterPunctuationPattern.hasMatch(body) ||
            (!alphaNumericPattern.hasMatch(body) && !body.contains(r'\')) ||
            currencyCommaProsePattern.hasMatch(body) ||
            currencyWordProsePattern.hasMatch(body)) {
          return null;
        }
        return (body: body, end: i + 1);
      }
    }

    return null;
  }

  static bool _isWhitespace(String ch) =>
      ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r';
}
