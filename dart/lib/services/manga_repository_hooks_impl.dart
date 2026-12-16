import 'package:mangayomi_core/repositories/manga_repository_hooks.dart'
    show registerMangaRepositoryHooks;
import 'package:mangayomi_core/database/isar.dart' as core_isar;

/// Binds the core manga repository's database hook to the app's handle.
void registerAppMangaRepositoryHooks() {
  registerMangaRepositoryHooks(isar: () => core_isar.isar);
}
