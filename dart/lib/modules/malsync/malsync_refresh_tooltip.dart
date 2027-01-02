import 'package:material_ui/material_ui.dart';

/// Shows a small floating tooltip on mouse hover or long press, building its
/// text fresh each time it is shown so relative ages never go stale.
class MalSyncRefreshTooltip extends StatefulWidget {
  const MalSyncRefreshTooltip({
    super.key,
    required this.messageBuilder,
    required this.child,
  });

  final String Function() messageBuilder;
  final Widget child;

  @override
  State<MalSyncRefreshTooltip> createState() => _MalSyncRefreshTooltipState();
}

class _MalSyncRefreshTooltipState extends State<MalSyncRefreshTooltip> {
  final LayerLink _tooltipLink = LayerLink();
  OverlayEntry? _tooltipEntry;

  @override
  void dispose() {
    _removeTooltip();
    super.dispose();
  }

  void _showTooltip() {
    if (!mounted) return;
    _removeTooltip();
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final theme = Theme.of(context);
    final message = widget.messageBuilder();
    final entry = OverlayEntry(
      builder: (context) => Positioned(
        left: 0,
        top: 0,
        child: IgnorePointer(
          child: CompositedTransformFollower(
            link: _tooltipLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.bottomCenter,
            followerAnchor: Alignment.topCenter,
            offset: const Offset(0, 6),
            child: Material(
              color: Colors.transparent,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 260),
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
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
    return MouseRegion(
      onEnter: (_) => _showTooltip(),
      onExit: (_) => _removeTooltip(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPressStart: (_) => _showTooltip(),
        onLongPressEnd: (_) => _removeTooltip(),
        child: CompositedTransformTarget(
          link: _tooltipLink,
          child: widget.child,
        ),
      ),
    );
  }
}
