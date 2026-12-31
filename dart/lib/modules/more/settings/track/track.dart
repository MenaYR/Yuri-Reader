import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi_core/database/isar.dart';
import 'package:mangayomi_core/utils/platform_utils.dart';
import 'package:mangayomi_core/models/track.dart';
import 'package:mangayomi_core/models/track_preference.dart';
import 'package:mangayomi_core/services/trackers/local_tracker.dart';
import 'package:yuri_reader/modules/malsync/malsync_list_sync_screen.dart';
import 'package:yuri_reader/modules/malsync/malsync_screen.dart';
import 'package:mangayomi_core/modules/more/settings/track/providers/track_providers.dart';
import 'package:yuri_reader/modules/more/settings/track/widgets/track_listile.dart';
import 'package:yuri_reader/modules/more/widgets/list_tile_widget.dart';
import 'package:mangayomi_core/providers/l10n_providers.dart';
import 'package:mangayomi_core/utils/extensions/build_context_extensions.dart';

class TrackScreen extends ConsumerWidget {
  const TrackScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updateProgressAfterReading = ref.watch(
      updateProgressAfterReadingStateProvider,
    );
    final l10n = l10nLocalizations(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10nLocalizations(context)!.tracking)),
      body: SingleChildScrollView(
        padding: pageInsets(context),
        child: StreamBuilder(
          stream: isar.trackPreferences.filter().syncIdIsNotNull().watch(
            fireImmediately: true,
          ),
          builder: (context, snapshot) {
            List<TrackPreference>? entries = snapshot.hasData
                ? snapshot.data
                : [];
            return Column(
              children: [
                SwitchListTile(
                  value: updateProgressAfterReading,
                  title: Text(context.l10n.updateProgressAfterReading),
                  onChanged: (value) {
                    ref
                        .read(updateProgressAfterReadingStateProvider.notifier)
                        .set(value);
                  },
                ),
                Padding(
                  padding: const EdgeInsets.only(
                    left: 15,
                    right: 15,
                    bottom: 10,
                    top: 5,
                  ),
                  child: Row(
                    children: [
                      Text(
                        'Sync Tools',
                        style: TextStyle(
                          fontSize: 13,
                          color: context.primaryColor,
                        ),
                      ),
                    ],
                  ),
                ),
                // MAL-Sync is the sync layer itself, not a site you log in to:
                // its row is both a marker, so it keeps its place among the
                // trackers, and the way in to its tracked list.
                TrackListile(
                  onTap: () async {
                    final notifier = ref.read(
                      tracksProvider(
                        syncId: TrackerProviders.malsync.syncId,
                      ).notifier,
                    );
                    notifier.login(
                      TrackPreference(
                        syncId: TrackerProviders.malsync.syncId,
                        username: 'MAL-Sync',
                      ),
                    );
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const MalSyncScreen(),
                      ),
                    );
                  },
                  id: TrackerProviders.malsync.syncId,
                  entries: entries!,
                  // MAL-Sync's own screens: the tracked list and its settings,
                  // drawn from the bridge rather than a page of ours.
                  onSettings: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const MalSyncScreen(),
                    ),
                  ),
                ),
                // The services are signed in one place, from the bridge's list
                // sync, so the row says where the sign-in happens instead of
                // listing the sites again here.
                ListTileWidget(
                  title: 'List sync',
                  subtitle: 'Sign in to AniList, Kitsu, MyAnimeList and Simkl '
                      'here',
                  icon: Icons.sync,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const MalSyncListSyncScreen(),
                    ),
                  ),
                ),
                SwitchListTile(
                  value: entries.any(
                    (e) => e.syncId == TrackerProviders.local.syncId,
                  ),
                  title: Text(l10n.local_tracking),
                  subtitle: Text(
                    l10n.local_tracking_desc,
                    style: const TextStyle(fontSize: 12),
                  ),
                  onChanged: (on) {
                    final local = ref.read(
                      localTrackerProvider(
                        syncId: TrackerProviders.local.syncId,
                        itemType: null,
                        widgetRef: ref,
                      ).notifier,
                    );
                    on ? local.enable() : local.disable();
                  },
                ),
                ListTile(
                  title: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          color: context.secondaryColor,
                        ),
                      ],
                    ),
                  ),
                  subtitle: Text(
                    l10n.tracking_warning_info,
                    style: TextStyle(
                      fontSize: 11,
                      color: context.secondaryColor,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
