import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:yuri_reader/modules/malsync/malsync_flash.dart';
import 'package:yuri_reader/modules/malsync/malsync_style.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';

/// What a settings row can be.
enum _Kind { toggle, choice, text, number }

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
/// Only the settings the bridge both holds and acts on are shown: its defaults
/// carry a web-extension's preferences too (float button, userscript mode,
/// presence), and offering a switch that changes nothing here would be worse
/// than leaving it out. Credentials are never sent at all - the bridge only
/// reports settings that are not secrets. Browser-only sections (onsite,
/// quicklinks, video player, popup, permissions, custom domains) have no
/// meaning in this app and are not listed.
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
        options: ['MAL', 'ANILIST', 'KITSU', 'SIMKL', 'SHIKI', 'MANGABAKA'],
        hint: 'Which service the tracked list is read from and written to',
      ),
      _Row('splitTracking', 'Split anime and manga', _Kind.toggle),
      _Row('localSync', 'Local list', _Kind.toggle),
      _Row('askBefore', 'Ask before changing an entry', _Kind.toggle),
    ]),
    _Section('Progress', Icons.update, [
      _Row('readerTracking', 'Track from the reader', _Kind.toggle),
      _Row('epPredictions', 'Episode predictions', _Kind.toggle),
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
      _Row('videoDuration', 'Video length (min)', _Kind.number),
      _Row('mangaCompletionPercentage', 'Manga completed at (%)', _Kind.number),
      _Row('delay', 'Delay (min)', _Kind.number),
    ]),
    _Section('Notifications', Icons.notifications, [
      _Row('progressNotificationsAnime', 'Anime progress', _Kind.toggle),
      _Row('progressNotificationsManga', 'Manga progress', _Kind.toggle),
      _Row('notificationsSticky', 'Keep notifications', _Kind.toggle),
    ]),
    _Section('Titles and tags', Icons.local_offer, [
      _Row('forceEnglishTitles', 'Force English titles', _Kind.toggle),
      _Row('malTags', 'Write tags back', _Kind.toggle),
      _Row(
        'progressIntervalDefaultAnime',
        'Anime progress step',
        _Kind.text,
      ),
      _Row(
        'progressIntervalDefaultManga',
        'Manga progress step',
        _Kind.text,
      ),
    ]),
  ];

  Map<String, dynamic> _settings = const {};
  bool _loading = true;
  String? _error;

  /// The bridge keeps the sync mode after a sign-out, so the page records the
  /// sign-out instead of reading a login it can no longer confirm.
  bool _signedOut = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _signedOut = false;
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

  Future<bool> _set(String key, dynamic value) async {
    final previous = _settings[key];
    setState(() => _settings = {..._settings, key: value});
    if (key == 'mangaCompletionPercentage' && value is num && value > 0) {
      malsyncCompletionPercentage.value = value.toInt();
    }
    try {
      await YuriSyncService().setSetting(key, value);
      return true;
    } catch (e) {
      debugPrint('[MalsyncSettings] could not save $key: $e');
      if (mounted) {
        setState(() => _settings = {..._settings, key: previous});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save $key: $e')),
        );
      }
      return false;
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
        return 'shikimori';
      case 'MANGABAKA':
        return 'mangabaka';
      default:
        return null;
    }
  }

  /// Their account header's sign-out: the active service's own `deauth()`,
  /// which clears that login and nothing else.
  Future<void> _logout() async {
    final provider = _provider;
    if (provider == null) return;
    try {
      await YuriSyncService().authLogout(provider);
      if (!mounted) return;
      setState(() => _signedOut = true);
    } catch (e) {
      debugPrint('[MalsyncSettings] could not sign out of $provider: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not sign out: $e')),
      );
    }
  }

  void _open(_Section section) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SectionPage(
          section: section,
          settings: _settings,
          onSet: _set,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MalSyncStyle.background(context),
      appBar: AppBar(
        backgroundColor: MalSyncStyle.background(context),
        foregroundColor: MalSyncStyle.text(context),
        elevation: 0,
        title: const Text('MAL-Sync Settings'),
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
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        MalSyncStyle.spacerHalf,
        MalSyncStyle.spacerHalf,
        MalSyncStyle.spacerHalf,
        MalSyncStyle.spacer,
      ),
      children: [
        _buildAccount(),
        const SizedBox(height: MalSyncStyle.sectionGap),
        for (final section in _sections)
          _buildSectionRow(section.icon, section.title, () => _open(section)),
        // Their theming section is this app's own appearance screen.
        _buildSectionRow(
          Icons.palette,
          'Appearance',
          () => context.push('/appearance'),
        ),
      ],
    );
  }

  /// Their profile block: the account's picture and name over the service it
  /// is signed in with, and the sign-out line underneath.
  Widget _buildAccount() {
    final service = MalSyncStyle.serviceName('${_settings['syncMode'] ?? ''}');
    final signedIn = service.isNotEmpty && !_signedOut;
    return Row(
      children: [
        CircleAvatar(
          radius: 50,
          backgroundColor: signedIn
              ? MalSyncStyle.primary
              : MalSyncStyle.backdrop(context),
          child: Text(
            signedIn ? service.substring(0, 1) : '?',
            style: TextStyle(
              color: signedIn ? Colors.white : MalSyncStyle.lightText(context),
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
                signedIn ? service : 'Not signed in',
                style: TextStyle(
                  color: MalSyncStyle.text(context),
                  fontSize: MalSyncStyle.largeText,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (signedIn) ...[
                const SizedBox(height: 6),
                Text(
                  'Logged in',
                  style: TextStyle(color: MalSyncStyle.lightText(context)),
                ),
                const SizedBox(height: 10),
                InkWell(
                  onTap: _logout,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Logout',
                        style: TextStyle(color: MalSyncStyle.lightText(context)),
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
            ],
          ),
        ),
      ],
    );
  }

  /// One section entry: their overview button, an icon and a large line.
  Widget _buildSectionRow(IconData icon, String title, VoidCallback onTap) {
    final color = MalSyncStyle.text(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: MalSyncStyle.spacerHalf,
        ),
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
}

/// One section's page: their `settings-general.vue` row, a label with its
/// control on the right.
class _SectionPage extends StatefulWidget {
  const _SectionPage({
    required this.section,
    required this.settings,
    required this.onSet,
  });

  final _Section section;
  final Map<String, dynamic> settings;
  final Future<bool> Function(String key, dynamic value) onSet;

  @override
  State<_SectionPage> createState() => _SectionPageState();
}

class _SectionPageState extends State<_SectionPage> {
  late Map<String, dynamic> _settings = {...widget.settings};

  Future<void> _set(String key, dynamic value) async {
    final previous = _settings[key];
    setState(() => _settings = {..._settings, key: value});
    final saved = await widget.onSet(key, value);
    if (!saved && mounted) {
      setState(() => _settings = {..._settings, key: previous});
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
        title: Text(widget.section.title),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              MalSyncStyle.spacerHalf,
              MalSyncStyle.spacerHalf,
              MalSyncStyle.spacerHalf,
              MalSyncStyle.spacer,
            ),
            children: [
              for (final row in widget.section.rows) _buildRow(row),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRow(_Row row) {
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
            _Kind.text => SizedBox(
              width: 140,
              child: _MalSyncTextField(
                initial: value == null ? '' : '$value',
                onSubmitted: (text) => _set(row.key, text.trim()),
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
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);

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
