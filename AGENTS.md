# Yuri-Reader

DO NOT EDIT `dart/vendor/mangayomi/**` or `ts/vendor/malsync/**`. IF there is a bug is because of them, do NOT edit them, do NOT include the fix only in this program. Report them exactly as: "there is a upstream bug in mangayomi/malsync: [short description]."

## What this project is (3 parts)

1. **mangayomi part** - upstream app (submodule `dart/vendor/mangayomi`). 
2. **malsync part** - upstream tracker service (submodule `ts/vendor/malsync`)
3. **my bridge part** - `dart/` + `ts/`:
   - `dart/` - my dart bridge, **compiled with mangayomi** (overlaid onto the
     mangayomi tree at compose time; mangayomi submodule at `dart/vendor/`)
   - `ts/` - my ts bridge, **compiled with malsync** (imports it at build;
     malsync submodule at `ts/vendor/`)

## Device-only settings

Any setting listed in `_deviceLocalSettingsKeys` (`sync_change_collector.dart`) does not sync and is device-only. Its settings row must show the suffix `(This device only)` (`this_device_only`). The same-device Mangayomi import is the one restore exception: it keeps the backup's `jrePath`, `extensionServerPath` and `androidProxyServer` so the relocated extension server works.

## Build
All Flutter commands go through one entry point, which prepares `.build/app`
first and only when the overlay or the upstream pin changed:
```bash
./entry.sh run                 # run with hot reload
./entry.sh build linux --debug # debug bundle
./entry.sh pub get             # any Flutter command works
.\entry.ps1 run                # Windows PowerShell, same arguments
```
- **Do not build a release locally.** It takes too long. For dev testing, use debug build mode.
- `./entry.sh --simulate-prebuild dart` prepares the composed tree and stops
  before compiling, so `.build/app` can be read exactly as the compiler would
  see it.
- `./entry.sh --concurrent <command>` builds in
  `/tmp/yurireader-build-<timestamp>-<random>/.build/app` with its own data
  folder, so several agents can run the app at once. That folder belongs to the
  agent that created it: delete it when you are done, never touch another
  agent's.
- `flutter clean` is refused by the entry point: it deletes the Rust build cache and forces a full rebuild.
- for android, either do `run`, or if `build` explicit declare the architecture.

Requirements, per platform: Flutter stable and Rust installed through **rustup**
(the plugin builder calls `rustup`; a distro cargo fails). Linux also needs
`clang cmake ninja-build pkg-config libgtk-3-dev libwebkit2gtk-4.1-dev
libsoup-3.0-dev libsecret-1-dev libepoxy-dev libmpv-dev patchelf`. Windows needs
Visual Studio 2022 with the C++ desktop workload and Git for Windows. macOS needs
Xcode with command line tools and CocoaPods. Android builds need SDK 36 and JDK 17.
Node 20+ is only needed when rebuilding the tracker sidecar.

## Commit convention

The subject line is **only** the code below without a free-text summary. 
The description goes in the body, after the first line. Read commit history if you did not understand.

| Code | Use for |
|------|---------|
| `DevYYYYMMDDnnn` | code development |
| `FixYYYYMMDDnnn` | bug fixes |
| `BotYYYYMMDDnnn` | bot sync commits, incrementing per same-day run |
| `PrYYYYMMDDnnn`| pull requests merged |
| `docs` | documentation updates |
| `chore` | everything else, but only small changes |

- `YYYYMMDD` is the **development day**, not the commit day: work developed on
  0513 is `Dev20260513000` even when committed later. Except PrYYYYMMDDnnn, which 
  is date that PR is merged. All PRs should be stashed and merged.
- `nnn` increments per day, starting at `000`. The counter for Dev, Fix, etc., use seperate counters instead of the same counter in a single day. 
- `chore` covers only small changes: no new function, no bug fix, no doc
  update. A new workflow or script counts as a new function, so it is `Dev`.
- A commit that mixes a fix and a feature is two commits, not one.


## Changelog

`CHANGELOG.md` lists the newest entry first. A human entry is a dated section
under `## Unreleased`, with its items grouped as `#### Added`, `#### Changed`
or `#### Fixed`. The bot adds its own dated version section below
`## Unreleased`, holding a `#### Bot` item with the tracker commits it synced;
it never touches the app engine, so its line names the tracker only.

- Newest on top; human entries use `#### Added` / `#### Changed` / `#### Fixed`
- The bot adds its entry (version + date + `#### Bot` + the tracker sync line)

## Version scheme

- **Commits do NOT bump the version.** A human change adds its entry under
  `## Unreleased` (newest on top, `### [YYYY-MM-DD]`) and is committed without
  a version bump; `ci.yml` then builds but creates no release. A release
  happens when `dart/pubspec.yaml` names a version that has no tag: the tag is
  the record, and the changelog is documentation only.
- Each bot update bumps only the last place: `0.1.0` -> `0.1.0+1` -> `0.1.0+2`
- The bot never moves the upstream pin and never renames a released section. A
  bot release commits the tracker pointer and the next build number; a failed
  app build records its line under `## Unreleased`, a successful one adds a
  `## Version X` section in a separate commit after the tag exists
- Do not change the version, only add under `## Unreleased`, unless explicit approved 
  to move to the next version.

### Cutting a release

Order matters, because any push to `dev` releases a version that has no tag
yet. A version number on `dev` is therefore a loaded gun: it fires on the
next push by anyone.

1. A human-requested release can ship whatever pin `dev` currently has, tagged
   upstream or not. The tag requirement is only the bot sync gate: the bot
   never moves the pin onto a commit that is not an upstream tag, so it waits
   for that tag before syncing. It never blocks a human release.
2. Then one push carries the whole decision: the new version in
   `dart/pubspec.yaml`, the pin (moved only if intended), and the tracker
   pointer if it has moved. Pushing them separately releases nothing, or
   releases the wrong combination.
3. `## Unreleased` stays at the top and holds the entries not yet released; a
   released version gets its own `## Version X` section below it, never above
   it and never in place of the Unreleased heading.
4. Never bump the version "ready for later". A number on `dev` with no tag yet
   is a release waiting to happen, not a plan.

## Before pushing
`dart analyze` on the composed tree is the fast gate: `./entry.sh analyze`.
`flutter clean` - it throws away the Rust build cache. Avoid it to reduce build time.
Changes with `./AGENTS.md`,`./README.md` or must not be pushed without human approval.

