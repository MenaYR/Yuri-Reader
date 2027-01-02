import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:yuri_reader/modules/malsync/malsync_flash.dart';
import 'package:yuri_reader/modules/malsync/malsync_list_sync_screen.dart';
import 'package:yuri_reader/modules/malsync/malsync_panel.dart'
    show malsyncSyncTick;
import 'package:yuri_reader/modules/malsync/malsync_sign_in_webview.dart';
import 'package:yuri_reader/modules/malsync/malsync_style.dart';
import 'package:mangayomi_core/repositories/settings_repository.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';
import 'package:yuri_reader/utils/cached_network.dart';

/// What a settings row can be.
enum _Kind { toggle, choice, number }

class _Row {
  const _Row(this.key, this.label, this.kind, {this.options, this.hint});

  final String key;
  final String label;
  final _Kind kind;
  final List<String>? options;
  final String? hint;
}

/// One section of the bridge's settings: a row on the settings page, opening a
/// page holding that section's rows.
class _Section {
  const _Section(this.title, this.icon, this.rows);

  final String title;
  final IconData icon;
  final List<_Row> rows;
}

/// The bridge's settings, in the shape MAL-Sync's own settings screen has: the
/// signed-in account at the top, then one row per section, each opening that
/// section's page (their `settings-structure.ts`, `settings-profile.vue`,
/// `settings-general.vue` and `views/settings.vue`).
///
/// Presentation only: every value shown is read from the bridge with
/// `settings.list` and written back with `settings.set`, exactly as before, so
/// the engine stays the one place a setting lives. Sections it has no setting
/// for here (onsite, quicklinks, video player, popup, permissions, custom
/// domains) are not listed at all.
class MalSyncSettingsScreen extends StatefulWidget {
  const MalSyncSettingsScreen({super.key});

  @override
  State<MalSyncSettingsScreen> createState() => _MalSyncSettingsScreenState();
}

class _MalSyncSettingsScreenState extends State<MalSyncSettingsScreen> {
  /// Their settings page is one narrow column, so it stays readable in a wide
  /// desktop window.
  static const _contentWidth = 720.0;

  static const _sections = <_Section>[
    _Section('Tracking', Icons.visibility, [
      _Row(
        'syncMode',
        'Sync Mode',
        _Kind.choice,
        options: [
          'MAL',
          'ANILIST',
          'KITSU',
          'SIMKL',
          'SHIKI',
          'MANGABAKA',
          'ANIMEOSHI',
        ],
        hint: 'Which service the tracked list is read from and written to',
      ),
      _Row('splitTracking', 'Split anime and manga', _Kind.toggle),
      _Row('localSync', 'Local list', _Kind.toggle),
      _Row('askBefore', 'Ask before changing an entry', _Kind.toggle),
    ]),
    _Section('Progress', Icons.update, [
      _Row('readerTracking', 'Track from the reader', _Kind.toggle),
      _Row('malContinue', 'Continue button', _Kind.toggle),
      _Row('malResume', 'Resume button', _Kind.toggle),
      _Row(
        'autoTrackingModeanime',
        'Anime auto-tracking',
        _Kind.choice,
        options: ['video', 'instant', 'manual'],
      ),
      _Row(
        'autoTrackingModemanga',
        'Manga auto-tracking',
        _Kind.choice,
        options: ['instant', 'manual'],
      ),
      _Row('mangaCompletionPercentage', 'Manga completed at (%)', _Kind.number),
      _Row('delay', 'Delay (min)', _Kind.number),
    ]),
    _Section('Titles and tags', Icons.local_offer, [
      _Row('forceEnglishTitles', 'Force English titles', _Kind.toggle),
      _Row('malTags', 'Write tags back', _Kind.toggle),
    ]),
  ];

  /// The bridge's settings, as it last answered. The only stored form of them
  /// in this screen: the pages below render from this map.
  Map<String, dynamic> _settings = const {};
  bool _loading = true;
  String? _error;

  /// The app-side "Refresh on start" setting, stored in the app Settings so
  /// device sync carries it like the other preferences.
  bool _refreshOnStart = true;

  /// The section whose page is open, or null for the section list.
  _Section? _page;

  @override
  void initState() {
    super.initState();
    _refreshOnStart =
        settingsRepository.currentOrNull?.refreshMalSyncOnStart ?? true;
    _load();
  }

  Future<void> _setRefreshOnStart(bool value) async {
    final previous = _refreshOnStart;
    setState(() => _refreshOnStart = value);
    try {
      await settingsRepository.update(
        (settings) => settings.refreshMalSyncOnStart = value,
      );
    } catch (e) {
      debugPrint('[MalsyncSettings] could not save refresh on start: $e');
      if (!mounted) return;
      setState(() => _refreshOnStart = previous);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save refresh on start: $e')),
      );
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final settings = await YuriSyncService().settingsList();
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _set(String key, dynamic value) async {
    final previous = _settings[key];
    setState(() => _settings = {..._settings, key: value});
    if (key == 'mangaCompletionPercentage' && value is num && value > 0) {
      malsyncCompletionPercentage.value = value.toInt();
    }
    try {
      await YuriSyncService().setSetting(key, value);
      malsyncSyncTick.value++;
    } catch (e) {
      debugPrint('[MalsyncSettings] could not save $key: $e');
      if (!mounted) return;
      setState(() => _settings = {..._settings, key: previous});
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not save $key: $e')));
    }
  }

  /// The name the bridge signs in with for the configured sync mode, or null
  /// when the mode is one it has no account for.
  String? get _provider {
    switch ('${_settings['syncMode'] ?? ''}'.toUpperCase()) {
      case 'MAL':
      case 'MALAPI':
        return 'mal';
      case 'ANILIST':
        return 'anilist';
      case 'KITSU':
        return 'kitsu';
      case 'SIMKL':
        return 'simkl';
      case 'SHIKI':
      case 'SHIKIMORI':
        return 'shiki';
      case 'MANGABAKA':
        return 'mangabaka';
      case 'ANIMEOSHI':
        return 'animeoshi';
      default:
        return null;
    }
  }

  /// The bridge's answer for [_profileProvider]: the signed-in account's name,
  /// its picture and its page, or nothing at all when that service has no
  /// sign-in. It stays null while the answer is on its way, and the block draws
  /// the service's own letter until it lands.
  Map<String, dynamic>? _profile;

  /// True while the account block's own sign-in is running.
  bool _signingIn = false;

  /// The service [_profile] answers for. Set before the question is asked, so a
  /// rebuild does not ask again, and a stale answer for another service is
  /// dropped rather than drawn.
  String? _profileProvider;

  /// Asks the bridge who is signed in on [provider], once per service.
  ///
  /// The bridge holds the token and makes the request; this only asks and
  /// draws. Nothing is awaited here: the block shows what it has now.
  void _askProfile(String? provider) {
    if (provider == _profileProvider) return;
    _profileProvider = provider;
    _profile = null;
    if (provider == null) return;
    unawaited(_loadProfile(provider));
  }

  Future<void> _loadProfile(String provider) async {
    Map<String, dynamic> answer;
    try {
      answer = await YuriSyncService().profileGet(provider: provider);
    } catch (e) {
      debugPrint('[MalsyncSettings] could not read the $provider account: $e');
      return;
    }
    if (!mounted || _profileProvider != provider) return;
    setState(() => _profile = answer);
  }

  /// Their account header's sign-out: the active service's own `deauth()`,
  /// which clears that login and nothing else. Nothing is kept here about the
  /// result - the bridge holds that state.
  Future<void> _logout() async {
    final provider = _provider;
    if (provider == null) return;
    final service = MalSyncStyle.serviceName('${_settings['syncMode'] ?? ''}');
    try {
      await YuriSyncService().authLogout(provider);
      malsyncSyncTick.value++;
    } catch (e) {
      debugPrint('[MalsyncSettings] could not sign out of $provider: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not sign out: $e')));
      return;
    }
    if (!mounted) return;
    // The block draws the bridge's answer, so ask for it again: that service
    // now has no sign-in and the block has to say so instead of keeping the
    // account it was showing.
    setState(() {
      _profile = null;
      _profileProvider = null;
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Signed out of $service')));
  }

  /// Their `Here` on the account block: signs in the selected sync mode's
  /// service in the app's web view, then reads the settings and the account
  /// again so the block shows who is signed in.
  Future<void> _signIn() async {
    final provider = _provider;
    if (provider == null || _signingIn) return;
    final service = MalSyncStyle.serviceName('${_settings['syncMode'] ?? ''}');
    setState(() => _signingIn = true);
    Map<String, dynamic> answer;
    try {
      answer = await runMalSyncSignIn(
        context,
        provider: provider,
        title: 'Sign in to $service',
      );
    } catch (e) {
      debugPrint('[MalsyncSettings] could not sign in to $provider: $e');
      answer = {'error': '$e'};
    }
    if (!mounted) return;
    setState(() => _signingIn = false);
    if (answer['closed'] == true) return;
    final failure = answer['error'];
    if (failure != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not sign in: $failure')));
      return;
    }
    // The sign-in may have changed the sync mode, and the account is new:
    // read the settings, then ask who is signed in again.
    setState(() {
      _profile = null;
      _profileProvider = null;
    });
    malsyncSyncTick.value++;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    return Scaffold(
      backgroundColor: MalSyncStyle.background(context),
      appBar: AppBar(
        backgroundColor: MalSyncStyle.background(context),
        foregroundColor: MalSyncStyle.text(context),
        elevation: 0,
        leading: page == null
            ? null
            : BackButton(onPressed: () => setState(() => _page = null)),
        title: Text(page?.title ?? 'MAL-Sync Settings'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _contentWidth),
          child: _buildBody(),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(MalSyncStyle.spacer),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Could not load the settings',
                style: TextStyle(color: MalSyncStyle.text(context)),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: MalSyncStyle.lightText(context),
                  fontSize: MalSyncStyle.smallText,
                ),
              ),
              const SizedBox(height: MalSyncStyle.spacerHalf),
              TextButton(onPressed: _load, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    final page = _page;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        MalSyncStyle.spacerHalf,
        MalSyncStyle.spacerHalf,
        MalSyncStyle.spacerHalf,
        MalSyncStyle.spacer,
      ),
      children: page != null
          ? [for (final row in page.rows) _buildSettingRow(row)]
          : [
              _buildAccount(),
              const SizedBox(height: MalSyncStyle.sectionGap),
              _buildRefreshOnStartRow(),
              const SizedBox(height: MalSyncStyle.sectionGap),
              for (final section in _sections)
                _buildSectionRow(
                  section.icon,
                  section.title,
                  () => setState(() => _page = section),
                ),
              // Their provider sign-ins, on a page of their own.
              _buildSectionRow(
                Icons.sync_alt,
                'List sync',
                () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const MalSyncListSyncScreen(),
                  ),
                ),
              ),
              // Their theming section is this app's own appearance screen.
              _buildSectionRow(
                Icons.palette,
                'Appearance',
                () => context.push('/appearance'),
              ),
            ],
    );
  }

  /// Their profile block: the signed-in account as `settings-profile.vue` draws
  /// it - the account's picture, its own name, and the service with the
  /// sign-out line under it.
  ///
  /// The account comes from the bridge, which holds the sign-in and the service
  /// request; this screen only asks and draws. The question is asked once per
  /// service, so a rebuild does not ask the service again.
  Widget _buildAccount() {
    final service = MalSyncStyle.serviceName('${_settings['syncMode'] ?? ''}');
    _askProfile(_provider);
    return _buildAccountBlock(service, _profile);
  }

  /// One account block: the picture the service holds, the first letter of the
  /// name when only a name is known, and the service's own letter when neither
  /// is. The account's name sits over the service's.
  Widget _buildAccountBlock(String service, Map<String, dynamic>? profile) {
    final name = _text(profile?['name']);
    final picture = _text(profile?['picture']);
    final provider = _provider;
    // A landed profile with no name means that service has no login, so their
    // `Please authenticate Here` prompt takes the place of the sign-out.
    final needsAuth = profile != null && name == null && provider != null;
    // The first letter of the account's name when the service gave one, else
    // the service's own letter, so the block is never blank.
    final letter = name != null
        ? name.substring(0, 1).toUpperCase()
        : service.isEmpty
        ? '?'
        : service.substring(0, 1);
    return Row(
      children: [
        CircleAvatar(
          radius: 50,
          backgroundColor: service.isEmpty
              ? MalSyncStyle.backdrop(context)
              : MalSyncStyle.primary,
          backgroundImage: picture == null ? null : coverProvider(picture),
          child: picture != null
              ? null
              : Text(
                  letter,
                  style: TextStyle(
                    color: service.isEmpty
                        ? MalSyncStyle.lightText(context)
                        : Colors.white,
                    fontSize: 40,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name ?? (service.isEmpty ? 'No service set' : service),
                style: TextStyle(
                  color: MalSyncStyle.text(context),
                  fontSize: MalSyncStyle.largeText,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (name != null && provider != null) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        service,
                        style: TextStyle(
                          color: MalSyncStyle.lightText(context),
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: _logout,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Logout',
                            style: TextStyle(
                              color: MalSyncStyle.lightText(context),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.eject,
                            size: 18,
                            color: MalSyncStyle.lightText(context),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ] else if (needsAuth) ...[
                const SizedBox(height: 10),
                Text.rich(
                  TextSpan(
                    style: TextStyle(
                      color: MalSyncStyle.lightText(context),
                      fontSize: MalSyncStyle.smallText,
                    ),
                    children: [
                      const TextSpan(text: 'Please authenticate '),
                      WidgetSpan(
                        alignment: PlaceholderAlignment.baseline,
                        baseline: TextBaseline.alphabetic,
                        child: _AuthHereLink(
                          onTap: _signingIn ? null : () => unawaited(_signIn()),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// A value from the bridge's answer, or null when it answered nothing there.
  String? _text(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  /// One section entry: their overview button, an icon and a large line.
  Widget _buildSectionRow(IconData icon, String title, VoidCallback onTap) {
    final color = MalSyncStyle.text(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: MalSyncStyle.spacerHalf),
        child: Row(
          children: [
            Icon(icon, size: MalSyncStyle.largeText, color: color),
            const SizedBox(width: 16),
            Text(
              title,
              style: TextStyle(
                color: color,
                fontSize: MalSyncStyle.largeText,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The app's own start-of-app refresh switch, saved with the other app
  /// settings so device sync carries it.
  Widget _buildRefreshOnStartRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: MalSyncStyle.spacerHalf),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Refresh on start',
                  style: TextStyle(
                    color: MalSyncStyle.text(context),
                    fontSize: MalSyncStyle.baseFontSize,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    'Refresh tracked lists when the app starts',
                    style: TextStyle(
                      color: MalSyncStyle.lightText(context),
                      fontSize: MalSyncStyle.tinyText,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: MalSyncStyle.spacer),
          Switch(
            value: _refreshOnStart,
            onChanged: (value) {
              unawaited(_setRefreshOnStart(value));
            },
          ),
        ],
      ),
    );
  }

  /// One setting: their `settings-general.vue` row, the label with the
  /// control the bridge's value feeds, on the right.
  Widget _buildSettingRow(_Row row) {
    final value = _settings[row.key];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: MalSyncStyle.spacerHalf),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.label,
                  style: TextStyle(
                    color: MalSyncStyle.text(context),
                    fontSize: MalSyncStyle.baseFontSize,
                  ),
                ),
                if (row.hint != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      row.hint!,
                      style: TextStyle(
                        color: MalSyncStyle.lightText(context),
                        fontSize: MalSyncStyle.tinyText,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: MalSyncStyle.spacer),
          switch (row.kind) {
            _Kind.toggle => Switch(
              value: value == true,
              onChanged: (picked) => _set(row.key, picked),
            ),
            _Kind.choice => _buildChoice(row, value),
            _Kind.number => SizedBox(
              width: 110,
              child: _MalSyncTextField(
                initial: '$value',
                onSubmitted: (text) {
                  final parsed = num.tryParse(text.trim());
                  if (parsed != null) _set(row.key, parsed);
                },
              ),
            ),
          },
        ],
      ),
    );
  }

  /// Their dropdown: a pill holding the current value and a chevron.
  Widget _buildChoice(_Row row, dynamic value) {
    final picked = row.options!.contains(value) ? value as String : null;
    return Container(
      decoration: MalSyncStyle.control(
        context,
        radius: MalSyncStyle.pillRadius,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: picked,
          isDense: true,
          borderRadius: BorderRadius.circular(MalSyncStyle.pillRadius),
          dropdownColor: MalSyncStyle.foreground(context),
          icon: Icon(
            Icons.keyboard_arrow_down,
            size: 20,
            color: MalSyncStyle.lightText(context),
          ),
          style: TextStyle(
            color: MalSyncStyle.text(context),
            fontSize: MalSyncStyle.baseFontSize,
          ),
          hint: Text(
            'Not set',
            style: TextStyle(
              color: MalSyncStyle.lightText(context),
              fontSize: MalSyncStyle.baseFontSize,
            ),
          ),
          items: [
            for (final option in row.options!)
              DropdownMenuItem(value: option, child: Text(option)),
          ],
          onChanged: (option) {
            if (option != null) _set(row.key, option);
          },
        ),
      ),
    );
  }
}

/// MAL-Sync's `Here` on the account block: a link that starts the selected
/// service's sign-in, with the same press tint and pointer as their prompt.
class _AuthHereLink extends StatefulWidget {
  const _AuthHereLink({required this.onTap});

  final VoidCallback? onTap;

  @override
  State<_AuthHereLink> createState() => _AuthHereLinkState();
}

class _AuthHereLinkState extends State<_AuthHereLink> {
  bool _pressed = false;

  void _setPressed(bool pressed) {
    if (_pressed == pressed) return;
    setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onTap;
    final color = MalSyncStyle.secondaryText(context);
    return MouseRegion(
      cursor: onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: onTap == null ? null : (_) => _setPressed(true),
        onTapUp: onTap == null ? null : (_) => _setPressed(false),
        onTapCancel: onTap == null ? null : () => _setPressed(false),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: _pressed
                ? color.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(MalSyncStyle.miniRadius),
          ),
          child: Text(
            'Here',
            style: TextStyle(
              color: color,
              fontSize: MalSyncStyle.smallText,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

/// A field that only writes on submit, so typing does not hit the bridge on
/// every keystroke.
class _MalSyncTextField extends StatefulWidget {
  const _MalSyncTextField({required this.initial, required this.onSubmitted});

  final String initial;
  final ValueChanged<String> onSubmitted;

  @override
  State<_MalSyncTextField> createState() => _MalSyncTextFieldState();
}

class _MalSyncTextFieldState extends State<_MalSyncTextField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: MalSyncStyle.control(context),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: TextField(
        controller: _controller,
        textAlign: TextAlign.end,
        style: TextStyle(
          color: MalSyncStyle.text(context),
          fontSize: MalSyncStyle.baseFontSize,
        ),
        onSubmitted: widget.onSubmitted,
        decoration: InputDecoration(
          isDense: true,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 9),
          hintText: 'Not set',
          hintStyle: TextStyle(
            color: MalSyncStyle.lightText(context),
            fontSize: MalSyncStyle.baseFontSize,
          ),
        ),
      ),
    );
  }
}
