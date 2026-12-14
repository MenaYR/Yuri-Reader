import 'package:isar_community/isar.dart';
import 'package:mangayomi_core/database/isar.dart' as core_isar;

/// Supplies the app-owned Isar handle to the core repositories.
typedef MangaRepositoryIsarProvider = Isar Function();

MangaRepositoryIsarProvider? _isarProvider;

/// Registers [isar] as the database handle used by the manga repository.
void registerMangaRepositoryHooks({required MangaRepositoryIsarProvider isar}) {
  _isarProvider = isar;
}

/// Reads the registered database handle on each access, so registration may
/// happen before the database is opened. Falls back to the core package's own
/// handle when no app provider is registered.
Isar get isar => _isarProvider?.call() ?? core_isar.isar;
