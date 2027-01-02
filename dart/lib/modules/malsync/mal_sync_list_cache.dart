import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Loads and atomically writes `mal_sync_list_cache.json` in app support: the
/// last successful MAL-Sync `entry.list` results per media type and status.
class MalSyncListCacheStore {
  MalSyncListCacheStore._();

  static final MalSyncListCacheStore instance = MalSyncListCacheStore._();
  static const _fileName = 'mal_sync_list_cache.json';

  Map<String, Map<String, List<Map<String, dynamic>>>> _cache = {};
  bool _loaded = false;
  bool get isLoaded => _loaded;

  Future<File> _file() async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, _fileName));
  }

  Future<void> load() async {
    if (_loaded) return;
    try {
      final file = await _file();
      if (await file.exists()) {
        _cache = _decode(await file.readAsString());
      }
    } catch (error, stack) {
      developer.log(
        'MAL-Sync list cache load failed: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
    } finally {
      _loaded = true;
    }
  }

  List<Map<String, dynamic>>? cached(String type, int status) {
    final entries = _cache[type]?['$status'];
    if (entries == null) return null;
    return [
      for (final entry in entries) Map<String, dynamic>.from(entry),
    ];
  }

  Future<void> save(
    String type,
    int status,
    List<Map<String, dynamic>> entries,
  ) async {
    final typeCache = Map<String, List<Map<String, dynamic>>>.of(
      _cache[type] ?? const {},
    );
    typeCache['$status'] = [
      for (final entry in entries) Map<String, dynamic>.from(entry),
    ];
    _cache = {..._cache, type: typeCache};
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
        jsonEncode({
          'version': 1,
          'types': {
            for (final typeEntry in _cache.entries)
              typeEntry.key: {
                for (final statusEntry in typeEntry.value.entries)
                  statusEntry.key: statusEntry.value,
              },
          },
        }),
        flush: true,
      );
      await temporary.rename(file.path);
    } catch (error, stack) {
      developer.log(
        'MAL-Sync list cache save failed: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Map<String, Map<String, List<Map<String, dynamic>>>> _decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final types = decoded['types'];
      if (types is! Map) return {};
      final result = <String, Map<String, List<Map<String, dynamic>>>>{};
      for (final typeEntry in types.entries) {
        final type = '${typeEntry.key}';
        final statuses = typeEntry.value;
        if (statuses is! Map) continue;
        final statusMap = <String, List<Map<String, dynamic>>>{};
        for (final statusEntry in statuses.entries) {
          final rawEntries = statusEntry.value;
          if (rawEntries is! List) continue;
          final entries = <Map<String, dynamic>>[];
          for (final rawEntry in rawEntries) {
            if (rawEntry is Map) {
              entries.add(Map<String, dynamic>.from(rawEntry));
            }
          }
          statusMap['${statusEntry.key}'] = entries;
        }
        result[type] = statusMap;
      }
      return result;
    } catch (error, stack) {
      developer.log(
        'MAL-Sync list cache file invalid: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
      return {};
    }
  }
}
