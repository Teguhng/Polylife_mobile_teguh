import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_ver/core/observability/app_error_reporter.dart';
import 'package:mobile_ver/core/security/local_data_crypto.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:mobile_ver/core/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final secureMap = <String, String>{};
  var secureReadCalls = 0;

  setUp(() {
    secureMap.clear();
    secureReadCalls = 0;
    LocalDataCrypto.clearMemoryCacheForTest();
    LocalStorage.resetMemoryCacheForTest();
    AppErrorReporter.clearForTest();
    SharedPreferences.setMockInitialValues({});

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = call.arguments is Map
              ? Map<Object?, Object?>.from(call.arguments as Map)
              : const <Object?, Object?>{};
          final key = args['key']?.toString();

          switch (call.method) {
            case 'read':
              secureReadCalls++;
              return key == null ? null : secureMap[key];
            case 'write':
              if (key != null) {
                secureMap[key] = args['value']?.toString() ?? '';
              }
              return null;
            case 'delete':
              if (key != null) {
                secureMap.remove(key);
              }
              return null;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('LocalDataCrypto caches user secret key in memory and evicts on delete', () async {
    final cipher1 = await LocalDataCrypto.encryptString(7, 'rahasia satu');
    final cipher2 = await LocalDataCrypto.encryptString(7, 'rahasia dua');

    expect(secureReadCalls, 1);
    expect(await LocalDataCrypto.decryptString(7, cipher1), 'rahasia satu');
    expect(await LocalDataCrypto.decryptString(7, cipher2), 'rahasia dua');
    expect(secureReadCalls, 1);

    await LocalDataCrypto.deleteUserKey(7);
    expect(await LocalDataCrypto.tryDecryptString(7, cipher1), isNull);
    expect(secureReadCalls, 2);
  });

  test('LocalStorage caches auth token in memory', () async {
    await LocalStorage.saveToken('token-abc');
    expect(await LocalStorage.getToken(), 'token-abc');
    expect(await LocalStorage.getToken(), 'token-abc');
    expect(secureReadCalls, 0);

    await LocalStorage.removeToken();
    expect(await LocalStorage.getToken(), isNull);
  });

  test('AppErrorReporter keeps bounded ring buffer of 50 entries', () {
    for (var i = 0; i < 65; i++) {
      AppErrorReporter.recordError('test', Exception('err-$i'));
    }

    final recent = AppErrorReporter.recentErrors;
    expect(recent, hasLength(50));
    expect(recent.first.message, contains('err-15'));
    expect(recent.last.message, contains('err-64'));
  });

  test('AppTheme caches light and dark ThemeData instances', () {
    expect(identical(AppTheme.lightTheme, AppTheme.lightTheme), isTrue);
    expect(identical(AppTheme.darkTheme, AppTheme.darkTheme), isTrue);
  });
}
