import 'dart:async';

import 'package:mangayomi_core/utils/platform_utils.dart';
import 'package:yuri_reader/modules/malsync/malsync_panel.dart'
    show malsyncSyncTick;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi_core/models/manga.dart';
import 'package:mangayomi_core/models/settings.dart';
import 'package:yuri_reader/modules/library/library_screen.dart';
import 'package:yuri_reader/modules/library/providers/isar_providers.dart';
import 'package:yuri_reader/modules/library/providers/library_state_provider.dart';
import 'package:yuri_reader/modules/library/status_filter/mal_sync_refresh_prefs.dart';
import 'package:yuri_reader/modules/library/status_filter/mal_sync_status_provider.dart';
import 'package:yuri_reader/modules/library/widgets/library_dialogs.dart';
import 'package:yuri_reader/modules/library/widgets/library_settings_sheet.dart';
import 'package:yuri_reader/modules/library/widgets/search_text_form_field.dart';
import 'package:yuri_reader/modules/manga/detail/providers/state_providers.dart';
import 'package:yuri_reader/modules/widgets/error_text.dart';
import 'package:yuri_reader/modules/widgets/progress_center.dart';
import 'package:mangayomi_core/providers/l10n_providers.dart';
import 'package:yuri_reader/modules/library/widgets/library_update_action.dart';
import 'package:mangayomi_core/services/library_updater.dart';
import 'package:mangayomi_core/utils/extensions/build_context_extensions.dart';
import 'package:mangayomi_core/utils/global_style.dart';
import 'package:mangayomi_core/utils/item_type_localization.dart';
import 'package:yuri_reader/modules/widgets/manga_image_card_widget.dart';
import 'package:yuri_reader/modules/widgets/tv_menu.dart';

/// AppBar for the library screen.
///
/// Handles search mode, long-press selection mode, and the popup menu.
class LibraryAppBar extends ConsumerWidget implements PreferredSizeWidget {
  final ItemType itemType;
  final bool isNotFiltering;
  final bool showNumbersOfItems;
  final int numberOfItems;
  final List<Manga> entries;

  /// Every entry of this library, before any filter or tab: what the
  /// filter sheet offers to filter by, and what its filters apply to.
  final List<Manga> libraryEntries;
  final bool isCategory;
  final int? categoryId;
  final Settings settings;
  final bool isSearch;
  final bool ignoreFiltersOnSearch;
  final TextEditingController textEditingController;
  final VoidCallback onSearchToggle;
  final VoidCallback onSearchClear;
  final ValueChanged<bool> onIgnoreFiltersChanged;
  final TickerProvider vsync;

  const LibraryAppBar({
    super.key,
    required this.itemType,
    required this.isNotFiltering,
    required this.showNumbersOfItems,
    required this.numberOfItems,
    required this.entries,
    required this.libraryEntries,
    required this.isCategory,
    required this.categoryId,
    required this.settings,
    required this.isSearch,
    required this.ignoreFiltersOnSearch,
    required this.textEditingController,
    required this.onSearchToggle,
    required this.onSearchClear,
    required this.onIgnoreFiltersChanged,
    required this.vsync,
  });

  @override
  Size get preferredSize => Size.fromHeight(AppBar().preferredSize.height);

  /// The library menu actions, shared by the popup off-TV and the centred TV
  /// menu.
  void _onLibraryMenu(
    BuildContext context,
    WidgetRef ref,
    int value,
    AsyncValue<List<Manga>> manga,
  ) {
    if (value == 0) {
      manga.whenData((value) {
        updateLibrary(
          ref: ref,
          context: context,
          mangaList: value,
          itemType: itemType,
        );
      });
    } else if (value == 1) {
      manga.whenData((value) {
        if (value.isEmpty) return;
        final randomManga = (value.toList()..shuffle()).first;
        pushToMangaReaderDetail(
          ref: ref,
          archiveId: randomManga.isLocalArchive ?? false
              ? randomManga.id
              : null,
          context: context,
          lang: randomManga.lang ?? '',
          mangaM: randomManga,
          source: randomManga.source ?? '',
          sourceId: randomManga.sourceId,
        );
      });
    } else if (value == 2) {
      showImportLocalDialog(context, itemType);
    } else if (value == 3 && itemType == ItemType.anime) {
      addTorrent(context);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLongPressed = ref.watch(isLongPressedStateProvider);
    final mangaIdsList = ref.watch(mangasListStateProvider);
    final allMangaStream = ref.watch(
      getAllMangaStreamProvider(categoryId: null, itemType: itemType),
    );
    final manga = allMangaStream.whenData((allMangas) {
      if (categoryId == null && !isCategory) {
        return allMangas;
      }
      if (categoryId == null) {
        return allMangas
            .where((m) => m.categories == null || m.categories!.isEmpty)
            .toList();
      }
      return allMangas
          .where((m) => m.categories?.contains(categoryId) ?? false)
          .toList();
    });
    final l10n = l10nLocalizations(context)!;

    if (isLongPressed) {
      return manga.when(
        data: (data) => _SelectionAppBar(
          itemType: itemType,
          mangaIdsList: mangaIdsList,
          data: data,
        ),
        error: (error, _) => ErrorText(error),
        loading: () => const ProgressCenter(),
      );
    }

    return AppBar(
      elevation: 0,
      backgroundColor: Colors.transparent,
      // The search field has its own back button.
      automaticallyImplyLeading: !isSearch,
      title: isSearch
          ? null
          : Row(
              children: [
                Text(
                  itemType.localized(l10n),
                  style: TextStyle(color: Theme.of(context).hintColor),
                ),
                const SizedBox(width: 10),
                if (showNumbersOfItems)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Badge(
                      backgroundColor: Theme.of(context).focusColor,
                      label: Text(
                        numberOfItems.toString(),
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).textTheme.bodySmall!.color,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
      actions: [
        // Stop a running library update. Only shown while one is in progress.
        if (ref.watch(libraryUpdateProvider.select((s) => s.running)))
          IconButton(
            splashRadius: 20,
            tooltip: l10n.cancel,
            focusColor: Theme.of(context).colorScheme.primary
                .withValues(alpha: 0.4),
            onPressed: () =>
                ref.read(libraryUpdateProvider.notifier).requestCancel(),
            icon: const Icon(Icons.stop_circle_outlined),
          ),
        if (!isSearch) _MalSyncRefreshButton(itemType: itemType),
        isSearch
            ? SeachFormTextField(
                onChanged: (_) => onSearchClear(),
                onPressed: () {
                  textEditingController.clear();
                  onSearchToggle();
                },
                controller: textEditingController,
                onSuffixPressed: () {
                  textEditingController.clear();
                  onSearchClear();
                },
              )
            : IconButton(
                splashRadius: 20,
                onPressed: () {
                  textEditingController.clear();
                  onSearchToggle();
                },
                icon: const Icon(Icons.search),
              ),
        // Checkbox when searching library to ignore filters
        if (isSearch)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isMobile
                    ? l10n.ignore_filters.replaceFirst(' ', '\n')
                    : l10n.ignore_filters.replaceAll('\n', ''),
                textAlign: TextAlign.center,
              ),
              Checkbox(
                value: ignoreFiltersOnSearch,
                onChanged: (val) {
                  onIgnoreFiltersChanged(val ?? false);
                },
              ),
            ],
          ),
        IconButton(
          splashRadius: 20,
          onPressed: () {
            showLibrarySettingsSheet(
              context: context,
              vsync: vsync,
              settings: settings,
              itemType: itemType,
              entries: libraryEntries,
            );
          },
          icon: Icon(
            Icons.filter_list_sharp,
            color: isNotFiltering ? null : Colors.yellow,
          ),
        ),
        // Torrent stream is anime-only, so the menu's values are not its
        // indices: keep label and value paired.
        if (isTv)
          Builder(
            builder: (context) {
              final entries = <(String, int)>[
                (context.l10n.update_library, 0),
                (l10n.open_random_entry, 1),
                (l10n.import, 2),
                if (itemType == ItemType.anime) (l10n.torrent_stream, 3),
              ];
              return IconButton(
                icon: const Icon(Icons.more_vert),
                onPressed: () async {
                  final picked = await showTvMenu(
                    context,
                    title: l10n.library,
                    options: [for (final e in entries) TvMenuOption(e.$1)],
                  );
                  if (picked != null && context.mounted) {
                    _onLibraryMenu(context, ref, entries[picked].$2, manga);
                  }
                },
              );
            },
          )
        else
          PopupMenuButton(
            popUpAnimationStyle: popupAnimationStyle,
            itemBuilder: (context) {
              return [
                PopupMenuItem<int>(
                  value: 0,
                  child: Text(context.l10n.update_library),
                ),
                PopupMenuItem<int>(
                  value: 1,
                  child: Text(l10n.open_random_entry),
                ),
                PopupMenuItem<int>(value: 2, child: Text(l10n.import)),
                if (itemType == ItemType.anime)
                  PopupMenuItem<int>(
                    value: 3,
                    child: Text(l10n.torrent_stream),
                  ),
              ];
            },
            onSelected: (value) => _onLibraryMenu(context, ref, value, manga),
          ),
      ],
    );
  }
}

/// Refreshes the current library type's MAL-Sync tracked list, showing how
/// old the last successful refresh is and warning when it is stale.
class _MalSyncRefreshButton extends ConsumerStatefulWidget {
  const _MalSyncRefreshButton({required this.itemType});

  final ItemType itemType;

  @override
  ConsumerState<_MalSyncRefreshButton> createState() =>
      _MalSyncRefreshButtonState();
}

class _MalSyncRefreshButtonState extends ConsumerState<_MalSyncRefreshButton>
    with SingleTickerProviderStateMixin {
  MalSyncSignInState? _signIn;
  bool _checkingSignIn = false;
  bool _refreshing = false;
  late final AnimationController _spinController;
  final LayerLink _tooltipLink = LayerLink();
  OverlayEntry? _tooltipEntry;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    malsyncSyncTick.addListener(_onSyncTick);
    unawaited(_checkSignIn());
  }

  @override
  void dispose() {
    malsyncSyncTick.removeListener(_onSyncTick);
    _removeTooltip();
    _spinController.dispose();
    super.dispose();
  }

  void _onSyncTick() {
    unawaited(_checkSignIn());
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

  Future<void> _onPressed() async {
    if (_refreshing) return;
    final state = await checkMalSyncSignIn();
    if (!mounted) return;
    if (state != _signIn) setState(() => _signIn = state);
    if (state != MalSyncSignInState.signedIn) return;
    setState(() => _refreshing = true);
    _spinController.repeat();
    try {
      await ref.read(malSyncStatusProvider.notifier).refresh(widget.itemType);
    } finally {
      if (mounted) {
        _spinController
          ..stop()
          ..reset();
        setState(() => _refreshing = false);
      }
    }
  }

  String _tooltipText(Map<ItemType, DateTime> lastRefreshed) {
    switch (_signIn) {
      case MalSyncSignInState.notSignedIn:
        return 'MAL-Sync not signed in';
      case MalSyncSignInState.unavailable:
        return 'MAL-Sync unavailable';
      case MalSyncSignInState.signedIn:
      case null:
        final last = lastRefreshed[widget.itemType];
        if (last == null) return 'Never refreshed';
        return 'Last refreshed '
            '${malSyncRefreshAgeLabel(DateTime.now().difference(last))}';
    }
  }

  /// Shows the floating tooltip with the age computed at this moment, so an
  /// old "just now" never sticks around until the next rebuild.
  void _showTooltip() {
    if (!mounted) return;
    _removeTooltip();
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final theme = Theme.of(context);
    final message = _tooltipText(
      MalSyncRefreshPrefsStore.instance.lastRefreshed.value,
    );
    final entry = OverlayEntry(
      builder: (context) => CompositedTransformFollower(
        link: _tooltipLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomCenter,
        followerAnchor: Alignment.topCenter,
        offset: const Offset(0, 6),
        child: Material(
          color: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 260),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: theme.colorScheme.inverseSurface,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              message,
              style: TextStyle(
                color: theme.colorScheme.onInverseSurface,
                fontSize: 12,
              ),
            ),
          ),
        ),
      ),
    );
    _tooltipEntry = entry;
    overlay.insert(entry);
  }

  void _removeTooltip() {
    final entry = _tooltipEntry;
    _tooltipEntry = null;
    if (entry != null && entry.mounted) entry.remove();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<ItemType, DateTime>>(
      valueListenable: MalSyncRefreshPrefsStore.instance.lastRefreshed,
      builder: (context, lastRefreshed, _) {
        final last = lastRefreshed[widget.itemType];
        final stale =
            last == null ||
            DateTime.now().difference(last) > const Duration(days: 3);
        final warn = _signIn == MalSyncSignInState.signedIn && stale;
        return MouseRegion(
          onEnter: (_) => _showTooltip(),
          onExit: (_) => _removeTooltip(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPressStart: (_) => _showTooltip(),
            onLongPressEnd: (_) => _removeTooltip(),
            child: CompositedTransformTarget(
              link: _tooltipLink,
              child: IconButton(
                splashRadius: 20,
                onPressed: _refreshing
                    ? null
                    : () {
                        unawaited(_onPressed());
                      },
                icon: RotationTransition(
                  turns: _spinController,
                  child: Icon(Icons.refresh, color: warn ? Colors.amber : null),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// AppBar shown when items are long-pressed for bulk selection.
class _SelectionAppBar extends ConsumerWidget {
  final ItemType itemType;
  final Set<int> mangaIdsList;
  final List<Manga> data;

  const _SelectionAppBar({
    required this.itemType,
    required this.mangaIdsList,
    required this.data,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLongPressed = ref.watch(isLongPressedStateProvider);
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: AppBar(
        title: Text(mangaIdsList.length.toString()),
        backgroundColor: context.primaryColor.withValues(alpha: 0.2),
        leading: IconButton(
          onPressed: () {
            ref.read(mangasListStateProvider.notifier).clear();
            ref
                .read(isLongPressedStateProvider.notifier)
                .update(!isLongPressed);
          },
          icon: const Icon(Icons.clear),
        ),
        actions: [
          IconButton(
            onPressed: () {
              for (var manga in data) {
                ref.read(mangasListStateProvider.notifier).selectAll(manga);
              }
            },
            icon: const Icon(Icons.select_all),
          ),
          IconButton(
            onPressed: () {
              if (data.length == mangaIdsList.length) {
                for (var manga in data) {
                  ref.read(mangasListStateProvider.notifier).selectSome(manga);
                }
                ref.read(isLongPressedStateProvider.notifier).update(false);
              } else {
                for (var manga in data) {
                  ref.read(mangasListStateProvider.notifier).selectSome(manga);
                }
              }
            },
            icon: const Icon(Icons.flip_to_back_rounded),
          ),
        ],
      ),
    );
  }
}
