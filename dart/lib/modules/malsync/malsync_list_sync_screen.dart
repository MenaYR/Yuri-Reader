import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yuri_reader/modules/malsync/malsync_style.dart';

/// MAL-Sync's list sync page, in its own `settings-list-sync.vue` order: the
/// background sync row, the card linking to its documentation, then the
/// provider tiles, then the sync button and the updates list.
///
/// The top bar is the popup's `nav-bar.vue`: the bookmark, the search field,
/// the gear and the close glyph. The app's own navigation is kept - the close,
/// the gear and the back arrow leave the page.
class MalSyncListSyncScreen extends StatelessWidget {
  const MalSyncListSyncScreen({super.key});

  /// Their page is one narrow column.
  static const _contentWidth = 720.0;

  /// Their `wikiUrl` in that file: where the More Info link goes.
  static const _docsUrl = 'https://github.com/MALSync/MALSync/wiki/List-Sync';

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

                // PLACEHOLDER: the provider tiles card goes here, drawn by
                // malsync_provider_tile.dart.

                // PLACEHOLDER: the item count, the sync button and the updates
                // list go here, drawn by malsync_list_sync_cards.dart.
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

  /// Their `FormText` `type="search"`: the magnifier, then the query.
  ///
  /// shortcut: the field only holds what is typed; the provider list it will
  /// filter is drawn by malsync_provider_tile.dart, so the query has no reader
  /// until that file lands.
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
