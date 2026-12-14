#!/usr/bin/env bash
# core.sh - apply Yuri-Reader's core overlay and transforms to the nested
# mangayomi_core package inside the composed app tree.
#
# The business half of the fork lives in the nested submodule
# packages/mangayomi_core of dart/vendor/mangayomi. compose.sh copies that tree
# into <OUT>/packages/mangayomi_core; this script overlays dart/core/ onto it and
# rewrites the package literals, manifest, catalogues and extension version
# check the same way the old sibling package did.
#
# Usage:
#   core.sh compose [--overlay-only] CORE_DIR APP_DIR
# Env:
#   SRC=<fork app tree>   default: <repo>/dart/vendor/mangayomi
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="${SRC:-$ROOT/dart/vendor/mangayomi}"
CORE_OVERLAY="$ROOT/dart/core"
OVERLAY_LIST="$ROOT/.build/.overlay-core-files"

compose_core() {
  local overlay_only="$1" core_dir="$2" app_dir="$3"
  local src_core="$SRC/packages/mangayomi_core"
  local app_rel="../.."

  if [ -e "$CORE_OVERLAY/pubspec.yaml" ]; then
    echo "error: dart/core/pubspec.yaml is not allowed; the core manifest comes from the core package" >&2
    exit 1
  fi
  if [ ! -f "$core_dir/pubspec.yaml" ]; then
    echo "error: nested mangayomi_core tree not found at $core_dir" >&2
    echo "       run: git submodule update --init --recursive" >&2
    exit 1
  fi

  # On an overlay-only pass, a file dart/core/ used to provide but no longer
  # does must fall back to the fork's copy (with the core transforms applied
  # below), or disappear when the fork does not ship it.
  if [ "$overlay_only" = 1 ] && [ -f "$OVERLAY_LIST" ]; then
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      [ -e "$CORE_OVERLAY/$rel" ] && continue
      rm -f "$core_dir/$rel"
      if [ -f "$src_core/$rel" ]; then
        mkdir -p "$(dirname "$core_dir/$rel")"
        cp -a "$src_core/$rel" "$core_dir/$rel"
      fi
    done < "$OVERLAY_LIST"
  fi

  # --- core overlay --------------------------------------------------------
  if [ -d "$CORE_OVERLAY" ]; then
    rsync -a "$CORE_OVERLAY/." "$core_dir/"
  fi

  # --- Dart package literal / rust lib renames -----------------------------
  # Core keeps its own package:mangayomi_core imports; only the extension API
  # literals (which published extensions still spell package:mangayomi/) move
  # to the core package name. The extension-loader argument is itself that
  # literal, so protect it from the blanket rewrite across overlay-only passes.
  find "$core_dir" -name '*.dart' \
    ! -path '*/.dart_tool/*' ! -path '*/build/*' -print0 | xargs -0 -r sed -i \
    -e "s|\.replaceAll('package:mangayomi/', 'package:mangayomi_core/')|__YR_EXT_LOADER_LINE__|g" \
    -e 's|package:mangayomi/|package:mangayomi_core/|g' \
    -e 's/rust_lib_mangayomi/rust_lib_yuri_reader/g' \
    -e "s|__YR_EXT_LOADER_LINE__|.replaceAll('package:mangayomi/', 'package:mangayomi_core/')|g"

  local rust_files
  rust_files="$(grep -rIl \
    --exclude-dir=.git --exclude-dir=.dart_tool --exclude-dir=build \
    'rust_lib_mangayomi' "$core_dir" 2>/dev/null || true)"
  if [ -n "$rust_files" ]; then
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      sed -i 's/rust_lib_mangayomi/rust_lib_yuri_reader/g' "$f"
    done <<< "$rust_files"
  fi

  # --- core manifest rewrite ------------------------------------------------
  # The core package lives at <app>/packages/mangayomi_core, so the app root is
  # two levels up: the rust bridge dependency points at ../../rust_builder, and
  # any app-root-relative path override is rebased the same way. Git overrides
  # stay valid from anywhere.
  python3 - "$core_dir/pubspec.yaml" "$app_rel" <<'PYEOF'
import re
import sys

path, app_rel = sys.argv[1], sys.argv[2]
rel = f"{app_rel}/rust_builder"
lines = open(path).read().splitlines(keepends=True)

def indent_of(line):
    return len(line) - len(line.lstrip(' '))

def section_bounds(name):
    for i, line in enumerate(lines):
        if line.rstrip('\r\n') == f"{name}:":
            j = i + 1
            while j < len(lines):
                s = lines[j]
                if s.strip() and not s.lstrip().startswith('#') and indent_of(s) == 0:
                    break
                j += 1
            return i, j
    return None

def block_end(i, end):
    j = i + 1
    while j < end:
        s = lines[j]
        if not s.strip() or indent_of(s) <= 2:
            break
        j += 1
    return j

def rewrite_section(name, handler):
    global lines
    bounds = section_bounds(name)
    if not bounds:
        return
    start, end = bounds
    out = lines[:start + 1]
    i = start + 1
    while i < end:
        line = lines[i]
        m = re.match(r'^  ([A-Za-z0-9_]+):', line)
        if m:
            key = m.group(1)
            j = block_end(i, end)
            replacement = handler(key, lines[i:j])
            out.extend(replacement if replacement is not None else lines[i:j])
            i = j
        else:
            out.append(line)
            i += 1
    out.extend(lines[end:])
    lines = out

def deps_handler(key, block):
    if key in ('rust_lib_mangayomi', 'rust_lib_yuri_reader'):
        return [
            "  rust_lib_yuri_reader:\n",
            f"    path: {rel}\n",
        ]
    return None

def overrides_handler(key, block):
    if key in ('rust_lib_mangayomi', 'rust_lib_yuri_reader'):
        return [
            "  rust_lib_yuri_reader:\n",
            f"    path: {rel}\n",
        ]
    if key in ('flutter_inappwebview_windows', 'flutter_inappwebview_macos', 'volume_controller'):
        if any(re.match(r'^    git:\s*$', l) for l in block):
            return None
        out = []
        changed = False
        for l in block:
            m = re.match(r'^    path:\s*(\S.*?)\s*$', l)
            if m:
                p = m.group(1).strip().strip('"\'')
                if not p.startswith('/') and not p.startswith('../'):
                    l = f"    path: {app_rel}/{p}\n"
                    changed = True
            out.append(l)
        return out if changed else None
    return None

rewrite_section('dependencies', deps_handler)
rewrite_section('dependency_overrides', overrides_handler)
open(path, 'w').writelines(lines)
PYEOF
  if ! grep -q '^name: *mangayomi_core$' "$core_dir/pubspec.yaml" \
      || ! grep -q '^  rust_lib_yuri_reader:$' "$core_dir/pubspec.yaml" \
      || grep -q 'rust_lib_mangayomi' "$core_dir/pubspec.yaml"; then
    echo "error: core manifest rewrite did not produce the expected manifest" >&2
    exit 1
  fi

  # --- l10n brand rewrite ---------------------------------------------------
  if [ ! -d "$core_dir/lib/l10n" ]; then
    echo "error: no lib/l10n in the core tree" >&2
    exit 1
  fi
  if grep -rhi 'mangayomi' "$core_dir"/lib/l10n/*.arb | grep -q '://'; then
    echo "error: a catalogue string carries a URL containing the upstream brand" >&2
    echo "       rename that string by hand; it must not follow the brand" >&2
    exit 1
  fi
  find "$core_dir/lib/l10n" -type f \( -name "*.arb" -o -name "*.dart" \) -print0 \
    | xargs -0 sed -i \
      -e 's/mangayomi_core/__YR_CORE_PKG__/g' \
      -e 's/mangayomi/yurireader/g' \
      -e 's/Mangayomi/YuriReader/g' \
      -e 's/__YR_CORE_PKG__/mangayomi_core/g'

  # Material import moved to its own package in Flutter 3.47.
  find "$core_dir" -name '*.dart' \
    ! -path '*/.dart_tool/*' ! -path '*/build/*' -print0 | xargs -0 -r sed -i \
    -e 's|package:flutter/material\.dart|package:material_ui/material_ui.dart|g'

  # --- extension loader -----------------------------------------------------
  python3 - "$core_dir/lib/eval/dart/service.dart" <<'PYEOF'
import sys

path = sys.argv[1]
text = open(path).read()
if "replaceAll('package:mangayomi/', 'package:mangayomi_core/')" in text:
    sys.exit(0)
old = "source.sourceCode!.replaceAll('Client(source)', 'Client()'),"
new = ("source.sourceCode!\n"
       "          .replaceAll('package:mangayomi/', 'package:mangayomi_core/')\n"
       "          .replaceAll('Client(source)', 'Client()'),")
if old not in text:
    sys.exit("error: the extension loader no longer matches the import patch")
open(path, "w").write(text.replace(old, new, 1))
PYEOF

  # --- extension compatibility version -------------------------------------
  local base_version compat_file
  base_version="$(sed -n 's/^version: *\([0-9][0-9.]*\).*/\1/p' "$SRC/pubspec.yaml" | head -1)"
  if [ -z "$base_version" ]; then
    echo "error: cannot read the mangayomi version from $SRC/pubspec.yaml" >&2
    exit 1
  fi
  compat_file="$core_dir/lib/services/fetch_sources_list.dart"
  if [ "$(grep -c 'compareVersions(_mangayomiBaseVersion,' "$compat_file" || true)" -ge 2 ]; then
    : # already pointed at the composed version; the const below is refreshed
  elif [ "$(grep -c 'compareVersions(info.version,' "$compat_file" || true)" -ge 2 ]; then
    sed -i \
      -e "/^import 'package:package_info_plus\/package_info_plus.dart';\$/d" \
      -e "s|^  final info = await PackageInfo.fromPlatform();\$|  final info = (version: _mangayomiBaseVersion);|" \
      "$compat_file"
  elif [ "$(grep -c 'compareVersions(appVersion,' "$compat_file" || true)" -ge 2 ]; then
    sed -i \
      -e "/^import 'package:mangayomi_core\/utils\/app_version.dart';\$/d" \
      -e "/^import 'package:yuri_reader\/utils\/app_version.dart';\$/d" \
      -e "s/compareVersions(appVersion,/compareVersions(_mangayomiBaseVersion,/g" \
      "$compat_file"
  else
    echo "error: no known extension version comparison in fetch_sources_list.dart" >&2
    exit 1
  fi
  if grep -q '^const _mangayomiBaseVersion = ' "$compat_file"; then
    sed -i "s|^const _mangayomiBaseVersion = .*\$|const _mangayomiBaseVersion = '$base_version';|" \
      "$compat_file"
  else
    {
      echo ""
      echo "/// The mangayomi version this tree is built from. The extension index"
      echo "/// states the app version each extension needs, and the fork numbers"
      echo "/// itself on its own scale, which the index knows nothing about, so the"
      echo "/// compatibility check reads this instead. Set by .scripts/build/core.sh."
      echo "const _mangayomiBaseVersion = '$base_version';"
    } >> "$compat_file"
  fi
  if ! grep -q "^const _mangayomiBaseVersion = '$base_version';\$" "$compat_file" \
    || grep -q "PackageInfo.fromPlatform" "$compat_file" \
    || [ "$(grep -c 'compareVersions(_mangayomiBaseVersion,\|compareVersions(info.version,' "$compat_file")" -lt 2 ]; then
    echo "error: the extension compatibility patch no longer applies to fetch_sources_list.dart" >&2
    exit 1
  fi
  echo "extension compatibility version: $base_version"

  # Remember which files the core overlay supplied so a later overlay-only pass
  # can restore the fork copy for paths it no longer supplies.
  mkdir -p "$(dirname "$OVERLAY_LIST")"
  if [ -d "$CORE_OVERLAY" ]; then
    (cd "$CORE_OVERLAY" && find . -type f -print) > "$OVERLAY_LIST"
  else
    : > "$OVERLAY_LIST"
  fi

  echo "composed core: $core_dir"
}

case "${1:-}" in
  compose)
    shift
    overlay_only=0
    if [ "${1:-}" = "--overlay-only" ]; then
      overlay_only=1
      shift
    fi
    core_dir="${1:?usage: core.sh compose [--overlay-only] CORE_DIR APP_DIR}"
    app_dir="${2:?usage: core.sh compose [--overlay-only] CORE_DIR APP_DIR}"
    compose_core "$overlay_only" "$core_dir" "$app_dir"
    ;;
  *)
    echo "usage: core.sh compose [--overlay-only] CORE_DIR APP_DIR" >&2
    exit 2
    ;;
esac
