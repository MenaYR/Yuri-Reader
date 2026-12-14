import 'package:mangayomi_core/repositories/manga_repository_hooks.dart'
    show registerMangaRepositoryHooks;
import 'package:yuri_reader/main.dart' as app;

/// Binds the core manga repository's database hook to the app's handle.
void registerAppMangaRepositoryHooks() {
  registerMangaRepositoryHooks(isar: () => app.isar);
}
