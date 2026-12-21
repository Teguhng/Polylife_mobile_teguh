import 'dart:async' show Zone;
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:mobile_ver/core/config/api_config.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';

class ApiClient {
  static const Duration _timeout = Duration(seconds: 20);
  static final http.Client _defaultClient = http.Client();
  static http.Client get _client =>
      Zone.current == Zone.root ? _defaultClient : http.Client();
  static String get baseUrl => ApiConfig.baseUrl;

  static Future<Map<String, String>> _getHeaders() async {
    final token = await LocalStorage.getToken();
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  static Future<http.Response> get(String endpoint) async {
    final headers = await _getHeaders();
    return _client
        .get(ApiConfig.endpointUri(endpoint), headers: headers)
        .timeout(_timeout);
  }

  static Future<http.StreamedResponse> openEvents(
    http.Client client,
    String endpoint,
  ) async {
    final request = http.Request('GET', ApiConfig.endpointUri(endpoint))
      ..followRedirects = false
      ..headers.addAll(await _getHeaders())
      ..headers['Accept'] = 'text/event-stream';
    return client.send(request).timeout(const Duration(seconds: 5));
  }

  static Future<http.Response> post(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    final headers = await _getHeaders();
    return _client
        .post(
          ApiConfig.endpointUri(endpoint),
          headers: headers,
          body: jsonEncode(body),
        )
        .timeout(_timeout);
  }

  static Future<http.Response> postMultipart(
    String endpoint, {
    required String fileField,
    required String filePath,
    Map<String, String> fields = const {},
    String? filename,
    MediaType? contentType,
  }) async {
    final headers = await _getHeaders();
    final request = http.MultipartRequest(
      'POST',
      ApiConfig.endpointUri(endpoint),
    );

    request.headers.addAll(headers);
    request.headers.remove('Content-Type');
    request.fields.addAll(fields);
    request.files.add(
      await http.MultipartFile.fromPath(
        fileField,
        filePath,
        filename: filename,
        contentType: contentType,
      ),
    );

    final response = await _client.send(request).timeout(_timeout);

    return http.Response.fromStream(response).timeout(_timeout);
  }

  static Future<http.Response> postMultipartBytes(
    String endpoint, {
    required String fileField,
    required Uint8List bytes,
    required String filename,
    required MediaType contentType,
    Map<String, String> fields = const {},
  }) async {
    final headers = await _getHeaders();
    final request = http.MultipartRequest(
      'POST',
      ApiConfig.endpointUri(endpoint),
    );

    request.headers.addAll(headers);
    request.headers.remove('Content-Type');
    request.fields.addAll(fields);
    request.files.add(
      http.MultipartFile.fromBytes(
        fileField,
        bytes,
        filename: filename,
        contentType: contentType,
      ),
    );

    final response = await _client.send(request).timeout(_timeout);

    return http.Response.fromStream(response).timeout(_timeout);
  }

  static Future<http.Response> put(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    final headers = await _getHeaders();
    return _client
        .put(
          ApiConfig.endpointUri(endpoint),
          headers: headers,
          body: jsonEncode(body),
        )
        .timeout(_timeout);
  }

  static Future<http.Response> patch(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    final headers = await _getHeaders();
    return _client
        .patch(
          ApiConfig.endpointUri(endpoint),
          headers: headers,
          body: jsonEncode(body),
        )
        .timeout(_timeout);
  }

  static Future<http.Response> delete(String endpoint) async {
    final headers = await _getHeaders();
    return _client
        .delete(ApiConfig.endpointUri(endpoint), headers: headers)
        .timeout(_timeout);
  }

  static Future<http.Response> deleteWithBody(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    final headers = await _getHeaders();
    return _client
        .delete(
          ApiConfig.endpointUri(endpoint),
          headers: headers,
          body: jsonEncode(body),
        )
        .timeout(_timeout);
  }
}

abstract class HttpApiClient {
  Future<http.Response> get(String endpoint);

  Future<http.Response> post(String endpoint, Map<String, dynamic> body);

  Future<http.Response> put(String endpoint, Map<String, dynamic> body);

  Future<http.Response> patch(String endpoint, Map<String, dynamic> body);

  Future<http.Response> delete(String endpoint);
}

class StaticApiClientAdapter implements HttpApiClient {
  const StaticApiClientAdapter();

  @override
  Future<http.Response> get(String endpoint) {
    return ApiClient.get(endpoint);
  }

  @override
  Future<http.Response> post(String endpoint, Map<String, dynamic> body) {
    return ApiClient.post(endpoint, body);
  }

  @override
  Future<http.Response> put(String endpoint, Map<String, dynamic> body) {
    return ApiClient.put(endpoint, body);
  }

  @override
  Future<http.Response> patch(String endpoint, Map<String, dynamic> body) {
    return ApiClient.patch(endpoint, body);
  }

  @override
  Future<http.Response> delete(String endpoint) {
    return ApiClient.delete(endpoint);
  }
}
