#!/usr/bin/env python3
"""
Repository secret & credential leak scanner.

Usage:
  python scripts/check_secrets.py --staged   # Scan staged git changes (pre-commit)
  python scripts/check_secrets.py --all      # Scan all tracked files (pre-merge, pre-push, CI)
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Iterable, List, Tuple

REPO_ROOT = Path(__file__).resolve().parent.parent

# Files intentionally never scanned cleanly for pattern definitions themselves or binary assets.
SKIP_PATH_EXACT = {
    "scripts/check_secrets.py",
    ".github/workflows/secret-scan.yml",
}

BINARY_EXTENSIONS = {
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".ico", ".svg",
    ".ttf", ".otf", ".woff", ".woff2", ".pdf", ".zip", ".jar",
    ".jks", ".keystore", ".apk", ".aab", ".so", ".dll", ".exe",
    ".class", ".dex", ".mp3", ".mp4", ".wav",
}

FORBIDDEN_FILENAMES = (
    re.compile(r"(^|/)\.env(\.[^/]+)?$", re.IGNORECASE),
    re.compile(r"service[-_]?account.*\.json$", re.IGNORECASE),
    re.compile(r"firebase-adminsdk.*\.json$", re.IGNORECASE),
    re.compile(r"(^|/)rzp[-_]?key.*\.csv$", re.IGNORECASE),
    re.compile(r"(^|/)log\d*\.txt$", re.IGNORECASE),
    re.compile(r"\.(pem|p12|pfx|key)$", re.IGNORECASE),
)

ALLOWED_ENV_TEMPLATES = {
    ".env.example",
    "backend/.env.example",
}

PLACEHOLDER_MARKERS = (
    "replace_",
    "your_",
    "example",
    "placeholder",
    "changeme",
    "change_me",
    "xxxxxxxx",
    "dummy",
    "sample",
    "<password>",
    "<secret>",
    "<token>",
)

SECRET_RULES: Tuple[Tuple[str, re.Pattern[str]], ...] = (
    ("Razorpay Live Key ID", re.compile(r"rzp_live_[A-Za-z0-9]{10,}")),
    ("Razorpay Test Key ID", re.compile(r"rzp_test_[A-Za-z0-9]{10,}")),
    (
        "Hardcoded Razorpay Key Secret",
        re.compile(r"""(?:RAZORPAY_KEY_SECRET|key_secret)\s*[:=]\s*['"][A-Za-z0-9]{16,}['"]"""),
    ),
    ("SendGrid API Key", re.compile(r"SG\.[A-Za-z0-9_\-]{16,}\.[A-Za-z0-9_\-]{16,}")),
    ("AWS Access Key ID", re.compile(r"AKIA[0-9A-Z]{16}")),
    ("GitHub Token", re.compile(r"(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}")),
    ("Slack Token", re.compile(r"xox[baprs]-[A-Za-z0-9\-]{10,}")),
    ("Stripe Secret Key", re.compile(r"(?:sk_live|rk_live|sk_test)_[A-Za-z0-9]{16,}")),
    ("Google OAuth Client Secret", re.compile(r"GOCSPX-[A-Za-z0-9_\-]{16,}")),
    ("Private Key Material", re.compile(r"-----BEGIN (?:RSA |EC |DSA |OPENSSH )?PRIVATE KEY-----")),
    (
        "Database URI with Password",
        re.compile(r"postgres(?:ql)?://[^:\s/]+:[^@\s]{6,}@(?!localhost\b|127\.0\.0\.1\b|host\b|example\.com\b)[A-Za-z0-9.\-]+"),
    ),
    (
        "Hardcoded Flask/JWT SECRET_KEY",
        re.compile(r"""\bSECRET_KEY\s*=\s*['"][A-Za-z0-9_\-+=]{20,}['"]"""),
    ),
)


def _run_git(args: List[str]) -> bytes:
    proc = subprocess.run(
        ["git", "-C", str(REPO_ROOT), *args],
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"git {' '.join(args)} failed: {err}")
    return proc.stdout


def _is_forbidden_filename(rel_path: str) -> bool:
    norm = rel_path.replace("\\", "/")
    if norm in ALLOWED_ENV_TEMPLATES:
        return False
    return any(pat.search(norm) for pat in FORBIDDEN_FILENAMES)


def _looks_like_placeholder(line: str) -> bool:
    lower = line.lower()
    return any(marker in lower for marker in PLACEHOLDER_MARKERS)


def _scan_text(rel_path: str, content: bytes) -> List[str]:
    norm = rel_path.replace("\\", "/")
    if norm in SKIP_PATH_EXACT:
        return []
    ext = Path(norm).suffix.lower()
    if ext in BINARY_EXTENSIONS or b"\x00" in content[:4096]:
        return []

    findings: List[str] = []
    text = content.decode("utf-8", errors="replace")
    is_template = norm in ALLOWED_ENV_TEMPLATES

    for lineno, line in enumerate(text.splitlines(), start=1):
        if _looks_like_placeholder(line):
            continue
        if is_template and ("=" in line):
            # In .env.example allow variable keys without real token values, still scan all token regexes!
            pass
        for rule_name, pattern in SECRET_RULES:
            if pattern.search(line):
                # Allow documented test assertions using explicit dummy values if not live tokens
                if "test_" in norm and rule_name == "Hardcoded Flask/JWT SECRET_KEY":
                    continue
                findings.append(f"{norm}:{lineno}: [{rule_name}] potential secret detected")
    return findings


def _get_staged_entries() -> Iterable[Tuple[str, bytes]]:
    raw = _run_git(["diff", "--cached", "--name-only", "-z", "--diff-filter=ACM"])
    paths = [p.decode("utf-8", errors="replace") for p in raw.split(b"\x00") if p]
    for rel_path in paths:
        norm = rel_path.replace("\\", "/")
        blob = _run_git(["show", f":{norm}"])
        yield norm, blob


def _get_all_tracked_entries() -> Iterable[Tuple[str, bytes]]:
    raw = _run_git(["ls-files", "-z"])
    paths = [p.decode("utf-8", errors="replace") for p in raw.split(b"\x00") if p]
    for rel_path in paths:
        full_path = REPO_ROOT / rel_path
        if not full_path.is_file():
            continue
        yield rel_path.replace("\\", "/"), full_path.read_bytes()


def main() -> int:
    parser = argparse.ArgumentParser(description="Check git files for exposed secrets.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--staged", action="store_true", help="Scan staged files only.")
    mode.add_argument("--all", action="store_true", help="Scan all git-tracked files.")
    args = parser.parse_args()

    scan_all = args.all or not args.staged
    entries = _get_all_tracked_entries() if scan_all else _get_staged_entries()

    violations: List[str] = []
    scanned_count = 0
    for rel_path, content in entries:
        scanned_count += 1
        if _is_forbidden_filename(rel_path):
            violations.append(f"{rel_path}: [Forbidden Sensitive File] must not be committed to git")
        violations.extend(_scan_text(rel_path, content))

    if violations:
        print("❌ SECRET SCAN FAILED — potential secrets found:", file=sys.stderr)
        for v in violations:
            print(f"  - {v}", file=sys.stderr)
        print(
            "\nRemove or move secrets into environment variables / DB config before committing, merging, or pushing.",
            file=sys.stderr,
        )
        return 1

    scope = "all tracked files" if scan_all else "staged changes"
    print(f"✅ Secret scan passed ({scanned_count} {scope} checked, 0 leaks found).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
