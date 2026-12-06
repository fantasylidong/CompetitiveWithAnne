#!/usr/bin/env python3
"""Verify Update_log.{md,en.md,ja.md,ko.md} UTF-8 validity, tail date parity, and diff sync."""

from __future__ import annotations

import argparse
import datetime as dt
import re
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]

LOG_FILES = (
    "Update_log.md",
    "Update_log.en.md",
    "Update_log.ja.md",
    "Update_log.ko.md",
)

TRIGGER_PATHS = (
    "addons/sourcemod/scripting/",
    "addons/sourcemod/plugins/",
    "addons/sourcemod/configs/",
    "addons/sourcemod/gamedata/",
    "addons/sourcemod/translations/",
    "cfg/cfgogl/",
    "cfg/stripper/",
    "cfg/vote/",
    "cfg/sourcemod/",
    "cfg/generalfixes.cfg",
    "cfg/sharedplugins.cfg",
    "extensions/",
    "scripts/vscripts/",
)


IGNORED_PATHS = {
    "addons/sourcemod/scripting/archive/AnneHappy/ai_versions/manifest.json",
}


def is_trigger_path(rel_path: str) -> bool:
    if rel_path.lower().endswith(".md") or rel_path in IGNORED_PATHS:
        return False
    return any(
        rel_path == entry if not entry.endswith("/") else rel_path.startswith(entry)
        for entry in TRIGGER_PATHS
    )

EN_MONTHS = {
    "january": 1,
    "jan": 1,
    "february": 2,
    "feb": 2,
    "march": 3,
    "mar": 3,
    "april": 4,
    "apr": 4,
    "may": 5,
    "june": 6,
    "jun": 6,
    "july": 7,
    "jul": 7,
    "august": 8,
    "aug": 8,
    "september": 9,
    "sep": 9,
    "sept": 9,
    "october": 10,
    "oct": 10,
    "november": 11,
    "nov": 11,
    "december": 12,
    "dec": 12,
}

ZH_JA_DATE_RE = re.compile(r"(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日")
KO_DATE_RE = re.compile(r"(\d{4})\s*년\s*(\d{1,2})\s*월\s*(\d{1,2})\s*일")
EN_DATE_RE = re.compile(r"\b([A-Za-z]+)\s+(\d{1,2}),\s*(\d{4})\b")
ISO_DATE_RE = re.compile(r"\b(\d{4})-(\d{1,2})-(\d{1,2})\b")


def parse_heading_date(heading: str) -> tuple[int, int, int] | None:
    for regex in (ZH_JA_DATE_RE, KO_DATE_RE, ISO_DATE_RE):
        m = regex.search(heading)
        if m:
            y, mo, d = int(m.group(1)), int(m.group(2)), int(m.group(3))
            try:
                dt.date(y, mo, d)
            except ValueError:
                return None
            return (y, mo, d)

    m = EN_DATE_RE.search(heading)
    if m:
        month = EN_MONTHS.get(m.group(1).lower())
        if month is not None:
            y, d = int(m.group(3)), int(m.group(2))
            try:
                dt.date(y, month, d)
            except ValueError:
                return None
            return (y, month, d)

    return None


def read_log_tail(text: str, filename: str) -> tuple[str, tuple[int, int, int]]:
    headings = [line.strip() for line in text.splitlines() if line.startswith("### ")]
    if not headings:
        raise ValueError(f"{filename}: no '### ' date headings found")
    last_heading = headings[-1]
    parsed = parse_heading_date(last_heading)
    if parsed is None:
        raise ValueError(
            f"{filename}: unable to parse calendar date from tail heading {last_heading!r}"
        )
    return last_heading, parsed


def git_output(args: list[str]) -> subprocess.CompletedProcess[bytes]:
    return subprocess.run(
        ["git", "-C", str(REPO_ROOT), *args],
        capture_output=True,
        check=False,
    )


def resolve_diff_base(git_ref: str) -> tuple[str | None, str | None]:
    """Return (resolved_base_ref, note_or_error). If resolved_base_ref is None, error is fatal."""
    res = git_output(["rev-parse", "--verify", "--quiet", f"{git_ref}^{{commit}}"])
    if res.returncode == 0:
        return git_ref, None

    is_parent_or_null = bool(
        re.match(r"^HEAD[~^]", git_ref)
        or (git_ref and set(git_ref) == {"0"})
    )
    cnt_res = git_output(["rev-list", "--count", "HEAD"])
    shallow_res = git_output(["rev-parse", "--is-shallow-repository"])
    commit_count = (
        int(cnt_res.stdout.decode().strip())
        if cnt_res.returncode == 0 and cnt_res.stdout.decode().strip().isdigit()
        else 0
    )
    is_shallow = shallow_res.returncode == 0 and shallow_res.stdout.decode().strip() == "true"

    if is_parent_or_null and (commit_count <= 1 or is_shallow):
        return (
            "HEAD",
            f"Note: '{git_ref}' has no parent in single-commit/shallow history; "
            "diffing working tree against HEAD.",
        )

    return None, f"Invalid git ref for --diff: {git_ref!r}"


def tail_after_last_h3_start(text: str) -> str:
    idx = text.rfind("\n### ")
    if idx != -1:
        return text[idx + 1 :]
    if text.startswith("### "):
        return text
    return text


def collect_changed_files(base_ref: str) -> set[str]:
    changed: set[str] = set()
    diff_res = git_output(["diff", "--name-only", "-z", base_ref])
    if diff_res.returncode != 0:
        raise RuntimeError(
            diff_res.stderr.decode("utf-8", errors="replace").strip()
            or f"git diff failed for {base_ref}"
        )
    for item in diff_res.stdout.split(b"\0"):
        if item:
            changed.add(item.decode("utf-8", errors="surrogateescape"))

    untracked_res = git_output(["ls-files", "--others", "--exclude-standard", "-z"])
    if untracked_res.returncode == 0:
        for item in untracked_res.stdout.split(b"\0"):
            if item:
                changed.add(item.decode("utf-8", errors="surrogateescape"))
    return changed


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--diff",
        metavar="GIT_REF",
        help="Verify all 4 Update_log files were synchronized if logs or gameplay files changed since GIT_REF.",
    )
    args = parser.parse_args()

    violations: list[str] = []
    texts: dict[str, str] = {}
    tail_dates: dict[str, tuple[int, int, int]] = {}
    tail_headings: dict[str, str] = {}

    for name in LOG_FILES:
        path = REPO_ROOT / name
        if not path.is_file():
            violations.append(f"missing required log file: {name}")
            continue
        try:
            text = path.read_bytes().decode("utf-8", errors="strict")
        except UnicodeDecodeError as exc:
            violations.append(f"{name}: invalid UTF-8 ({exc})")
            continue
        texts[name] = text
        try:
            heading, ymd = read_log_tail(text, name)
        except ValueError as exc:
            violations.append(str(exc))
            continue
        tail_headings[name] = heading
        tail_dates[name] = ymd

    if len(tail_dates) == len(LOG_FILES):
        unique_dates = set(tail_dates.values())
        if len(unique_dates) != 1:
            detail = ", ".join(
                f"{n}={tail_dates[n][0]:04d}-{tail_dates[n][1]:02d}-{tail_dates[n][2]:02d}"
                for n in LOG_FILES
            )
            violations.append(f"Update_log tail dates do not match: {detail}")

    diff_note = ""
    if args.diff:
        base_ref, msg = resolve_diff_base(args.diff)
        if base_ref is None:
            violations.append(msg or f"failed to resolve --diff {args.diff!r}")
        else:
            if msg:
                diff_note = f" ({msg})"
            try:
                changed = collect_changed_files(base_ref)
            except RuntimeError as exc:
                violations.append(str(exc))
                changed = set()

            log_changed = [n for n in LOG_FILES if n in changed]
            gameplay_changed = sorted(p for p in changed if is_trigger_path(p))
            if log_changed or gameplay_changed:
                missing_logs = [n for n in LOG_FILES if n not in changed]
                if missing_logs:
                    sample = (gameplay_changed or log_changed)[:5]
                    violations.append(
                        f"Update_log sync required since {base_ref} (changed: {sample}), "
                        f"missing updates in: {missing_logs}"
                    )
                else:
                    # Also ensure each log's tail region actually changed vs base_ref
                    for name in LOG_FILES:
                        show_res = git_output(["show", f"{base_ref}:{name}"])
                        if show_res.returncode != 0:
                            continue
                        base_text = show_res.stdout.decode("utf-8", errors="replace")
                        cur_text = texts.get(name, "")
                        if (
                            tail_after_last_h3_start(cur_text).strip()
                            == tail_after_last_h3_start(base_text).strip()
                        ):
                            violations.append(
                                f"{name}: changed since {base_ref} without updating its tail entry"
                            )

    if violations:
        print("Update log policy violations:", file=sys.stderr)
        for v in violations:
            print(f"  {v}", file=sys.stderr)
        return 1

    ymd = next(iter(tail_dates.values()))
    date_str = f"{ymd[0]:04d}-{ymd[1]:02d}-{ymd[2]:02d}"
    print(f"Update log policy passed (4 files UTF-8 valid, tail date {date_str}){diff_note}.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
