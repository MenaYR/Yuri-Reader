import 'package:mangayomi_core/models/manga.dart';
import 'package:yuri_reader/modules/malsync/malsync_correction.dart';

/// The status chips the library can filter by, in display order.
enum LibraryStatusChip {
  all,
  reading,
  planToRead,
  completed,
  onHold,
  rereading,
  dropped,
  untracked,
}

/// The status a library item resolves to through MAL-Sync.
enum ResolvedStatus {
  reading,
  planToRead,
  completed,
  onHold,
  rereading,
  dropped,
  untracked,
  unknown,
}

/// Persistence key for [ItemType].
String libraryStatusKey(ItemType itemType) {
  switch (itemType) {
    case ItemType.manga:
      return 'manga';
    case ItemType.anime:
      return 'anime';
    case ItemType.novel:
      return 'novel';
  }
}

/// Label shown on the chip and in the configuration sheet.
String libraryStatusLabel(LibraryStatusChip chip, ItemType itemType) {
  final isAnime = itemType == ItemType.anime;
  switch (chip) {
    case LibraryStatusChip.all:
      return 'All';
    case LibraryStatusChip.reading:
      return isAnime ? 'Watching' : 'Reading';
    case LibraryStatusChip.planToRead:
      return isAnime ? 'Plan to Watch' : 'Plan to Read';
    case LibraryStatusChip.completed:
      return 'Completed';
    case LibraryStatusChip.onHold:
      return 'On Hold';
    case LibraryStatusChip.rereading:
      return isAnime ? 'Rewatching' : 'Rereading';
    case LibraryStatusChip.dropped:
      return 'Dropped';
    case LibraryStatusChip.untracked:
      return 'Untracked';
  }
}

/// Maps a MAL-Sync entry's numeric status to the resolved status.
ResolvedStatus resolvedStatusFromMalSync(int status) {
  switch (status) {
    case 1:
      return ResolvedStatus.reading;
    case 2:
      return ResolvedStatus.completed;
    case 3:
      return ResolvedStatus.onHold;
    case 4:
      return ResolvedStatus.dropped;
    case 6:
      return ResolvedStatus.planToRead;
    case 23:
      return ResolvedStatus.rereading;
    default:
      return ResolvedStatus.unknown;
  }
}

/// Whether an item with [resolved] belongs under [chip].
bool matchesLibraryStatusChip(ResolvedStatus resolved, LibraryStatusChip chip) {
  switch (chip) {
    case LibraryStatusChip.all:
      return true;
    case LibraryStatusChip.reading:
      return resolved == ResolvedStatus.reading;
    case LibraryStatusChip.planToRead:
      return resolved == ResolvedStatus.planToRead;
    case LibraryStatusChip.completed:
      return resolved == ResolvedStatus.completed;
    case LibraryStatusChip.onHold:
      return resolved == ResolvedStatus.onHold;
    case LibraryStatusChip.rereading:
      return resolved == ResolvedStatus.rereading;
    case LibraryStatusChip.dropped:
      return resolved == ResolvedStatus.dropped;
    case LibraryStatusChip.untracked:
      return resolved == ResolvedStatus.untracked;
  }
}

/// One entry of the MAL-Sync tracked list, trimmed to what matching needs.
class MalSyncEntry {
  const MalSyncEntry({
    required this.url,
    required this.uid,
    required this.title,
    required this.status,
  });

  factory MalSyncEntry.fromMap(Map<String, dynamic> map) {
    return MalSyncEntry(
      url: '${map['url'] ?? ''}'.trim(),
      uid: '${map['uid'] ?? ''}'.trim(),
      title: '${map['title'] ?? ''}'.trim(),
      status: (map['status'] as num?)?.toInt() ?? 0,
    );
  }

  final String url;
  final String uid;
  final String title;
  final int status;

  bool matchesAddress(String normalizedAddress, bool exact) {
    final urlValue = exact ? url : _normalizeAddress(url);
    final uidValue = exact ? uid : _normalizeAddress(uid);
    return urlValue == normalizedAddress || uidValue == normalizedAddress;
  }
}

/// The MAL-Sync row kept on a library title, with the latest update time.
class MalSyncTrackRef {
  const MalSyncTrackRef({required this.trackingUrl, required this.updatedAt});

  final String trackingUrl;
  final int updatedAt;
}

/// Snapshot of the MAL-Sync list and local match rows, per library type.
class MalSyncStatusSnapshot {
  const MalSyncStatusSnapshot({
    this.entries = const [],
    this.tracksByMangaId = const {},
    this.loadedOnce = false,
    this.refreshing = false,
    this.lastError,
  });

  final List<MalSyncEntry> entries;
  final Map<int, MalSyncTrackRef> tracksByMangaId;

  /// True after the first successful list load, even when the list is empty.
  final bool loadedOnce;
  final bool refreshing;
  final String? lastError;

  MalSyncStatusSnapshot copyWith({
    List<MalSyncEntry>? entries,
    Map<int, MalSyncTrackRef>? tracksByMangaId,
    bool? loadedOnce,
    bool? refreshing,
    String? lastError,
    bool clearError = false,
  }) {
    return MalSyncStatusSnapshot(
      entries: entries ?? this.entries,
      tracksByMangaId: tracksByMangaId ?? this.tracksByMangaId,
      loadedOnce: loadedOnce ?? this.loadedOnce,
      refreshing: refreshing ?? this.refreshing,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }

  /// Finds the entry whose URL or uid matches [address], exact first and then
  /// lower-cased without trailing slashes.
  MalSyncEntry? findEntryByAddress(String address) {
    final raw = address.trim();
    if (raw.isEmpty) return null;
    for (final entry in entries) {
      if (entry.matchesAddress(raw, true)) return entry;
    }
    final normalized = _normalizeAddress(raw);
    if (normalized.isEmpty) return null;
    for (final entry in entries) {
      if (entry.matchesAddress(normalized, false)) return entry;
    }
    return null;
  }

  /// Finds the first entry whose title matches [normalizedTitle].
  MalSyncEntry? findEntryByTitle(String normalizedTitle) {
    if (normalizedTitle.isEmpty) return null;
    for (final entry in entries) {
      if (malSyncSanitizedTitle(entry.title).trim().toLowerCase() ==
          normalizedTitle) {
        return entry;
      }
    }
    return null;
  }
}

String _normalizeAddress(String value) {
  return value.trim().toLowerCase().replaceFirst(RegExp(r'/+$'), '');
}

/// Resolves [manga] against [snapshot]: local match row first, then normalized
/// title, otherwise Untracked.
ResolvedStatus resolveLibraryStatus(
  Manga manga,
  MalSyncStatusSnapshot snapshot,
) {
  final id = manga.id;
  final track = id == null ? null : snapshot.tracksByMangaId[id];
  if (track != null) {
    final entry = snapshot.findEntryByAddress(track.trackingUrl);
    if (entry != null) return resolvedStatusFromMalSync(entry.status);
  }
  final title = malSyncSanitizedTitle(manga.name ?? '').trim().toLowerCase();
  final byTitle = snapshot.findEntryByTitle(title);
  if (byTitle != null) return resolvedStatusFromMalSync(byTitle.status);
  return ResolvedStatus.untracked;
}
