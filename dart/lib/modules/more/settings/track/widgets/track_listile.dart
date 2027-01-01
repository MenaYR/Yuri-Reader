import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mangayomi_core/providers/l10n_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi_core/models/track.dart';
import 'package:mangayomi_core/models/track_preference.dart';
import 'package:mangayomi_core/modules/more/settings/track/providers/track_providers.dart';
import 'package:yuri_reader/modules/malsync/malsync_panel.dart'
    show malsyncSyncTick;
import 'package:yuri_reader/modules/more/widgets/dialog_actions.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';
import 'package:mangayomi_core/utils/constant.dart';

class TrackListile extends ConsumerWidget {
  final VoidCallback onTap;
  final int id;
  final List<TrackPreference> entries;
  final String? text;

  /// Opens the tracker's own settings page, when it has one. MAL-Sync does
  /// (its web app holds both the tracked list and the settings); the services
  /// do not, and then no button is shown.
  final VoidCallback? onSettings;
  const TrackListile({
    super.key,
    required this.onTap,
    required this.id,
    required this.entries,
    this.text,
    this.onSettings,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final bool isLogged = entries
        .where((element) => element.syncId == id)
        .isNotEmpty;
    // MAL-Sync has no account behind it: its row is the way into its own list,
    // so a tap there never logs anything out.
    final bool canLogOut = isLogged && id != TrackerProviders.malsync.syncId;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        leading: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: trackInfos(id).$3,
          ),
          width: 60,
          height: 70,
          child: trackerIcon(id),
        ),
        trailing: (onSettings == null && !isLogged)
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Left of the green tick, where a tracker that has its own
                  // settings page shows it.
                  if (onSettings != null)
                    IconButton(
                      onPressed: onSettings,
                      tooltip: l10n.settings,
                      icon: const Icon(Icons.settings, size: 26),
                    ),
                  if (isLogged)
                    const Icon(Icons.check, size: 30, color: Colors.green),
                ],
              ),
        onTap: canLogOut
            ? () => showLogOutDialog(
                context,
                serviceName: trackInfos(id).$2,
                onLogOut: () => unawaited(_logOut(ref, id)),
              )
            : onTap,
        // The tracker is always named: with only its logo to tell them apart,
        // a series' sheet listed the same "Add tracking" once per tracker.
        title: Text(trackInfos(id).$2),
        subtitle: text != null
            ? Text(text!, style: const TextStyle(fontSize: 13))
            : null,
      ),
    );
  }
}

/// Leaves [syncId] on this device, and then on the bridge when the bridge is
/// set to that same service: malsync's own sign out. A bridge that is not
/// running, or that refuses, must not undo a logout the reader asked for, so
/// the local sign-out comes first and the failure is only logged.
Future<void> _logOut(WidgetRef ref, int syncId) async {
  ref.read(tracksProvider(syncId: syncId).notifier).logout();
  final provider = TrackerProviders.fromSyncId(syncId)?.bridgeProvider;
  if (provider == null) return;
  try {
    await YuriSyncService().authLogout(provider);
    malsyncSyncTick.value++;
  } catch (error) {
    debugPrint('[TrackListile] bridge sign-out failed: $error');
  }
}
