#!/usr/bin/env bash
# compose.sh - build the Yuri-Reader app tree from the fork + overlay.
#
# The Yuri-Reader repo no longer contains the mangayomi app tree. Instead:
#   dart/vendor/mangayomi  - upstream mangayomi submodule (pinned SHA), whose
#                            packages/mangayomi-core is a plain folder
#   dart/      - Yuri-Reader's app files (replace or add to upstream app)
#   dart/core/ - Yuri-Reader's core package files (mirror the core package root)
# This script combines them into one buildable app tree:
#   .build/app - yuri_reader app package, with mangayomi-core at
#                packages/mangayomi-core
#   1. copy the fork app tree, including packages/mangayomi-core
#   2. apply the fork's global renames to the app files only (package name,
#      rust lib, app id, binary names, display names) - matching exactly what
#      the fork renamed and what it deliberately left alone (runtime strings,
#      iOS/macOS)
#   3. apply the core transforms and dart/core/ overlay inside the nested core
#   4. overlay the app files (dart/** minus dart/core/** and dart/vendor/**)
#   5. verify the package rename boundary with check-renames.sh
#
# Usage: compose.sh [--overlay-only] [OUT_DIR]
#   (default: <repo>/.build/app; core is <OUT_DIR>/packages/mangayomi-core)
#   --overlay-only  re-apply the overlay onto a tree that is already prepared,
#                   keeping its build caches. The caller only uses this when the
#                   upstream pin and compose scripts have not moved.
# Env:   SRC=<fork app tree>    (default: <repo>/dart/vendor/mangayomi)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="${SRC:-$ROOT/dart/vendor/mangayomi}"
OVERLAY_ONLY=0
if [ "${1:-}" = "--overlay-only" ]; then OVERLAY_ONLY=1; shift; fi
OUT="${1:-$ROOT/.build/app}"
CORE_OUT="$OUT/packages/mangayomi-core"
# m_extension_server is upstream-owned: its Kotlin/Dart code carries protocol
# literals (e.g. __mangayomi_bridge_context__, |mangayomi-memo|,
# mangayomiMihonBridge) that the app and core Dart code match literally, so no
# rename pass may touch this package.
EXT_OUT="$OUT/packages/m_extension_server"

if [ ! -f "$SRC/pubspec.yaml" ]; then
  echo "error: upstream mangayomi not found at $SRC" >&2
  echo "       run: git submodule update --init" >&2
  exit 1
fi
if [ ! -f "$SRC/packages/mangayomi-core/pubspec.yaml" ]; then
  echo "error: core package missing under $SRC/packages/mangayomi-core" >&2
  echo "       run: git submodule update --init" >&2
  exit 1
fi

# Apply the same transforms to a single restored upstream file that the full
# passes apply to the whole tree.
transform_app_file() {
  local out="$1" rel="$2" f="$1/$2"
  [ -f "$f" ] || return 0
  case "$rel" in
    ios/*)
      case "$rel" in
        ios/Runner/Info.plist)
          sed -i -e 's/com\.mangayomi\.forked/com.mena.yurireader/g' \
            -e 's/com\.kodjodevf\.mangayomi/com.mena.yurireader/g' \
            -e 's/Mangayomi Forked/YuriReader/g' \
            -e 's/Mangayomi F/YuriReader/g' \
            -e 's/mangayomi forked/yurireader/g' \
            -e 's/mangayomi/yurireader/g' \
            -e 's/Mangayomi/YuriReader/g' \
            "$f" ;;
      esac
      return 0 ;;
    macos/*)
      case "$rel" in
        macos/Runner/Configs/AppInfo.xcconfig|macos/Runner/Info.plist)
          sed -i -e 's/com\.mangayomi\.forked/com.mena.yurireader/g' \
            -e 's/com\.kodjodevf\.mangayomi/com.mena.yurireader/g' \
            -e 's/Mangayomi Forked/YuriReader/g' \
            -e 's/Mangayomi F/YuriReader/g' \
            -e 's/mangayomi forked/yurireader/g' \
            -e 's/mangayomi/yurireader/g' \
            -e 's/Mangayomi/YuriReader/g' \
            "$f" ;;
      esac
      return 0 ;;
  esac
  case "$rel" in
    *.dart)
      if [ "$rel" != "lib/src/rust/frb_generated.io.dart" ]; then
        sed -i \
          -e 's|package:mangayomi/|package:yuri_reader/|g' \
          -e 's/rust_lib_mangayomi/rust_lib_yuri_reader/g' \
          "$f"
      fi ;;
  esac
  case "$(basename "$rel")" in
    *.gradle|*.xml|*.plist|*.xcconfig|*.rc|*.cpp|*.cc|*.yaml|*.json|*.sh|*.desktop|*.podspec|*.toml|*.lock|*.cmake|*.rs|*.go|*.kt|CMakeLists.txt)
      sed -i \
        -e 's/mangayomi_core/__YR_CORE_PKG__/g' \
        -e 's/mangayomi_sync/__YR_SYNC_PKG__/g' \
        -e 's/rust_lib_mangayomi/rust_lib_yuri_reader/g' \
        -e 's/com\.mangayomi\.forked/com.mena.yurireader/g' \
        -e 's/com\.kodjodevf\.mangayomi/com.mena.yurireader/g' \
        -e 's/mangayomi_rust/yuri_reader_rust/g' \
        -e 's/Mangayomi Forked/YuriReader/g' \
        -e 's/Mangayomi F/YuriReader/g' \
        -e 's/mangayomi forked/yurireader/g' \
        -e 's/mangayomi/yurireader/g' \
        -e 's/Mangayomi/YuriReader/g' \
        -e 's/__YR_CORE_PKG__/mangayomi_core/g' \
        -e 's/__YR_SYNC_PKG__/mangayomi_sync/g' \
        "$f" ;;
  esac
  if [ "$rel" = "windows/runner/Runner.rc" ]; then
    sed -i \
      -e 's/VALUE "FileDescription", "yurireader"/VALUE "FileDescription", "YuriReader"/' \
      -e 's/VALUE "ProductName", "yurireader"/VALUE "ProductName", "YuriReader"/' \
      "$f"
  fi
}

if [ "$OVERLAY_ONLY" = 0 ]; then
rm -rf "$OUT"
mkdir -p "$OUT"

# Copy the fork tree, excluding build artifacts and compiler caches. The fork
# checkout may have been built in place, and copying its .dart_tool/build into
# the composed tree makes CMake find a cache whose recorded source directory
# still points at the fork checkout.
rsync -a \
  --exclude='.dart_tool/' \
  --exclude='build/' \
  --exclude='.flutter-plugins' \
  --exclude='.flutter-plugins-dependencies' \
  --exclude='.packages' \
  --exclude='ephemeral/' \
  --exclude='.cxx/' \
  --exclude='.gradle/' \
  --exclude='.last_build_id' \
  --exclude='GeneratedPluginRegistrant.*' \
  --exclude='Generated.xcconfig' \
  --exclude='flutter_export_environment.sh' \
  --exclude='local.properties' \
  --exclude='libisar.*' \
  --exclude='isar.dll' \
  "$SRC/" "$OUT/"

# --- Pass 1: Dart files - package + rust lib renames only -------------------
# The fork renamed imports (package:mangayomi/ -> package:yuri_reader/) and the
# rust lib name everywhere, but KEPT runtime strings in Dart code (user-data
# paths, URL schemes, display text, github URLs). package:mangayomi_core/ is
# another package and must not be rewritten. The core tree has its own pass
# below and is skipped here.
find "$OUT" -name "*.dart" \
  ! -path "$OUT/lib/src/rust/frb_generated.io.dart" \
  ! -path "$CORE_OUT/*" \
  ! -path "$EXT_OUT/*" \
  -print0 | xargs -0 sed -i \
    -e 's|package:mangayomi/|package:yuri_reader/|g' \
    -e 's/rust_lib_mangayomi/rust_lib_yuri_reader/g'

# --- Pass 2: platform / config files - full rename set ----------------------
# The fork renamed app id, binary names, display names and rust symbols in
# platform configs. Files the fork left untouched (iOS/macOS project files,
# stale bindings) are excluded so the composed tree matches the fork exactly.
find "$OUT" -type f \
  \( -name "*.gradle" -o -name "*.xml" -o -name "*.plist" -o -name "*.xcconfig" \
     -o -name "*.rc" -o -name "*.cpp" -o -name "*.cc" -o -name "*.yaml" \
     -o -name "*.json" -o -name "*.sh" -o -name "*.desktop" -o -name "*.podspec" \
     -o -name "*.toml" -o -name "*.lock" -o -name "*.cmake" -o -name "*.rs" \
     -o -name "*.go" -o -name "*.kt" -o -name "CMakeLists.txt" \) \
  ! -path "$OUT/ios/*" \
  ! -path "$OUT/macos/*" \
  ! -path "$CORE_OUT/*" \
  ! -path "$EXT_OUT/*" \
  -print0 | xargs -0 sed -i \
    -e 's/mangayomi_core/__YR_CORE_PKG__/g' \
    -e 's/mangayomi_sync/__YR_SYNC_PKG__/g' \
    -e 's/rust_lib_mangayomi/rust_lib_yuri_reader/g' \
    -e 's/com\.mangayomi\.forked/com.mena.yurireader/g' \
    -e 's/com\.kodjodevf\.mangayomi/com.mena.yurireader/g' \
    -e 's/mangayomi_rust/yuri_reader_rust/g' \
    -e 's/Mangayomi Forked/YuriReader/g' \
    -e 's/Mangayomi F/YuriReader/g' \
    -e 's/mangayomi forked/yurireader/g' \
    -e 's/mangayomi/yurireader/g' \
    -e 's/Mangayomi/YuriReader/g' \
    -e 's/__YR_CORE_PKG__/mangayomi_core/g' \
    -e 's/__YR_SYNC_PKG__/mangayomi_sync/g'

# ios/macos display-name files (the fork renamed these, kept the rest as-is)
sed -i -e 's/com\.mangayomi\.forked/com.mena.yurireader/g' \
  -e 's/com\.kodjodevf\.mangayomi/com.mena.yurireader/g' \
  -e 's/Mangayomi Forked/YuriReader/g' -e 's/Mangayomi F/YuriReader/g' \
  -e 's/mangayomi forked/yurireader/g' \
  -e 's/mangayomi/yurireader/g' -e 's/Mangayomi/YuriReader/g' \
  "$OUT/ios/Runner/Info.plist" \
  "$OUT/macos/Runner/Configs/AppInfo.xcconfig" \
  "$OUT/macos/Runner/Info.plist"

# Windows version block: the display strings above went through the lowercase
# rename, so the executable's properties read "yurireader" while every other
# platform reads "YuriReader". Only these two lines are display text;
# InternalName and OriginalFilename name the file itself and stay lowercase,
# as does the binary name the build produces.
RC_FILE="$OUT/windows/runner/Runner.rc"
sed -i \
  -e 's/VALUE "FileDescription", "yurireader"/VALUE "FileDescription", "YuriReader"/' \
  -e 's/VALUE "ProductName", "yurireader"/VALUE "ProductName", "YuriReader"/' \
  "$RC_FILE"
if [ "$(grep -c 'VALUE "\(FileDescription\|ProductName\)", "YuriReader"' "$RC_FILE")" -ne 2 ]; then
  echo "error: the windows version block no longer carries the display brand" >&2
  exit 1
fi

# --- directory / file renames ----------------------------------------------
# The package directory has been named both ways across upstream revisions.
ANDROID_PKG=""
for p in "com/kodjodevf/mangayomi" "com/mangayomi/forked"; do
  if [ -d "$OUT/android/app/src/main/kotlin/$p" ]; then ANDROID_PKG="$p"; break; fi
done
if [ -z "$ANDROID_PKG" ]; then
  echo "error: no known android package directory in the upstream tree" >&2
  exit 1
fi
mkdir -p "$OUT/android/app/src/main/kotlin/com/mena"
mv "$OUT/android/app/src/main/kotlin/$ANDROID_PKG" \
   "$OUT/android/app/src/main/kotlin/com/mena/yurireader"
mv "$OUT/linux/mangayomi.desktop" "$OUT/linux/yurireader.desktop"
mv "$OUT/rust_builder/ios/rust_lib_mangayomi.podspec" \
   "$OUT/rust_builder/ios/rust_lib_yuri_reader.podspec"
mv "$OUT/rust_builder/macos/rust_lib_mangayomi.podspec" \
   "$OUT/rust_builder/macos/rust_lib_yuri_reader.podspec"
fi  # end full composition

# --- core package ----------------------------------------------------------
# The fork's packages/mangayomi-core is copied with the app tree; apply the
# core overlay and transforms to it in place. On an overlay-only pass this also
# restores fork copies for core overlay files that were removed.
if [ "$OVERLAY_ONLY" = 1 ]; then
  "$ROOT/.scripts/build/core.sh" compose --overlay-only "$CORE_OUT" "$OUT"
else
  "$ROOT/.scripts/build/core.sh" compose "$CORE_OUT" "$OUT"
fi

# --- bridge custom files ---------------------------------------------------
# On an overlay-only pass, files the previous overlay put in the tree that no
# longer exist here have to go, or they keep compiling as if they were ours.
# If the path exists in the upstream tree, put that version back instead of
# deleting it, with the same transforms the full pass applies.
if [ "$OVERLAY_ONLY" = 1 ] && [ -f "$ROOT/.build/.overlay-files" ]; then
  while IFS= read -r rel; do
    case "$rel" in ./core/*) continue ;; esac
    [ -e "$ROOT/dart/$rel" ] && continue
    clean="${rel#./}"
    rm -f "$OUT/$clean"
    if [ -e "$SRC/$clean" ] && [ ! -d "$SRC/$clean" ]; then
      mkdir -p "$(dirname "$OUT/$clean")"
      cp -a "$SRC/$clean" "$OUT/$clean"
      transform_app_file "$OUT" "$clean"
    fi
  done < "$ROOT/.build/.overlay-files"
fi
rsync -a --exclude '/vendor' --exclude '/core' "$ROOT/dart/." "$OUT/"

# --- removed upstream files ------------------------------------------------
# Files the fork deleted. Upstream still ships most of them, and the copy at the
# top of this script would put them back, so a tree built from scratch kept a
# screen nothing opens. Each path goes here, and so does the part file generated
# for it, which belongs to a library that is no longer in the tree; a leftover
# part is a compile error rather than dead code.
for rel in \
  lib/models/tracker_library_cache.dart \
  lib/modules/manga/detail/providers/track_state_providers.dart \
  lib/modules/manga/detail/widgets/tracker_search_widget.dart \
  lib/modules/manga/detail/widgets/tracker_widget.dart \
  lib/modules/manga/detail/widgets/tracking_menu.dart \
  lib/modules/more/settings/track/manage_trackers/manage_trackers.dart \
  lib/modules/more/settings/track/manage_trackers/tracking_detail.dart \
  lib/modules/tracker_library/tracker_item_card.dart \
  lib/modules/tracker_library/tracker_library_card.dart \
  lib/modules/tracker_library/tracker_library_screen.dart \
  lib/modules/tracker_library/tracker_library_section.dart \
  lib/modules/tracker_library/tracker_section_screen.dart \
  lib/modules/widgets/tracker_account_avatar.dart \
  lib/repositories/tracker_library_cache_repository.dart \
  lib/services/trackers/anilist.dart \
  lib/services/trackers/base_tracker.dart \
  lib/services/trackers/expiring_oauth_tracker.dart \
  lib/services/trackers/kitsu.dart \
  lib/services/trackers/local_tracker.dart \
  lib/services/trackers/malsync.dart \
  lib/services/trackers/myanimelist.dart \
  lib/services/trackers/simkl.dart \
  lib/services/trackers/tracker_account.dart \
  lib/services/trackers/trakt_tv.dart \
  test/repositories/tracker_library_cache_repository_test.dart \
  test/services/simkl_endpoints_test.dart \
  test/services/tracker_account_test.dart \
  test/services/trackers/local_tracker_test.dart \
  ; do
  rm -f "$OUT/$rel" "$OUT/${rel%.dart}.g.dart"
done

(cd "$ROOT/dart" && find . -type f ! -path './vendor/*' ! -path './core/*' -print) \
  > "$ROOT/.build/.overlay-files"

# --- app version -----------------------------------------------------------
# The About screen, the update dialog, the crash report and the error report
# read lib/utils/app_version.dart, which upstream vendors with its own
# numbering (1.0.0-alpha). Ours is the version: line in dart/pubspec.yaml, the
# same one the overlay just put in the composed manifest, so it is rewritten
# here on every pass - an overlay-only pass included, or a version bump keeps
# reporting upstream's. Runs after the overlay so a fork copy cannot undo it.
APP_VERSION_LINE="$(sed -n 's/^version: *//p' "$ROOT/dart/pubspec.yaml" | head -1)"
if [ -z "$APP_VERSION_LINE" ]; then
  echo "error: cannot read the version from $ROOT/dart/pubspec.yaml" >&2
  exit 1
fi
APP_VERSION="${APP_VERSION_LINE%%+*}"
APP_BUILD="${APP_VERSION_LINE#"$APP_VERSION"}"
APP_BUILD="${APP_BUILD#+}"
APP_BUILD="${APP_BUILD:-0}"
case "$APP_BUILD" in
  *[!0-9]*)
    echo "error: build number '$APP_BUILD' in $ROOT/dart/pubspec.yaml is not a number" >&2
    exit 1
    ;;
esac
APP_VERSION_FILE="$OUT/lib/utils/app_version.dart"
if [ ! -f "$APP_VERSION_FILE" ]; then
  echo "error: no lib/utils/app_version.dart in the composed tree" >&2
  exit 1
fi
sed -i \
  -e "s|^const String appVersion = .*\$|const String appVersion = '$APP_VERSION';|" \
  -e "s|^const String appBuild = .*\$|const String appBuild = '$APP_BUILD';|" \
  "$APP_VERSION_FILE"
if ! grep -qx "const String appVersion = '$APP_VERSION';" "$APP_VERSION_FILE" \
  || ! grep -qx "const String appBuild = '$APP_BUILD';" "$APP_VERSION_FILE"; then
  echo "error: the app version constants in app_version.dart are gone" >&2
  exit 1
fi
echo "app version: $APP_VERSION+$APP_BUILD"

# Flutter 3.47 deprecated package:flutter/material.dart in favour of its own
# package. The tree predates that move, and the SDK this builds with does not,
# so the import is rewritten once here rather than in every file.
find "$OUT" -name '*.dart' -print0 | xargs -0 sed -i \
  -e 's|package:flutter/material\.dart|package:material_ui/material_ui.dart|g'

# --- package rename boundary ------------------------------------------------
# The app tree must never import the old mangayomi package, and the core tree
# must keep its own imports; check-renames.sh owns that check.
CHECK_RENAMES="$ROOT/.scripts/build/check-renames.sh"
if [ -f "$CHECK_RENAMES" ]; then
  bash "$CHECK_RENAMES" "$OUT" "$CORE_OUT"
else
  echo "warning: $CHECK_RENAMES not found; skipping rename check" >&2
fi

echo "composed: $OUT"