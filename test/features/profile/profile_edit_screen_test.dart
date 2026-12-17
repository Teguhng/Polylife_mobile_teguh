import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_ver/features/ai/models/ai_settings.dart';
import 'package:mobile_ver/features/ai/providers/ai_plan_provider.dart';
import 'package:mobile_ver/features/ai/views/ai_settings_screen.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';
import 'package:mobile_ver/features/profile/views/profile_edit_screen.dart';
import 'package:mobile_ver/features/profile/views/profile_screen.dart';

User _user({required String name, required String location}) => User.fromJson({
  'id': 42,
  'name': 'Akun uji',
  'email_verified_at': '2026-12-01T00:00:00Z',
  'profile': {'display_name': name, 'location': location},
});

class _ProfileAuth extends AuthController {
  _ProfileAuth(super.ref) : super(autoCheckAuth: false);

  final submissions = <(String, String)>[];

  @override
  Future<AuthActionResult> refreshCurrentUser() async {
    return const AuthActionResult.success('Profil diperbarui.');
  }

  @override
  Future<AuthActionResult> updateProfile({
    required String displayName,
    required String bio,
    required String phone,
    required String dateOfBirth,
    required String gender,
    required String location,
    required String themePreference,
    required String timezone,
    required String locale,
  }) async {
    submissions.add((displayName, location));
    if (submissions.length == 1) {
      return const AuthActionResult.failure('Simpan gagal. Coba lagi.');
    }
    ref.read(userProvider.notifier).state = _user(
      name: displayName,
      location: location,
    );
    return const AuthActionResult.success('Profil berhasil diperbarui.');
  }
}

void main() {
  testWidgets('profile opens AI settings and preserves drafts in its editor', (
    tester,
  ) async {
    late final _ProfileAuth auth;
    final plan = Completer<String?>();
    final container = ProviderContainer(
      overrides: [
        userProvider.overrideWith(
          (ref) => _user(name: 'Nama awal', location: 'Jakarta'),
        ),
        authProvider.overrideWith((ref) => auth),
        aiPlanNameProvider(42).overrideWith((ref) => plan.future),
        aiSettingsProvider(42).overrideWith(
          (ref) => AiSettings.fromJson({
            'entitlement': {'plan_name': 'Plus'},
          }),
        ),
      ],
    );
    addTearDown(container.dispose);
    auth = _ProfileAuth(container.read(Provider<Ref>((ref) => ref)));
    final router = GoRouter(
      initialLocation: '/profile',
      routes: [
        GoRoute(
          path: '/profile',
          builder: (context, state) => const ProfileScreen(),
          routes: [
            GoRoute(
              path: 'ai',
              name: 'ai-settings',
              builder: (context, state) => const AiSettingsScreen(),
            ),
            GoRoute(
              path: 'edit',
              name: 'profile-edit',
              builder: (context, state) => const ProfileEditScreen(),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ThemeData.dark(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(ActionChip, 'Paket AI'), findsOneWidget);
    plan.complete('Plus');
    await tester.pumpAndSettle();
    final planChip = find.widgetWithText(ActionChip, 'Paket Plus');
    expect(planChip, findsOneWidget);
    final badge = tester.widget<ActionChip>(planChip);
    expect(badge.backgroundColor, const Color(0xFF1E1B4B));
    expect(badge.labelStyle?.color, const Color(0xFFC7D2FE));
    expect(badge.side?.style, BorderStyle.solid);
    expect(
      tester.widget<Text>(find.text('Pengguna')).style?.color,
      const Color(0xFFC7D2FE),
    );
    expect(find.text('Email aman'), findsNothing);
    await tester.tap(planChip);
    await tester.pumpAndSettle();
    expect(find.byType(AiSettingsScreen), findsOneWidget);
    expect(find.text('Plus'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();

    final account = find.text('Akun');
    final ai = find.text('Pengaturan AI');
    await tester.scrollUntilVisible(ai, 130);
    expect(find.text('Terverifikasi'), findsOneWidget);
    expect(
      tester.getTopLeft(ai).dy,
      greaterThan(tester.getTopLeft(account).dy),
    );
    expect(find.byType(TextField), findsNothing);
    final edit = find.text('Edit profil');
    await tester.scrollUntilVisible(edit, 130);
    await tester.tap(edit);
    await tester.pumpAndSettle();

    expect(find.byType(ProfileEditScreen), findsOneWidget);
    final name = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.labelText == 'Nama tampilan',
    );
    expect(tester.widget<TextField>(name).controller!.text, 'Nama awal');
    await tester.enterText(name, 'Nama draf');
    container.read(userProvider.notifier).state = _user(
      name: 'Nama dari server',
      location: 'Bandung',
    );
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(name).controller!.text, 'Nama draf');

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final save = find.text('Simpan profil');
    await tester.scrollUntilVisible(
      save,
      180,
      scrollable: find
          .descendant(
            of: find.byType(ProfileEditScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(save.hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(ProfileEditScreen), findsOneWidget);
    expect(find.text('Simpan gagal. Coba lagi.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(save.hitTestable());
    await tester.pumpAndSettle();

    expect(auth.submissions, [
      ('Nama draf', 'Bandung'),
      ('Nama draf', 'Bandung'),
    ]);
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(find.text('Profil berhasil diperbarui.'), findsOneWidget);
  });
}
