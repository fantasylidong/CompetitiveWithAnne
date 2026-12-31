#!/usr/bin/env python3
"""Rebuild checked-in Anne AI sources from pinned Git commits and parameters.

No server is contacted. Compile the emitted sources with spcomp-docker.sh.
The manifest records the original blobs and every frozen private parameter.
"""
from __future__ import annotations

import argparse
import json
import posixpath
import re
import subprocess
import tempfile
from pathlib import Path

from freeze_anne_ai import (FreezeError, arg_text, call_end,
                            freeze_source_with_report, lex, quote)

ROOT = Path(__file__).resolve().parents[1]
SCRIPTING = 'addons/sourcemod/scripting/'
DEST = ROOT / SCRIPTING / 'archive/AnneHappy/ai_versions'
PLUGIN_ROOT = 'optional/AnneHappy/ai_versions'
SPEC = Path(__file__).with_name('anne_ai_profiles.json')
PINNED_INCLUDES = {'treeutil', 'logger2', 'vector_show', 'infected_control', 'anne_nextbot'}
INCLUDE = re.compile(r'^\s*#include\s*([<"])([^>"\n]+)[>"]', re.M)


def git(commit: str, path: str) -> str:
    return subprocess.check_output(['git', 'show', commit + ':' + path], cwd=ROOT).decode('utf-8-sig')


def patched_sources(commit: str, patch: str | None) -> dict[str, str]:
    """Apply a reviewed bug-fix patch on top of the pinned commit, in a scratch tree."""
    if not patch:
        return {}
    text = (ROOT / patch).read_text(encoding='utf-8')
    paths = re.findall(r'^\+\+\+ b/(.+)$', text, re.M)
    with tempfile.TemporaryDirectory(prefix='anne-ai-patch-') as tmp:
        for path in paths:
            target = Path(tmp) / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(git(commit, path), encoding='utf-8')
        subprocess.run(['git', 'apply', str(ROOT / patch)], cwd=tmp, check=True)
        return {path: (Path(tmp) / path).read_text(encoding='utf-8') for path in paths}


def difficulty_levels(path: str) -> dict[int, dict[str, str]]:
    text = re.sub(r'//.*', '', (ROOT / path).read_text(encoding='utf-8'))
    return {int(m[1]): dict(re.findall(r'"([^"]+)"\s+"([^"]*)"', m[2]))
            for m in re.finditer(r'"level(\d)"\s*\{(.*?)\}', text, re.S)}


CHARGER_ALIAS_TARGETS = ('ai_charger3_bhop', 'ai_charger3_bhop_impulse', 'ai_charger3_bhop_direct_dist', 'ai_charger3_target_watch_maxdeg')


def live_parameters(data: dict) -> frozenset[str]:
    """Lower-case names that must stay real ConVars: difficulty levels, Tank votes and per-mode values."""
    names = {n.lower() for n in data.get('vote_parameters', {})}
    names.update(n.lower() for values in data.get('mode_parameters', {}).values() for n in values)
    if data.get('difficulty_config'):
        for level in difficulty_levels(data['difficulty_config']).values():
            names.update(n.lower() for n in level)
        names.update(CHARGER_ALIAS_TARGETS)
    return frozenset(names)


def applied_settings(data: dict) -> dict[str, str]:
    """Values the settings plugin re-applies after every config run.

    Parameters owned by the difficulty levels are left out: the settings plugin runs one
    frame later than the difficulty plugin and would overwrite the selected level.
    """
    settings = {**data['engine_parameters'], **data.get('environment', {})}
    if data.get('target_rules'):
        settings['l4d_target_override_config'] = data['target_rules'].removeprefix('addons/sourcemod/')
    # 模式专属参数的基准值（普通药役）；其它模式由 settings.smx 按 Confogl 模式名改写。
    votes = {n.lower() for n in data.get('vote_parameters', {})}
    for values in data.get('mode_parameters', {}).values():
        for name in values:
            if name.lower() not in votes:
                settings[name] = data['parameters'][name]
    if data.get('difficulty_config'):
        owned = live_parameters(data)
        settings = {k: v for k, v in settings.items() if k.lower() not in owned}
        settings['ah_ai_dynamic_config'] = data['difficulty_config'].removeprefix('addons/sourcemod/')
    return settings


TARGET_RULES = 'addons/sourcemod/data/l4d_target_override.cfg'


def target_rules(commit: str) -> str:
    """该版本当时的选靶规则；现版插件默认不管 Tank，旧版 Tank AI 要靠这份规则选人。"""
    text = git(commit, TARGET_RULES).replace('\r\n', '\n')
    text, count = re.subn(r'("tank"\s*\{\n)', r'\1\t\t"override"\t"1"\n', text)
    if count != 1:
        raise FreezeError('Missing tank section in ' + TARGET_RULES)
    return '// 由 scripts/build_anne_ai_archive.py 从 ' + commit + ' 导出，不要手改。\n' + text


DIFFICULTY_PLUGIN = 'optional/AnneHappy/annehappy_dynamic_ai_difficulty.smx'


def version_entry_cfg(name: str) -> str:
    return (
        '// 由 scripts/build_anne_ai_archive.py 生成，请改 scripts/anne_ai_profiles.json。\n'
        f'anne_unload_ai vote/Anne/apply/{name}\n'
    )


def version_apply_cfg(profile: str, data: dict, entry: dict) -> str:
    lines = ['// 由 scripts/build_anne_ai_archive.py 生成，请改 scripts/anne_ai_profiles.json。']
    lines += ['sm plugins load ' + x for x in entry.get('before_spawn', [])]
    lines += ['sm plugins load ' + entry['spawn'], 'sm_cvar AnnePluginVersion ' + entry['label']]
    lines += ['// 历史 AI 预设；源码和参数出处见 ai_versions/manifest.json']
    lines += ['sm plugins load ' + x for x in data['load_order']]
    if data.get('environment_plugins'):
        lines += ['// 该版本自带、现版已移除的插件'] + ['sm plugins load ' + x for x in data['environment_plugins']]
    if data.get('difficulty_config'):
        lines += ['// 动态难度：档位表由 settings.smx 指向该版本自己的配置', 'sm plugins load ' + DIFFICULTY_PLUGIN]
    return '\n'.join(lines + ['sm plugins load_lock', 'sm_restartmap']) + '\n'


def unload_cfg(spec: dict) -> str:
    profiles = spec['profiles']
    seen, lines = set(), ['// 由 scripts/build_anne_ai_archive.py 生成，请改 scripts/anne_ai_profiles.json。', 'sm plugins load_unlock']

    def add(path):
        if path not in seen:
            seen.add(path)
            lines.append('sm plugins unload ' + path)

    # 动态难度最先卸载：先撤销档位写入，再停 AI，最后恢复引擎参数。
    for path in spec['unload_active']:
        add(path)
    for data in profiles.values():
        for entry in data['switch'].values():
            add(entry['spawn'])
        for path in data.get('environment_plugins', []) + data['compatibility_plugins']:
            add(path)
    lines += ['', '// 历史 AI：先停用行为插件，最后恢复加载前的引擎参数。']
    for data in profiles.values():
        for path in data['load_order'][1:]:
            add(path)
    for data in profiles.values():
        add(data['load_order'][0])
    return '\n'.join(lines) + '\n'


def ensure_reachable(commit: str) -> None:
    if subprocess.run(['git', 'merge-base', '--is-ancestor', commit, 'HEAD'], cwd=ROOT).returncode != 0:
        raise FreezeError(f'Pinned commit {commit} is not an ancestor of HEAD')


def function_span(source: str, name: str) -> tuple[int, int]:
    tokens = lex(source)
    for i, token in enumerate(tokens):
        if token.text != name or tokens[i + 1].text != '(':
            continue
        end, _ = call_end(tokens, i + 1)
        if tokens[end + 1].text != '{':
            continue
        depth = 1
        j = end + 2
        while depth:
            depth += (tokens[j].text == '{') - (tokens[j].text == '}')
            j += 1
        start = source.rfind('\n', 0, token.start) + 1
        return start, tokens[j - 1].end
    raise FreezeError('Missing function ' + name)


def replace_function(source: str, name: str, replacement: str) -> str:
    a, b = function_span(source, name)
    return source[:a] + replacement + source[b:]


def prepare(source: str, path: str, values: dict[str, str], live: frozenset[str] = frozenset()) -> str:
    """Explicit compatibility adaptations and the recorded Smoker crash fix."""
    if path.endswith('/ai_charger_new.sp'):
        source = source.replace('float UpdatePosition(', 'float[] UpdatePosition(')
        source = source.replace('CreateTimer(g_iChargerCoolTime,', 'CreateTimer(float(g_iChargerCoolTime),')
    if path.endswith('/ai_smoker_new.sp') and 'GetRandomMobileSurvivor()' in source and 'int GetRandomMobileSurvivor()' not in source:
        # The 2023-01 snapshot omitted this helper, retained unchanged in the
        # preceding recovered Smoker source. Restore only that missing function.
        previous = git('7792ac49ef57012e1f6e039bfbf337c914050ce7', SCRIPTING + 'AnneHappy/ai_smoker_new.sp')
        a, b = function_span(previous, 'GetRandomMobileSurvivor')
        source += '\n// Compatibility: missing helper from 7792ac49 ai_smoker_new.sp.\n' + previous[a:b] + '\n'
    if path.endswith('/ai_smoker3.sp') and 'g_cvImmPull = CreateConVar' in source:
        # 1a1670470a915d27d43dd83ffe389ce7791c42f3 removed this crash path.
        # Policy fixes imm_pull to 0; also omit the unconditional raw-address
        # constructor preparation, so even plugin load never touches that path.
        if values.get('ai_smoker3_imm_pull') != '0':
            raise FreezeError('Archived Smoker requires the recorded imm_pull crash fix')
        a = source.index('\tOS_Type osType = GetOSType();')
        b = source.index('\n\tdelete hGamedata;', a)
        source = source[:a] + '\t// Crash compatibility: imm_pull disabled; no raw constructor SDKCall preparation.\n' + source[b:]
    if path.endswith('/ai_charger3/ai_charger3.sp'):
        source = replace_function(source, 'getOrCreateLegacyConVar', '')
        tokens = lex(source)
        edits = []
        for i, token in enumerate(tokens):
            if token.text != 'getOrCreateLegacyConVar':
                continue
            end, args = call_end(tokens, i + 1)
            raw = [arg_text(source, tokens, a) for a in args]
            raw.insert(3, 'CVAR_FLAGS')
            edits.append((token.start, tokens[end].end, 'CreateConVar(' + ', '.join(raw) + ')'))
        for a, b, replacement in reversed(edits):
            source = source[:a] + replacement + source[b:]
        # Alias writes are resolved in the parameter manifest. Keep the original
        # string parsing, including defaults/clamps, for the extra-target range.
        # Live-difficulty profiles keep the alias writes: the levels drive the old names.
        if not live:
            a, b = function_span(source, 'syncLegacyChargerConfig')
            body = source[a:b]
            body = body[body.index('\tg_fLegacyExtraTargetMin ='):]
            source = source[:a] + 'void syncLegacyChargerConfig()\n{\n' + body + source[b:]
        source = source.replace('State_OnModuleStart(g_cvPluginName)', 'State_OnModuleStart()')
        source = source.replace('Stock_OnModuleStart(g_cvPluginName)', 'Stock_OnModuleStart()')
    if '/ai_charger3/' in path and path.endswith(('/state.inc', '/stocks.inc')):
        module = 'State' if path.endswith('/state.inc') else 'Stock'
        lower = module.lower()
        extra = '\n    registerStates();' if module == 'State' else ''
        source = replace_function(source, module + '_OnModuleStart', f'''stock void {module}_OnModuleStart() {{
    g_cv{module}LogLevel = CreateConVar("_ai_charger3_{lower}_log_level", "1", "", CVAR_FLAGS);
    {lower}Log = new Logger({module.upper()}_LOG_PREFIX, g_cv{module}LogLevel.IntValue);{extra}
}}''')
    if path.endswith('/ai_hunter_2.sp') and 'g_hNoSightPounceRangeLegacy' in source:
        # The new name has a nonempty fixed value, so the old-name fallback is
        # unreachable. Do not import the misspelled current cfg value into it.
        if not values.get('ai_hunter_no_sight_pounce_range', '300.0,250.0'):
            raise FreezeError('Empty Hunter range needs a reviewed legacy fallback')
        source = re.sub(r'^.*g_hNoSightPounceRangeLegacy.*\n', '', source, flags=re.M)
    if path.endswith('/ai_tank_new.sp'):
        source = source.replace('float UpdatePosition(', 'float[] UpdatePosition(')
        # Only two disabled DEBUG_* branches reference this missing debug file.
        assert '#define DEBUG_DOWNLINE 0' in source and '#define DEBUG_EYELINE 0' in source
        source = source.replace('#include "vector/vector_show.sp"', '// Debug drawing omitted: both DEBUG_* switches are 0.')
        source = source.replace('public void OnPluginStart()\n{', 'public void OnPluginStart()\n{\n\tLoadTranslations("ai_tank_new.phrases");')
        source = source.replace('CPrintToChat(curTarget, "{R}<Tank>：{G}喜欢绕树是吧？");', 'CPrintToChat(curTarget, "%t", "AITankNew_TankLikesWalkAroundTrees");')
    return source


def snapshot(commit: str, entry: str, values: dict[str, str], patched: dict[str, str], live: frozenset[str]):
    files = {}
    blobs = {}

    def visit(path):
        if path in files:
            return
        original = patched.get(path) or git(commit, path)
        # Use git's blob identity (also preserves BOM and original line endings).
        blobs[path] = subprocess.check_output(['git', 'rev-parse', commit + ':' + path], cwd=ROOT, text=True).strip()
        files[path] = ''  # break cyclic guarded includes
        source = prepare(original, path, values, live)

        def include(match):
            delim, name = match.group(1), match.group(2)
            if name in PINNED_INCLUDES:
                target = SCRIPTING + 'include/' + name + '.inc'
            elif delim == '"' or name.startswith('.') or '/' in name and not name.startswith('sourcemod'):
                target = posixpath.normpath(posixpath.join(posixpath.dirname(path), name))
                if not target.endswith(('.sp', '.inc')):
                    target += '.inc'
            else:
                return match.group(0)
            visit(target)
            # Mirror source-relative paths inside the profile; APIs still use
            # the current SourceMod SDK, algorithmic helper includes are pinned.
            relative = posixpath.relpath(target, posixpath.dirname(path))
            return '\n#include "' + relative + '"'

        files[path] = INCLUDE.sub(include, source)

    visit(entry)
    # Freeze the translation unit together so globals used in Charger modules
    # are replaced as well. Split back into the original guarded include files.
    paths = sorted(files)
    marker = '// ANNE_ARCHIVE_SOURCE_BOUNDARY '
    bundle = ''.join(marker + p + '\n' + files[p] + '\n' for p in paths)
    transformed, report = freeze_source_with_report(bundle, values, live)
    result = {}
    for part in transformed.split(marker)[1:]:
        path, contents = part.split('\n', 1)
        result[path] = contents
    if set(result) != set(files):
        raise FreezeError('Source boundary mismatch')
    return result, report, blobs


def settings_source(profile: str, settings: dict, capture: list[str], sync_max_zombies: bool = False,
                    once: dict | None = None, modes: dict | None = None) -> str:
    if modes and sync_max_zombies:
        raise FreezeError('mode_parameters are not supported together with sync_max_player_zombies')
    names = sorted(set(settings) | set(capture))
    rows = ',\n'.join('    {' + quote(n) + ', ' + quote(settings.get(n, '')) + '}' for n in names)
    once = once or {}
    once_rows = ',\n'.join('    {' + quote(n) + ', ' + quote(once[n]) + '}' for n in sorted(once))
    # 投票可改的参数只在切入时复位一次，之后不再覆盖投票结果；
    # 兼容晚于 settings.smx 加载的插件（如 ai_tank_2.smx）在后续帧补绑并记录初始值。
    once_decl = f'''
static const char g_VoteDefaults[][][64] = {{
{once_rows}
}};
ConVar g_VoteHandles[sizeof(g_VoteDefaults)];
char g_VotePrevious[sizeof(g_VoteDefaults)][128];
bool g_VoteApplied[sizeof(g_VoteDefaults)];''' if once else ''
    once_apply = '''
    for (int i = 0; i < sizeof(g_VoteDefaults); i++)
    {
        if (g_VoteApplied[i])
            continue;
        if (g_VoteHandles[i] == null)
        {
            g_VoteHandles[i] = FindConVar(g_VoteDefaults[i][0]);
            if (g_VoteHandles[i] == null)
                continue;
            g_VoteHandles[i].GetString(g_VotePrevious[i], sizeof(g_VotePrevious[]));
        }
        g_VoteHandles[i].SetString(g_VoteDefaults[i][1]);
        g_VoteApplied[i] = true;
    }''' if once else ''
    once_restore = '''
    for (int i = 0; i < sizeof(g_VoteDefaults); i++)
        if (g_VoteHandles[i] != null)
            g_VoteHandles[i].SetString(g_VotePrevious[i]);''' if once else ''
    # 单人、全牛等模式当时有自己的 AI 参数：按 Confogl 模式名覆盖普通药役的基准值。
    mode_rows = ',\n'.join('    {' + quote(m) + ', ' + quote(n) + ', ' + quote(v) + '}'
                           for m in sorted(modes or {}) for n, v in sorted(modes[m].items()))
    mode_include = '\n#undef REQUIRE_PLUGIN\n#include <confogl>' if modes else ''
    mode_decl = f'''
static const char g_ModeValues[][][64] = {{
{mode_rows}
}};''' if modes else ''
    mode_func = '''
void GetModeValue(const char[] name, const char[] base, char[] value, int maxlen)
{
    strcopy(value, maxlen, base);
    char mode[64];
    if (GetFeatureStatus(FeatureType_Native, "LGO_GetConfigName") == FeatureStatus_Available)
        LGO_GetConfigName(mode, sizeof(mode));
    for (int i = 0; i < sizeof(g_ModeValues); i++)
        if (StrEqual(g_ModeValues[i][0], mode, false) && StrEqual(g_ModeValues[i][1], name, false))
            strcopy(value, maxlen, g_ModeValues[i][2]);
}
''' if modes else ''
    apply_value = '''
        {
            char value[64];
            GetModeValue(g_Settings[i][0], g_Settings[i][1], value, sizeof(value));
            g_Handles[i].SetString(value);
        }''' if modes else '''
            g_Handles[i].SetString(g_Settings[i][1]);'''
    if modes:
        once_apply = once_apply.replace(
            '        g_VoteHandles[i].SetString(g_VoteDefaults[i][1]);',
            '        char vote[64];\n        GetModeValue(g_VoteDefaults[i][0], g_VoteDefaults[i][1], vote, sizeof(vote));\n'
            '        g_VoteHandles[i].SetString(vote);')
    if not sync_max_zombies:
        return f'''// Generated by scripts/build_anne_ai_archive.py. Historical engine settings.
#include <sourcemod>{mode_include}
#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {{
    name = "Anne {profile} AI engine settings", author = "Anne", version = "1.2",
    description = "Apply historical engine values after Confogl and restore on unload"
}};

static const char g_Settings[][][64] = {{
{rows}
}};
ConVar g_Handles[sizeof(g_Settings)];
char g_Previous[sizeof(g_Settings)][128];{once_decl}{mode_decl}
bool g_bRestored = false;
bool g_bMatchUnloading = false;

public void OnPluginStart()
{{
    // This plugin loads BEFORE the AI and unloads AFTER it.
    ApplySettings();
    RequestFrame(ApplyAfterConfigs);
}}

public void OnConfigsExecuted()
{{
    // Confogl replays the current mode's values in this forward as well.
    if (!g_bMatchUnloading)
        RequestFrame(ApplyAfterConfigs);
}}

public void ApplyAfterConfigs(any data)
{{
    if (!g_bMatchUnloading)
        ApplySettings();
}}
{mode_func}
void ApplySettings()
{{
    if (g_bMatchUnloading)
        return;
    for (int i = 0; i < sizeof(g_Settings); i++)
    {{
        if (g_Handles[i] == null)
        {{
            g_Handles[i] = FindConVar(g_Settings[i][0]);
            if (g_Handles[i] != null)
                g_Handles[i].GetString(g_Previous[i], sizeof(g_Previous[]));
        }}
        if (g_Handles[i] != null && g_Settings[i][1][0] != '\\0'){apply_value}
    }}{once_apply}
}}

void RestoreSettings()
{{
    if (g_bRestored)
        return;
    g_bRestored = true;
    for (int i = 0; i < sizeof(g_Settings); i++)
        if (g_Handles[i] != null)
            g_Handles[i].SetString(g_Previous[i]);{once_restore}
}}

public void LGO_OnMatchModeUnloaded()
{{
    // Restore before confogl_resetcvars runs so OnPluginEnd never overwrites
    // Confogl's pre-match engine values with cached Anne values.
    g_bMatchUnloading = true;
    RestoreSettings();
}}

public void OnPluginEnd()
{{
    g_bMatchUnloading = true;
    RestoreSettings();
}}
'''
    return f'''// Generated by scripts/build_anne_ai_archive.py. Historical engine settings.
#include <sourcemod>
#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {{
    name = "Anne {profile} AI engine settings", author = "Anne", version = "1.2",
    description = "Apply historical engine values after Confogl and restore on unload"
}};

static const char g_Settings[][][64] = {{
{rows}
}};
ConVar g_Handles[sizeof(g_Settings)];
char g_Previous[sizeof(g_Settings)][128];{once_decl}
ConVar g_hMaxPlayerZombies = null;
ConVar g_hSiLimit = null;
bool g_bSavedMaxZombies = false;
int g_iOrigMaxZombies = 4;
bool g_bOrigMaxZombiesHasUpper = false;
float g_fOrigMaxZombiesUpper = 4.0;
bool g_bRestored = false;
bool g_bMatchUnloading = false;

public void OnPluginStart()
{{
    // This plugin loads BEFORE the AI and unloads AFTER it.
    g_hMaxPlayerZombies = FindConVar("z_max_player_zombies");
    if (g_hMaxPlayerZombies != null)
    {{
        g_iOrigMaxZombies = g_hMaxPlayerZombies.IntValue;
        g_bOrigMaxZombiesHasUpper = g_hMaxPlayerZombies.GetBounds(ConVarBound_Upper, g_fOrigMaxZombiesUpper);
        g_bSavedMaxZombies = true;
    }}
    HookSiLimitConVar();
    ApplySettings();
    SyncMaxPlayerZombies();
    RequestFrame(ApplyAfterConfigs);
}}

void HookSiLimitConVar()
{{
    if (g_hSiLimit != null)
        return;
    g_hSiLimit = FindConVar("l4d_infected_limit");
    if (g_hSiLimit != null)
        g_hSiLimit.AddChangeHook(OnSiLimitChanged);
}}

public void OnSiLimitChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{{
    if (!g_bMatchUnloading)
        SyncMaxPlayerZombies();
}}

void SyncMaxPlayerZombies()
{{
    if (g_bMatchUnloading)
        return;
    HookSiLimitConVar();
    if (g_hMaxPlayerZombies == null || g_hSiLimit == null)
        return;

    int limit = g_hSiLimit.IntValue;
    if (limit < 1)
        return;
    if (limit > 31)
        limit = 31;

    SetConVarBounds(g_hMaxPlayerZombies, ConVarBound_Upper, true, float(limit));
    g_hMaxPlayerZombies.IntValue = limit;
}}

public void OnConfigsExecuted()
{{
    // Confogl replays the current mode's values in this forward as well.
    if (!g_bMatchUnloading)
        RequestFrame(ApplyAfterConfigs);
}}

public void ApplyAfterConfigs(any data)
{{
    if (g_bMatchUnloading)
        return;
    ApplySettings();
    SyncMaxPlayerZombies();
}}

void ApplySettings()
{{
    if (g_bMatchUnloading)
        return;
    for (int i = 0; i < sizeof(g_Settings); i++)
    {{
        if (g_Handles[i] == null)
        {{
            g_Handles[i] = FindConVar(g_Settings[i][0]);
            if (g_Handles[i] != null)
                g_Handles[i].GetString(g_Previous[i], sizeof(g_Previous[]));
        }}
        if (g_Handles[i] != null && g_Settings[i][1][0] != '\\0')
            g_Handles[i].SetString(g_Settings[i][1]);
    }}{once_apply}
}}

void RestoreSettings()
{{
    if (g_bRestored)
        return;
    g_bRestored = true;
    if (g_hSiLimit != null)
    {{
        g_hSiLimit.RemoveChangeHook(OnSiLimitChanged);
        g_hSiLimit = null;
    }}
    if (g_bSavedMaxZombies && g_hMaxPlayerZombies != null)
    {{
        SetConVarBounds(g_hMaxPlayerZombies, ConVarBound_Upper, g_bOrigMaxZombiesHasUpper, g_fOrigMaxZombiesUpper);
        g_hMaxPlayerZombies.IntValue = g_iOrigMaxZombies;
        g_bSavedMaxZombies = false;
    }}
    for (int i = 0; i < sizeof(g_Settings); i++)
        if (g_Handles[i] != null)
            g_Handles[i].SetString(g_Previous[i]);{once_restore}
}}

public void LGO_OnMatchModeUnloaded()
{{
    // Restore before confogl_resetcvars runs so OnPluginEnd never overwrites
    // Confogl's pre-match engine values with cached Anne values.
    g_bMatchUnloading = true;
    RestoreSettings();
}}

public void OnPluginEnd()
{{
    g_bMatchUnloading = true;
    RestoreSettings();
}}
'''


def generate(check=False):
    spec = json.loads(SPEC.read_text())
    outputs = {}
    manifest = {'schema': 1, 'profiles': {}}
    for profile, data in spec['profiles'].items():
        if data['commit']:
            ensure_reachable(data['commit'])
        dest = DEST / profile
        live = live_parameters(data)
        patched = patched_sources(data['commit'], data.get('patch'))
        record = {k: data[k] for k in ('commit', 'basis', 'versions', 'compatibility_plugins', 'load_order', 'adaptations')}
        for optional in ('patch', 'difficulty_config', 'environment', 'environment_plugins', 'vote_parameters', 'mode_parameters', 'target_rules'):
            if data.get(optional):
                record[optional] = data[optional]
        for name, entry in data['switch'].items():
            outputs[ROOT / 'cfg/vote/Anne' / name] = version_entry_cfg(name)
            outputs[ROOT / 'cfg/vote/Anne/apply' / name] = version_apply_cfg(profile, data, entry)
        record['plugins'] = []
        for entry in data['sources']:
            # Dynamic log names are pinned explicitly by their assigned handle.
            values = dict(data['parameters'])
            if entry.endswith(('/ai_tank3.sp', '/ai_smoker3.sp')):
                name = Path(entry).stem + '_log_level'
                values['g_cvLogLevel'] = values.get(name, '32')
            elif entry.endswith('/ai_charger3.sp'):
                values['g_cvLogLevel'] = values.get('ai_charger3_log_level', '1')
            files, report, blobs = snapshot(data['commit'], entry, values, patched, live)
            gamedata = {}
            for path, contents in files.items():
                for name in re.findall(r'#define\s+GAMEDATA\s+"(l4d2_ai_[^"]+)"', contents):
                    original = 'addons/sourcemod/gamedata/' + name + '.txt'
                    archived_name = 'anne_ai_' + profile.replace('-', '_') + '_' + name.removeprefix('l4d2_ai_')
                    target_data = ROOT / 'addons/sourcemod/gamedata' / (archived_name + '.txt')
                    outputs[target_data] = git(data['commit'], original)
                    gamedata[original] = str(target_data.relative_to(ROOT))
                    contents = contents.replace('"' + name + '"', '"' + archived_name + '"')
                target = dest / path.removeprefix(SCRIPTING)
                if target in outputs and outputs[target] != contents:
                    raise FreezeError('Conflicting shared include ' + str(target))
                outputs[target] = contents
            source_path = str((dest / entry.removeprefix(SCRIPTING)).relative_to(ROOT))
            smx = f'{PLUGIN_ROOT}/{profile}/{Path(entry).stem}.smx'
            record['plugins'].append({
                'source': source_path, 'smx': smx, 'original': entry,
                'blobs': blobs, 'gamedata': gamedata, 'private_cvars': report['private_cvars'],
                'live_cvars': report['live_cvars']})
        settings = settings_source(
            profile,
            applied_settings(data),
            spec['restore_engine_parameters'],
            bool(data.get('sync_max_player_zombies', False)),
            data.get('vote_parameters'),
            data.get('mode_parameters'),
        )
        if data['commit'] and data.get('target_rules'):
            rules_path = ROOT / data['target_rules']
            rules = target_rules(data['commit'])
            if outputs.get(rules_path, rules).split('\n', 1)[1] != rules.split('\n', 1)[1]:
                raise FreezeError(f'{profile}: target rules differ from {rules_path.name}')
            outputs.setdefault(rules_path, rules)
        outputs[dest / 'settings.sp'] = settings
        record['settings'] = {'source': str((dest / 'settings.sp').relative_to(ROOT)),
                              'smx': f'{PLUGIN_ROOT}/{profile}/settings.smx',
                              'parameters': applied_settings(data)}
        manifest['profiles'][profile] = record
    outputs[ROOT / 'cfg/vote/Anne/unloadall.cfg'] = unload_cfg(spec)
    outputs[DEST / 'manifest.json'] = json.dumps(manifest, ensure_ascii=False, indent=2) + '\n'
    stale = []
    for path, text in outputs.items():
        if check:
            if not path.exists() or path.read_text() != text:
                stale.append(str(path.relative_to(ROOT)))
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
    if stale:
        raise SystemExit('Stale generated files:\n' + '\n'.join(stale))
    print(f'{"Verified" if check else "Generated"} {len(outputs)} files, {len(manifest["profiles"])} profiles')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    generate(parser.parse_args().check)
