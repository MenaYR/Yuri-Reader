import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi_core/eval/model/m_manga.dart';
import 'package:mangayomi_core/eval/model/m_pages.dart';
import 'package:mangayomi_core/repositories/source_repository.dart';
import 'package:mangayomi_core/models/manga.dart';
import 'package:yuri_reader/modules/library/widgets/search_text_form_field.dart';
import 'package:yuri_reader/modules/mass_migration/services/mass_migration_service.dart';
import 'package:mangayomi_core/modules/more/settings/browse/providers/browse_state_provider.dart';
import 'package:yuri_reader/modules/widgets/error_state.dart';
import 'package:mangayomi_core/providers/l10n_providers.dart';
import 'package:mangayomi_core/models/source.dart';
import 'package:mangayomi_core/services/get_detail.dart';
import 'package:mangayomi_core/services/search.dart';
import 'package:mangayomi_core/utils/date.dart';
import 'package:mangayomi_core/utils/extensions/build_context_extensions.dart';
import 'package:mangayomi_core/utils/language.dart';
import 'package:yuri_reader/modules/widgets/global_search_result_card.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:mangayomi_core/utils/platform_utils.dart';

class MigrationScreen extends ConsumerStatefulWidget {
  final Manga manga;
  const MigrationScreen({required this.manga, super.key});

  @override
  ConsumerState<MigrationScreen> createState() => _MigrationScreenScreenState();
}

class _MigrationScreenScreenState extends ConsumerState<MigrationScreen> {
  String _query = "";
  final _textEditingController = TextEditingController();
  late final List<Source> sourceList =
      ref.read(onlyIncludePinnedSourceStateProvider)
      ? sourceRepository.getPinnedByItemType(widget.manga.itemType)
      : sourceRepository.getAddedByItemType(widget.manga.itemType);
  // Set once the first source row with results has taken the TV autofocus, so
  // no other row steals it afterwards.
  bool _autofocusClaimed = false;
  bool _claimAutofocus() {
    if (_autofocusClaimed) return false;
    _autofocusClaimed = true;
    return true;
  }

  @override
  void initState() {
    super.initState();
    final query = widget.manga.name ?? widget.manga.author ?? "";
    _textEditingController.text = query;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = l10nLocalizations(context)!;
    final query = _query.isNotEmpty
        ? _query
        : widget.manga.name ?? widget.manga.author ?? "";

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.migrate),
        leading: Container(),
        actions: [
          SeachFormTextField(
            onChanged: (value) {},
            onPressed: () {
              Navigator.pop(context);
            },
            onFieldSubmitted: (value) async {
              if (!(_query == _textEditingController.text)) {
                setState(() {
                  _query = "";
                });
                // Yield a frame so the empty state is rendered before re-querying
                await WidgetsBinding.instance.endOfFrame;
                setState(() {
                  _query = value;
                });
              }
            },
            onSuffixPressed: () {
              _textEditingController.clear();
              setState(() {
                _query = "";
              });
            },
            controller: _textEditingController,
            autofocus: false,
          ),
        ],
      ),
      body:
          _query.isNotEmpty ||
              (widget.manga.name != null && widget.manga.author != null)
          ? SuperListView.builder(
              padding: pageInsets(context),
              itemCount: sourceList.length,
              extentPrecalculationPolicy: SuperPrecalculationPolicy(),
              itemBuilder: (context, index) {
                final source = sourceList[index];
                return MigrationSourceSearchScreen(
                  key: ValueKey(query),
                  query: query,
                  manga: widget.manga,
                  source: source,
                  isFirst: index == 0,
                  claimAutofocus: isTv ? _claimAutofocus : null,
                );
              },
            )
          : Container(),
    );
  }

  @override
  void dispose() {
    _textEditingController.dispose();
    super.dispose();
  }
}

class MigrationSourceSearchScreen extends ConsumerStatefulWidget {
  final String query;
  final Manga manga;

  final Source source;
  // Whether this is the first source row (gets first shot at claiming the TV
  // autofocus so the highlight lands at the top when it has results).
  final bool isFirst;
  // Returns true for exactly the first caller that has results, so on TV the
  // first non-empty source claims the initial focus even when an earlier source
  // returned nothing. Null off-TV.
  final bool Function()? claimAutofocus;
  const MigrationSourceSearchScreen({
    super.key,
    required this.query,
    required this.manga,
    required this.source,
    this.isFirst = false,
    this.claimAutofocus,
  });

  @override
  ConsumerState<MigrationSourceSearchScreen> createState() =>
      _MigrationSourceSearchScreenState();
}

class _MigrationSourceSearchScreenState
    extends ConsumerState<MigrationSourceSearchScreen> {
  @override
  void initState() {
    super.initState();
    _init();
  }

  String _errorMessage = "";
  bool _isLoading = true;
  bool _autofocusFirst = false;
  MPages? pages;
  Future<void> _init() async {
    try {
      _errorMessage = "";
      pages = await ref.read(
        searchProvider(
          source: widget.source,
          page: 1,
          query: widget.query,
          filterList: const [],
        ).future,
      );
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        // Claim the TV autofocus if this source has results. The first row
        // claims immediately; later rows wait a beat so the first still wins
        // when it also has results, but a lower row grabs focus if the first
        // came back empty.
        final claim = widget.claimAutofocus;
        if (claim != null && (pages?.list.isNotEmpty ?? false)) {
          if (!widget.isFirst) {
            await Future.delayed(const Duration(milliseconds: 150));
          }
          if (mounted && claim()) {
            setState(() => _autofocusFirst = true);
          }
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = l10nLocalizations(context)!;

    // IntrinsicHeight instead of a fixed pixel height: sizes to the actual
    // (up to 2-line) title instead of a magic number that kept overflowing.
    return IntrinsicHeight(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            dense: true,
            title: Text(widget.source.name!),
            subtitle: Text(
              completeLanguageName(widget.source.lang!),
              style: const TextStyle(fontSize: 10),
            ),
          ),
          _isLoading
              ? const SizedBox(
                  height: 60,
                  child: Center(child: CircularProgressIndicator()),
                )
              : Builder(
                  builder: (context) {
                    if (_errorMessage.isNotEmpty) {
                      return ErrorState(
                        compact: true,
                        detail: _errorMessage,
                        onRetry: () {
                          setState(() {
                            _isLoading = true;
                            _errorMessage = "";
                          });
                          _init();
                        },
                      );
                    }
                    if (pages!.list.isNotEmpty) {
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (
                              var index = 0;
                              index < pages!.list.length;
                              index++
                            )
                              MigrationMangaGlobalImageCard(
                                oldManga: widget.manga,
                                manga: pages!.list[index],
                                source: widget.source,
                                autofocus: _autofocusFirst && index == 0,
                              ),
                          ],
                        ),
                      );
                    }
                    return SizedBox(
                      height: 60,
                      child: Center(child: Text(l10n.no_result)),
                    );
                  },
                ),
        ],
      ),
    );
  }
}

class MigrationMangaGlobalImageCard extends ConsumerStatefulWidget {
  final Manga oldManga;
  final MManga manga;
  final Source source;
  final bool autofocus;

  const MigrationMangaGlobalImageCard({
    super.key,
    required this.oldManga,
    required this.manga,
    required this.source,
    this.autofocus = false,
  });

  @override
  ConsumerState<MigrationMangaGlobalImageCard> createState() =>
      _MigrationMangaGlobalImageCardState();
}

class _MigrationMangaGlobalImageCardState
    extends ConsumerState<MigrationMangaGlobalImageCard> {
  @override
  Widget build(BuildContext context) {
    final l10n = l10nLocalizations(context)!;
    return GlobalSearchResultCard(
      manga: widget.manga,
      source: widget.source,
      autofocus: widget.autofocus,
      // Padding outside the scale so the focused cover grows into it.
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      onActivate: () => _showMigrateDialog(context, l10n),
    );
  }

  void _showMigrateDialog(BuildContext context, dynamic l10n) {
    ref
        .watch(
          getDetailProvider(
            url: widget.manga.link!,
            source: widget.source,
          ).future,
        )
        .then((preview) {
          if (context.mounted) {
            showDialog(
              context: context,
              builder: (ctx) {
                return AlertDialog(
                  title: Text(l10n.migrate_confirm),
                  content: preview.chapters != null
                      ? SizedBox(
                          height: ctx.height(0.5),
                          width: ctx.width(1),
                          child: CustomScrollView(
                            slivers: [
                              SliverPadding(
                                padding: const EdgeInsets.all(0),
                                sliver: SuperSliverList.builder(
                                  itemCount: preview.chapters!.length,
                                  itemBuilder: (context, index) {
                                    final chapter = preview.chapters![index];
                                    return ListTile(
                                      title: Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              preview.chapters![index].name!,
                                              style: const TextStyle(
                                                fontSize: 13,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                      subtitle: Row(
                                        children: [
                                          Text(
                                            chapter.dateUpload == null ||
                                                    chapter.dateUpload!.isEmpty
                                                ? ""
                                                : dateFormat(
                                                    chapter.dateUpload!,
                                                    ref: ref,
                                                    context: context,
                                                  ),
                                            style: const TextStyle(
                                              fontSize: 11,
                                            ),
                                          ),
                                          if (chapter.scanlator?.isNotEmpty ??
                                              false)
                                            Row(
                                              children: [
                                                const Text(' • '),
                                                Text(
                                                  chapter.scanlator!,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                  ),
                                                ),
                                              ],
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        )
                      : Text(l10n.n_chapters(0)),
                  actions: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () {
                            Navigator.pop(ctx);
                          },
                          child: Text(l10n.cancel),
                        ),
                        const SizedBox(width: 15),
                        Consumer(
                          builder: (context, ref, child) => TextButton(
                            onPressed: () async {
                              await _migrateManga(preview);
                              if (ctx.mounted) {
                                Navigator.pop(ctx);
                                Navigator.pop(ctx);
                              }
                            },
                            child: Text(l10n.ok),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            );
          }
        });
  }

  Future<void> _migrateManga(MManga preview) async {
    await migrateLibraryItem(
      ref: ref,
      oldManga: widget.oldManga,
      selectedManga: widget.manga,
      preview: preview,
      destinationSource: widget.source,
    );
  }
}

class SuperPrecalculationPolicy extends ExtentPrecalculationPolicy {
  @override
  bool shouldPrecalculateExtents(ExtentPrecalculationContext context) {
    return context.numberOfItems < 100;
  }
}
