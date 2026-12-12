import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yuri_reader/models/track.dart';
import 'package:yuri_reader/models/track_preference.dart';
import 'package:yuri_reader/modules/malsync/malsync_style.dart';
import 'package:yuri_reader/modules/more/widgets/dialog_actions.dart';
import 'package:yuri_reader/modules/widgets/tracker_account_avatar.dart';
import 'package:yuri_reader/repositories/track_repository.dart';
import 'package:yuri_reader/services/trackers/anilist.dart';
import 'package:yuri_reader/services/trackers/kitsu.dart';
import 'package:yuri_reader/services/trackers/myanimelist.dart';
import 'package:yuri_reader/services/trackers/simkl.dart';
import 'package:yuri_reader/services/trackers/trakt_tv.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';
import 'package:yuri_reader/utils/constant.dart';

/// MAL-Sync's list sync page: one row per service, its state, and the way in.
///
/// The arrangement is its own `settings-list-sync.vue`: the provider list, each
/// provider a row with its mark, its name and what it says about the account.
/// Signing in goes through the same tracker flows the app's own tracker rows
/// used - not a second sign-in of this screen's own - so a login made here is a
/// login everywhere, and the state shown is the app's stored login, read from
/// the same place those rows read it.
class MalSyncListSyncScreen extends ConsumerStatefulWidget {
  const MalSyncListSyncScreen({super.key});

  @override
  ConsumerState<MalSyncListSyncScreen> createState() =>
      _MalSyncListSyncScreenState();
}

class _MalSyncListSyncScreenState extends ConsumerState<MalSyncListSyncScreen> {
  /// Their page is one narrow column.
  static const _contentWidth = 720.0;

  /// Every service this screen can sign in to. Each one has a flow in
  /// `services/trackers`, which is why no other service is listed.
  static const _services = <TrackerProviders>[
    TrackerProviders.myAnimeList,
    TrackerProviders.anilist,
    TrackerProviders.kitsu,
    TrackerProviders.simkl,
    TrackerProviders.trakt,
  ];

  /// The services a sign-in is running for, so their button cannot fire twice.
  final Set<int> _busy = {};

  Future<void> _signIn(TrackerProviders service) async {
    if (_busy.contains(service.syncId)) return;
    setState(() => _busy.add(service.syncId));
    bool? signedIn;
    try {
      signedIn = await _flowFor(service);
    } catch (error) {
      debugPrint('[MalsyncListSync] ${service.name} sign-in failed: $error');
      signedIn = false;
    } finally {
      if (mounted) setState(() => _busy.remove(service.syncId));
    }
    // A closed browser is not a failure, and a null answer is exactly that.
    if (signedIn == false && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Could not sign in to ${service.name}')),
        );
    }
  }

  /// Forgets [service] everywhere it is signed in: the account this app keeps
  /// for it, and the bridge's sign-in for it.
  Future<void> _signOut(TrackerProviders service) async {
    if (_busy.contains(service.syncId)) return;
    final name = trackInfos(service.syncId).$2;
    setState(() => _busy.add(service.syncId));
    try {
      await _signOutOfBridge(service);
      // Last, so a refused sign-out above leaves the row as it was.
      await trackRepository.deletePreference(service.syncId);
    } catch (error) {
      debugPrint('[MalsyncListSync] $name sign-out failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('Could not sign out of $name')));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(service.syncId));
    }
  }

  /// The bridge's own sign-out, for the one service it is set to: its call
  /// clears that provider and refuses any other, so a service it is not set to
  /// has no sign-in there to forget.
  Future<void> _signOutOfBridge(TrackerProviders service) async {
    final provider = service.bridgeProvider;
    if (provider == null) return;
    final bridge = YuriSyncService();
    final settings = await bridge.settingsList();
    final mode = '${settings['syncMode'] ?? ''}'.toUpperCase();
    // MyAnimeList's two sync modes share its one token.
    if (mode != provider.toUpperCase() &&
        !(provider == 'mal' && mode == 'MALAPI')) {
      return;
    }
    await bridge.authLogout(provider);
  }

  /// The service's own flow, unchanged. Kitsu is the one that asks for a
  /// password instead of opening a browser, so its flow is its dialog.
  Future<bool?> _flowFor(TrackerProviders service) {
    return switch (service) {
      TrackerProviders.myAnimeList => ref
          .read(
            myAnimeListProvider(
              syncId: service.syncId,
              itemType: null,
              widgetRef: ref,
            ).notifier,
          )
          .login(),
      TrackerProviders.anilist => ref
          .read(anilistProvider(syncId: service.syncId, widgetRef: ref).notifier)
          .login(),
      TrackerProviders.kitsu => _signInToKitsu(),
      TrackerProviders.simkl => ref
          .read(
            simklProvider(
              syncId: service.syncId,
              itemType: null,
              widgetRef: ref,
            ).notifier,
          )
          .login(),
      TrackerProviders.trakt => ref
          .read(
            traktTvProvider(
              syncId: service.syncId,
              itemType: null,
              widgetRef: ref,
            ).notifier,
          )
          .login(),
      _ => Future<bool?>.value(null),
    };
  }

  /// Kitsu's flow takes an email and a password, so it needs the fields for
  /// them. The dialog stays open on a refusal, showing why, as the tracker
  /// row's did; [null] means it was closed without signing in.
  Future<bool?> _signInToKitsu() async {
    final email = TextEditingController();
    final password = TextEditingController();
    var busy = false;
    var error = '';
    try {
      return await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            Future<void> submit() async {
              setDialogState(() {
                busy = true;
                error = '';
              });
              final result = await ref
                  .read(
                    kitsuProvider(
                      syncId: TrackerProviders.kitsu.syncId,
                      widgetRef: ref,
                    ).notifier,
                  )
                  .login(email.text.trim(), password.text);
              if (result.$1) {
                TextInput.finishAutofillContext();
                if (dialogContext.mounted) {
                  Navigator.of(dialogContext).pop(true);
                }
              } else {
                setDialogState(() {
                  busy = false;
                  error = result.$2;
                });
              }
            }

            final canSubmit =
                !busy &&
                email.text.trim().isNotEmpty &&
                password.text.isNotEmpty;
            return AlertDialog(
              title: const Text('Sign in to Kitsu'),
              content: AutofillGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: email,
                      autofocus: true,
                      autofillHints: const [
                        AutofillHints.email,
                        AutofillHints.username,
                      ],
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => setDialogState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Email or username',
                      ),
                    ),
                    TextField(
                      controller: password,
                      obscureText: true,
                      autofillHints: const [AutofillHints.password],
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => setDialogState(() {}),
                      onSubmitted: (_) {
                        if (canSubmit) submit();
                      },
                      decoration: const InputDecoration(labelText: 'Password'),
                    ),
                    if (error.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        error,
                        style: const TextStyle(
                          color: Colors.red,
                          fontSize: MalSyncStyle.smallText,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: busy
                      ? null
                      : () => Navigator.of(dialogContext).pop(null),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: canSubmit ? submit : null,
                  child: busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Sign in'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      email.dispose();
      password.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MalSyncStyle.background(context),
      appBar: AppBar(
        backgroundColor: MalSyncStyle.background(context),
        foregroundColor: MalSyncStyle.text(context),
        elevation: 0,
        title: const Text('List sync'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _contentWidth),
          child: StreamBuilder<List<TrackPreference>>(
            // The app's stored logins: the same rows the tracker screen read,
            // so nothing is lost by the rows moving here.
            stream: trackRepository.watchAllWithSyncId(),
            builder: (context, snapshot) {
              final preferences = snapshot.data ?? const <TrackPreference>[];
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(
                  MalSyncStyle.spacerHalf,
                  MalSyncStyle.spacerHalf,
                  MalSyncStyle.spacerHalf,
                  MalSyncStyle.spacer,
                ),
                children: [
                  Text(
                    'Signing in to more than one service sends your progress '
                    'to all of them.',
                    style: TextStyle(
                      color: MalSyncStyle.lightText(context),
                      fontSize: MalSyncStyle.smallText,
                    ),
                  ),
                  const SizedBox(height: MalSyncStyle.spacerHalf),
                  for (final service in _services)
                    _buildServiceRow(service, preferences),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// One provider row: its mark in its own colour, the service, the account or
  /// "Signed out", and the action on the right.
  Widget _buildServiceRow(
    TrackerProviders service,
    List<TrackPreference> preferences,
  ) {
    final info = trackInfos(service.syncId);
    TrackPreference? preference;
    for (final entry in preferences) {
      if (entry.syncId == service.syncId) {
        preference = entry;
        break;
      }
    }
    final account = preference?.accountLabel;
    final busy = _busy.contains(service.syncId);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: MalSyncStyle.spacerHalf),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: info.$3,
              borderRadius: BorderRadius.circular(MalSyncStyle.controlRadius),
            ),
            child: trackerIcon(service.syncId, size: 24, imageHeight: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  info.$2,
                  style: TextStyle(
                    color: MalSyncStyle.text(context),
                    fontSize: MalSyncStyle.baseFontSize,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  preference == null
                      ? 'Signed out'
                      : account == null
                      ? 'Signed in'
                      : 'Signed in as $account',
                  style: TextStyle(
                    color: preference == null
                        ? MalSyncStyle.lightText(context)
                        : MalSyncStyle.text(context),
                    fontSize: MalSyncStyle.smallText,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          // Signing out forgets one service, so it asks first, in the same
          // dialog the tracker rows use.
          if (preference != null)
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => showLogOutDialog(
                      context,
                      serviceName: info.$2,
                      onLogOut: () => unawaited(_signOut(service)),
                    ),
              child: const Text('Sign out'),
            )
          else
            FilledButton(
              onPressed: busy ? null : () => _signIn(service),
              child: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Sign in'),
            ),
        ],
      ),
    );
  }
}
