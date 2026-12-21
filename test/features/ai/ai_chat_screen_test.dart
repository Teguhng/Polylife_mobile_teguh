import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_ver/features/ai/models/ai_assistant_preferences.dart';
import 'package:mobile_ver/features/ai/models/ai_chat_models.dart';
import 'package:mobile_ver/features/ai/services/ai_chat_service.dart';
import 'package:mobile_ver/features/ai/services/ai_thinking_sync.dart';
import 'package:mobile_ver/features/ai/views/ai_chat_screen.dart';
import 'package:mobile_ver/features/ai/widgets/ai_chat_widgets.dart';
import 'package:mobile_ver/features/ai/widgets/ai_process_accordion.dart';
import 'package:mobile_ver/features/ai/widgets/ai_turn_navigator.dart';

class _ChatService extends AiChatService {
  final sent = <String>[];
  int polls = 0;
  int entitlementRequests = 0;

  @override
  Future<AiAssistantPreferences> assistantPreferences() async {
    throw const AiChatApiException('Not configured in fake', statusCode: 404);
  }

  @override
  Future<AiWelcomePrompt> welcomePrompt() async => AiWelcomePrompt.fallback;

  @override
  Future<Map<String, dynamic>?> entitlement() async {
    entitlementRequests++;
    return {
      'plan_name': 'Free',
      'monthly_token_limit': 60000,
      'monthly_tokens_remaining': 45000,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> sessions() async => [
    {'id': 17, 'title': 'Jadwal minggu ini'},
  ];

  @override
  Future<Map<String, dynamic>> messages(int sessionId) async => {
    'messages': [
      {'role': 'user', 'content': 'Apa jadwal kuliah saya?'},
      {'role': 'assistant', 'content': '1. **Kuliah berikutnya:** hari Senin.'},
    ],
  };

  @override
  Future<Map<String, dynamic>> send(
    String message, {
    int? sessionId,
    AiThinkingEffort? thinkingEffort,
    String? welcomePromptKey,
  }) async {
    sent.add(message);
    return {'session_id': 17, 'run_id': 3};
  }

  @override
  Future<Map<String, dynamic>> run(int runId) async => ++polls == 1
      ? {'status': 'running', 'partial_reply': '**Jadwal berikutnya**'}
      : {'status': 'success', 'reply': '- **Jadwal berikutnya:** hari Senin.'};
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'compose, stream and open history on a narrow ${brightness.name} screen',
      (tester) async {
        final service = _ChatService();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: AiChatScreen(service: service),
          ),
        );
        await tester.pumpAndSettle();
        final send = find.byTooltip('Kirim pesan');
        bool canSend() =>
            tester
                .widget<IconButton>(
                  find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
                )
                .onPressed !=
            null;
        expect(canSend(), isFalse);
        await tester.tap(find.text('Cek jadwal kuliah'));
        await tester.pump();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          contains('jadwal'),
        );
        expect(service.sent, isEmpty);

        tester.view.viewInsets = const FakeViewPadding(bottom: 270);
        await tester.enterText(
          find.byType(TextField),
          'Cek jadwal saya\nuntuk minggu ini.',
        );
        await tester.pumpAndSettle();
        expect(tester.getBottomRight(send).dy, lessThanOrEqualTo(370));
        expect(canSend(), isTrue);
        await tester.tap(send);
        await tester.pump();
        expect(service.sent, ['Cek jadwal saya\nuntuk minggu ini.']);
        expect(canSend(), isFalse);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        final preview = find.text('Jadwal berikutnya');
        expect(preview, findsOneWidget);
        final previewSpan = tester.widget<Text>(preview).textSpan;
        expect(
          (previewSpan as TextSpan).children?.single.style?.fontWeight,
          FontWeight.w700,
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.text('Jadwal berikutnya: hari Senin.'), findsOneWidget);
        expect(find.text('•'), findsOneWidget);
        expect(find.text('Sedang menyiapkan jawaban…'), findsNothing);
        expect(service.entitlementRequests, 0);

        tester.view.resetViewInsets();
        await tester.tap(find.byTooltip('Riwayat percakapan'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Jadwal minggu ini'));
        await tester.pumpAndSettle();
        expect(find.text('Kuliah berikutnya: hari Senin.'), findsOneWidget);
        expect(find.text('1.'), findsOneWidget);
        await tester.tap(find.byTooltip('Percakapan baru'));
        await tester.pumpAndSettle();
        expect(find.text('Cek jadwal kuliah'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('shows simple math as text and renders complex LaTeX', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AiChatReply(
            text: r'''
Energi kinetik = \(\frac{1}{2} \times 4\ \text{kg} \times (6\ \text{m/s})^2 = 72\ \text{J}\).

\[
\int_0^1 \frac{x^2}{1+x^2}\,dx
\]

Kode: `\(\frac{1}{2}\)`
''',
          ),
        ),
      ),
    );
    expect(
      find.text('Energi kinetik = ½ × 4 kg × (6 m/s)² = 72 J.'),
      findsOneWidget,
    );
    expect(find.byType(Math), findsOneWidget);
    expect(find.text(r'Kode: \(\frac{1}{2}\)'), findsOneWidget);
    expect(find.text('Rumus tidak dapat ditampilkan.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('formats Markdown without changing code or incomplete text', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AiChatReply(
            text: r'''
## Ringkasan

- **Total pengeluaran:** Rp 9.000
- *Sisa anggaran:* Rp 6.000

ID nilai_awal_bulan dan \*literal\*.

```txt
- **sintaks asli**
```

Kalimat **belum selesai
''',
          ),
        ),
      ),
    );

    expect(find.text('Ringkasan'), findsOneWidget);
    expect(find.text('•'), findsNWidgets(2));
    expect(find.text('Total pengeluaran: Rp 9.000'), findsOneWidget);
    expect(find.text('Sisa anggaran: Rp 6.000'), findsOneWidget);
    expect(find.text('ID nilai_awal_bulan dan *literal*.'), findsOneWidget);
    expect(find.text('- **sintaks asli**'), findsOneWidget);
    expect(find.text('Kalimat **belum selesai'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'history delete confirms, preserves failures, and clears the active chat',
    (tester) async {
      final service = _DeletingChatService();
      await tester.pumpWidget(
        MaterialApp(home: AiChatScreen(service: service)),
      );
      await tester.pumpAndSettle();
      final history = find.byTooltip('Riwayat percakapan');
      const activeTitle = 'Jadwal minggu ini';
      const otherTitle = 'Chat lain';

      Future<void> openDelete(String title) async {
        final row = find.widgetWithText(ListTile, title);
        await tester.tap(
          find.descendant(of: row, matching: find.byTooltip('Opsi percakapan')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hapus percakapan'));
        await tester.pumpAndSettle();
      }

      await tester.tap(history);
      await tester.pumpAndSettle();
      await tester.tap(find.text(activeTitle));
      await tester.pumpAndSettle();
      expect(find.text('Kuliah berikutnya: hari Senin.'), findsOneWidget);

      await tester.tap(history);
      await tester.pumpAndSettle();
      await openDelete(activeTitle);
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
      expect(service.deleteAttempts, isEmpty);

      await openDelete(otherTitle);
      await tester.tap(find.text('Hapus'));
      await tester.pumpAndSettle();
      expect(find.text(otherTitle), findsNothing);
      expect(find.text('Kuliah berikutnya: hari Senin.'), findsOneWidget);

      await openDelete(activeTitle);
      await tester.tap(find.text('Hapus'));
      await tester.pumpAndSettle();
      expect(
        find.text('Percakapan belum bisa dihapus. Coba lagi.'),
        findsOneWidget,
      );
      expect(find.text(activeTitle), findsOneWidget);

      await openDelete(activeTitle);
      await tester.tap(find.text('Hapus'));
      await tester.pumpAndSettle();
      expect(find.text('Belum ada percakapan.'), findsOneWidget);
      expect(service.deleteAttempts, [18, 17, 17]);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Kuliah berikutnya: hari Senin.'), findsNothing);
      expect(find.text('Cek jadwal kuliah'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows the 402 upgrade notice without a quota banner', (
    tester,
  ) async {
    final service = _QuotaBlockedChatService();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(home: AiChatScreen(service: service)));
    await tester.pumpAndSettle();

    expect(find.text('Free'), findsNothing);
    expect(find.textContaining('45K'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Tes kuota');
    await tester.pump();
    await tester.tap(find.byTooltip('Kirim pesan'));
    await tester.pumpAndSettle();

    expect(find.text('Kuota 3 chat harian habis.'), findsOneWidget);
    expect(service.entitlementRequests, 0);
    expect(
      find.text('Kelola atau tingkatkan paket AI Anda melalui web PolyLife.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('PolyBot opens a keyboard-safe editor with cancel and retry', (
    tester,
  ) async {
    final service = _AssistantSettingsChatService();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: AiChatScreen(service: service),
      ),
    );
    await tester.pumpAndSettle();

    final open = find.text('PolyBot');
    final name = find.byType(TextFormField).first;
    final save = find.widgetWithText(FilledButton, 'Simpan pengaturan');

    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('Asisten, dengan gayamu'), findsOneWidget);
    expect(find.text('Eco sesuai paket aktif'), findsOneWidget);
    expect(find.text('High'), findsNothing);
    expect(find.text('Nama asisten'), findsOneWidget);
    expect(find.text('Opsional'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Sahabat mahasiswa')).dy,
      tester.getTopLeft(find.text('Santai')).dy,
    );

    await tester.enterText(name, 'Draf');
    tester.view.viewInsets = const FakeViewPadding(bottom: 270);
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(save).dy, lessThanOrEqualTo(370));
    await tester.tap(find.byTooltip('Tutup pengaturan asisten'));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(service.updates, isEmpty);

    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(name).controller!.text, 'PolyBot');
    await tester.enterText(name, 'Mentor');
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      find.text('Pengaturan belum bisa disimpan. Coba lagi.'),
      findsOneWidget,
    );
    expect(find.text('Mentor'), findsOneWidget);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(service.updates, [
      {'assistant_name': 'Mentor'},
      {'assistant_name': 'Mentor'},
    ]);
    expect(find.text('Pengaturan asisten tersimpan.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'welcome prompt, assistant name, thinking picker & 4s sync at 320x640 ${brightness.name}',
      (tester) async {
        final service = _FeatureChatService();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: AiChatScreen(service: service),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Mentor Kampus'), findsOneWidget);
        final welcomeText = tester.widget<Text>(
          find.text('Cicil yang paling dekat dulu?'),
        );
        expect(welcomeText.style?.fontSize, 28);
        expect(welcomeText.maxLines, 3);
        expect(find.text('Cek jadwal kuliah'), findsOneWidget);
        expect(find.text('Urutkan tugas saya'), findsOneWidget);
        expect(find.text('Ringkas pengeluaran'), findsOneWidget);
        expect(find.text('Penalaran · Low'), findsOneWidget);

        // Open thinking picker sheet and inspect unlocked + locked tiers.
        await tester.tap(find.text('Penalaran · Low'));
        await tester.pumpAndSettle();
        expect(find.text('Tingkat penalaran'), findsOneWidget);
        expect(find.text('Off'), findsOneWidget);
        expect(find.text('Low'), findsOneWidget);
        expect(find.text('High'), findsOneWidget);
        expect(find.text('Max'), findsOneWidget);
        expect(find.text('Tersedia di paket Pro'), findsOneWidget);

        // Select High -> closes sheet, updates pill, composer glows while pending/saving, then fades after 4s sync.
        await tester.tap(find.text('High'));
        await tester.pump(const Duration(milliseconds: 240));
        expect(find.text('Penalaran · High'), findsOneWidget);
        expect(service.syncedEfforts, isEmpty);
        final glowingBox = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(AiChatComposer),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).borderRadius ==
                      BorderRadius.circular(25),
            ),
          ),
        );
        expect((glowingBox.decoration as BoxDecoration).boxShadow, isNotEmpty);

        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(service.syncedEfforts, [AiThinkingEffort.high]);
        final settledBox = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(AiChatComposer),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).borderRadius ==
                      BorderRadius.circular(25),
            ),
          ),
        );
        expect((settledBox.decoration as BoxDecoration).boxShadow, isNull);

        // Syncs cleanly with AiAssistantSettingsSheet (name + effort).
        await tester.tap(find.text('Mentor Kampus'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField).first, 'Mentor Pro');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        final offChip = find.widgetWithText(ChoiceChip, 'Off');
        await tester.ensureVisible(offChip);
        await tester.pumpAndSettle();
        await tester.tap(offChip);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Simpan pengaturan'));
        await tester.pumpAndSettle();
        expect(find.text('Mentor Pro'), findsOneWidget);
        expect(find.text('Penalaran · Off'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        // Turn 1 sends welcome_prompt_key + thinkingEffort and consumes the key.
        await tester.enterText(find.byType(TextField), 'Iya boleh');
        await tester.pump();
        await tester.tap(find.byTooltip('Kirim pesan'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();

        expect(service.sentPayloads.first['welcomePromptKey'], 'urgent_deadline');
        expect(service.sentPayloads.first['thinkingEffort'], AiThinkingEffort.off);

        // Turn 2 must NOT resend welcome_prompt_key.
        await tester.enterText(find.byType(TextField), 'Lanjut');
        await tester.pump();
        await tester.tap(find.byTooltip('Kirim pesan'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(service.sentPayloads[1]['welcomePromptKey'], isNull);

        // New conversation refreshes welcome prompt cleanly.
        await tester.tap(find.byTooltip('Percakapan baru'));
        await tester.pumpAndSettle();
        expect(find.text('Siap mulai hari ini?'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Proses AI expands downward without scrolling and pauses auto-follow while streaming',
    (tester) async {
      final service = _StreamingProcessChatService();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(home: AiChatScreen(service: service)),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Cek jadwal hari ini');
      await tester.pump();
      await tester.tap(find.byTooltip('Kirim pesan'));
      await tester.pump();

      // Poll 1: live process arrives.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      final summaryFinder = find.text('Proses AI · 2 dtk · 1 skrip');
      expect(summaryFinder, findsOneWidget);
      final accordion = tester.widget<AnimatedSize>(
        find.descendant(
          of: find.byType(AiProcessAccordion),
          matching: find.byType(AnimatedSize),
        ),
      );
      expect(accordion.alignment, Alignment.topCenter);

      final beforeSummaryTop = tester.getTopLeft(summaryFinder).dy;
      final scrollBefore = tester
          .widget<ListView>(find.byType(ListView))
          .controller!
          .offset;

      await tester.tap(summaryFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Header stays anchored at top (expanded downward) and did not scroll list.
      expect(tester.getTopLeft(summaryFinder).dy, beforeSummaryTop);
      expect(find.text('Menjalankan skrip jadwal'), findsOneWidget);
      expect(
        tester.widget<ListView>(find.byType(ListView)).controller!.offset,
        scrollBefore,
      );

      // Subsequent poll with partial reply does not force scroll while auto-follow paused.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('Ringkasan jadwal tersedia.'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Semua jadwal selesai dicek.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'turn navigator hides under 3 turns, caps at 7 dots + pills, taps & drags at 320x640 ${brightness.name}',
      (tester) async {
        final service = _MultiTurnChatService(turnCount: 12);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: AiChatScreen(service: service),
          ),
        );
        await tester.pumpAndSettle();

        // Open 2-turn session -> navigator hidden, padding right = 18.
        await tester.tap(find.byTooltip('Riwayat percakapan'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sesi Singkat'));
        await tester.pumpAndSettle();
        expect(find.byType(AiTurnNavigator), findsNothing);
        final shortList = tester.widget<ListView>(find.byType(ListView));
        expect((shortList.padding! as EdgeInsets).right, 18);

        // Open 12-turn session -> navigator visible with width 20 & right padding 22.
        await tester.tap(find.byTooltip('Riwayat percakapan'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sesi Panjang'));
        await tester.pumpAndSettle();
        expect(find.byType(AiTurnNavigator), findsOneWidget);
        final longList = tester.widget<ListView>(find.byType(ListView));
        expect((longList.padding! as EdgeInsets).right, 22);

        // Capped at 7 visible dots + top pill(s).
        expect(find.bySemanticsLabel(RegExp(r'^Lompat ke pesan ')), findsNWidgets(7));
        final topPill = find.bySemanticsLabel(RegExp(r'^Buka pesan ')).first;
        expect(topPill, findsOneWidget);

        // Expand top pill -> reveals earlier turns and shows bottom pill.
        await tester.tap(topPill);
        await tester.pumpAndSettle();
        final dot1 = find.bySemanticsLabel('Lompat ke pesan 1 dari 12');
        expect(dot1, findsOneWidget);
        expect(tester.getSize(dot1).width, 20);
        expect(find.bySemanticsLabel('Buka pesan 8 sampai 12'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();

        // Tap dot 1 -> scrolls smoothly and shows preview bubble "1 dari 12", then auto-hides.
        await tester.tap(dot1);
        await tester.pumpAndSettle();
        expect(find.text('1 dari 12'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AiTurnNavigator),
            matching: find.textContaining('Pertanyaan ke-1:'),
          ),
          findsOneWidget,
        );

        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        expect(find.text('1 dari 12'), findsNothing);

        // Drag vertically down the dot rail -> updates preview and scrolls on release.
        await tester.drag(dot1, const Offset(0, 48));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();

        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _AssistantSettingsChatService extends _ChatService {
  final updates = <Map<String, String?>>[];
  String name = 'PolyBot';

  @override
  Future<AiAssistantPreferences> assistantPreferences() async =>
      AiAssistantPreferences(
        name: name,
        tone: AiAssistantTone.friendlyPeer,
        instructions: null,
        allowedModes: const {AiResponseMode.eco},
        defaultMode: AiResponseMode.eco,
        thinkingEffort: AiThinkingEffort.low,
        maxThinkingEffort: AiThinkingEffort.low,
      );

  @override
  Future<AiResponseMode?> preferredResponseMode() async => null;

  @override
  Future<AiAssistantPreferences> updateAssistantPreferences(
    Map<String, String?> changes,
  ) async {
    updates.add(changes);
    if (updates.length == 1) throw StateError('Fixture server unavailable');
    name = changes['assistant_name']!;
    return assistantPreferences();
  }
}

class _DeletingChatService extends _ChatService {
  final deleteAttempts = <int>[];

  @override
  Future<List<Map<String, dynamic>>> sessions() async => [
    ...await super.sessions(),
    {'id': 18, 'title': 'Chat lain'},
  ];

  @override
  Future<void> deleteSession(int sessionId) async {
    deleteAttempts.add(sessionId);
    if (deleteAttempts.length == 2) {
      throw const AiChatApiException('Gangguan server', statusCode: 503);
    }
  }
}

class _QuotaBlockedChatService extends _ChatService {
  @override
  Future<Map<String, dynamic>> send(
    String message, {
    int? sessionId,
    AiThinkingEffort? thinkingEffort,
    String? welcomePromptKey,
  }) async {
    throw const AiChatApiException(
      'Kuota 3 chat harian habis.',
      statusCode: 402,
      code: 'monthly_token_limit_exceeded',
    );
  }
}

class _FeatureChatService extends AiChatService {
  final sentPayloads = <Map<String, Object?>>[];
  final syncedEfforts = <AiThinkingEffort>[];
  String _name = 'Mentor Kampus';
  AiThinkingEffort _effort = AiThinkingEffort.low;
  int _welcomeCalls = 0;
  int _polls = 0;

  @override
  Future<AiAssistantPreferences> assistantPreferences() async =>
      AiAssistantPreferences(
        name: _name,
        tone: AiAssistantTone.friendlyPeer,
        instructions: null,
        allowedModes: const {AiResponseMode.eco, AiResponseMode.standard},
        defaultMode: AiResponseMode.standard,
        thinkingEffort: _effort,
        maxThinkingEffort: AiThinkingEffort.high,
      );

  @override
  Future<AiResponseMode?> preferredResponseMode() async => null;

  @override
  Future<AiAssistantPreferences> updateAssistantPreferences(
    Map<String, String?> changes,
  ) async {
    if (changes['assistant_name'] != null) {
      _name = changes['assistant_name']!;
    }
    if (changes['thinking_effort'] != null) {
      _effort = AiThinkingEffort.parse(changes['thinking_effort']) ?? _effort;
    }
    return assistantPreferences();
  }

  @override
  Future<AiWorkspaceBootstrap> loadInitialWorkspace() async =>
      const AiWorkspaceBootstrap(
        sessions: [
          {'id': 1, 'title': 'Diskusi Skripsi'},
        ],
        welcomePrompt: AiWelcomePrompt(
          key: 'urgent_deadline',
          text: 'Cicil yang paling dekat dulu?',
        ),
      );

  @override
  Future<AiWelcomePrompt> welcomePrompt() async {
    _welcomeCalls++;
    return AiWelcomePrompt(
      key: 'morning',
      text: _welcomeCalls == 1
          ? 'Siap mulai hari ini?'
          : 'Lanjut apa siang ini?',
    );
  }

  @override
  Future<List<Map<String, dynamic>>> sessions() async => [
    {'id': 1, 'title': 'Diskusi Skripsi'},
  ];

  @override
  Future<AiThinkingSyncResult> syncThinkingEffort(
    AiThinkingEffort effort,
  ) async {
    syncedEfforts.add(effort);
    return AiThinkingSyncResult(
      effort: effort,
      maxEffort: AiThinkingEffort.high,
    );
  }

  @override
  Future<Map<String, dynamic>> send(
    String message, {
    int? sessionId,
    AiThinkingEffort? thinkingEffort,
    String? welcomePromptKey,
  }) async {
    sentPayloads.add({
      'message': message,
      'sessionId': sessionId,
      'thinkingEffort': thinkingEffort,
      'welcomePromptKey': welcomePromptKey,
    });
    _polls = 0;
    return {'session_id': 10, 'run_id': 50 + sentPayloads.length};
  }

  @override
  Future<Map<String, dynamic>> run(int runId) async {
    _polls++;
    if (_polls == 1) {
      return {'status': 'running', 'partial_reply': 'Sebentar…'};
    }
    return {'status': 'success', 'reply': 'Siap, kita cicil sekarang.'};
  }
}

class _StreamingProcessChatService extends _ChatService {
  int _stepPolls = 0;

  @override
  Future<Map<String, dynamic>> run(int runId) async {
    _stepPolls++;
    const processJson = {
      'phase': 'processing',
      'duration_ms': 1600,
      'steps': [
        {
          'kind': 'tool_call',
          'status': 'completed',
          'label': 'Menjalankan skrip jadwal',
          'execution_mode': 'client_script',
          'duration_ms': 800,
        },
      ],
    };
    if (_stepPolls == 1) {
      return {
        'status': 'running',
        'process': processJson,
        'partial_reply': null,
      };
    }
    if (_stepPolls == 2) {
      return {
        'status': 'running',
        'process': processJson,
        'partial_reply': 'Ringkasan jadwal tersedia.',
      };
    }
    return {
      'status': 'success',
      'process': processJson,
      'reply': 'Semua jadwal selesai dicek.',
    };
  }
}

class _MultiTurnChatService extends _ChatService {
  _MultiTurnChatService({required this.turnCount});

  final int turnCount;

  @override
  Future<List<Map<String, dynamic>>> sessions() async => [
    {'id': 1, 'title': 'Sesi Singkat'},
    {'id': 2, 'title': 'Sesi Panjang'},
  ];

  @override
  Future<Map<String, dynamic>> messages(int sessionId) async {
    final count = sessionId == 1 ? 2 : turnCount;
    return {
      'messages': [
        for (var i = 1; i <= count; i++) ...[
          {
            'id': i * 2 - 1,
            'role': 'user',
            'content': 'Pertanyaan ke-$i: Bagaimana progres materi minggu $i?',
            'created_at': '2026-12-20T09:00:00Z',
          },
          {
            'id': i * 2,
            'role': 'assistant',
            'content':
                'Jawaban untuk pertanyaan ke-$i dengan ringkasan detail belajar agar daftar cukup panjang untuk digulir pada layar sempit.',
          },
        ],
      ],
    };
  }
}
