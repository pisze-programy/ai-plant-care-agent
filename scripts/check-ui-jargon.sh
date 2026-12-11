#!/usr/bin/env bash
set -euo pipefail

# Savia Consumer UI Zero-Jargon Guardrail
# Scans SwiftUI views, Localizable.xcstrings, and consumer copy directories
# (ignoring #if DEBUG files/blocks, tests, backend, and docs) for banned
# developer jargon. Exits non-zero on any leak.

python3 - "$@" <<'PYEOF'
import json
import os
import re
import sys
from pathlib import Path

explicit_targets = sys.argv[1:]

BANNED_JARGON_REGEX = re.compile(
    r"(?<![a-z0-9_])(?:"
    r"gemini"
    r"|hydrogen"
    r"|flash-lite"
    r"|gpt-(?:[a-z0-9._-]+)?"
    r"|thinking:\s*\w+"
    r"|crons?"
    r"|zod"
    r"|alt-text"
    r"|zero.replay"
    r"|tool.receipts?"
    r"|dossier"
    r"|siblings?"
    r"|clinical.memory"
    r"|subagent"
    r"|web_search(?:[a-z0-9_]*)?"
    r"|inspect_image"
    r"|act_\d+"
    r"|img_\d+"
    r"|plt_\d+"
    r"|feature.flags?"
    r"|storekit"
    r"|exif"
    r"|\d+\s*kb"
    r"|auto-parsed"
    r"|auto-applied"
    r"|read-only"
    r")(?![a-z0-9_])",
    re.IGNORECASE,
)

EXCLUDED_DIRS = {
    ".git", ".build", ".swiftpm", "DerivedData", "node_modules",
    "backend", "docs", "evals", "scripts", ".github", "Preview Content",
}


def is_excluded_path(path: Path) -> bool:
    parts = path.parts
    for part in parts:
        if part in EXCLUDED_DIRS:
            return True
        if part.endswith("Tests") or part.endswith("UITests"):
            return True
        if part.lower() in {"debug", "previews", "fixtures"}:
            return True
    name_lower = path.name.lower()
    if "debug" in name_lower and path.suffix == ".swift":
        return True
    if "tests" in name_lower and path.suffix == ".swift":
        return True
    return False


def is_consumer_swift_path(path: Path, explicit: bool) -> bool:
    if path.suffix != ".swift":
        return False
    if explicit:
        return not is_excluded_path(path)
    if is_excluded_path(path):
        return False
    norm = path.as_posix()
    # Scan iOS app target, Feature packages, DesignSystem, and CoreNotifications copy.
    if norm.startswith("ios/"):
        return True
    if norm.startswith("Packages/"):
        parts = path.parts
        if len(parts) >= 2:
            pkg = parts[1]
            if pkg.endswith("Feature") or pkg in {"DesignSystem", "CoreNotifications"}:
                return True
    return False


def is_localization_file(path: Path, explicit: bool) -> bool:
    if path.suffix not in {".xcstrings", ".strings", ".stringsdict"}:
        return False
    if is_excluded_path(path):
        return False
    if explicit:
        return True
    norm = path.as_posix()
    return norm.startswith("ios/") or norm.startswith("Packages/")


def strip_debug_blocks(source: str) -> str:
    """Remove #if DEBUG ... (#else keeps release branch) ... #endif blocks, preserving line count."""
    out_lines: list[str] = []
    # Stack entries: (is_debug_if, skipping_active)
    stack: list[tuple[bool, bool]] = []

    for line in source.splitlines():
        stripped = line.strip()
        if re.match(r"^#if\b", stripped):
            is_debug = bool(re.match(r"^#if\s+DEBUG\b", stripped))
            parent_skip = any(s[1] for s in stack)
            stack.append((is_debug, parent_skip or is_debug))
            out_lines.append("")
            continue
        if re.match(r"^#elseif\b", stripped):
            if stack:
                was_debug, _ = stack.pop()
                parent_skip = any(s[1] for s in stack)
                is_debug_branch = bool(re.match(r"^#elseif\s+DEBUG\b", stripped))
                stack.append((was_debug or is_debug_branch, parent_skip or is_debug_branch))
            out_lines.append("")
            continue
        if re.match(r"^#else\b", stripped):
            if stack:
                is_debug, _ = stack.pop()
                parent_skip = any(s[1] for s in stack)
                # Flip branch: if it was #if DEBUG, the #else branch IS release code.
                stack.append((is_debug, parent_skip or (not is_debug)))
            out_lines.append("")
            continue
        if re.match(r"^#endif\b", stripped):
            if stack:
                stack.pop()
            out_lines.append("")
            continue

        if any(s[1] for s in stack):
            out_lines.append("")
        else:
            out_lines.append(line)

    return "\n".join(out_lines)


def extract_swift_string_literals(source: str) -> list[tuple[int, str]]:
    """Extract string literals from Swift code while ignoring comments."""
    cleaned = strip_debug_blocks(source)
    literals: list[tuple[int, str]] = []
    i = 0
    n = len(cleaned)
    line_no = 1

    while i < n:
        ch = cleaned[i]
        if ch == "\n":
            line_no += 1
            i += 1
            continue

        # Single-line comment
        if ch == "/" and i + 1 < n and cleaned[i + 1] == "/":
            while i < n and cleaned[i] != "\n":
                i += 1
            continue

        # Multi-line comment (handles nesting)
        if ch == "/" and i + 1 < n and cleaned[i + 1] == "*":
            depth = 1
            i += 2
            while i < n and depth > 0:
                if cleaned[i] == "\n":
                    line_no += 1
                if cleaned[i] == "/" and i + 1 < n and cleaned[i + 1] == "*":
                    depth += 1
                    i += 2
                elif cleaned[i] == "*" and i + 1 < n and cleaned[i + 1] == "/":
                    depth -= 1
                    i += 2
                else:
                    i += 1
            continue

        # Multi-line string literal """..."""
        if cleaned[i : i + 3] == '"""':
            start_line = line_no
            i += 3
            buf: list[str] = []
            while i < n and cleaned[i : i + 3] != '"""':
                if cleaned[i] == "\n":
                    line_no += 1
                buf.append(cleaned[i])
                i += 1
            literals.append((start_line, "".join(buf)))
            i += 3
            continue

        # Single-line string literal "..."
        if ch == '"':
            start_line = line_no
            i += 1
            buf = []
            while i < n and cleaned[i] != '"':
                if cleaned[i] == "\\" and i + 1 < n:
                    buf.append(cleaned[i : i + 2])
                    i += 2
                    continue
                if cleaned[i] == "\n":
                    line_no += 1
                    break
                buf.append(cleaned[i])
                i += 1
            literals.append((start_line, "".join(buf)))
            i += 1
            continue

        i += 1

    return literals


def scan_xcstrings(path: Path) -> list[str]:
    findings: list[str] = []
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        return [f"{path}: failed to parse JSON ({exc})"]

    strings_obj = data.get("strings", {})
    if not isinstance(strings_obj, dict):
        return findings

    def check_value(location: str, text: str) -> None:
        for m in BANNED_JARGON_REGEX.finditer(text):
            findings.append(f"{path} [{location}]: banned term '{m.group(0)}' in \"{text}\"")

    def walk_localizations(prefix: str, obj: object) -> None:
        if isinstance(obj, dict):
            if "stringUnit" in obj and isinstance(obj["stringUnit"], dict):
                val = obj["stringUnit"].get("value")
                if isinstance(val, str):
                    check_value(prefix, val)
            for k, v in obj.items():
                if k != "stringUnit":
                    walk_localizations(f"{prefix}.{k}", v)
        elif isinstance(obj, list):
            for idx, item in enumerate(obj):
                walk_localizations(f"{prefix}[{idx}]", item)

    for key, entry in strings_obj.items():
        if isinstance(key, str):
            check_value(f"key:{key}", key)
        if isinstance(entry, dict):
            walk_localizations(f"key:{key}", entry.get("localizations", {}))

    return findings


def scan_strings_file(path: Path) -> list[str]:
    findings: list[str] = []
    content = path.read_text(encoding="utf-8", errors="replace")
    for line_no, line in enumerate(content.splitlines(), start=1):
        for m in BANNED_JARGON_REGEX.finditer(line):
            findings.append(f"{path}:{line_no}: banned term '{m.group(0)}'")
    return findings


def scan_swift_file(path: Path) -> list[str]:
    findings: list[str] = []
    content = path.read_text(encoding="utf-8", errors="replace")
    for line_no, literal in extract_swift_string_literals(content):
        for m in BANNED_JARGON_REGEX.finditer(literal):
            findings.append(f"{path}:{line_no}: banned term '{m.group(0)}' in \"{literal}\"")
    return findings


def collect_files() -> tuple[list[Path], list[Path]]:
    swift_files: list[Path] = []
    loc_files: list[Path] = []
    explicit = bool(explicit_targets)
    roots = [Path(t) for t in explicit_targets] if explicit else [Path(".")]

    for root in roots:
        if root.is_file():
            if is_localization_file(root, explicit):
                loc_files.append(root)
            elif is_consumer_swift_path(root, explicit):
                swift_files.append(root)
            continue

        if not root.exists():
            continue

        for dirpath, dirnames, filenames in os.walk(root):
            cur = Path(dirpath)
            dirnames[:] = [
                d for d in dirnames
                if d not in EXCLUDED_DIRS and not d.endswith("Tests") and not d.endswith("UITests")
            ]
            for fn in filenames:
                fp = cur / fn
                if not explicit:
                    try:
                        fp = fp.relative_to(Path("."))
                    except ValueError:
                        pass
                if is_localization_file(fp, explicit):
                    loc_files.append(fp)
                elif is_consumer_swift_path(fp, explicit):
                    swift_files.append(fp)

    return sorted(set(swift_files)), sorted(set(loc_files))


swift_files, loc_files = collect_files()
all_findings: list[str] = []

for sf in swift_files:
    all_findings.extend(scan_swift_file(sf))

for lf in loc_files:
    if lf.suffix == ".xcstrings":
        all_findings.extend(scan_xcstrings(lf))
    else:
        all_findings.extend(scan_strings_file(lf))

total = len(swift_files) + len(loc_files)

if all_findings:
    print("FAIL: Consumer UI jargon leaks detected:", file=sys.stderr)
    for finding in all_findings:
        print(f"  - {finding}", file=sys.stderr)
    sys.exit(1)

if total == 0:
    print("PASS: No SwiftUI or localization consumer copy files present yet; 0 jargon leaks.")
else:
    print(
        f"PASS: Scanned {len(swift_files)} SwiftUI file(s) and {len(loc_files)} localization catalog(s); 0 jargon leaks."
    )
PYEOF
