import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yuri_reader/models/list_sync_update.dart';
import 'package:yuri_reader/modules/malsync/malsync_list_sync_cards.dart';
import 'package:yuri_reader/modules/malsync/malsync_provider_tile.dart';
import 'package:yuri_reader/modules/malsync/malsync_sign_in_webview.dart';
import 'package:yuri_reader/modules/malsync/malsync_style.dart';
import 'package:yuri_reader/modules/more/widgets/dialog_actions.dart';
import 'package:yuri_reader/services/browser_callback.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';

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
/// A sign-in is the same division: the program decides what the browser is sent
/// to and what its answer must carry, the app opens that address and waits on
/// the port it named, and the program then takes the address, keeps the sign-in
/// and says who it is. No address, secret or stored login is read here.
///
/// The top bar is the popup's `nav-bar.vue`: the bookmark, the search field,
/// the gear and the close glyph. The app's own navigation is kept - the close,
/// the gear and the back arrow leave the page.
class MalSyncListSyncScreen extends StatefulWidget {
  const MalSyncListSyncScreen({super.key});

  @override
  State<MalSyncListSyncScreen> createState() => _MalSyncListSyncScreenState();
}

class _MalSyncListSyncScreenState extends State<MalSyncListSyncScreen> {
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
  final Set<String> _busy = {};

  /// The services whose sign-in is running, which is what a tile shows as
  /// `Signing in…` in place of its state line. Only the sign-in goes in here:
  /// a sign-out changes nothing a tile has to say while it runs.
  final Set<String> _signingIn = {};

  /// What the program answered about a sign-in it cannot make for a service,
  /// drawn in place of that tile's own state line until the page reads the
  /// services again. It is the program's sentence, not this page's.
  final Map<String, String> _notices = {};

  /// The services the program has a sign-in for, by the name a tile spells.
  /// The rest of their page's seven are read but never signed in to from here,
  /// so their tiles stay plain.
  static const _signInServices = {'MAL', 'ANILIST', 'KITSU', 'SIMKL'};

  /// How long a sign-in may stay unanswered before the page stops waiting.
  ///
  /// The wait is on a browser and on a local port the program named, which
  /// that program's own helper allows five minutes for, so a window closed
  /// straight after the tap would leave the page waiting with nothing to show.
  /// The page therefore puts its own shorter limit on the same wait, the same
  /// for every service it can sign in to.
  static const _signInLimit = Duration(seconds: 90);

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
        // A fresh answer is the program's word again, so a line it said about
        // a sign-in is not kept over the state it now reports.
        _notices.clear();
      });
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
    final name = '${entry['providerType'] ?? ''}';
    final canSignIn = _signInServices.contains(name.toUpperCase());
    return MalSyncProvider(
      name: name,
      state: '${entry['state'] ?? ''}',
      count: (entry['count'] as num?)?.toInt(),
      signingIn: _signingIn.contains(name),
      notice: _notices[name],
      // Only the four services the program has a sign-in for carry both words,
      // and a tile that has neither stays plain.
      onSignIn: canSignIn ? () => unawaited(_signIn(name)) : null,
      onSignOut: canSignIn ? () => _confirmSignOut(name) : null,
    );
  }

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

  /// The program's own name for a service: its tiles spell them in capitals,
  /// and every call to it names them in lower case.
  static String _bridgeName(String name) => name.toLowerCase();

  /// The service named the way a sentence names it, out of the name its tile
  /// carries: `MAL` is MyAnimeList, `ANILIST` is AniList.
  static String _label(String name) => MalSyncStyle.serviceName(name);

  /// One line out of an answer, or null when it carries none.
  static String? _line(Object? value) {
    final text = '${value ?? ''}'.trim();
    return text.isEmpty ? null : text;
  }

  /// A tile's `Here`: the whole sign-in, in the order the program hands out.
  ///
  /// The program decides what the browser is sent to, the port its answer comes
  /// back on and the one-time value that answer must carry. The app opens that
  /// address in the browser it is set to, waits on that port, and hands the
  /// address back; the program reads and keeps the sign-in. A service the
  /// program cannot sign in to answers with the sentence its tile shows in
  /// place of a state line.
  ///
  /// A browser that never comes back stops the wait at the page's own limit
  /// instead of leaving the tile saying `Signing in…` until the program's
  /// helper times out minutes later.
  Future<void> _signIn(String name) async {
    if (_busy.contains(name)) return;
    setState(() {
      _busy.add(name);
      _signingIn.add(name);
      _notices.remove(name);
    });
    try {
      await _signInThroughBridge(name).timeout(_signInLimit);
    } on TimeoutException {
      // The browser may still come back, but its port was released with the
      // wait, so tapping `Here` again starts a fresh one.
      _signInFailed(_label(name));
    } catch (error) {
      debugPrint('[MalsyncListSync] $name sign-in failed: $error');
      _signInFailed(_label(name));
    } finally {
      if (mounted) {
        setState(() {
          _busy.remove(name);
          _signingIn.remove(name);
        });
      }
    }
  }

  /// The three steps the program and the browser take, in order: what to open,
  /// the answer it comes back on, and who is signed in now.
  Future<void> _signInThroughBridge(String name) async {
    final provider = _bridgeName(name);
    final begin = await YuriSyncService().authBegin(provider);

    // A service the program cannot sign in to: its sentence is the tile's.
    final refusal = _line(begin['error']);
    if (refusal != null) {
      _notice(name, refusal);
      return;
    }

    final url = _line(begin['url']);
    final state = _line(begin['state']);
    final redirectUri = _line(begin['redirectUri']);
    final String? callback;
    if (redirectUri != null) {
      if (url == null || state == null) {
        _notice(name, '${_label(name)} cannot sign in here.');
        return;
      }
      if (!mounted) return;
      callback = await MalSyncSignInWebView.open(
        context,
        url: url,
        redirectUri: redirectUri,
        limit: _signInLimit,
        title: 'Sign in to ${_label(name)}',
      );
    } else {
      final port = (begin['port'] as num?)?.toInt();
      if (url == null || port == null || state == null) {
        _notice(name, '${_label(name)} cannot sign in here.');
        return;
      }
      callback = await BrowserCallback.wait(
        url: url,
        port: port,
        limit: _signInLimit,
      );
    }
    if (callback == null) {
      _signInFailed(_label(name));
      return;
    }

    final answer = await YuriSyncService().authComplete(
      provider: provider,
      callbackUrl: callback,
      state: state,
    );
    // The program's own line says why it would not go through; it is shown as
    // it came rather than replaced with one of this page's.
    final failure = _line(answer['error']);
    if (failure != null) _signInFailed(_label(name), failure);
    if (mounted) await _load();
  }

  /// Puts the program's own sentence on [name]'s tile, where its state line
  /// would be, until the page reads the services again.
  void _notice(String name, String line) {
    if (!mounted) return;
    setState(() => _notices[name] = line);
  }

  /// The one line a refused or unanswered sign-in gets, named for the service
  /// so the tile it belongs to is not a guess. [reason] is the program's own
  /// sentence when it gave one.
  void _signInFailed(String label, [String? reason]) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(reason ?? 'Could not sign in to $label')),
      );
  }

  /// Signing out forgets one service, so it asks first, in the same dialog the
  /// tracker rows use.
  void _confirmSignOut(String name) {
    if (_busy.contains(name)) return;
    showLogOutDialog(
      context,
      serviceName: _label(name),
      onLogOut: () => unawaited(_signOut(name)),
    );
  }

  /// Forgets [name]'s sign-in: the program's own sign-out for that service,
  /// which clears that login and nothing else. A refusal leaves the tile as it
  /// was, which is what the page then reads again.
  Future<void> _signOut(String name) async {
    if (_busy.contains(name)) return;
    setState(() => _busy.add(name));
    try {
      await YuriSyncService().authLogout(_bridgeName(name));
    } catch (error) {
      debugPrint('[MalsyncListSync] $name sign-out failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('Could not sign out of ${_label(name)}')),
          );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(name));
    }
    if (mounted) await _load();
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
