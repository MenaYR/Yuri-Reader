import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yuri_reader/models/list_sync_update.dart';
import 'package:yuri_reader/models/track.dart';
import 'package:yuri_reader/modules/malsync/malsync_list_sync_cards.dart';
import 'package:yuri_reader/modules/malsync/malsync_provider_tile.dart';
import 'package:yuri_reader/modules/malsync/malsync_style.dart';
import 'package:yuri_reader/modules/more/widgets/dialog_actions.dart';
import 'package:yuri_reader/repositories/db_write_queue.dart';
import 'package:yuri_reader/repositories/track_repository.dart';
import 'package:yuri_reader/services/trackers/anilist.dart';
import 'package:yuri_reader/services/trackers/kitsu.dart';
import 'package:yuri_reader/services/trackers/myanimelist.dart';
import 'package:yuri_reader/services/trackers/simkl.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';
import 'package:yuri_reader/utils/constant.dart';

/// MAL-Sync's list sync page, in its own `settings-list-sync.vue` order: the
/// background sync row, the card linking to its documentation, then the one
/// card holding the Anime/Manga switch and the service tiles, then the sync
/// button and the updates list.
///
/// Everything on it comes from one answer of the tracker program, which walks
/// the seven services itself and reports each one's own line. So a service
/// that is not signed in, or refuses, is that tile's text and never an error
/// screen, and a tile asks nothing of any service on its own.
///
/// The top bar is the popup's `nav-bar.vue`: the bookmark, the search field,
/// the gear and the close glyph. The app's own navigation is kept - the close,
/// the gear and the back arrow leave the page.
class MalSyncListSyncScreen extends ConsumerStatefulWidget {
  const MalSyncListSyncScreen({super.key});

  @override
  ConsumerState<MalSyncListSyncScreen> createState() =>
      _MalSyncListSyncScreenState();
}

class _MalSyncListSyncScreenState extends ConsumerState<MalSyncListSyncScreen> {
  /// Their page is one narrow column.
  static const _contentWidth = 720.0;

  /// Their `wikiUrl` in that file: where the More Info link goes.
  static const _docsUrl = 'https://github.com/MALSync/MALSync/wiki/List-Sync';

  /// The half of their switch the page is looking at, as the program spells
  /// it: `anime` or `manga`.
  bool _manga = false;
  String get _type => _manga ? 'manga' : 'anime';

  /// The program's last answer, kept whole because a run takes it back
  /// unchanged and accepts each answer only once. The counts, the tiles and
  /// the updates on screen are this answer's.
  Map<String, dynamic>? _answer;

  /// True while an answer is on its way: their page draws its spinner there.
  bool _loading = true;

  /// True while a run is going.
  bool _running = false;

  /// Entries the running sync has written, out of how many it set out to do.
  int _written = 0;
  int _total = 0;

  /// Which answer the page is waiting for. A switch made while one is still
  /// on its way must not be drawn from the other type's answer.
  int _asked = 0;

  /// The services a sign-in or a sign-out is running for, so one tile cannot
  /// start it twice.
  final Set<int> _busy = {};

  /// The services whose sign-in is running, which is what a tile shows as
  /// `Signing in…` in place of its state line. Only the sign-in goes in here:
  /// a sign-out changes nothing a tile has to say while it runs.
  final Set<int> _signingIn = {};

  /// How long a sign-in may stay unanswered before the page stops waiting.
  ///
  /// The services that sign in through a browser wait for that window to come
  /// back to a local port, and the vendored helper allows five minutes for it,
  /// so a window closed straight after the tap leaves the page waiting with
  /// nothing to show. The page therefore puts its own shorter limit on the
  /// same wait, the same for every service it can sign in to.
  static const _signInLimit = Duration(seconds: 90);

  /// True once the page has handed the program the logins the app already
  /// holds. A token is offered once per visit to the page, not on every
  /// refresh: the program's own answer stays the truth, and a token it refuses
  /// must not be pushed again and again.
  bool _reconciled = false;

  /// Sign-ins finished from a tile. A hand-over already running must not put
  /// the list mode back over one of these: a sign-in is the person choosing
  /// the service, and only the page's own opening may not choose.
  int _signIns = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// Asks the program what the page shows for the current type.
  ///
  /// [discard] drops the answer on screen first, which the switch needs: the
  /// other type's tiles and counts must not stand in while this one is read.
  /// A fresh read of the same type keeps them, so a run or a sign-in does not
  /// blank the page it is reloading.
  Future<void> _load({bool discard = false}) async {
    final asked = ++_asked;
    setState(() {
      _loading = true;
      _running = false;
      if (discard) _answer = null;
    });
    try {
      final answer = await YuriSyncService().listSyncState(type: _type);
      if (!mounted || asked != _asked) return;
      setState(() {
        _answer = answer;
        _loading = false;
      });
      if (!_reconciled) {
        _reconciled = true;
        unawaited(_handOverTokens());
      }
    } catch (error) {
      // Each service's own refusal is in the answer, so a program that cannot
      // answer at all is the only case without lines. The page stays usable:
      // the tiles keep their names and the log carries the reason.
      debugPrint('[MalsyncListSync] state for $_type failed: $error');
      if (!mounted || asked != _asked) return;
      setState(() {
        // What was on screen described accounts that have moved since, so it
        // is not kept as if it were the answer.
        _answer = null;
        _loading = false;
      });
    }
  }

  /// The answer's services in its own order, each with its own line, its list
  /// size and the actions this app can take for it.
  List<MalSyncProvider> _providers() {
    final entries = _answer?['providers'];
    if (entries is! List) {
      // Nothing to show yet: their seven names, with their own `??` size.
      return [
        for (final name in malsyncListServices) MalSyncProvider(name: name),
      ];
    }
    return [
      for (final entry in entries)
        if (entry is Map) _provider(entry.cast<String, dynamic>()),
    ];
  }

  MalSyncProvider _provider(Map<String, dynamic> entry) {
    final service = _serviceOf('${entry['providerType'] ?? ''}');
    return MalSyncProvider(
      name: '${entry['providerType'] ?? ''}',
      state: '${entry['state'] ?? ''}',
      count: (entry['count'] as num?)?.toInt(),
      signingIn: service != null && _signingIn.contains(service.syncId),
      // Only the four services this app can sign in to carry a flow, and only
      // the ones with a bridge account can be signed out.
      onSignIn: service == null ? null : () => unawaited(_signIn(service)),
      onSignOut: service == null ? null : () => _confirmSignOut(service),
    );
  }

  /// The app's own service behind a tile's name. Both sides count their
  /// services the same way, so the sync id is what joins them.
  static TrackerProviders? _serviceOf(String name) =>
      switch (name.toUpperCase()) {
        'MAL' => TrackerProviders.fromSyncId(1),
        'ANILIST' => TrackerProviders.fromSyncId(2),
        'KITSU' => TrackerProviders.fromSyncId(3),
        'SIMKL' => TrackerProviders.fromSyncId(4),
        _ => null,
      };

  /// The service the program calls the main list, named as its tile is.
  String? get _master {
    final entries = _answer?['providers'];
    if (entries is! List) return null;
    for (final entry in entries) {
      if (entry is Map && entry['master'] == true) {
        return '${entry['providerType'] ?? ''}';
      }
    }
    return null;
  }

  /// The entries a run would change, in the answer's order.
  List<ListSyncUpdate> _updates() {
    final entries = _answer?['updates'];
    if (entries is! List) return const [];
    return [
      for (final entry in entries)
        if (entry is Map)
          ListSyncUpdate.fromJson(entry.cast<String, dynamic>()),
    ];
  }

  /// Their item count: what the answer says a run would touch.
  int get _items => (_answer?['items'] as num?)?.toInt() ?? 0;

  /// MAL-Sync spells a signed-in service's own line `Done`, which is the only
  /// mark the answer carries for it.
  static bool _signedIn(Object? state) => '${state ?? ''}'.trim() == 'Done';

  /// Brings the program up to date with the logins the app already holds: a
  /// service this app is signed in to, and the answer leaves unsigned, gets the
  /// token the app stores for it.
  ///
  /// Only the services the answer names are looked at, and a service it reports
  /// as signed in is left alone. The exchange that carries a token also chooses
  /// the service the lists are read from, so the page reads that choice first
  /// and puts the same one back: opening the page must not move it. The answer
  /// is read again only when a token actually went over, because that is what
  /// the tiles would then show.
  Future<void> _handOverTokens() async {
    final entries = _answer?['providers'];
    if (entries is! List) return;
    final pending = <TrackerProviders>[];
    for (final entry in entries) {
      if (entry is! Map) continue;
      if (_signedIn(entry['state'])) continue;
      final service = _serviceOf('${entry['providerType'] ?? ''}');
      if (service != null) pending.add(service);
    }
    if (pending.isEmpty) return;
    final modes = await _listModes();
    // Without the current choice there is nothing to put back, and moving it
    // is worse than a tile that stays as it is.
    if (modes == null) return;
    final signIns = _signIns;
    var handed = false;
    for (final service in pending) {
      if (await _handOverToken(service)) handed = true;
    }
    if (!handed) return;
    // A sign-in made while this ran chose a service by itself; that choice is
    // the person's and it stays.
    if (_signIns == signIns) await _putListModesBack(modes);
    if (mounted) await _load();
  }

  /// The tracker's own names for the settings that hold which service the lists
  /// are read from: the primary one, and the one it falls back to for a type the
  /// primary cannot hold and for manga when the two halves are tracked apart.
  static const _listModeKeys = ['syncMode', 'syncModeSimkl'];

  /// Those settings as they stand, or null when they cannot be read: without
  /// them a hand-over cannot promise to leave the choice alone, so none is
  /// made.
  Future<Map<String, Object?>?> _listModes() async {
    try {
      final settings = await YuriSyncService().settingsList();
      if (!settings.containsKey(_listModeKeys.first)) return null;
      return {
        for (final key in _listModeKeys)
          if (settings.containsKey(key)) key: settings[key],
      };
    } catch (error) {
      debugPrint('[MalsyncListSync] could not read the list mode: $error');
      return null;
    }
  }

  /// Those same settings, put back exactly as they were read, so neither the
  /// anime half nor the manga half moves. No other setting is written.
  Future<void> _putListModesBack(Map<String, Object?> modes) async {
    for (final entry in modes.entries) {
      try {
        await YuriSyncService().setSetting(entry.key, entry.value);
      } catch (error) {
        debugPrint('[MalsyncListSync] could not put ${entry.key} back: $error');
      }
    }
  }

  /// Hands [service]'s stored token to the program, and says whether there was
  /// one to hand over.
  ///
  /// The app's own flows do not all do this: MyAnimeList and AniList push their
  /// token themselves, Kitsu and Simkl only keep it, so a login made here would
  /// never reach the lists. A service with no token, or a row that carries
  /// none, is left alone; a program that refuses the token is only logged, and
  /// its answer still says what the service does.
  Future<bool> _handOverToken(TrackerProviders service) async {
    final provider = service.bridgeProvider;
    if (provider == null) return false;
    // Read through the app's write queue, so a login saved a moment ago is
    // already in the row this sees.
    final preference = await dbWriteQueue.run(
      () => trackRepository.getPreferenceById(service.syncId),
    );
    final oAuth = _oAuthOf(preference?.oAuth);
    final token = oAuth?['access_token'];
    if (token is! String || token.isEmpty) return false;
    final refresh = oAuth?['refresh_token'];
    try {
      await YuriSyncService().setAuthToken(
        provider,
        token,
        refreshToken: refresh is String && refresh.isNotEmpty ? refresh : null,
      );
      return true;
    } catch (error) {
      debugPrint('[MalsyncListSync] $provider token hand-over failed: $error');
      return false;
    }
  }

  /// The OAuth answer an app login stores as text, where its token lives. The
  /// keys are the service's own, so the token is read under its own name.
  static Map<String, dynamic>? _oAuthOf(String? oAuth) {
    if (oAuth == null || oAuth.isEmpty) return null;
    try {
      final decoded = jsonDecode(oAuth);
      return decoded is Map ? decoded.cast<String, dynamic>() : null;
    } catch (error) {
      debugPrint('[MalsyncListSync] unreadable stored login: $error');
      return null;
    }
  }

  /// Their Sync button: a run of exactly the answer on screen. The program
  /// writes only what it handed out and accepts each answer once, so its two
  /// lists go straight back, and the page then asks for a fresh state.
  Future<void> _run() async {
    final answer = _answer;
    if (answer == null || _running) return;
    final list = answer['updates'];
    final missing = answer['missing'];
    if (list is! List || missing is! List) return;
    setState(() {
      _running = true;
      _written = 0;
      _total = _items;
    });
    try {
      final written = await YuriSyncService().listSyncRun(
        list: list,
        missing: missing,
        type: _type,
      );
      if (mounted) setState(() => _written = written);
    } catch (error) {
      debugPrint('[MalsyncListSync] run for $_type failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Could not sync the lists')),
          );
        setState(() => _running = false);
      }
      // The answer is still the one the program holds, so it is left in place
      // and the button can try again.
      return;
    }
    await _load();
  }

  /// Their switch: the other half is a different set of accounts, so the old
  /// answer is dropped instead of being drawn under the new type.
  void _setType(bool manga) {
    if (manga == _manga) return;
    setState(() => _manga = manga);
    unawaited(_load(discard: true));
  }

  /// The service's own flow, unchanged from the tracker rows: a login made
  /// here is a login everywhere the app reads it.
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
      _ => Future<bool?>.value(null),
    };
  }

  /// Runs [service]'s own flow and applies its answer, with the page's own
  /// limit on the wait: a browser that never comes back stops the wait here
  /// instead of leaving the tile saying `Signing in…` for five minutes.
  Future<void> _signIn(TrackerProviders service) async {
    if (_busy.contains(service.syncId)) return;
    final name = trackInfos(service.syncId).$2;
    setState(() {
      _busy.add(service.syncId);
      _signingIn.add(service.syncId);
    });
    final flow = _flowFor(service);
    bool? signedIn;
    try {
      signedIn = await flow.timeout(_signInLimit);
    } on TimeoutException {
      // The flow itself is left running: the browser may still come back, and
      // the login it then makes is applied like any other. The page stops
      // waiting, says the service did not answer, and draws the line the
      // program reports again. The helper closes a previous listener before
      // binding the port, so tapping `Here` again is safe.
      _signInFailed(name);
      unawaited(
        flow.then<void>(
          (late) => _applySignIn(service, late),
          onError: (Object error) {
            debugPrint('[MalsyncListSync] $name late sign-in failed: $error');
          },
        ),
      );
    } catch (error) {
      debugPrint('[MalsyncListSync] $name sign-in failed: $error');
      signedIn = false;
    } finally {
      if (mounted) {
        setState(() {
          _busy.remove(service.syncId);
          _signingIn.remove(service.syncId);
        });
      }
    }
    if (signedIn == false) _signInFailed(name);
    if (signedIn == true) await _applySignIn(service, true);
  }

  /// Applies what a finished flow said.
  ///
  /// A closed browser is not a failure, so a null answer leaves the tile on the
  /// line the program reports. A login is told to the program before the page
  /// reads again, or a Kitsu or Simkl tile would keep its sign-in line: it
  /// shows what that program holds, and those two never tell it. Signing in is
  /// the person choosing this service, so it may move which one the lists are
  /// read from, as MAL-Sync's own page lets it.
  Future<void> _applySignIn(TrackerProviders service, bool? signedIn) async {
    if (!mounted || signedIn != true) return;
    _signIns++;
    await _handOverToken(service);
    if (mounted) await _load();
  }

  /// The one line a refused or unanswered sign-in gets, named for the service
  /// so the tile it belongs to is not a guess.
  void _signInFailed(String name) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Could not sign in to $name')));
  }

  /// Signing out forgets one service, so it asks first, in the same dialog the
  /// tracker rows use.
  void _confirmSignOut(TrackerProviders service) {
    if (_busy.contains(service.syncId)) return;
    showLogOutDialog(
      context,
      serviceName: trackInfos(service.syncId).$2,
      onLogOut: () => unawaited(_signOut(service)),
    );
  }

  /// Forgets [service] everywhere it is signed in: the bridge's sign-in for
  /// it first, then the account this app keeps. A refusal leaves the tile as
  /// it was, which is what the page redraws.
  Future<void> _signOut(TrackerProviders service) async {
    if (_busy.contains(service.syncId)) return;
    final name = trackInfos(service.syncId).$2;
    setState(() => _busy.add(service.syncId));
    try {
      final provider = TrackerProviders.fromSyncId(service.syncId)?.bridgeProvider;
      if (provider != null) await YuriSyncService().authLogout(provider);
      await trackRepository.deletePreference(service.syncId);
    } catch (error) {
      debugPrint('[MalsyncListSync] $name sign-out failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('Could not sign out of $name')),
          );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(service.syncId));
    }
    if (mounted) await _load();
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
      // No app bar here, so the column carries the inset itself.
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _contentWidth),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                MalSyncStyle.spacerHalf,
                MalSyncStyle.spacerHalf,
                MalSyncStyle.spacerHalf,
                MalSyncStyle.spacer,
              ),
              children: [
                _topBar(context),
                const SizedBox(height: MalSyncStyle.spacerHalf),
                _titleRow(context),
                const SizedBox(height: MalSyncStyle.spacerHalf),
                _backgroundSyncRow(context),
                const SizedBox(height: MalSyncStyle.spacer),
                _moreInfoCard(context),
                const SizedBox(height: MalSyncStyle.spacer),
                _providerCard(context),
                const SizedBox(height: MalSyncStyle.spacer),
                ListSyncCards(
                  items: _items,
                  updates: _updates(),
                  loading: _loading,
                  running: _running,
                  done: _written,
                  total: _total,
                  onSync: () => unawaited(_run()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The popup's top bar without its back arrow, which the row below carries
  /// with the title: the bookmark, the search field, the gear and the close.
  Widget _topBar(BuildContext context) {
    final color = MalSyncStyle.text(context);
    return Row(
      children: [
        IconButton(
          tooltip: 'Tracked titles',
          icon: Icon(Icons.bookmarks, size: 22, color: color),
          onPressed: () => context.go('/malsync'),
        ),
        Expanded(child: _searchField(context)),
        IconButton(
          tooltip: 'Settings',
          icon: Icon(Icons.settings, size: 22, color: color),
          // Their gear opens the settings page, which is the page this one is
          // opened from.
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        IconButton(
          tooltip: 'Close',
          icon: Icon(Icons.close, size: 22, color: color),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
    );
  }

  Widget _titleRow(BuildContext context) {
    return Row(
      children: [
        IconButton(
          tooltip: 'Back',
          icon: Icon(Icons.arrow_back, color: MalSyncStyle.text(context)),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        Text(
          'List Sync',
          style: TextStyle(
            color: MalSyncStyle.text(context),
            fontSize: MalSyncStyle.largeText,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  /// Their background sync row. Nothing schedules a sync here yet, so the
  /// switch has no value to read or write and stays off, disabled, while the
  /// row and its label remain.
  Widget _backgroundSyncRow(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Sync daily in the background',
                style: TextStyle(
                  color: MalSyncStyle.text(context),
                  fontSize: MalSyncStyle.baseFontSize,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Not in this app yet',
                style: TextStyle(
                  color: MalSyncStyle.lightText(context),
                  fontSize: MalSyncStyle.tinyText,
                ),
              ),
            ],
          ),
        ),
        const Switch(value: false, onChanged: null),
      ],
    );
  }

  /// Their card: a 10px corner over the grey fill, holding the link to the
  /// documentation in their link colour.
  Widget _moreInfoCard(BuildContext context) {
    return Material(
      color: MalSyncStyle.backdrop(context),
      borderRadius: BorderRadius.circular(MalSyncStyle.controlRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => launchUrl(Uri.parse(_docsUrl)),
        child: Padding(
          padding: const EdgeInsets.all(MalSyncStyle.spacerHalf),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'More Info',
              style: TextStyle(
                color: MalSyncStyle.secondaryText(context),
                fontSize: MalSyncStyle.baseFontSize,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Their one grey card over the switch and the tiles: the switch alone
  /// changes what the cards below it say, so it stays with them.
  Widget _providerCard(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(MalSyncStyle.spacerHalf),
      decoration: BoxDecoration(
        color: MalSyncStyle.backdrop(context),
        borderRadius: BorderRadius.circular(MalSyncStyle.controlRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _typeSwitch(context),
          const SizedBox(height: MalSyncStyle.spacerHalf),
          MalSyncProviderGrid(providers: _providers(), master: _master),
        ],
      ),
    );
  }

  /// Their `FormSwitch` over its two options: a pill track, the chosen half
  /// filled with their primary colour.
  ///
  /// The track has no height of its own, as their own switch has none: it
  /// grows to the taller of the two labels, so no word can leave the pill
  /// whatever size the text is drawn at.
  Widget _typeSwitch(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: MalSyncStyle.foreground(context),
        border: Border.all(
          color: MalSyncStyle.backdrop(context),
          width: MalSyncStyle.controlBorderWidth,
        ),
        borderRadius: BorderRadius.circular(MalSyncStyle.pillRadius),
      ),
      // Their `align-items: stretch`: both halves are as tall as the track,
      // which the intrinsic height makes the taller of the two labels.
      child: IntrinsicHeight(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _typeOption(context, 'Anime', !_manga, () => _setType(false)),
            _typeOption(context, 'Manga', _manga, () => _setType(true)),
          ],
        ),
      ),
    );
  }

  /// One half of the switch: their `.label`, with its 5px by 10px padding, and
  /// the pill radius on the fill so a chosen half is a pill of its own.
  Widget _typeOption(
    BuildContext context,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? MalSyncStyle.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(MalSyncStyle.pillRadius),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : MalSyncStyle.text(context),
            fontSize: MalSyncStyle.baseFontSize,
          ),
        ),
      ),
    );
  }

  /// Their `FormText` `type="search"`: the magnifier, then the query.
  ///
  /// shortcut: the field only holds what is typed. The tiles and the updates
  /// below are the program's answer, which this page shows whole, so no list
  /// here reads the query yet.
  Widget _searchField(BuildContext context) {
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: MalSyncStyle.foreground(context),
        border: Border.all(
          color: MalSyncStyle.backdrop(context),
          width: MalSyncStyle.controlBorderWidth,
        ),
        borderRadius: BorderRadius.circular(MalSyncStyle.controlRadius),
      ),
      child: Row(
        children: [
          Icon(
            Icons.search,
            size: 20,
            color: MalSyncStyle.lightText(context),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              style: TextStyle(
                color: MalSyncStyle.text(context),
                fontSize: MalSyncStyle.baseFontSize,
              ),
              decoration: InputDecoration(
                border: InputBorder.none,
                isCollapsed: true,
                hintText: 'Search',
                hintStyle: TextStyle(
                  color: MalSyncStyle.lightText(context),
                  fontSize: MalSyncStyle.baseFontSize,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
