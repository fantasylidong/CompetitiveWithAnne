#!/usr/bin/env python3
"""Enforce AnneDB connection-hub, databases.cfg, locking, lifecycle, and session rules."""

from __future__ import annotations

import os
import re
import sys
from collections import Counter
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
SOURCE_ROOT = REPO_ROOT / "addons" / "sourcemod" / "scripting"
CFG_ROOT = REPO_ROOT / "cfg"
GENERALFIXES_PATH = CFG_ROOT / "generalfixes.cfg"
DATABASES_CFG_PATH = REPO_ROOT / "addons" / "sourcemod" / "configs" / "databases.cfg"
ANNE_DB_SP_PATH = SOURCE_ROOT / "extend" / "anne_db.sp"

EXCLUDED_PREFIXES = (
    "archive/",
    "disabled/",
    "dev_plugins/",
    "sourcemod/",
)
EXCLUDED_PATHS = {
    "include/anne_db.inc",
    "extend/anne_db.sp",
}

EXPECTED_MYSQL_FIELDS = {
    "host": "home.trygek.com",
    "port": "12345",
    "user": "morzlee",
    "pass": "anne123",
    "timeout": "15",
}
CANONICAL_SECTION_DATABASES = {
    "l4dstats": "l4d2stats",
    "rpg": "l4d2stats",
    "chatlog": "chat",
    "globalchat": "chat",
    "sourcebans": "sourcebans",
}
REQUIRED_SQLITE_SECTIONS = ("storage-local", "clientprefs")

DIRECT_NATIVES = (
    "AnneDB_IsManaged",
    "AnneDB_Connect",
    "AnneDB_TConnect",
    "AnneDB_ConnectSync",
    "AnneDB_IsProviderConnection",
)

# Frozen pre-existing legacy exceptions (cannot grow).
LEGACY_UNLOCKED_HANDLE_ALLOWLIST = {
    ("extend/l4d_stats/output_rank_timing.inc", "UpdateServerSettings", "SQL_GetError"): 1,
    ("extend/l4d_stats/output_rank_timing.inc", "UpdateServerSettings", "SQL_Execute"): 1,
}
LEGACY_SYNC_BLOCKING_ALLOWLIST = {
    ("extend/chatlog.sp", "Command_ReloadIgnore"): 1,
    ("extend/chatlog.sp", "OnMapStart"): 1,
    ("extend/chatlog.sp", "SQL_ConnectChatLog"): 1,
    ("extend/chatlog.sp", "Timer_SyncIgnoreList"): 1,
    ("extend/l4d2_blacklist.sp", "DB_Connect"): 1,
    ("extend/l4d2_blacklist.sp", "OnCvarChanged"): 1,
}
LEGACY_TIMER_SYNC_ALLOWLIST = {
    ("extend/chatlog.sp", "Timer_SyncIgnoreList"): 1,
}
LEGACY_ONSTART_TRANSITIVE_ALLOWLIST = {
    ("extend/sbpp_comms.sp", "OnClientPostAdminCheck->DB_Connect", "AnneDB_TConnectCompat"): 1,
}
LEGACY_MAP_CLOSE_ALLOWLIST = {
    ("extend/sbpp_comms.sp", "OnMapEnd", "g_hDatabase"): 1,
}

LOAD_TIME_FUNCTIONS = {
    "AskPluginLoad2",
    "OnPluginStart",
    "OnAllPluginsLoaded",
    "OnConfigsExecuted",
    "OnLibraryAdded",
    "InitializeLateLoadClients",
    "TraitorQuota_OnAllPluginsLoaded",
}

COMMENT_OR_STRING_RE = re.compile(
    r"//[^\n]*|/\*[\s\S]*?\*/|\"(?:\\(?:\r?\n|.)|[^\"\\])*\"|'(?:\\(?:\r?\n|.)|[^'\\])*'"
)
INCLUDE_RE = re.compile(r'^\s*#(?:include|tryinclude)\s+([<"])([^>"]+)[>"]', re.MULTILINE)
DEFINE_STR_RE = re.compile(r'^\s*#define\s+([A-Za-z_][A-Za-z0-9_]*)\s+"([^"]+)"', re.MULTILINE)
CONST_STR_RE = re.compile(
    r'(?:char|String:)\s*([A-Za-z_][A-Za-z0-9_]*)\s*(?:\[[^\]]*\])?\s*=\s*"([^"]+)"'
)
RAW_CONNECT_RE = re.compile(
    r"\b(?:Database\s*\.\s*Connect|SQL_TConnect|SQL_Connect|SQL_DefConnect|SQL_ConnectCustom|SQL_ConnectEx)\s*\("
)
ANNE_ONSTART_CONNECT_RE = re.compile(r"\bAnneDB_T?Connect\w*\s*\(")
ANNE_SYNC_CONNECT_RE = re.compile(r"\b(AnneDB_ConnectSync(?:Compat)?)\s*\(")
ANNE_ASYNC_CONNECT_RE = re.compile(r"\b(AnneDB_T?Connect(?:Compat)?)\s*\(")
SYNC_QUERY_RE = re.compile(r"\b(SQL_Query|SQL_FastQuery|SQL_Execute)\s*\(")
HANDLE_STATUS_RE = re.compile(r"\b(SQL_GetAffectedRows|SQL_GetInsertId|SQL_GetError)\s*\(")
SET_CHARSET_RE = re.compile(r"(?:\.|\bSQL_)SetCharset\s*\(")
LOCK_RE = re.compile(r"\bSQL_LockDatabase\s*\(\s*([^)]+?)\s*\)")
UNLOCK_RE = re.compile(r"\bSQL_UnlockDatabase\s*\(\s*([^)]+?)\s*\)")
CREATE_TIMER_RE = re.compile(r"\bCreate(?:Data)?Timer\s*\(")
SET_NAMES_SQL_RE = re.compile(r"\bSET\s+NAMES\b", re.IGNORECASE)
FORBIDDEN_SESSION_SQL_RE = re.compile(
    r"(?:\bSET\s+(?:@[A-Za-z_]\w*|@@\w+|SESSION\b|CHARACTER\s+SET\b|time_zone\b)"
    r"|\bCREATE\s+TEMPORARY\s+TABLE\b"
    r"|\bSTART\s+TRANSACTION\b)",
    re.IGNORECASE,
)
TX_STMT_SQL_RE = re.compile(
    r"(?:^|;)\s*(?:BEGIN(?:\s+(?:WORK|TRANSACTION))?|COMMIT(?:\s+(?:WORK|TRANSACTION))?|ROLLBACK(?:\s+(?:WORK|TRANSACTION))?)\s*(?:;|$)",
    re.IGNORECASE,
)
TX_WORD_RE = re.compile(
    r"\b(?:BEGIN(?:\s+(?:WORK|TRANSACTION))?|COMMIT(?:\s+(?:WORK|TRANSACTION))?|ROLLBACK(?:\s+(?:WORK|TRANSACTION))?)\b",
    re.IGNORECASE,
)
KEEPALIVE_SQL_RE = re.compile(r"^\s*SELECT\s+1\s*;?\s*$", re.IGNORECASE)
CALL_IDENT_RE = re.compile(r"\b([A-Za-z_][A-Za-z0-9_]*)\s*\(")


def line_number(text: str, offset: int) -> int:
    return text.count("\n", 0, offset) + 1


NON_NEWLINE_RE = re.compile(r"[^\n]")


def strip_and_mask(text: str) -> tuple[str, str]:
    """Single-pass comment stripping (clean) and comment+string masking (code)."""
    clean_parts: list[str] = []
    code_parts: list[str] = []
    last = 0
    for m in COMMENT_OR_STRING_RE.finditer(text):
        s, e = m.span()
        if s > last:
            chunk = text[last:s]
            clean_parts.append(chunk)
            code_parts.append(chunk)
        tok = m.group(0)
        masked = NON_NEWLINE_RE.sub(" ", tok)
        if tok.startswith("/"):
            clean_parts.append(masked)
            code_parts.append(masked)
        else:
            clean_parts.append(tok)
            code_parts.append(masked)
        last = e
    if last < len(text):
        tail = text[last:]
        clean_parts.append(tail)
        code_parts.append(tail)
    return "".join(clean_parts), "".join(code_parts)


def strip_comments(text: str) -> str:
    """Replace // and /* */ comments with spaces while keeping newlines and strings."""
    return strip_and_mask(text)[0]


def mask_comments_and_strings(text: str) -> str:
    """Replace comments and quoted literals with spaces while preserving offsets/newlines."""
    return strip_and_mask(text)[1]


def iter_string_literals(clean_text: str):
    """Yield (start_offset, end_offset, literal_content) accurately skipping char literals."""
    for m in COMMENT_OR_STRING_RE.finditer(clean_text):
        tok = m.group(0)
        if tok.startswith('"'):
            yield m.start(), m.end(), tok[1:-1]


def parse_kv_file(path: Path) -> dict:
    """Parse Valve KeyValues file into nested dicts."""
    text = path.read_text(encoding="utf-8-sig")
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


def check_generalfixes(violations: list[str]) -> None:
    if not GENERALFIXES_PATH.is_file():
        violations.append("cfg/generalfixes.cfg is missing")
        return
    clean = strip_comments(GENERALFIXES_PATH.read_text(encoding="utf-8"))
    loads: list[tuple[int, str]] = []
    for lineno, line in enumerate(clean.splitlines(), 1):
        stripped = line.strip()
        m = re.match(r"^sm\s+plugins\s+load\s+(\S+)", stripped)
        if m:
            loads.append((lineno, m.group(1)))
    if not loads:
        violations.append("cfg/generalfixes.cfg has no 'sm plugins load' line")
        return
    first_line, first_plugin = loads[0]
    if first_plugin != "extend/anne_db.smx":
        violations.append(
            f"cfg/generalfixes.cfg:{first_line}: first 'sm plugins load' must be "
            f"'extend/anne_db.smx', found {first_plugin!r}"
        )


def check_keepalive_config(violations: list[str]) -> None:
    if not ANNE_DB_SP_PATH.is_file():
        violations.append("addons/sourcemod/scripting/extend/anne_db.sp is missing")
        return
    clean = strip_comments(ANNE_DB_SP_PATH.read_text(encoding="utf-8"))
    m = re.search(
        r'CreateConVar\s*\(\s*"anne_db_keepalive"\s*,\s*"([^"]+)"',
        clean,
    )
    if not m:
        violations.append("extend/anne_db.sp: missing anne_db_keepalive ConVar")
    else:
        try:
            val = float(m.group(1))
        except ValueError:
            violations.append(f"extend/anne_db.sp: invalid anne_db_keepalive default {m.group(1)!r}")
        else:
            if not (0.0 < val < 600.0):
                violations.append(
                    f"extend/anne_db.sp: anne_db_keepalive default {val} must be in (0, 600)"
                )

    for cfg in sorted(CFG_ROOT.rglob("*.cfg")):
        rel = cfg.relative_to(REPO_ROOT).as_posix()
        if rel.startswith("cfg/stripper/"):
            continue
        raw_cfg = cfg.read_text(encoding="utf-8", errors="replace")
        if "anne_db_keepalive" not in raw_cfg:
            continue
        lines_no_comments = "\n".join(ln.split("//", 1)[0] for ln in raw_cfg.splitlines())
        for cm in re.finditer(
            r'^\s*(?:sm_cvar\s+)?anne_db_keepalive\s+"?([^"\s]+)"?',
            lines_no_comments,
            re.MULTILINE,
        ):
            try:
                val = float(cm.group(1))
            except ValueError:
                continue
            if not (0.0 < val < 600.0):
                violations.append(
                    f"{rel}: anne_db_keepalive={val} must be strictly between 0 and 600"
                )


def check_databases_cfg(violations: list[str]) -> tuple[set[str], dict[str, tuple[str, ...]]]:
    managed_sections: set[str] = set()
    section_targets: dict[str, tuple[str, ...]] = {}
    if not DATABASES_CFG_PATH.is_file():
        violations.append("addons/sourcemod/configs/databases.cfg is missing")
        return managed_sections, section_targets

    kv = parse_kv_file(DATABASES_CFG_PATH)
    databases = kv.get("Databases")
    if not isinstance(databases, dict):
        violations.append("addons/sourcemod/configs/databases.cfg missing 'Databases' root")
        return managed_sections, section_targets

    driver_default = str(databases.get("driver_default", "mysql")).strip().lower()
    for sqlite_name in REQUIRED_SQLITE_SECTIONS:
        sec = databases.get(sqlite_name)
        if not isinstance(sec, dict):
            violations.append(f"databases.cfg: missing required sqlite section {sqlite_name!r}")
            continue
        drv = str(sec.get("driver", "")).strip().lower()
        if drv != "sqlite":
            violations.append(
                f"databases.cfg: section {sqlite_name!r} must have driver='sqlite', got {drv!r}"
            )

    for sec_name, expected_db in CANONICAL_SECTION_DATABASES.items():
        sec = databases.get(sec_name)
        if not isinstance(sec, dict):
            violations.append(f"databases.cfg: missing canonical section {sec_name!r}")
            continue
        actual_db = str(sec.get("database", ""))
        if actual_db != expected_db:
            violations.append(
                f"databases.cfg [{sec_name}]: database={actual_db!r}, expected {expected_db!r}"
            )

    for sec_name, sec_val in databases.items():
        if not isinstance(sec_val, dict):
            continue
        raw_drv = str(sec_val.get("driver", "default")).strip().lower()
        effective_drv = driver_default if raw_drv in ("", "default") else raw_drv
        if raw_drv in ("mysql", "default") or effective_drv == "mysql":
            managed_sections.add(sec_name)
            for field, expected in EXPECTED_MYSQL_FIELDS.items():
                actual = str(sec_val.get(field, ""))
                if actual != expected:
                    violations.append(
                        f"databases.cfg [{sec_name}]: {field}={actual!r}, expected {expected!r}"
                    )
            section_targets[sec_name] = (
                effective_drv,
                str(sec_val.get("host", "")),
                str(sec_val.get("port", "")),
                str(sec_val.get("user", "")),
                str(sec_val.get("pass", "")),
                str(sec_val.get("database", "")),
            )
    return managed_sections, section_targets


def extract_paren_args(text: str, open_paren_end: int) -> tuple[str, int]:
    """Return (arg_text, close_paren_index) given offset right after '('."""
    depth = 1
    i = open_paren_end
    n = len(text)
    in_quote: str | None = None
    while i < n and depth > 0:
        ch = text[i]
        if in_quote:
            if ch == "\\":
                i += 2
                continue
            if ch == in_quote:
                in_quote = None
        else:
            if ch in ('"', "'"):
                in_quote = ch
            elif ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                if depth == 0:
                    return text[open_paren_end:i], i
        i += 1
    return text[open_paren_end:], n


def split_top_level_args(arg_text: str) -> list[str]:
    parts: list[str] = []
    buf: list[str] = []
    depth = 0
    in_quote: str | None = None
    i = 0
    n = len(arg_text)
    while i < n:
        ch = arg_text[i]
        if in_quote:
            buf.append(ch)
            if ch == "\\" and i + 1 < n:
                buf.append(arg_text[i + 1])
                i += 2
                continue
            if ch == in_quote:
                in_quote = None
        else:
            if ch in ('"', "'"):
                in_quote = ch
                buf.append(ch)
            elif ch in "([":
                depth += 1
                buf.append(ch)
            elif ch in ")]":
                depth -= 1
                buf.append(ch)
            elif ch == "," and depth == 0:
                parts.append("".join(buf).strip())
                buf = []
                i += 1
                continue
            else:
                buf.append(ch)
        i += 1
    tail = "".join(buf).strip()
    if tail or parts:
        parts.append(tail)
    return parts


def extract_functions(code_only: str) -> list[dict]:
    """Extract function/method blocks with name, params, body_start, body_end."""
    functions: list[dict] = []
    n = len(code_only)
    brace_stack: list[tuple[int, bool]] = []
    i = 0
    stmt_start = 0

    while i < n:
        ch = code_only[i]
        if ch == ";" and len(brace_stack) <= 1:
            stmt_start = i + 1
        elif ch == "{":
            header = code_only[stmt_start:i].strip()
            is_func = False
            name = ""
            params = ""
            if header.endswith(")"):
                close_p = i - 1
                while close_p >= stmt_start and code_only[close_p] in " \t\r\n":
                    close_p -= 1
                if close_p >= stmt_start and code_only[close_p] == ")":
                    depth = 1
                    p = close_p - 1
                    while p >= stmt_start and depth > 0:
                        if code_only[p] == ")":
                            depth += 1
                        elif code_only[p] == "(":
                            depth -= 1
                        p -= 1
                    if depth == 0:
                        open_p = p + 1
                        before = code_only[stmt_start:open_p].rstrip()
                        before_lines = [
                            ln for ln in before.splitlines() if not ln.lstrip().startswith("#")
                        ]
                        before_decl = "\n".join(before_lines)
                        m = re.search(r"([A-Za-z_][A-Za-z0-9_]*)\s*$", before_decl)
                        if (
                            "=" not in before_decl
                            and m
                            and m.group(1)
                            not in ("if", "for", "while", "switch", "else", "do", "case")
                        ):
                            is_func = True
                            name = m.group(1)
                            params = code_only[open_p + 1 : close_p]
            brace_stack.append((i, is_func))
            if is_func:
                functions.append({
                    "name": name,
                    "params": params,
                    "body_start": i,
                    "body_end": n,
                })
            stmt_start = i + 1
        elif ch == "}":
            if brace_stack:
                open_idx, was_func = brace_stack.pop()
                if was_func:
                    for fn in reversed(functions):
                        if fn["body_start"] == open_idx:
                            fn["body_end"] = i + 1
                            break
            stmt_start = i + 1
        i += 1
    return functions


def find_enclosing_function(functions: list[dict], offset: int) -> dict | None:
    best = None
    for fn in functions:
        if fn["body_start"] <= offset < fn["body_end"]:
            if best is None or fn["body_start"] > best["body_start"]:
                best = fn
    return best


def is_offset_locked(fn_code: str, rel_offset: int, handle_expr: str) -> bool:
    """Check if SQL_LockDatabase(handle_expr) is active and unlocked after rel_offset."""
    locks = [(m.start(), m.group(1).strip()) for m in LOCK_RE.finditer(fn_code)]
    unlocks = [(m.start(), m.group(1).strip()) for m in UNLOCK_RE.finditer(fn_code)]
    last_lock = -1
    for pos, arg in locks:
        if pos < rel_offset and arg == handle_expr:
            last_lock = pos
    if last_lock < 0:
        return False
    for pos, arg in unlocks:
        if last_lock < pos < rel_offset and arg == handle_expr:
            return False
    for pos, arg in unlocks:
        if pos > rel_offset and arg == handle_expr:
            return True
    return False


def is_guarded_by_condition(fn_clean: str, rel_offset: int, cond_re: re.Pattern[str]) -> bool:
    """Check if rel_offset lies inside a conditional block matching cond_re."""
    for m in re.finditer(r"\bif\s*\(", fn_clean):
        if m.start() >= rel_offset:
            break
        cond_text, close_p = extract_paren_args(fn_clean, m.end())
        if not cond_re.search(cond_text):
            continue
        j = close_p + 1
        n = len(fn_clean)
        while j < n and fn_clean[j] in " \t\r\n":
            j += 1
        if j >= n:
            continue
        if fn_clean[j] == "{":
            depth = 1
            k = j + 1
            in_q: str | None = None
            while k < n and depth > 0:
                c = fn_clean[k]
                if in_q:
                    if c == "\\":
                        k += 2
                        continue
                    if c == in_q:
                        in_q = None
                else:
                    if c in ('"', "'"):
                        in_q = c
                    elif c == "{":
                        depth += 1
                    elif c == "}":
                        depth -= 1
                k += 1
            if j <= rel_offset < k:
                return True
        else:
            semi = fn_clean.find(";", j)
            if semi != -1 and j <= rel_offset <= semi:
                return True
    return False


def is_query_result_handle(
    fn: dict | None,
    fn_code: str,
    arg0: str,
    connect_callbacks: set[str],
) -> bool:
    """Return True ONLY if arg0 is verifiably a query/result/statement handle, NOT a DB handle."""
    if not fn or not arg0:
        return False
    # 1. Local DBResultSet / DBStatement declaration or assignment from SQL_Query/AnneDB_LockedQuery/SQL_PrepareQuery
    if re.search(rf"\b(?:DBResultSet|DBStatement)\s+{re.escape(arg0)}\b", fn_code):
        return True
    if re.search(
        rf"\b{re.escape(arg0)}\s*=\s*(?:AnneDB_LockedQuery|SQL_Query|SQL_PrepareQuery)\s*\(",
        fn_code,
    ):
        return True

    # 2. Strict 4-parameter threaded query callback signature:
    #    (Handle owner, Handle hndl, const char[] error, any data) or
    #    (Database db, DBResultSet results, const char[] error, any data) or
    #    (Handle:owner, Handle:hndl, const String:error[], any:data)
    params = [p.strip() for p in fn["params"].split(",") if p.strip()]
    if len(params) == 4 and fn["name"] not in connect_callbacks:
        p0_m = re.search(r"([A-Za-z_][A-Za-z0-9_]*)\s*(?:=.*)?$", params[0])
        p1_m = re.search(r"([A-Za-z_][A-Za-z0-9_]*)\s*(?:=.*)?$", params[1])
        p0 = p0_m.group(1) if p0_m else ""
        p1 = p1_m.group(1) if p1_m else ""
        if arg0 == p1 and arg0 != p0:
            p0_is_owner_or_db = bool(re.match(r"^(?:Handle\s*:?\s*|Database\s+)", params[0]))
            p1_is_result = bool(
                re.match(r"^(?:Handle\s*:?\s*|DBResultSet\s+)", params[1])
            ) and not re.search(r"\bDatabase\b", params[1])
            p2_is_error_str = bool(re.search(r"\b(?:char|String)\b", params[2]))
            p3_is_data = bool(re.match(r"^(?:any|int|Handle|DataPack)\b", params[3]))
            if p0_is_owner_or_db and p1_is_result and p2_is_error_str and p3_is_data:
                return True
    return False


def localizer_is_sqlite_only(clean_text: str, raw_offset: int) -> bool:
    """Allow localizer.inc SQL_DefConnect only inside the inactive #else branch of #if LC_USE_SQLITE == 1."""
    if not re.search(r"^\s*#define\s+LC_USE_SQLITE\s+1\b", clean_text, re.MULTILINE):
        return False
    prefix = clean_text[:raw_offset]
    last_if = prefix.rfind("#if LC_USE_SQLITE")
    last_else = prefix.rfind("#else")
    last_endif = prefix.rfind("#endif")
    return last_if != -1 and last_else > last_if and last_endif < last_if


def collect_active_files() -> list[Path]:
    files: list[Path] = []
    for path in sorted(SOURCE_ROOT.rglob("*")):
        if not path.is_file() or path.is_symlink():
            continue
        if path.suffix not in (".sp", ".inc"):
            continue
        rel = path.relative_to(SOURCE_ROOT).as_posix()
        if rel.startswith(EXCLUDED_PREFIXES) or rel in EXCLUDED_PATHS:
            continue
        files.append(path.resolve())
    return files


def build_include_graph(
    files: list[Path],
    clean_texts: dict[Path, str],
) -> tuple[dict[Path, list[Path]], set[Path]]:
    src_resolved = SOURCE_ROOT.resolve()
    search_dirs = [
        src_resolved,
        src_resolved / "include",
        src_resolved / "extend",
        src_resolved / "optional",
        src_resolved / "optional" / "AnneHappy",
    ]
    # Pure dict lookups avoid repeated filesystem stat() syscalls.
    active_set = set(files)
    incs_map: dict[Path, list[Path]] = {}
    included_sp: set[Path] = set()

    def resolve_inc(cur: Path, kind: str, inc: str) -> Path | None:
        cands: list[Path] = []
        if kind == '"':
            cands.append(cur.parent / inc)
            if not inc.endswith((".inc", ".sp")):
                cands.append(cur.parent / (inc + ".inc"))
        for d in search_dirs:
            cands.append(d / inc)
            if not inc.endswith((".inc", ".sp")):
                cands.append(d / (inc + ".inc"))
        for c in cands:
            # Normalize '..' without filesystem syscall when possible
            norm = Path(os.path.normpath(c)) if ".." in c.parts else c
            if norm in active_set:
                return norm
        return None

    for p in files:
        incs: list[Path] = []
        for m in INCLUDE_RE.finditer(clean_texts[p]):
            tgt = resolve_inc(p, m.group(1), m.group(2))
            if tgt is not None:
                incs.append(tgt)
                if tgt.suffix == ".sp":
                    included_sp.add(tgt)
        incs_map[p] = incs
    return incs_map, included_sp


def resolve_mysql_files(
    files: list[Path],
    clean_texts: dict[Path, str],
    incs_map: dict[Path, list[Path]],
    managed_sections: set[str],
) -> set[Path]:
    direct_mysql: set[Path] = set()
    section_re = (
        re.compile(r'"(?:' + "|".join(re.escape(s) for s in sorted(managed_sections)) + r')"')
        if managed_sections
        else None
    )

    for p in files:
        clean = clean_texts[p]
        uses_anne_db = False
        for m in INCLUDE_RE.finditer(clean):
            inc_name = m.group(2)
            if inc_name in ("anne_db", "anne_db.inc") or inc_name.endswith("/anne_db.inc"):
                uses_anne_db = True
        if uses_anne_db or "AnneDB_" in clean:
            direct_mysql.add(p)
        elif section_re and section_re.search(clean) and re.search(r"\b(?:SQL_|Database\.)", clean):
            direct_mysql.add(p)

    mysql_files = set(direct_mysql)
    for sp in files:
        if sp.suffix != ".sp":
            continue
        visited: set[Path] = set()
        stack = [sp]
        unit_uses_mysql = sp in direct_mysql
        unit_nodes: list[Path] = []
        while stack:
            cur = stack.pop()
            if cur in visited or cur not in clean_texts:
                continue
            visited.add(cur)
            unit_nodes.append(cur)
            if cur in direct_mysql:
                unit_uses_mysql = True
            stack.extend(incs_map.get(cur, ()))
        if unit_uses_mysql:
            for node in unit_nodes:
                clean = clean_texts[node]
                if "SQLite_UseDatabase" in clean and node not in direct_mysql:
                    continue
                if re.search(r"\b(?:SQL_|Database\b|AnneDB_)", clean):
                    mysql_files.add(node)
    return mysql_files


def extract_db_handles(clean: str, code: str) -> set[str]:
    """Identify DB connection handle variable names in a file."""
    handles: set[str] = set()
    for m in re.finditer(r"\bDatabase\s+([A-Za-z_][A-Za-z0-9_]*)\b", code):
        handles.add(m.group(1))
    for m in re.finditer(
        r"\b([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(?:AnneDB_ConnectSync(?:Compat)?|SQL_Connect\w*|SQLite_UseDatabase)\s*\(",
        code,
    ):
        handles.add(m.group(1))
    for m in re.finditer(
        r"\b(?:AnneDB_SetCharsetIfOwned|AnneDB_IsShared|AnneDB_Locked(?:Fast)?Query|SQL_TQuery|SQL_ExecuteTransaction)\s*\(",
        code,
    ):
        args, _ = extract_paren_args(clean, m.end())
        arg0 = args.split(",", 1)[0].strip()
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", arg0):
            handles.add(arg0)
    for m in re.finditer(r"\b([A-Za-z_][A-Za-z0-9_]*)\s*\.\s*(?:Query|Execute)\s*\(", code):
        handles.add(m.group(1))
    return handles


def is_load_time_fn(name: str) -> bool:
    return (
        name in LOAD_TIME_FUNCTIONS
        or name.endswith(("_OnAllPluginsLoaded", "_OnConfigsExecuted", "_Init"))
    )


def parse_sync_allowblock(fn: dict | None, arg_text: str) -> tuple[str, str | None]:
    """Return ('true'|'false'|'param', param_name_or_None) for AnneDB_ConnectSync* allowBlock."""
    args = split_top_level_args(arg_text)
    if len(args) < 5 or not args[4]:
        return "true", None
    raw_arg = args[4].strip()
    if raw_arg == "false":
        return "false", None
    if raw_arg == "true":
        return "true", None
    if fn:
        for p in fn["params"].split(","):
            pm = re.search(r"\bbool\s*:?\s*([A-Za-z_][A-Za-z0-9_]*)(?:\s*=\s*(true|false))?", p)
            if pm and pm.group(1) == raw_arg:
                return "param", raw_arg
    return "true", None


def helper_allowblock_default(fn: dict, param_name: str) -> str:
    for p in fn["params"].split(","):
        pm = re.search(rf"\b{re.escape(param_name)}\s*=\s*(true|false)", p)
        if pm:
            return pm.group(1)
    return "true"


def helper_param_index(fn: dict, param_name: str) -> int | None:
    for idx, p in enumerate(fn["params"].split(",")):
        if re.search(rf"\b{re.escape(param_name)}\b", p):
            return idx
    return None


def check_anne_db_hub(violations: list[str]) -> None:
    """Guard extend/anne_db.sp against missing MAX_LANES / ResolveLane bounds checks."""
    hub_path = SOURCE_ROOT / "extend" / "anne_db.sp"
    if not hub_path.is_file():
        return
    raw = hub_path.read_text(encoding="utf-8", errors="replace")
    clean, code = strip_and_mask(raw)
    if not re.search(r"#define\s+MAX_LANES\b", clean) or "g_Lanes[MAX_LANES]" not in code:
        violations.append("extend/anne_db.sp: missing MAX_LANES / g_Lanes[MAX_LANES] definition")
        return
    funcs = {fn["name"]: fn for fn in extract_functions(code)}
    for fn_name in ("OnKeepAlive", "OnLaneConnected"):
        fn = funcs.get(fn_name)
        if not fn:
            violations.append(f"extend/anne_db.sp: missing {fn_name}()")
            continue
        body = code[fn["body_start"] : fn["body_end"]]
        guard_m = re.search(
            r"\blane\s*<\s*0\s*\|\|\s*lane\s*>=\s*MAX_LANES\b|\b0\s*<=\s*lane\s*&&\s*lane\s*<\s*MAX_LANES\b",
            body,
        )
        access_m = re.search(r"\bg_Lanes\s*\[\s*lane\s*\]", body)
        if not guard_m or (access_m and guard_m.start() > access_m.start()):
            violations.append(
                f"extend/anne_db.sp: {fn_name}() missing MAX_LANES bounds guard before g_Lanes[lane]"
            )
    resolve_fn = funcs.get("ResolveLane")
    if not resolve_fn or not re.search(
        r"\blaneType\s*<\s*0\s*\|\|\s*laneType\s*>=\s*LANE_COUNT\b",
        code[resolve_fn["body_start"] : resolve_fn["body_end"]],
    ):
        violations.append("extend/anne_db.sp: ResolveLane() missing LANE_COUNT bounds guard")
    load_fn = funcs.get("LoadTargets")
    if not load_fn or not re.search(
        r"\bg_iTargetCount\s*>=\s*MAX_TARGETS\b",
        code[load_fn["body_start"] : load_fn["body_end"]],
    ):
        violations.append("extend/anne_db.sp: LoadTargets() missing MAX_TARGETS bounds guard")
    for fn_name in ("Native_Connect", "Native_TConnect", "QueueRequest", "Native_ConnectSync"):
        fn = funcs.get(fn_name)
        if not fn:
            violations.append(f"extend/anne_db.sp: missing {fn_name}()")
            continue
        body = code[fn["body_start"] : fn["body_end"]]
        if re.search(r"\bg_Lanes\s*\[\s*lane\s*\]", body):
            has_guard = bool(
                re.search(r"\bResolveLane\s*\(", body)
                or re.search(r"\blane\s*<\s*0\s*\|\|\s*lane\s*>=\s*MAX_LANES\b", body)
            )
            if not has_guard:
                violations.append(
                    f"extend/anne_db.sp: {fn_name}() accesses g_Lanes[lane] without ResolveLane/MAX_LANES guard"
                )


def main() -> int:
    violations: list[str] = []
    check_generalfixes(violations)
    check_keepalive_config(violations)
    check_anne_db_hub(violations)
    managed_sections, section_targets = check_databases_cfg(violations)

    src_resolved = SOURCE_ROOT.resolve()
    files = collect_active_files()
    raw_texts = {p: p.read_text(encoding="utf-8", errors="replace") for p in files}
    clean_texts: dict[Path, str] = {}
    code_texts: dict[Path, str] = {}
    for p, t in raw_texts.items():
        clean_texts[p], code_texts[p] = strip_and_mask(t)
    incs_map, included_sp = build_include_graph(files, clean_texts)
    mysql_files = resolve_mysql_files(files, clean_texts, incs_map, managed_sections)

    relevant_re = re.compile(
        r"\b(?:SQL_|Database|AnneDB_|SetCharset|OnPluginStart|OnMapStart|OnMapEnd|Create(?:Data)?Timer)\b"
    )
    funcs_by_file = {
        p: extract_functions(code_texts[p])
        if (p in mysql_files or relevant_re.search(code_texts[p]))
        else []
        for p in files
    }
    defs_by_file: dict[Path, dict[str, str]] = {}
    for p in files:
        defs = dict(DEFINE_STR_RE.findall(clean_texts[p]))
        defs.update(CONST_STR_RE.findall(clean_texts[p]))
        defs_by_file[p] = defs

    legacy_handle_counts: Counter[tuple[str, str, str]] = Counter()
    legacy_sync_counts: Counter[tuple[str, str]] = Counter()
    legacy_timer_counts: Counter[tuple[str, str]] = Counter()
    legacy_onstart_counts: Counter[tuple[str, str, str]] = Counter()
    legacy_map_close_counts: Counter[tuple[str, str, str]] = Counter()

    # Collect connect callback names per file for A34
    connect_callbacks_by_file: dict[Path, set[str]] = {}
    for p in files:
        cbs: set[str] = set()
        clean = clean_texts[p]
        for pat in (
            re.compile(r"\b(?:Database\s*\.\s*Connect|SQL_TConnect|AnneDB_T?Connect(?:Compat)?)\s*\("),
        ):
            for m in pat.finditer(clean):
                args = split_top_level_args(extract_paren_args(clean, m.end())[0])
                if args and re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", args[0]):
                    cbs.add(args[0])
        connect_callbacks_by_file[p] = cbs

    for path in files:
        rel = path.relative_to(src_resolved).as_posix()
        raw = raw_texts[path]
        clean = clean_texts[path]
        code = code_texts[path]
        funcs = funcs_by_file[path]
        is_mysql = path in mysql_files
        connect_cbs = connect_callbacks_by_file[path]
        db_handles = extract_db_handles(clean, code) if is_mysql else set()

        # 1. Forbid raw Database.Connect / SQL_TConnect / SQL_Connect / SQL_DefConnect / ...
        for m in RAW_CONNECT_RE.finditer(code):
            fn = find_enclosing_function(funcs, m.start())
            fn_name = fn["name"] if fn else ""
            if rel == "extend/l4d2_damage_show.sp" and fn_name == "Cmd_DmgDBProbe":
                fn_code = code[fn["body_start"] : fn["body_end"]]
                if not re.search(r"\b(?:CloseHandle\s*\(\s*tmp\s*\)|delete\s+tmp\b)", fn_code):
                    violations.append(
                        f"{rel}:{line_number(raw, m.start())}: one-shot Cmd_DmgDBProbe must close tmp handle"
                    )
                continue
            if rel == "include/localizer.inc" and m.group(0).startswith("SQL_DefConnect"):
                if localizer_is_sqlite_only(clean, m.start()):
                    continue
            ln = line_number(raw, m.start())
            violations.append(f"{rel}:{ln}: forbidden raw DB connect '{m.group(0).strip()}'")

        # 2. Direct AnneDB_* native calls must be guarded by AnneDB_NativeReady("<exact native>")
        for native in DIRECT_NATIVES:
            nat_re = re.compile(rf"\b{native}\s*\(")
            ready_re = re.compile(rf'\bAnneDB_NativeReady\s*\(\s*"{native}"\s*\)')
            for m in nat_re.finditer(code):
                fn = find_enclosing_function(funcs, m.start())
                ln = line_number(raw, m.start())
                if not fn:
                    violations.append(
                        f"{rel}:{ln}: direct {native}() call outside function without AnneDB_NativeReady(\"{native}\")"
                    )
                    continue
                fn_clean_prefix = clean[fn["body_start"] : m.start()]
                if not ready_re.search(fn_clean_prefix):
                    violations.append(
                        f"{rel}:{ln}: direct {native}() in {fn['name']} lacks AnneDB_NativeReady(\"{native}\")"
                    )

        # 3a. Direct AnneDB_Connect* / AnneDB_TConnect* inside OnPluginStart()
        for fn in funcs:
            if fn["name"] == "OnPluginStart":
                fn_code = code[fn["body_start"] : fn["body_end"]]
                for m in ANNE_ONSTART_CONNECT_RE.finditer(fn_code):
                    ln = line_number(raw, fn["body_start"] + m.start())
                    violations.append(
                        f"{rel}:{ln}: forbidden {m.group(0).strip()} inside OnPluginStart()"
                    )

        # 3b. Per-map close/delete of DB handles in OnMapStart/OnMapEnd (A37)
        if is_mysql and db_handles:
            for fn in funcs:
                if fn["name"] not in ("OnMapStart", "OnMapEnd"):
                    continue
                fn_code = code[fn["body_start"] : fn["body_end"]]
                for var in sorted(db_handles):
                    for cm in re.finditer(
                        rf"\b(?:CloseHandle\s*\(\s*{re.escape(var)}\s*\)|delete\s+{re.escape(var)}\b)",
                        fn_code,
                    ):
                        key = (rel, fn["name"], var)
                        if key in LEGACY_MAP_CLOSE_ALLOWLIST:
                            legacy_map_close_counts[key] += 1
                            if legacy_map_close_counts[key] <= LEGACY_MAP_CLOSE_ALLOWLIST[key]:
                                continue
                        ln = line_number(raw, fn["body_start"] + cm.start())
                        violations.append(
                            f"{rel}:{ln}: forbidden per-map close/delete of DB handle {var!r} in {fn['name']}()"
                        )

        # 4. In MySQL/anne_db files, forbid unlocked SQL_Query / SQL_FastQuery / SQL_Execute & unlocked handle status
        if is_mysql:
            for m in SYNC_QUERY_RE.finditer(code):
                fn = find_enclosing_function(funcs, m.start())
                fn_name = fn["name"] if fn else ""
                if rel == "extend/l4d2_damage_show.sp" and fn_name == "Cmd_DmgDBProbe":
                    continue
                args, _ = extract_paren_args(clean, m.end())
                arg0 = args.split(",", 1)[0].strip()
                if fn and is_offset_locked(
                    code[fn["body_start"] : fn["body_end"]],
                    m.start() - fn["body_start"],
                    arg0,
                ):
                    continue
                key = (rel, fn_name, m.group(1))
                if key in LEGACY_UNLOCKED_HANDLE_ALLOWLIST:
                    legacy_handle_counts[key] += 1
                    if legacy_handle_counts[key] <= LEGACY_UNLOCKED_HANDLE_ALLOWLIST[key]:
                        continue
                ln = line_number(raw, m.start())
                violations.append(
                    f"{rel}:{ln}: unlocked {m.group(1)}() in MySQL/anne_db file (use AnneDB_Locked*)"
                )

            for m in HANDLE_STATUS_RE.finditer(code):
                fn = find_enclosing_function(funcs, m.start())
                fn_name = fn["name"] if fn else ""
                if rel == "extend/l4d2_damage_show.sp" and fn_name == "Cmd_DmgDBProbe":
                    continue
                args, _ = extract_paren_args(clean, m.end())
                arg0 = args.split(",", 1)[0].strip()
                if fn:
                    fn_code = code[fn["body_start"] : fn["body_end"]]
                    fn_clean = clean[fn["body_start"] : fn["body_end"]]
                    rel_off = m.start() - fn["body_start"]
                    if is_offset_locked(fn_code, rel_off, arg0):
                        continue
                    if is_query_result_handle(fn, fn_code, arg0, connect_cbs):
                        continue
                    guard_re = re.compile(
                        rf"!\s*AnneDB_(?:SetCharsetIfOwned|IsShared)\s*\(\s*{re.escape(arg0)}\b"
                    )
                    if is_guarded_by_condition(fn_clean, rel_off, guard_re):
                        continue
                key = (rel, fn_name, m.group(1))
                if key in LEGACY_UNLOCKED_HANDLE_ALLOWLIST:
                    legacy_handle_counts[key] += 1
                    if legacy_handle_counts[key] <= LEGACY_UNLOCKED_HANDLE_ALLOWLIST[key]:
                        continue
                ln = line_number(raw, m.start())
                violations.append(
                    f"{rel}:{ln}: unlocked {m.group(1)}({arg0}) outside AnneDB_Locked* / lock"
                )

        # 5a. Forbid unguarded SetCharset / SQL_SetCharset on shared connections
        for m in SET_CHARSET_RE.finditer(code):
            if rel == "include/localizer.inc":
                continue
            fn = find_enclosing_function(funcs, m.start())
            fn_name = fn["name"] if fn else ""
            if rel == "extend/l4d2_damage_show.sp" and fn_name == "Cmd_DmgDBProbe":
                continue
            if fn:
                fn_clean = clean[fn["body_start"] : fn["body_end"]]
                rel_off = m.start() - fn["body_start"]
                if is_guarded_by_condition(
                    fn_clean, rel_off, re.compile(r"!\s*AnneDB_IsShared\s*\(")
                ):
                    continue
            ln = line_number(raw, m.start())
            violations.append(
                f"{rel}:{ln}: unguarded SetCharset/SQL_SetCharset (use AnneDB_SetCharsetIfOwned)"
            )

        # 5b & 5c. Inspect string literals accurately (skipping char literals like '"')
        for lit_start, lit_end, lit in iter_string_literals(clean):
            fn = find_enclosing_function(funcs, lit_start)
            fn_name = fn["name"] if fn else ""
            line_start = clean.rfind("\n", 0, lit_start) + 1
            line_end = clean.find("\n", lit_end)
            if line_end == -1:
                line_end = len(clean)
            stmt_line = clean[line_start:line_end]

            if is_mysql:
                if SET_NAMES_SQL_RE.search(lit):
                    if not (
                        fn
                        and is_guarded_by_condition(
                            clean[fn["body_start"] : fn["body_end"]],
                            lit_start - fn["body_start"],
                            re.compile(r"!\s*AnneDB_IsShared\s*\("),
                        )
                    ):
                        ln = line_number(raw, lit_start)
                        violations.append(
                            f"{rel}:{ln}: unguarded SET NAMES on MySQL connection"
                        )

                is_non_sql_output = bool(
                    re.search(
                        r"\b(?:WriteLine|WriteString|PrintTo\w+|Log\w*|Format\w*File)\s*\(",
                        stmt_line,
                    )
                )
                is_sql_call_line = bool(
                    re.search(
                        r"\b(?:SQL_FastQuery|SQL_Query|SQL_TQuery|AnneDB_Locked(?:Fast)?Query|SQL_AddQuery|Format\w*|SQL_FormatQuery|\.Query|\.AddQuery)\s*\(",
                        stmt_line,
                    )
                )
                if not is_non_sql_output and (
                    FORBIDDEN_SESSION_SQL_RE.search(lit)
                    or TX_STMT_SQL_RE.search(lit)
                    or (is_sql_call_line and TX_WORD_RE.search(lit) and "error" not in stmt_line.lower())
                ):
                    ln = line_number(raw, lit_start)
                    violations.append(
                        f"{rel}:{ln}: forbidden session/temp/transaction SQL {lit!r}"
                    )

            if KEEPALIVE_SQL_RE.match(lit):
                if rel == "extend/l4d2_damage_show.sp" and fn_name == "Cmd_DmgDBProbe":
                    continue
                if (
                    rel == "optional/AnneHappy/annehappy_dynamic_ai_difficulty.sp"
                    and fn_name == "Timer_ThresholdDbKeepAlive"
                    and re.search(
                        r"if\s*\(\s*!\s*AnneDB_IsShared\s*\(\s*g_hThresholdDb\s*\)\s*\)\s*StartThresholdDbKeepAlive\s*\(\s*\)",
                        clean,
                    )
                ):
                    continue
                ln = line_number(raw, lit_start)
                violations.append(
                    f"{rel}:{ln}: forbidden private keepalive 'SELECT 1' (anne_db handles keepalive)"
                )

    all_defined_fn_names = {
        fn["name"] for fn_list in funcs_by_file.values() for fn in fn_list
    }

    # Precompute per-file timer callbacks, calls, and sync helpers once (O(files), not O(units * files))
    timer_callbacks_by_file: dict[Path, set[str]] = {}
    calls_by_file: dict[Path, dict[str, list[tuple[str, str, int, Path]]]] = {}
    sync_helpers_by_file: dict[Path, dict[str, tuple[str, str | None, Path, int]]] = {}

    for ufile in files:
        if not funcs_by_file[ufile]:
            timer_callbacks_by_file[ufile] = set()
            calls_by_file[ufile] = {}
            sync_helpers_by_file[ufile] = {}
            continue
        uclean = clean_texts[ufile]
        ucode = code_texts[ufile]
        t_cbs: set[str] = set()
        for fn in funcs_by_file[ufile]:
            if re.match(r"^(?:Timer|timer)_", fn["name"]) or (
                "Action" in ucode[max(0, fn["body_start"] - 120) : fn["body_start"]]
                and re.search(r"\bHandle\s*:?\s*timer\b", fn["params"])
            ):
                t_cbs.add(fn["name"])
        for tm in CREATE_TIMER_RE.finditer(ucode):
            args = split_top_level_args(extract_paren_args(uclean, tm.end())[0])
            if len(args) >= 2 and re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", args[1]):
                t_cbs.add(args[1])
        timer_callbacks_by_file[ufile] = t_cbs

        fcalls: dict[str, list[tuple[str, str, int, Path]]] = {}
        sh: dict[str, tuple[str, str | None, Path, int]] = {}
        for fn in funcs_by_file[ufile]:
            fn_code = ucode[fn["body_start"] : fn["body_end"]]
            calls: list[tuple[str, str, int, Path]] = []
            for cm in CALL_IDENT_RE.finditer(fn_code):
                callee = cm.group(1)
                if not (callee in all_defined_fn_names or callee.startswith("AnneDB_")):
                    continue
                abs_off = fn["body_start"] + cm.start()
                arg_txt = extract_paren_args(uclean, fn["body_start"] + cm.end())[0]
                calls.append((callee, arg_txt, abs_off, ufile))
            fcalls[fn["name"]] = calls
            for sm in ANNE_SYNC_CONNECT_RE.finditer(fn_code):
                abs_off = fn["body_start"] + sm.start()
                arg_txt = extract_paren_args(uclean, fn["body_start"] + sm.end())[0]
                mode, param = parse_sync_allowblock(fn, arg_txt)
                sh[fn["name"]] = (mode, param, ufile, abs_off)
        calls_by_file[ufile] = fcalls
        sync_helpers_by_file[ufile] = sh

    # Compilation-unit checks: A31 duplicate DB targets, A33 transitive OnPluginStart, A35 timer/gameplay sync connect
    for sp in files:
        if sp.suffix != ".sp" or sp in included_sp:
            continue
        sp_rel = sp.relative_to(src_resolved).as_posix()

        visited: set[Path] = set()
        stack = [sp]
        unit_files: list[Path] = []
        while stack:
            cur = stack.pop()
            if cur in visited or cur not in clean_texts:
                continue
            visited.add(cur)
            unit_files.append(cur)
            stack.extend(incs_map.get(cur, ()))

        unit_funcs: dict[str, tuple[Path, dict]] = {}
        unit_defs: dict[str, str] = {}
        timer_callbacks: set[str] = set()
        unit_calls: dict[str, list[tuple[str, str, int, Path]]] = {}
        sync_helpers: dict[str, tuple[str, str | None, Path, int]] = {}

        for ufile in unit_files:
            unit_defs.update(defs_by_file[ufile])
            timer_callbacks |= timer_callbacks_by_file[ufile]
            sync_helpers.update(sync_helpers_by_file[ufile])
            for fn in funcs_by_file[ufile]:
                unit_funcs[fn["name"]] = (ufile, fn)
            for fn_name, clist in calls_by_file[ufile].items():
                unit_calls[fn_name] = clist

        # A33: Transitive OnPluginStart() -> AnneDB_Connect* / AnneDB_TConnect*
        if "OnPluginStart" in unit_funcs:
            q: list[tuple[str, str]] = [("OnPluginStart", "OnPluginStart")]
            seen_ops = {"OnPluginStart"}
            while q:
                cur_fn, path_str = q.pop(0)
                for callee, _, abs_off, ufile in unit_calls.get(cur_fn, ()):
                    if callee.startswith(("AnneDB_Connect", "AnneDB_TConnect")):
                        if cur_fn != "OnPluginStart":
                            u_rel = ufile.relative_to(src_resolved).as_posix()
                            suffix_edge = "->".join(path_str.split("->")[-2:])
                            key = (u_rel, suffix_edge, callee)
                            if key in LEGACY_ONSTART_TRANSITIVE_ALLOWLIST:
                                legacy_onstart_counts[key] += 1
                                if legacy_onstart_counts[key] <= LEGACY_ONSTART_TRANSITIVE_ALLOWLIST[key]:
                                    continue
                            ln = line_number(raw_texts[ufile], abs_off)
                            violations.append(
                                f"{sp_rel}: OnPluginStart() transitively calls {callee}() via {path_str} ({u_rel}:{ln})"
                            )
                    elif callee in unit_funcs and callee not in seen_ops:
                        seen_ops.add(callee)
                        q.append((callee, f"{path_str}->{callee}"))

        # Check every caller of sync_helpers & direct calls inside unit
        for caller_name, calls in unit_calls.items():
            for callee, arg_txt, abs_off, ufile in calls:
                u_rel = ufile.relative_to(src_resolved).as_posix()
                ln = line_number(raw_texts[ufile], abs_off)

                # Direct AnneDB_ConnectSync* call from caller_name
                if callee in ("AnneDB_ConnectSync", "AnneDB_ConnectSyncCompat"):
                    _, fn = unit_funcs[caller_name]
                    mode, _ = parse_sync_allowblock(fn, arg_txt)
                    is_direct_in_non_helper = mode != "param"
                    if not is_direct_in_non_helper:
                        continue
                    if caller_name in timer_callbacks:
                        key = (u_rel, caller_name)
                        if key in LEGACY_TIMER_SYNC_ALLOWLIST:
                            legacy_timer_counts[key] += 1
                            if legacy_timer_counts[key] <= LEGACY_TIMER_SYNC_ALLOWLIST[key]:
                                continue
                        violations.append(
                            f"{u_rel}:{ln}: synchronous {callee}() called in timer {caller_name}()"
                        )
                    elif mode == "true" and not is_load_time_fn(caller_name):
                        key = (u_rel, caller_name)
                        if key in LEGACY_SYNC_BLOCKING_ALLOWLIST:
                            legacy_sync_counts[key] += 1
                            if legacy_sync_counts[key] <= LEGACY_SYNC_BLOCKING_ALLOWLIST[key]:
                                continue
                        violations.append(
                            f"{u_rel}:{ln}: {callee}() with allowBlock=true outside load-time in {caller_name}()"
                        )
                    continue

                # Call to a 1-hop sync helper
                if callee in sync_helpers:
                    h_mode, h_param, h_file, _ = sync_helpers[callee]
                    _, h_fn = unit_funcs[callee]
                    if caller_name in timer_callbacks:
                        key = (u_rel, caller_name)
                        if key in LEGACY_TIMER_SYNC_ALLOWLIST:
                            legacy_timer_counts[key] += 1
                            if legacy_timer_counts[key] <= LEGACY_TIMER_SYNC_ALLOWLIST[key]:
                                continue
                        violations.append(
                            f"{u_rel}:{ln}: timer {caller_name}() calls sync-connect helper {callee}()"
                        )
                        continue

                    effective_block = h_mode
                    if h_mode == "param" and h_param is not None:
                        pidx = helper_param_index(h_fn, h_param)
                        cargs = split_top_level_args(arg_txt)
                        if pidx is not None and pidx < len(cargs) and cargs[pidx]:
                            val = cargs[pidx].strip()
                            effective_block = "false" if val == "false" else "true"
                        else:
                            effective_block = helper_allowblock_default(h_fn, h_param)

                    if effective_block == "true" and not is_load_time_fn(caller_name):
                        # Check if caller itself is a forwarding helper? Only allow load-time roots
                        key = (u_rel, caller_name)
                        if key in LEGACY_SYNC_BLOCKING_ALLOWLIST:
                            legacy_sync_counts[key] += 1
                            if legacy_sync_counts[key] <= LEGACY_SYNC_BLOCKING_ALLOWLIST[key]:
                                continue
                        violations.append(
                            f"{u_rel}:{ln}: blocking sync connect helper {callee}() called outside load-time from {caller_name}()"
                        )

        # A31: Check duplicate connections to the same DB section/physical target in one compilation unit
        if sp in mysql_files or any(uf in mysql_files for uf in unit_files):
            # Map (target_key, sink_id) per unit:
            # sink_id = assigned variable (for Sync) OR callback name (for Async)
            targets_to_sinks: dict[str, set[str]] = {}
            for ufile in unit_files:
                uclean = clean_texts[ufile]
                ucode = code_texts[ufile]
                for cm in re.finditer(
                    r"\b(?:AnneDB_ConnectSync(?:Compat)?|AnneDB_T?Connect(?:Compat)?)\s*\(",
                    ucode,
                ):
                    fn = find_enclosing_function(funcs_by_file[ufile], cm.start())
                    if fn and ufile.relative_to(src_resolved).as_posix() == "extend/l4d2_damage_show.sp" and fn["name"] == "Cmd_DmgDBProbe":
                        continue
                    call_name = cm.group(0).rstrip(" \t\r\n(")
                    args = split_top_level_args(extract_paren_args(uclean, cm.end())[0])
                    if call_name.startswith("AnneDB_ConnectSync"):
                        conf_expr = args[0] if args else ""
                        line_start = ucode.rfind("\n", 0, cm.start()) + 1
                        assign_m = re.search(
                            r"([A-Za-z_][A-Za-z0-9_]*)\s*=\s*$",
                            ucode[line_start : cm.start()],
                        )
                        raw_sink = f"var:{assign_m.group(1)}" if assign_m else f"anon@{ufile.name}"
                    else:
                        conf_expr = args[1] if len(args) >= 2 else ""
                        raw_sink = f"cb:{args[0]}" if args else f"anon@{ufile.name}"

                    conf_name = None
                    if conf_expr.startswith('"') and conf_expr.endswith('"'):
                        conf_name = conf_expr[1:-1]
                    elif conf_expr in unit_defs:
                        conf_name = unit_defs[conf_expr]
                    if not conf_name:
                        continue
                    sink = f"{conf_name}:{raw_sink}"
                    target = section_targets.get(conf_name)
                    target_key = f"mysql:{target}" if target else f"conf:{conf_name}"
                    targets_to_sinks.setdefault(target_key, set()).add(sink)

            for tkey, sinks in targets_to_sinks.items():
                if len(sinks) > 1:
                    violations.append(
                        f"{sp_rel}: opens duplicate connections ({sorted(sinks)}) to same DB target {tkey}"
                    )

    if violations:
        print("AnneDB policy violations:", file=sys.stderr)
        for v in violations:
            print(f"  {v}", file=sys.stderr)
        return 1

    print(
        f"AnneDB policy passed ({len(files)} active files scanned, "
        f"{len(mysql_files)} MySQL/anne_db files verified)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
