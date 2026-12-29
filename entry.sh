#!/usr/bin/env bash
# entry.sh - run any Flutter command against this fork's composed app tree.
#
# Usage: ./entry.sh <flutter command> [flutter arguments...]
#
#   ./entry.sh run                  flutter run
#   ./entry.sh run -d linux         flutter run -d linux (hot reload)
#   ./entry.sh build linux --debug  flutter build linux --debug
#   ./entry.sh build apk --release  signed when the keystore secrets are set
#   ./entry.sh pub get              flutter pub get
#   ./entry.sh analyze | test | drive | attach
#   ./entry.sh --simulate-prebuild dart
#                                   prepare the composed tree and stop before
#                                   the compiler runs
#   ./entry.sh --concurrent run     build and run in a private tree under /tmp,
#                                   so several agents can work at once
#
# Every argument is Flutter's own; nothing here invents flags. The tree is
# prepared first (see .scripts/sync.sh), and only when it actually changed.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$ROOT/.build/app"

# --concurrent <flutter command>: build into a private tree under /tmp so
# several agents can run the app at the same time. The folder carries the time
# and a short random tail, and the creation itself is the uniqueness check, so
# two agents starting in the same second still land apart.
CONCURRENT=""
if [ "${1:-}" = "--concurrent" ]; then
  shift
  if [ -n "${YR_BUILD_DIR:-}" ]; then
    CONCURRENT=1
  else
    base="/tmp/yurireader-build-$(date -u +%Y%m%d-%H%M%S)"
    for _ in 1 2 3 4 5; do
      cand="$base-$(od -An -tx1 -N3 /dev/urandom | tr -d ' \n')"
      if mkdir "$cand" 2>/dev/null; then
        CONCURRENT=1
        export YR_BUILD_DIR="$cand/.build/app"
        export YR_DATA_DIR="$cand/data"
        mkdir -p "$YR_BUILD_DIR"
        echo "entry: concurrent build at $YR_BUILD_DIR"
        break
      fi
    done
    if [ -z "$CONCURRENT" ]; then
      echo "error: could not create a concurrent build folder under /tmp" >&2
      exit 1
    fi
  fi
  OUT="${YR_BUILD_DIR:-$OUT}"
fi

usage() {
  sed -n '2,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

SIMULATE=""
case "${1:-}" in
  --simulate-prebuild)
    case "${2:-dart}" in
      dart) SIMULATE=1 ;;
      ts)
        # The tracker side compiles in place; its merged tree is ts/dist.
        echo "--simulate-prebuild ts: the tracker compiles in place, its output is ts/dist" >&2
        exit 1 ;;
      *)
        echo "usage: ./entry.sh --simulate-prebuild [dart]" >&2
        exit 2 ;;
    esac ;;
esac

case "${1:-}" in
  ""|help|-h|--help) usage; exit 0 ;;
  clean)
    echo "refusing: flutter clean deletes the Rust build cache and forces a full rebuild." >&2
    echo "use ./entry.sh build <target> --debug, or delete .build/app if you really mean it." >&2
    exit 1 ;;
esac

# Commands that do not touch the app tree: run them untouched, no sync cost.
case "$1" in
  --version|doctor|devices|config|channel|upgrade|create|precache|emulators)
    exec flutter "$@" ;;
esac

# Which platform the arguments target, for the sidecar binary and the keystore.
args=" $* "
case "$args" in
  *apk*|*appbundle*|*aar*) TARGET="android" ;;
  *windows*) TARGET="windows" ;;
  *macos*)   TARGET="macos" ;;
  *linux*)   TARGET="linux" ;;
  *)
    case "$(uname -s)" in
      Darwin) TARGET="macos" ;;
      MINGW*|MSYS*|CYGWIN*) TARGET="windows" ;;
      *) TARGET="linux" ;;
    esac ;;
esac

MODE="debug"
case "$args" in
  *--release*) MODE="release" ;;
  *--profile*) MODE="profile" ;;
esac

# Building, running or otherwise preparing the app also needs the tracker
# bridge; when its output is missing, sync.sh builds it from the tracker
# sources. Only tree-reading commands such as analyze and pub get skip it.
case "${1:-}" in
  analyze|pub|dart|--simulate-prebuild) ;;
  *) export YR_ENSURE_TRACKER=1 ;;
esac

# One command at a time in this checkout: preparing the tree wipes it, so a
# second command starting while the first builds would delete the files it is
# building from. The lock covers the whole command, and it is re-taken through
# flock so that helper processes started by the build (the Android bridge, for
# one) do not inherit it and hold it after their parent is gone.
#
# `run` holds the lock for as long as the app stays open, which is the whole
# point of `run` and also means a check started from another terminal waits an
# hour for a session that may never end. A read-only command therefore waits
# briefly and then works on the tree already composed, instead of blocking.
# The pre-build simulation only wants the tree the compiler would read. It
# waits briefly for the checkout, and when a `run` session holds it for as long
# as the app stays open, it reports the tree that is already composed instead of
# blocking for an hour.
if [ -n "$SIMULATE" ] && [ -z "$CONCURRENT" ] && [ -z "${YR_CHECKOUT_LOCKED:-}" ]; then
  export YR_CHECKOUT_LOCKED=1
  if ! flock -w 15 -o "$ROOT/.build.lock" "$0" --simulate-prebuild; then
    echo "entry: a session holds the checkout lock; the tree stands as composed" >&2
    echo "dart pre-build files are generated at $OUT"
  fi
  exit 0
fi

if [ -z "$CONCURRENT" ] && [ -z "${YR_CHECKOUT_LOCKED:-}" ]; then
  export YR_CHECKOUT_LOCKED=1
  case "$1" in
    analyze|test)
      if ! flock -w 15 -o "$ROOT/.build.lock" "$0" "$@"; then
        echo "entry: a session holds the checkout lock; checking the tree as it stands" >&2
        cd "$OUT" && exec flutter "$@"
      fi ;;
    *)
      exec flock -w 3600 -o "$ROOT/.build.lock" "$0" "$@" ;;
  esac
fi

"$ROOT/.scripts/sync.sh" "$TARGET"
# A concurrent run gets its own data and config folders, so two instances do
# not fight over the library database. The dependency caches stay shared.
if [ -n "$CONCURRENT" ] && [ -n "${YR_DATA_DIR:-}" ]; then
  export XDG_DATA_HOME="$YR_DATA_DIR/share"
  export XDG_CONFIG_HOME="$YR_DATA_DIR/config"
  mkdir -p "$XDG_DATA_HOME" "$XDG_CONFIG_HOME"
fi
if [ -n "$SIMULATE" ]; then
  echo "dart pre-build files are generated at $OUT"
  exit 0
fi
cd "$OUT"
if [ "$1" = "build" ]; then
  flutter "$@"
  "$ROOT/.scripts/post_build.sh" "$TARGET" "$MODE"
else
  exec flutter "$@"
fi
