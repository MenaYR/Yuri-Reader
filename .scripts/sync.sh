#!/usr/bin/env bash
# sync.sh - make .build/app and .build/core match the overlay and the pins.
#
# Called by entry.sh before any Flutter command that needs the trees. It is a
# no-op when nothing changed, which is what keeps repeated `run` calls
# incremental: composing wipes the trees, and that would throw away .dart_tool
# and the cargokit (Rust) cache every time.
#
# The app tree is .build/app unless YR_BUILD_DIR names another one (concurrent
# builds); the core tree is always its sibling named core.
#
# Usage: sync.sh [linux|windows|macos|android]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# A concurrent build passes its own tree; the stamp lives inside it so each
# tree tracks its own state instead of sharing one.
OUT="${YR_BUILD_DIR:-$ROOT/.build/app}"
CORE_OUT="$(dirname "$OUT")/core"
STAMP="$OUT/.stamp"
CORE_STATE="$ROOT/.build/core.state"
TARGET="${1:-linux}"
SRC="$ROOT/dart/vendor/mangayomi"

mkdir -p "$ROOT/.build" "$(dirname "$OUT")"

# Read the submodule HEAD from its gitdir without invoking git when possible,
# so an unchanged sync really is git-free.
submodule_head() {
  local gitfile="$SRC/.git" gd dir head ref
  if [ -f "$gitfile" ]; then
    gd="$(sed -n 's/^gitdir: //p' "$gitfile")"
    if [ -n "$gd" ]; then
      dir="$(realpath -m "$SRC/$gd" 2>/dev/null || true)"
      if [ -n "$dir" ] && [ -f "$dir/HEAD" ]; then
        head="$(cat "$dir/HEAD")"
        case "$head" in
          ref:\ *)
            ref="${head#ref: }"
            if [ -f "$dir/$ref" ]; then cat "$dir/$ref"; return 0; fi ;;
          *) printf '%s\n' "$head"; return 0 ;;
        esac
      fi
    fi
  elif [ -d "$gitfile" ] && [ -f "$gitfile/HEAD" ]; then
    head="$(cat "$gitfile/HEAD")"
    case "$head" in
      ref:\ *)
        ref="${head#ref: }"
        if [ -f "$gitfile/$ref" ]; then cat "$gitfile/$ref"; return 0; fi ;;
      *) printf '%s\n' "$head"; return 0 ;;
    esac
  fi
  git -C "$SRC" rev-parse HEAD 2>/dev/null || echo unknown
}

pin="$(submodule_head)"

# The core pin comes from the fork's own manifest: mangayomi_core git ref.
core_pin="$("$ROOT/.scripts/build/core.sh" pin)"
read -r core_ref core_url <<< "$core_pin"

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
stamp_core_ref=""
stamp_core_sha=""
stamp_scripts=""
stamp_overlay=""
if [ -f "$STAMP" ]; then
  stamp_pin="$(sed -n 1p "$STAMP")"
  stamp_core_ref="$(awk '$1=="core"{print $2}' "$STAMP")"
  stamp_core_sha="$(awk '$1=="core"{print $3}' "$STAMP")"
  stamp_scripts="$(awk '$1=="scripts"{print $2}' "$STAMP")"
  stamp_overlay="$(awk '$1=="overlay"{print $2}' "$STAMP")"
fi

state_ref=""
state_sha=""
if [ -f "$CORE_STATE" ]; then
  state_ref="$(awk '$1=="ref"{print $2}' "$CORE_STATE")"
  state_sha="$(awk '$1=="sha"{print $2}' "$CORE_STATE")"
fi

up_to_date=0
if [ -f "$STAMP" ] && [ -f "$OUT/pubspec.yaml" ] && [ -f "$CORE_OUT/pubspec.yaml" ] \
    && [ "$stamp_pin" = "$pin" ] \
    && [ "$stamp_core_ref" = "$core_ref" ] && [ -n "$stamp_core_sha" ] \
    && [ "$state_ref" = "$core_ref" ] && [ "$state_sha" = "$stamp_core_sha" ] \
    && [ "$stamp_scripts" = "$scripts_hash" ] \
    && [ "$stamp_overlay" = "$overlay_hash" ]; then
  up_to_date=1
  echo "sync: tree up to date ($pin, core $core_ref ${stamp_core_sha:0:12})"
fi

if [ "$up_to_date" = 0 ]; then
  # Resolve the core SHA when the manifest ref changed or the recorded state
  # does not match it; otherwise reuse .build/core.state.
  core_sha=""
  if [ -n "$state_sha" ] && [ "$state_ref" = "$core_ref" ]; then
    core_sha="$state_sha"
  else
    resolved="$("$ROOT/.scripts/build/core.sh" resolve)"
    read -r resolved_ref core_sha <<< "$resolved"
    core_ref="$resolved_ref"
  fi

  full=0
  if [ ! -f "$STAMP" ] || [ ! -f "$OUT/pubspec.yaml" ] || [ ! -f "$CORE_OUT/pubspec.yaml" ] \
      || [ "$stamp_pin" != "$pin" ] \
      || [ "$stamp_core_ref" != "$core_ref" ] \
      || [ "$stamp_core_sha" != "$core_sha" ] \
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
    echo "sync: composing $pin (core $core_ref ${core_sha:0:12})"
    CORE_REF="$core_ref" CORE_SHA="$core_sha" "$ROOT/.scripts/build/compose.sh" "$OUT"
  else
    echo "sync: updating overlay ($pin, core $core_ref ${core_sha:0:12})"
    CORE_REF="$core_ref" CORE_SHA="$core_sha" "$ROOT/.scripts/build/compose.sh" --overlay-only "$OUT"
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
    (cd "$CORE_OUT" && flutter pub get)
  else
    # Dependencies only need resolving when the manifest itself changed.
    if [ "$app_manifest_changed" = 1 ] || [ ! -f "$OUT/pubspec.lock" ]; then
      (cd "$OUT" && flutter pub get)
    fi
    if [ "$core_manifest_changed" = 1 ] || [ ! -f "$CORE_OUT/.dart_tool/package_config.json" ]; then
      (cd "$CORE_OUT" && flutter pub get)
    fi
  fi

  {
    printf '%s\n' "$pin"
    printf 'core %s %s\n' "$core_ref" "$core_sha"
    printf 'scripts %s\n' "$scripts_hash"
    printf 'overlay %s\n' "$overlay_hash"
  } > "$STAMP"
fi

# --- yuri-sync sidecar -----------------------------------------------------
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
  # The app still runs without it; only the tracker bridge is dead.
  echo "warning: no ts/dist/binaries binary matching $GLOB - the tracker bridge will not work" >&2
fi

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
