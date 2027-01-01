import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent, PointerSignalEvent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi_core/models/manga.dart';
import 'package:yuri_reader/modules/library/status_filter/library_status.dart';
import 'package:yuri_reader/modules/library/status_filter/library_status_prefs.dart';

/// Horizontal status chips shown above the library content.
class LibraryStatusBar extends ConsumerStatefulWidget {
  const LibraryStatusBar({super.key, required this.itemType});

  final ItemType itemType;

  @override
  ConsumerState<LibraryStatusBar> createState() => _LibraryStatusBarState();
}

class _LibraryStatusBarState extends ConsumerState<LibraryStatusBar> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scrollController.hasClients) return;
    final position = _scrollController.position;
    final delta = event.scrollDelta.dx + event.scrollDelta.dy;
    if (delta == 0) return;
    final target = (_scrollController.offset + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    _scrollController.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final itemType = widget.itemType;
    final entry = ref.watch(libraryStatusPrefsProvider).entryFor(itemType);
    final enabledChips = [
      for (final chip in LibraryStatusChip.values)
        if (entry.enabled.contains(chip)) chip,
    ];
    final colorScheme = Theme.of(context).colorScheme;

    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(
            child: Listener(
              onPointerSignal: _onPointerSignal,
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(
                  dragDevices: {
                    PointerDeviceKind.touch,
                    PointerDeviceKind.mouse,
                    PointerDeviceKind.trackpad,
                    PointerDeviceKind.stylus,
                    PointerDeviceKind.invertedStylus,
                    PointerDeviceKind.unknown,
                  },
                ),
                child: SingleChildScrollView(
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      for (var i = 0; i < enabledChips.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        _StatusPill(
                          label: libraryStatusLabel(enabledChips[i], itemType),
                          selected: enabledChips[i] == entry.selected,
                          onTap: () => ref
                              .read(libraryStatusPrefsProvider.notifier)
                              .select(itemType, enabledChips[i]),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: IconButton(
              tooltip: 'Choose statuses',
              onPressed: () => showLibraryStatusSheet(context, itemType),
              icon: Icon(
                Icons.tune_rounded,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? colorScheme.primary : Colors.transparent,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected
                  ? colorScheme.onPrimary
                  : colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the sheet that chooses which status chips are visible.
Future<void> showLibraryStatusSheet(BuildContext context, ItemType itemType) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => _LibraryStatusSheet(itemType: itemType),
  );
}

class _LibraryStatusSheet extends ConsumerWidget {
  const _LibraryStatusSheet({required this.itemType});

  final ItemType itemType;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = ref.watch(libraryStatusPrefsProvider).entryFor(itemType);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Show statuses',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final chip in LibraryStatusChip.values)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(libraryStatusLabel(chip, itemType)),
                        value: entry.enabled.contains(chip),
                        onChanged:
                            entry.enabled.length == 1 &&
                                entry.enabled.contains(chip)
                            ? null
                            : (value) {
                                final next = {...entry.enabled};
                                if (value) {
                                  next.add(chip);
                                } else {
                                  next.remove(chip);
                                }
                                if (next.isEmpty) return;
                                ref
                                    .read(libraryStatusPrefsProvider.notifier)
                                    .setEnabled(itemType, next);
                              },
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
