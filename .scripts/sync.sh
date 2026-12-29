#!/usr/bin/env bash
# sync.sh - make .build/app match the overlay and the pins.
#
# Called by entry.sh before any Flutter command that needs the tree. It is a
# no-op when nothing changed, which is what keeps repeated `run` calls
# incremental: composing wipes the tree, and that would throw away .dart_tool
# and the cargokit (Rust) cache every time.
#
# The app tree is .build/app unless YR_BUILD_DIR names another one (concurrent
# builds). The core package is inside it at packages/mangayomi-core.
#
# Usage: sync.sh [linux|windows|macos|android]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# A concurrent build passes its own tree; the stamp lives inside it so each
# tree tracks its own state instead of sharing one.
OUT="${YR_BUILD_DIR:-$ROOT/.build/app}"
CORE_OUT="$OUT/packages/mangayomi-core"
STAMP="$OUT/.stamp"
TARGET="${1:-linux}"
SRC="$ROOT/dart/vendor/mangayomi"

mkdir -p "$ROOT/.build" "$(dirname "$OUT")"

# Ensure the fork submodule is checked out.
if [ ! -f "$SRC/pubspec.yaml" ]; then
  git -C "$ROOT" submodule update --init
fi

# Read a submodule HEAD from its gitdir without invoking git when possible,
# so an unchanged sync really is git-free.
submodule_head() {
  local path="$1" gitfile="$1/.git" gd dir head ref sha
  if [ -f "$gitfile" ]; then
    gd="$(sed -n 's/^gitdir: //p' "$gitfile")"
    if [ -n "$gd" ]; then
      dir="$(realpath -m "$path/$gd" 2>/dev/null || true)"
      if [ -n "$dir" ] && [ -f "$dir/HEAD" ]; then
        head="$(cat "$dir/HEAD")"
        case "$head" in
          ref:\ *)
            ref="${head#ref: }"
            if [ -f "$dir/$ref" ]; then cat "$dir/$ref"; return 0; fi
            if [ -f "$dir/packed-refs" ]; then
              sha="$(awk -v r="$ref" '$2==r {print $1; exit}' "$dir/packed-refs")"
              if [ -n "$sha" ]; then printf '%s\n' "$sha"; return 0; fi
            fi ;;
          *) printf '%s\n' "$head"; return 0 ;;
        esac
      fi
    fi
  elif [ -d "$gitfile" ] && [ -f "$gitfile/HEAD" ]; then
    head="$(cat "$gitfile/HEAD")"
    case "$head" in
      ref:\ *)
        ref="${head#ref: }"
        if [ -f "$gitfile/$ref" ]; then cat "$gitfile/$ref"; return 0; fi
        if [ -f "$gitfile/packed-refs" ]; then
          sha="$(awk -v r="$ref" '$2==r {print $1; exit}' "$gitfile/packed-refs")"
          if [ -n "$sha" ]; then printf '%s\n' "$sha"; return 0; fi
        fi ;;
      *) printf '%s\n' "$head"; return 0 ;;
    esac
  fi
  git -C "$path" rev-parse HEAD 2>/dev/null || echo unknown
}

pin="$(submodule_head "$SRC")"

# Hash the compose scripts and the whole overlay (including dart/core) so an
# edit or a removal is noticed without mtimes and without git.
scripts_hash="$(
  for f in "$ROOT/.scripts/build/compose.sh" "$ROOT/.scripts/build/core.sh" "$ROOT/.scripts/build/check-renames.sh"; do
    [ -f "$f" ] || continue
    printf '%s\n' "$(basename "$f")"
    sha256sum "$f"
  done | sha256sum | awk '{print $1}'
)"
overlay_hash="$(
  cd "$ROOT/dart" && find . -path './vendor' -prune -o -type f -print0 \
    | LC_ALL=C sort -z \
    | xargs -0 sha256sum \
    | sha256sum | awk '{print $1}'
)"

stamp_pin=""
stamp_scripts=""
stamp_overlay=""
if [ -f "$STAMP" ]; then
  stamp_pin="$(sed -n 1p "$STAMP")"
  stamp_scripts="$(awk '$1=="scripts"{print $2}' "$STAMP")"
  stamp_overlay="$(awk '$1=="overlay"{print $2}' "$STAMP")"
fi

up_to_date=0
if [ -f "$STAMP" ] && [ -f "$OUT/pubspec.yaml" ] && [ -f "$CORE_OUT/pubspec.yaml" ] \
    && [ "$stamp_pin" = "$pin" ] \
    && [ "$stamp_scripts" = "$scripts_hash" ] \
    && [ "$stamp_overlay" = "$overlay_hash" ]; then
  up_to_date=1
  echo "sync: tree up to date ($pin)"
fi

if [ "$up_to_date" = 0 ]; then
  full=0
  if [ ! -f "$STAMP" ] || [ ! -f "$OUT/pubspec.yaml" ] || [ ! -f "$CORE_OUT/pubspec.yaml" ] \
      || [ "$stamp_pin" != "$pin" ] \
      || [ "$stamp_scripts" != "$scripts_hash" ]; then
    full=1
  fi

  old_app_manifest=""
  old_core_manifest=""
  if [ -f "$OUT/pubspec.yaml" ]; then
    old_app_manifest="$(sha256sum "$OUT/pubspec.yaml" | awk '{print $1}')"
  fi
  if [ -f "$CORE_OUT/pubspec.yaml" ]; then
    old_core_manifest="$(sha256sum "$CORE_OUT/pubspec.yaml" | awk '{print $1}')"
  fi

  if [ "$full" = 1 ]; then
    echo "sync: composing $pin"
    "$ROOT/.scripts/build/compose.sh" "$OUT"
  else
    echo "sync: updating overlay ($pin)"
    "$ROOT/.scripts/build/compose.sh" --overlay-only "$OUT"
  fi

  new_app_manifest="$(sha256sum "$OUT/pubspec.yaml" | awk '{print $1}')"
  new_core_manifest="$(sha256sum "$CORE_OUT/pubspec.yaml" | awk '{print $1}')"
  app_manifest_changed=0
  core_manifest_changed=0
  [ "$old_app_manifest" = "$new_app_manifest" ] || app_manifest_changed=1
  [ "$old_core_manifest" = "$new_core_manifest" ] || core_manifest_changed=1

  if [ "$full" = 1 ]; then
    # A fresh tree needs its dependencies and the launcher icons regenerated.
    (
      cd "$OUT"
      flutter pub get
      dart pub get --directory=rust_builder/cargokit/build_tool
      dart run flutter_launcher_icons
    )
  else
    # Dependencies only need resolving when a manifest itself changed.
    if [ "$app_manifest_changed" = 1 ] || [ "$core_manifest_changed" = 1 ] \
        || [ ! -f "$OUT/pubspec.lock" ]; then
      (cd "$OUT" && flutter pub get)
    fi
  fi

  {
    printf '%s\n' "$pin"
    printf 'scripts %s\n' "$scripts_hash"
    printf 'overlay %s\n' "$overlay_hash"
  } > "$STAMP"
fi

# --- yuri-sync sidecar -----------------------------------------------------
# The tracker is compiled, not checked in: a fresh checkout has no desktop
# binary and no Android JS bundle. Build whichever one this target needs when
# it is missing or older than the tracker sources, so `entry.sh run` works
# straight from a clone. The build products stay in ts/dist and are reused.
TS_DIR="$ROOT/ts"
TS_OUT="$TS_DIR/dist"
if [ -n "${YR_ENSURE_TRACKER:-}" ]; then
  tracker_sources_newer_than() {
    [ ! -e "$1" ] && return 0
    [ -n "$(find "$TS_DIR/src" "$TS_DIR/vendor/malsync" \
      "$TS_DIR/build-ts.js" "$TS_DIR/build-node.js" \
      "$TS_DIR/package.json" "$TS_DIR/package-lock.json" \
      -type f -newer "$1" -print -quit 2>/dev/null)" ]
  }
  case "$TARGET" in
    windows) PKG_TARGET="node22-win-x64";   PKG_NAME="yuri-sync-win.exe" ;;
    macos)   PKG_TARGET="node22-macos-x64"; PKG_NAME="yuri-sync-macos" ;;
    android) PKG_TARGET="";                  PKG_NAME="" ;;
    *)       PKG_TARGET="node22-linux-x64"; PKG_NAME="yuri-sync-linux" ;;
  esac
  need_node_bundle=""
  tracker_sources_newer_than "$TS_OUT/nodejs-project/dist/src/server.js" &&
    need_node_bundle=1
  PKG_OUT=""
  need_pkg_binary=""
  if [ -n "$PKG_TARGET" ]; then
    PKG_OUT="$TS_OUT/binaries/$PKG_NAME"
    tracker_sources_newer_than "$PKG_OUT" && need_pkg_binary=1
  fi
  if [ -n "$need_node_bundle" ] || [ -n "$need_pkg_binary" ]; then
    if command -v npm >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
      if [ ! -d "$TS_DIR/node_modules" ] ||
        [ "$TS_DIR/package-lock.json" -nt "$TS_DIR/node_modules/.package-lock.json" ]; then
        echo "sync: installing tracker dependencies" >&2
        (cd "$TS_DIR" && npm ci --no-audit --no-fund)
      fi
      echo "sync: building the tracker bridge" >&2
      (cd "$TS_DIR" && npm run build >/dev/null)
      if [ -n "$need_node_bundle" ]; then
        (cd "$TS_DIR" && npm run build:node >/dev/null)
      fi
      if [ -n "$need_pkg_binary" ]; then
        mkdir -p "$TS_OUT/binaries"
        (cd "$TS_DIR" && ./node_modules/.bin/pkg --fallback-to-source \
          --targets "$PKG_TARGET" --output "$PKG_OUT" dist/src/server.js >/dev/null)
      fi
    else
      echo "warning: Node 20+ is needed to build the tracker bridge; tracking will be off" >&2
    fi
  fi
fi
# android has a pattern of its own: the desktop build cannot run on a phone, so
# it must not be resolved to the linux one. Nothing matches today, and a target
# with no binary simply ships none.
case "$TARGET" in
  windows) GLOB="*win*" ;;
  macos)   GLOB="*macos*" ;;
  android) GLOB="*android*" ;;
  *)       GLOB="*linux" ;;
esac
# The manifest lists the directory on every target, so it exists even when this
# build has no binary to put in it.
mkdir -p "$OUT/assets/yuri-sync"
PKG_BIN="$(ls "$ROOT"/ts/dist/binaries/$GLOB 2>/dev/null | head -1 || true)"
if [ -n "$PKG_BIN" ] && [ -f "$PKG_BIN" ]; then
  DEST="$OUT/assets/yuri-sync/yuri-sync"
  if [ ! -f "$DEST" ] || [ "$PKG_BIN" -nt "$DEST" ]; then
    cp "$PKG_BIN" "$DEST"
    chmod +x "$DEST"
  fi
else
  # Android runs the bundled JS server instead of a desktop executable.
  if [ "$TARGET" != "android" ]; then
    # The app still runs without it; only the tracker bridge is dead.
    echo "warning: no ts/dist/binaries binary matching $GLOB - the tracker bridge will not work" >&2
  fi
fi

# --- Android in-app Node tracker files -------------------------------------
# The phone cannot run a desktop executable; the APK carries the bundled JS
# server and malsync's locale file instead, and the app extracts them before
# starting the in-app runtime. The manifest marks these assets android-only, so
# copy them whenever they exist regardless of TARGET: `run` does not always
# name the device in its arguments and still selects the wrong target. Drop the
# previous copy first so a stale bundle never ships, and keep the asset
# directories present even when none exists.
NODE_SRC="$ROOT/ts/dist/nodejs-project"
NODE_DEST="$OUT/assets/yuri-sync/nodejs-project"
if [ -f "$NODE_SRC/dist/src/server.js" ]; then
  if [ -e "$NODE_DEST" ]; then
    rm -r "$NODE_DEST"
  fi
  mkdir -p "$NODE_DEST"
  cp -R "$NODE_SRC/." "$NODE_DEST/"
elif [ "$TARGET" = "android" ]; then
  echo "warning: no ts/dist/nodejs-project bundle - the tracker bridge will not work on android" >&2
fi
# The manifest names these directories on Android, so they must exist for any
# analysis or build; an empty directory ships no tracker and the app still runs.
mkdir -p "$NODE_DEST/dist/src" \
  "$NODE_DEST/vendor/malsync/assets/_locales/en"

# --- Android signing config ------------------------------------------------
# Written here, after any compose, because compose replaces android/.
if [ "$TARGET" = "android" ] && [ -n "${ANDROID_KEYSTORE_BASE64:-}" ]; then
  for n in ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do
    eval "v=\$$n"
    [ -n "$v" ] || { echo "error: missing $n" >&2; exit 1; }
  done
  printf '%s' "$ANDROID_KEYSTORE_BASE64" | tr -d '\n\r ' \
    | base64 --decode --ignore-garbage > "$OUT/android/app/yurireader.jks"
  test -s "$OUT/android/app/yurireader.jks"
  cat > "$OUT/android/key.properties" <<EOF
storePassword=$ANDROID_KEYSTORE_PASSWORD
keyPassword=$ANDROID_KEY_PASSWORD
keyAlias=$ANDROID_KEY_ALIAS
storeFile=yurireader.jks
EOF
fi
