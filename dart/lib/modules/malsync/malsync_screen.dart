import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mangayomi_core/models/manga.dart';
import 'package:yuri_reader/modules/library/status_filter/mal_sync_refresh_prefs.dart';
import 'package:yuri_reader/modules/malsync/mal_sync_list_cache.dart';
import 'package:yuri_reader/modules/malsync/malsync_entry_screen.dart';
import 'package:yuri_reader/modules/malsync/malsync_list_sync_screen.dart';
import 'package:yuri_reader/modules/malsync/malsync_refresh_tooltip.dart';
import 'package:yuri_reader/modules/malsync/malsync_settings_screen.dart';
import 'package:yuri_reader/modules/malsync/malsync_style.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';
import 'package:yuri_reader/utils/cached_network.dart';

/// The list MAL-Sync keeps: everything being tracked, and the state each entry
/// is in.
///
/// The arrangement is MAL-Sync's own list page (`bookmarks.vue` of its app):
/// the search field and the settings gear in the header, then a control row of
/// the anime/manga switch, the refresh button, the sort control and the
/// grid/list switch, then the state chips, then the covers. Everything it
/// shows comes from the bridge's `entry.list` - the same list, states and
/// progress its app shows.
class MalSyncScreen extends StatefulWidget {
  const MalSyncScreen({super.key});

  @override
  State<MalSyncScreen> createState() => _MalSyncScreenState();
}

class _MalSyncScreenState extends State<MalSyncScreen>
    with SingleTickerProviderStateMixin {
  bool _isManga = false;
  int _state = 7;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _entries = const [];
  String _query = '';
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  late final AnimationController _refreshController;
  int _loadGeneration = 0;
  bool _autoRefreshOff = false;
  MalSyncSignInState? _signIn;
  bool _checkingSignIn = false;

  /// Which service the list is read from, as the bridge has it. Shown next to
  /// the title, because "no login" and "a different account" look identical
  /// otherwise.
  String _service = '';

  /// Their `bookMarksList` setting: which of their card formats to draw. This
  /// is the grid/list switch.
  _ListFormat _format = _ListFormat.cards;

  /// Their `sort` dropdown. The bridge does not take a sort, so this orders
  /// the page the engine returned and nothing more.
  _SortOrder _sort = _SortOrder.engine;
  bool _ascending = false;

  @override
  void initState() {
    super.initState();
    _refreshController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _load();
    _loadService();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    _refreshController.dispose();
    super.dispose();
  }

  Future<void> _checkSignIn() async {
    if (_checkingSignIn) return;
    _checkingSignIn = true;
    try {
      final state = await checkMalSyncSignIn();
      if (!mounted || state == _signIn) return;
      setState(() => _signIn = state);
    } finally {
      _checkingSignIn = false;
    }
  }

  Future<void> _load({bool manual = false}) async {
    unawaited(_loadService());
    unawaited(_checkSignIn());
    final isManga = _isManga;
    final type = isManga ? 'manga' : 'anime';
    final mediaType = isManga ? ItemType.manga : ItemType.anime;
    final status = _state;
    final cached = MalSyncListCacheStore.instance.cached(type, status);
    if (!manual && !malSyncRefreshOnStartEnabled()) {
      _loadGeneration++;
      _refreshController
        ..stop()
        ..reset();
      if (!mounted) return;
      setState(() {
        _entries = cached ?? const [];
        _autoRefreshOff = cached == null;
        _loading = false;
        _error = null;
      });
      return;
    }
    final generation = ++_loadGeneration;
    setState(() {
      _autoRefreshOff = false;
      _loading = true;
      _error = null;
      _entries = cached ?? const [];
    });
    if (!_refreshController.isAnimating) _refreshController.repeat();
    try {
      // One call per state, as their own list page makes: the state filter is
      // the engine's, not a rule of ours.
      final entries = await YuriSyncService().entryList(
        type: type,
        status: status,
      );
      unawaited(MalSyncRefreshPrefsStore.instance.recordAll([mediaType]));
      unawaited(MalSyncListCacheStore.instance.save(type, status, entries));
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      final hasCache = cached != null;
      setState(() {
        _loading = false;
        _error = hasCache ? null : e.toString();
        if (hasCache) _entries = cached;
      });
      if (hasCache && manual) {
        final detail = e.toString().replaceFirst(RegExp(r'^Exception: '), '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not refresh: $detail')),
        );
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        _refreshController
          ..stop()
          ..reset();
      }
    }
  }

  String _refreshTooltipText(ItemType itemType) {
    switch (_signIn) {
      case MalSyncSignInState.notSignedIn:
        return 'MAL-Sync not signed in';
      case MalSyncSignInState.unavailable:
        return 'MAL-Sync unavailable';
      case MalSyncSignInState.signedIn:
      case null:
        final last =
            MalSyncRefreshPrefsStore.instance.lastRefreshed.value[itemType];
        if (last == null) return 'Never refreshed';
        return 'Last refreshed '
            '${malSyncRefreshAgeLabel(DateTime.now().difference(last))}';
    }
  }

  /// Which service the bridge is reading from, so the screen can say it. A
  /// failure here is not shown: the list's own state covers it.
  Future<void> _loadService() async {
    try {
      final settings = await YuriSyncService().settingsList();
      if (!mounted) return;
      setState(() => _service = '${settings['syncMode'] ?? ''}');
    } catch (error) {
      debugPrint('[MalsyncScreen] could not read the sync service: $error');
    }
  }

  /// Their list is searched client side too, so the search box does not
  /// re-fetch the list on every keystroke.
  List<Map<String, dynamic>> get _visible {
    final query = _query.trim().toLowerCase();
    final entries = query.isEmpty
        ? List<Map<String, dynamic>>.of(_entries)
        : _entries
              .where(
                (entry) => '${entry['title'] ?? ''}'.toLowerCase().contains(
                  query,
                ),
              )
              .toList();
    if (_sort == _SortOrder.engine) return entries;
    entries.sort((a, b) {
      final order = switch (_sort) {
        _SortOrder.alpha => '${a['title'] ?? ''}'.toLowerCase().compareTo(
          '${b['title'] ?? ''}'.toLowerCase(),
        ),
        _SortOrder.score => _scoreOf(a).compareTo(_scoreOf(b)),
        _SortOrder.engine => 0,
      };
      return _ascending ? order : -order;
    });
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final textColor = MalSyncStyle.text(context);
    return Scaffold(
      backgroundColor: MalSyncStyle.background(context),
      appBar: AppBar(
        backgroundColor: MalSyncStyle.background(context),
        foregroundColor: textColor,
        elevation: 0,
        title: Row(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('MAL-Sync'),
                if (_service.isNotEmpty)
                  Text(
                    MalSyncStyle.serviceName(_service),
                    style: TextStyle(
                      color: MalSyncStyle.lightText(context),
                      fontSize: MalSyncStyle.smallText,
                    ),
                  ),
              ],
            ),
            const SizedBox(width: MalSyncStyle.spacer),
            Expanded(child: _searchField(context)),
            const SizedBox(width: MalSyncStyle.spacerHalf),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const MalSyncSettingsScreen()),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              MalSyncStyle.spacerHalf,
              MalSyncStyle.spacerHalf,
              MalSyncStyle.spacerHalf,
              MalSyncStyle.spacerHalf,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    MalSyncTypeSwitch(
                      isManga: _isManga,
                      onChanged: (isManga) {
                        setState(() => _isManga = isManga);
                        _load();
                      },
                    ),
                    const SizedBox(width: MalSyncStyle.spacerHalf),
                    ValueListenableBuilder<Map<ItemType, DateTime>>(
                      valueListenable:
                          MalSyncRefreshPrefsStore.instance.lastRefreshed,
                      builder: (context, lastRefreshed, _) {
                        final itemType = _isManga
                            ? ItemType.manga
                            : ItemType.anime;
                        final last = lastRefreshed[itemType];
                        final stale =
                            last == null ||
                            DateTime.now().difference(last) >
                                const Duration(days: 3);
                        final warn =
                            _signIn == MalSyncSignInState.signedIn && stale;
                        return MalSyncRefreshTooltip(
                          messageBuilder: () =>
                              _refreshTooltipText(itemType),
                          child: _pill(
                            context,
                            onTap: _loading
                                ? null
                                : () {
                                    unawaited(_load(manual: true));
                                  },
                            child: Opacity(
                              opacity: _loading ? 0.5 : 1,
                              child: RotationTransition(
                                turns: _refreshController,
                                child: Icon(
                                  Icons.refresh,
                                  size: 20,
                                  color: warn ? Colors.amber : textColor,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    const Spacer(),
                    _sortControl(context),
                    const SizedBox(width: MalSyncStyle.spacerHalf),
                    _formatControl(context),
                  ],
                ),
                const SizedBox(height: MalSyncStyle.spacerHalf),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    for (final state in MalSyncStyle.listStates)
                      _stateChip(context, state),
                  ],
                ),
              ],
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  /// Their `FormText` `type="search"`: a 32px field with the magnifier on the
  /// left, a clear glyph once it holds text, and a primary outline while it
  /// has the focus.
  Widget _searchField(BuildContext context) {
    return Focus(
      onFocusChange: (_) => setState(() {}),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: MalSyncStyle.foreground(context),
          border: Border.all(
            color: _searchFocus.hasFocus
                ? MalSyncStyle.primary
                : MalSyncStyle.backdrop(context),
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
                controller: _searchController,
                focusNode: _searchFocus,
                style: TextStyle(
                  color: MalSyncStyle.text(context),
                  fontSize: MalSyncStyle.baseFontSize,
                ),
                onChanged: (value) => setState(() => _query = value),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isCollapsed: true,
                ),
              ),
            ),
            if (_query.isNotEmpty)
              GestureDetector(
                onTap: () {
                  setState(() => _query = '');
                  _searchController.clear();
                },
                child: Icon(
                  Icons.close,
                  size: 20,
                  color: MalSyncStyle.lightText(context),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Their pill buttons: 15px radius, a 2px outline over the surface colour,
  /// and 5px by 10px of room around the label.
  ///
  /// The pill has no height of its own, so a taller label (a larger text size
  /// than the page was drawn for) makes the pill taller instead of leaving the
  /// pill.
  Widget _pill(
    BuildContext context, {
    required Widget child,
    VoidCallback? onTap,
  }) {
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: MalSyncStyle.control(
        context,
        radius: MalSyncStyle.pillRadius,
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [child]),
    );
    return onTap == null ? pill : GestureDetector(onTap: onTap, child: pill);
  }

  /// Their state picker, which is the state dropdown of their list page drawn
  /// as one chip per state, `All` first.
  Widget _stateChip(BuildContext context, int state) {
    final selected = state == _state;
    return GestureDetector(
      onTap: () {
        if (state == _state) return;
        setState(() => _state = state);
        _load();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? MalSyncStyle.primary
              : MalSyncStyle.foreground(context),
          border: Border.all(
            color: selected
                ? MalSyncStyle.primary
                : MalSyncStyle.backdrop(context),
            width: MalSyncStyle.controlBorderWidth,
          ),
          borderRadius: BorderRadius.circular(MalSyncStyle.pillRadius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MalSyncStateDot(state: state),
            Text(
              MalSyncStyle.stateName(state, isManga: _isManga),
              style: TextStyle(
                color: selected ? Colors.white : MalSyncStyle.text(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Their sort select: the sort's icon, and the direction arrow in front of
  /// it once a sort that can be reversed is picked.
  Widget _sortControl(BuildContext context) {
    final textColor = MalSyncStyle.text(context);
    return PopupMenuButton<_SortOrder>(
      tooltip: _sort.label,
      color: MalSyncStyle.foreground(context),
      onSelected: (sort) => setState(() {
        _sort = sort;
        // Their default direction: title A to Z, score best first.
        _ascending = sort != _SortOrder.score;
      }),
      itemBuilder: (context) => [
        for (final sort in _SortOrder.values)
          PopupMenuItem(
            value: sort,
            child: Row(
              children: [
                Icon(sort.icon, size: 18, color: textColor),
                const SizedBox(width: 10),
                Text(sort.label, style: TextStyle(color: textColor)),
              ],
            ),
          ),
      ],
      child: _pill(
        context,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_sort != _SortOrder.engine) ...[
              GestureDetector(
                onTap: () => setState(() => _ascending = !_ascending),
                child: Icon(
                  _ascending ? Icons.arrow_upward : Icons.arrow_downward,
                  size: 18,
                  color: textColor,
                ),
              ),
              const SizedBox(width: 5),
            ],
            Icon(_sort.icon, size: 20, color: textColor),
          ],
        ),
      ),
    );
  }

  /// Their list-format select: the icon of the format being drawn, opening
  /// the list of formats.
  Widget _formatControl(BuildContext context) {
    final textColor = MalSyncStyle.text(context);
    return PopupMenuButton<_ListFormat>(
      tooltip: _format.label,
      color: MalSyncStyle.foreground(context),
      onSelected: (format) => setState(() => _format = format),
      itemBuilder: (context) => [
        for (final format in _ListFormat.values)
          PopupMenuItem(
            value: format,
            child: Row(
              children: [
                Icon(format.icon, size: 18, color: textColor),
                const SizedBox(width: 10),
                Text(format.label, style: TextStyle(color: textColor)),
              ],
            ),
          ),
      ],
      child: _pill(
        context,
        child: Icon(_format.icon, size: 20, color: textColor),
      ),
    );
  }

  Widget _buildBody() {
    if (_autoRefreshOff) {
      return const _MalSyncMessage(
        icon: Icons.sync_disabled,
        title: 'Auto refresh is off',
        detail: 'Tap the refresh button to load the tracked list.',
      );
    }
    if (_error != null) {
      final detail = _error!.replaceFirst(RegExp(r'^Exception: '), '');
      // The bridge's one common failure here is having no login at all, and
      // that is fixed on the list sync page, so send the user there rather
      // than leaving them with a message and a retry.
      final detailText = detail.toLowerCase();
      final needsLogin =
          detailText.contains('not logged in') ||
          detailText.contains('not authenticated') ||
          detailText.contains('user_token_failed') ||
          detailText.contains('no token') ||
          detailText.contains('unauthorized');
      final service = MalSyncStyle.serviceName(_service);
      return _MalSyncMessage(
        icon: needsLogin ? Icons.link_off : Icons.cloud_off,
        title: needsLogin
            ? (service.isEmpty ? 'Not signed in' : 'Not signed in to $service')
            : 'Could not load the list',
        detail: needsLogin
            ? 'Sign in${service.isEmpty ? '' : ' to $service'} in List Sync, '
                  'and the tracked list fills up.'
            : detail,
        action: ('Try again', () => _load(manual: true)),
        secondAction: needsLogin
            ? ('Open List Sync', () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const MalSyncListSyncScreen(),
                  ),
                );
                if (mounted) await _load();
              })
            : null,
      );
    }
    final entries = _visible;
    if (entries.isEmpty) {
      if (_loading) {
        return const Center(child: CircularProgressIndicator());
      }
      return _MalSyncMessage(
        icon: Icons.bookmark_border,
        title: _query.isNotEmpty
            ? 'No title matches "$_query"'
            : _state == 7
            ? 'Nothing in your list'
            : 'Nothing in ${MalSyncStyle.stateName(_state, isManga: _isManga)}',
      );
    }
    // Their grid keeps drawing what it has, dimmed, while the next list loads.
    return Opacity(
      opacity: _loading ? 0.4 : 1,
      child: _format == _ListFormat.list
          ? _buildRows(entries)
          : _buildCards(entries),
    );
  }

  Widget _buildCards(List<Map<String, dynamic>> entries) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(
        MalSyncStyle.spacerHalf,
        0,
        MalSyncStyle.spacerHalf,
        MalSyncStyle.spacer,
      ),
      // Their grid is `repeat(auto-fill, minmax(350px, 1fr))` with a fixed
      // 240px card height.
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 380,
        mainAxisSpacing: MalSyncStyle.spacer,
        crossAxisSpacing: MalSyncStyle.spacer,
        mainAxisExtent: 240,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        return MalSyncEntryCard(
          entry: entry,
          isManga: _isManga,
          onTap: () => _open(entry),
        );
      },
    );
  }

  Widget _buildRows(List<Map<String, dynamic>> entries) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(
        MalSyncStyle.spacerHalf,
        0,
        MalSyncStyle.spacerHalf,
        MalSyncStyle.spacer,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        return MalSyncListRow(
          entry: entry,
          isManga: _isManga,
          onTap: () => _open(entry),
        );
      },
    );
  }

  /// Their cards open the entry's own page, so progress and state can be
  /// changed there; the list is read again when it closes.
  Future<void> _open(Map<String, dynamic> entry) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MalSyncEntryScreen(entry: entry, isManga: _isManga),
      ),
    );
    if (mounted && malSyncRefreshOnStartEnabled()) _load();
  }
}

/// Their `MediaTotalEpisode`: the count, or `?` when the provider does not
/// know it.
String _totalText(Object? total) {
  final value = (total as num?)?.toInt() ?? 0;
  return value > 0 ? '$value' : '?';
}

/// An entry's score, as the engine reports it.
int _scoreOf(Map<String, dynamic> entry) =>
    (entry['score'] as num?)?.toInt() ?? 0;

/// Their `bookMarksList` setting: the four formats their list page switches
/// between. The two this screen draws.
enum _ListFormat {
  cards('Cards', Icons.view_agenda),
  list('List', Icons.view_list);

  const _ListFormat(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Their sort select. `Default` is the order the engine returned; the rest
/// order that page.
enum _SortOrder {
  engine('Default', Icons.filter_list),
  alpha('Alphabetic', Icons.sort_by_alpha),
  score('Score', Icons.score);

  const _SortOrder(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Their `FormSwitch`: the two states, one pill each, the picked one filled.
class MalSyncTypeSwitch extends StatelessWidget {
  const MalSyncTypeSwitch({
    super.key,
    required this.isManga,
    required this.onChanged,
  });

  final bool isManga;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    // Their `FormSwitch`: a 2px outlined pill whose picked side is filled.
    return Container(
      decoration: BoxDecoration(
        color: MalSyncStyle.foreground(context),
        border: Border.all(
          color: MalSyncStyle.backdrop(context),
          width: MalSyncStyle.controlBorderWidth,
        ),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _pill(context, label: 'Anime', selected: !isManga, value: false),
          _pill(context, label: 'Manga', selected: isManga, value: true),
        ],
      ),
    );
  }

  Widget _pill(
    BuildContext context, {
    required String label,
    required bool selected,
    required bool value,
  }) {
    return GestureDetector(
      onTap: () => onChanged(value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? MalSyncStyle.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : MalSyncStyle.text(context),
          ),
        ),
      ),
    );
  }
}

/// Their state dropdown: a pill carrying the state's dot and its name. It has
/// no fixed height, so a taller name makes it taller rather than leaving it.
class MalSyncStateDropdown extends StatelessWidget {
  const MalSyncStateDropdown({
    super.key,
    required this.state,
    required this.isManga,
    required this.onChanged,
  });

  final int state;
  final bool isManga;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      onSelected: onChanged,
      color: MalSyncStyle.foreground(context),
      itemBuilder: (context) => [
        for (final value in MalSyncStyle.listStates)
          PopupMenuItem(
            value: value,
            child: Row(
              children: [
                MalSyncStateDot(state: value),
                const SizedBox(width: 10),
                Text(MalSyncStyle.stateName(value, isManga: isManga)),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: MalSyncStyle.control(
          context,
          radius: MalSyncStyle.pillRadius,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MalSyncStateDot(state: state),
            Text(
              MalSyncStyle.stateName(state, isManga: isManga),
              style: TextStyle(color: MalSyncStyle.text(context)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The coloured dot their app puts before every state name: 16px across, half
/// an em before the text it marks, and an outline rather than a fill when the
/// entry has no state.
class MalSyncStateDot extends StatelessWidget {
  const MalSyncStateDot({super.key, required this.state});

  final int state;

  @override
  Widget build(BuildContext context) {
    final isNone = state == 0;
    return Container(
      width: MalSyncStyle.dotSize,
      height: MalSyncStyle.dotSize,
      margin: const EdgeInsets.only(right: 8),
      decoration: BoxDecoration(
        color: isNone ? Colors.transparent : MalSyncStyle.stateColor(state),
        border: isNone
            ? Border.all(color: MalSyncStyle.text(context), width: 1)
            : null,
        shape: BoxShape.circle,
      ),
    );
  }
}

/// One cover, as their "Cards" format draws it: the cover fills a 240px card,
/// a dark gradient carries the text, the score sits top right, and the episode
/// or chapter count and the title sit at the bottom with the state dot.
class MalSyncEntryCard extends StatelessWidget {
  const MalSyncEntryCard({
    super.key,
    required this.entry,
    required this.isManga,
    this.onTap,
  });

  final Map<String, dynamic> entry;
  final bool isManga;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final image = '${entry['image'] ?? ''}';
    final entryIsManga = '${entry['type']}' == 'manga' || isManga;
    final state = entry['status'] is int ? entry['status'] as int : 0;
    final score = _scoreOf(entry);

    return ClipRRect(
      borderRadius: BorderRadius.circular(11),
      child: Material(
        color: MalSyncStyle.foreground(context),
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (image.isNotEmpty)
                Image(
                  image: coverProvider(image),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              // Their card darkens towards the bottom so the text can be read
              // over any cover.
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0xD9242424)],
                    stops: [0.3, 1],
                  ),
                ),
              ),
              if (score > 0)
                Positioned(
                  top: 10,
                  right: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: MalSyncStyle.darkBackground(context),
                      borderRadius: BorderRadius.circular(MalSyncStyle.pillRadius),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star, size: 14, color: Colors.white),
                        const SizedBox(width: 4),
                        Text(
                          '$score',
                          style: const TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              Positioned(
                left: 10,
                right: 10,
                bottom: 10,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${entryIsManga ? 'Chapter:' : 'Episode:'}  '
                      '${entry['progress'] ?? 0}/${_totalText(entry['total'])}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: MalSyncStyle.smallText,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        MalSyncStateDot(state: state),
                        Expanded(
                          child: Text(
                            '${entry['title'] ?? ''}',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: MalSyncStyle.largeText,
                              fontWeight: FontWeight.w500,
                              height: 1.25,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One entry as their "List" format draws it: the cover on the left, the title
/// and its bar, the count in its own column, and the score at the end.
class MalSyncListRow extends StatelessWidget {
  const MalSyncListRow({
    super.key,
    required this.entry,
    required this.isManga,
    this.onTap,
  });

  final Map<String, dynamic> entry;
  final bool isManga;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final image = '${entry['image'] ?? ''}';
    final progress = (entry['progress'] as num?)?.toInt() ?? 0;
    final total = (entry['total'] as num?)?.toInt() ?? 0;
    final score = _scoreOf(entry);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 5, 10, 5),
        child: SizedBox(
          height: 140,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(
                  MalSyncStyle.controlRadius,
                ),
                child: SizedBox(
                  width: 90,
                  child: image.isEmpty
                      ? const SizedBox.shrink()
                      : Image(
                          image: coverProvider(image),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    Text(
                      '${entry['title'] ?? ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: MalSyncStyle.text(context),
                        fontSize: MalSyncStyle.listTitleSize,
                      ),
                    ),
                    _bar(context, progress, total),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 80,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '$progress',
                      style: TextStyle(
                        color: MalSyncStyle.lightText(context),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '/${_totalText(entry['total'])}',
                      style: TextStyle(color: MalSyncStyle.lightText(context)),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 50,
                child: score > 0
                    ? Text(
                        '$score',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: MalSyncStyle.lightText(context),
                        ),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Their `MediaBar`: a 5px track filled in the progress colour up to what is
  /// watched or read.
  Widget _bar(BuildContext context, int progress, int total) {
    final ratio = total > 0 ? (progress / total).clamp(0.0, 1.0) : 0.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: SizedBox(
        height: 5,
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(
                color: total > 0
                    ? MalSyncStyle.backdrop(context)
                    : Colors.transparent,
              ),
            ),
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: ratio,
                  heightFactor: 1,
                  child: ColoredBox(color: MalSyncStyle.stateColor(2)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Their empty and error sections, which are a centred icon and a line.
class _MalSyncMessage extends StatelessWidget {
  const _MalSyncMessage({
    required this.icon,
    required this.title,
    this.detail,
    this.action,
    this.secondAction,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final (String, Future<void> Function())? action;
  final (String, Future<void> Function())? secondAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(MalSyncStyle.spacer),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: MalSyncStyle.lightText(context)),
            const SizedBox(height: MalSyncStyle.spacerHalf),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(color: MalSyncStyle.text(context)),
            ),
            if (detail != null) ...[
              const SizedBox(height: 8),
              Text(
                detail!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: MalSyncStyle.lightText(context),
                  fontSize: MalSyncStyle.smallText,
                ),
              ),
            ],
            if (secondAction != null || action != null) ...[
              const SizedBox(height: MalSyncStyle.spacerHalf),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (secondAction != null)
                    FilledButton(
                      onPressed: () => secondAction!.$2(),
                      child: Text(secondAction!.$1),
                    ),
                  if (action != null)
                    TextButton(
                      onPressed: () => action!.$2(),
                      child: Text(action!.$1),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
