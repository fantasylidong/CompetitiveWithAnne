#!/usr/bin/env python3
"""Unified repository policy runner."""

from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

SCRIPTS_DIR = Path(__file__).resolve().parent

CHECKS = (
    "check_convar_visibility.py",
    "check_cfgogl_cvar_hygiene.py",
    "check_anne_db_policy.py",
    "check_chat_translations.py",
    "check_stripper_anne.py",
    "check_infected_version_wiring.py",
    "check_update_logs.py",
)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--diff",
        metavar="GIT_REF",
        help="Optional git ref forwarded to check_update_logs.py --diff.",
    )
    args = parser.parse_args()

    failures: list[str] = []
    for script_name in CHECKS:
        cmd = [sys.executable, str(SCRIPTS_DIR / script_name)]
        if script_name == "check_update_logs.py" and args.diff:
            cmd.extend(["--diff", args.diff])

        print(f"==> Running {script_name}")
        res = subprocess.run(cmd, check=False)
        if res.returncode != 0:
            failures.append(script_name)

    if failures:
        print(
            f"Repository policy check FAILED ({len(failures)} failing script(s): {', '.join(failures)}).",
            file=sys.stderr,
        )
        return 1

    print(f"All {len(CHECKS)} repository policy checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
