#!/usr/bin/env python3
"""Verify infected_control active/archived version wiring and thin l4d_stats.sp entry point."""

from __future__ import annotations

import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
SCRIPTING_ROOT = REPO_ROOT / "addons" / "sourcemod" / "scripting"
PLUGINS_ROOT = REPO_ROOT / "addons" / "sourcemod" / "plugins"
CONFIGS_ROOT = REPO_ROOT / "addons" / "sourcemod" / "configs"
CFGOGL_ROOT = REPO_ROOT / "cfg" / "cfgogl"
VOTE_ANNE_ROOT = REPO_ROOT / "cfg" / "vote" / "Anne"

ACTIVE_IC_SP = SCRIPTING_ROOT / "optional" / "AnneHappy" / "infected_control.sp"
ANNE_AI_VERSION_INC = SCRIPTING_ROOT / "include" / "anne_ai_version.inc"
SPAWN_VOTE_MENU_SP = SCRIPTING_ROOT / "optional" / "AnneHappy" / "spawn_vote_menu.sp"
TEXT_SP = SCRIPTING_ROOT / "optional" / "AnneHappy" / "text.sp"
L4D_STATS_SP = SCRIPTING_ROOT / "extend" / "l4d_stats.sp"

COMMENT_OR_STRING_RE = re.compile(
    r"//[^\n]*|/\*[\s\S]*?\*/|\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'"
)


def collect_version_menu_configs() -> list[Path]:
    menu_configs = sorted(CONFIGS_ROOT.glob("annehappy*.txt"))
    for extra_name in (
        "witchparty.txt",
        "allcharger.txt",
        "multiplayermode.txt",
        "singleplayermode.txt",
        "hunters.txt",
    ):
        extra_cfg = CONFIGS_ROOT / extra_name
        if extra_cfg.is_file():
            menu_configs.append(extra_cfg)
    return menu_configs


def strip_comments(text: str) -> str:
    def repl(match: re.Match[str]) -> str:
        tok = match.group(0)
        if tok.startswith("/"):
            return "".join("\n" if ch == "\n" else " " for ch in tok)
        return tok

    return COMMENT_OR_STRING_RE.sub(repl, text)


def mask_comments_and_strings(text: str) -> str:
    def repl(match: re.Match[str]) -> str:
        tok = match.group(0)
        return "".join("\n" if ch == "\n" else " " for ch in tok)

    return COMMENT_OR_STRING_RE.sub(repl, text)


def parse_kv(path: Path) -> dict:
    text = path.read_text(encoding="utf-8-sig", errors="replace")
    tokens: list[tuple[str, str]] = []
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch in " \t\r\n":
            i += 1
        elif text.startswith("//", i):
            end = text.find("\n", i + 2)
            i = n if end == -1 else end + 1
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            i = n if end == -1 else end + 2
        elif ch in "{}":
            tokens.append(("BRACE", ch))
            i += 1
        elif ch == '"':
            j = i + 1
            buf: list[str] = []
            while j < n:
                if text[j] == "\\" and j + 1 < n:
                    buf.append(text[j + 1])
                    j += 2
                    continue
                if text[j] == '"':
                    j += 1
                    break
                buf.append(text[j])
                j += 1
            tokens.append(("STR", "".join(buf)))
            i = j
        else:
            j = i
            while j < n and text[j] not in ' \t\r\n{}"':
                if text.startswith("//", j):
                    break
                j += 1
            tokens.append(("STR", text[i:j]))
            i = j

    idx = 0

    def parse_block() -> dict:
        nonlocal idx
        out: dict = {}
        while idx < len(tokens):
            kind, val = tokens[idx]
            if kind == "BRACE" and val == "}":
                idx += 1
                return out
            if kind == "STR":
                idx += 1
                if idx < len(tokens) and tokens[idx] == ("BRACE", "{"):
                    idx += 1
                    out[val] = parse_block()
                elif idx < len(tokens) and tokens[idx][0] == "STR":
                    out[val] = tokens[idx][1]
                    idx += 1
            else:
                idx += 1
        return out

    return parse_block()


def check_active_release(violations: list[str]) -> tuple[str, int]:
    if not ACTIVE_IC_SP.is_file():
        violations.append("missing optional/AnneHappy/infected_control.sp")
        return "", 0

    ic_clean = strip_comments(ACTIVE_IC_SP.read_text(encoding="utf-8"))
    bucket_m = re.search(r'#define\s+BUCKET_CACHE_VER\s+"([^"]+)"', ic_clean)
    myinfo_m = re.search(
        r"public\s+Plugin\s+myinfo\s*=\s*\{[^}]*\bversion\s*=\s*\"([^\"]+)\"",
        ic_clean,
        re.DOTALL,
    )
    if not bucket_m:
        violations.append("infected_control.sp: missing BUCKET_CACHE_VER define")
        return "", 0
    if not myinfo_m:
        violations.append("infected_control.sp: missing myinfo.version")
        return "", 0

    bucket_ver = bucket_m.group(1).strip()
    myinfo_ver = myinfo_m.group(1).strip()
    if not re.match(r"^\d{4}-\d{2}$", bucket_ver):
        violations.append(
            f"infected_control.sp: BUCKET_CACHE_VER {bucket_ver!r} must have format YYYY-MM"
        )
        return "", 0
    if not myinfo_ver.startswith(bucket_ver):
        violations.append(
            f"infected_control.sp: myinfo.version {myinfo_ver!r} must match BUCKET_CACHE_VER {bucket_ver!r}"
        )

    active_smx = PLUGINS_ROOT / "optional" / "AnneHappy" / "infected_control.smx"
    if not active_smx.is_file():
        violations.append(
            "missing compiled active SMX addons/sourcemod/plugins/optional/AnneHappy/infected_control.smx"
        )

    year, month = (int(x) for x in bucket_ver.split("-"))
    yyyymm = year * 100 + month
    short_labels = (f"{year % 100:02d}-{month:02d}", f"{year % 100:02d}-{month}")

    # Verify Anne mode confogl_plugins.cfg files
    anne_modes_checked = 0
    for cfg in sorted(CFGOGL_ROOT.glob("*/confogl_plugins.cfg")):
        clean_cfg = strip_comments(cfg.read_text(encoding="utf-8", errors="replace"))
        loads_ic = bool(
            re.search(
                r"^\s*sm\s+plugins\s+load\s+optional/AnneHappy/infected_control\.smx\b",
                clean_cfg,
                re.MULTILINE,
            )
        )
        ver_m = re.search(
            r'^\s*sm_cvar\s+AnnePluginVersion\s+"?([^"\r\n]+)"?',
            clean_cfg,
            re.MULTILINE,
        )
        if not loads_ic and not ver_m:
            continue
        anne_modes_checked += 1
        rel_cfg = cfg.relative_to(REPO_ROOT).as_posix()
        if not loads_ic:
            violations.append(
                f"{rel_cfg}: sets AnnePluginVersion without loading optional/AnneHappy/infected_control.smx"
            )
        if not ver_m:
            violations.append(
                f"{rel_cfg}: loads infected_control.smx without setting sm_cvar AnnePluginVersion"
            )
            continue
        cfg_ver = ver_m.group(1).strip()
        if not cfg_ver.startswith(bucket_ver):
            violations.append(
                f"{rel_cfg}: AnnePluginVersion={cfg_ver!r} does not match active {bucket_ver!r}"
            )
    if anne_modes_checked == 0:
        violations.append("no Anne mode confogl_plugins.cfg files found")

    # Verify latest label in Anne version selection menus
    menu_configs = collect_version_menu_configs()
    if not menu_configs:
        violations.append(
            "missing addons/sourcemod/configs/annehappy*.txt, witchparty.txt, allcharger.txt, singleplayermode.txt, and hunters.txt"
        )

    cfgogl_dirs = {p.name for p in CFGOGL_ROOT.iterdir() if p.is_dir()}
    menu_targets: dict[Path, list[str]] = {}

    for menu_path in menu_configs:
        rel_menu = menu_path.relative_to(REPO_ROOT).as_posix()
        kv = parse_kv(menu_path)
        cfgs = kv.get("Cfgs")
        if not isinstance(cfgs, dict) or not isinstance(cfgs.get("Anne版本选择"), dict):
            violations.append(f"{rel_menu}: missing 'Anne版本选择' section")
            continue
        ver_menu = cfgs["Anne版本选择"]
        latest_entries = [
            (k, v)
            for k, v in ver_menu.items()
            if k.startswith("sm_fchmatch ") and isinstance(v, dict)
        ]
        if not latest_entries:
            violations.append(f"{rel_menu}: missing sm_fchmatch latest-version entry in Anne版本选择")
            continue
        targets: list[str] = []
        for cmd_key, latest_props in latest_entries:
            target_mode = cmd_key.split(None, 1)[1].strip() if len(cmd_key.split(None, 1)) > 1 else ""
            targets.append(target_mode)
            if target_mode not in cfgogl_dirs:
                violations.append(
                    f"{rel_menu}: {cmd_key!r} target {target_mode!r} does not match an exact cfg/cfgogl/<dir> name (case-sensitive on Linux)"
                )
            label = str(latest_props.get("message", ""))
            if not any(lbl in label for lbl in short_labels):
                violations.append(
                    f"{rel_menu}: latest label {label!r} missing active YY-MM {'/'.join(short_labels)!r}"
                )
        menu_targets[menu_path.resolve()] = targets

    # Verify each Anne mode's votecfgfile returns to its own mode on latest selection
    for cfg in sorted(CFGOGL_ROOT.glob("*/confogl_plugins.cfg")):
        clean_cfg = strip_comments(cfg.read_text(encoding="utf-8", errors="replace"))
        if not re.search(
            r"^\s*sm\s+plugins\s+load\s+optional/AnneHappy/infected_control\.smx\b",
            clean_cfg,
            re.MULTILINE,
        ):
            continue
        mode_name = cfg.parent.name
        shared_settings = cfg.parent / "shared_settings.cfg"
        if not shared_settings.is_file():
            continue
        clean_shared = strip_comments(shared_settings.read_text(encoding="utf-8", errors="replace"))
        vote_m = re.search(
            r'^\s*confogl_addcvar\s+votecfgfile\s+"?([^"\r\n]+)"?',
            clean_shared,
            re.MULTILINE,
        )
        if not vote_m:
            violations.append(f"{shared_settings.relative_to(REPO_ROOT).as_posix()}: missing votecfgfile")
            continue
        vote_rel = vote_m.group(1).strip()
        vote_path = (REPO_ROOT / "addons" / "sourcemod" / vote_rel).resolve()
        if not vote_path.is_file():
            violations.append(
                f"{shared_settings.relative_to(REPO_ROOT).as_posix()}: votecfgfile {vote_rel!r} does not exist"
            )
            continue
        targets = menu_targets.get(vote_path)
        if targets is None:
            violations.append(
                f"{shared_settings.relative_to(REPO_ROOT).as_posix()}: votecfgfile {vote_rel!r} is not checked by collect_version_menu_configs()"
            )
            continue
        if targets != [mode_name]:
            violations.append(
                f"{shared_settings.relative_to(REPO_ROOT).as_posix()}: votecfgfile {vote_rel!r} sm_fchmatch targets {targets!r} != [{mode_name!r}]"
            )

    return bucket_ver, yyyymm


def check_archived_versions(violations: list[str]) -> int:
    menu_configs = collect_version_menu_configs()
    parsed_menus = {
        p: parse_kv(p).get("Cfgs", {}).get("Anne版本选择", {}) for p in menu_configs
    }

    unload_path = VOTE_ANNE_ROOT / "unloadall.cfg"
    unload_lines = (
        strip_comments(unload_path.read_text(encoding="utf-8", errors="replace")).splitlines()
        if unload_path.is_file()
        else []
    )
    if not unload_path.is_file():
        violations.append("missing cfg/vote/Anne/unloadall.cfg")

    archived_sps = sorted(
        (SCRIPTING_ROOT / "optional" / "AnneHappy").glob("infected_control[0-9]*.sp")
    )
    for sp in archived_sps:
        m = re.match(r"^infected_control(\d{2}-\d{2})\.sp$", sp.name)
        if not m:
            violations.append(f"unexpected archived filename format: {sp.name}")
            continue
        ver_tag = m.group(1)
        rel_sp = sp.relative_to(REPO_ROOT).as_posix()
        clean_sp = strip_comments(sp.read_text(encoding="utf-8", errors="replace"))

        inc_re = re.compile(r'#(?:include|tryinclude)\s+[<"](?:\.\./)?infected_control/')
        if inc_re.search(clean_sp):
            violations.append(
                f"{rel_sp}: archived source must not include shared infected_control/ (must use infected_control{ver_tag}/)"
            )
        inc_dir = sp.parent / f"infected_control{ver_tag}"
        if not inc_dir.is_dir():
            violations.append(
                f"{rel_sp}: missing isolated include directory {inc_dir.relative_to(REPO_ROOT).as_posix()}"
            )
        else:
            for inc_file in sorted(inc_dir.rglob("*.inc")):
                if inc_file.is_symlink() or not inc_file.is_file():
                    continue
                inc_clean = strip_comments(inc_file.read_text(encoding="utf-8", errors="replace"))
                if inc_re.search(inc_clean):
                    violations.append(
                        f"{inc_file.relative_to(REPO_ROOT).as_posix()}: archived include must not include shared infected_control/"
                    )

        smx_rel = f"optional/AnneHappy/infected_control{ver_tag}.smx"
        if not (PLUGINS_ROOT / smx_rel).is_file():
            violations.append(f"{rel_sp}: missing compiled SMX addons/sourcemod/plugins/{smx_rel}")

        vote_cfg = VOTE_ANNE_ROOT / f"Anne{ver_tag}.cfg"
        apply_cfg = VOTE_ANNE_ROOT / "apply" / f"Anne{ver_tag}.cfg"
        if not vote_cfg.is_file():
            violations.append(f"{rel_sp}: missing cfg/vote/Anne/Anne{ver_tag}.cfg")
        else:
            entry_clean = strip_comments(vote_cfg.read_text(encoding="utf-8", errors="replace"))
            if not re.search(
                rf"^\s*anne_unload_ai\s+vote/Anne/apply/Anne{re.escape(ver_tag)}\.cfg\b",
                entry_clean,
                re.MULTILINE,
            ):
                violations.append(
                    f"cfg/vote/Anne/Anne{ver_tag}.cfg: missing 'anne_unload_ai vote/Anne/apply/Anne{ver_tag}.cfg'"
                )
        if not apply_cfg.is_file():
            violations.append(f"{rel_sp}: missing cfg/vote/Anne/apply/Anne{ver_tag}.cfg")
        else:
            vote_clean = strip_comments(apply_cfg.read_text(encoding="utf-8", errors="replace"))
            if not re.search(rf"^\s*sm\s+plugins\s+load\s+{re.escape(smx_rel)}\b", vote_clean, re.MULTILINE):
                violations.append(
                    f"cfg/vote/Anne/apply/Anne{ver_tag}.cfg: does not load {smx_rel}"
                )
            if not re.search(
                rf'^\s*sm_cvar\s+AnnePluginVersion\s+"?20{re.escape(ver_tag)}"?\b',
                vote_clean,
                re.MULTILINE,
            ):
                violations.append(
                    f"cfg/vote/Anne/apply/Anne{ver_tag}.cfg: missing sm_cvar AnnePluginVersion 20{ver_tag}"
                )

        unload_cmd = f"sm plugins unload {smx_rel}"
        if not any(line.strip() == unload_cmd for line in unload_lines):
            violations.append(
                f"cfg/vote/Anne/unloadall.cfg: missing '{unload_cmd}'"
            )

        exec_key = f"exec vote/Anne/Anne{ver_tag}.cfg"
        for menu_path, ver_menu in parsed_menus.items():
            if not isinstance(ver_menu, dict) or exec_key not in ver_menu:
                violations.append(
                    f"{menu_path.relative_to(REPO_ROOT).as_posix()}: missing menu entry {exec_key!r} in Anne版本选择"
                )

    return len(archived_sps)


def check_version_gates_and_l4d_stats(violations: list[str], active_yyyymm: int) -> None:
    if not ANNE_AI_VERSION_INC.is_file():
        violations.append("missing addons/sourcemod/scripting/include/anne_ai_version.inc")
    else:
        inc_clean = strip_comments(ANNE_AI_VERSION_INC.read_text(encoding="utf-8"))
        if 'FindConVar("AnnePluginVersion")' not in inc_clean:
            violations.append(
                "anne_ai_version.inc: must read ConVar \"AnnePluginVersion\""
            )
        if active_yyyymm:
            if not re.search(
                rf"AnneAI_IsArchivedVersion\s*\(\s*\)\s*\{{[^}}]*<\s*{active_yyyymm}\b",
                inc_clean,
                re.DOTALL,
            ):
                violations.append(
                    f"anne_ai_version.inc: AnneAI_IsArchivedVersion() must gate < {active_yyyymm}"
                )
            if not re.search(
                r"AnneAI_IsDynamicDifficultyAvailable\s*\(\s*\)\s*\{[^}]*<\s*202607\b",
                inc_clean,
                re.DOTALL,
            ):
                violations.append(
                    f"anne_ai_version.inc: AnneAI_IsDynamicDifficultyAvailable() must gate < 202607"
                )

    # Check 2026-07 traitor floor in spawn_vote_menu.sp & text.sp
    for path in (SPAWN_VOTE_MENU_SP, TEXT_SP):
        if not path.is_file():
            violations.append(f"missing {path.relative_to(REPO_ROOT).as_posix()}")
            continue
        clean = strip_comments(path.read_text(encoding="utf-8"))
        if not re.search(r"AnneAI_GetVersionMonth\s*\(\s*\)\s*>=\s*202607\b", clean):
            violations.append(
                f"{path.relative_to(REPO_ROOT).as_posix()}: missing AnneAI_GetVersionMonth() >= 202607 traitor floor"
            )

    # Check l4d_stats.sp remains a thin entry point without direct SQL queries
    if not L4D_STATS_SP.is_file():
        violations.append("missing addons/sourcemod/scripting/extend/l4d_stats.sp")
    else:
        stats_code = mask_comments_and_strings(L4D_STATS_SP.read_text(encoding="utf-8"))
        for m in re.finditer(
            r"\b(SQL_Query|SQL_TQuery|SQL_FastQuery|AnneDB_LockedQuery|AnneDB_LockedFastQuery)\s*\(",
            stats_code,
        ):
            ln = stats_code.count("\n", 0, m.start()) + 1
            violations.append(
                f"addons/sourcemod/scripting/extend/l4d_stats.sp:{ln}: direct {m.group(1)}() violates thin entry point"
            )


def main() -> int:
    violations: list[str] = []
    bucket_ver, active_yyyymm = check_active_release(violations)
    archived_count = check_archived_versions(violations)
    check_version_gates_and_l4d_stats(violations, active_yyyymm)

    if violations:
        print("Infected version wiring violations:", file=sys.stderr)
        for v in violations:
            print(f"  {v}", file=sys.stderr)
        return 1

    print(
        f"Infected version wiring passed (active={bucket_ver}, "
        f"archived={archived_count}, gates=AnnePluginVersion/202607, l4d_stats.sp=thin)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
