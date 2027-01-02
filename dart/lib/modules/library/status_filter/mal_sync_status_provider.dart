import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi_core/database/isar.dart';
import 'package:mangayomi_core/models/manga.dart';
import 'package:mangayomi_core/models/track.dart';
import 'package:yuri_reader/modules/library/providers/isar_providers.dart';
import 'package:yuri_reader/modules/library/status_filter/library_status.dart';
import 'package:yuri_reader/modules/library/status_filter/library_status_prefs.dart';
import 'package:yuri_reader/modules/library/status_filter/mal_sync_refresh_prefs.dart';
import 'package:yuri_reader/modules/malsync/malsync_panel.dart'
    show malsyncSyncTick;
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';

/// Loads the MAL-Sync tracked list and local match rows per library type.
///
/// MAL-Sync only has two tracked lists: anime and manga. Novels live on the
/// manga list, so one list fetch updates both [ItemType.manga] and
/// [ItemType.novel].
class MalSyncStatusNotifier
    extends Notifier<Map<ItemType, MalSyncStatusSnapshot>> {
  /// The underlying MAL-Sync lists, fetched once each per refresh round.
  static const List<String> _listTypes = ['manga', 'anime'];

  /// Minimum spacing between automatic fetches of the same tracked list, from
  /// the last completed attempt, so opening the library and stream changes
  /// cannot cause a refresh storm.
  static const Duration _autoRefreshMinInterval = Duration(seconds: 20);

  /// Rapid MAL-Sync writes bump [malsyncSyncTick] several times; wait for the
  /// burst to settle before reading the list again.
  static const Duration _tickDebounce = Duration(milliseconds: 300);

  final Map<String, Future<void>> _inFlight = {};
  final Map<String, Completer<void>> _pendingForce = {};
  final Map<String, DateTime> _lastAutoAttempt = {};
  final Set<String> _autoRefreshQueued = {};
  Timer? _tickTimer;
  Timer? _autoRefreshTimer;

  static String _listTypeFor(ItemType itemType) =>
      itemType == ItemType.anime ? 'anime' : 'manga';

  static List<ItemType> _itemTypesForList(String listType) =>
      listType == 'anime'
      ? const [ItemType.anime]
      : const [ItemType.manga, ItemType.novel];

  @override
  Map<ItemType, MalSyncStatusSnapshot> build() {
    void onTick() => _scheduleSyncTickRefresh();
    malsyncSyncTick.addListener(onTick);

    // Library membership changes (adding, removing or migrating a title) have
    // to refresh the snapshot so a newly added title is classified without an
    // app relaunch. Watching the same stream the library shows keeps this
    // event-driven rather than polled.
    for (final itemType in ItemType.values) {
      ref.listen<AsyncValue<List<Manga>>>(
        getAllMangaStreamProvider(categoryId: null, itemType: itemType),
        (_, _) => _onLibraryChanged(itemType),
      );
    }

    ref.onDispose(() {
      malsyncSyncTick.removeListener(onTick);
      _tickTimer?.cancel();
      _autoRefreshTimer?.cancel();
    });
    return {
      for (final itemType in ItemType.values)
        itemType: const MalSyncStatusSnapshot(),
    };
  }

  void refreshAll({bool force = false}) {
    if (!force && !malSyncRefreshOnStartEnabled()) return;
    for (final listType in _listTypes) {
      unawaited(_refreshList(listType, force: force));
    }
  }

  Future<void> refresh(ItemType itemType, {bool force = false}) {
    if (!force && !malSyncRefreshOnStartEnabled()) {
      return Future.value();
    }
    return _refreshList(_listTypeFor(itemType), force: force);
  }

  /// Coalesces a burst of MAL-Sync write ticks into one refresh of both lists.
  /// Writes are user actions, so they bypass the startup gate and throttle.
  void _scheduleSyncTickRefresh() {
    _tickTimer?.cancel();
    _tickTimer = Timer(_tickDebounce, () {
      _tickTimer = null;
      refreshAll(force: true);
    });
  }

  /// Schedules a coalesced refresh of the list that [itemType] lives on.
  void _onLibraryChanged(ItemType itemType) {
    if (!malSyncRefreshOnStartEnabled()) return;
    _autoRefreshQueued.add(_listTypeFor(itemType));
    _autoRefreshTimer ??= Timer(
      const Duration(milliseconds: 250),
      _flushAutoRefresh,
    );
  }

  void _flushAutoRefresh() {
    _autoRefreshTimer = null;
    if (_autoRefreshQueued.isEmpty) return;
    if (!malSyncRefreshOnStartEnabled()) {
      _autoRefreshQueued.clear();
      return;
    }
    final listTypes = _autoRefreshQueued.toList();
    _autoRefreshQueued.clear();
    for (final listType in listTypes) {
      unawaited(_refreshList(listType));
    }
  }

  Future<void> _refreshList(String listType, {bool force = false}) {
    if (!force) {
      if (!malSyncRefreshOnStartEnabled()) return Future.value();
      final last = _lastAutoAttempt[listType];
      if (last != null &&
          DateTime.now().difference(last) < _autoRefreshMinInterval) {
        return Future.value();
      }
    }
    if (_inFlight.containsKey(listType)) {
      // Automatic calls during an in-flight fetch are dropped instead of
      // triggering another full fetch. A forced (manual/write) refresh waits
      // and runs one fetch after the current one.
      if (!force) return Future.value();
      return _pendingForce.putIfAbsent(listType, Completer<void>.new).future;
    }
    final future = _runRefresh(listType);
    _inFlight[listType] = future;
    return future;
  }

  Future<void> _runRefresh(String listType) async {
    Completer<void>? pendingToComplete;
    while (true) {
      try {
        await _performRefresh(listType);
      } catch (error, stack) {
        developer.log(
          'MAL-Sync status refresh failed for $listType: $error',
          name: 'yuri_reader',
          error: error,
          stackTrace: stack,
        );
      } finally {
        _lastAutoAttempt[listType] = DateTime.now();
      }
      if (pendingToComplete != null) {
        pendingToComplete.complete();
        pendingToComplete = null;
      }
      final next = _pendingForce.remove(listType);
      if (next == null) {
        _inFlight.remove(listType);
        return;
      }
      pendingToComplete = next;
    }
  }

  Future<void> _performRefresh(String listType) async {
    final itemTypes = _itemTypesForList(listType);
    for (final itemType in itemTypes) {
      _update(itemType, (snapshot) => snapshot.copyWith(refreshing: true));
    }
    try {
      final result = await YuriSyncService().entryListResult(
        type: listType,
        status: 7,
      );
      // A provider failure comes back as a local-only fallback list beside an
      // `error` line. Treating that as the complete list would classify every
      // non-local title as Untracked, so keep the previous snapshot instead.
      final providerError = '${result['error'] ?? ''}'.trim();
      if (providerError.isNotEmpty) {
        throw Exception('entry.list failed: $providerError');
      }
      final entriesRaw = (result['results'] as List)
          .cast<Map<String, dynamic>>();
      final entries = [for (final raw in entriesRaw) MalSyncEntry.fromMap(raw)];
      final tracks = _loadTracks();
      for (final itemType in itemTypes) {
        _update(
          itemType,
          (_) => MalSyncStatusSnapshot(
            entries: entries,
            tracksByMangaId: tracks,
            loadedOnce: true,
            refreshing: false,
            lastError: null,
          ),
        );
      }
      unawaited(MalSyncRefreshPrefsStore.instance.recordAll(itemTypes));
    } catch (error, stack) {
      developer.log(
        'MAL-Sync status refresh failed for $listType: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
      for (final itemType in itemTypes) {
        _update(
          itemType,
          (snapshot) =>
              snapshot.copyWith(refreshing: false, lastError: error.toString()),
        );
      }
    }
  }

  Map<int, MalSyncTrackRef> _loadTracks() {
    try {
      final tracks = isar.tracks
          .filter()
          .syncIdEqualTo(TrackerProviders.malsync.syncId)
          .findAllSync();
      final byMangaId = <int, MalSyncTrackRef>{};
      for (final track in tracks) {
        final mangaId = track.mangaId;
        if (mangaId == null) continue;
        final updatedAt = track.updatedAt ?? 0;
        final existing = byMangaId[mangaId];
        if (existing == null || updatedAt > existing.updatedAt) {
          byMangaId[mangaId] = MalSyncTrackRef(
            trackingUrl: (track.trackingUrl ?? '').trim(),
            updatedAt: updatedAt,
          );
        }
      }
      return byMangaId;
    } catch (error, stack) {
      developer.log(
        'MAL-Sync local match rows could not be read: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
      return const {};
    }
  }

  void _update(
    ItemType itemType,
    MalSyncStatusSnapshot Function(MalSyncStatusSnapshot snapshot) update,
  ) {
    final current = state[itemType] ?? const MalSyncStatusSnapshot();
    state = {...state, itemType: update(current)};
  }
}

final malSyncStatusProvider =
    NotifierProvider<
      MalSyncStatusNotifier,
      Map<ItemType, MalSyncStatusSnapshot>
    >(MalSyncStatusNotifier.new);

/// Snapshot for one library type.
final malSyncStatusByTypeProvider =
    Provider.family<MalSyncStatusSnapshot, ItemType>((ref, itemType) {
      final all = ref.watch(malSyncStatusProvider);
      return all[itemType] ?? const MalSyncStatusSnapshot();
    });

/// Applies the selected status chip to an already filtered library list.
///
/// Before the first successful MAL-Sync list load nothing is filtered, so a
/// slow bridge or signed-out service does not turn every title into Untracked.
/// When search ignores filters, the status chip is ignored too.
List<Manga> filterByLibraryStatus(
  WidgetRef ref,
  ItemType itemType,
  List<Manga> entries, {
  required bool filtersEnabled,
}) {
  if (!filtersEnabled) return entries;
  final selected = ref
      .watch(libraryStatusPrefsProvider)
      .entryFor(itemType)
      .selected;
  if (selected == LibraryStatusChip.all) return entries;
  final snapshot = ref.watch(malSyncStatusByTypeProvider(itemType));
  if (!snapshot.loadedOnce) return entries;
  return entries
      .where(
        (manga) => matchesLibraryStatusChip(
          resolveLibraryStatus(manga, snapshot),
          selected,
        ),
      )
      .toList();
}
