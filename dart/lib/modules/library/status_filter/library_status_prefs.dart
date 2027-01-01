import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi_core/models/manga.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:yuri_reader/modules/library/status_filter/library_status.dart';

/// Persisted chip selection and enabled chips for one library type.
class LibraryStatusPrefsEntry {
  LibraryStatusPrefsEntry({
    required this.selected,
    required Set<LibraryStatusChip> enabled,
  }) : enabled = Set.unmodifiable(enabled);

  final LibraryStatusChip selected;
  final Set<LibraryStatusChip> enabled;

  static LibraryStatusPrefsEntry defaultEntry() => LibraryStatusPrefsEntry(
    selected: LibraryStatusChip.all,
    enabled: LibraryStatusChip.values.toSet(),
  );

  Map<String, dynamic> toJson() => {
    'selected': selected.name,
    'enabled': [
      for (final chip in LibraryStatusChip.values)
        if (enabled.contains(chip)) chip.name,
    ],
  };

  LibraryStatusPrefsEntry copyWith({
    LibraryStatusChip? selected,
    Set<LibraryStatusChip>? enabled,
  }) {
    return LibraryStatusPrefsEntry(
      selected: selected ?? this.selected,
      enabled: enabled ?? this.enabled,
    );
  }
}

/// All library types' saved filter settings.
class LibraryStatusPrefsData {
  LibraryStatusPrefsData(Map<String, LibraryStatusPrefsEntry> byKey)
    : _byKey = Map.unmodifiable(byKey);

  final Map<String, LibraryStatusPrefsEntry> _byKey;

  factory LibraryStatusPrefsData.defaults() {
    return LibraryStatusPrefsData({
      for (final itemType in ItemType.values)
        libraryStatusKey(itemType): LibraryStatusPrefsEntry.defaultEntry(),
    });
  }

  LibraryStatusPrefsEntry entryFor(ItemType itemType) {
    return _byKey[libraryStatusKey(itemType)] ??
        LibraryStatusPrefsEntry.defaultEntry();
  }

  LibraryStatusPrefsData withEntry(
    ItemType itemType,
    LibraryStatusPrefsEntry entry,
  ) {
    return LibraryStatusPrefsData({
      ..._byKey,
      libraryStatusKey(itemType): entry,
    });
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'types': {
      for (final itemType in ItemType.values)
        libraryStatusKey(itemType): entryFor(itemType).toJson(),
    },
  };
}

/// Loads and atomically writes `library_status_filter.json` in app support.
class LibraryStatusPrefsStore {
  LibraryStatusPrefsStore._();

  static final LibraryStatusPrefsStore instance = LibraryStatusPrefsStore._();
  static const _fileName = 'library_status_filter.json';

  LibraryStatusPrefsData _data = LibraryStatusPrefsData.defaults();
  bool _loaded = false;

  LibraryStatusPrefsData get data => _data;
  bool get isLoaded => _loaded;

  Future<File> _file() async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, _fileName));
  }

  /// Reads the saved file, sanitizing it; a missing or broken file falls back
  /// to all chips enabled.
  Future<void> load() async {
    if (_loaded) return;
    try {
      final file = await _file();
      if (await file.exists()) {
        _data = _decode(await file.readAsString());
      } else {
        _data = LibraryStatusPrefsData.defaults();
      }
    } catch (error, stack) {
      developer.log(
        'library status filter load failed: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
      _data = LibraryStatusPrefsData.defaults();
    } finally {
      _loaded = true;
    }
  }

  Future<void> save(LibraryStatusPrefsData data) async {
    _data = data;
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(jsonEncode(data.toJson()), flush: true);
      await temporary.rename(file.path);
    } catch (error, stack) {
      developer.log(
        'library status filter save failed: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
    }
  }

  LibraryStatusPrefsData _decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return LibraryStatusPrefsData.defaults();
      final types = decoded['types'];
      final entries = <String, LibraryStatusPrefsEntry>{};
      for (final itemType in ItemType.values) {
        final key = libraryStatusKey(itemType);
        final rawEntry = types is Map ? types[key] : null;
        entries[key] = _sanitizeEntry(rawEntry);
      }
      return LibraryStatusPrefsData(entries);
    } catch (error, stack) {
      developer.log(
        'library status filter file invalid: $error',
        name: 'yuri_reader',
        error: error,
        stackTrace: stack,
      );
      return LibraryStatusPrefsData.defaults();
    }
  }

  LibraryStatusPrefsEntry _sanitizeEntry(Object? raw) {
    if (raw is! Map) return LibraryStatusPrefsEntry.defaultEntry();
    final enabled = <LibraryStatusChip>{};
    final rawEnabled = raw['enabled'];
    if (rawEnabled is List) {
      for (final value in rawEnabled) {
        final chip = _chipFromToken(value);
        if (chip != null) enabled.add(chip);
      }
    } else if (rawEnabled == null) {
      enabled.addAll(LibraryStatusChip.values);
    }
    if (enabled.isEmpty) enabled.addAll(LibraryStatusChip.values);
    var selected = _chipFromToken(raw['selected']) ?? LibraryStatusChip.all;
    if (!enabled.contains(selected)) {
      selected = _fallbackSelection(enabled);
    }
    return LibraryStatusPrefsEntry(selected: selected, enabled: enabled);
  }

  LibraryStatusChip _fallbackSelection(Set<LibraryStatusChip> enabled) {
    if (enabled.contains(LibraryStatusChip.all)) return LibraryStatusChip.all;
    for (final chip in LibraryStatusChip.values) {
      if (enabled.contains(chip)) return chip;
    }
    return LibraryStatusChip.all;
  }
}

LibraryStatusChip? _chipFromToken(Object? value) {
  if (value is! String) return null;
  for (final chip in LibraryStatusChip.values) {
    if (chip.name == value) return chip;
  }
  return null;
}

/// Riverpod state mirroring [LibraryStatusPrefsStore] for the library UI.
class LibraryStatusPrefsNotifier extends Notifier<LibraryStatusPrefsData> {
  @override
  LibraryStatusPrefsData build() => LibraryStatusPrefsStore.instance.data;

  void select(ItemType itemType, LibraryStatusChip chip) {
    final entry = state.entryFor(itemType);
    if (!entry.enabled.contains(chip) || entry.selected == chip) return;
    _commit(state.withEntry(itemType, entry.copyWith(selected: chip)));
  }

  void setEnabled(ItemType itemType, Set<LibraryStatusChip> enabled) {
    final nextEnabled = enabled.isEmpty
        ? LibraryStatusChip.values.toSet()
        : enabled.toSet();
    final entry = state.entryFor(itemType);
    var selected = entry.selected;
    if (!nextEnabled.contains(selected)) {
      selected = nextEnabled.contains(LibraryStatusChip.all)
          ? LibraryStatusChip.all
          : _firstEnabled(nextEnabled);
    }
    _commit(
      state.withEntry(
        itemType,
        LibraryStatusPrefsEntry(selected: selected, enabled: nextEnabled),
      ),
    );
  }

  LibraryStatusChip _firstEnabled(Set<LibraryStatusChip> enabled) {
    for (final chip in LibraryStatusChip.values) {
      if (enabled.contains(chip)) return chip;
    }
    return LibraryStatusChip.all;
  }

  void _commit(LibraryStatusPrefsData next) {
    state = next;
    unawaited(LibraryStatusPrefsStore.instance.save(next));
  }
}

final libraryStatusPrefsProvider =
    NotifierProvider<LibraryStatusPrefsNotifier, LibraryStatusPrefsData>(
      LibraryStatusPrefsNotifier.new,
    );
