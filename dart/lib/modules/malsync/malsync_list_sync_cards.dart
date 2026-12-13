import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:yuri_reader/models/list_sync_update.dart';
import 'package:yuri_reader/modules/malsync/malsync_style.dart';

/// The two cards under the provider rows of MAL-Sync's list sync page, in its
/// own arrangement (`settings-list-sync.vue`): the count of items to sync with
/// the button that starts the run, then the entries the run would change, one
/// card each, a block per service.
///
/// It draws the state the page hands it and raises [onSync]; reading the lists
/// and writing them belongs to the page.
class ListSyncCards extends StatelessWidget {
  const ListSyncCards({
    super.key,
    required this.items,
    required this.updates,
    required this.loading,
    required this.running,
    required this.done,
    required this.total,
    required this.onSync,
  });

  /// How many entries a run would touch.
  final int items;

  /// The entries a run would change.
  final List<ListSyncUpdate> updates;

  /// True until the page has read the lists: their page draws a spinner there,
  /// and nothing of these cards yet.
  final bool loading;

  /// True while a run is going, when the button is disabled and the count
  /// becomes the run's progress.
  final bool running;

  /// Entries the running sync has done, and how many it set out to do.
  final int done;
  final int total;

  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    if (loading) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _itemsCard(context),
        if (updates.isNotEmpty) ...[
          const SizedBox(height: MalSyncStyle.spacer),
          Padding(
            padding: const EdgeInsets.only(bottom: MalSyncStyle.spacerHalf),
            child: Text('Updates', style: _headingStyle(context)),
          ),
          for (final update in updates)
            Padding(
              padding: const EdgeInsets.only(bottom: MalSyncStyle.spacerHalf),
              child: _updateCard(context, update),
            ),
        ],
      ],
    );
  }

  /// Their `Header`: bold, at their large size, on a tight line.
  TextStyle _headingStyle(BuildContext context) => TextStyle(
        color: MalSyncStyle.text(context),
        fontSize: MalSyncStyle.largeText,
        fontWeight: FontWeight.w700,
        height: 1.2,
      );

  Widget _itemsCard(BuildContext context) {
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: MalSyncStyle.spacerHalf),
            child: Row(
              children: [
                Text(
                  running ? 'Syncing please wait:' : 'Items to sync:',
                  style: TextStyle(
                    color: MalSyncStyle.text(context),
                    fontSize: MalSyncStyle.baseFontSize,
                  ),
                ),
                const SizedBox(width: 5),
                _codeBlock(context, running ? '$done / $total' : '$items'),
              ],
            ),
          ),
          _syncButton(context),
        ],
      ),
    );
  }

  /// Their `FormButton` in its primary colour: filled with it, its text in its
  /// contrast colour, and dimmed to half over the surface while disabled.
  Widget _syncButton(BuildContext context) {
    final enabled = !running;
    final fill =
        enabled ? MalSyncStyle.primary : MalSyncStyle.foreground(context);
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: enabled ? onSync : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.5,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: _fill(fill),
            child: Text(
              'Sync',
              textAlign: TextAlign.center,
              style: TextStyle(
                color:
                    enabled ? Colors.white : MalSyncStyle.text(context),
                fontSize: MalSyncStyle.baseFontSize,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Their `CodeBlock`: the surface of the card behind it, in a small radius.
  Widget _codeBlock(BuildContext context, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      decoration: BoxDecoration(
        color: MalSyncStyle.background(context),
        borderRadius: BorderRadius.circular(MalSyncStyle.miniRadius),
      ),
      child: Text(
        value,
        style: TextStyle(
          color: MalSyncStyle.text(context),
          fontSize: MalSyncStyle.baseFontSize,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _updateCard(BuildContext context, ListSyncUpdate update) {
    final title = update.title;
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: MalSyncStyle.spacerHalf),
              child: Text(title, style: _headingStyle(context)),
            ),
          // A run over several services is wider than the card, and their row
          // does not wrap either.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _block(
                  fill: MalSyncStyle.background(context),
                  textColor: MalSyncStyle.text(context),
                  child: Text('${update.index}'),
                ),
                const SizedBox(width: 5),
                if (update.master != null) ...[
                  _entryBlock(context, update.master!, master: true),
                  const SizedBox(width: 5),
                ],
                for (final slave in update.slaves) ...[
                  _entryBlock(context, slave),
                  const SizedBox(width: 5),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// One service's block: its name, then what it holds, one line each. The
  /// master's block is their secondary colour, and only a mirror's lines carry
  /// the value a run would leave.
  Widget _entryBlock(
    BuildContext context,
    ListSyncEntry entry, {
    bool master = false,
  }) {
    final diff = master ? const <String, dynamic>{} : entry.changed;
    String? statusOf(Object? value) {
      final state = value is num ? value.toInt() : int.tryParse('${value ?? ''}');
      return state == null ? null : MalSyncStyle.stateName(state, isManga: entry.manga);
    }

    String? changed(String key, String Function(Object?) format) =>
        diff.containsKey(key) ? format(diff[key]) : null;

    return _block(
      fill: master
          ? MalSyncStyle.secondary
          : MalSyncStyle.background(context),
      textColor: master ? Colors.white : MalSyncStyle.text(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _line(null, entry.provider),
          _line('ID:', entry.id),
          _line(
            'Score:',
            _number(entry.score),
            changed: changed('score', _number),
          ),
          _line(
            entry.manga ? 'Ch:' : 'Ep:',
            _number(entry.progress),
            changed: changed('progress', _number),
          ),
          if (entry.manga)
            _line(
              'Vol:',
              _number(entry.volume),
              changed: changed('volume', _number),
            ),
          _line(
            'Status:',
            statusOf(entry.status) ?? '',
            changed: changed('status', (value) => statusOf(value) ?? ''),
          ),
          _line(
            'Start Date:',
            _dateText(entry.startDate),
            changed: changed('startDate', _dateText),
          ),
          _line(
            'Finish Date:',
            _dateText(entry.finishDate),
            changed: changed('finishDate', _dateText),
          ),
          _line(
            entry.manga ? 'Reread Count:' : 'Rewatch Count:',
            '${entry.repeatCount ?? 0}',
            changed: changed('repeatCount', _number),
          ),
        ],
      ),
    );
  }

  /// One line of a block, with the value a run would leave behind marked the
  /// way their page marks it: on their primary colour, in a small radius.
  Widget _line(String? label, String value, {String? changed}) {
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: label == null ? value : '$label $value'),
          if (changed != null) ...[
            const TextSpan(text: ' \u2192 '),
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(
                  color: MalSyncStyle.primary,
                  borderRadius:
                      BorderRadius.circular(MalSyncStyle.miniRadius),
                ),
                child: Text(
                  changed,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: MalSyncStyle.baseFontSize,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Their `Card`: the neutral backdrop, its 2px outline and a 10px corner.
  Widget _card(BuildContext context, Widget child) {
    return Container(
      padding: const EdgeInsets.all(MalSyncStyle.spacerHalf),
      decoration: BoxDecoration(
        color: MalSyncStyle.backdrop(context),
        border: Border.all(
          color: MalSyncStyle.backdrop(context),
          width: MalSyncStyle.controlBorderWidth,
        ),
        borderRadius: BorderRadius.circular(MalSyncStyle.controlRadius),
      ),
      child: child,
    );
  }

  /// Their `FormButton`: a 10px corner, a 2px edge in its own fill, and 5px by
  /// 10px of padding around a column of lines.
  Widget _block({
    required Color fill,
    required Color textColor,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: _fill(fill),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          color: textColor,
          fontSize: MalSyncStyle.baseFontSize,
        ),
        child: child,
      ),
    );
  }

  BoxDecoration _fill(Color fill) => BoxDecoration(
        color: fill,
        border: Border.all(
          color: fill,
          width: MalSyncStyle.controlBorderWidth,
        ),
        borderRadius: BorderRadius.circular(MalSyncStyle.controlRadius),
      );

  /// A score, a progress or a count, whole numbers without a decimal point.
  String _number(Object? value) {
    final number = value is num ? value : num.tryParse('${value ?? ''}');
    if (number == null) return '';
    return number == number.roundToDouble() ? '${number.toInt()}' : '$number';
  }

  /// A date in their `dateStyle: 'medium'` form, and "not set" where the
  /// service holds none.
  String _dateText(Object? value) {
    final date = value is DateTime ? value : listSyncDate(value);
    return date == null ? 'not set' : DateFormat.yMMMd().format(date);
  }
}
