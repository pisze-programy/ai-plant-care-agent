#!/usr/bin/env bash
set -euo pipefail

# Savia Public-Repo Secret & Scratch Guardrail
# Scans tracked/staged (or all non-ignored) repository files for leaked secrets,
# forbidden env/key files, and internal scratch notes. Exits non-zero on match.

STAGED_ONLY=0
TARGETS=()

for arg in "$@"; do
  case "$arg" in
    --staged)
      STAGED_ONLY=1
      ;;
    *)
      TARGETS+=("$arg")
      ;;
  esac
done

python3 - "$STAGED_ONLY" ${TARGETS[@]+"${TARGETS[@]}"} <<'PYEOF'
import os
import re
import subprocess
import sys
from pathlib import Path

staged_only = sys.argv[1] == "1"
explicit_targets = sys.argv[2:]

BINARY_EXTENSIONS = {
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".ico", ".pdf",
    ".woff", ".woff2", ".ttf", ".otf", ".zip", ".gz", ".tar",
    ".sqlite", ".db", ".mp3", ".mp4", ".mov", ".heic", ".icns",
}

FORBIDDEN_FILE_PATTERNS = [
    re.compile(r"(^|/)\.dev\.vars(\..+)?$"),
    re.compile(r"(^|/)\.env(\.(?!example$).+)?$"),
    re.compile(r"\.(?:p8|pem|key|p12|mobileprovision|jks|keystore)$", re.IGNORECASE),
    re.compile(r"(^|/)scratch/"),
    re.compile(r"(^|/).*(?:internal[-_]?notes|scratch[-_]?notes).*$", re.IGNORECASE),
]

# Construct sensitive signatures dynamically so this script never matches itself.
CONTENT_PATTERNS = [
    (
        "private_key_header",
        re.compile(r"BEGIN" + r"\s+(?:[A-Z0-9]+\s+)*PRIVATE\s+KEY"),
    ),
    (
        "google_api_key",
        re.compile(r"AI" + r"za[0-9A-Za-z_-]{12,}"),
    ),
    (
        "secret_sk_key",
        re.compile(r"(?<![A-Za-z0-9_-])" + r"sk-(?:proj-|live-|test-|ant-)?[A-Za-z0-9_-]{12,}"),
    ),
    (
        "github_token",
        re.compile(r"(?:" + r"ghp_[A-Za-z0-9]{12,}|github_pat_[A-Za-z0-9_]{20,})"),
    ),
    (
        "slack_token",
        re.compile(r"xox" + r"[baprs]-[0-9A-Za-z-]{10,}"),
    ),
    (
        "internal_scratch_marker",
        re.compile(
            r"(?:"
            + r"\.gemini/" + r"antigravity/brain/"
            + r"|INTERNAL" + r"_SCRATCH"
            + r"|AGENT" + r"_SCRATCH"
            + r"|DO NOT" + r" COMMIT"
            + r")"
        ),
    ),
]


def gather_files() -> list[str]:
    if explicit_targets:
        files: list[str] = []
        for target in explicit_targets:
            p = Path(target)
            if p.is_file():
                files.append(str(p))
            elif p.is_dir():
                for root, _, filenames in os.walk(p):
                    for fn in filenames:
                        files.append(str(Path(root) / fn))
        return sorted(set(files))

    if staged_only:
        cmd = ["git", "diff", "--cached", "--name-only", "--diff-filter=ACM", "-z"]
        raw = subprocess.check_output(cmd)
        return sorted({p for p in raw.decode("utf-8", errors="replace").split("\0") if p})

    # Default: scan tracked, staged, and untracked non-ignored files so leaks are caught pre-commit.
    cmd = ["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"]
    raw = subprocess.check_output(cmd)
    tracked_and_untracked = {p for p in raw.decode("utf-8", errors="replace").split("\0") if p}

    staged_raw = subprocess.check_output(
        ["git", "diff", "--cached", "--name-only", "--diff-filter=ACM", "-z"]
    )
    staged = {p for p in staged_raw.decode("utf-8", errors="replace").split("\0") if p}

    return sorted(tracked_and_untracked | staged)


files = gather_files()
violations: list[str] = []

for rel_path in files:
    norm_path = rel_path.replace("\\", "/")
    path_obj = Path(rel_path)

    for fpat in FORBIDDEN_FILE_PATTERNS:
        if fpat.search(norm_path):
            violations.append(f"[forbidden-file] {norm_path}")
            break

    if not path_obj.is_file():
        continue

    if path_obj.suffix.lower() in BINARY_EXTENSIONS:
        continue

    try:
        content = path_obj.read_text(encoding="utf-8")
    except UnicodeDecodeError:
        continue

    for line_no, line in enumerate(content.splitlines(), start=1):
        for rule_name, regex in CONTENT_PATTERNS:
            match = regex.search(line)
            if match:
                snippet = match.group(0)
                if len(snippet) > 12:
                    snippet = snippet[:6] + "..." + snippet[-3:]
                violations.append(f"[{rule_name}] {norm_path}:{line_no} ({snippet})")

if violations:
    print("FAIL: Secret / safety guardrail detected potential leaks:", file=sys.stderr)
    for item in violations:
        print(f"  - {item}", file=sys.stderr)
    sys.exit(1)

print(f"PASS: Scanned {len(files)} file(s); 0 secrets or forbidden files detected.")
PYEOF
