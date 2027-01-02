#!/usr/bin/env python3
"""Static checks and C++17 runtime harness for infected_control wave timing.

Compiles and executes a C++17 probe directly against the actual SourcePawn
implementations in wave_decider.inc, anti_baiter.inc, difficulty_strategy.inc,
client_state.inc, utils.inc, wave_spawn_report.inc, and traitor_mode.inc, plus
static/AST checks on wave_control.inc, traitor_mode.inc, wave_spawn_report.inc,
config.inc, and infected_control.sp.
"""

from __future__ import annotations

from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
IC_DIR = ROOT / "addons/sourcemod/scripting/optional/AnneHappy/infected_control"
IC_SP = ROOT / "addons/sourcemod/scripting/optional/AnneHappy/infected_control.sp"
# 保底版本与现版共用诱敌放波契约；以下是现版独有、保底版本没有的参数与实现。
ARCHIVE_TAG = "26-08"
ACTIVE_ONLY_CVARS = {"inf_max_spawns_per_frame", "inf_teleport_reuse_entity", "inf_spawn_perf_stats"}


def strip_comments_and_strings(source: str) -> str:
    """Replace comments and string/char literals with spaces, preserving newlines."""
    out = []
    i = 0
    n = len(source)
    while i < n:
        ch = source[i]
        nxt = source[i + 1] if i + 1 < n else ""
        if ch == "/" and nxt == "/":
            i += 2
            while i < n and source[i] != "\n":
                i += 1
        elif ch == "/" and nxt == "*":
            i += 2
            while i + 1 < n and not (source[i] == "*" and source[i + 1] == "/"):
                if source[i] == "\n":
                    out.append("\n")
                i += 1
            i += 2
        elif ch in ('"', "'"):
            quote = ch
            out.append(" ")
            i += 1
            while i < n:
                if source[i] == "\\" and i + 1 < n:
                    i += 2
                    continue
                if source[i] == quote:
                    i += 1
                    break
                if source[i] == "\n":
                    out.append("\n")
                i += 1
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def extract_block(source: str, pattern: str) -> str:
    """Extract a top-level brace-delimited block (function, enum, struct) by regex."""
    match = re.search(pattern, source, re.M)
    if not match:
        raise AssertionError(f"Could not find block matching: {pattern}")
    start = match.start()
    opening = source.index("{", start)
    depth = 1
    pos = opening + 1
    in_line_comment = False
    in_block_comment = False
    in_quote = None
    while pos < len(source) and depth > 0:
        ch = source[pos]
        nxt = source[pos + 1] if pos + 1 < len(source) else ""
        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
        elif in_block_comment:
            if ch == "*" and nxt == "/":
                in_block_comment = False
                pos += 1
        elif in_quote is not None:
            if ch == "\\":
                pos += 1
            elif ch == in_quote:
                in_quote = None
        else:
            if ch == "/" and nxt == "/":
                in_line_comment = True
                pos += 1
            elif ch == "/" and nxt == "*":
                in_block_comment = True
                pos += 1
            elif ch in ('"', "'"):
                in_quote = ch
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
        pos += 1
    if depth != 0:
        raise AssertionError(f"Unbalanced braces in block matching: {pattern}")
    return source[start:pos]


def extract_function(source: str, name: str) -> str:
    return extract_block(
        source,
        rf"^(?:(?:stock|static|public)\s+)*[A-Za-z_]\w*\s+{re.escape(name)}\s*\(",
    )


def strip_include_guard(source: str) -> str:
    lines = source.splitlines()
    if (
        len(lines) >= 4
        and lines[0].startswith("#if defined ")
        and "#endinput" in lines[1]
        and lines[2].startswith("#endif")
    ):
        return "\n".join(lines[4:])
    return source


def parse_convars(source: str) -> dict[str, str]:
    """Extract CreateConVar(name, default, ...) defaults from SourcePawn source."""
    cleaned = []
    # Strip comments while preserving strings.
    i = 0
    n = len(source)
    while i < n:
        ch = source[i]
        nxt = source[i + 1] if i + 1 < n else ""
        if ch == "/" and nxt == "/":
            while i < n and source[i] != "\n":
                i += 1
        elif ch == "/" and nxt == "*":
            i += 2
            while i + 1 < n and not (source[i] == "*" and source[i + 1] == "/"):
                if source[i] == "\n":
                    cleaned.append("\n")
                i += 1
            i += 2
        else:
            cleaned.append(ch)
            i += 1
    text = "".join(cleaned)
    result: dict[str, str] = {}
    for match in re.finditer(r'CreateConVar\(\s*"([^"]+)"\s*,\s*"([^"]*)"', text, re.S):
        result[match.group(1)] = match.group(2)
    return result


def zero_init_local_decls(source: str) -> str:
    """Zero-initialize uninitialized scalar/array local declarations for C++ parity."""
    type_pat = r"(?:int|float|bool|char|Vec|WaveDecisionState|AntiBaitState|TraitorState|WaveSpawnMode)"
    decl_line_re = re.compile(
        rf"^([ \t]+)({type_pat})\s+([^;{{}}()\n=]+);([ \t]*(?://.*)?)$",
        re.M,
    )

    def repl(match: re.Match[str]) -> str:
        indent, typ, vars_str, comment = match.groups()
        # Skip control flow keywords or return statements just in case.
        if typ in ("return", "else", "case"):
            return match.group(0)
        parts = [p.strip() for p in vars_str.split(",")]
        vec_items = []
        plain_items = []
        for part in parts:
            if typ == "float" and part.endswith("[3]"):
                vec_items.append(f"Vec {part[:-3]}{{}};")
            elif typ == "float" and part.endswith("][3]"):
                # e.g. pos[MAX_FORMATION_SLOTS][3]
                base = part[:-3]
                vec_items.append(f"Vec {base}{{}};")
            else:
                plain_items.append(f"{part}{{}}")
        out_parts = []
        if plain_items:
            out_parts.append(f"{typ} " + ", ".join(plain_items) + ";")
        out_parts.extend(vec_items)
        return f"{indent}" + " ".join(out_parts) + comment

    return decl_line_re.sub(repl, source)


def fix_switch_breaks(source: str) -> str:
    """Convert SourcePawn non-fallthrough switch cases to C++ explicit breaks."""
    out = []
    i = 0
    n = len(source)
    while i < n:
        match = re.search(r"\bswitch\s*\(", source[i:])
        if not match:
            out.append(source[i:])
            break
        sw_start = i + match.start()
        out.append(source[i:sw_start])
        # Find opening '{' of switch body.
        open_brace = source.index("{", sw_start)
        out.append(source[sw_start : open_brace + 1])
        pos = open_brace + 1
        depth = 1
        body_start = pos
        while pos < n and depth > 0:
            ch = source[pos]
            if ch == "/" and pos + 1 < n and source[pos + 1] == "/":
                pos = source.find("\n", pos)
                if pos == -1:
                    pos = n
                continue
            if ch == "/" and pos + 1 < n and source[pos + 1] == "*":
                end_c = source.find("*/", pos + 2)
                pos = n if end_c == -1 else end_c + 2
                continue
            if ch in ('"', "'"):
                q = ch
                pos += 1
                while pos < n:
                    if source[pos] == "\\":
                        pos += 2
                        continue
                    if source[pos] == q:
                        pos += 1
                        break
                    pos += 1
                continue
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    break
            pos += 1
        body = source[body_start:pos]
        # Process case/default arms at depth 0 inside body.
        arm_lines = []
        d = 0
        for line in body.splitlines(keepends=True):
            stripped = strip_comments_and_strings(line)
            if d == 0:
                if re.match(r"^\s*(?:case\b[^:]*:|default\s*:)\s*[^;{}]+;\s*$", stripped):
                    semi = line.rfind(";")
                    line = line[: semi + 1] + " break;" + line[semi + 1 :]
            d += stripped.count("{") - stripped.count("}")
            if d == 0 and re.match(r"^\s*\}\s*$", stripped):
                # Closing brace of a `case X: { ... }` block at switch depth.
                if arm_lines and "break;" not in strip_comments_and_strings(arm_lines[-1]):
                    indent = re.match(r"^(\s*)", line).group(1)
                    line = f"{indent}    break;\n" + line
            arm_lines.append(line)
        out.append("".join(arm_lines))
        out.append("}")
        i = pos + 1
    return "".join(out)


def sp_to_cpp(source: str) -> str:
    """Translate a clean subset of SourcePawn into C++17 while keeping logic intact."""
    # Remove SourcePawn-only keywords/qualifiers outside strings.
    source = re.sub(r"\bstock\s+", "", source)
    source = re.sub(r"\bpublic\s+", "", source)
    source = re.sub(r"\bview_as<([^>]+)>", r"static_cast<\1>", source)
    source = re.sub(r"\bnull\b", "nullptr", source)
    source = re.sub(r"\bthis\.", "this->", source)
    source = fix_switch_breaks(source)

    # Zero-initialize local declarations (and convert float[3] / float[][3] locals to Vec)
    # BEFORE converting array parameter types.
    source = zero_init_local_decls(source)

    # Convert 2D char string tables: static const char name[][] = -> static const char* name[] =
    source = re.sub(
        r"\b(static\s+)?const\s+char\s+(\w+)\[\]\[\]",
        lambda m: f"{m.group(1) or ''}const char* {m.group(2)}[]",
        source,
    )
    # Convert SourcePawn char[] / const char[] parameter types (brackets before or after name).
    source = re.sub(r"\bconst\s+char\[\]\s+(\w+)", r"const char* \1", source)
    source = re.sub(r"\bconst\s+char\s+(\w+)\[\]", r"const char* \1", source)
    source = re.sub(r"\bchar\[\]\s+(\w+)", r"char* \1", source)
    source = re.sub(r"\bchar\s+(\w+)\[\]", r"char* \1", source)

    # Convert 3D vector struct fields and function parameters to Vec (std::array<float, 3>).
    source = re.sub(r"const\s+float\s+(\w+)\[3\]", r"const Vec &\1", source)
    source = re.sub(r"float\s+(\w+)\[3\](\s*[,)])", r"Vec &\1\2", source)
    source = re.sub(r"float\s+(\w+)\[3\]\s*;", r"Vec \1{};", source)
    source = re.sub(r"float\s+(\w+)(\[[^\]]+\])\[3\]\s*;", r"Vec \1\2{};", source)

    # Convert variadic debug helpers using VFormat -> C++ va_list + vsnprintf.
    source = re.sub(r"const char\*\s+(\w+),\s*any\s+\.\.\.", r"const char* \1, ...", source)
    source = re.sub(
        r"VFormat\(\s*(\w+)\s*,\s*(?:sizeof\s*\(\s*\w+\s*\)|sizeof\s+\w+)\s*,\s*(\w+)\s*,\s*\d+\s*\);",
        r"va_list _ap; va_start(_ap, \2); std::vsnprintf(\1, int(std::size(\1)), \2, _ap); va_end(_ap);",
        source,
    )

    # Convert SourcePawn sizeof(arr) / sizeof arr -> int(std::size(arr)).
    source = re.sub(
        r"\bsizeof\s*\(\s*([A-Za-z_]\w*)\s*\)|\bsizeof\s+([A-Za-z_]\w*)",
        lambda m: f"int(std::size({m.group(1) or m.group(2)}))",
        source,
    )

    # Convert `enum struct Foo { ... }` and `enum Foo { ... }` to C++ with trailing `;`.
    source = re.sub(r"\benum\s+struct\s+(\w+)", r"struct \1", source)
    # Append `;` after top-level enum/struct closing `}` that lacks one.
    lines = source.splitlines()
    fixed_lines = []
    in_type_def = False
    brace_depth = 0
    for line in lines:
        stripped = line.strip()
        if not in_type_def and re.match(r"^(?:enum|struct)\s+\w+", stripped):
            in_type_def = True
            brace_depth = 0
        if in_type_def:
            code_part = strip_comments_and_strings(line)
            brace_depth += code_part.count("{") - code_part.count("}")
            if brace_depth <= 0 and "}" in code_part:
                if not re.search(r"\}\s*;", code_part):
                    idx = line.rfind("}")
                    line = line[: idx + 1] + ";" + line[idx + 1 :]
                in_type_def = False
        fixed_lines.append(line)
    source = "\n".join(fixed_lines)

    # Zero-initialize remaining local declarations just like SourcePawn does.
    return "\n".join(fixed_lines)


def run_static_checks(archived: bool = False) -> dict[str, str]:
    """Verify static contracts on config, wave_decider, wave_control, traitor_mode, report."""
    config_src = (IC_DIR / "config.inc").read_text(encoding="utf-8")
    perf_cfg_src = (IC_DIR / "spawn_perf_config.inc").read_text(encoding="utf-8")
    wave_decider_src = (IC_DIR / "wave_decider.inc").read_text(encoding="utf-8")
    wave_control_src = (IC_DIR / "wave_control.inc").read_text(encoding="utf-8")
    traitor_src = (IC_DIR / "traitor_mode.inc").read_text(encoding="utf-8")
    anti_baiter_src = (IC_DIR / "anti_baiter.inc").read_text(encoding="utf-8")
    report_src = (IC_DIR / "wave_spawn_report.inc").read_text(encoding="utf-8")
    main_sp = IC_SP.read_text(encoding="utf-8")

    cvars = parse_convars(config_src)
    cvars.update(parse_convars(perf_cfg_src))

    expected_defaults = {
        "versus_special_respawn_interval": "16.0",
        "l4d_infected_limit": "6",
        "inf_ai_difficulty_link": "1",
        "inf_ai_difficulty_fallback_level": "3",
        "inf_ai_wave_check_time": "16.0 12.0 10.0 8.0 6.0 6.0" if archived else "14.0 14.0 10.0 8.0 8.0 6.0",
        "inf_ai_wave_low_si_ratio": "0.12 0.20 0.27 0.34 0.50 0.50",
        "inf_antibait_enable": "1",
        "inf_AntiBaitMode": "1",
        "inf_antibait_grace": "8.0",
        "inf_antibait_window": "12.0",
        "inf_antibait_progress_pct": "4",
        "inf_antibait_progress_dist": "1000.0",
        "inf_antibait_recover": "4.0",
        "inf_antibait_arm_before": "4.0",
        "inf_antibait_hold_confirm": "2.0",
        "inf_antibait_release_confirm": "2.0",
        "inf_antibait_spread_confirm": "3.0",
        "inf_antibait_action": "2",
        "inf_antibait_cluster_dist": "800.0",
        "inf_antibait_team_dist": "1500.0",
        "inf_antibait_pair_dist": "800.0",
        "inf_antibait_isolate_dist": "1200.0",
        "inf_antibait_tank_pressure_dist": "1200.0",
        "inf_antibait_lowhp": "40",
        "inf_antibait_lure_enable": "1",
        "inf_antibait_lure_timeout": "8.0",
        "inf_max_spawns_per_frame": "1",
        "inf_spawn_perf_stats": "0",
        "inf_teleport_reuse_entity": "1",
    }
    for name, expected in expected_defaults.items():
        if archived and name in ACTIVE_ONLY_CVARS:
            continue
        actual = cvars.get(name)
        if actual != expected:
            raise AssertionError(
                f"ConVar {name} default mismatch: expected {expected!r}, got {actual!r}"
            )

    # Contract (5): No lastSpawnTime gap gate in wave_decider.inc or wave_control.inc.
    for fname, text in (("wave_decider.inc", wave_decider_src), ("wave_control.inc", wave_control_src)):
        stripped = strip_comments_and_strings(text)
        pat = (
            r"\b(?:lastSpawnTime|g_LastSpawnTime|g_LastSpawnOkTime|lastSuccessAt|lastNormalSuccessAt|firstSpawnAt|lastSpawnSecs)\b"
            if fname == "wave_decider.inc"
            else r"\b(?:lastSpawnTime|g_LastSpawnTime|g_LastSpawnOkTime|lastSuccessAt|lastNormalSuccessAt|firstSpawnAt)\b"
        )
        forbidden = re.findall(pat, stripped)
        if forbidden:
            raise AssertionError(f"Contract (5) violated in {fname}: found {forbidden}")

    wd_stripped = strip_comments_and_strings(wave_decider_src)
    assert "timerElapsed = now - this.timerStartTime" in wd_stripped
    assert "if (timerElapsed >= interval)" in wd_stripped
    wc_stripped = strip_comments_and_strings(wave_control_src)
    assert "AntiBait_Update();" in wc_stripped and "WaveDecider_Update();" in wc_stripped
    assert "Traitor_AdjustWaveSpawnBudget(gCV.iSiLimit, waveNumber)" in wc_stripped

    # Contract (12): Traitor materialization in SpawnAllowed must NOT gate on totalSI / l4d_infected_limit,
    # whereas AI spawn path in OnGameFrame enforces gST.totalSI < gCV.iSiLimit.
    traitor_no_cap_fns = [
        "L4D_OnMaterializeFromGhostPre",
        "Traitor_CheckQueuedEligibility",
        "Traitor_CheckUseLimit",
        "Traitor_CanSelectClassThisRound",
        "Traitor_IsClassSelectable",
        "Traitor_CheckRegistrationAccess",
    ]
    for fn_name in traitor_no_cap_fns:
        fn_code = strip_comments_and_strings(extract_function(traitor_src, fn_name))
        if re.search(r"\b(?:totalSI|iSiLimit|l4d_infected_limit)\b", fn_code):
            raise AssertionError(
                f"Contract (12) violated: {fn_name} in traitor_mode.inc references totalSI/iSiLimit"
            )

    pre_fn = strip_comments_and_strings(extract_function(traitor_src, "L4D_OnMaterializeFromGhostPre"))
    assert "g_ITState[client] != Traitor_SpawnAllowed" in pre_fn
    assert "gST.waveIndex < g_ITReleaseWave[client]" in pre_fn
    post_fn = strip_comments_and_strings(extract_function(traitor_src, "L4D_OnMaterializeFromGhost"))
    assert "g_ITState[client] != Traitor_SpawnAllowed" in post_fn
    assert "gST.totalSI++" in post_fn
    if re.search(r"\b(?:iSiLimit|l4d_infected_limit)\b", post_fn) or re.search(
        r"totalSI\s*(?:>=|<=|>|<|==|!=)|(?:>=|<=|>|<|==|!=)\s*[\w.]*totalSI", post_fn
    ):
        raise AssertionError("Contract (12) violated: L4D_OnMaterializeFromGhost gates on totalSI/iSiLimit")

    on_game_frame = strip_comments_and_strings(extract_function(main_sp, "OnGameFrame"))
    assert "if (gST.totalSI >= gCV.iSiLimit)" in on_game_frame
    assert "&& gST.totalSI < gCV.iSiLimit)" in on_game_frame
    assert on_game_frame.index("if (gST.totalSI >= gCV.iSiLimit)") < on_game_frame.index(
        "TryNormalSpawnOnce("
    )
    assert on_game_frame.index("if (gST.totalSI >= gCV.iSiLimit)") < on_game_frame.index(
        "TryTeleportSpawnOnce("
    )

    if not archived:
        # Teleport-reuse burst must not starve normal spawning: pending searches count as
        # deferred, the burst only uses part of the per-frame attempt budget, and it only
        # monopolizes the frame when the relocation cap or full time budget is hit.
        attempts_src = (IC_DIR / "spawn_attempts.inc").read_text(encoding="utf-8")
        reuse_burst = strip_comments_and_strings(
            extract_function(attempts_src, "SpawnAttempts_ProcessTeleportReuseBurst")
        )
        assert "reuseAttemptBudget" in reuse_burst
        if "burstAttempts >= gCV.iSpawnAttemptsPerFrame" in reuse_burst:
            raise AssertionError("Teleport reuse burst still monopolizes frame on attempt count")
        reuse_once = extract_function(attempts_src, "TryTeleportReuseOnce")
        pending_block = re.search(
            r"if \(searchResult == SpawnSearch_Pending\)\s*\{(.*?)\}", reuse_once, re.S
        )
        if not pending_block or "deferred = true" not in pending_block.group(1):
            raise AssertionError("Teleport reuse pending search must mark deferred = true")

    # Contract (14): wave_spawn_report.inc logs timing events & durations.
    for token in (
        "event=countdown_start",
        "event=hold_start",
        "event=hold_clear_candidate",
        "event=hold_release",
        "[SpawnWave][Summary]",
        "killPhaseMs=%.1f",
        "countdownMs=%.1f",
        "antiBaitExtendedMs=%.1f",
    ):
        if token not in report_src:
            raise AssertionError(f"Contract (14) violated: missing {token!r} in wave_spawn_report.inc")

    # Anti-Bait multi-flag blocked telemetry and AB_Off / event reset cleanliness.
    raw_ab_update = extract_function(anti_baiter_src, "AntiBait_Update")
    blocked_m = re.search(r'AntiBait_Debug\s*\(\s*"blocked\s+[^"]*"', raw_ab_update)
    if not blocked_m:
        raise AssertionError(
            'Anti-Bait telemetry violated: missing AntiBait_Debug("blocked ...") in AntiBait_Update'
        )
    for flag_tok in ("allPinned=%d", "scriptedEvent=%d", "tankPressure=%d", "lowHpNoMeds=%d"):
        if flag_tok not in blocked_m.group(0):
            raise AssertionError(
                f'Anti-Bait telemetry violated: AntiBait_Debug("blocked ...") missing {flag_tok!r}'
            )
    ab_event_fn = strip_comments_and_strings(
        extract_function(anti_baiter_src, "AntiBait_OnEventPressureStarted")
    )
    if "gAB.Reset()" not in ab_event_fn or "AB_Off" not in ab_event_fn:
        raise AssertionError(
            "Anti-Bait event-bypass violated: AntiBait_OnEventPressureStarted must Reset() and enter AB_Off"
        )

    # Anti-Bait lure teleport exemption and MASK_PLAYERSOLID spawn-pool guard.
    tp_mon_src = (IC_DIR / "teleport_monitor.inc").read_text(encoding="utf-8")
    if "AntiBait_IsLureClient(" not in strip_comments_and_strings(tp_mon_src):
        raise AssertionError(
            "Anti-Bait lure violated: teleport_monitor.inc must exempt AntiBait_IsLureClient()"
        )
    if not archived:
        vis_src = (IC_DIR / "visibility.inc").read_text(encoding="utf-8")
        if "#define MASK_SPAWN_SOLID_IC MASK_PLAYERSOLID" not in vis_src:
            raise AssertionError(
                "Spawn pool violated: visibility.inc must define MASK_SPAWN_SOLID_IC MASK_PLAYERSOLID"
            )
        stuck_filter = re.sub(r"//.*", "", extract_function(vis_src, "TraceFilter_Stuck"))
        if "env_player_blocker" in stuck_filter:
            raise AssertionError(
                "Spawn pool violated: TraceFilter_Stuck must not skip env_player_blocker"
            )

    return cvars


def hoist_enums_and_forward_decls(cpp_code: str) -> str:
    """Hoist top-level C++ enums and emit top-level function forward declarations
    so cross-include SourcePawn calls (single-TU) compile cleanly regardless of include order."""
    # 1. Extract top-level `enum ... { ... };` blocks (both named and unnamed, excluding `struct`).
    hoisted_enums: list[str] = []
    remaining_parts: list[str] = []
    pos = 0
    n = len(cpp_code)
    depth = 0
    in_lc = False
    in_bc = False
    in_q: str | None = None
    line_start = 0

    def find_block_end(start_brace: int) -> int:
        d = 1
        p = start_brace + 1
        lc = False
        bc = False
        q: str | None = None
        while p < n and d > 0:
            c = cpp_code[p]
            nx = cpp_code[p + 1] if p + 1 < n else ""
            if lc:
                if c == "\n":
                    lc = False
            elif bc:
                if c == "*" and nx == "/":
                    bc = False
                    p += 1
            elif q is not None:
                if c == "\\":
                    p += 1
                elif c == q:
                    q = None
            else:
                if c == "/" and nx == "/":
                    lc = True
                    p += 1
                elif c == "/" and nx == "*":
                    bc = True
                    p += 1
                elif c in ('"', "'"):
                    q = c
                elif c == "{":
                    d += 1
                elif c == "}":
                    d -= 1
            p += 1
        # Consume optional trailing `;`
        while p < n and cpp_code[p] in " \t":
            p += 1
        if p < n and cpp_code[p] == ";":
            p += 1
        return p

    # Walk lines/tokens at top level (depth == 0) to hoist `enum` blocks cleanly.
    i = 0
    last_emit = 0
    while i < n:
        c = cpp_code[i]
        nx = cpp_code[i + 1] if i + 1 < n else ""
        if in_lc:
            if c == "\n":
                in_lc = False
                line_start = i + 1
            i += 1
            continue
        if in_bc:
            if c == "*" and nx == "/":
                in_bc = False
                i += 2
                continue
            if c == "\n":
                line_start = i + 1
            i += 1
            continue
        if in_q is not None:
            if c == "\\":
                i += 2
                continue
            if c == in_q:
                in_q = None
            i += 1
            continue
        if c == "/" and nx == "/":
            in_lc = True
            i += 2
            continue
        if c == "/" and nx == "*":
            in_bc = True
            i += 2
            continue
        if c in ('"', "'"):
            in_q = c
            i += 1
            continue
        if depth == 0 and i == line_start:
            m_enum = re.match(r"[ \t]*enum(?:\s+\w+)?\s*(?:\n[ \t]*)?\{", cpp_code[i:])
            if m_enum:
                brace_pos = i + m_enum.end() - 1
                end_pos = find_block_end(brace_pos)
                remaining_parts.append(cpp_code[last_emit:i])
                hoisted_enums.append(cpp_code[i:end_pos].strip())
                last_emit = end_pos
                i = end_pos
                if i < n and cpp_code[i] == "\n":
                    i += 1
                    line_start = i
                continue
        if c == "{":
            depth += 1
        elif c == "}":
            depth = max(0, depth - 1)
        elif c == "\n":
            line_start = i + 1
        i += 1
    remaining_parts.append(cpp_code[last_emit:])
    body_code = "".join(remaining_parts)

    # 2. Extract top-level function headers (at brace depth 0) for forward declarations.
    fwd_decls: list[str] = []
    seen_names: set[str] = set()
    # Skip structs & function bodies cleanly by tracking depth across body_code.
    depth = 0
    in_lc = False
    in_bc = False
    in_q = None
    i = 0
    m_len = len(body_code)
    line_start = 0
    fn_hdr_re = re.compile(
        r"[ \t]*((?:static\s+)?(?:const\s+)?[A-Za-z_]\w*(?:\s*\*|\s*&)?\s+([A-Za-z_]\w*)\s*\(([^;{}]*)\))\s*(?:\n[ \t]*)?\{",
        re.S,
    )
    while i < m_len:
        c = body_code[i]
        nx = body_code[i + 1] if i + 1 < m_len else ""
        if in_lc:
            if c == "\n":
                in_lc = False
                line_start = i + 1
            i += 1
            continue
        if in_bc:
            if c == "*" and nx == "/":
                in_bc = False
                i += 2
                continue
            if c == "\n":
                line_start = i + 1
            i += 1
            continue
        if in_q is not None:
            if c == "\\":
                i += 2
                continue
            if c == in_q:
                in_q = None
            i += 1
            continue
        if c == "/" and nx == "/":
            in_lc = True
            i += 2
            continue
        if c == "/" and nx == "*":
            in_bc = True
            i += 2
            continue
        if c in ('"', "'"):
            in_q = c
            i += 1
            continue
        if depth == 0 and i == line_start:
            # Skip preprocessor lines and struct definitions
            m_fn = fn_hdr_re.match(body_code, i)
            if m_fn:
                sig_raw = m_fn.group(1)
                fname = m_fn.group(2)
                if fname not in ("if", "for", "while", "switch", "else", "struct", "enum", "return") and fname not in seen_names:
                    # Strip default parameter values in forward declarations so definitions can keep theirs
                    ret_and_name, params = sig_raw.split("(", 1)
                    params = params.rsplit(")", 1)[0]
                    clean_params = []
                    for p_item in params.split(","):
                        p_clean = re.sub(r"\s*=\s*[^,]+$", "", p_item.strip())
                        if p_clean:
                            clean_params.append(p_clean)
                    decl = f"{ret_and_name.strip()}({', '.join(clean_params)});"
                    fwd_decls.append(decl)
                    seen_names.add(fname)
                # Advance to opening brace so depth tracking skips body
                i = m_fn.end() - 1
                depth += 1
                i += 1
                continue
        if c == "{":
            depth += 1
        elif c == "}":
            depth = max(0, depth - 1)
        elif c == "\n":
            line_start = i + 1
        i += 1

    parts = []
    if hoisted_enums:
        parts.append("// Hoisted enums for cross-include visibility\n" + "\n\n".join(hoisted_enums))
    if fwd_decls:
        parts.append("// Auto-generated cross-include forward declarations\n" + "\n".join(fwd_decls))
    parts.append(body_code)
    return "\n\n".join(parts)


def build_cpp_source(cvars: dict[str, str], archived: bool = False) -> str:
    utils_src = strip_include_guard((IC_DIR / "utils.inc").read_text(encoding="utf-8"))
    config_src = (IC_DIR / "config.inc").read_text(encoding="utf-8")
    diff_src = strip_include_guard((IC_DIR / "difficulty_strategy.inc").read_text(encoding="utf-8"))
    client_src = strip_include_guard((IC_DIR / "client_state.inc").read_text(encoding="utf-8"))
    score_types_src = strip_include_guard((IC_DIR / "spawn_score_types.inc").read_text(encoding="utf-8"))
    anti_bait_src = strip_include_guard((IC_DIR / "anti_baiter.inc").read_text(encoding="utf-8"))
    wave_decider_src = strip_include_guard((IC_DIR / "wave_decider.inc").read_text(encoding="utf-8"))
    report_src = strip_include_guard((IC_DIR / "wave_spawn_report.inc").read_text(encoding="utf-8"))
    traitor_src = strip_include_guard((IC_DIR / "traitor_mode.inc").read_text(encoding="utf-8"))
    main_sp = IC_SP.read_text(encoding="utf-8")

    # Extract exact difficulty default arrays from config.inc.
    default_arrays = "\n".join(
        line
        for line in config_src.splitlines()
        if line.startswith("static const float DEFAULT_AI_")
    )

    # Extract required functions from client_state.inc.
    client_fn_names = [
        "IsValidClient",
        "IsValidSurvivor",
        "IsGhost",
        "IsActiveTank",
        "IsSurvivorHangingFromLedge",
        "IsPinned",
        "IsSurvivorBiled",
        "IsEligibleSpawnTarget",
        "Survivors_AllPinnedOrDown",
        "AreAtLeastHalfSurvivorsDownOrDead",
        "IsAnyTankOrAboveHalfSurvivorDownOrDied",
        "IsTankPressureActive",
        "EmitRushmanForward",
    ]
    client_fns = "\n\n".join(extract_function(client_src, n) for n in client_fn_names)

    # Extract SIClass enum from spawn_score_types.inc.
    si_enum = extract_block(score_types_src, r"^enum SIClass\b")
    attempts_src = (IC_DIR / "spawn_attempts.inc").read_text(encoding="utf-8")
    # 重试队列与由高到低评分是现版独有实现，保底版本不含，对应断言由 ACTIVE_ONLY 关闭。
    retry_state = "" if archived else extract_block(attempts_src, r"^enum struct SpawnRetryState\b")
    score_src = (IC_DIR / "spawn_score.inc").read_text(encoding="utf-8")
    position_scoring = "" if archived else "\n".join([
        re.search(r"^#define SPAWN_SCORE_LOW_HEIGHT_STEP_UNITS\s+[\d.]+", score_src, re.M).group(),
        *(extract_function(score_src, name) for name in (
            "SpawnScore_IsCloseAssaultClass", "SpawnScore_GetBehindRejectGap",
            "SpawnScore_IsBehindSoftened", "SpawnScore_IsBehindBeyondGap",
            "SpawnScore_ShouldRejectBehindFlow", "ComputeBehindFlowPenalty",
            "ComputeLowHeightPenalty", "SpawnScore_ApplyPositionPenalties",
        )),
    ])

    # Extract WaveSpawnMode, WaveSpawnReportState, g_WaveSpawnReport and timing/print functions from wave_spawn_report.inc.
    report_parts = [
        re.search(r"^#define WAVE_REPORT_API_SAMPLE_CAP\s+\d+", report_src, re.M).group(),
        extract_block(report_src, r"^enum WaveSpawnMode\b"),
        extract_block(report_src, r"^enum struct WaveSpawnReportState\b"),
        "static WaveSpawnReportState g_WaveSpawnReport;",
        extract_function(report_src, "WaveSpawnReport_GetModeName"),
        extract_function(report_src, "WaveSpawnReport_PercentileIndex"),
        extract_function(report_src, "WaveSpawnReport_BeginInternal"),
        extract_function(report_src, "WaveSpawnReport_Begin"),
        extract_function(report_src, "WaveSpawnReport_RecordCountdownStart"),
        extract_function(report_src, "WaveSpawnReport_RecordAntiBaitHoldStart"),
        extract_function(report_src, "WaveSpawnReport_RecordAntiBaitHoldClearCandidate"),
        extract_function(report_src, "WaveSpawnReport_RecordAntiBaitHoldEnd"),
        extract_function(report_src, "WaveSpawnReport_Print"),
        extract_function(report_src, "WaveSpawnReport_End"),
        extract_function(report_src, "WaveSpawnReport_Reset"),
    ]
    report_subset = "\n\n".join(report_parts)

    # Extract TraitorState enum + materialization entry points from traitor_mode.inc.
    traitor_parts = [
        "#define TRAITOR_CLASS_TANK ZC_TANK",
        extract_block(traitor_src, r"^enum TraitorState\b"),
        "static TraitorState g_ITState[MAXPLAYERS + 1];",
        "static int g_ITClass[MAXPLAYERS + 1];",
        "static int g_ITReleaseWave[MAXPLAYERS + 1];",
        "static bool g_ITQuotaConsumed[MAXPLAYERS + 1];",
        "static bool g_ITDidDamage[MAXPLAYERS + 1];",
        "static int g_ITDamageTotal[MAXPLAYERS + 1];",
        extract_function(traitor_src, "L4D_OnMaterializeFromGhostPre"),
        extract_function(traitor_src, "L4D_OnMaterializeFromGhost"),
    ]
    traitor_subset = "\n\n".join(traitor_parts)

    # Extract exact AI cap check snippet from OnGameFrame in infected_control.sp.
    on_game_frame = extract_function(main_sp, "OnGameFrame")
    cap_guard_match = re.search(
        r"if \(gST\.totalSI >= gCV\.iSiLimit\)\s+return;.*?if \(burstAttempts > 0\)\s*\{.*?\n    \}",
        on_game_frame,
        re.S,
    )
    if not cap_guard_match:
        raise AssertionError("Failed to extract AI cap guard loop from OnGameFrame")
    ai_cap_snippet = cap_guard_match.group()

    def parse_float_list(raw: str) -> str:
        vals = [f"{float(x)}f" for x in raw.split()]
        return "{0.0f, " + ", ".join(vals) + "}"

    # Convert extracted SourcePawn modules to C++17 and hoist enums + forward declarations
    # so valid cross-include single-TU calls compile cleanly in C++17.
    sp_modules = hoist_enums_and_forward_decls(
        "\n\n".join(
            [
                sp_to_cpp(utils_src),
                sp_to_cpp(si_enum),
                default_arrays,
                sp_to_cpp(diff_src),
                sp_to_cpp(client_fns),
                sp_to_cpp(anti_bait_src),
                sp_to_cpp(report_subset),
                sp_to_cpp(wave_decider_src),
                sp_to_cpp(traitor_subset),
            ]
        )
    )

    harness_head = f"""
#define ACTIVE_ONLY {0 if archived else 1}
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <iostream>
#include <iterator>
#include <sstream>
#include <string>
#include <vector>

using Vec = std::array<float, 3>;
using Handle = int;
using Action = int;
constexpr int INVALID_HANDLE = 0;
constexpr int MAXPLAYERS = 16;
constexpr int MaxClients = MAXPLAYERS;
constexpr int TEAM_SPECTATOR = 1;
constexpr int TEAM_SURVIVOR = 2;
constexpr int TEAM_INFECTED = 3;
constexpr int Prop_Send = 0;
constexpr int Prop_Data = 1;
constexpr int Plugin_Continue = 0;
constexpr int Plugin_Handled = 1;
constexpr int Sort_Ascending = 0;

static const char* g_sInfectedClassNames[10] = {{
    "common", "smoker", "boomer", "hunter", "spitter", "jockey", "charger", "witch", "tank", "survivor"
}};

struct ConVar {{
    int IntValue = 0;
    float FloatValue = 0.0f;
    bool BoolValue = false;
}};

struct ConVarRef {{
    ConVar* ptr = nullptr;
    struct IntProxy {{
        ConVarRef* owner;
        operator int() const {{ return owner->ptr ? owner->ptr->IntValue : 0; }}
    }} IntValue{{this}};
    ConVarRef() = default;
    ConVarRef(std::nullptr_t) : ptr(nullptr) {{}}
    ConVarRef(ConVar* p) : ptr(p) {{}}
    ConVarRef(const ConVarRef& o) : ptr(o.ptr) {{}}
    ConVarRef& operator=(ConVar* p) {{ ptr = p; return *this; }}
    ConVarRef& operator=(std::nullptr_t) {{ ptr = nullptr; return *this; }}
    bool operator==(std::nullptr_t) const {{ return ptr == nullptr; }}
    bool operator!=(std::nullptr_t) const {{ return ptr != nullptr; }}
}};

#define ARCHIVED_BUILD {1 if archived else 0}
ConVar g_cvSurvivorLimit{{4, 4.0f, true}};
ConVar g_cvAiDifficultyLevel{{4, 4.0f, true}};

ConVar* FindConVar(const char* name) {{
    if (std::strcmp(name, "survivor_limit") == 0) return &g_cvSurvivorLimit;
    if (std::strcmp(name, "ah_ai_dynamic_current_level") == 0) return &g_cvAiDifficultyLevel;
    return nullptr;
}}

struct Config {{
    ConVarRef SurvivorLimit{{&g_cvSurvivorLimit}};
    ConVarRef AiDifficultyLevel{{&g_cvAiDifficultyLevel}};

    bool bAiDifficultyLink;
    int iAiDifficultyFallbackLevel;
    float fAiWaveCheckTime[7];
    float fAiWaveFloorRatio[7];
    float fAiWaveLowSiRatio[7];
    float fAiDistSweetOffset[7];
    float fAiDistWidthScale[7];
    float fAiSpawnBudgetBonus[7];

    int iSiLimit;
    float fSiInterval;
    int iDebugMode;
    int iSpawnCandidateBudget;

    bool bAntiBaitEnable;
    float fAntiBaitGrace;
    float fAntiBaitWindow;
    int iAntiBaitProgressPct;
    float fAntiBaitProgressDist;
    float fAntiBaitRecover;
    float fAntiBaitArmBefore;
    float fAntiBaitHoldConfirm;
    float fAntiBaitReleaseConfirm;
    float fAntiBaitSpreadConfirm;
    int iAntiBaitAction;
    int iAntiBaitRunnerGapPct;
    float fAntiBaitRunnerNearDist;
    float fAntiBaitRunnerOffConfirm;
    float fAntiBaitClusterDist;
    float fAntiBaitTeamDist;
    float fAntiBaitPairDist;
    float fAntiBaitIsolateDist;
    float fAntiBaitTankPressureDist;
    int iAntiBaitLowHp;
    bool bAntiBaitLureEnable;
    float fAntiBaitLureTimeout;
    bool bAntiBaitDebug;
    float fSpawnMin;

    int iTraitorMaxSlots;
    bool bTraitorEnable;

    // Fields read by WaveSpawnReport_BeginInternal
    int iSpawnAttemptsPerFrame;
    int iMaxSpawnsPerFrame;
    float fSpawnFrameBudgetMs;
    int iSpawnNavCandidatesPerSlice;
    int iSpawnNavExpensivePerSlice;
    float fSpawnNavSliceBudgetMs;
    float fNavHighSortScale[7];
    float fNavHighSortMinHeight;
    float fScoreHighHeightPer50;
    float fScoreHighHeightCap;
    float fScoreLowHeightStart;
    float fScoreLowHeightPer100;
    float fScoreLowHeightBehindMultiplier;
    float fScoreLowHeightCap;
    int iScoreBehindRejectGap;
    int iScoreBehindRejectGapHjc;
    int iScoreBehindSoftPct;
    float fSpawnFailedCycleRetry;
    float fScoreBehindPerFlow;
    float fScoreBehindHjcScale;
    float fScoreBehindCap;

    void ResetDefaults() {{
        g_cvSurvivorLimit.IntValue = 4;
        g_cvAiDifficultyLevel.IntValue = 4;
        SurvivorLimit = &g_cvSurvivorLimit;
        AiDifficultyLevel = &g_cvAiDifficultyLevel;

        bAiDifficultyLink = {"true" if int(cvars["inf_ai_difficulty_link"]) != 0 else "false"};
        iAiDifficultyFallbackLevel = {int(cvars["inf_ai_difficulty_fallback_level"])};
        float wt[7] = {parse_float_list(cvars["inf_ai_wave_check_time"])};
        float fr[7] = {parse_float_list(cvars["inf_ai_wave_floor_ratio"])};
        float ls[7] = {parse_float_list(cvars["inf_ai_wave_low_si_ratio"])};
        float so[7] = {parse_float_list(cvars["inf_ai_dist_sweet_offset"])};
        float ws[7] = {parse_float_list(cvars["inf_ai_dist_width_scale"])};
        float bb[7] = {parse_float_list(cvars["inf_ai_spawn_budget_bonus"])};
        for (int i = 0; i < 7; ++i) {{
            fAiWaveCheckTime[i] = wt[i];
            fAiWaveFloorRatio[i] = fr[i];
            fAiWaveLowSiRatio[i] = ls[i];
            fAiDistSweetOffset[i] = so[i];
            fAiDistWidthScale[i] = ws[i];
            fAiSpawnBudgetBonus[i] = bb[i];
            fNavHighSortScale[i] = 1.0f;
        }}
        iSiLimit = {int(cvars["l4d_infected_limit"])};
        fSiInterval = {float(cvars["versus_special_respawn_interval"])}f;
        iDebugMode = 0;
        iSpawnCandidateBudget = {int(cvars["inf_spawn_candidate_budget"])};

        bAntiBaitEnable = {"true" if (int(cvars["inf_antibait_enable"]) != 0 and int(cvars["inf_AntiBaitMode"]) != 0) else "false"};
        fAntiBaitGrace = {float(cvars["inf_antibait_grace"])}f;
        fAntiBaitWindow = {float(cvars["inf_antibait_window"])}f;
        iAntiBaitProgressPct = {int(cvars["inf_antibait_progress_pct"])};
        fAntiBaitProgressDist = {float(cvars["inf_antibait_progress_dist"])}f;
        fAntiBaitRecover = {float(cvars["inf_antibait_recover"])}f;
        fAntiBaitArmBefore = {float(cvars["inf_antibait_arm_before"])}f;
        fAntiBaitHoldConfirm = {float(cvars["inf_antibait_hold_confirm"])}f;
        fAntiBaitReleaseConfirm = {float(cvars["inf_antibait_release_confirm"])}f;
        fAntiBaitSpreadConfirm = {float(cvars["inf_antibait_spread_confirm"])}f;
        iAntiBaitAction = {int(cvars["inf_antibait_action"])};
        iAntiBaitRunnerGapPct = {int(cvars["inf_antibait_runner_gap_pct"])};
        fAntiBaitRunnerNearDist = {float(cvars["inf_antibait_runner_near_dist"])}f;
        fAntiBaitRunnerOffConfirm = {float(cvars["inf_antibait_runner_off_confirm"])}f;
        fAntiBaitClusterDist = {float(cvars["inf_antibait_cluster_dist"])}f;
        fAntiBaitTeamDist = {float(cvars["inf_antibait_team_dist"])}f;
        fAntiBaitPairDist = {float(cvars["inf_antibait_pair_dist"])}f;
        fAntiBaitIsolateDist = {float(cvars["inf_antibait_isolate_dist"])}f;
        fAntiBaitTankPressureDist = {float(cvars["inf_antibait_tank_pressure_dist"])}f;
        iAntiBaitLowHp = {int(cvars["inf_antibait_lowhp"])};
        bAntiBaitLureEnable = {"true" if int(cvars["inf_antibait_lure_enable"]) != 0 else "false"};
        fAntiBaitLureTimeout = {float(cvars["inf_antibait_lure_timeout"])}f;
        bAntiBaitDebug = false;
        fSpawnMin = {float(cvars["inf_SpawnDistanceMin"])}f;
        iTraitorMaxSlots = {int(cvars["inf_traitor_max_slots"])};
        bTraitorEnable = {"true" if int(cvars["inf_traitor_enable"]) != 0 else "false"};
        iSpawnAttemptsPerFrame = {int(cvars["inf_spawn_attempts_per_frame"])};
        iMaxSpawnsPerFrame = {int(cvars.get("inf_max_spawns_per_frame", "1"))};
        fSpawnFrameBudgetMs = {float(cvars["inf_spawn_frame_budget_ms"])}f;
        iSpawnNavCandidatesPerSlice = {int(cvars["inf_spawn_nav_candidates_per_slice"])};
        iSpawnNavExpensivePerSlice = {int(cvars["inf_spawn_nav_expensive_per_slice"])};
        fSpawnNavSliceBudgetMs = {float(cvars["inf_spawn_nav_slice_budget_ms"])}f;
        fNavHighSortMinHeight = {float(cvars["inf_nav_high_sort_min_height"])}f;
        fScoreHighHeightPer50 = {float(cvars["inf_score_high_height_per_50"])}f;
        fScoreHighHeightCap = {float(cvars["inf_score_high_height_cap"])}f;
        fScoreLowHeightStart = {float(cvars["inf_score_low_height_start"])}f;
        fScoreLowHeightPer100 = {float(cvars["inf_score_low_height_per_100"])}f;
        fScoreLowHeightBehindMultiplier = {float(cvars["inf_score_low_height_behind_multiplier"])}f;
        fScoreLowHeightCap = {float(cvars["inf_score_low_height_cap"])}f;
        iScoreBehindRejectGap = {int(cvars["inf_score_behind_reject_gap"])};
        iScoreBehindRejectGapHjc = {int(cvars["inf_score_behind_reject_gap_hjc"])};
        iScoreBehindSoftPct = {int(cvars["inf_score_behind_soft_pct"])};
        fSpawnFailedCycleRetry = {float(cvars["inf_spawn_failed_cycle_retry"])}f;
        fScoreBehindPerFlow = {float(cvars["inf_score_behind_per_flow"])}f;
        fScoreBehindHjcScale = {float(cvars["inf_score_behind_hjc_scale"])}f;
        fScoreBehindCap = {float(cvars["inf_score_behind_cap"])}f;
    }}
}} gCV;

struct State {{
    bool bLate = true;
    bool bPickRushMan = false;
    bool breachWaveActive = false;
    bool lureActive = false;
    int totalSI = 0;
    int siQueueCount = 0;
    int lurePlannedCount = 0;
    int lureSpawnedCount = 0;
    int lureReleasedSpawnedCount = 0;
    int siAlive[6]{{}};
    int waveIndex = 0;
    int lastSpawnSecs = 0;
    int rushManIndex = -1;
    int targetSurvivor = 1;
    float spitterSpitTime[MAXPLAYERS + 1]{{}};
    float lastWaveStartTime = 0.0f;
    float lureStartTime = 0.0f;
    float nextFrameThink = 0.0f;
    float nextQueueMaintain = 0.0f;
}} gST;

struct MockClient {{
    bool inGame = false;
    bool fake = false;
    bool alive = false;
    int team = 0;
    int zombieClass = 0;
    bool isGhost = false;
    bool incap = false;
    int reviveCount = 0;
    int health = 100;
    bool hangingFromLedge = false;
    bool fallingFromLedge = false;
    int tongueOwner = 0;
    int carryAttacker = 0;
    int jockeyAttacker = 0;
    int pounceAttacker = 0;
    int pummelAttacker = 0;
    float itTimer = 0.0f;
    Vec origin{{}};
    bool flowValid = true;
    int flowPct = 10;
    std::string slot3Item = "";
    std::string slot4Item = "";
    bool atCapacity = false;
}} g_clients[MAXPLAYERS + 1];

struct MockEntity {{
    bool valid = false;
    std::string classname = "";
}} g_entities[256];

float g_now = 100.0f;
float g_engineNow = 100.0f;
float g_LastSpawnOkTime = 0.0f;
float g_LastSpawnTime[MAXPLAYERS + 1]{{}};
bool g_bPauseLib = false;
bool g_inPause = false;
bool g_eventBypass = false;
bool g_bShowPerfStats = {"true" if int(cvars["inf_spawn_perf_stats"]) != 0 else "false"};
int g_spawnQueueLen = 0;
int g_teleportQueueLen = 0;
Handle g_hRushManNotifyForward = 0;

struct EventRecord {{
    std::string kind;
    float time;
}};
std::vector<EventRecord> g_events;
std::vector<std::string> g_perfLogs;
std::vector<std::string> g_debugLogs;
int g_startWaveCalls = 0;
int g_lureStartCalls = 0;
bool g_mockLureClassAvailable = true;
int g_aiNormalSpawnAttempts = 0;
int g_aiTeleportSpawnAttempts = 0;
bool g_aiSpawnAttemptSucceeds = false;
int g_aiSpawnSuccesses = 0;
bool g_autoRestartWaveOnStartWave = true;

float GetGameTime() {{ return g_now; }}
float GetEngineTime() {{ return g_engineNow; }}
int RoundToNearest(float x) {{ return static_cast<int>(std::lround(x)); }}
int RoundToFloor(float x) {{ return static_cast<int>(std::floor(x)); }}
int RoundToCeil(float x) {{ return static_cast<int>(std::ceil(x)); }}
float FloatAbs(float x) {{ return std::fabs(x); }}
float SquareRoot(float x) {{ return std::sqrt(x); }}
bool StrEqual(const char* a, const char* b) {{ return std::strcmp(a, b) == 0; }}
void strcopy(char* out, int maxlen, const char* val) {{
    if (maxlen <= 0) return;
    std::snprintf(out, static_cast<size_t>(maxlen), "%s", val);
}}
void SortIntegers(int* arr, int count, int) {{ std::sort(arr, arr + count); }}
void SortFloats(float* arr, int count, int) {{ std::sort(arr, arr + count); }}

float GetVectorDistance(const Vec& a, const Vec& b, bool squared = false) {{
    float dx = a[0] - b[0];
    float dy = a[1] - b[1];
    float dz = a[2] - b[2];
    float sq = dx * dx + dy * dy + dz * dz;
    return squared ? sq : std::sqrt(sq);
}}

bool IsClientInGame(int c) {{ return c >= 1 && c <= MaxClients && g_clients[c].inGame; }}
bool IsFakeClient(int c) {{ return c >= 1 && c <= MaxClients && g_clients[c].fake; }}
int GetClientTeam(int c) {{ return g_clients[c].team; }}
bool IsPlayerAlive(int c) {{ return c >= 1 && c <= MaxClients && g_clients[c].alive; }}
bool L4D_IsPlayerIncapacitated(int c) {{ return c >= 1 && c <= MaxClients && g_clients[c].incap; }}
int GetClientHealth(int c) {{ return g_clients[c].health; }}
void GetClientAbsOrigin(int c, Vec& out) {{ out = g_clients[c].origin; }}
void GetClientEyePosition(int c, Vec& out) {{ out = g_clients[c].origin; }}

int GetEntProp(int c, int, const char* prop) {{
    if (std::strcmp(prop, "m_zombieClass") == 0) return g_clients[c].zombieClass;
    if (std::strcmp(prop, "m_isGhost") == 0) return g_clients[c].isGhost ? 1 : 0;
    if (std::strcmp(prop, "m_currentReviveCount") == 0) return g_clients[c].reviveCount;
    if (std::strcmp(prop, "m_isHangingFromLedge") == 0) return g_clients[c].hangingFromLedge ? 1 : 0;
    if (std::strcmp(prop, "m_isFallingFromLedge") == 0) return g_clients[c].fallingFromLedge ? 1 : 0;
    return 0;
}}

int GetEntPropEnt(int c, int, const char* prop) {{
    if (std::strcmp(prop, "m_tongueOwner") == 0) return g_clients[c].tongueOwner;
    if (std::strcmp(prop, "m_carryAttacker") == 0) return g_clients[c].carryAttacker;
    if (std::strcmp(prop, "m_jockeyAttacker") == 0) return g_clients[c].jockeyAttacker;
    if (std::strcmp(prop, "m_pounceAttacker") == 0) return g_clients[c].pounceAttacker;
    if (std::strcmp(prop, "m_pummelAttacker") == 0) return g_clients[c].pummelAttacker;
    return 0;
}}

float GetEntPropFloat(int c, int, const char* prop, int = 0) {{
    if (std::strcmp(prop, "m_itTimer") == 0) return g_clients[c].itTimer;
    return 0.0f;
}}

int GetPlayerWeaponSlot(int client, int slot) {{
    if (client < 1 || client > MaxClients) return -1;
    const std::string& item = (slot == 3) ? g_clients[client].slot3Item : (slot == 4 ? g_clients[client].slot4Item : std::string());
    if (item.empty()) return -1;
    int ent = 50 + client * 10 + slot;
    g_entities[ent].valid = true;
    g_entities[ent].classname = item;
    return ent;
}}

bool IsValidEntity(int ent) {{ return ent >= 0 && ent < 256 && g_entities[ent].valid; }}
void GetEntityClassname(int ent, char* out, int maxlen) {{ strcopy(out, maxlen, g_entities[ent].classname.c_str()); }}

bool TryGetClientFlowPercentSafe(int client, int& outPct) {{
    if (!g_clients[client].flowValid) return false;
    outPct = g_clients[client].flowPct;
    return true;
}}

int SpawnQueue_Length() {{ return g_spawnQueueLen; }}
int TeleportQueue_Length() {{ return g_teleportQueueLen; }}
bool IsInPause() {{ return g_inPause; }}
bool EventPressure_ShouldBypassAntiBait() {{ return g_eventBypass; }}
bool IsEligibleSpawnTarget(int client);
bool SpawnTarget_IsAtCapacity(int client) {{ return g_clients[client].atCapacity; }}
bool CanBeTeleport(int) {{ return false; }}

void Debug_Print(const char* fmt, ...) {{
    if (!fmt || std::strcmp(fmt, "[AB] %s") != 0) return;
    va_list ap;
    va_start(ap, fmt);
    const char* msg = va_arg(ap, const char*);
    va_end(ap);
    g_debugLogs.emplace_back(std::string("[AB] ") + (msg ? msg : ""));
}}
void LogMsg(const char*, ...) {{}}
void CPrintToChat(int, const char*, ...) {{}}
void Call_StartForward(Handle) {{}}
void Call_PushCell(int) {{}}
void Call_Finish() {{}}

void SpawnPerf_Log(const char* fmt, ...) {{
    char buf[2048]{{}};
    va_list ap;
    va_start(ap, fmt);
    std::vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    g_perfLogs.emplace_back(buf);
}}

bool SpawnPerfConfig_ShowStats() {{ return g_bShowPerfStats; }}
bool Visibility_GetClientEyeSnapshot(int, Vec&) {{ return false; }}

void Tactical_OnEventPressureStarted() {{ g_events.push_back({{"Tactical_OnEventPressureStarted", g_now}}); }}
void Tactical_PrepareBreachWave() {{ g_events.push_back({{"Tactical_PrepareBreachWave", g_now}}); }}
void Traitor_UpdateSpawnLockedCountdown(float) {{}}
void Traitor_OnAntiBaitHoldStarted() {{ g_events.push_back({{"Traitor_OnAntiBaitHoldStarted", g_now}}); }}
void Traitor_OnFinalRefreshStarted() {{ g_events.push_back({{"Traitor_OnFinalRefreshStarted", g_now}}); }}

// Forward declarations for cross-module calls
bool WaveDecider_IsAntiBaitArmWindowOpen();
void AntiBait_ClearRunner();
void StartWave();
int AntiBait_StartLurePhase(float now) {{
    if (!g_mockLureClassAvailable || gCV.iSiLimit <= 1)
        return 0;
    int slotsLeft = gCV.iSiLimit - gST.totalSI;
    if (slotsLeft <= 1)
        return 0;
    int want = (gCV.iSiLimit + 3) / 4;
    if (want > slotsLeft - 1)
        want = slotsLeft - 1;
    if (want <= 0)
        return 0;
    g_lureStartCalls++;
    gST.lureActive = true;
    gST.lureStartTime = now;
    gST.lurePlannedCount = want;
    gST.lureSpawnedCount = 0;
    gST.lureReleasedSpawnedCount = 0;
    return want;
}}
void AntiBait_EndLurePhase(bool captureForWave) {{
    gST.lureReleasedSpawnedCount = (captureForWave && gST.lureActive) ? gST.lureSpawnedCount : 0;
    gST.lureActive = false;
    gST.lureStartTime = 0.0f;
    gST.lurePlannedCount = 0;
    gST.lureSpawnedCount = 0;
}}
void AntiBait_OnLureUnpause(float pausedFor) {{
    if (gST.lureActive && pausedFor > 0.0f)
        gST.lureStartTime += pausedFor;
}}
void WaveSpawnReport_RecordCountdownStart(float now, const char* reason);
void WaveSpawnReport_RecordAntiBaitHoldStart(float now);
void WaveSpawnReport_RecordAntiBaitHoldClearCandidate(float now);
void WaveSpawnReport_RecordAntiBaitHoldEnd(float now);
void WaveDecider_GetStateName(int state, char* buffer, int maxlen); // replaced below by WaveDecisionState overload
void WaveDecider_Debug(const char* fmt, ...);
bool WaveDecider_IsSurvivorsHealthy();

// Traitor stubs for L4D_OnMaterializeFromGhost*
bool g_traitorManaged[MAXPLAYERS + 1]{{}};
bool g_traitorEligible[MAXPLAYERS + 1]{{}};
bool g_traitorQuotaOk[MAXPLAYERS + 1]{{}};
int g_traitorActiveTanks = 0;
int g_traitorActiveSi = 0;
bool Traitor_IsManagedClient(int c) {{ return c >= 1 && c <= MaxClients && g_traitorManaged[c]; }}
int Traitor_CountActiveTankClients() {{ return g_traitorActiveTanks; }}
int Traitor_CountActiveSiClients() {{ return g_traitorActiveSi; }}
bool Traitor_CheckQueuedEligibility(int c, int) {{ return g_traitorEligible[c]; }}
bool Traitor_IsSupportedClass(int zc) {{ return zc >= 1 && zc <= 6; }}
int Traitor_GetClassCost(int) {{ return 1; }}
bool TraitorQuota_Consume(int c, int) {{ return g_traitorQuotaOk[c]; }}
void Traitor_OpenDamageLedger(int) {{}}
void Traitor_RefreshDamageHookDemand() {{}}
void Traitor_RecordRoundClassUse(int, int) {{}}
void Traitor_CancelSpawnTimer(int) {{}}
void Traitor_FormatClassName(int, int, char* out, int maxlen) {{ strcopy(out, maxlen, "hunter"); }}
void Traitor_ReturnClientToSpectator(int, bool = false) {{}}
void RecalcSiCapFromAlive(bool) {{}}
void Traitor_ActivateWaitingClients() {{}}
bool SpawnAttempts_IsTeleportQueueBlocked(float) {{ return false; }}
int g_archivedDeferred = 0;
bool TryTeleportSpawnOnce(int& deferred);
bool TryNormalSpawnOnce(int& deferred);
bool TryTeleportSpawnOnce() {{ return TryTeleportSpawnOnce(g_archivedDeferred); }}
bool TryNormalSpawnOnce() {{ return TryNormalSpawnOnce(g_archivedDeferred); }}
bool g_aiRetryDeferred = false;
bool TryTeleportSpawnOnce(int& deferred) {{
    g_aiTeleportSpawnAttempts++;
    if (g_aiRetryDeferred) {{ deferred++; return false; }}
    if (g_aiSpawnAttemptSucceeds) {{
        g_aiSpawnSuccesses++;
        if (g_teleportQueueLen > 0) g_teleportQueueLen--;
        gST.totalSI++;
        return true;
    }}
    return false;
}}
bool TryNormalSpawnOnce(int& deferred) {{
    g_aiNormalSpawnAttempts++;
    if (g_aiRetryDeferred) {{ deferred++; return false; }}
    if (g_aiSpawnAttemptSucceeds) {{
        g_aiSpawnSuccesses++;
        if (g_spawnQueueLen > 0) g_spawnQueueLen--;
        if (gST.siQueueCount > 0) gST.siQueueCount--;
        gST.totalSI++;
        return true;
    }}
    return false;
}}
void FillSpawnQueueToPendingBudget() {{}}
void WaveSpawnReport_RecordFrameBurst(int, float, bool) {{}}
"""

    # Note: remove duplicate dummy overload `WaveDecider_GetStateName(int ...)` and forward-declare with actual enum.
    harness_head = harness_head.replace(
        "void WaveDecider_GetStateName(int state, char* buffer, int maxlen); // replaced below by WaveDecisionState overload\n",
        "",
    )

    # Insert WaveDecisionState forward decls right before WaveDecider struct inside wave_decider.inc!
    sp_modules = sp_modules.replace(
        "struct WaveDecider",
        """void WaveDecider_GetStateName(WaveDecisionState state, char* buffer, int maxlen);
void WaveDecider_Debug(const char* fmt, ...);
bool WaveDecider_IsSurvivorsHealthy();

struct WaveDecider""",
    )

    # Also add Traitor_SetState and Traitor_ClearClient right after Traitor globals
    sp_modules = sp_modules.replace(
        "static int g_ITDamageTotal[MAXPLAYERS + 1];",
        """static int g_ITDamageTotal[MAXPLAYERS + 1];
static void Traitor_SetState(int client, TraitorState state) { g_ITState[client] = state; }
static void Traitor_ClearClient(int client, bool = false) { g_ITState[client] = Traitor_None; }""",
    )

    # Build AI cap check helper using the ACTUAL snippet from infected_control.sp::OnGameFrame
    ai_cap_wrapper = f"""
int g_targetNav = 1;
int GetGameTickCount() {{ return RoundToNearest(g_now * 100.0f); }}
int SpawnAttempts_GetCurrentTargetNavId(int, bool) {{ return g_targetNav; }}
{sp_to_cpp(retry_state)}
{sp_to_cpp(position_scoring)}

void RunOnGameFrameAISpawnCapGate(float now) {{
    // Extracted verbatim from infected_control.sp::OnGameFrame
    {ai_cap_snippet}
}}
"""

    tests = r"""
void StartWave() {
    g_startWaveCalls++;
    g_events.push_back({"StartWave", g_now});
    WaveSpawnReport_End("next_wave");
    if (g_autoRestartWaveOnStartWave) {
        gST.waveIndex++;
        gST.lastWaveStartTime = g_now;
        gST.siQueueCount = 0;
        AntiBait_OnWaveStart();
        WaveSpawnReport_Begin(gST.waveIndex, gCV.iSiLimit, gST.siQueueCount, gST.lastWaveStartTime);
        WaveDecider_OnWaveStart();
    }
}

void SetupHealthy4Survivors(float x0 = 0.0f, float y0 = 0.0f, int flow = 10) {
    for (int i = 1; i <= MaxClients; ++i) {
        g_clients[i] = MockClient{};
    }
    for (int i = 1; i <= 4; ++i) {
        g_clients[i].inGame = true;
        g_clients[i].alive = true;
        g_clients[i].team = TEAM_SURVIVOR;
        g_clients[i].health = 100;
        g_clients[i].origin = {x0, y0, 0.0f};
        g_clients[i].flowValid = true;
        g_clients[i].flowPct = flow;
    }
}

void ResetSimulation(float startTime = 100.0f) {
    gCV.ResetDefaults();
    gST = State{};
    gST.bLate = true;
    g_now = startTime;
    g_engineNow = startTime;
    g_LastSpawnOkTime = 0.0f;
    for (int i = 0; i <= MaxClients; ++i) {
        g_LastSpawnTime[i] = 0.0f;
        g_traitorManaged[i] = false;
        g_traitorEligible[i] = false;
        g_traitorQuotaOk[i] = false;
        g_ITState[i] = Traitor_None;
        g_ITClass[i] = 0;
        g_ITReleaseWave[i] = 0;
    }
    g_bPauseLib = false;
    g_inPause = false;
    g_eventBypass = false;
    g_bShowPerfStats = true;
    g_spawnQueueLen = 0;
    g_teleportQueueLen = 0;
    g_events.clear();
    g_perfLogs.clear();
    g_debugLogs.clear();
    g_startWaveCalls = 0;
    g_lureStartCalls = 0;
    g_mockLureClassAvailable = true;
    g_aiNormalSpawnAttempts = 0;
    g_aiTeleportSpawnAttempts = 0;
    g_aiSpawnAttemptSucceeds = false;
    g_aiRetryDeferred = false;
    g_aiSpawnSuccesses = 0;
    g_autoRestartWaveOnStartWave = true;
    WaveSpawnReport_Reset();
    AntiBait_OnRoundStart();
    WaveDecider_OnRoundStart();
    SetupHealthy4Survivors();
}

void StartFreshWave(int siQueue = 6, int totalSI = 6) {
    gST.waveIndex++;
    gST.siQueueCount = siQueue;
    gST.totalSI = totalSI;
    gST.lastWaveStartTime = g_now;
    AntiBait_OnWaveStart();
    WaveSpawnReport_Begin(gST.waveIndex, gCV.iSiLimit, gST.siQueueCount, gST.lastWaveStartTime);
    WaveDecider_OnWaveStart();
}

void TickAt(float t) {
    g_now = t;
    g_engineNow = t;
    AntiBait_Update();
    WaveDecider_Update();
}

void AdvanceSeconds(int seconds, float step = 1.0f) {
    float base = g_now;
    int steps = static_cast<int>(std::lround(float(seconds) / step));
    for (int s = 1; s <= steps; ++s) {
        TickAt(base + float(s) * step);
    }
}

bool Approx(float a, float b, float eps = 0.02f) {
    return std::fabs(a - b) <= eps;
}

int main() {
    // ------------------------------------------------------------------
    // (1) Wave starts in WD_EarlyCheck; Expert check delay defaults to 8.0s.
    // ------------------------------------------------------------------
    ResetSimulation(100.0f);
    assert(DifficultyStrategy_GetLevel() == 4); // Expert
    assert(Approx(DifficultyStrategy_GetWaveCheckDelay(), 8.0f));
    assert(Approx(DifficultyStrategy_GetConfiguredWaveDelay(), 16.0f));
    assert(DifficultyStrategy_GetLowSiThreshold() == 2); // RoundToFloor(6 * 0.34) = 2
    g_cvAiDifficultyLevel.IntValue = 0; // unset -> fallback level 3 (10.0s)
    assert(DifficultyStrategy_GetLevel() == 3 && Approx(DifficultyStrategy_GetWaveCheckDelay(), 10.0f));
#if ARCHIVED_BUILD
    g_cvAiDifficultyLevel.IntValue = 5; // archived 26-08 extreme -> 6.0s
    assert(DifficultyStrategy_GetLevel() == 5 && Approx(DifficultyStrategy_GetWaveCheckDelay(), 6.0f));
#else
    g_cvAiDifficultyLevel.IntValue = 2; // normal -> 14.0s (legacy 1 also normalizes to 2)
    assert(DifficultyStrategy_GetLevel() == 2 && Approx(DifficultyStrategy_GetWaveCheckDelay(), 14.0f));
    g_cvAiDifficultyLevel.IntValue = 5; // legacy extreme -> normalized to Expert (4, 8.0s)
    assert(DifficultyStrategy_GetLevel() == 4 && Approx(DifficultyStrategy_GetWaveCheckDelay(), 8.0f));
    g_cvAiDifficultyLevel.IntValue = 6; // Neri -> 6.0s
    assert(DifficultyStrategy_GetLevel() == 6 && Approx(DifficultyStrategy_GetWaveCheckDelay(), 6.0f));
#endif
    g_cvAiDifficultyLevel.IntValue = 4; // restore Expert
    StartFreshWave(6, 0);
    assert(WaveDecider_GetState() == WD_EarlyCheck);
    assert(WaveDecider_IsActive());
    assert(Approx(WaveDecider_GetEarlyCheckRemaining(), 8.0f));
    std::cout << "[PASS] (1) WD_EarlyCheck start & Expert 8.0s check delay\n";

    // ------------------------------------------------------------------
    // (2) Early countdown requires totalSI + TeleportQueue <= lowSiThreshold
    //     AND siQueueCount == 0 && SpawnQueue_Length() == 0 before 8s.
    // ------------------------------------------------------------------
    ResetSimulation(100.0f);
    StartFreshWave(1, 0); // siQueueCount=1 blocks even with totalSI=0
    TickAt(101.0f);
    assert(WaveDecider_GetState() == WD_EarlyCheck);

    gST.siQueueCount = 0;
    g_spawnQueueLen = 1; // SpawnQueue_Length()>0 blocks
    TickAt(102.0f);
    assert(WaveDecider_GetState() == WD_EarlyCheck);

    g_spawnQueueLen = 0;
    gST.totalSI = 3; // > 2 blocks
    TickAt(103.0f);
    assert(WaveDecider_GetState() == WD_EarlyCheck);

    gST.totalSI = 2;
    g_teleportQueueLen = 1; // 2 + 1 = 3 > 2 blocks
    TickAt(104.0f);
    assert(WaveDecider_GetState() == WD_EarlyCheck);

    gST.totalSI = 1;
    g_teleportQueueLen = 1; // 1 + 1 = 2 <= 2 triggers early countdown
    TickAt(105.0f);
    assert(WaveDecider_GetState() == WD_TimerRunning);
    assert(Approx(gWD.timerStartTime, 105.0f));
    std::cout << "[PASS] (2) Early countdown trigger & queue/teleport gates\n";

    // ------------------------------------------------------------------
    // (3) Mercy gates: healthy*2 >= alive (not incap, revive<2, hp>=30, not pinned)
    //     AND !IsAnyTankOrAboveHalfSurvivorDownOrDied(); failure waits out full 8s.
    // ------------------------------------------------------------------
    ResetSimulation(100.0f);
    StartFreshWave(0, 0);
    // 2 healthy vs 2 unhealthy => healthy*2 == 4 >= 4 (still healthy, provided < half down)
    g_clients[1].reviveCount = 2; // black-and-white
    g_clients[2].health = 29;     // < 30
    assert(WaveDecider_IsSurvivorsHealthy());
    assert(!IsAnyTankOrAboveHalfSurvivorDownOrDied());
    // Make 3rd survivor pinned => healthy=1, alive=4, 1*2 < 4 => NOT healthy!
    g_clients[3].tongueOwner = 10;
    assert(!WaveDecider_IsSurvivorsHealthy());
    assert(!IsAnyTankOrAboveHalfSurvivorDownOrDied());
    TickAt(102.0f);
    assert(WaveDecider_GetState() == WD_EarlyCheck);
    // Fix pin, test boundary: health==30 & reviveCount==1 are healthy!
    g_clients[3].tongueOwner = 0;
    g_clients[1].reviveCount = 1;
    g_clients[2].health = 30;
    assert(WaveDecider_IsSurvivorsHealthy());
    // Verify each of the 4 criteria individually causes failure when 2 others are already unhealthy.
    g_clients[1].reviveCount = 2;
    g_clients[2].health = 29;
    assert(WaveDecider_IsSurvivorsHealthy());
    g_clients[3].incap = true;
    assert(!WaveDecider_IsSurvivorsHealthy());
    g_clients[3].incap = false;
    g_clients[3].reviveCount = 2;
    assert(!WaveDecider_IsSurvivorsHealthy());
    g_clients[3].reviveCount = 1;
    g_clients[3].health = 29;
    assert(!WaveDecider_IsSurvivorsHealthy());
    g_clients[3].health = 30;
    g_clients[3].pounceAttacker = 11;
    assert(!WaveDecider_IsSurvivorsHealthy());
    g_clients[3].pounceAttacker = 0;
    assert(WaveDecider_IsSurvivorsHealthy());
    // Fail healthy via 1 incap + 1 black-white + 1 pinned (not half down since only 1 incap).
    g_clients[1].reviveCount = 0;
    g_clients[2].health = 100;
    g_clients[1].incap = true;
    g_clients[2].reviveCount = 2;
    g_clients[3].pounceAttacker = 11;
    assert(!WaveDecider_IsSurvivorsHealthy());
    assert(!IsAnyTankOrAboveHalfSurvivorDownOrDied());
    TickAt(107.9f);
    assert(WaveDecider_GetState() == WD_EarlyCheck); // still waiting out 8s
    TickAt(108.0f);
    assert(WaveDecider_GetState() == WD_TimerRunning); // 8s floor reached
    assert(Approx(gWD.timerStartTime, 108.0f));

    // Also test Tank mercy gate & half-survivors-down gate when all survivors are healthy.
    ResetSimulation(200.0f);
    StartFreshWave(0, 0);
    g_clients[5].inGame = true;
    g_clients[5].alive = true;
    g_clients[5].team = TEAM_INFECTED;
    g_clients[5].zombieClass = ZC_TANK;
    g_clients[5].isGhost = false;
    assert(WaveDecider_IsSurvivorsHealthy());
    assert(IsAnyTankOrAboveHalfSurvivorDownOrDied());
    TickAt(203.0f);
    assert(WaveDecider_GetState() == WD_EarlyCheck);
    g_clients[5].alive = false; // Tank gone
    // Half survivors dead (2 dead, 2 alive HP 100 => healthy=2/2=true, half down=true).
    g_clients[3].alive = false;
    g_clients[4].alive = false;
    assert(WaveDecider_IsSurvivorsHealthy());
    assert(IsAnyTankOrAboveHalfSurvivorDownOrDied());
    TickAt(207.9f);
    assert(WaveDecider_GetState() == WD_EarlyCheck);
    TickAt(208.0f);
    assert(WaveDecider_GetState() == WD_TimerRunning);
    std::cout << "[PASS] (3) Mercy gates (health/revive/incap/pin/Tank/half-down) & 8s floor\n";

    // ------------------------------------------------------------------
    // (4) Base 16.0s countdown is complete & independent starting when kill phase ends.
    // ------------------------------------------------------------------
    ResetSimulation(100.0f);
    // Spread survivors so anti-bait does not hold at deadline.
    g_clients[1].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[2].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[3].origin = {900.0f, 0.0f, 0.0f};
    g_clients[4].origin = {900.0f, 0.0f, 0.0f};
    StartFreshWave(0, 0);
    TickAt(103.0f); // Early trigger at t=103 -> timerStartTime = 103.0
    assert(WaveDecider_GetState() == WD_TimerRunning);
    assert(Approx(gWD.timerStartTime, 103.0f));
    for (int s = 1; s <= 15; ++s) {
        TickAt(103.0f + float(s));
        assert(WaveDecider_GetState() == WD_TimerRunning);
        assert(g_startWaveCalls == 0);
    }
    TickAt(118.99f);
    assert(WaveDecider_GetState() == WD_TimerRunning && g_startWaveCalls == 0);
    TickAt(119.0f); // 103 + 16 = 119
    assert(g_startWaveCalls == 1);

    // Full 8s kill phase -> countdown starts at t=208, cannot end before t=224.
    ResetSimulation(200.0f);
    g_clients[1].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[3].origin = {900.0f, 0.0f, 0.0f};
    StartFreshWave(6, 6);
    TickAt(208.0f); // 8s check window floor reached
    assert(WaveDecider_GetState() == WD_TimerRunning);
    assert(Approx(gWD.timerStartTime, 208.0f));
    TickAt(216.0f); // 16s from waveStart, only 8s into countdown -> MUST NOT release
    assert(WaveDecider_GetState() == WD_TimerRunning && g_startWaveCalls == 0);
    TickAt(223.99f);
    assert(WaveDecider_GetState() == WD_TimerRunning && g_startWaveCalls == 0);
    TickAt(224.0f);
    assert(g_startWaveCalls == 1);
    std::cout << "[PASS] (4) Base 16.0s countdown complete & independent from kill phase\n";

    // ------------------------------------------------------------------
    // (5) Runtime proof: no lastSpawnTime gap gate (recent SI spawn does NOT delay 16s release).
    // ------------------------------------------------------------------
    ResetSimulation(100.0f);
    g_clients[1].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[3].origin = {900.0f, 0.0f, 0.0f};
    StartFreshWave(0, 0);
    TickAt(102.0f); // timerStart = 102, deadline = 118
    assert(WaveDecider_GetState() == WD_TimerRunning);
    // Simulate a late SI spawn at t=117.0 (1.0s before deadline)
    g_now = 117.0f;
    g_LastSpawnOkTime = 117.0f;
    g_LastSpawnTime[1] = 117.0f;
    g_WaveSpawnReport.lastSuccessAt = 117.0f;
    g_WaveSpawnReport.lastNormalSuccessAt = 117.0f;
    gST.lastSpawnSecs = 1;
    TickAt(117.0f);
    assert(g_startWaveCalls == 0);
    TickAt(118.0f); // Releases at 102 + 16 = 118, only 1s after late spawn!
    assert(g_startWaveCalls == 1);
    std::cout << "[PASS] (5) Runtime proof: no lastSpawnTime gap gate\n";

    // ------------------------------------------------------------------
    // (6) Anti-Bait observes (AB_Grace -> AB_Observe) and arms into AB_Pressure
    //     ONLY within fAntiBaitArmBefore (4.0s default) before deadline.
    // ------------------------------------------------------------------
    ResetSimulation(100.0f);
    StartFreshWave(6, 6);
    assert(gAB.state == AB_Grace);
    TickAt(107.9f);
    assert(gAB.state == AB_Grace);
    TickAt(108.0f); // grace=8s done -> AB_Observe; 8s kill window -> timerStart=108, deadline=124
    assert(gAB.state == AB_Observe);
    assert(WaveDecider_GetState() == WD_TimerRunning);
    // At t=112.0: stalled (12.0s >= 12.0s), but remaining=12.0s > 4.0s -> NOT armed!
    TickAt(112.0f);
    assert(AntiBait_IsStalled());
    assert(!WaveDecider_IsAntiBaitArmWindowOpen());
    assert(gAB.state == AB_Observe);
    // At t=119.99: remaining=4.01s > 4.0s -> still AB_Observe!
    TickAt(119.99f);
    assert(!WaveDecider_IsAntiBaitArmWindowOpen());
    assert(gAB.state == AB_Observe);
    // At t=120.00: remaining=4.00s <= 4.0s -> arms into AB_Pressure!
    TickAt(120.0f);
    assert(WaveDecider_IsAntiBaitArmWindowOpen());
    assert(gAB.state == AB_Pressure);
    assert(Approx(gAB.pressureSince, 120.0f));

    // Also test early-kill-phase + Anti-Bait arming window: countdown starts at 102, deadline=118.
    ResetSimulation(100.0f);
    StartFreshWave(0, 0);
    TickAt(102.0f); // early countdown starts (timerStart=102, deadline=118), AB still AB_Grace
    assert(WaveDecider_GetState() == WD_TimerRunning && gAB.state == AB_Grace);
    TickAt(108.0f); // grace=8s -> AB_Observe (remaining=10s > 4s -> NOT armed)
    assert(gAB.state == AB_Observe);
    TickAt(113.9f); // stalled=13.9 >= 12, remaining=4.1 > 4.0 -> still AB_Observe
    assert(gAB.state == AB_Observe);
    TickAt(114.0f); // remaining=4.0 <= 4.0 -> arms into AB_Pressure!
    assert(gAB.state == AB_Pressure);
    std::cout << "[PASS] (6) Anti-Bait Grace -> Observe -> Pressure only inside 4.0s arm window\n";

    // ------------------------------------------------------------------
    // (7) At 16s deadline, healthy, stalled, grouped stable for 2.0s -> WD_IntensiveCheck.
    //     Also verify <2.0s holdConfirm does NOT enter WD_IntensiveCheck.
    // ------------------------------------------------------------------
    // Case 7a: Stable >= 2.0s (from t=114 to t=118 -> 4.0s >= 2.0s) => enters WD_IntensiveCheck
    TickAt(118.0f);
    assert(WaveDecider_GetState() == WD_IntensiveCheck);
    assert(g_startWaveCalls == 0);

    // Case 7b: Progress at t=111 -> stalled only at t=123 (1.0s before deadline t=124) -> <2.0s holdConfirm
    ResetSimulation(100.0f);
    StartFreshWave(6, 6);
    TickAt(108.0f); // countdown starts at 108, deadline=124
    // Trigger progress at t=111.0 (flow +4%) so lastProgressTime=111.0
    for (int i = 1; i <= 4; ++i) g_clients[i].flowPct = 14;
    TickAt(111.0f);
    assert(Approx(gAB.lastProgressTime, 111.0f));
    TickAt(122.9f); // stalled=11.9 < 12.0
    assert(gAB.state == AB_Observe);
    TickAt(123.0f); // stalled=12.0 >= 12.0 inside arm window -> arms at 123.0
    assert(gAB.state == AB_Pressure);
    assert(Approx(gAB.pressureSince, 123.0f));
    TickAt(124.0f); // deadline! pressureSecs=1.0 < 2.0 -> ShouldHoldWave() false -> releases!
    assert(g_startWaveCalls == 1);
    std::cout << "[PASS] (7) Deadline hold entry & 2.0s holdConfirm boundary\n";

    // ------------------------------------------------------------------
    // (8) Lure phase replaces silent infinite hold:
    //     - ceil(iSiLimit / 4) lure probes dispatched when camping at deadline.
    //     - Hard timeout (default 8.0s) unconditionally releases remaining wave.
    //     - Immediate release on WaveDecider_OnLureEngaged (lure hurt/killed/pin).
    //     - Disabling lure or unavailable lure classes releases immediately (never infinite hold).
    //     - Pause shifts lure timeout cleanly without premature release.
    // ------------------------------------------------------------------
    auto enterLureAt124 = [&]() {
        ResetSimulation(100.0f);
        StartFreshWave(6, 6);
        TickAt(108.0f);
        gST.totalSI = 0; // Previous wave cleared before deadline; all slots available
        gST.siQueueCount = 0;
        TickAt(120.0f);
        TickAt(124.0f);
        assert(WaveDecider_GetState() == WD_IntensiveCheck);
        assert(gST.lureActive);
        assert(g_startWaveCalls == 0);
    };

    // 8a: Default 6T dispatches ceil(6/4)=2 lures, holds until 8.0s timeout, then releases!
    enterLureAt124();
    assert(gST.lurePlannedCount == 2 && g_lureStartCalls == 1);
    TickAt(131.99f);
    assert(WaveDecider_GetState() == WD_IntensiveCheck && gST.lureActive && g_startWaveCalls == 0);
    TickAt(132.0f);
    assert(g_startWaveCalls == 1 && !gST.lureActive);

    // 8b: Verify ceil(limit / 4) lure counts across SI limits (1T releases immediately; 4T->1, 8T->2, 10T->3, 16T->4)
    {
        const int limits[] = {1, 2, 4, 5, 6, 8, 9, 10, 12, 16};
        const int expected[] = {0, 1, 1, 2, 2, 2, 3, 3, 3, 4};
        for (size_t idx = 0; idx < std::size(limits); ++idx) {
            ResetSimulation(100.0f);
            gCV.iSiLimit = limits[idx];
            StartFreshWave(limits[idx], limits[idx]);
            TickAt(108.0f);
            gST.totalSI = 0;
            gST.siQueueCount = 0;
            TickAt(120.0f);
            TickAt(124.0f);
            if (expected[idx] == 0) {
                assert(g_startWaveCalls == 1 && !gST.lureActive);
            } else {
                assert(WaveDecider_GetState() == WD_IntensiveCheck);
                assert(gST.lureActive && gST.lurePlannedCount == expected[idx]);
            }
        }
    }

    // 8c: Immediate release on lure engagement (hurt/killed/pin) with zero extra delay
    enterLureAt124();
    g_now = 125.5f;
    assert(WaveDecider_OnLureEngaged("lure_damaged"));
    assert(g_startWaveCalls == 1 && !gST.lureActive);

    // 8d: Disabling lure or having no Hunter/Smoker classes available NEVER causes infinite hold
    ResetSimulation(100.0f);
    gCV.bAntiBaitLureEnable = false;
    StartFreshWave(6, 6);
    TickAt(108.0f);
    gST.totalSI = 0;
    gST.siQueueCount = 0;
    TickAt(120.0f);
    TickAt(124.0f);
    assert(g_startWaveCalls == 1 && !gST.lureActive);

    ResetSimulation(100.0f);
    g_mockLureClassAvailable = false;
    StartFreshWave(6, 6);
    TickAt(108.0f);
    gST.totalSI = 0;
    gST.siQueueCount = 0;
    TickAt(120.0f);
    TickAt(124.0f);
    assert(g_startWaveCalls == 1 && !gST.lureActive);

    // 8e: Pause during lure phase shifts timeout cleanly
    enterLureAt124();
    g_now = 127.0f; // 3s into 8s lure
    WaveDecider_OnPause();
    g_inPause = true;
    g_now = 137.0f; // paused for 10s
    g_inPause = false;
    WaveDecider_OnUnpause();
    TickAt(141.99f); // 3 + 4.99 = 7.99s active (< 8.0s)
    assert(WaveDecider_GetState() == WD_IntensiveCheck && g_startWaveCalls == 0);
    TickAt(142.0f); // 8.0s active reached -> releases
    assert(g_startWaveCalls == 1 && !gST.lureActive);
    std::cout << "[PASS] (8) HT/Smoker lure ceil(limit/4), 8s timeout cap, instant engage release, pause shift, no infinite hold\n";

    // ------------------------------------------------------------------
    // (9) Progress (median flow or center dist), Tank pressure, formation change,
    //     or survivor dead/incap/ledged/pinned/biled prevents lure entry at deadline
    //     AND immediately releases active lure phase; standing biled increments
    //     vulnerableCount AND still counts toward activeCount/center/flowPcts.
    // ------------------------------------------------------------------
    auto enterHoldAt124 = [&]() {
        enterLureAt124();
    };
    auto setupArmedAt122 = [&]() {
        ResetSimulation(100.0f);
        StartFreshWave(6, 6);
        TickAt(108.0f);
        gST.totalSI = 0;
        gST.siQueueCount = 0;
        TickAt(120.0f);
        TickAt(122.0f);
        assert(WaveDecider_GetState() == WD_TimerRunning);
        assert(gAB.state == AB_Pressure);
        assert(AntiBait_ShouldHoldWave());
    };

    // 9a: Standing biled survivor metrics + deadline prevention + active lure release
    setupArmedAt122();
    // Place 3 survivors at (0,0,0) flow=10, and 1 standing biled survivor at (400,0,0) flow=12 (delta +2 < 4)
    g_clients[4].origin = {400.0f, 0.0f, 0.0f};
    g_clients[4].flowPct = 12; // 10,10,10,12 -> median=10 (no flow progress), movedDist=100 < 1000
    g_clients[4].itTimer = 130.0f; // biled until t=130
    TickAt(123.0f);
    assert(gAB.vulnerableCount == 1);
    assert(gAB.activeCount == 4); // standing biled still counted!
    assert(gAB.lastMaxPct == 12); // flowPcts still includes biled survivor!
    assert(gAB.lastAvgPct == 11); // RoundToNearest((10+10+10+12)/4) = 11
    {
        int aP{}, mP{}, medP{}, hi{}, act{}, vul{}, iso{}, grp{};
        float spr{}, avgN{};
        Vec ctr{};
        assert(AntiBait_GetProgressSnapshot(aP, mP, medP, hi, spr, avgN, act, vul, iso, grp, ctr));
        assert(act == 4 && vul == 1 && Approx(ctr[0], 100.0f) && mP == 12);
    }
    TickAt(124.0f); // deadline reached with biled survivor -> prevented lure entry!
    assert(g_startWaveCalls == 1);

    enterHoldAt124();
    g_clients[2].itTimer = 140.0f;
    TickAt(125.0f); // biled during active lure -> immediate main-wave release!
    assert(g_startWaveCalls == 1 && !gST.lureActive);

    // 9b: Progress by median flow delta (1 runner does not move lower-median; 3 movers do)
    setupArmedAt122();
    g_clients[1].flowPct = 13; // only 1 moved +3 (and <12 runner gap)
    TickAt(122.5f);
    assert(gAB.lastMedianPct == 10); // lower median of [10,10,10,13] is 10
    g_clients[2].flowPct = 14;
    g_clients[3].flowPct = 14;
    g_clients[4].flowPct = 14; // lower median [13,14,14,14] -> 14 (+4 >= 4)
    TickAt(123.0f);
    assert(gAB.state == AB_Recover);
    TickAt(124.0f);
    assert(g_startWaveCalls == 1); // prevented lure at deadline

    enterHoldAt124();
    for (int i = 1; i <= 4; ++i) g_clients[i].flowPct = 14;
    TickAt(125.0f); // progress during active lure -> immediate main-wave release!
    assert(g_startWaveCalls == 1 && !gST.lureActive);

    // 9c: Progress by center distance (>= 1000u with 0 flow delta)
    setupArmedAt122();
    for (int i = 1; i <= 4; ++i) g_clients[i].origin = {1000.0f, 0.0f, 0.0f};
    TickAt(123.0f);
    assert(gAB.state == AB_Recover);
    TickAt(124.0f);
    assert(g_startWaveCalls == 1);

    enterHoldAt124();
    for (int i = 1; i <= 4; ++i) g_clients[i].origin = {1000.0f, 0.0f, 0.0f};
    TickAt(125.0f);
    assert(g_startWaveCalls == 1 && !gST.lureActive);

    // 9d: Tank pressure (distant Tank >1200u does NOT break lure; Tank <=1200u prevents/clears lure)
    enterHoldAt124();
    g_clients[5].inGame = true; g_clients[5].alive = true; g_clients[5].team = TEAM_INFECTED;
    g_clients[5].zombieClass = ZC_TANK; g_clients[5].isGhost = false;
    g_clients[5].origin = {1500.0f, 0.0f, 0.0f}; // >1200u
    TickAt(125.0f);
    assert(WaveDecider_GetState() == WD_IntensiveCheck && gAB.state == AB_Pressure);
    g_clients[5].origin = {1200.0f, 0.0f, 0.0f}; // <=1200u -> Tank pressure!
    TickAt(126.0f);
    assert(g_startWaveCalls == 1 && !gST.lureActive);

    setupArmedAt122();
    g_clients[5].inGame = true; g_clients[5].alive = true; g_clients[5].team = TEAM_INFECTED;
    g_clients[5].zombieClass = ZC_TANK; g_clients[5].isGhost = false;
    g_clients[5].origin = {800.0f, 0.0f, 0.0f};
    TickAt(123.0f);
    TickAt(124.0f);
    assert(g_startWaveCalls == 1);

    // 9e: Dead, Incap, Ledged, Pinned (each tested for BOTH deadline prevention and immediate lure release)
    enum VulnKind { VK_Dead, VK_Incap, VK_Ledged, VK_Pinned };
    for (VulnKind vk : {VK_Dead, VK_Incap, VK_Ledged, VK_Pinned}) {
        auto applyVuln = [&](int c) {
            if (vk == VK_Dead) g_clients[c].alive = false;
            else if (vk == VK_Incap) g_clients[c].incap = true;
            else if (vk == VK_Ledged) g_clients[c].hangingFromLedge = true;
            else if (vk == VK_Pinned) g_clients[c].jockeyAttacker = 12;
        };
        setupArmedAt122();
        applyVuln(1);
        TickAt(123.0f);
        assert(gAB.vulnerableCount == 1);
        TickAt(124.0f);
        assert(g_startWaveCalls == 1);

        enterHoldAt124();
        applyVuln(1);
        TickAt(125.0f);
        assert(g_startWaveCalls == 1 && !gST.lureActive);
    }

    // 9f: Formation break (3+1 isolated / split >800u): prevents lure entry at deadline
    //     AND immediately releases active lure when survivors split to check the lure sound!
    ResetSimulation(100.0f);
    StartFreshWave(6, 6);
    TickAt(108.0f);
    gST.totalSI = 0;
    gST.siQueueCount = 0;
    for (int i = 1; i <= 3; ++i) g_clients[i].origin = {-325.0f, 0.0f, 0.0f};
    g_clients[4].origin = {975.0f, 0.0f, 0.0f}; // dist=1300 (>=1200 isolateDist, <1500 teamDist), center=(0,0,0)
    TickAt(120.0f);
    assert(gAB.isolatedCount == 1 && gAB.lastSpreadDist < 1500.0f);
    assert(!AntiBait_ShouldHoldWave());
    TickAt(124.0f);
    assert(g_startWaveCalls == 1);

    enterHoldAt124();
    for (int i = 1; i <= 3; ++i) g_clients[i].origin = {-325.0f, 0.0f, 0.0f};
    g_clients[4].origin = {975.0f, 0.0f, 0.0f};
    TickAt(125.0f); // teamHolding became false -> immediate main-wave release!
    assert(g_startWaveCalls == 1 && !gST.lureActive);

    std::cout << "[PASS] (9) Progress/Tank/dead/incap/ledged/pinned/biled/formation-break prevent & release lure + biled metrics\n";

    // ------------------------------------------------------------------
    // (10) Low-HP no-meds pause & pause hierarchy (asserted via public AntiBait_Update / AB_Paused state)
    // ------------------------------------------------------------------
    ResetSimulation(100.0f);
    StartFreshWave(6, 6);
    TickAt(108.0f);
    assert(gAB.state == AB_Observe);
    // All 4 standing survivors HP 39 (< 40), no meds (only molotov) -> pauses!
    for (int i = 1; i <= 4; ++i) {
        g_clients[i].health = 39;
        g_clients[i].slot4Item = "weapon_molotov";
    }
    // Boundary: if one standing survivor has HP == 40 (>= inf_antibait_lowhp), does NOT pause!
    g_clients[1].health = 40;
    TickAt(109.0f);
    assert(gAB.state != AB_Paused);
    g_clients[1].health = 39;
    // Incap survivor with HP 300 is ignored for standing HP check, still must not prevent pause if no meds.
    g_clients[4].incap = true;
    g_clients[4].health = 300;
    TickAt(110.0f);
    assert(gAB.state == AB_Paused);

    // Dead survivor with medkit does NOT count as living survivor carrying meds!
    g_clients[4].incap = false;
    g_clients[4].alive = false;
    g_clients[4].slot3Item = "weapon_first_aid_kit";
    TickAt(111.0f);
    assert(gAB.state == AB_Paused);
    g_clients[4].alive = true;
    g_clients[4].incap = true; // Living incapped survivor carrying meds DOES count!
    TickAt(112.0f);
    assert(gAB.state != AB_Paused);
    g_clients[4].incap = false;
    g_clients[4].slot3Item = "";

    // Test all 4 heal items unpause: first_aid_kit, defibrillator, pain_pills, adrenaline
    for (const char* med : {"weapon_first_aid_kit", "weapon_defibrillator", "weapon_pain_pills", "weapon_adrenaline"}) {
        g_clients[1].slot3Item = "";
        g_clients[1].slot4Item = "";
        for (int i = 1; i <= 4; ++i) g_clients[i].health = 20;
        TickAt(g_now + 1.0f);
        assert(gAB.state == AB_Paused);
        if (std::string(med) == "weapon_first_aid_kit" || std::string(med) == "weapon_defibrillator")
            g_clients[2].slot3Item = med;
        else
            g_clients[2].slot4Item = med;
        TickAt(g_now + 1.0f);
        assert(gAB.state != AB_Paused);
        g_clients[2].slot3Item = "";
        g_clients[2].slot4Item = "";
    }

    // Even at HP 100 WITH medkits, Tank / half-down / all-pinned still pause!
    ResetSimulation(100.0f);
    StartFreshWave(6, 6);
    TickAt(108.0f);
    for (int i = 1; i <= 4; ++i) {
        g_clients[i].health = 100;
        g_clients[i].slot3Item = "weapon_first_aid_kit";
        g_clients[i].slot4Item = "weapon_pain_pills";
    }
    TickAt(g_now + 1.0f);
    assert(gAB.state != AB_Paused);
    // Tank pressure at high HP
    g_clients[5].inGame = true; g_clients[5].alive = true; g_clients[5].team = TEAM_INFECTED;
    g_clients[5].zombieClass = ZC_TANK; g_clients[5].isGhost = false;
    g_clients[5].origin = {500.0f, 0.0f, 0.0f};
    TickAt(g_now + 1.0f);
    assert(gAB.state == AB_Paused);
    g_clients[5].alive = false;
    TickAt(g_now + 1.0f);
    assert(gAB.state != AB_Paused);
    // Half down (2/4) at high HP
    g_clients[1].incap = true;
    g_clients[2].incap = true;
    TickAt(g_now + 1.0f);
    assert(gAB.state == AB_Paused);
    g_clients[1].incap = false;
    g_clients[2].incap = false;
    TickAt(g_now + 1.0f);
    assert(gAB.state != AB_Paused);
    // All 4 pinned at high HP
    for (int i = 1; i <= 4; ++i) g_clients[i].tongueOwner = 10 + i;
    TickAt(g_now + 1.0f);
    assert(gAB.state == AB_Paused);
    std::cout << "[PASS] (10) AntiBait_IsTeamLowHpNoMeds + meds unpause + Tank/half-down/all-pinned pause at high HP\n";

    // ------------------------------------------------------------------
    // (11) Flow failure immunity during lure, immediate lure release on split,
    //      and pre-deadline spread confirmation (3.0s): brief 2.0s spread + regroup
    //      cancels spreadSince without demoting AB_Pressure or resetting lastProgressTime;
    //      >=3.0s demotes to AB_Recover without resetting lastProgressTime.
    // ------------------------------------------------------------------
    enterHoldAt124();
    float origProgressTime = gAB.lastProgressTime;
    // Flow read failure on 1 survivor (and all 4) during lure:
    g_clients[1].flowValid = false;
    TickAt(125.0f);
    assert(gAB.vulnerableCount == 0);
    assert(gAB.activeCount == 4);
    assert(gAB.teamHolding);
    assert(WaveDecider_GetState() == WD_IntensiveCheck && gST.lureActive);
    for (int i = 1; i <= 4; ++i) g_clients[i].flowValid = false;
    TickAt(126.0f);
    assert(gAB.vulnerableCount == 0);
    assert(gAB.activeCount == 4);
    assert(gAB.lastMedianPct == -1);
    assert(WaveDecider_GetState() == WD_IntensiveCheck && gST.lureActive);
    // Flow recovers -> must NOT reset lastProgressTime!
    for (int i = 1; i <= 4; ++i) g_clients[i].flowValid = true;
    TickAt(127.0f);
    assert(Approx(gAB.lastProgressTime, origProgressTime));
    assert(WaveDecider_GetState() == WD_IntensiveCheck && gST.lureActive);

    // Symmetrical spread during active lure -> breaks teamHolding and releases main wave immediately!
    g_clients[1].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[2].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[3].origin = {900.0f, 0.0f, 0.0f};
    g_clients[4].origin = {900.0f, 0.0f, 0.0f};
    TickAt(128.0f);
    assert(g_startWaveCalls == 1 && !gST.lureActive);

    // Pre-deadline spread confirmation (3.0s) in anti_baiter.inc while WD_TimerRunning:
    ResetSimulation(100.0f);
    gCV.fSiInterval = 30.0f;
    gCV.fAntiBaitArmBefore = 20.0f;
    StartFreshWave(6, 6);
    TickAt(108.0f);
    assert(WaveDecider_GetState() == WD_TimerRunning);
    TickAt(118.0f);
    TickAt(120.0f);
    assert(gAB.state == AB_Pressure);
    origProgressTime = gAB.lastProgressTime;

    // Symmetrical spread around (0,0,0) so team center stays (0,0,0) (no distance progress!)
    g_clients[1].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[2].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[3].origin = {900.0f, 0.0f, 0.0f};
    g_clients[4].origin = {900.0f, 0.0f, 0.0f};
    TickAt(121.0f);
    assert(gAB.state == AB_Pressure);
    assert(Approx(gAB.spreadSince, 121.0f));
    assert(AntiBait_ShouldHoldWave()); // still holding during confirmation!
    TickAt(123.0f); // 2.0s < 3.0s -> still AB_Pressure
    assert(gAB.state == AB_Pressure);
    assert(Approx(gAB.spreadSince, 121.0f));
    assert(Approx(gAB.lastProgressTime, origProgressTime));
    // Regroup at 123.5 -> cancels spreadSince without demoting or resetting lastProgressTime!
    for (int i = 1; i <= 4; ++i) g_clients[i].origin = {0.0f, 0.0f, 0.0f};
    TickAt(123.5f);
    assert(gAB.state == AB_Pressure);
    assert(Approx(gAB.spreadSince, 0.0f));
    assert(Approx(gAB.lastProgressTime, origProgressTime));

    // Sustained >= 3.0s spread -> demotes to AB_Recover WITHOUT resetting lastProgressTime!
    g_clients[1].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[2].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[3].origin = {900.0f, 0.0f, 0.0f};
    g_clients[4].origin = {900.0f, 0.0f, 0.0f};
    TickAt(124.0f);
    assert(Approx(gAB.spreadSince, 124.0f));
    TickAt(126.9f);
    assert(gAB.state == AB_Pressure);
    TickAt(127.0f); // 3.0s elapsed -> AB_Recover
    assert(gAB.state == AB_Recover);
    assert(Approx(gAB.lastProgressTime, origProgressTime));
    assert(!AntiBait_ShouldHoldWave());
    std::cout << "[PASS] (11) Spread confirm (2s cancel vs 3s demote, no progress reset), instant lure split & flow failure immunity\n";

    // ------------------------------------------------------------------
    // (12) Runtime check on traitor_mode.inc + OnGameFrame AI cap:
    //      Traitor in SpawnAllowed materializes even when totalSI >= l4d_infected_limit,
    //      while AI spawn path pauses at totalSI >= l4d_infected_limit.
    // ------------------------------------------------------------------
    ResetSimulation(100.0f);
    gST.waveIndex = 2;
    gST.totalSI = gCV.iSiLimit; // Field completely full (6/6)
    gST.siQueueCount = 2;
    g_spawnQueueLen = 2;
    g_teleportQueueLen = 1;
    // AI OnGameFrame cap gate must block AI spawns when totalSI >= iSiLimit
    RunOnGameFrameAISpawnCapGate(g_now);
    assert(g_aiNormalSpawnAttempts == 0 && g_aiTeleportSpawnAttempts == 0);
    // Traitor client 6 in SpawnAllowed on release wave 2 must materialize even at 6/6!
    int traitor = 6;
    g_clients[traitor].inGame = true;
    g_clients[traitor].alive = true;
    g_clients[traitor].team = TEAM_INFECTED;
    g_clients[traitor].zombieClass = static_cast<int>(SI_Hunter);
    g_clients[traitor].isGhost = true;
    g_traitorManaged[traitor] = true;
    g_traitorEligible[traitor] = true;
    g_traitorQuotaOk[traitor] = true;
    g_ITState[traitor] = Traitor_SpawnAllowed;
    g_ITClass[traitor] = static_cast<int>(SI_Hunter);
    g_ITReleaseWave[traitor] = 2;
    assert(L4D_OnMaterializeFromGhostPre(traitor) == Plugin_Continue);
    L4D_OnMaterializeFromGhost(traitor);
    assert(g_ITState[traitor] == Traitor_Alive);
    assert(gST.totalSI == gCV.iSiLimit + 1); // 7 temporarily allowed
    // AI spawn still paused while totalSI >= iSiLimit
    RunOnGameFrameAISpawnCapGate(g_now + 0.1f);
    assert(g_aiNormalSpawnAttempts == 0 && g_aiTeleportSpawnAttempts == 0);

    // Per-frame spawn throttle decoupled from search attempts:
    // - Failed search slices still run up to iSpawnAttemptsPerFrame (8).
    // - Actual spawns stop immediately at iMaxSpawnsPerFrame (1).
    gST.totalSI = 0;
    gST.siQueueCount = 6;
    g_spawnQueueLen = 6;
    g_teleportQueueLen = 0;
    g_aiSpawnAttemptSucceeds = false;
    RunOnGameFrameAISpawnCapGate(g_now + 0.2f);
    assert(g_aiNormalSpawnAttempts == gCV.iSpawnAttemptsPerFrame && g_aiSpawnSuccesses == 0);
    g_aiNormalSpawnAttempts = 0;
    g_aiSpawnAttemptSucceeds = true;
    RunOnGameFrameAISpawnCapGate(g_now + 0.3f);
#if ACTIVE_ONLY
    assert(g_aiNormalSpawnAttempts == gCV.iMaxSpawnsPerFrame && g_aiSpawnSuccesses == 1 && gST.totalSI == 1);
#else
    // 保底版本不限制单帧生成数，但总数仍不得越过特感上限。
    assert(g_aiSpawnSuccesses >= 1 && gST.totalSI <= gCV.iSiLimit);
#endif
    std::cout << "[PASS] (12) Traitor SpawnAllowed exempt from totalSI cap while AI spawn enforces cap & per-frame spawn throttle\n";

#if ACTIVE_ONLY
    // A failed teleport yields even when there is only one attempt per frame.
    ResetSimulation();
    gST.siQueueCount = g_spawnQueueLen = g_teleportQueueLen = 1;
    gCV.iSpawnAttemptsPerFrame = 1;
    RunOnGameFrameAISpawnCapGate(g_now);
    assert(g_aiTeleportSpawnAttempts == 1 && g_aiNormalSpawnAttempts == 0);
    RunOnGameFrameAISpawnCapGate(g_now + 0.01f);
    assert(g_aiNormalSpawnAttempts == 1);
    gCV.iSpawnAttemptsPerFrame = 8;
    g_aiRetryDeferred = true;
    RunOnGameFrameAISpawnCapGate(g_now + 0.02f);
    assert(g_aiTeleportSpawnAttempts == 2 && g_aiNormalSpawnAttempts == 2);
    assert(gST.siQueueCount == 1 && gST.totalSI == 0);

    SpawnRetryState retry{};
    retry.Reset();
    retry.deferTick = GetGameTickCount();
    assert(retry.Deferred(SI_Hunter, false) && retry.delay == 0);
    for (float delay : {0.1f, 0.2f, 0.4f, 0.8f, 1.0f, 1.0f}) {
        retry.Schedule(g_now, g_targetNav);
        assert(Approx(retry.delay, delay));
        g_now += delay * 0.5f;
        assert(retry.Deferred(SI_Hunter, false));
        g_now = retry.retryAfter;
        assert(!retry.Deferred(SI_Hunter, false) && retry.delay > 0);
    }
    retry.Schedule(g_now, g_targetNav++);
    g_now += 0.11f;
    assert(!retry.Deferred(SI_Hunter, false) && retry.delay == 0);

    assert(SpawnScore_ShouldRejectBehindFlow(45, 50, SI_Hunter, false));
    assert(!SpawnScore_ShouldRejectBehindFlow(45, 50, SI_Hunter, true));
    assert(!SpawnScore_ShouldRejectBehindFlow(45, 50, SI_Smoker, false));
    assert(!SpawnScore_ShouldRejectBehindFlow(80, 90, SI_Hunter, false));
    gCV.iScoreBehindSoftPct = 101;
    assert(SpawnScore_ShouldRejectBehindFlow(80, 90, SI_Hunter, true));
    // At -4 Flow and 400u below the target, the two penalties add up to 100.
    float drop, multiplier;
    int steps;
    float behind = ComputeBehindFlowPenalty(-4, SI_Hunter);
    float low = ComputeLowHeightPenalty(0, 400, -4, drop, steps, multiplier);
    assert(behind == 20 && low == 80);
    assert(SpawnScore_ApplyPositionPenalties(60, false, behind, low) == 0);
    assert(Approx(SpawnScore_ApplyPositionPenalties(60, true, behind, low), 6));
    assert(Approx(behind + low, 54));
    // Forward but far below, near the cutoff observed on c3m4_plantation.
    behind = 0;
    low = ComputeLowHeightPenalty(0, 633.7f, 16, drop, steps, multiplier);
    assert(Approx(SpawnScore_ApplyPositionPenalties(60.03f, false, behind, low), 0.03f));
    low = ComputeLowHeightPenalty(0, 650, 16, drop, steps, multiplier);
    assert(SpawnScore_ApplyPositionPenalties(60.03f, false, behind, low) == 0);
    assert(SpawnScore_ApplyPositionPenalties(60.03f, true, behind, low) > 0);
    std::cout << "[PASS] (12b) Queue fairness, bounded retries and high-to-low spawn scoring\n";
#endif

    // ------------------------------------------------------------------
    // (13) & (14) Clearing WD_IntensiveCheck releases immediately (no extra 16s timer),
    //      timing callbacks fire in exact order with timestamps, and wave_spawn_report.inc
    //      logs kill-phase, base-countdown, and Anti-Bait lure durations.
    // ------------------------------------------------------------------
    ResetSimulation(100.0f);
    g_autoRestartWaveOnStartWave = false; // Inspect exact state right at StartWave
    StartFreshWave(6, 6);
    // Kill phase runs 8.0s (100 -> 108)
    TickAt(108.0f);
    assert(WaveDecider_GetState() == WD_TimerRunning);
    gST.totalSI = 0;
    gST.siQueueCount = 0;
    // Base countdown runs 16.0s (108 -> 124), arming at 120
    TickAt(120.0f);
    TickAt(124.0f);
    assert(WaveDecider_GetState() == WD_IntensiveCheck && gST.lureActive);
    // Lure holds for 4.0s (124 -> 128), then survivors progress -> IMMEDIATE StartWave (no second 16s timer!)
    for (int i = 1; i <= 4; ++i) g_clients[i].flowPct = 15;
    TickAt(128.0f);
    assert(g_startWaveCalls == 1 && !gST.lureActive);
    assert(WaveDecider_GetState() == WD_Idle); // Reset inside ReleaseWave before StartWave re-enters

    auto findLog = [&](const std::string& needle, size_t startIdx = 0) -> size_t {
        for (size_t i = startIdx; i < g_perfLogs.size(); ++i) {
            if (g_perfLogs[i].find(needle) != std::string::npos) return i;
        }
        assert(false && "Expected SpawnWave log line not found");
        return std::string::npos;
    };

    size_t idxBegin = findLog("[SpawnWave][Begin] wave=1");
    size_t idxCd = findLog("[SpawnWave][Timing] wave=1 event=countdown_start waveElapsedMs=8000.0", idxBegin + 1);
    size_t idxHoldStart = findLog("[SpawnWave][AntiBait] wave=1 event=hold_start waveElapsedMs=24000.0 countdownElapsedMs=16000.0", idxCd + 1);
    size_t idxHoldEnd = findLog("[SpawnWave][AntiBait] wave=1 event=hold_release extendedMs=4000.0", idxHoldStart + 1);
    size_t idxSummary = findLog("[SpawnWave][Summary] state=final reason=next_wave wave=1 durationMs=28000.0 killPhaseMs=8000.0 countdownMs=16000.0 antiBaitExtendedMs=4000.0", idxHoldEnd + 1);
    assert(idxBegin < idxCd && idxCd < idxHoldStart && idxHoldStart < idxHoldEnd && idxHoldEnd < idxSummary);

    // Ensure RecordCountdownStart fired ONLY ONCE before StartWave (no second 16s timer appended)
    int cdCount = 0;
    for (const auto& line : g_perfLogs) {
        if (line.find("event=countdown_start") != std::string::npos) cdCount++;
    }
    assert(cdCount == 1);

    // Also verify immediate release on EventPressure during unpaused WD_IntensiveCheck
    ResetSimulation(100.0f);
    StartFreshWave(6, 6);
    TickAt(108.0f);
    gST.totalSI = 0;
    gST.siQueueCount = 0;
    TickAt(120.0f);
    TickAt(124.0f);
    assert(WaveDecider_GetState() == WD_IntensiveCheck && gST.lureActive);
    g_eventBypass = true;
    TickAt(127.0f); // immediate release at 127.0
    assert(g_startWaveCalls == 1 && !gST.lureActive);
    findLog("[SpawnWave][AntiBait] wave=1 event=hold_release extendedMs=3000.0");
    findLog("killPhaseMs=8000.0 countdownMs=16000.0 antiBaitExtendedMs=3000.0");

    // Also verify unheld early-kill wave summary (killPhaseMs=2000.0, countdownMs=16000.0, antiBaitExtendedMs=0.0)
    ResetSimulation(100.0f);
    g_clients[1].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[3].origin = {900.0f, 0.0f, 0.0f};
    StartFreshWave(0, 0);
    TickAt(102.0f);
    assert(WaveDecider_GetState() == WD_TimerRunning);
    TickAt(118.0f);
    assert(g_startWaveCalls == 1);
    findLog("killPhaseMs=2000.0 countdownMs=16000.0 antiBaitExtendedMs=0.0");

    std::cout << "[PASS] (13) & (14) Immediate release, exact timing callback order, and wave_spawn_report durations\n";

    // ------------------------------------------------------------------
    // (15) Anti-Bait blocked multi-flag telemetry & clean AB_Off / scripted-event transitions
    // ------------------------------------------------------------------
    ResetSimulation(100.0f);
    gCV.bAntiBaitDebug = true;
    StartFreshWave(6, 6);
    TickAt(108.0f);
    // Activate BOTH tank pressure and low-HP-no-meds simultaneously -> paused with multi-flag log!
    g_clients[5].inGame = true; g_clients[5].alive = true; g_clients[5].team = TEAM_INFECTED;
    g_clients[5].zombieClass = ZC_TANK; g_clients[5].isGhost = false;
    g_clients[5].origin = {600.0f, 0.0f, 0.0f};
    for (int i = 1; i <= 4; ++i) g_clients[i].health = 20;
    TickAt(109.0f);
    assert(gAB.state == AB_Paused && gAB.blockedSince > 0.0f);
    {
        bool foundMultiBlocked = false;
        for (const auto& line : g_debugLogs) {
            if (line.find("[AB] blocked ") != std::string::npos
                && line.find("allPinned=0") != std::string::npos
                && line.find("scriptedEvent=0") != std::string::npos
                && line.find("tankPressure=1") != std::string::npos
                && line.find("lowHpNoMeds=1") != std::string::npos) {
                foundMultiBlocked = true;
                break;
            }
        }
        assert(foundMultiBlocked);
    }
    // Scripted event begins while paused -> AB_Off cleanly clears pause/blocked/hold state
    g_eventBypass = true;
    TickAt(110.0f);
    assert(gAB.state == AB_Off && gAB.eventSuppressed);
    assert(Approx(gAB.blockedSince, 0.0f) && Approx(gAB.pressureSince, 0.0f) && Approx(gAB.spreadSince, 0.0f));
    assert(!gAB.allPinned && !gAB.teamHolding && !gAB.spreadStallPressure && !AntiBait_ShouldHoldWave());
    // Clear Tank/LowHP and end scripted event -> fresh AB_Grace without stale pause state
    g_clients[5].alive = false;
    for (int i = 1; i <= 4; ++i) g_clients[i].health = 100;
    g_eventBypass = false;
    TickAt(111.0f);
    assert(gAB.state == AB_Grace && !gAB.eventSuppressed && Approx(gAB.blockedSince, 0.0f));

    // Disabling Anti-Bait while in AB_Pressure/hold -> AB_Off clears timers; re-enabling restarts AB_Grace
    ResetSimulation(100.0f);
    StartFreshWave(6, 6);
    TickAt(108.0f);
    TickAt(120.0f);
    assert(gAB.state == AB_Pressure);
    gCV.bAntiBaitEnable = false;
    TickAt(121.0f);
    assert(gAB.state == AB_Off && !gAB.spreadStallPressure && !AntiBait_ShouldHoldWave());

    std::cout << "[PASS] (15) Anti-Bait blocked multi-flag telemetry & clean AB_Off / scripted-event transitions\n";

    // ------------------------------------------------------------------
    // (16) Elevator ride freeze: no mid-shaft wave stacking/clock steal,
    //      4s exit floor, Z-elevation baseline reset, and pause orthogonality
    // ------------------------------------------------------------------
    ResetSimulation(100.0f);
    g_clients[1].origin = {-900.0f, 0.0f, 0.0f};
    g_clients[3].origin = {900.0f, 0.0f, 0.0f};
    StartFreshWave(0, 0);
    TickAt(101.0f); // early trigger -> 16s timer starts at 101.0 (deadline 117.0)
    assert(WaveDecider_GetState() == WD_TimerRunning);
    TickAt(107.0f); // 6s elapsed, 10s remaining
    assert(Approx(WaveDecider_GetReleaseEta(), 10.0f));

    // Enter 30s elevator ride (107 -> 137) while rising +1500u in Z and losing flow readings
    AntiBait_OnElevatorEnter(107.0f);
    WaveDecider_OnElevatorEnter(107.0f);
    assert(WaveDecider_IsElevatorFrozen());
    for (int t = 108; t <= 137; ++t) {
        for (int s = 1; s <= 4; ++s) {
            g_clients[s].flowValid = false;
            g_clients[s].origin[2] = float(t - 107) * 50.0f; // +1500u vertical travel
        }
        // Pause mid-ride for 5s (115 -> 120) to verify orthogonal clock shift
        if (t == 115) {
            g_now = 115.0f;
            AntiBait_OnPause();
            WaveDecider_OnPause();
        } else if (t == 120) {
            g_now = 120.0f;
            AntiBait_OnUnpause();
            WaveDecider_OnUnpause();
        } else if (t < 115 || t > 120) {
            TickAt(float(t));
        }
        assert(g_startWaveCalls == 0);
        assert(Approx(WaveDecider_GetReleaseEta(), 10.0f));
    }
    g_now = 137.0f;
    for (int s = 1; s <= 4; ++s) g_clients[s].flowValid = true;
    AntiBait_OnElevatorExit(137.0f);
    WaveDecider_OnElevatorExit(137.0f);
    assert(!WaveDecider_IsElevatorFrozen());
    assert(Approx(WaveDecider_GetReleaseEta(), 10.0f));
    assert(!gAB.baselineCenterValid);
    TickAt(146.0f);
    assert(g_startWaveCalls == 0);
    TickAt(147.0f); // 137 + 10s remaining -> clean single wave release
    assert(g_startWaveCalls == 1);

    // Near-deadline / IntensiveCheck elevator entry enforces 4.0s exit buffer
    ResetSimulation(200.0f);
    StartFreshWave(6, 6);
    TickAt(208.0f);
    gST.totalSI = 0;
    gST.siQueueCount = 0;
    TickAt(220.0f);
    TickAt(224.0f); // enters WD_IntensiveCheck lure hold
    assert(WaveDecider_GetState() == WD_IntensiveCheck && gST.lureActive);
    AntiBait_OnElevatorEnter(225.0f);
    WaveDecider_OnElevatorEnter(225.0f);
    assert(WaveDecider_GetState() == WD_TimerRunning && !gST.lureActive);
    g_now = 245.0f;
    AntiBait_OnElevatorExit(245.0f);
    WaveDecider_OnElevatorExit(245.0f);
    assert(Approx(WaveDecider_GetReleaseEta(), 4.0f));
    TickAt(248.0f);
    assert(g_startWaveCalls == 0);
    TickAt(249.0f); // fires after 4s exit grace
    assert(g_startWaveCalls == 1);

    std::cout << "[PASS] (16) Elevator ride freeze, Z-baseline reset, 4s exit grace, and pause orthogonality\n";
    std::cout << "ALL INFECTED WAVE TIMING CONTRACTS PASSED\n";
    return 0;
}
"""

    return "\n".join([harness_head, sp_modules, ai_cap_wrapper, tests])


def run_suite(label: str, archived: bool) -> None:
    print(f"== {label} ==")
    cvars = run_static_checks(archived)
    print("[PASS] Static checks: ConVar defaults, no lastSpawnTime gap gate, traitor SpawnAllowed vs AI cap, report format")
    cpp_code = build_cpp_source(cvars, archived)
    compiler = shutil.which("c++") or shutil.which("g++")
    if not compiler:
        raise SystemExit("A C++17 compiler (c++/g++) is required")
    with tempfile.TemporaryDirectory(prefix="infected-wave-timing-") as tmpdir:
        tmp = Path(tmpdir)
        src = tmp / "check.cpp"
        binary = tmp / "check"
        src.write_text(cpp_code, encoding="utf-8")
        try:
            subprocess.run(
                [
                    compiler,
                    "-std=c++17",
                    "-Wall",
                    "-Wextra",
                    "-Wno-unused-parameter",
                    "-Wno-switch",
                    str(src),
                    "-o",
                    str(binary),
                ],
                check=True,
                text=True,
                capture_output=True,
            )
        except subprocess.CalledProcessError as exc:
            print("C++ compile failed:\n", exc.stderr)
            raise
        subprocess.run([str(binary)], check=True)


def main() -> None:
    global IC_DIR, IC_SP
    run_suite("infected_control (active)", archived=False)
    IC_SP = IC_SP.with_name(f"infected_control{ARCHIVE_TAG}.sp")
    IC_DIR = IC_DIR.with_name(f"infected_control{ARCHIVE_TAG}")
    run_suite(f"infected_control{ARCHIVE_TAG} (archived fallback)", archived=True)


if __name__ == "__main__":
    main()
