import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi_core/database/isar.dart';
import 'package:mangayomi_core/models/chapter.dart';
import 'package:mangayomi_core/models/download.dart';
import 'package:mangayomi_core/models/manga.dart';
import 'package:mangayomi_core/models/track.dart';
import 'package:mangayomi_core/utils/extensions/chapter_tracking_hooks.dart';
import 'package:mangayomi_core/modules/more/settings/track/providers/track_providers.dart';
import 'package:mangayomi_core/providers/storage_provider.dart';
import 'package:mangayomi_core/services/download_manager/download_isolate_pool.dart';
import 'package:mangayomi_core/services/download_manager/m_downloader.dart';
import 'package:mangayomi_core/utils/chapter_recognition.dart';
import 'package:mangayomi_core/utils/extensions/string_extensions.dart';
import 'package:path/path.dart' as p;

/// The entry lookup made when a reader opens, per chapter id. Kept only for
/// this run and replaced on every reader open, so the threshold send reuses it
/// instead of searching the title again (MAL-Sync refreshes the entry once on
/// page open).
final Map<int, Future<Map<String, dynamic>?>> _sessionEntryLookups = {};

extension ChapterExtension on Chapter {
  void cancelDownloads(int? downloadId) {
    // Cancel via the Isolate pool (new system)
    DownloadIsolatePool.instance.cancelTask('$id');
    DownloadIsolatePool.instance.cancelTask('m3u8_$id');

    // Clean the map for compatibility
    isolateChapsSendPorts.remove('$id');

    isar.writeTxnSync(() {
      isar.downloads.deleteSync(id!);
      if (downloadId != null) {
        isar.downloads.deleteSync(downloadId);
      }
    });
  }

  Future<void> deleteDownloadedFiles() async {
    final download = isar.downloads.getSync(id!);
    if (download == null) return;

    final storageProvider = StorageProvider();
    final mangaDir = await storageProvider.getMangaMainDirectory(this);
    final chapterDir = await storageProvider.getMangaChapterDirectory(
      this,
      mangaMainDirectory: mangaDir,
    );

    try {
      final cbzFile = File(p.join(mangaDir!.path, "$name.cbz"));
      if (cbzFile.existsSync()) cbzFile.deleteSync();
    } catch (error) {
      debugPrint('[DeleteDownloaded] could not delete the cbz: $error');
    }
    try {
      final mp4File = File(
        p.join(mangaDir!.path, "${name!.replaceForbiddenCharacters(' ')}.mp4"),
      );
      if (mp4File.existsSync()) mp4File.deleteSync();
    } catch (error) {
      debugPrint('[DeleteDownloaded] could not delete the mp4: $error');
    }
    try {
      final htmlFile = File(p.join(mangaDir!.path, "$name.html"));
      if (htmlFile.existsSync()) htmlFile.deleteSync();
    } catch (error) {
      debugPrint('[DeleteDownloaded] could not delete the html: $error');
    }
    try {
      chapterDir?.deleteSync(recursive: true);
    } catch (error) {
      debugPrint('[DeleteDownloaded] could not delete the chapter dir: $error');
    }

    cancelDownloads(download.id);
  }

  /// Starts the single entry lookup this reader open uses, deciding from the
  /// tracking settings whether a lookup is needed. Called when the reader
  /// opens and replaced on every open; the threshold send reuses its result.
  Future<Map<String, dynamic>?> beginTrackingOpen() {
    final chapterId = id;
    final future = _readEntryForOpen();
    if (chapterId != null) _sessionEntryLookups[chapterId] = future;
    return future;
  }

  Future<Map<String, dynamic>?> _readEntryForOpen() async {
    final manga = this.manga.value;
    if (manga == null) return null;
    final type = manga.itemType == ItemType.anime ? 'anime' : 'manga';
    final hooks = ChapterTrackingHooks.instance;

    final settingsList = hooks.settingsList;
    if (settingsList == null) {
      debugPrint('[TrackStart] tracking settings unavailable: no hooks');
      return null;
    }
    Map<String, dynamic> settings;
    try {
      settings = await settingsList();
    } catch (error) {
      debugPrint('[TrackStart] tracking settings unavailable: $error');
      return null;
    }
    if (settings['readerTracking'] == false) return null;
    if (settings['autoTrackingMode$type'] == 'manual') return null;

    final entryFind = hooks.entryFind;
    if (entryFind == null) {
      debugPrint('[TrackStart] could not read the entry: no hooks');
      return null;
    }
    final matchUrl = matchUrlFor(manga);
    try {
      final result = await entryFind(
        title: manga.name!,
        type: type,
        url: matchUrl,
      );
      hooks.entryMatched?.call(manga: manga, result: result);
      return result;
    } catch (error) {
      debugPrint('[TrackStart] could not read the entry: $error');
      return null;
    }
  }

  /// The open's entry lookup, started by [beginTrackingOpen] when the reader
  /// opened; falls back to a fresh lookup if none was started.
  Future<Map<String, dynamic>?> _trackingEntryLookup() {
    final chapterId = id;
    if (chapterId != null) {
      final cached = _sessionEntryLookups[chapterId];
      if (cached != null) return cached;
    }
    return beginTrackingOpen();
  }

  /// MAL-Sync's "Start reading?" question, asked when the reader opens rather
  /// than when a chapter ends: an entry that is not reading yet - plan to read,
  /// on hold, dropped, or not on the list at all - gets one chance to enter the
  /// list, and a Yes writes status reading (1).
  ///
  /// It is asked only when tracking is on for this title and not set to the
  /// manual action. Anything that cannot be read - the settings, the entry -
  /// skips the question, so it never blocks the progress sent later.
  Future<void> askStartTracking() async {
    final manga = this.manga.value;
    if (manga == null) return;
    final type = manga.itemType == ItemType.anime ? 'anime' : 'manga';
    final hooks = ChapterTrackingHooks.instance;
    final matchUrl = matchUrlFor(manga);

    final result = await _trackingEntryLookup();
    if (result == null) return;
    final entry = result['entry'];
    if (entry is! Map) return;
    final status = (entry['status'] as num?)?.toInt();
    final url = entry['url'];
    final entryUrl = url is String && url.isNotEmpty ? url : null;

    // malsync's own check: it asks unless the entry is already reading (1) or
    // rereading (23), so a title at plan to read (6), on hold, dropped or not
    // on the list at all gets the question. A completed one is left alone - its
    // answer in malsync is "Start rereading?", which this bar does not offer.
    final started = status == _statusReading ||
        status == _statusRereading ||
        status == _statusCompleted;
    if (started) return;
    final targetUrl = entryUrl ?? matchUrl;
    if (targetUrl == null) return;

    final (ok, _) = await _confirmWithScore(
      manga.itemType == ItemType.anime ? 'Start watching?' : 'Start reading?',
    );
    if (!ok) return;
    try {
      final entryUpdate = hooks.entryUpdate;
      if (entryUpdate == null) return;
      // The address is the entry's own, so the write lands on that entry and
      // not on one this program keeps for itself.
      final entry = await entryUpdate(
        url: targetUrl,
        type: type,
        status: _statusReading,
      );
      // The panel shows the new status without leaving the reader.
      hooks.refreshPanel?.call();
      // An answer that was not applied must not look like one that was.
      final applied = (entry['status'] as num?)?.toInt();
      if (applied != null && applied != _statusReading) {
        debugPrint('[TrackStart] the entry kept status $applied');
        hooks.showFlash?.call('The entry kept its status', error: true);
      }
    } catch (error) {
      debugPrint('[TrackStart] could not set the status: $error');
      hooks.showFlash?.call('Could not set the status', error: true);
    }
  }

  /// malsync's own status numbers: watching (reading, for a manga), which this
  /// answer writes, plus the two states that are already started and a finished
  /// one, which is not asked either.
  static const int _statusReading = 1;
  static const int _statusCompleted = 2;
  static const int _statusRereading = 23;

  /// The match the user picked by hand, stored on the MAL-Sync track row: a
  /// fresh title search can land on a different entry, and then the user's own
  /// entry never moves.
  ///
  /// It is public because a read that needs the entry (the skip service asking
  /// for the title's id) has to land on that same entry, not on a fresh find.
  String? matchUrlFor(Manga manga) {
    final match = isar.tracks
        .filter()
        .mangaIdEqualTo(manga.id!)
        .syncIdEqualTo(TrackerProviders.malsync.syncId)
        .findFirstSync();
    final url = match?.trackingUrl;
    return url != null && url.isNotEmpty ? url : null;
  }

  /// The automatic bump when the completion share is crossed: the engine's
  /// reader-tracking switch turns it off, its mode keeps it for the manual
  /// action alone, and `delay` (seconds, the way the engine counts it) waits
  /// before an instant send. The write itself stays in
  /// [updateTrackChapterRead], so there is still one path.
  Future<void> autoTrackAtShare(dynamic ref) async {
    final manga = this.manga.value;
    if (manga == null) return;
    final settingsList = ChapterTrackingHooks.instance.settingsList;
    if (settingsList == null) {
      // No bridge to ask: keep the old behaviour and let the send path log
      // whatever it fails on, rather than dropping the update silently here.
      debugPrint('[TrackUpdate] tracking settings unavailable: no hooks');
      updateTrackChapterRead(ref);
      return;
    }
    Map<String, dynamic> settings;
    try {
      settings = await settingsList();
    } catch (error) {
      // No bridge to ask: keep the old behaviour and let the send path log
      // whatever it fails on, rather than dropping the update silently here.
      debugPrint('[TrackUpdate] tracking settings unavailable: $error');
      updateTrackChapterRead(ref);
      return;
    }
    if (settings['readerTracking'] == false) return;
    final type = manga.itemType == ItemType.anime ? 'anime' : 'manga';
    final mode = settings['autoTrackingMode$type'];
    if (mode == 'manual') return;
    if (mode == 'instant') {
      final seconds = (settings['delay'] as num?)?.toInt() ?? 0;
      if (seconds > 0) await Future.delayed(Duration(seconds: seconds));
    }
    updateTrackChapterRead(ref);
  }

  /// [manual] is the user's own send: it skips the "update progress after
  /// reading" switch, which only turns the automatic bump off.
  void updateTrackChapterRead(dynamic ref, {bool manual = false}) {
    if (!(ref is WidgetRef || ref is Ref)) return;
    final updateProgressAfterReading =
        manual || ref.read(updateProgressAfterReadingStateProvider);
    final manga = this.manga.value;
    if (kDebugMode) {
      debugPrint(
        '[TrackUpdate] ${DateTime.now().toIso8601String()} '
        'enter chapter="$name" manga="${manga?.name}" '
        'updateProgressAfterReading=$updateProgressAfterReading',
      );
    }
    if (!updateProgressAfterReading) return;
    if (manga == null) {
      if (kDebugMode) {
        debugPrint('[TrackUpdate] manga is null, aborting');
      }
      if (manual) {
        ChapterTrackingHooks.instance.showFlash?.call(
          'Could not send progress\nThis chapter has no title',
          error: true,
        );
      }
      return;
    }
    final chapterNumber = ChapterRecognition().parseEpisodeNumber(
      manga.name!,
      name!,
    );
    if (kDebugMode) {
      debugPrint(
        '[TrackUpdate] parsed chapterNumber=$chapterNumber '
        'itemType=${manga.itemType}',
      );
    }

    // The match the user picked by hand is stored on the MAL-Sync track row.
    // The bridge has to write to that entry: a fresh title search can land on
    // a different entry, and then the user's own entry never moves.
    final matchUrl = matchUrlFor(manga);
    if (kDebugMode) {
      debugPrint('[TrackUpdate] matchUrl=$matchUrl');
    }

    // Every track write goes through the MAL-Sync bridge: it owns the accounts
    // and the lists, so there is no second path to keep in step with it.
    if (kDebugMode) {
      debugPrint(
        '[MALSyncTrace] ${DateTime.now().toIso8601String()} '
        'chapter-complete title=${manga.name} chapter=$name '
        'chapterNumber=$chapterNumber',
      );
    }
    if (manual) {
      // A tracker answer takes a search and a write; acknowledge the tap at
      // once with a sticky bar the result replaces when it arrives.
      ChapterTrackingHooks.instance.showFlash?.call(
        '${manga.name}\nSending progress...',
        sticky: true,
      );
    }
    unawaited(
      _syncWithConfirmations(
        manga,
        chapterNumber,
        matchUrl,
        chapterId: id,
        manual: manual,
      ).catchError((
        Object error,
        StackTrace stack,
      ) {
        debugPrint(
          '[MALSyncTrace] ${DateTime.now().toIso8601String()} sync failed '
          'title=${manga.name} error=$error\n$stack',
        );
        ChapterTrackingHooks.instance.showFlash?.call(
          '${manga.name}\nCould not send progress: '
          '${_errorReason(error)}',
          error: true,
        );
      }),
    );
  }

  /// The message of an error without the `Exception: ` prefix the bridge
  /// adds around a plain refusal, so the bar reads as one line.
  static String _errorReason(Object error) {
    final text = error.toString();
    return text.startsWith('Exception: ') ? text.substring(11) : text;
  }

  /// The MAL-Sync-style question before a bump: "Set as completed?" when the
  /// chapter is the last one. Saying no still bumps the progress but leaves the
  /// status reading. The "Start reading?" question is not here: the reader
  /// asks it when it opens, so a title it cannot read is asked once.
  static Future<void> _syncWithConfirmations(
    Manga manga,
    int chapterNumber,
    String? matchUrl, {
    int? chapterId,
    bool manual = false,
  }) async {
    final title = manga.name!;
    final type = manga.itemType == ItemType.anime ? 'anime' : 'manga';
    int? total;
    List<Map<String, dynamic>> scoreOptions = [];
    final lookup = await _lookupEntryForSync(
      manga: manga,
      chapterId: chapterId,
      title: title,
      type: type,
      matchUrl: matchUrl,
      manual: manual,
    );
    final entry = lookup?['entry'];
    if (entry is Map) {
      total = (entry['totalEpisodes'] as num?)?.toInt();
      if (_checkSyncRefuses(entry, chapterNumber)) {
        if (!manual) {
          // MAL-Sync's checkSync refuses locally when the account already
          // holds this chapter or a later one: no write, no bar.
          debugPrint(
            '[MALSyncTrace] checkSync refused locally: already at or past '
            'chapter $chapterNumber',
          );
          return;
        }
      }
    }
    final options = lookup?['scoreOptions'];
    if (options is List) {
      scoreOptions = options
          .whereType<Map>()
          .cast<Map<String, dynamic>>()
          .toList();
    }

    // "Set as completed?" - this is the last chapter/episode. The bar carries
    // the score dropdown, and a Yes applies the chosen score.
    int? statusToSet;
    int? scoreToSet;
    final isLast = total != null && total > 0 && chapterNumber >= total;
    if (isLast) {
      final (ok, score) = await _confirmWithScore(
        'Set as completed?',
        scoreOptions,
      );
      if (ok) {
        statusToSet = 2; // malsync status.Completed
        scoreToSet = score;
      }
    }

    await _syncViaYuriSync(
      manga,
      chapterNumber,
      url: matchUrl,
      status: statusToSet,
      score: scoreToSet,
      manual: manual,
    );
  }

  /// Whether MAL-Sync's `checkSync` would stop this bump locally: the entry
  /// already holds this chapter or a later one. A Completed entry is refused
  /// for anything but episode/chapter 1, which may still ask to start
  /// rereading/rewatching.
  static bool _checkSyncRefuses(Map entry, int chapterNumber) {
    final status = (entry['status'] as num?)?.toInt() ?? 0;
    if (status == _statusCompleted) {
      return chapterNumber != 1;
    }
    final current = (entry['episode'] as num?)?.toInt() ?? 0;
    return current >= chapterNumber;
  }

  /// The entry lookup for a sync: the one made when the reader opened, when
  /// there is one, so the threshold send does not search the title again.
  static Future<Map<String, dynamic>?> _lookupEntryForSync({
    required Manga manga,
    required int? chapterId,
    required String title,
    required String type,
    required String? matchUrl,
    required bool manual,
  }) async {
    final matched = ChapterTrackingHooks.instance.entryMatched;
    if (chapterId != null) {
      final cached = _sessionEntryLookups[chapterId];
      if (cached != null) {
        final result = await cached;
        // A manual action still asks when the open lookup was skipped (for
        // example with automatic tracking off); a real answer is reused.
        if (!manual || result != null) {
          if (result != null) matched?.call(manga: manga, result: result);
          return result;
        }
      }
    }
    final entryFind = ChapterTrackingHooks.instance.entryFind;
    if (entryFind == null) return null;
    final future = () async {
      try {
        final result = await entryFind(
          title: title,
          type: type,
          url: matchUrl,
        );
        matched?.call(manga: manga, result: result);
        return result;
      } catch (error) {
        debugPrint(
          '[TrackUpdate] could not read the entry before syncing: $error',
        );
        return null;
      }
    }();
    if (chapterId != null) _sessionEntryLookups[chapterId] = future;
    return future;
  }

  /// A Yes/No question at the top of the screen, the way MAL-Sync asks. An
  /// optional score dropdown rides on the bar, as the "Set as completed?"
  /// question carries one.
  static Future<(bool, int?)> _confirmWithScore(
    String message, [
    List<Map<String, dynamic>> scoreOptions = const [],
  ]) async {
    final confirm = ChapterTrackingHooks.instance.confirmWithScore;
    if (confirm == null) return (true, null);
    return confirm(message, scoreOptions);
  }

  static Future<void> _syncViaYuriSync(
    Manga manga,
    int chapterNumber, {
    String? url,
    int? status,
    int? score,
    bool manual = false,
  }) async {
    final title = manga.name!;
    final type = manga.itemType == ItemType.anime ? 'anime' : 'manga';
    final trackAuto = ChapterTrackingHooks.instance.trackAuto;
    if (trackAuto == null) {
      ChapterTrackingHooks.instance.showFlash?.call(
        '$title\nCould not send progress: the tracking service is unavailable',
        error: true,
      );
      return;
    }
    if (kDebugMode) {
      debugPrint(
        '[MALSyncTrace] ${DateTime.now().toIso8601String()} track.auto start '
        'title=$title chapter=$chapterNumber type=$type',
      );
    }
    try {
      final result = await trackAuto(
        title: title,
        type: type,
        chapter: type == 'manga' ? chapterNumber : null,
        episode: type == 'anime' ? chapterNumber : null,
        url: url,
        status: status,
        score: score,
      );
      if (kDebugMode) {
        debugPrint(
          '[MALSyncTrace] ${DateTime.now().toIso8601String()} track.auto done '
          'title=$title chapter=$chapterNumber result=$result',
        );
      }
      // Re-read the panel so the bumped value shows without the user leaving
      // the page and opening it again.
      ChapterTrackingHooks.instance.refreshPanel?.call();
      _showSyncResult(
        result,
        manga: manga,
        statusSet: status != null,
        scoreSet: score != null,
        manual: manual,
      );
    } catch (error, stack) {
      debugPrint(
        '[MALSyncTrace] ${DateTime.now().toIso8601String()} track.auto failed '
        'title=$title chapter=$chapterNumber error=$error\n$stack',
      );
      ChapterTrackingHooks.instance.showFlash?.call(
        '$title\nCould not send progress: ${_errorReason(error)}',
        error: true,
      );
    }
  }

  /// Puts the entry back to what it held before the sync, using the state the
  /// write reported: a decrement would leave a status or a score that write set
  /// in place, and would write zero for chapter one.
  static Future<void> _undoSync(Map<String, dynamic> result) async {
    final url = result['url'] as String?;
    final type = result['type'] == 'anime' ? 'anime' : 'manga';
    final previous = result['previous'];
    final hooks = ChapterTrackingHooks.instance;
    try {
      if (url == null || url.isEmpty || previous is! Map) {
        throw Exception('the sync did not report what it replaced');
      }
      final progress = (previous['progress'] as num?)?.toInt() ?? 0;
      final status = (previous['status'] as num?)?.toInt() ?? 0;
      final score = (previous['score'] as num?)?.toInt() ?? 0;
      if (previous['onList'] != true) {
        // The sync added the entry, so undoing it means removing it again.
        final entryDelete = hooks.entryDelete;
        if (entryDelete == null) {
          throw Exception('the tracking hooks are not registered');
        }
        await entryDelete(url: url, type: type);
      } else {
        final entryUpdate = hooks.entryUpdate;
        if (entryUpdate == null) {
          throw Exception('the tracking hooks are not registered');
        }
        await entryUpdate(
          url: url,
          type: type,
          progress: progress,
          status: status > 0 ? status : null,
          score: score,
        );
      }
      hooks.refreshPanel?.call();
    } catch (error) {
      debugPrint(
        '[MALSyncTrace] ${DateTime.now().toIso8601String()} undo failed '
        'url=$url error=$error',
      );
      // One line, once: a failed undo must not look like it worked.
      hooks.showFlash?.call('Could not undo the sync', error: true);
    }
  }

  /// The bottom pop-up after a sync, the way MAL-Sync answers a finished
  /// chapter: the title, then `Volume: X/Y | Chapter: X/Y`, then the pink
  /// `Undo` / `Wrong?` buttons.
  static void _showSyncResult(
    Map<String, dynamic> result, {
    required Manga manga,
    required bool statusSet,
    required bool scoreSet,
    bool manual = false,
  }) {
    final hooks = ChapterTrackingHooks.instance;
    if (hooks.showFlash == null) return;
    final title = manga.name!;
    final statusKind = result['status'];
    // MAL-Sync shows no bar when a write changes nothing (the entry already
    // holds this chapter or a later one); only a manual send reports back.
    if (statusKind == 'stale' && !manual) return;
    // A search that found no entry says so; the reply carries no progress or
    // status for the bar to show.
    if (statusKind == 'not_found') {
      hooks.showFlash?.call(
        '$title\nNot found on the tracking service',
        error: true,
      );
      return;
    }
    final failed = statusKind == 'failed';
    final type = result['type'] == 'anime' ? 'anime' : 'manga';
    final status = (result['entryStatus'] as num?)?.toInt() ?? 0;
    final volume = (result['volume'] as num?)?.toInt() ?? 0;
    final totalVolumes = (result['totalVolumes'] as num?)?.toInt() ?? 0;
    final episode = (result['progress'] as num?)?.toInt() ?? 0;
    final totalEpisodes = (result['totalEpisodes'] as num?)?.toInt() ?? 0;
    final score = (result['score'] as num?)?.toInt() ?? 0;

    final parts = <String>[];
    final statusWord = _statusWord(status, type);
    // The status word appears only when this sync set one, the way MAL-Sync
    // shows a field only when it changed.
    if (statusSet && statusWord.isNotEmpty) parts.add(statusWord);
    if (volume > 0) {
      parts.add('Volume: $volume/${totalVolumes > 0 ? totalVolumes : '?'}');
    }
    if (episode > 0) {
      final label = type == 'anime' ? 'Episode:' : 'Chapter:';
      // The entry's total is not always known: then the number stands alone.
      parts.add(
        totalEpisodes > 0
            ? '$label $episode/$totalEpisodes'
            : '$label $episode',
      );
    }
    if (scoreSet && score > 0) parts.add('Your Score: $score');

    // A refused (stale) write shows the entry's current state in the standard
    // row, the way MAL-Sync does; only a failure carries the error message.
    final message = failed
        ? result['message'] is String
              ? '$title\n${result['message']}'
              : '$title\nCould not send progress'
        : parts.isEmpty
        ? title
        : '$title\n${parts.join(' | ')}';
    hooks.showFlash?.call(
      message,
      error: failed,
      // The result carries the per-service outcomes; the app builds its report.
      result: result,
      // A refused write has nothing to undo.
      onUndo: result['status'] == 'stale' ? null : () => _undoSync(result),
      // The correction sheet wants the title the entry belongs to, which is
      // the one the reader has open: the bar carries it into the flow.
      onWrong: () => hooks.showCorrection?.call(manga: manga),
    );
  }

  static String _statusWord(int status, String type) {
    return switch (status) {
      1 => type == 'anime' ? 'Watching' : 'Reading',
      2 => 'Completed',
      3 => 'On Hold',
      4 => 'Dropped',
      5 => type == 'anime' ? 'Plan to Watch' : 'Plan to Read',
      6 => type == 'anime' ? 'Rewatching' : 'Rereading',
      7 => 'Considering',
      _ => '',
    };
  }
}
