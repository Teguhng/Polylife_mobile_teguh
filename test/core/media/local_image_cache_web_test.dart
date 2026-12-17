import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_ver/core/media/local_image_cache.dart';

void main() {
  const url = 'https://polylife.example/api/v1/profile/avatar';
  final pngHeader = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);

  test(
    'web loads authorized image bytes without native file storage',
    () async {
      var calls = 0;

      final image = await http.runWithClient(
        () => LocalImageCache.getOrFetchBytes(
          url,
          headers: {'Authorization': 'Bearer fixture-token'},
          cacheNamespace: 'profile_avatars',
        ),
        () => MockClient((request) async {
          calls++;
          expect(request.url, Uri.parse(url));
          expect(request.headers['Authorization'], 'Bearer fixture-token');
          return http.Response.bytes(
            pngHeader,
            200,
            headers: {'content-type': 'image/png'},
          );
        }),
      );

      expect(calls, 1);
      expect(image, pngHeader);
    },
    skip: !kIsWeb,
  );

  test(
    'web rejects a successful HTTP response with invalid image bytes',
    () async {
      var calls = 0;

      final image = await http.runWithClient(
        () => LocalImageCache.getOrFetchBytes(url),
        () => MockClient((_) async {
          calls++;
          return http.Response(
            'Not an image',
            200,
            headers: {'content-type': 'image/png'},
          );
        }),
      );

      expect(calls, 1);
      expect(image, isNull);
    },
    skip: !kIsWeb,
  );
}
