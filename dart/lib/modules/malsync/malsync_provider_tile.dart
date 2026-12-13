import 'package:flutter/material.dart';
import 'package:yuri_reader/modules/malsync/malsync_style.dart';

/// The services MAL-Sync's own list-sync page shows a tile for, in its order
/// and its letter case (`getListProvider` in its `utils/syncHandler.ts`).
///
/// Their page has a tile for every service it can mirror to, whether or not
/// this app has a sign-in for it, so the page offers the same seven rather than
/// only the ones with a flow.
const malsyncListServices = <String>[
  'MAL',
  'ANILIST',
  'KITSU',
  'MANGABAKA',
  'SIMKL',
  'SHIKI',
  'ANIMEOSHI',
];

/// One service as the page found it: the name their page writes, their own
/// line about the account, and how many entries its list holds.
///
/// Nothing here is looked up by the widget. The page takes all of it from the
/// tracker program's answer, so a tile never calls a service, and the only
/// things it does are the two the page hands it.
class MalSyncProvider {
  const MalSyncProvider({
    required this.name,
    this.state = '',
    this.count,
    this.signingIn = false,
    this.notice,
    this.onSignIn,
    this.onSignOut,
  });

  /// The service, in their letter case: `MAL`, `ANILIST`, and so on.
  final String name;

  /// MAL-Sync's own state line for the service, HTML and all, exactly as its
  /// page prints it: `Done`, `Please Authenticate <a href="...">Here</a>`,
  /// `MangaBaka only supports manga`, or nothing at all.
  ///
  /// It is their text, not a translation of it and not a flag, so a service
  /// that answers something else still reads as itself.
  final String state;

  /// Whether MAL-Sync holds a login for this service, which its own page also
  /// spells as `Done`.
  bool get signedIn => state.trim() == 'Done';

  /// Whether this service's sign-in is running right now. The page says so in
  /// place of the state line, because the flow waits on a browser and a tile
  /// that looked unchanged would read as a tap that never happened. Nothing to
  /// tap then: the word is gone, and the page also ignores a second tap.
  final bool signingIn;

  /// What the tracker program answered about a sign-in it cannot make for this
  /// service, in its own words, drawn in place of [state] until the page reads
  /// the services again. It is that program's sentence, not a translation of
  /// it, so a service that refuses says why itself.
  final String? notice;

  /// How many entries the service's list holds, or null when the program was
  /// not asked or could not answer: their page prints `??` for that, never a
  /// number of its own.
  final int? count;

  /// Starts this service's sign-in, as their `Here` link does. Null when the
  /// app has no flow for the service, and the word is then not a link, so the
  /// tile does not promise an action it cannot take.
  final VoidCallback? onSignIn;

  /// Forgets this service's login, as their red `X` does. Null when nothing
  /// can be forgotten, and no `X` is drawn then.
  final VoidCallback? onSignOut;
}

/// The provider tiles of their `settings-list-sync.vue`: a wrapped row of
/// light rounded cards, each with the service's name, its state and its list
/// size, and above each card the badges their `provider-item-header` carries -
/// the red `Main` over the service the tracker program is set to, or the
/// `Mirror` of a signed-in one with the `X` that signs it out.
///
/// `Main` only marks that service. The program is told which one it is
/// through its own `syncMode` setting, which the MAL-Sync settings screen
/// edits, so no control for it lives here.
class MalSyncProviderGrid extends StatelessWidget {
  const MalSyncProviderGrid({
    super.key,
    required this.providers,
    this.master,
  });

  /// The tiles, in the order they are drawn.
  final List<MalSyncProvider> providers;

  /// The service the tracker program is set to, named as a tile names it. It
  /// is the one their page calls the main list; the rest are mirrored from it.
  final String? master;

  /// Their cards sit 5px apart, one room above each: an 18px badge lying 6px
  /// over the card's top edge, the rest of the room standing in for a finger
  /// on the `X`.
  static const _gap = 5.0;
  static const _badgeHeight = 18.0;
  static const _badgeOverlap = 6.0;

  /// A tile sizes to its content, as their `FormButton` does. These bounds
  /// keep a short tile from shrinking to a stub and a long one from breaking
  /// the sign-in sentence onto a second line, while a narrow window still
  /// wraps the row.
  static const _tileMinWidth = 130.0;
  static const _tileMaxWidth = 210.0;

  /// A small glyph still needs a comfortable finger, so the `X` is hit over a
  /// 36px box, and the room above the card is laid out around that box.
  static const _headerTapSize = 36.0;
  static const _badgeTop = (_headerTapSize - _badgeHeight) / 2;
  static const _headerRoom = _badgeTop + _badgeHeight - _badgeOverlap;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: _gap,
      runSpacing: _gap,
      // Their flex row is `align-items: end`: the tiles of one line meet at
      // their bottom edges, so a roomier tile does not push a short one up.
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        for (final provider in providers)
          _tile(context, provider, provider.name == master),
      ],
    );
  }

  /// One tile: the header in the room kept above the card, then the card
  /// itself. The room is kept on every tile, marked or not, so the cards line
  /// up.
  Widget _tile(BuildContext context, MalSyncProvider provider, bool isMaster) {
    final header = _header(context, provider, isMaster);
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.only(top: _headerRoom),
          child: Container(
            constraints: const BoxConstraints(
              minWidth: _tileMinWidth,
              maxWidth: _tileMaxWidth,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: MalSyncStyle.control(context),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  provider.name,
                  style: TextStyle(
                    color: MalSyncStyle.text(context),
                    fontSize: MalSyncStyle.baseFontSize,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 5),
                _state(context, provider),
                const SizedBox(height: 5),
                Text(
                  'List: ${provider.count ?? '??'}',
                  style: _lineStyle(context),
                ),
              ],
            ),
          ),
        ),
        if (header != null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: _headerTapSize,
            child: Center(child: header),
          ),
      ],
    );
  }

  /// What sits above the card, as their `provider-item-header` does: the red
  /// `Main` for the main list, or the `Mirror` of a signed-in mirrored service
  /// with the `X` that signs it out beside it.
  Widget? _header(
    BuildContext context,
    MalSyncProvider provider,
    bool isMaster,
  ) {
    if (isMaster) return _badge('Main', MalSyncStyle.secondary);
    if (!provider.signedIn) return null;
    final onSignOut = provider.onSignOut;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _badge('Mirror', MalSyncStyle.primary),
        if (onSignOut != null) ...[
          const SizedBox(width: 5),
          _signOut(context, onSignOut),
        ],
      ],
    );
  }

  /// A rounded badge in the header, 18px tall as their buttons there are.
  Widget _badge(String label, Color color) {
    return Container(
      height: _badgeHeight,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(MalSyncStyle.miniRadius),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: MalSyncStyle.tinyText,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  /// Their red `X`: a small square, hit over the whole header room so a thumb
  /// finds it, which takes down that one service's login.
  Widget _signOut(BuildContext context, VoidCallback onSignOut) {
    return GestureDetector(
      onTap: onSignOut,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: _headerTapSize,
        height: _headerTapSize,
        child: Center(
          child: Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: MalSyncStyle.secondary,
              borderRadius: BorderRadius.circular(MalSyncStyle.miniRadius),
            ),
            child: const Icon(Icons.close, size: 14, color: Colors.white),
          ),
        ),
      ),
    );
  }

  /// Their `provider.providerSettings.text`, as their page prints it: their
  /// sentence with its link, tags stripped but the anchored word kept, and
  /// nothing at all when they said nothing.
  ///
  /// The anchored word starts the sign-in only when the page handed one over;
  /// without a flow the line stays plain text, so it never promises an action.
  /// A running sign-in takes the line's place, so the tile answers the tap the
  /// moment it happens, and so does the sentence the program answered with when
  /// it cannot sign this service in at all.
  Widget _state(BuildContext context, MalSyncProvider provider) {
    final style = _lineStyle(context);
    if (provider.signingIn) return Text('Signing in…', style: style);
    final notice = provider.notice;
    if (notice != null && notice.isNotEmpty) return Text(notice, style: style);
    final segments = _stateSegments(provider.state);
    if (segments.isEmpty) return const SizedBox.shrink();
    final onSignIn = provider.onSignIn;
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          for (final segment in segments)
            if (!segment.link || onSignIn == null)
              TextSpan(
                text: segment.text,
                style: segment.link
                    ? style.copyWith(
                        color: MalSyncStyle.secondaryText(context),
                      )
                    : null,
              )
            else
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: _SignInLink(word: segment.text, onTap: onSignIn),
              ),
        ],
      ),
    );
  }

  /// One anchored word and the words around it.
  static final _anchor = RegExp(
    r'<a\b[^>]*>(.*?)</a>',
    caseSensitive: false,
    dotAll: true,
  );

  /// Every tag, including the ones their sentence leaves around its text.
  static final _tag = RegExp(r'<[^>]*>');

  /// Their sentence cut into text and link runs, the tags taken out and the
  /// escaped characters put back. Whitespace is kept inside a run, because it
  /// is what separates their words.
  static List<_StateSegment> _stateSegments(String state) {
    final text = state.trim();
    if (text.isEmpty) return const [];
    final segments = <_StateSegment>[];
    var cursor = 0;
    for (final match in _anchor.allMatches(text)) {
      if (match.start > cursor) {
        final plain = _plain(text.substring(cursor, match.start));
        if (plain.isNotEmpty) segments.add(_StateSegment(plain, false));
      }
      final link = _plain(match.group(1) ?? '');
      if (link.isNotEmpty) segments.add(_StateSegment(link, true));
      cursor = match.end;
    }
    if (cursor < text.length) {
      final plain = _plain(text.substring(cursor));
      if (plain.isNotEmpty) segments.add(_StateSegment(plain, false));
    }
    return segments;
  }

  /// Their sentence without its tags, with the few escapes it can carry.
  static String _plain(String text) => text
      .replaceAll(_tag, '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');

  /// The two lines under the name, at their small text size.
  TextStyle _lineStyle(BuildContext context) => TextStyle(
    color: MalSyncStyle.lightText(context),
    fontSize: MalSyncStyle.smallText,
  );
}

/// One run of a service's state line: its words, and whether they were the
/// link in MAL-Sync's sentence.
class _StateSegment {
  const _StateSegment(this.text, this.link);

  final String text;
  final bool link;
}

/// MAL-Sync's `Here`: the one word of a tile that is a link, so it answers a
/// press the way a link does - a tint under the finger while it is held, a
/// click pointer over it on a desktop, and their own link colour kept.
///
/// The padding is what a thumb aims at on a phone; it costs the state line a
/// few pixels of height and nothing else on the tile reacts.
class _SignInLink extends StatefulWidget {
  const _SignInLink({required this.word, required this.onTap});

  /// Their anchored word, unchanged: `Here`.
  final String word;

  /// What their link does: starts that service's sign-in.
  final VoidCallback onTap;

  @override
  State<_SignInLink> createState() => _SignInLinkState();
}

class _SignInLinkState extends State<_SignInLink> {
  /// True from the press going down to the finger leaving, the way a link
  /// answers a tap.
  bool _pressed = false;

  void _setPressed(bool pressed) {
    if (_pressed == pressed) return;
    setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final color = MalSyncStyle.secondaryText(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: _pressed
                ? color.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(MalSyncStyle.miniRadius),
          ),
          child: Text(
            widget.word,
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
