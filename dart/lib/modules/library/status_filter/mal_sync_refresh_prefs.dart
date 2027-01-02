import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mangayomi_core/models/manga.dart';
import 'package:mangayomi_core/repositories/settings_repository.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:yuri_reader/modules/library/status_filter/library_status.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';

/// Whether automatic MAL-Sync tracked-list refreshes are enabled by the synced
/// app setting (default on).
bool malSyncRefreshOnStartEnabled() =>
    settingsRepository.currentOrNull?.refreshMalSyncOnStart ?? true;

/// What the bridge says about the configured MAL-Sync account.
enum MalSyncSignInState { signedIn, notSignedIn, unavailable }

/// Asks the bridge who is signed in to the configured service.
///
/// With no token set the bridge answers with no name and no error without
/// making a network call. A service that cannot be reached is reported as
/// unavailable instead of being mistaken for a signed-out account.
Future<MalSyncSignInState> checkMalSyncSignIn() async {
  try {
    final profile = await YuriSyncService().profileGet();
    final error = '${profile['error'] ?? ''}'.trim();
    if (error.isNotEmpty) return MalSyncSignInState.unavailable;
    final name = '${profile['name'] ?? ''}'.trim();
    return name.isEmpty
        ? MalSyncSignInState.notSignedIn
        : MalSyncSignInState.signedIn;
  } catch (error) {
    developer.log(
      'MAL-Sync sign-in check failed: $error',
      name: 'yuri_reader',
    );
    return MalSyncSignInState.unavailable;
  }
}

/// A short relative age for the refresh tooltip ("2 hours ago").
String malSyncRefreshAgeLabel(Duration age) {
  if (age.isNegative || age.inMinutes < 1) return 'just now';
  if (age.inHours < 1) {
    final minutes = age.inMinutes;
    return '$minutes minute${minutes == 1 ? '' : 's'} ago';
  }
  if (age.inDays < 1) {
    final hours = age.inHours;
    return '$hours hour${hours == 1 ? '' : 's'} ago';
  }
  if (age.inDays < 30) {
    final days = age.inDays;
    return '$days day${days == 1 ? '' : 's'} ago';
  }
  if (age.inDays < 365) {
    final months = age.inDays ~/ 30;
    return '$months month${months == 1 ? '' : 's'} ago';
  }
  final years = age.inDays ~/ 365;
  return '$years year${years == 1 ? '' : 's'} ago';
}

/// Loads and atomically writes `mal_sync_refresh.json` in app support: the
/// last successful tracked-list refresh time for each library type.
class MalSyncRefreshPrefsStore {
  MalSyncRefreshPrefsStore._();

  static final MalSyncRefreshPrefsStore instance = MalSyncRefreshPrefsStore._();
  static const _fileName = 'mal_sync_refresh.json';

  final ValueNotifier<Map<ItemType, DateTime>> lastRefreshed =
      ValueNotifier(const {});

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
        lastRefreshed.value = _decode(await file.readAsString());
      }
    } catch (error, stack) {
      developer.log(
        'MAL-Sync refresh times load failed: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
    } finally {
      _loaded = true;
    }
  }

  /// Records one successful refresh for every type it updated, writing the
  /// file once. The in-memory value updates first so the button reflects it
  /// at once.
  Future<void> recordAll(Iterable<ItemType> itemTypes, {DateTime? at}) async {
    final time = at ?? DateTime.now();
    final next = Map<ItemType, DateTime>.of(lastRefreshed.value);
    for (final itemType in itemTypes) {
      next[itemType] = time;
    }
    lastRefreshed.value = Map.unmodifiable(next);
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
        jsonEncode({
          'version': 1,
          'types': {
            for (final entry in next.entries)
              libraryStatusKey(entry.key): entry.value.millisecondsSinceEpoch,
          },
        }),
        flush: true,
      );
      await temporary.rename(file.path);
    } catch (error, stack) {
      developer.log(
        'MAL-Sync refresh times save failed: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Map<ItemType, DateTime> _decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final types = decoded['types'];
      if (types is! Map) return const {};
      final result = <ItemType, DateTime>{};
      for (final itemType in ItemType.values) {
        final value = types[libraryStatusKey(itemType)];
        if (value is num && value > 0) {
          result[itemType] = DateTime.fromMillisecondsSinceEpoch(value.toInt());
        }
      }
      return Map.unmodifiable(result);
    } catch (error, stack) {
      developer.log(
        'MAL-Sync refresh times file invalid: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
      return const {};
    }
  }
}
