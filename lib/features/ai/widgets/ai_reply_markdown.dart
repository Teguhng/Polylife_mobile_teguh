import 'package:flutter/material.dart';
import 'package:mobile_ver/core/widgets/poly_markdown_view.dart';

/// Native formatting for the Markdown commonly used in PolyBot replies.
/// Text outside the supported syntax stays selectable as plain text.
class AiReplyMarkdown extends StatelessWidget {
  const AiReplyMarkdown({super.key, required this.source});

  final String source;

  @override
  Widget build(BuildContext context) => PolyMarkdownView(source: source);
}
