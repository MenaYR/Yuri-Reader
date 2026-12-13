/// One service's view of a tracked entry on MAL-Sync's list sync page: what
/// that service holds, and - for a service the sync would write to - the values
/// the write would leave behind.
///
/// Every field is optional because a service can leave one out; the engine
/// names some of them its own way (`watchedEp`, `readVol`, `rewatchCount`), and
/// both spellings are read here.
class ListSyncEntry {
  const ListSyncEntry({
    this.provider = '',
    this.title = '',
    this.id = '',
    this.score,
    this.progress,
    this.volume,
    this.status,
    this.startDate,
    this.finishDate,
    this.repeatCount,
    this.manga = false,
    this.changed = const {},
  });

  factory ListSyncEntry.fromJson(Map<String, dynamic> json) {
    final diff = json['changed'] ?? json['diff'];
    final provider = _text(json['provider']);
    return ListSyncEntry(
      provider: provider.isEmpty ? _providerOf(json['url']) : provider,
      title: _text(json['title']),
      id: _text(json['id'] ?? json['uid']),
      score: _number(json['score']),
      progress: _number(json['progress'] ?? json['watchedEp'])?.toInt(),
      volume: _number(json['volume'] ?? json['readVol'])?.toInt(),
      status: _number(json['status'])?.toInt(),
      startDate: listSyncDate(json['startDate']),
      finishDate: listSyncDate(json['finishDate']),
      repeatCount: _number(json['repeatCount'] ?? json['rewatchCount'])?.toInt(),
      manga: json['type'] == 'manga',
      changed: diff is Map
          ? {
              for (final entry in diff.entries)
                _keyName('${entry.key}'): entry.value,
            }
          : const {},
    );
  }

  /// The service's short name, as the engine's `getType` reads it.
  final String provider;

  /// The title the service holds this entry under.
  final String title;
  final String id;
  final num? score;
  final int? progress;
  final int? volume;
  final int? status;
  final DateTime? startDate;
  final DateTime? finishDate;
  final int? repeatCount;
  final bool manga;

  /// Only the fields a sync would change, under this model's own names. A
  /// cleared date is in here as a null, so a change to "not set" still counts.
  final Map<String, dynamic> changed;

  /// The engine names a change by its own field; this model names it as the
  /// entry holds it.
  static String _keyName(String key) => switch (key) {
        'watchedEp' => 'progress',
        'readVol' => 'volume',
        'rewatchCount' => 'repeatCount',
        _ => key,
      };

  static String _text(Object? value) => value == null ? '' : '$value';

  /// Their `getType`: a service is known by the site of the entry's page, which
  /// is the only mark the engine puts on it.
  static String _providerOf(Object? url) {
    final host = Uri.tryParse(_text(url))?.host ?? '';
    for (final service in _serviceHosts.entries) {
      if (host.contains(service.key)) return service.value;
    }
    return '';
  }

  static const _serviceHosts = <String, String>{
    'anilist.co': 'ANILIST',
    'kitsu.app': 'KITSU',
    'myanimelist.net': 'MAL',
    'simkl.com': 'SIMKL',
    'shikimori.one': 'SHIKI',
    'shikimori.io': 'SHIKI',
    'mangabaka.org': 'MANGABAKA',
    'animeoshi.com': 'ANIMEOSHI',
  };

  static num? _number(Object? value) =>
      value is num ? value : num.tryParse('${value ?? ''}');
}

/// One entry the list sync page lists under Updates: the row's number, the
/// service the entry is mirrored from, and the services it would be written to.
class ListSyncUpdate {
  const ListSyncUpdate({
    required this.index,
    this.master,
    this.slaves = const [],
  });

  factory ListSyncUpdate.fromJson(Map<String, dynamic> json) {
    final master = json['master'];
    final slaves = json['slaves'];
    return ListSyncUpdate(
      index: (json['index'] as num?)?.toInt() ?? 0,
      master: master is Map
          ? ListSyncEntry.fromJson(master.cast<String, dynamic>())
          : null,
      slaves: [
        if (slaves is List)
          for (final slave in slaves)
            if (slave is Map)
              ListSyncEntry.fromJson(slave.cast<String, dynamic>()),
      ],
    );
  }

  final int index;

  /// The service the entry is read from, which the sync leaves alone.
  final ListSyncEntry? master;

  /// The services the sync would write to.
  final List<ListSyncEntry> slaves;

  /// The entry's title: the master holds it, and an entry whose master has no
  /// id only has the mirrors' copy of it.
  String get title =>
      master?.title ?? (slaves.isEmpty ? '' : slaves.first.title);
}

/// A sync date: the engine sends milliseconds, and a few services send text.
DateTime? listSyncDate(Object? value) {
  if (value is DateTime) return value;
  if (value is num) {
    final millis = value.toInt();
    return millis <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }
  if (value is String && value.isNotEmpty) {
    final millis = int.tryParse(value);
    if (millis != null) {
      return millis <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(millis);
    }
    return DateTime.tryParse(value);
  }
  return null;
}
