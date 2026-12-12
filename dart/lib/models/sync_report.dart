/// How one service's part of a progress write ended.
enum SyncProviderOutcome { updated, added, stale, failed, skipped }

/// One service's line from a write's `providers` list: which service was
/// reached, how its write ended, what it says about the entry, and the progress
/// the entry holds afterwards.
class SyncProviderResult {
  const SyncProviderResult({
    required this.name,
    required this.outcome,
    this.message = '',
    this.progress = 0,
  });

  factory SyncProviderResult.fromJson(Map<String, dynamic> json) {
    final provider = json['provider'];
    final message = json['message'];
    return SyncProviderResult(
      // A service reached as the selected one reports its short name.
      name: switch (provider) {
        'MAL' => 'MyAnimeList',
        'Shiki' => 'Shikimori',
        _ => provider is String ? provider : '',
      },
      outcome: switch (json['status']) {
        'updated' => SyncProviderOutcome.updated,
        'added' => SyncProviderOutcome.added,
        'stale' => SyncProviderOutcome.stale,
        'failed' => SyncProviderOutcome.failed,
        _ => SyncProviderOutcome.skipped,
      },
      message: message is String ? message : '',
      progress: (json['progress'] as num?)?.toInt() ?? 0,
    );
  }

  final String name;
  final SyncProviderOutcome outcome;
  final String message;
  final int progress;

  /// The bar's line for this service, or null where it has nothing to say: a
  /// skipped service never touched the entry.
  String? line({required bool anime}) => switch (outcome) {
        SyncProviderOutcome.updated => '$name: updated',
        SyncProviderOutcome.added => '$name: added',
        SyncProviderOutcome.stale => progress > 0
            ? '$name: already at ${anime ? 'episode' : 'chapter'} $progress'
            : '$name: already up to date',
        SyncProviderOutcome.failed =>
          message.isEmpty ? '$name: failed' : '$name: $message',
        SyncProviderOutcome.skipped => null,
      };
}

/// What one write did across the services it reached, read from its reply. A
/// reply that carries no `providers` list reports nothing, so an older bridge
/// leaves the bar as it was.
class SyncReport {
  const SyncReport({required this.entries, required this.anime});

  factory SyncReport.read(Map<String, dynamic> result) {
    final raw = result['providers'];
    return SyncReport(
      entries: [
        if (raw is List)
          for (final item in raw)
            if (item is Map)
              SyncProviderResult.fromJson(item.cast<String, dynamic>()),
      ],
      anime: result['type'] == 'anime',
    );
  }

  final List<SyncProviderResult> entries;
  final bool anime;

  /// The services worth a line: the ones written to or refused. A few read as a
  /// few short lines; past four, the rest become one line so the bar stays a
  /// bar.
  List<String> get lines {
    final all = <String>[];
    for (final entry in entries) {
      final line = entry.line(anime: anime);
      if (line != null) all.add(line);
    }
    if (all.length <= 4) return all;
    return [...all.take(3), 'and ${all.length - 3} more services'];
  }

  /// A service was actually written to, so the write left something to undo.
  bool get wrote => entries.any(
        (entry) =>
            entry.outcome == SyncProviderOutcome.updated ||
            entry.outcome == SyncProviderOutcome.added,
      );

  /// Every service that answered failed, with the write itself still answered.
  /// A skipped service is neutral: it was never asked to write.
  bool get allFailed {
    final answered = entries.where(
      (entry) => entry.outcome != SyncProviderOutcome.skipped,
    );
    return answered.isNotEmpty &&
        answered.every((entry) => entry.outcome == SyncProviderOutcome.failed);
  }

  /// The reason the bar carries when nothing was written.
  String get firstReason {
    for (final entry in entries) {
      if (entry.outcome == SyncProviderOutcome.failed) {
        return entry.message.isEmpty ? '${entry.name}: failed' : entry.message;
      }
    }
    return '';
  }
}
