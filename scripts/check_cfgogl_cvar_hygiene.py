#!/usr/bin/env python3
"""Verify cfgogl CVar ordering, SetConVarBounds cleanup, and plugin_manager baseline hygiene."""

from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
CFG_ROOT = REPO_ROOT / "cfg"
CFGOGL_ROOT = CFG_ROOT / "cfgogl"
MATCHMODES_PATH = REPO_ROOT / "addons" / "sourcemod" / "configs" / "matchmodes.txt"
UNTRACKED_RESET_PATH = REPO_ROOT / "addons" / "sourcemod" / "configs" / "confogl_untracked_cvar_resets.txt"
AI_PROFILES_PATH = REPO_ROOT / "scripts" / "anne_ai_profiles.json"
ANNE_VERSION_MODES = ("annehappy", "annehappy_hardcore", "annehappy_shotgun", "alone", "hunters", "witchparty", "allcharger")
SCRIPTING_ROOT = REPO_ROOT / "addons" / "sourcemod" / "scripting"
PLUGIN_MANAGER_SP = SCRIPTING_ROOT / "plugin_manager.sp"

EXCLUDED_PREFIXES = (
    "archive/",
    "disabled/",
    "dev_plugins/",
    "sourcemod/",
)
EXCLUDED_PATHS = {
    "optional/AnneHappy/infected_control26-07.sp",
    "optional/AnneHappy/infected_control26-08.sp",
}
EXCLUDED_DIRS = (
    "optional/AnneHappy/infected_control26-07/",
    "optional/AnneHappy/infected_control26-08/",
)

EXTERNAL_BOUNDS_CVARS = ("z_max_player_zombies", "survivor_limit")


def strip_cfg_comment(line: str) -> str:
    out: list[str] = []
    in_quotes = False
    i = 0
    n = len(line)
    while i < n:
        ch = line[i]
        if ch == '\\' and in_quotes and i + 1 < n and line[i + 1] in ('"', '\\'):
            out.append(line[i : i + 2])
            i += 2
            continue
        if ch == '"':
            in_quotes = not in_quotes
            out.append(ch)
        elif not in_quotes and ch == "/" and i + 1 < n and line[i + 1] == "/":
            break
        else:
            out.append(ch)
        i += 1
    return "".join(out).strip()


CfgEvent = tuple[Path, int, str, list[str]]


def cfg_commands(line: str):
    # Semicolons separate commands only outside double-quoted arguments.
    parts = []
    for token in re.findall(r'"(?:\\.|[^"\\])*"|[^\s";]+|;', strip_cfg_comment(line)):
        if token == ";":
            if parts:
                yield parts
            parts = []
        else:
            parts.append(token[1:-1] if token.startswith('"') else token)
    if parts:
        yield parts


def trace_cfg(
    path: Path, mode: str, violations: list[str], parents: tuple[Path, ...] = ()
) -> list[CfgEvent]:
    events: list[CfgEvent] = []
    if not path.is_file():
        violations.append(f"mode {mode}: missing {path.relative_to(REPO_ROOT)}")
        return events

    for lineno, raw in enumerate(path.read_text(encoding="utf-8-sig").splitlines(), 1):
        for parts in cfg_commands(raw):
            cmd, args = parts[0].lower(), parts[1:]
            if cmd != "exec":
                events.append((path, lineno, cmd, args))
                continue

            where = f"mode {mode}: {path.relative_to(REPO_ROOT)}:{lineno}"
            if len(args) != 1 or not args[0]:
                violations.append(f"{where}: expected exec <cfg>")
                continue
            arg = args[0]
            target = (CFG_ROOT / (arg if arg.endswith(".cfg") else arg + ".cfg")).resolve()
            if not target.is_relative_to(CFG_ROOT) or not target.is_file():
                violations.append(f"{where}: missing or invalid exec target {arg!r}")
            elif target == path or target in parents:
                violations.append(f"{where}: recursive exec of {arg!r}")
            else:
                events.extend(trace_cfg(target, mode, violations, parents + (path,)))
    return events


def check_matchmodes(violations: list[str]) -> int:
    if not MATCHMODES_PATH.is_file():
        violations.append("missing addons/sourcemod/configs/matchmodes.txt")
        return 0

    mm_text = "\n".join(strip_cfg_comment(line) for line in MATCHMODES_PATH.read_text(encoding="utf-8").splitlines())
    modes = re.findall(r'"([a-zA-Z0-9_]+)"\s*\{\s*"name"\s*"[^"]+"', mm_text)
    if not modes:
        violations.append("matchmodes.txt: no configured modes found")

    for mode in modes:
        root = CFGOGL_ROOT / mode
        events: list[CfgEvent] = []
        for name in ("generalfixes.cfg", "confogl_plugins.cfg", "sharedplugins.cfg", "confogl.cfg"):
            entry = root / name
            if name in ("generalfixes.cfg", "sharedplugins.cfg") and not entry.is_file():
                entry = CFG_ROOT / name
            events.extend(trace_cfg(entry, mode, violations))

        setcvars_seen = False
        seen: dict[str, tuple[str, str]] = {}
        for path, lineno, cmd, args in events:
            where = f"{path.relative_to(REPO_ROOT)}:{lineno}"
            if cmd == "confogl_setcvars":
                if setcvars_seen or args:
                    violations.append(f"mode {mode}: {where}: duplicate or malformed confogl_setcvars")
                setcvars_seen = True
            elif cmd == "confogl_addcvar":
                if len(args) != 2 or not args[0]:
                    violations.append(f"mode {mode}: {where}: expected confogl_addcvar <name> <value>")
                    continue
                cvar, value = args[0].lower(), args[1]
                if setcvars_seen:
                    violations.append(f"mode {mode}: {where}: confogl_addcvar {cvar} after confogl_setcvars")
                if cvar in seen:
                    first, old_value = seen[cvar]
                    violations.append(
                        f"mode {mode}: {where}: duplicate confogl_addcvar {cvar} {value!r}, "
                        f"first set to {old_value!r} at {first}"
                    )
                else:
                    seen[cvar] = (where, value)

        if not setcvars_seen:
            violations.append(f"mode {mode}: confogl.cfg exec chain never calls confogl_setcvars")

        off = trace_cfg(root / "confogl_off.cfg", mode, violations)
        unloads = [(i, args) for i, (_, _, cmd, args) in enumerate(off) if cmd == "pm_unload_plugins"]
        if unloads != [(len(off) - 1, ["refresh"])]:
            violations.append(f"mode {mode}: confogl_off.cfg must end with a single pm_unload_plugins refresh")
        before_refresh = off[:unloads[0][0]] if unloads else off
        if not any(cmd == "confogl_resetcvars" and not args for _, _, cmd, args in before_refresh):
            violations.append(f"mode {mode}: missing confogl_resetcvars before plugin refresh")

    return len(modes)


def function_body(text: str, name: str) -> str:
    match = re.search(rf"^[\w ]+\b{name}\([^\n]*\)\s*\{{(.*?)^\}}", text, re.M | re.S)
    return re.sub(r"//[^\n]*", "", match.group(1)) if match else ""


def check_plugin_manager_baseline(violations: list[str]) -> None:
    manager = PLUGIN_MANAGER_SP.read_text(encoding="utf-8")
    match = (SCRIPTING_ROOT / "confoglcompmod/ReqMatch.sp").read_text(encoding="utf-8")
    load = function_body(match, "RM_Match_Load")
    if not 0 <= load.find('ServerCommand("pm_unload_plugins match")') < load.find("RM_hSbAllBotGame.SetInt("):
        violations.append("ReqMatch.sp: snapshot must precede the first match CVar write")

    command = function_body(manager, "Cmd_UnloadPlugins")
    if not re.search(r'StrEqual\(sArg, "match".*?if \(entering\).*?IsMatchBusy\(\).*?CaptureCvarBaseline\(\);', command, re.S):
        violations.append("plugin_manager.sp: missing guarded match-entry capture")
    if any("CaptureCvarBaseline(" in function_body(manager, name) for name in ("StartUnload", "FinalizeUnload")):
        violations.append("plugin_manager.sp: never capture mode values during unload or refresh")
    if "FindFirstConCommand(" in manager or "OpenUntrackedCvarFile(" not in function_body(manager, "CaptureCvarBaseline"):
        violations.append("plugin_manager.sp: capture must use the scoped reset list, never the whole server")
    finalize = function_body(manager, "FinalizeUnload")
    if not 0 <= finalize.find("RestoreCvarBaseline();") < finalize.find('ServerCommand("sm plugins refresh")'):
        violations.append("plugin_manager.sp: restore must run before refreshing plugins")
    unload = function_body(match, "RM_Match_Unload")
    if not 0 <= unload.find("PM_PrepareMatchRestore(") < unload.find("RM_RestoreUntrackedCvars();"):
        violations.append("ReqMatch.sp: missing snapshot handoff before fallback reset")
    switch = function_body(match, "RM_CMD_ChangeMatch")
    if "RM_UpdateCfgOn(" in switch or "SetCustomCfg(" in switch:
        violations.append("ReqMatch.sp: do not replace the outgoing mode directory before unload")

    if "sourcemod/player_weapon_attrs_autoload.cfg" not in function_body(manager, "OnPluginStart"):
        violations.append("plugin_manager.sp: pm_refresh_execcfg default must include sourcemod/player_weapon_attrs_autoload.cfg")
    if "pm_match_post_execcfg" not in function_body(manager, "OnPluginStart") or "QueueOptionalMatchPostConfigs();" not in function_body(manager, "CompleteMatchUnload"):
        violations.append("plugin_manager.sp: CompleteMatchUnload must queue pm_match_post_execcfg so sm_fchmatch retains private autoload plugins")
    if (
        "FindMatchPostInsertIndex();" not in function_body(manager, "QueueOptionalMatchPostConfigs")
        or "l4d2_player_attr_db_weapon_config" not in function_body(manager, "IsCommandDependentOnPrivateAttrs")
    ):
        violations.append("plugin_manager.sp: QueueOptionalMatchPostConfigs must insert pm_match_post_execcfg before weapon-preset commands")

    if UNTRACKED_RESET_PATH.is_file() and AI_PROFILES_PATH.is_file():
        resets = {
            line.split("//", 1)[0].strip().lower()
            for line in UNTRACKED_RESET_PATH.read_text(encoding="utf-8").splitlines()
            if line.split("//", 1)[0].strip()
        }
        snap_match = re.search(r"snapshotOnly\[\]\[\]\s*=\s*\{(.*?)\};", manager, re.S)
        snap_only = {x.lower() for x in re.findall(r'"([^"]+)"', snap_match.group(1))} if snap_match else set()
        covered = resets | snap_only

        spec = json.loads(AI_PROFILES_PATH.read_text(encoding="utf-8"))
        shared_cvars = REPO_ROOT / "cfg" / "cfgogl" / "annehappy" / "shared_cvars.cfg"
        # 所有能切换版本的 Anne 模式都跟踪的参数才算已跟踪。
        tracked = set.intersection(*(
            {
                m.lower()
                for cfg in {*(REPO_ROOT / "cfg" / "cfgogl" / mode).glob("*.cfg"), shared_cvars}
                for m in re.findall(r"^\s*confogl_addcvar\s+(\S+)", cfg.read_text(encoding="utf-8", errors="replace"), re.M)
            }
            for mode in ANNE_VERSION_MODES
        ))
        required = set(spec.get("restore_engine_parameters", []))
        for prof in spec.get("profiles", {}).values():
            required.update(prof.get("engine_parameters", {}).keys())
            # 模式配置没有用 confogl_addcvar 跟踪的切版参数也必须登记，否则退出模式后会残留。
            required.update(n for n in prof.get("environment", {}) if n.lower() not in tracked)
            for values in prof.get("mode_parameters", {}).values():
                required.update(n for n in values if n.lower() not in tracked)
            if prof.get("target_rules"):
                required.add("l4d_target_override_config")
            if prof.get("difficulty_config"):
                required.add("ah_ai_dynamic_config")
        required.update(("tongue_miss_delay", "sgspread_ring1_bullets", "sgspread_ring1_factor", "sgspread_center_pellet"))

        missing = sorted(c for c in required if c.lower() not in covered)
        if missing:
            violations.append(
                f"confogl_untracked_cvar_resets.txt: missing archive/engine baseline CVars: {', '.join(missing)}"
            )


def active_source_files() -> list[Path]:
    output = subprocess.check_output(["git", "-C", str(REPO_ROOT), "ls-files", "-z"])
    files: list[Path] = []
    source_prefix = SCRIPTING_ROOT.relative_to(REPO_ROOT).as_posix() + "/"
    for raw in output.split(b"\0"):
        if not raw:
            continue
        rel = raw.decode("utf-8", errors="surrogateescape")
        if not rel.startswith(source_prefix) or not rel.endswith((".sp", ".inc")):
            continue
        sub = rel[len(source_prefix) :]
        if sub in EXCLUDED_PATHS or sub.startswith(EXCLUDED_PREFIXES) or sub.startswith(EXCLUDED_DIRS):
            continue
        p = REPO_ROOT / rel
        if p.is_file() and not p.is_symlink():
            files.append(p)
    return sorted(files)


def check_external_bounds_and_unload_hygiene(violations: list[str]) -> None:
    for path in active_source_files():
        rel = path.relative_to(REPO_ROOT).as_posix()
        text = path.read_text(encoding="utf-8", errors="replace")
        # Strip line comments for lightweight checks
        code = re.sub(r"//[^\n]*", "", text)

        if "SetConVarBounds(" in code or ".SetBounds(" in code:
            for ext_cvar in EXTERNAL_BOUNDS_CVARS:
                if f'"{ext_cvar}"' in code:
                    # Must save original bounds via GetBounds so OnPluginEnd can restore them
                    if "GetBounds(" not in code:
                        violations.append(
                            f"{rel}: mutates bounds on external ConVar {ext_cvar!r} without saving original GetBounds() for unload restore"
                        )
                    if "OnPluginEnd" not in code and "RestoreExternalConVars" not in code:
                        violations.append(
                            f"{rel}: mutates bounds on external ConVar {ext_cvar!r} without OnPluginEnd/RestoreExternalConVars cleanup"
                        )

    # Guard known match-unload interaction hooks
    unload_hook_requirements = (
        ("addons/sourcemod/scripting/optional/AnneHappy/anne_cvar_shield.sp", "LGO_OnMatchModeUnloaded"),
        ("addons/sourcemod/scripting/optional/l4d2_tank_props_glow.sp", "g_bOrigTankPropFade"),
        ("addons/sourcemod/scripting/optional/AnneHappy/infected_control.sp", "RestoreExternalConVars"),
    )
    for rel, token in unload_hook_requirements:
        p = REPO_ROOT / rel
        if not p.is_file():
            violations.append(f"missing {rel}")
            continue
        if token not in p.read_text(encoding="utf-8", errors="replace"):
            violations.append(f"{rel}: missing required unload-hygiene symbol {token!r}")

    for name, restore in (
        ("AnneHappy/annehappy_dynamic_ai_difficulty.sp", "RestoreControlledCvars(true)"),
        ("AnneHappy/l4d_tank_damage_announce.sp", "RestoreTankHealth()"),
        ("AnneHappy/ai_tank_2.sp", "RestoreTankCvars()"),
        ("l4d_mapbased_cvars.sp", "ResetMapPrefs()"),
    ):
        source = (SCRIPTING_ROOT / "optional" / name).read_text(encoding="utf-8")
        if restore not in function_body(source, "LGO_OnMatchModeUnloaded"):
            violations.append(f"{name}: must call {restore} before Confogl resets mode CVars")


def main() -> int:
    violations: list[str] = []
    mode_count = check_matchmodes(violations)
    check_plugin_manager_baseline(violations)
    check_external_bounds_and_unload_hygiene(violations)

    if violations:
        print("cfgogl CVar hygiene violations:", file=sys.stderr)
        for v in violations:
            print(f"  {v}", file=sys.stderr)
        return 1

    print(
        f"cfgogl CVar hygiene passed ({mode_count} modes verified, plugin_manager baseline & external bounds cleanup intact)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
