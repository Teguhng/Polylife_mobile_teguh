import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_ver/features/ai/models/ai_assistant_preferences.dart';
import 'package:mobile_ver/features/ai/services/ai_chat_service.dart';
import 'package:mobile_ver/features/ai/views/ai_chat_screen.dart';
import 'package:mobile_ver/features/ai/widgets/ai_chat_widgets.dart';

class _ChatService extends AiChatService {
  final sent = <String>[];
  int polls = 0;
  int entitlementRequests = 0;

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
  Future<Map<String, dynamic>> send(String message, {int? sessionId}) async {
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
  Future<Map<String, dynamic>> send(String message, {int? sessionId}) async {
    throw const AiChatApiException(
      'Kuota 3 chat harian habis.',
      statusCode: 402,
      code: 'monthly_token_limit_exceeded',
    );
  }
}
