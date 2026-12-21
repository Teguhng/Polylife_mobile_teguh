import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';
import 'package:mobile_ver/core/widgets/poly_markdown_view.dart';
import 'package:mobile_ver/features/ai/widgets/ai_reply_markdown.dart';

void main() {
  setUp(() {
    PolyMarkdownDocument.clearCacheForTest();
  });

  group('PolyMarkdownDocument LRU cache', () {
    test('caches identical document instances and evicts at max 64 entries', () {
      final zero = PolyMarkdownDocument.parse('entry-0');
      final one = PolyMarkdownDocument.parse('entry-1');
      expect(identical(PolyMarkdownDocument.parse('entry-0'), zero), isTrue);

      for (var i = 2; i < PolyMarkdownDocument.maxCacheEntries; i++) {
        PolyMarkdownDocument.parse('entry-$i');
      }
      expect(
        PolyMarkdownDocument.cacheLengthForTest,
        PolyMarkdownDocument.maxCacheEntries,
      );

      // Re-access entry-0 so entry-1 becomes the least recently used entry.
      expect(identical(PolyMarkdownDocument.parse('entry-0'), zero), isTrue);

      // Adding a 65th unique entry evicts entry-1 while retaining entry-0.
      PolyMarkdownDocument.parse('entry-64');
      expect(
        PolyMarkdownDocument.cacheLengthForTest,
        PolyMarkdownDocument.maxCacheEntries,
      );
      expect(identical(PolyMarkdownDocument.parse('entry-0'), zero), isTrue);
      expect(identical(PolyMarkdownDocument.parse('entry-1'), one), isFalse);
    });
  });

  group('stripMarkdownForPreview', () {
    test('strips markdown and latex delimiters while keeping currency and identifiers', () {
      const raw = r'''
## Ringkasan **Mingguan**

> Kutipan *penting* dan ~~coret~~ dari [PolyLife](https://polylife.site)

- Item pertama `kode_inline`
- Rumus \(\frac{1}{2} \times 4\ \text{kg}\) dan $E = mc^2$
- Biaya $10, $5.00, serta $100 tetap utuh

| Kolom | Nilai |
| --- | --- |
| A | $100 |

```dart
final x = 42;
```

ID nilai_awal_bulan dan \*literal\*.
''';

      final preview = stripMarkdownForPreview(raw);
      expect(preview, contains('Ringkasan Mingguan'));
      expect(preview, contains('Kutipan penting dan coret dari PolyLife'));
      expect(preview, contains('Item pertama kode_inline'));
      expect(preview, contains('Rumus ½ × 4 kg dan E = mc²'));
      expect(preview, contains(r'Biaya $10, $5.00, serta $100 tetap utuh'));
      expect(preview, contains(r'Kolom Nilai A $100'));
      expect(preview, contains('final x = 42;'));
      expect(preview, contains('ID nilai_awal_bulan dan *literal*.'));
      expect(preview, isNot(contains('##')));
      expect(preview, isNot(contains('**')));
      expect(preview, isNot(contains('```')));
      expect(preview, isNot(contains('|---|')));
    });

    test('handles multiline math and truncated preview delimiters cleanly', () {
      const raw = r'''$$
\frac{1}{2} x^2
$$
Teks **lanjutan''';
      final preview = stripMarkdownForPreview(raw);
      expect(preview, contains('½ x²'));
      expect(preview, isNot(contains(r'$$')));
      expect(stripMarkdownForPreview('   \n  '), isEmpty);
    });
  });

  group('PolyMarkdownView widgets', () {
    for (final brightness in Brightness.values) {
      testWidgets(
        'renders tables, blockquotes, rules, math, and code at 320dp (${brightness.name})',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(320, 640);
          addTearDown(tester.view.reset);

          final theme = ThemeData(
            useMaterial3: true,
            brightness: brightness,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF4F46E5),
              brightness: brightness,
            ),
          );

          const markdown = r'''
# Judul Utama

> Kutipan penting dengan **tebal** dan `kode`.
> - Poin kutipan

---

| Mata Kuliah | Rumus | Nilai |
| :--- | :---: | ---: |
| Fisika | $\sqrt{x^2 + y^2}$ | $100 |
| Kimia | `H2O` | **95** |

$$
\sum_{i=1}^{n} i = \frac{n(n+1)}{2}
$$

\[
\int_0^1 \frac{x^2}{1+x^2}\,dx
\]

```dart
void main() => print('sangat panjang sekali untuk menguji horizontal scroll pada 320dp');
```

<script>alert('xss')</script>
''';

          late Color expectedSurfaceAlt;
          late Color expectedBorder;

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    expectedSurfaceAlt = context.appSurfaceAlt;
                    expectedBorder = context.appBorder;
                    return const SingleChildScrollView(
                      padding: EdgeInsets.all(12),
                      child: PolyMarkdownView(source: markdown),
                    );
                  },
                ),
              ),
            ),
          );

          expect(find.text('Judul Utama'), findsOneWidget);
          expect(find.text('Kutipan penting dengan tebal dan kode.'), findsOneWidget);
          expect(find.text('Poin kutipan'), findsOneWidget);
          expect(find.byType(Divider), findsOneWidget);
          expect(find.byType(Table), findsOneWidget);
          expect(find.text('Fisika'), findsOneWidget);
          expect(find.text(r'$100'), findsOneWidget);
          expect(find.text('dart'), findsOneWidget);
          expect(find.text('Salin'), findsOneWidget);
          expect(find.text("<script>alert('xss')</script>"), findsOneWidget);

          // 2 display math blocks + 1 inline sqrt in table cell.
          expect(find.byType(Math), findsNWidgets(3));

          final table = tester.widget<Table>(find.byType(Table));
          final headerDecoration =
              table.children.first.decoration as BoxDecoration?;
          expect(headerDecoration?.color, expectedSurfaceAlt);
          expect(table.border?.horizontalInside.color, expectedBorder);

          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('inline dollar math distinguishes real math from currency and outer whitespace', (
      tester,
    ) async {
      const source = r'''
Harga buku $10, ongkos $5.00, total $100, kisaran $10-$20, dan ($10) atau ($\alpha$).
Spasi luar $ x $, $x $, dan $ x$ bukan rumus.
Rumus valid: $\frac{a}{b}$, $E = mc^2$, $\frac{1}{2} \times 4\ \text{kg}$, serta $x = 10$.
''';

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: PolyMarkdownView(source: source)),
        ),
      );

      // $\alpha$ and $\frac{a}{b}$ use Math.tex; $E = mc^2$,
      // $\frac{1}{2} \times 4\ \text{kg}$, and $x = 10$ simplify to plain text.
      expect(find.byType(Math), findsNWidgets(2));
      expect(
        find.textContaining(r'Harga buku $10, ongkos $5.00, total $100'),
        findsOneWidget,
      );
      expect(find.textContaining(r'kisaran $10-$20'), findsOneWidget);
      expect(
        find.textContaining(r'Spasi luar $ x $, $x $, dan $ x$ bukan rumus.'),
        findsOneWidget,
      );
      expect(find.textContaining('E = mc²'), findsOneWidget);
      expect(find.textContaining('½ × 4 kg'), findsOneWidget);
      expect(find.textContaining('x = 10'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('enforces 2048-char formula limit and invalid TeX fallback', (
      tester,
    ) async {
      final longFormula = 'x + ' * 520;
      final source = '''
\$\$
$longFormula
\$\$

\\[
\\invalidtexcommand{abc}
\\]
''';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PolyMarkdownView(source: source)),
        ),
      );

      expect(find.text('Rumus tidak dapat ditampilkan.'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('code block Salin button copies to clipboard and toggles Disalin for 1.5s', (
      tester,
    ) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      const source = '''
~~~python
print("Halo PolyLife")
~~~
''';

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: PolyMarkdownView(source: source)),
        ),
      );

      expect(find.text('python'), findsOneWidget);
      expect(find.text('Salin'), findsOneWidget);

      await tester.tap(find.text('Salin'));
      await tester.pump();

      expect(copiedText, 'print("Halo PolyLife")');
      expect(find.text('Disalin'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.text('Disalin'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Salin'), findsOneWidget);
      expect(find.byIcon(Icons.copy_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PolyMarkdownView.scrollable uses ListView.builder and scrolls long notes', (
      tester,
    ) async {
      final blocks = List.generate(
        40,
        (i) => '## Bagian $i\n\nIsi catatan bagian ke-$i dengan **tebal**.\n',
      ).join('\n');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PolyMarkdownView.scrollable(
              source: blocks,
              padding: const EdgeInsets.all(16),
            ),
          ),
        ),
      );

      expect(find.byType(ListView), findsOneWidget);
      expect(find.text('Bagian 0'), findsOneWidget);
      expect(find.text('Bagian 39'), findsNothing);

      await tester.scrollUntilVisible(
        find.text('Bagian 39'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Bagian 39'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AiReplyMarkdown preserves bold streaming span and simple formula output', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AiReplyMarkdown(source: '**Jadwal berikutnya**'),
                AiReplyMarkdown(
                  source:
                      r'Energi kinetik = \(\frac{1}{2} \times 4\ \text{kg} \times (6\ \text{m/s})^2 = 72\ \text{J}\).',
                ),
              ],
            ),
          ),
        ),
      );

      final preview = find.text('Jadwal berikutnya');
      expect(preview, findsOneWidget);
      final previewSpan = tester.widget<Text>(preview).textSpan;
      expect(
        (previewSpan as TextSpan).children?.single.style?.fontWeight,
        FontWeight.w700,
      );
      expect(
        find.text('Energi kinetik = ½ × 4 kg × (6 m/s)² = 72 J.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
