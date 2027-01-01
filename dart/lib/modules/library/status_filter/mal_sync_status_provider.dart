import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi_core/database/isar.dart';
import 'package:mangayomi_core/models/manga.dart';
import 'package:mangayomi_core/models/track.dart';
import 'package:yuri_reader/modules/library/status_filter/library_status.dart';
import 'package:yuri_reader/modules/library/status_filter/library_status_prefs.dart';
import 'package:yuri_reader/modules/malsync/malsync_panel.dart'
    show malsyncSyncTick;
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';

/// Loads the MAL-Sync tracked list and local match rows per library type.
class MalSyncStatusNotifier
    extends Notifier<Map<ItemType, MalSyncStatusSnapshot>> {
  final Set<ItemType> _inFlight = {};
  final Set<ItemType> _pending = {};

  @override
  Map<ItemType, MalSyncStatusSnapshot> build() {
    void onTick() => refreshAll();
    malsyncSyncTick.addListener(onTick);
    ref.onDispose(() => malsyncSyncTick.removeListener(onTick));
    return {
      for (final itemType in ItemType.values)
        itemType: const MalSyncStatusSnapshot(),
    };
  }

  void refreshAll() {
    for (final itemType in ItemType.values) {
      unawaited(refresh(itemType));
    }
  }

  Future<void> refresh(ItemType itemType) async {
    if (_inFlight.contains(itemType)) {
      _pending.add(itemType);
      return;
    }
    _inFlight.add(itemType);
    _update(itemType, (snapshot) => snapshot.copyWith(refreshing: true));
    try {
      final entriesRaw = await YuriSyncService().entryList(
        type: itemType == ItemType.anime ? 'anime' : 'manga',
        status: 7,
      );
      final entries = [for (final raw in entriesRaw) MalSyncEntry.fromMap(raw)];
      final tracks = _loadTracks();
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
    } catch (error, stack) {
      developer.log(
        'MAL-Sync status refresh failed for $itemType: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
      _update(
        itemType,
        (snapshot) =>
            snapshot.copyWith(refreshing: false, lastError: error.toString()),
      );
    } finally {
      _inFlight.remove(itemType);
      if (_pending.remove(itemType)) {
        unawaited(refresh(itemType));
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
