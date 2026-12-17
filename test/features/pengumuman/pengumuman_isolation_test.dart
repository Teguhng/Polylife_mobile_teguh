import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_ver/core/config/api_config.dart';
import 'package:mobile_ver/core/media/local_image_cache.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';
import 'package:mobile_ver/features/pengumuman/providers/pengumuman_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

User _makeUser({required int id, required String affiliationName}) {
  return User(
    id: id,
    name: 'User $id',
    email: 'user$id@example.test',
    role: 'user',
    roleLabel: 'Pengguna',
    accountStatus: 'active',
    emailVerifiedAt: '2026-01-01T00:00:00Z',
    affiliation: UserAffiliation(
      type: 'university',
      name: affiliationName,
      studentIdType: 'nim',
      studentIdNumber: '1000$id',
      status: 'verified',
    ),
    profile: UserProfile(
      displayName: 'User $id',
      themePreference: 'system',
      timezone: 'Asia/Jakarta',
      locale: 'id',
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  final secureStorage = <String, String>{};

  setUp(() {
    LocalStorage.resetMemoryCacheForTest();
    SharedPreferences.setMockInitialValues({});
    secureStorage.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async {
          final args = call.arguments is Map
              ? Map<Object?, Object?>.from(call.arguments as Map)
              : const <Object?, Object?>{};
          final key = args['key']?.toString();

          switch (call.method) {
            case 'read':
              return key == null ? null : secureStorage[key];
            case 'readAll':
              return Map<String, String>.from(secureStorage);
            case 'containsKey':
              return key != null && secureStorage.containsKey(key);
            case 'write':
              if (key != null) {
                secureStorage[key] = args['value']?.toString() ?? '';
              }
              return null;
            case 'delete':
              if (key != null) {
                secureStorage.remove(key);
              }
              return null;
            case 'deleteAll':
              secureStorage.clear();
              return null;
          }

          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
  });

  test(
    'V-LAT-12: pengumumanProvider clears on logout, bypasses 20s cache on user switch, and ignores stale in-flight responses',
    () async {
      var activeAffiliation = 'Kampus A';
      Completer<void>? holdFirstResponse;

      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Keep provider alive across state changes.
      final sub = container.listen(pengumumanProvider, (_, _) {});
      addTearDown(sub.close);

      await http.runWithClient(() async {
        // 1. User A logs in -> loads Kampus A broadcasts.
        container.read(userProvider.notifier).state = _makeUser(
          id: 1,
          affiliationName: 'Kampus A',
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final userAList = container.read(pengumumanProvider).valueOrNull;
        expect(userAList?.map((e) => e.title).toList(), ['Broadcast Kampus A']);

        // 2. Logout clears userProvider -> pengumumanProvider immediately resets to empty [].
        container.read(userProvider.notifier).state = null;
        expect(container.read(pengumumanProvider).valueOrNull, isEmpty);

        // 3. Immediate switch (< 1s, well inside 20s fresh window) to User B (Kampus B)
        //    fetches fresh data and never shows User A's items.
        activeAffiliation = 'Kampus B';
        container.read(userProvider.notifier).state = _makeUser(
          id: 2,
          affiliationName: 'Kampus B',
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final userBList = container.read(pengumumanProvider).valueOrNull;
        expect(userBList?.map((e) => e.title).toList(), ['Broadcast Kampus B']);

        // 4. Late in-flight response for User A completing after User B switch is ignored.
        holdFirstResponse = Completer<void>();
        activeAffiliation = 'Stale Kampus B';
        container.read(userProvider.notifier).state = _makeUser(
          id: 3,
          affiliationName: 'Kampus C',
        );
        await Future<void>.delayed(const Duration(milliseconds: 5));

        // Switch to User D before User C's request completes.
        final completerToRelease = holdFirstResponse!;
        holdFirstResponse = null;
        activeAffiliation = 'Kampus D';
        container.read(userProvider.notifier).state = _makeUser(
          id: 4,
          affiliationName: 'Kampus D',
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // Now release stale User C response; User D's state must remain intact.
        completerToRelease.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final userDList = container.read(pengumumanProvider).valueOrNull;
        expect(userDList?.map((e) => e.title).toList(), ['Broadcast Kampus D']);
      }, () => MockClient((request) async {
        if (holdFirstResponse != null) {
          final currentHold = holdFirstResponse!;
          await currentHold.future;
        }
        return http.Response(
          jsonEncode({
            'data': [
              {
                'id': activeAffiliation.hashCode,
                'title': 'Broadcast $activeAffiliation',
                'body': 'Isi $activeAffiliation',
                'excerpt': 'Isi $activeAffiliation',
                'image_url': null,
                'target_mode': 'affiliation',
                'published_at': '2026-12-01T08:00:00Z',
                'creator': {'name': 'Admin'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }));
    },
  );

  test(
    'V-ACT-01 mobile parity: authorizedHeadersForUrl attaches Bearer only to same-origin API URLs',
    () {
      final sameOriginUrl = ApiConfig.resolveMediaUrl(
        '/media/broadcasts/broadcasts/2026/11/poster.webp',
      )!;
      final headers = LocalImageCache.authorizedHeadersForUrl(
        sameOriginUrl,
        'secret-mobile-token',
      );

      expect(headers, isNotNull);
      expect(headers!['Authorization'], 'Bearer secret-mobile-token');

      expect(
        LocalImageCache.authorizedHeadersForUrl(
          'https://evil.example/media/broadcasts/poster.webp',
          'secret-mobile-token',
        ),
        isNull,
      );
      expect(
        LocalImageCache.authorizedHeadersForUrl(sameOriginUrl, '   '),
        isNull,
      );
    },
  );

  test(
    'ApiConfig.isSameOriginAsApi checks scheme, host, and port strictly',
    () {
      final base = ApiConfig.endpointUri('/');
      final sameOrigin =
          '${base.scheme}://${base.host}${base.hasPort ? ':${base.port}' : ''}/media/broadcasts/a.webp';

      expect(ApiConfig.isSameOriginAsApi(sameOrigin), isTrue);
      expect(
        ApiConfig.isSameOriginAsApi(
          'https://sub.${base.host}/media/broadcasts/a.webp',
        ),
        isFalse,
      );
      expect(
        ApiConfig.isSameOriginAsApi(
          '${base.scheme}://${base.host}:59999/media/broadcasts/a.webp',
        ),
        isFalse,
      );
      expect(
        ApiConfig.isSameOriginAsApi(
          '${base.scheme == 'https' ? 'http' : 'https'}://${base.host}${base.hasPort ? ':${base.port}' : ''}/media/broadcasts/a.webp',
        ),
        isFalse,
      );
    },
  );
}
