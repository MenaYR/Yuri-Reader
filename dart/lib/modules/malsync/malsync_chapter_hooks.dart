// App-side MAL-Sync implementation of the chapter tracking hooks.
//
// The business half only knows the callback surface in
// `package:mangayomi_core/utils/extensions/chapter_tracking_hooks.dart`; this
// file binds it to the app package's sync service, flash/confirm widgets,
// correction sheet, panel notifier and reader router. It is registered once
// from `main()` before the first frame.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mangayomi_core/models/manga.dart';
import 'package:mangayomi_core/utils/extensions/chapter_tracking_hooks.dart';
import 'package:yuri_reader/models/sync_report.dart';
import 'package:yuri_reader/modules/malsync/malsync_correction.dart';
import 'package:yuri_reader/modules/malsync/malsync_flash.dart';
import 'package:yuri_reader/modules/malsync/malsync_panel.dart';
import 'package:yuri_reader/modules/manga/reader/providers/push_router.dart';
import 'package:yuri_reader/router/router.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';

/// Binds the business-half chapter tracking callbacks to the app's MAL-Sync
/// modules. Safe to call before `runApp`.
void registerMalSyncChapterHooks() {
  final service = YuriSyncService();
  final hooks = ChapterTrackingHooks.instance;

  hooks.pushReaderView = (context, chapter) =>
      pushMangaReaderView(context: context, chapter: chapter);
  hooks.settingsList = service.settingsList;
  hooks.entryFind = ({required title, required type, url}) =>
      service.entryFind(title: title, type: type, url: url);
  hooks.entryMatched = persistMalSyncMatchFromEntry;
  hooks.entryUpdate = ({required url, required type, progress, status, score}) =>
      service.entryUpdate(
        url: url,
        type: type,
        progress: progress,
        status: status,
        score: score,
      );
  hooks.entryDelete = ({required url, required type}) =>
      service.entryDelete(url: url, type: type);
  hooks.trackAuto =
      ({
        required title,
        required type,
        chapter,
        episode,
        url,
        status,
        score,
      }) => service.trackAuto(
        title: title,
        type: type,
        chapter: chapter,
        episode: episode,
        url: url,
        status: status,
        score: score,
      );
  hooks.confirmWithScore = _confirmWithScore;
  hooks.refreshPanel = () {
    malsyncSyncTick.value++;
  };
  hooks.showCorrection = _showCorrection;
  hooks.showFlash = _showFlash;
}

/// The app-side copy of the MAL-Sync confirm bar shown at the top of the
/// screen, carrying an optional score dropdown.
Future<(bool, int?)> _confirmWithScore(
  String message,
  List<Map<String, dynamic>> scoreOptions,
) async {
  final context = navigatorKey.currentContext;
  if (context == null || !context.mounted) return (true, null);
  final overlay = navigatorKey.currentState?.overlay;
  if (overlay == null) return (true, null);
  final completer = Completer<(bool, int?)>();
  late OverlayEntry entry;
  void finish(bool answer, int? score) {
    // The answer is recorded before the bar goes: taking it down settles a
    // bar that is still up as "no", and that fallback would replace the Yes
    // being given right now with a no, so the write never ran.
    if (completer.isCompleted) return;
    completer.complete((answer, score));
    dismissMalSyncConfirm();
  }

  entry = OverlayEntry(
    builder: (context) => MalSyncFlashConfirm(
      message: message,
      scoreOptions: scoreOptions,
      onAnswer: finish,
    ),
  );
  overlay.insert(entry);
  // Leaving the reader answers "no": the bar must not follow the user out.
  registerMalSyncConfirm(entry, () {
    if (!completer.isCompleted) completer.complete((false, null));
  });
  return completer.future;
}

void _showCorrection({required Manga manga}) {
  final context = navigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  unawaited(showMalSyncCorrection(context, manga: manga));
}

void _showFlash(
  String message, {
  bool? error,
  Map<String, dynamic>? result,
  Future<void> Function()? onUndo,
  void Function()? onWrong,
  bool? sticky,
}) {
  showMalSyncFlash(
    message,
    error: error ?? false,
    report: result == null ? null : SyncReport.read(result),
    onUndo: onUndo == null ? null : () => unawaited(onUndo()),
    onWrong: onWrong,
    sticky: sticky ?? false,
  );
}
