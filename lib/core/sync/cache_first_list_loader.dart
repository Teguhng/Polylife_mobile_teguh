import 'dart:async';

/// A list backed by the local database and refreshed by the shared sync service.
abstract interface class SyncListCache<T> {
  Future<List<T>> readCached();
  Future<void> synchronize();
}

final class CacheFirstListLoader<T> {
  CacheFirstListLoader({
    required this.fetchAll,
    required this.cache,
    this.lastSyncError,
    required this.isActive,
    required this.onStart,
    required this.onData,
    required this.onError,
  });

  final Future<List<T>> Function() fetchAll;
  final SyncListCache<T>? cache;
  final String? Function()? lastSyncError;
  final bool Function() isActive;
  final void Function() onStart;
  final void Function(List<T>) onData;
  final void Function() onError;

  Future<void>? _loading;
  bool _refreshQueued = false;
  bool _hasSnapshot = false;
  int _readRevision = 0;

  Future<void> load() => _startLoad();

  Future<void> _startLoad({bool readCache = true}) {
    if (!isActive()) return Future<void>.value();
    return _loading ??=
        Future<void>.microtask(() => _load(readCache: readCache)).whenComplete(
          () {
            _loading = null;
            if (_refreshQueued) {
              _refreshQueued = false;
              unawaited(_startLoad(readCache: false));
            }
          },
        );
  }

  Future<void> reloadAfterWrite({bool refresh = false}) async {
    final local = cache;
    await _read(local?.readCached ?? fetchAll);
    if (local == null || !refresh || !isActive()) return;

    // A write can finish while an earlier refresh is already pulling.
    if (_loading != null) {
      _refreshQueued = true;
    } else {
      unawaited(_startLoad(readCache: false));
    }
  }

  Future<void> _load({required bool readCache}) async {
    if (!isActive()) return;
    try {
      onStart();
      final local = cache;
      if (local == null) {
        await _read(fetchAll);
        return;
      }

      if (readCache) {
        // An empty cache on first load may still be waiting for its initial pull.
        await _read(local.readCached, publishEmpty: _hasSnapshot);
      }
      if (!isActive()) return;
      await local.synchronize();
      final failedPull = lastSyncError?.call() != null;
      if (failedPull) {
        final revision = ++_readRevision;
        final rows = await local.readCached();
        if (!isActive() || revision != _readRevision) return;
        if (rows.isEmpty && !_hasSnapshot) {
          onError();
          return;
        }
        _hasSnapshot = true;
        onData(rows);
        onError();
        return;
      }
      await _read(local.readCached);
    } catch (_) {
      if (isActive()) onError();
    }
  }

  Future<void> _read(
    Future<List<T>> Function() read, {
    bool publishEmpty = true,
  }) async {
    if (!isActive()) return;
    final revision = ++_readRevision;
    final rows = await read();
    if (!isActive() || revision != _readRevision) return;
    if (rows.isEmpty && !publishEmpty) return;
    _hasSnapshot = true;
    onData(rows);
  }
}
