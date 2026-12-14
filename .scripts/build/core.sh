#!/usr/bin/env bash
# core.sh - compose the mangayomi_core package tree.
#
# The business half of the fork lives in a separate package. Its pin is the
# mangayomi_core git dependency of the vendored fork manifest. The package tree
# is rebuilt from the local bare mirror into staging, then swapped into place,
# so a removed overlay file always exposes the upstream file underneath.
#
# Usage:
#   core.sh pin                       print "<ref> <url>" from fork pubspec
#   core.sh resolve                   resolve ref -> full SHA, write .build/core.state
#   core.sh compose [--overlay-only] CORE_DIR APP_DIR
# Env:
#   SRC=<fork app tree>               default: <repo>/dart/vendor/mangayomi
#   CORE_REF, CORE_SHA                skip resolution when already known
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="${SRC:-$ROOT/dart/vendor/mangayomi}"
MIRROR="$ROOT/.build/cache/mangayomi-core.git"
STATE="$ROOT/.build/core.state"

# Read the mangayomi_core git url/ref from the fork manifest without YAML
# dependencies. The dependency block is shallow and fixed by the fork.
read_pin() {
  python3 - "$SRC/pubspec.yaml" <<'PYEOF'
import re
import sys

path = sys.argv[1]
lines = open(path).read().splitlines()
url = ref = None
for i, line in enumerate(lines):
    if re.match(r'^  mangayomi_core:\s*$', line):
        for sub in lines[i + 1:]:
            if not sub.strip() or sub.lstrip().startswith('#'):
                continue
            if len(sub) - len(sub.lstrip(' ')) <= 2:
                break
            m = re.match(r'^\s+url:\s*(\S+)', sub)
            if m:
                url = m.group(1)
            m = re.match(r'^\s+ref:\s*(\S+)', sub)
            if m:
                ref = m.group(1)
        break
if not url or not ref:
    sys.exit("error: mangayomi_core git dependency with url/ref not found in " + path)
print(f"{ref} {url}")
PYEOF
}

resolve_pin() {
  local ref url state_ref state_sha sha resolved
  read -r ref url < <(read_pin)
  mkdir -p "$(dirname "$MIRROR")" "$ROOT/.build"
  if [ ! -d "$MIRROR" ]; then
    echo "core: cloning $url" >&2
    git clone --bare "$url" "$MIRROR" >&2
  fi
  state_ref=""
  state_sha=""
  if [ -f "$STATE" ]; then
    state_ref="$(awk '$1=="ref"{print $2}' "$STATE")"
    state_sha="$(awk '$1=="sha"{print $2}' "$STATE")"
  fi
  sha=""
  # Reuse the recorded SHA if the ref still matches and the object is local.
  # The mirror is only asked to fetch when the object is missing.
  if [ -n "$state_ref" ] && [ "$state_ref" = "$ref" ] && [ -n "$state_sha" ] \
      && git -C "$MIRROR" cat-file -e "${state_sha}^{commit}" 2>/dev/null; then
    sha="$state_sha"
  fi
  if [ -z "$sha" ] && git -C "$MIRROR" rev-parse --verify --quiet "${ref}^{commit}" >/dev/null 2>&1; then
    sha="$(git -C "$MIRROR" rev-parse --verify "${ref}^{commit}")"
  fi
  if [ -z "$sha" ]; then
    echo "core: fetching $ref from $url" >&2
    git -C "$MIRROR" fetch --tags --force "$url" \
      '+refs/tags/*:refs/tags/*' '+refs/heads/*:refs/heads/*' >&2 || true
    if git -C "$MIRROR" rev-parse --verify --quiet "${ref}^{commit}" >/dev/null 2>&1; then
      sha="$(git -C "$MIRROR" rev-parse --verify "${ref}^{commit}")"
    elif [[ "$ref" =~ ^[0-9a-f]{40}$ ]]; then
      git -C "$MIRROR" fetch "$url" "$ref" >&2
      sha="$(git -C "$MIRROR" rev-parse --verify "${ref}^{commit}")"
    fi
  fi
  if [ -z "$sha" ]; then
    echo "error: cannot resolve core ref '$ref' in $MIRROR" >&2
    exit 1
  fi
  resolved="$(mktemp "${STATE}.XXXXXX")"
  printf 'ref %s\nsha %s\n' "$ref" "$sha" > "$resolved"
  if [ ! -f "$STATE" ] || ! cmp -s "$resolved" "$STATE"; then
    mv "$resolved" "$STATE"
  else
    rm -f "$resolved"
  fi
  printf '%s %s\n' "$ref" "$sha"
}

compose_core() {
  local overlay_only="$1" core_dir="$2" app_dir="$3"
  local stage old sha ref app_base

  if [ -e "$ROOT/dart/core/pubspec.yaml" ]; then
    echo "error: dart/core/pubspec.yaml is not allowed; the core manifest comes from the core package" >&2
    exit 1
  fi

  if [ -n "${CORE_SHA:-}" ]; then
    ref="${CORE_REF:-}"
    sha="$CORE_SHA"
  else
    read -r ref sha < <(resolve_pin)
  fi
  if [ -z "$sha" ]; then
    echo "error: core SHA not resolved" >&2
    exit 1
  fi
  if [ ! -d "$MIRROR" ] || ! git -C "$MIRROR" cat-file -e "${sha}^{commit}" 2>/dev/null; then
    read -r ref sha < <(resolve_pin)
  fi

  mkdir -p "$(dirname "$core_dir")"
  stage="${core_dir}.staging.$$"
  old="${core_dir}.old.$$"
  cleanup() { rm -rf "$stage" "$old"; }
  trap cleanup EXIT
  rm -rf "$stage" "$old"
  mkdir -p "$stage"

  git -C "$MIRROR" archive "$sha" | tar -x -C "$stage"
  if [ ! -f "$stage/pubspec.yaml" ]; then
    echo "error: core archive $sha has no pubspec.yaml" >&2
    exit 1
  fi

  # --- core overlay --------------------------------------------------------
  if [ -d "$ROOT/dart/core" ]; then
    if [ -e "$ROOT/dart/core/pubspec.yaml" ]; then
      echo "error: dart/core/pubspec.yaml is not allowed; the core manifest comes from the core package" >&2
      exit 1
    fi
    rsync -a "$ROOT/dart/core/." "$stage/"
  fi

  # --- Dart package literal / rust lib renames -----------------------------
  # Core keeps its own package:mangayomi_core imports; only the extension API
  # literals (which published extensions still spell package:mangayomi/) move
  # to the core package name.
  find "$stage" -name '*.dart' -print0 | xargs -0 sed -i \
    -e 's|package:mangayomi/|package:mangayomi_core/|g' \
    -e 's/rust_lib_mangayomi/rust_lib_yuri_reader/g'

  local rust_files
  rust_files="$(grep -rIl 'rust_lib_mangayomi' "$stage" 2>/dev/null || true)"
  if [ -n "$rust_files" ]; then
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      sed -i 's/rust_lib_mangayomi/rust_lib_yuri_reader/g' "$f"
    done <<< "$rust_files"
  fi

  # --- core manifest rewrite ------------------------------------------------
  # The core tree is a sibling of the composed app tree, so its rust bridge
  # dependency points at ../<app>/rust_builder, and any relative path override
  # is rebased the same way. Git overrides stay valid from anywhere.
  app_base="$(basename "$app_dir")"
  python3 - "$stage/pubspec.yaml" "$app_base" <<'PYEOF'
import re
import sys

path, app_base = sys.argv[1], sys.argv[2]
rel = f"../{app_base}"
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
            f"    path: {rel}/rust_builder\n",
        ]
    return None

def overrides_handler(key, block):
    if key in ('rust_lib_mangayomi', 'rust_lib_yuri_reader'):
        return [
            "  rust_lib_yuri_reader:\n",
            f"    path: {rel}/rust_builder\n",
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
                    l = f"    path: {rel}/{p}\n"
                    changed = True
            out.append(l)
        return out if changed else None
    return None

rewrite_section('dependencies', deps_handler)
rewrite_section('dependency_overrides', overrides_handler)
open(path, 'w').writelines(lines)
PYEOF
  if ! grep -q '^name: *mangayomi_core$' "$stage/pubspec.yaml" \
      || ! grep -q '^  rust_lib_yuri_reader:$' "$stage/pubspec.yaml"; then
    echo "error: core manifest rewrite did not produce the expected manifest" >&2
    exit 1
  fi

  # --- l10n brand rewrite ---------------------------------------------------
  if [ ! -d "$stage/lib/l10n" ]; then
    echo "error: no lib/l10n in the core tree" >&2
    exit 1
  fi
  if grep -rhi 'mangayomi' "$stage"/lib/l10n/*.arb | grep -q '://'; then
    echo "error: a catalogue string carries a URL containing the upstream brand" >&2
    echo "       rename that string by hand; it must not follow the brand" >&2
    exit 1
  fi
  find "$stage/lib/l10n" -type f \( -name "*.arb" -o -name "*.dart" \) -print0 \
    | xargs -0 sed -i \
      -e 's/mangayomi_core/__YR_CORE_PKG__/g' \
      -e 's/mangayomi/yurireader/g' \
      -e 's/Mangayomi/YuriReader/g' \
      -e 's/__YR_CORE_PKG__/mangayomi_core/g'

  # Material import moved to its own package in Flutter 3.47.
  find "$stage" -name '*.dart' -print0 | xargs -0 sed -i \
    -e 's|package:flutter/material\.dart|package:material_ui/material_ui.dart|g'

  # --- extension loader -----------------------------------------------------
  python3 - "$stage/lib/eval/dart/service.dart" <<'PYEOF'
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
  compat_file="$stage/lib/services/fetch_sources_list.dart"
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

  # Keep the standalone package config and lock across overlay-only rebuilds.
  if [ "$overlay_only" = 1 ] && [ -d "$core_dir" ]; then
    local f
    for f in .dart_tool pubspec.lock .flutter-plugins .flutter-plugins-dependencies; do
      if [ -e "$core_dir/$f" ]; then
        rm -rf "$stage/$f"
        cp -a "$core_dir/$f" "$stage/$f"
      fi
    done
  fi

  if [ -e "$core_dir" ]; then
    mv "$core_dir" "$old"
  fi
  mv "$stage" "$core_dir"
  rm -rf "$old"
  trap - EXIT
  echo "composed core: $core_dir"
}

case "${1:-}" in
  pin)
    read_pin
    ;;
  resolve)
    resolve_pin
    ;;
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
    echo "usage: core.sh pin | resolve | compose [--overlay-only] CORE_DIR APP_DIR" >&2
    exit 2
    ;;
esac
