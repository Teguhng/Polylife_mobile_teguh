import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract interface class ScienceExecutor {
  String? get version;
  Future<Map<String, dynamic>> execute(Map<String, dynamic> program);
  Future<void> cancel();
}

class AndroidScienceExecutor implements ScienceExecutor {
  static const _channel = MethodChannel('polylife/science');
  static const contract = 'client-js-1';

  @override
  String? get version =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? contract
      : null;

  @override
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');

  @override
  Future<Map<String, dynamic>> execute(Map<String, dynamic> program) async {
    if (program['version'] != contract) {
      throw PlatformException(code: 'version_mismatch');
    }
    final source = program['source'];
    final inputs = program['inputs'];
    final checks = program['checks'];
    final hash = program['hash'];
    if (source is! String ||
        source.trim().isEmpty ||
        utf8.encode(source).length > 12000 ||
        (inputs is! Map && inputs is! List) ||
        checks is! List ||
        checks.isEmpty ||
        checks.length > 8 ||
        checks.any((c) => c is! String || c.trim().isEmpty || c.length > 200) ||
        hash is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      throw const FormatException('Invalid science program');
    }
    final input = jsonEncode(inputs);
    if (utf8.encode(input).length > 8192) {
      throw const FormatException('Input too large');
    }
    final code =
        '''
$source
;JSON.stringify(compute(JSON.parse(${jsonEncode(input)})), function(k, v) {
  if ((typeof v === "number" && !Number.isFinite(v)) ||
      typeof v === "function" || typeof v === "symbol" || v === undefined)
    throw Error("Invalid JSON");
  return v;
})
''';
    final bytes = await _channel.invokeMethod<Uint8List>(
      'execute',
      utf8.encode(code),
    );
    if (bytes == null || bytes.length > 16384) {
      throw const FormatException('Invalid output');
    }
    return validateResult(
      jsonDecode(utf8.decode(bytes)),
      program['output_names'],
    );
  }

  @visibleForTesting
  static Map<String, dynamic> validateResult(dynamic result, dynamic names) {
    var nodes = 0;
    void checkJson(dynamic value, int depth) {
      if (++nodes > 2048 || depth > 12 || (value is num && !value.isFinite)) {
        throw const FormatException('Invalid result size or number');
      }
      if (value is Map) {
        for (final v in value.values) {
          checkJson(v, depth + 1);
        }
      } else if (value is List) {
        for (final v in value) {
          checkJson(v, depth + 1);
        }
      }
    }

    checkJson(result, 0);
    if (result is! Map) throw const FormatException('Invalid result');
    final values = result['values'];
    final checks = result['checks'];
    if (values is! Map ||
        values.isEmpty ||
        values.length > 32 ||
        (names != null &&
            (names is! List ||
                names.length != values.length ||
                !names.toSet().containsAll(values.keys))) ||
        checks is! List ||
        checks.length > 8) {
      throw const FormatException('Invalid result envelope');
    }
    final reports = <Map<String, dynamic>>[];
    for (final check in checks) {
      if (check is! Map ||
          check['name'] is! String ||
          (check['name'] as String).length > 200 ||
          check['passed'] is! bool ||
          (check.containsKey('residual') && check['residual'] is! num)) {
        throw const FormatException('Invalid check');
      }
      reports.add({
        'name': check['name'],
        'passed': check['passed'],
        if (check.containsKey('residual')) 'residual': check['residual'],
      });
    }
    return {'values': values, 'checks': reports};
  }
}
