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

/// One service as the page found it: the name their page writes, whether this
/// app is signed in to it, and how many entries its list holds.
///
/// Nothing here is looked up by the widget. The page reads the sign-in from
/// the app's stored logins and the count from the tracker program, because
/// both belong to the page that also owns the sign-in it starts.
class MalSyncProvider {
  const MalSyncProvider({
    required this.name,
    this.signedIn = false,
    this.count,
    this.onSignIn,
    this.onSignOut,
  });

  /// The service, in their letter case: `MAL`, `ANILIST`, and so on.
  final String name;

  /// Whether the app holds a login for this service, which is their `Done`.
  final bool signedIn;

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

  /// Their cards sit 5px apart. Above each card is one room, the same size on
  /// every tile so the cards line up: an 18px badge lying 6px over the card's
  /// top edge, the rest of the room standing in for a finger on the `X`.
  static const _gap = 5.0;
  static const _badgeHeight = 18.0;
  static const _badgeOverlap = 6.0;
  static const _tileWidth = 170.0;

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
            width: _tileWidth,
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

  /// Their `provider.providerSettings.text`: `Done` once signed in, and their
  /// sign-in sentence while not, whose `Here` is the action.
  Widget _state(BuildContext context, MalSyncProvider provider) {
    final style = _lineStyle(context);
    if (provider.signedIn) return Text('Done', style: style);
    final onSignIn = provider.onSignIn;
    if (onSignIn == null) {
      return Text('Please Authenticate Here', style: style);
    }
    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('Please Authenticate', style: style),
        GestureDetector(
          onTap: onSignIn,
          child: Text(
            'Here',
            style: style.copyWith(
              color: MalSyncStyle.secondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }

  /// The two lines under the name, at their small text size.
  TextStyle _lineStyle(BuildContext context) => TextStyle(
    color: MalSyncStyle.lightText(context),
    fontSize: MalSyncStyle.smallText,
  );
}
