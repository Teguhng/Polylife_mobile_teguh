import 'dart:collection';

import 'package:flutter/foundation.dart';

class AppErrorEntry {
  final DateTime timestamp;
  final String source;
  final String message;

  const AppErrorEntry({
    required this.timestamp,
    required this.source,
    required this.message,
  });
}

class AppErrorReporter {
  AppErrorReporter._();

  static const int _maxEntries = 50;
  static final ListQueue<AppErrorEntry> _entries = ListQueue<AppErrorEntry>(
    _maxEntries,
  );
  static bool _installed = false;

  static List<AppErrorEntry> get recentErrors => List.unmodifiable(_entries);

  static void installGlobalHandlers() {
    if (_installed) return;
    _installed = true;

    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      recordError('flutter', details.exception, details.stack);
      if (previousFlutterError != null) {
        previousFlutterError(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    PlatformDispatcher.instance.onError = (error, stack) {
      recordError('platform', error, stack);
      return true;
    };
  }

  static void recordError(
    String source,
    Object error, [
    StackTrace? stackTrace,
  ]) {
    if (_entries.length >= _maxEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(
      AppErrorEntry(
        timestamp: DateTime.now(),
        source: source,
        message: error.toString(),
      ),
    );
    if (kDebugMode) {
      debugPrint('[$source] $error');
    }
  }

  @visibleForTesting
  static void clearForTest() {
    _entries.clear();
  }
}
