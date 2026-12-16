#!/usr/bin/env bash
# check-renames.sh - verify the renamed package layout of composed Dart trees.
#
# Usage: check-renames.sh <app_dir> [core_dir]
#   core_dir defaults to <app_dir>/packages/mangayomi-core.
#
# Checks:
#   1. app pubspec name is yuri_reader, core pubspec name is mangayomi_core.
#      The app depends on mangayomi_core by a local path pointing at the
#      supplied core directory (never git).
#      The core depends on the Rust plugin as rust_lib_yuri_reader by local path.
#   2. No Dart source in either tree contains package:mangayomi/ except the
#      intentional extension-API literals inside lib/eval/dart/service.dart
#      (in either tree). No file in either tree contains package:yuri_reader_core.
#   3. Core Dart sources never import package:mangayomi/ or package:yuri_reader/.
#   4. Every package:yuri_reader/ import resolves under app lib/, and every
#      package:mangayomi_core/ import resolves under core lib/, as a .dart file.
#      The extension API literal bridge_lib.dart has no real file and is allowed
#      to remain unresolved in both trees.
#
# Generated directories (.git, .dart_tool, build, .gradle, Pods, DerivedData,
# ephemeral) are not source and are skipped. Dart directive URIs that cannot be
# resolved statically (they contain $ or template/glob characters) are reported
# as skipped lines and are not treated as violations.
set -euo pipefail

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: $0 <app_dir> [core_dir]" >&2
  exit 2
fi

APP="$1"
CORE="${2:-$APP/packages/mangayomi-core}"

for pair in "app:$APP" "core:$CORE"; do
  name="${pair%%:*}"
  dir="${pair#*:}"
  if [ ! -d "$dir" ]; then
    echo "error: $name directory not found: $dir" >&2
    exit 2
  fi
  if [ ! -f "$dir/pubspec.yaml" ]; then
    echo "error: $name pubspec.yaml not found: $dir/pubspec.yaml" >&2
    exit 2
  fi
done

python3 - "$APP" "$CORE" <<'PYEOF'
import os
import re
import sys
from pathlib import Path

app = Path(sys.argv[1]).resolve()
core = Path(sys.argv[2]).resolve()

violations = []
skips = []

EXCLUDE_DIRS = {
    ".git",
    ".dart_tool",
    "build",
    ".gradle",
    "Pods",
    "DerivedData",
    "ephemeral",
}


def add_violation(msg):
    violations.append(msg)


def rel(path, root):
    return path.relative_to(root).as_posix()


def display(path, root):
    label = "app" if root == app else "core"
    return f"{label}/{rel(path, root)}"


def iter_files(root):
    exclude = None
    for other in (app, core):
        if other != root:
            try:
                if other.is_relative_to(root):
                    exclude = other
                    break
            except AttributeError:
                if str(other).startswith(str(root) + os.sep):
                    exclude = other
                    break
    for dirpath, dirnames, filenames in os.walk(root):
        if exclude is not None:
            dirnames[:] = [
                d
                for d in dirnames
                if d not in EXCLUDE_DIRS and (Path(dirpath) / d).resolve() != exclude
            ]
        else:
            dirnames[:] = [d for d in dirnames if d not in EXCLUDE_DIRS]
        dirnames.sort()
        for filename in sorted(filenames):
            yield Path(dirpath) / filename


def read_text(path):
    try:
        data = path.read_bytes()
    except OSError as exc:
        add_violation(f"{path}: cannot read file: {exc}")
        return None
    if b"\0" in data[:4096]:
        return None
    return data.decode("utf-8", errors="replace")


def strip_comment(line):
    out = []
    quote = None
    i = 0
    while i < len(line):
        ch = line[i]
        if quote:
            out.append(ch)
            if ch == "\\" and quote == '"' and i + 1 < len(line):
                out.append(line[i + 1])
                i += 1
            elif ch == quote:
                quote = None
        else:
            if ch in ("'", '"'):
                quote = ch
                out.append(ch)
            elif ch == "#":
                break
            else:
                out.append(ch)
        i += 1
    return "".join(out).rstrip()


def unquote(value):
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
        return value[1:-1]
    return value


def split_key_value(text):
    if ":" not in text:
        return None, None
    key, value = text.split(":", 1)
    return key.strip(), value.strip()


def parse_manifest(path):
    text = read_text(path)
    if text is None:
        return {}, {}
    top = {}
    sections = {}
    current = None
    for raw in text.splitlines():
        line = strip_comment(raw)
        if not line.strip():
            continue
        expanded = line.replace("\t", "  ")
        indent = len(expanded) - len(expanded.lstrip(" "))
        content = expanded.strip()
        if indent == 0:
            key, value = split_key_value(content)
            if key is None:
                current = None
                continue
            top[key] = unquote(value)
            if value == "":
                current = key
                sections.setdefault(current, [])
            else:
                current = None
        elif current is not None:
            sections[current].append((indent, content))
    return top, sections


def parse_entries(lines):
    entries = {}
    if not lines:
        return entries
    base = min(indent for indent, _ in lines)
    current_key = None
    for indent, text in lines:
        if indent == base:
            key, value = split_key_value(text)
            if key is None:
                continue
            entries[key] = {"value": unquote(value), "lines": [text]}
            current_key = key
        elif indent > base and current_key is not None:
            entries[current_key]["lines"].append(text)
    return entries


def entry_map(entry):
    mapping = {}
    if entry.get("value"):
        key, value = split_key_value(entry["value"])
        if key:
            mapping[key] = unquote(value)
    for line in entry["lines"][1:]:
        key, value = split_key_value(line)
        if key:
            mapping[key] = unquote(value)
    return mapping


def check_manifests():
    app_top, app_sections = parse_manifest(app / "pubspec.yaml")
    core_top, core_sections = parse_manifest(core / "pubspec.yaml")

    if app_top.get("name") != "yuri_reader":
        add_violation(
            f"app manifest package name is '{app_top.get('name', '')}', expected 'yuri_reader'"
        )
    if core_top.get("name") != "mangayomi_core":
        add_violation(
            f"core manifest package name is '{core_top.get('name', '')}', expected 'mangayomi_core'"
        )

    app_dep_sections = ("dependencies", "dependency_overrides", "dev_dependencies")
    app_deps = parse_entries(app_sections.get("dependencies", []))
    if "mangayomi_core" not in app_deps:
        add_violation(
            "app manifest does not declare dependency 'mangayomi_core' with a local path"
        )
    else:
        em = entry_map(app_deps["mangayomi_core"])
        dep_path = em.get("path")
        if not dep_path:
            add_violation(
                "app manifest dependency 'mangayomi_core' must use a local path pointing to the core directory"
            )
        elif (app / dep_path).resolve() != core:
            add_violation(
                f"app manifest dependency 'mangayomi_core' path '{dep_path}' must resolve to supplied core directory"
            )
        if "git" in em:
            add_violation("app manifest dependency 'mangayomi_core' must not use git")

    for section in app_dep_sections:
        entries = parse_entries(app_sections.get(section, []))
        if "mangayomi_core" in entries:
            em = entry_map(entries["mangayomi_core"])
            if "git" in em or "url" in em:
                add_violation(
                    f"app manifest {section} declares 'mangayomi_core' as a git dependency"
                )
            if section != "dependencies":
                override_path = em.get("path")
                if override_path is not None and (app / override_path).resolve() != core:
                    add_violation(
                        f"app manifest {section} overrides 'mangayomi_core' with a path not pointing to the core directory"
                    )

    core_sections_all = ("dependencies", "dependency_overrides", "dev_dependencies")
    for section in core_sections_all:
        entries = parse_entries(core_sections.get(section, []))
        if "rust_lib_mangayomi" in entries:
            add_violation(
                f"core manifest {section} still uses old Rust plugin name 'rust_lib_mangayomi'"
            )

    core_deps = parse_entries(core_sections.get("dependencies", []))
    if "rust_lib_yuri_reader" not in core_deps:
        add_violation(
            "core manifest does not depend on Rust plugin 'rust_lib_yuri_reader'"
        )
    else:
        em = entry_map(core_deps["rust_lib_yuri_reader"])
        if not em.get("path"):
            add_violation(
                "core manifest dependency 'rust_lib_yuri_reader' must use a local path"
            )
        if "git" in em or "url" in em:
            add_violation(
                "core manifest dependency 'rust_lib_yuri_reader' must be local, not git"
            )

    for section in ("dependency_overrides", "dev_dependencies"):
        entries = parse_entries(core_sections.get(section, []))
        if "rust_lib_yuri_reader" in entries:
            em = entry_map(entries["rust_lib_yuri_reader"])
            if "git" in em or "url" in em:
                add_violation(
                    f"core manifest {section} declares 'rust_lib_yuri_reader' as git"
                )


def check_old_package_literals():
    token = "package:mangayomi/"
    allowed_literals = (
        "package:mangayomi/bridge_lib.dart",
        "package:mangayomi/",
    )
    for root in (app, core):
        for path in iter_files(root):
            if path.suffix != ".dart":
                continue
            text = read_text(path)
            if text is None:
                continue
            allowed = rel(path, root) == "lib/eval/dart/service.dart"
            for lineno, line in enumerate(text.splitlines(), 1):
                check_line = line
                if allowed:
                    for literal in allowed_literals:
                        for quote in ("'", '"'):
                            check_line = check_line.replace(
                                f"{quote}{literal}{quote}", ""
                            )
                if token in check_line:
                    add_violation(
                        f"{display(path, root)}:{lineno}: forbidden '{token}' occurrence"
                    )


def check_wrong_package_name():
    needle = "package:yuri_reader_core"
    for root in (app, core):
        for path in iter_files(root):
            text = read_text(path)
            if text is None:
                continue
            for lineno, line in enumerate(text.splitlines(), 1):
                if needle in line:
                    add_violation(
                        f"{display(path, root)}:{lineno}: forbidden '{needle}' occurrence"
                    )


def strip_line_comment(line):
    out = []
    quote = None
    i = 0
    while i < len(line):
        ch = line[i]
        if quote:
            out.append(ch)
            if ch == "\\" and quote == '"' and i + 1 < len(line):
                out.append(line[i + 1])
                i += 1
            elif ch == quote:
                quote = None
        else:
            if ch in ("'", '"'):
                quote = ch
                out.append(ch)
            elif ch == "/" and i + 1 < len(line) and line[i + 1] == "/":
                break
            else:
                out.append(ch)
        i += 1
    return "".join(out)


directive_re = re.compile(r"^\s*(?:import|export|part)\b")
uri_re = re.compile(r"""['"]([^'"]+)['"]""")


def check_directives():
    core_roots = (core,)
    for root in (app, core):
        for path in iter_files(root):
            if path.suffix != ".dart":
                continue
            text = read_text(path)
            if text is None:
                continue
            shown = display(path, root)
            for lineno, raw_line in enumerate(text.splitlines(), 1):
                line = strip_line_comment(raw_line)
                if not directive_re.match(line):
                    continue
                for uri in uri_re.findall(line):
                    if root in core_roots and (
                        uri.startswith("package:mangayomi/")
                        or uri.startswith("package:yuri_reader/")
                    ):
                        add_violation(
                            f"{shown}:{lineno}: forbidden import '{uri}'"
                        )
                        continue
                    if uri.startswith("package:yuri_reader/"):
                        check_package_uri(
                            shown,
                            app,
                            "yuri_reader",
                            lineno,
                            uri,
                        )
                    elif uri.startswith("package:mangayomi_core/"):
                        check_package_uri(
                            shown,
                            core,
                            "mangayomi_core",
                            lineno,
                            uri,
                        )


def check_package_uri(shown, target_root, package, lineno, uri):
    rest = uri.split("/", 1)[1]
    if rest == "bridge_lib.dart":
        skips.append(
            f"skip: {shown}:{lineno}: intentional extension API literal '{uri}'"
        )
        return
    if any(ch in rest for ch in ("$", "{", "}", "*", "\\")) or not rest:
        skips.append(
            f"skip: {shown}:{lineno}: cannot resolve dynamic package URI '{uri}'"
        )
        return
    if rest.startswith("/"):
        add_violation(
            f"{shown}:{lineno}: package URI '{uri}' is not relative to lib"
        )
        return
    lib_dir = (target_root / "lib").resolve()
    target = (target_root / "lib" / rest).resolve()
    try:
        inside = target.is_relative_to(lib_dir)
    except AttributeError:
        inside = str(target).startswith(str(lib_dir) + os.sep)
    if not inside:
        add_violation(
            f"{shown}:{lineno}: package URI '{uri}' escapes {package} lib/"
        )
        return
    if not rest.endswith(".dart") or not target.is_file():
        add_violation(
            f"{shown}:{lineno}: package URI '{uri}' does not resolve to "
            f"{package} lib/{rest}"
        )


check_manifests()
check_old_package_literals()
check_wrong_package_name()
check_directives()

for skip in skips:
    print(skip)
for violation in violations:
    print(f"error: {violation}", file=sys.stderr)

if violations:
    print(f"check-renames: {len(violations)} violation(s)", file=sys.stderr)
    sys.exit(1)

print("check-renames: clean")
PYEOF
