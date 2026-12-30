# Project Design

## Repo layout (Yuri-Reader/)

```
dart/                    my dart bridge + its upstream
  vendor/mangayomi/      pinned upstream submodule (the legacy fork)
  lib/, pubspec.yaml...  my dart code (replaces/adds to mangayomi files)
ts/                      my ts bridge + its upstream
  vendor/malsync/        pinned upstream submodule
  src/, package.json...  my ts code (the Yuri-Sync service)
.scripts/build/compose.sh      mangayomi + renames + dart/ -> .build/app
.scripts/build/sync-deps.sh    pulls upstream dependency manifests
.scripts/sync.sh               composes only when inputs changed, adds the sidecar
.scripts/post_build.sh         bundles libmpv into a Linux release bundle
entry.sh                       any Flutter command, against the prepared tree
entry.ps1                      Windows wrapper around entry.sh
.github/workflows/release.yml         human release: tag when the version has none
.github/workflows/release-bot.yml     bot release: tracker sync only
.github/workflows/release-build.yml   the platform builds both call
...
```

## JSON-RPC API (app <-> yuri-sync)

- `health.ping` -> `{status, version}`
- `auth.begin` `{provider}` -> `{provider, url, redirectUri, state}` for the redirect services (MyAnimeList, AniList, Simkl, Shikimori, MangaBaka, AnimeOshi), `{provider: 'kitsu', flow: 'form', html, state}` for Kitsu, or `{provider, error}` when a service refuses. `auth.complete` `{provider, callbackUrl, state}` or `{provider, email, password, state}` for Kitsu -> `{provider, status, name, picture, error}` - the sign-in, owned entirely by the bridge: the service's address or form, its client id, the address it returns to and the one-time state are decided in the bridge, and so is the token, which it stores and follows by making that service the one the lists are read from. The app opens redirect services in an in-app web view and catches the return to the redirect address the bridge named before that page loads; for Kitsu it shows the form page in the same web view, reads the email and password when the form button is pressed, never puts them in an address, and hands them back. AniList signs in with `response_type=code` and exchanges the code with its confidential client; MyAnimeList signs in with its public client and PKCE, exchanging the code and its one-time verifier for the token; Shikimori and Simkl return to an address the app catches, MangaBaka and AnimeOshi sign in through their own redirect flows, and Kitsu posts its in-app form fields to the bridge
- `auth.logout` `{provider?}` -> `{provider, status}` - one service's own sign-out, leaving every other signed-in service alone
- `profile.get` `{provider?}` -> `{provider, name, picture, href, error}` - the signed-in account's own name and picture, or `null` for each when nobody is signed in
- `search.query` `{query, type, provider}` -> `{provider, query, type, results}`
- `entry.get/update/add/delete` - entry management
- `entry.list` `{type, status?, provider?}` -> `{provider, type, status, results}` - the tracked list, fetched by malsync's own list classes
- `entry.find` `{title, type, url?, provider?}` -> `{provider, type, found, entry, rating, statusOptions, scoreOptions}` - a **read-only** lookup: the entry a title currently matches, or the entry named by `url` (a match the user picked by hand). It never adds a status, a progress or an entry, so a page that is merely opened cannot change the list
- `entry.meta` `{url, type, provider?}` -> `{url, type, meta}` - everything the site says about a title (description, statistics, other names, cast, related, recommendations, reviews, details), via malsync's `metaDataFactory`
- `track.auto` `{title, type, chapter, episode, provider}` - search, get/create entry, set progress, sync
- `settings.set/get` `{key, value}`; `settings.list` -> the settings held, credentials excluded
- Providers: anilist, mal, kitsu, simkl, shiki (alias shikimori), mangabaka, animeoshi
- Handshake: binary prints `READY:PORT` on stdout; app connects to that port
- **Only signing in changes which service is used.** `auth.exchange` and
  `auth.complete` set `syncMode` to that provider; every other call uses the
  configured one and must never write it. A missing `provider` must not fall
  back to `mal` and persist that - doing so once made saving progress look like
  being logged out
- The service process must keep both of its pipes drained for its whole life;
  see `code-thread-program`. The spawner's `READY` read used to close stdout,
  which killed the service mid-request and left the app waiting forever

## Workflows (release and CI are separate)

- **`ci.yml`** (push to `dev`) is pure CI: it composes the app and runs
  `flutter analyze` on every human push and never touches a release. Bot sync
  commits are skipped.
- **Tags are the record.** A release is a commit that carries a tag, so no
  branch is promoted and no branch has to sit on `dev`'s history.
- A **human release** is triggered when `dart/pubspec.yaml` names a version
  that has no tag yet. A **bot release** is a separate workflow and never moves
  the upstream pin. The **changelog is documentation only**: it records what
  shipped and decides nothing.
- **`pack.yml`** is the manual dispatcher: tick `linux` / `android` / `flatpak`,
  optionally name a `version` and a `ref`, and tick `replace` to overwrite that
  release's assets.
- **`release-bot.yml`** (daily) never moves the upstream pin. It releases only
  when that pin is a fork tag and the tracker submodule has newer commits: it
  stages the newer tracker in the run only, builds the sidecar and runs its
  checks, then commits the tracker pointer and the next build number and builds
  the app reusing that sidecar, tagging the result. A failed app build keeps
  that commit and records its line under the permanent `## Unreleased`; a
  successful one adds the versioned section in a separate commit after the tag
  exists, so a version never appears in the changelog without a tag.