import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_client.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_spawner.dart';

/// Singleton service that manages the Yuri-Sync TCP process lifecycle.
///
/// The service starts on first use; call [startInBackground] at boot so the
/// first screen that needs it does not pay for the cold start.
class YuriSyncService {
  YuriSyncService._();
  static final YuriSyncService _instance = YuriSyncService._();
  factory YuriSyncService() => _instance;

  final YuriSyncSpawner _spawner = YuriSyncSpawner();
  YuriSyncClient? _client;
  Completer<void>? _starting;
  AppLifecycleListener? _lifecycle;

  /// Whether the service is ready for JSON-RPC calls.
  bool get isReady => _client != null;

  /// Returns a future that completes once the service is initialized, starting
  /// it if needed.
  Future<void> get initialized => ensureInitialized();

  /// Starts the service without waiting for it, for the app's boot: a cold
  /// start must not hold up the first frame. A failure is kept quiet here and
  /// comes back from the first call that needs the service, which starts it
  /// again.
  void startInBackground() {
    unawaited(
      ensureInitialized().catchError((Object error) {
        debugPrint('[YuriSyncService] background start failed: $error');
      }),
    );
  }

  /// Start the binary, connect the TCP client, and return when ready.
  Future<void> ensureInitialized() async {
    // Detaching is the last thing the app is told before it ends, and it is
    // the one exit path that does not run `dispose()`. The child also leaves
    // on its own when its input pipe closes; this is the tidy version, where
    // it can still be asked.
    _lifecycle ??= AppLifecycleListener(onDetach: dispose);
    if (_client != null) return;
    final inFlight = _starting;
    if (inFlight != null) return inFlight.future;

    final starting = Completer<void>();
    _starting = starting;
    try {
      final port = await _spawner.start();
      final client = YuriSyncClient(port: port);
      await client.connect();
      _client = client;
      // A dead service cannot answer on that socket. Dropping the client when
      // it exits means the next call starts a fresh one, instead of writing
      // into a dead pipe and waiting for a reply that cannot come.
      final exitCode = _spawner.exitCode;
      if (exitCode != null) {
        unawaited(
          exitCode.then((_) {
            if (identical(_client, client)) {
              client.disconnect();
              _client = null;
            }
          }),
        );
      }
      starting.complete();
    } catch (error, stack) {
      // A failed start must not be permanent: the next call tries again, so
      // this future is not what callers keep looking at.
      starting.future.ignore();
      starting.completeError(error, stack);
      rethrow;
    } finally {
      _starting = null;
    }
  }

  /// Internal JSON-RPC call. Auto-starts the service if needed.
  Future<Map<String, dynamic>> _call(
    String method,
    Map<String, dynamic> params,
  ) async {
    await ensureInitialized();
    return _client!.call(method, params);
  }

  // ------------------------------------------------------------------
  // Convenience wrappers
  // ------------------------------------------------------------------

  /// Forward an OAuth token to the sync service so MALSync providers
  /// can authenticate.
  Future<void> setAuthToken(
    String provider,
    String token, {
    String? refreshToken,
  }) async {
    await _call('auth.exchange', {
      'provider': provider,
      'token': token,
      'refreshToken': refreshToken,
    });
  }

  /// Set an arbitrary settings key on the sync service.
  Future<void> setSetting(String key, dynamic value) async {
    await _call('settings.set', {'key': key, 'value': value});
  }

  /// Sign the sync service out of [provider]: malsync's own sign-out, which
  /// runs that provider's `deauth()` and clears that service's sign-in and
  /// nothing else. The provider is named by the caller, so any service can be
  /// forgotten whether or not the bridge is set to it; a name the engine does
  /// not know is refused.
  Future<void> authLogout(String provider) async {
    final response = await _call('auth.logout', {'provider': provider});
    if (response['error'] != null) {
      throw Exception('auth.logout failed: ${response['error']['message']}');
    }
  }

  /// Starts a browser sign-in for [provider]: the address to open, the port to
  /// listen on for the browser to come back, and the one-time value the answer
  /// has to carry. All three are the bridge's: this only hands them on.
  ///
  /// A service the bridge cannot finish a sign-in for answers with `error`
  /// instead, a line naming it, and there is nothing to open then.
  Future<Map<String, dynamic>> authBegin(String provider) async {
    final response = await _call('auth.begin', {'provider': provider});
    if (response['error'] != null) {
      throw Exception('auth.begin failed: ${response['error']['message']}');
    }
    return response['result'] as Map<String, dynamic>;
  }

  /// Finishes the sign-in [authBegin] started: [callbackUrl] is the address the
  /// web view came back on with [state], or [email] and [password] read out of
  /// a service's own form (Kitsu), where no callback address is used.
  ///
  /// The bridge keeps the sign-in, sets the service the lists are read from
  /// and answers with the account: `status`, `name`, `picture` and, when it
  /// would not go through, one line of `error`.
  Future<Map<String, dynamic>> authComplete({
    required String provider,
    required String state,
    String? callbackUrl,
    String? email,
    String? password,
  }) async {
    final params = <String, dynamic>{
      'provider': provider,
      'callbackUrl': callbackUrl ?? '',
      'state': state,
    };
    if (email != null) params['email'] = email;
    if (password != null) params['password'] = password;
    final response = await _call('auth.complete', params);
    if (response['error'] != null) {
      throw Exception('auth.complete failed: ${response['error']['message']}');
    }
    return response['result'] as Map<String, dynamic>;
  }

  /// Who the bridge is signed in as on [provider], from the service itself:
  /// the account's `name`, `picture` and `href` (its page on that service).
  ///
  /// [provider] is optional; without it the bridge answers for the service it
  /// is set to. No name and no `error` means nobody is signed in to that
  /// service. A service that cannot be reached names that in `error`, in one
  /// line, with no name or picture beside it.
  Future<Map<String, dynamic>> profileGet({String? provider}) async {
    final response = await _call('profile.get', {'provider': provider});
    if (response['error'] != null) {
      throw Exception('profile.get failed: ${response['error']['message']}');
    }
    return response['result'] as Map<String, dynamic>;
  }

  /// Auto-track a title: search → get/add → set progress → sync.
  ///
  /// [type] should be `'manga'` or `'anime'`.
  /// [provider] is optional; omit to use the service default.
  Future<Map<String, dynamic>> trackAuto({
    required String title,
    required String type,
    int? chapter,
    int? episode,
    String? provider,
    String? url,
    int? status,
    int? score,
  }) async {
    final params = <String, dynamic>{
      'title': title,
      'type': type,
      'chapter': chapter,
      'episode': episode,
      'provider': provider,
      'url': url,
      'status': status,
      'score': score,
    };
    final response = await _call('track.auto', params);
    if (response['error'] != null) {
      throw Exception('track.auto failed: ${response['error']['message']}');
    }
    return response['result'] as Map<String, dynamic>;
  }

  /// Update a specific entry by URL.
  Future<Map<String, dynamic>> entryUpdate({
    required String url,
    required String type,
    int? progress,
    int? status,
    int? score,
    int? volume,
    String? provider,
  }) async {
    final params = <String, dynamic>{
      'url': url,
      'type': type,
      'progress': progress,
      'status': status,
      'score': score,
      'volume': volume,
      'provider': provider,
    };
    final response = await _call('entry.update', params);
    if (response['error'] != null) {
      throw Exception('entry.update failed: ${response['error']['message']}');
    }
    return response['result'] as Map<String, dynamic>;
  }

  /// Pulls the provider's current values for one entry without writing them.
  /// This is MAL-Sync's `Synchronize` action when the app's controls have
  /// already saved their changes as they were made.
  Future<Map<String, dynamic>> entryGet({
    required String url,
    required String type,
    String? provider,
  }) async {
    final response = await _call('entry.get', {
      'url': url,
      'type': type,
      'provider': provider,
    });
    if (response['error'] != null) {
      throw Exception('entry.get failed: ${response['error']['message']}');
    }
    return response['result'] as Map<String, dynamic>;
  }

  /// Adds one entry to the provider's list. [status] uses MAL-Sync's state
  /// numbers: for manga, 6 is Plan to Read, the original panel's Add default.
  Future<Map<String, dynamic>> entryAdd({
    required String url,
    required String type,
    int? status,
    int? progress,
    String? provider,
  }) async {
    final response = await _call('entry.add', {
      'url': url,
      'type': type,
      'status': status,
      'progress': progress,
      'provider': provider,
    });
    if (response['error'] != null) {
      throw Exception('entry.add failed: ${response['error']['message']}');
    }
    return response['result'] as Map<String, dynamic>;
  }

  /// Removes one entry from the provider's list, matching MAL-Sync's Remove
  /// action. The app's locally chosen match remains available for Add again.
  Future<Map<String, dynamic>> entryDelete({
    required String url,
    required String type,
    String? provider,
  }) async {
    final response = await _call('entry.delete', {
      'url': url,
      'type': type,
      'provider': provider,
    });
    if (response['error'] != null) {
      throw Exception('entry.delete failed: ${response['error']['message']}');
    }
    return response['result'] as Map<String, dynamic>;
  }

  /// The tracked list for one provider, the same list the MAL-Sync app itself
  /// shows. [type] is `'manga'` or `'anime'`, [status] is malsync's numbering:
  /// 1 watching/reading, 2 completed, 3 on hold, 4 dropped, 6 plan to watch,
  /// 7 everything.
  Future<List<Map<String, dynamic>>> entryList({
    required String type,
    int status = 7,
    String? provider,
  }) async {
    final result = await entryListResult(
      type: type,
      status: status,
      provider: provider,
    );
    return (result['results'] as List).cast<Map<String, dynamic>>();
  }

  /// The whole `entry.list` reply, including the provider `error` the sidecar
  /// carries beside a local-only fallback list when the provider query fails.
  /// Callers that must not mistake that fallback for the complete list read
  /// the error here; [entryList] keeps returning just the list for screens
  /// that show the fallback as it is.
  Future<Map<String, dynamic>> entryListResult({
    required String type,
    int status = 7,
    String? provider,
  }) async {
    final response = await _call('entry.list', {
      'type': type,
      'status': status,
      'provider': provider,
    });
    if (response['error'] != null) {
      throw Exception('entry.list failed: ${response['error']['message']}');
    }
    return response['result'] as Map<String, dynamic>;
  }

  /// What the site itself says about an entry: description, score and
  /// popularity, other names, cast, related and recommended titles, reviews,
  /// and the details list. [url] is the entry's page on the provider.
  Future<Map<String, dynamic>> entryMeta({
    required String url,
    required String type,
    String? provider,
  }) async {
    final response = await _call('entry.meta', {
      'url': url,
      'type': type,
      'provider': provider,
    });
    if (response['error'] != null) {
      throw Exception('entry.meta failed: ${response['error']['message']}');
    }
    final result = response['result'] as Map<String, dynamic>;
    return result['meta'] as Map<String, dynamic>;
  }

  /// The entry a title currently matches, without changing the list.
  ///
  /// This is what a title's own page asks when it opens, so it can show that
  /// title's controls: it searches by title and reads, and never adds a status,
  /// a progress or an entry. Pass [url] for a match the user picked by hand;
  /// that one wins over a fresh title search. The reply carries the entry (or
  /// `found: false`), the rating the service shows and the option lists its own
  /// dropdowns use.
  Future<Map<String, dynamic>> entryFind({
    required String title,
    required String type,
    String? url,
    String? provider,
  }) async {
    final response = await _call('entry.find', {
      'title': title,
      'type': type,
      'url': url,
      'provider': provider,
    });
    if (response['error'] != null) {
      throw Exception('entry.find failed: ${response['error']['message']}');
    }
    return response['result'] as Map<String, dynamic>;
  }

  /// The service's own title search, which the correction panel offers: the
  /// same search the bridge uses to match a title, so the user can pick the
  /// entry the automatic match got wrong.
  Future<List<Map<String, dynamic>>> searchQuery({
    required String query,
    required String type,
  }) async {
    final response = await _call('search.query', {
      'query': query,
      'type': type,
    });
    if (response['error'] != null) {
      throw Exception('search.query failed: ${response['error']['message']}');
    }
    final result = response['result'] as Map<String, dynamic>;
    return (result['results'] as List).cast<Map<String, dynamic>>();
  }

  /// What the list sync page shows before it syncs anything, for [type]
  /// (`'anime'` or `'manga'`): one line per service, the entries a run would
  /// change and the titles a service is missing.
  ///
  /// `items` is what a run would write. `providers` carries each service's own
  /// text, its list size and whether it is the main list. The answer is what a
  /// run takes, and the service accepts each answer once, so the caller asks
  /// again after a run.
  Future<Map<String, dynamic>> listSyncState({required String type}) async {
    final response = await _call('listsync.state', {'type': type});
    if (response['error'] != null) {
      throw Exception('listsync.state failed: ${response['error']['message']}');
    }
    return response['result'] as Map<String, dynamic>;
  }

  /// Writes [list] and [missing] as [listSyncState] handed them out, and
  /// returns how many entries were written. The service compares the payload
  /// with its own last answer and refuses anything else, so the two lists must
  /// be passed through untouched.
  Future<int> listSyncRun({
    required List<dynamic> list,
    required List<dynamic> missing,
    required String type,
  }) async {
    final response = await _call('listsync.run', {
      'list': list,
      'missing': missing,
      'type': type,
    });
    if (response['error'] != null) {
      throw Exception('listsync.run failed: ${response['error']['message']}');
    }
    final result = response['result'] as Map<String, dynamic>;
    return (result['written'] as num?)?.toInt() ?? 0;
  }

  /// The settings the bridge holds. Credentials are left out.
  Future<Map<String, dynamic>> settingsList() async {
    final response = await _call('settings.list', {});
    if (response['error'] != null) {
      throw Exception('settings.list failed: ${response['error']['message']}');
    }
    final result = response['result'] as Map<String, dynamic>;
    return result['settings'] as Map<String, dynamic>;
  }

  /// Shut down the sync binary and clean up.
  void dispose() {
    _client?.disconnect();
    _client = null;
    _spawner.stop();
  }
}
