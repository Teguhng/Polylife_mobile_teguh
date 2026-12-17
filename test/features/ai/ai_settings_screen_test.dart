import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mobile_ver/features/ai/models/ai_settings.dart';
import 'package:mobile_ver/features/ai/views/ai_settings_screen.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';

void main() {
  setUpAll(() => initializeDateFormatting('id_ID'));

  testWidgets('settings can retry and show billing on a narrow screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    addTearDown(tester.view.reset);

    final user = User.fromJson({'id': 9, 'name': 'Fixture'});
    var requests = 0;
    final summary = AiSettings.fromJson({
      'entitlement': {
        'plan_name': 'Plus',
        'source_label': 'Aktivasi Super Admin',
        'ends_at': '2026-12-31T12:00:00+07:00',
        'five_hour_token_limit': 100000,
        'five_hour_tokens_used': 20000,
        'allowed_modes': ['eco', 'default'],
        'default_mode': 'eco',
        'max_thinking_effort_label': 'High',
        'input_token_weight': .5,
        'output_token_weight': 2,
      },
      'reset_bank': {
        'enabled': true,
        'cap_pct': 20,
        'available_total': 3,
        'checkpoints': [
          {'title': 'Reset 5 Jam', 'progress_pct': 100, 'can_claim': true},
        ],
      },
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userProvider.overrideWith((ref) => user),
          aiSettingsProvider(user.id).overrideWith((ref) async {
            if (++requests == 1) throw Exception('Offline');
            return summary;
          }),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const AiSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pengaturan AI belum bisa dimuat.'), findsOneWidget);
    await tester.tap(find.text('Coba lagi'));
    await tester.pumpAndSettle();

    expect(requests, 2);
    expect(find.text('Plus'), findsOneWidget);
    expect(find.text('Berlaku sampai'), findsOneWidget);
    expect(find.text('Sisa 80%'), findsOneWidget);
    expect(find.text('Terpakai 20%'), findsOneWidget);
    expect(find.text('Sisa 80.000 token'), findsNothing);
    expect(find.text('Terpakai 20.000 dari 100.000 token'), findsNothing);
    await tester.scrollUntilVisible(find.text('Bank Reset'), 180);
    expect(find.text('Tiket tersedia'), findsOneWidget);
    expect(find.text('Siap diklaim'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Parameter AI'), 180);
    expect(find.text('Eco, Default'), findsOneWidget);
    expect(find.text('High'), findsOneWidget);
    expect(find.text('Bobot token input'), findsNothing);
    expect(find.text('Bobot token output'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
