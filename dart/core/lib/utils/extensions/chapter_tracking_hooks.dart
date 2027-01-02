// Business-half hook surface for chapter tracking and reader navigation.
//
// The business half must never import the app package. Everything the chapter
// flow needs from the app's MAL-Sync UI and services therefore goes through
// these assignable callbacks. The app registers its implementation once at
// startup; when a callback is absent the core flow falls back to a harmless
// null-safe default instead of reaching upward.

import 'package:flutter/widgets.dart';
import 'package:mangayomi_core/models/chapter.dart';
import 'package:mangayomi_core/models/manga.dart';

typedef ChapterReaderOpener =
    Future<void> Function(BuildContext context, Chapter chapter);

typedef ChapterSettingsList = Future<Map<String, dynamic>> Function();

typedef ChapterEntryFind =
    Future<Map<String, dynamic>> Function({
      required String title,
      required String type,
      String? url,
    });

/// Keeps the entry an `entry.find` reply matched on the title's local row.
typedef ChapterEntryMatched =
    void Function({
      required Manga manga,
      required Map<String, dynamic> result,
    });

typedef ChapterEntryUpdate =
    Future<Map<String, dynamic>> Function({
      required String url,
      required String type,
      int? progress,
      int? status,
      int? score,
    });

typedef ChapterEntryDelete =
    Future<Map<String, dynamic>> Function({
      required String url,
      required String type,
    });

typedef ChapterTrackAuto =
    Future<Map<String, dynamic>> Function({
      required String title,
      required String type,
      int? chapter,
      int? episode,
      String? url,
      int? status,
      int? score,
    });

typedef ChapterConfirmWithScore =
    Future<(bool, int?)> Function(
      String message,
      List<Map<String, dynamic>> scoreOptions,
    );

typedef ChapterSyncFlash =
    void Function(
      String message, {
      bool? error,
      Map<String, dynamic>? result,
      Future<void> Function()? onUndo,
      void Function()? onWrong,
      bool? sticky,
    });

class ChapterTrackingHooks {
  ChapterTrackingHooks._();

  static final ChapterTrackingHooks instance = ChapterTrackingHooks._();

  /// Opens the reader for [chapter]; the app supplies the go_router push.
  ChapterReaderOpener? pushReaderView;

  /// MAL-Sync bridge calls; the app forwards them to its sync service.
  ChapterSettingsList? settingsList;
  ChapterEntryFind? entryFind;

  /// Called after [entryFind] finds an entry for a title, so the app can keep
  /// that automatic match on the title's local row when none is saved yet.
  ChapterEntryMatched? entryMatched;
  ChapterEntryUpdate? entryUpdate;
  ChapterEntryDelete? entryDelete;
  ChapterTrackAuto? trackAuto;

  /// Shows the MAL-Sync Yes/No bar and returns the answer plus chosen score.
  ChapterConfirmWithScore? confirmWithScore;

  /// Re-reads the MAL-Sync panel after a write.
  void Function()? refreshPanel;

  /// Opens the correction sheet for [manga].
  void Function({required Manga manga})? showCorrection;

  /// Shows the MAL-Sync flash bar. [result] is the sync reply so the app can
  /// build its own report and show Undo or Wrong? buttons.
  ChapterSyncFlash? showFlash;
}
