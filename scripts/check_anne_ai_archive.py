#!/usr/bin/env python3
"""Check Anne archive wiring and the compiled private-ConVar boundary."""
import hashlib
import json
import re
import struct
import subprocess
import zlib
from pathlib import Path

from build_anne_ai_archive import difficulty_levels, function_span
from freeze_anne_ai import lex, _selftest

ROOT = Path(__file__).resolve().parents[1]
ARCHIVE = ROOT / 'addons/sourcemod/scripting/archive/AnneHappy/ai_versions'


def smx_image(path):
    raw = path.read_bytes()
    magic, version, compressed, disk_size, image_size, count, names, data = struct.unpack_from('<IHBII BII', raw)
    assert magic == 0x53504646 and disk_size == len(raw), path
    image = raw[:data] + zlib.decompress(raw[data:]) if compressed else raw
    assert len(image) == image_size, path

    def string(offset):
        return image[offset:image.index(b'\0', offset)].decode()

    sections = {}
    for i in range(count):
        name, offset, size = struct.unpack_from('<III', image, 24 + i * 12)
        sections[string(names + name)] = (offset, size)
    start, length = sections['.natives']
    natives = {string(sections['.names'][0] + struct.unpack_from('<I', image, start + i)[0])
               for i in range(0, length, 4)}
    return image, natives


def smx_publics(image):
    _, _, _, _, _, count, names, _ = struct.unpack_from('<IHBII BII', image)

    def string(offset):
        return image[offset:image.index(b'\0', offset)].decode()

    sections = {}
    for i in range(count):
        name, offset, size = struct.unpack_from('<III', image, 24 + i * 12)
        sections[string(names + name)] = (offset, size)
    if '.publics' not in sections:
        return set()
    start, length = sections['.publics']
    return {string(sections['.names'][0] + struct.unpack_from('<II', image, start + i)[1])
            for i in range(0, length, 8)}


def show(commit, path):
    result = subprocess.run(['git', 'show', f'{commit}:{path}'], cwd=ROOT, capture_output=True)
    return result.stdout.decode('utf-8', 'replace') if result.returncode == 0 else ''


def native_signatures(text):
    text = re.sub(r'//[^\n]*', '', re.sub(r'/\*.*?\*/', '', text, flags=re.S))
    return {m[2]: ' '.join(f'{m[1]} ({m[3]})'.split())
            for m in re.finditer(r'\bnative\s+([\w:\[\]]+)\s+(\w+)\s*\(([^;]*?)\)\s*;', text, re.S)}


def forward_signatures(text):
    text = re.sub(r'//[^\n]*', '', re.sub(r'/\*.*?\*/', '', text, flags=re.S))
    return {m[2]: (' '.join(f'{m[1]} ({m[3]})'.split()), len([p for p in m[3].split(',') if p.strip()]))
            for m in re.finditer(r'\bforward\s+([\w:\[\]]+)\s+(\w+)\s*\(([^;]*?)\)\s*;', text, re.S)}


EXTENSIONS = {'AnneSpawn_': 'anne_spawn_accel', 'AnneNextBot_': 'anne_nextbot'}


def check_extensions(manifest, spec):
    """归档版本共用最新拓展：接口（native 与 forward）不能变，刷点规则的改动必须能按版本关掉。"""
    for profile, data in manifest['profiles'].items():
        smxs = [p['smx'] for p in data['plugins']] + [e['spawn'] for e in spec['profiles'][profile]['switch'].values()]
        for smx in smxs:
            image, natives = smx_image(ROOT / 'addons/sourcemod/plugins' / smx)
            publics = smx_publics(image)
            for prefix, extension in EXTENSIONS.items():
                used = {n for n in natives if n.startswith(prefix)}
                if not used:
                    continue
                include = f'addons/sourcemod/scripting/include/{extension}.inc'
                then_inc = show(data['commit'], include)
                now_inc = (ROOT / include).read_text(encoding='utf-8')
                then = native_signatures(then_inc)
                now = native_signatures(now_inc)
                source = (ROOT / 'extensions' / extension / 'extension.cpp').read_text(encoding='utf-8')
                for native in sorted(used):
                    assert now.get(native) == then[native], f'{smx}: {native} signature changed since {data["commit"][:9]}'
                    assert f'{{"{native}",' in source, f'{smx}: {native} is no longer registered by {extension}'
                then_fwds = forward_signatures(then_inc)
                now_fwds = forward_signatures(now_inc)
                for fwd in sorted(publics & set(then_fwds)):
                    sig, arity = then_fwds[fwd]
                    assert now_fwds.get(fwd) == (sig, arity), f'{smx}: forward {fwd} signature changed since {data["commit"][:9]}'
                    assert re.search(rf'CreateForward\(\s*"{re.escape(fwd)}"\s*,\s*\w+\s*,\s*{arity}\b', source), (
                        f'{smx}: forward {fwd} (arity {arity}) is no longer created by {extension}')
        assert data['settings']['parameters']['l4d_target_override_nav_field'] == '0', profile
    settings = manifest['profiles']['26-08']['settings']['parameters']
    assert settings['inf_spawn_accel_native_safety'] == '0' and settings['anne_spawn_accel_nav_attr_filter'] == '0'
    source = (ROOT / 'extensions/anne_spawn_accel/extension.cpp').read_text(encoding='utf-8')
    assert re.search(r'"anne_spawn_accel_nav_attr_filter",\s*"1"', source), 'nav attribute filter switch is missing'
    graph = (ROOT / 'extensions/anne_spawn_accel/nav_graph.cpp').read_text(encoding='utf-8')
    fingerprint = candidate_fingerprint(graph)
    assert fingerprint == spec['spawn_candidate_fingerprint'], (
        '刷点候选规则有改动：新规则要带 ConVar 开关，并在 26-08 的 environment 里关掉；'
        f'确认后把 anne_ai_profiles.json 的 spawn_candidate_fingerprint 改为 {fingerprint}')


def candidate_fingerprint(graph):
    body = ''
    for name in ('AnneBuildRankedNavCandidateSnapshot', 'AnneBuildTeamNavCandidateSnapshot'):
        a, b = function_span(graph, name)
        body += ' '.join(token.text for token in lex(graph[a:b]))
    return hashlib.sha256(body.encode()).hexdigest()[:16]


def mode_state(commit, mode):
    """按 Confogl 规则取该模式当时生效的参数和加载的插件：confogl_addcvar 首次登记优先，且晚于 sm_cvar。"""
    tracked, written, plugins, seen = {}, {}, set(), set()

    def walk(path):
        if path in seen:
            return
        seen.add(path)
        for line in show(commit, path).splitlines():
            line = line.split('//')[0].strip()
            if m := re.match(r'exec\s+"?(\S+?)"?$', line):
                walk('cfg/' + m[1].removesuffix('.cfg') + '.cfg')
            elif m := re.match(r'sm plugins load\s+(\S+)', line):
                plugins.add(Path(m[1]).stem.lower())
            elif m := re.match(r'(confogl_addcvar|sm_cvar)\s+(\S+)\s+("[^"]*"|\S+)', line):
                name, value = m[2].lower(), m[3].strip('"')
                if m[1] == 'sm_cvar':
                    written[name] = value
                else:
                    tracked.setdefault(name, value)

    walk(f'cfg/cfgogl/{mode}/confogl_plugins.cfg')
    walk(f'cfg/cfgogl/{mode}/confogl.cfg')
    return {**written, **tracked}, plugins


def same_value(a, b):
    try:
        return [float(x) for x in re.split(r'[ ,]+', a.strip())] == [float(x) for x in re.split(r'[ ,]+', b.strip())]
    except ValueError:
        return a == b


def check_mode_parameters(manifest):
    """菜单能切到的每个模式，AI 参数都要等于该模式当时生效的值。"""
    menus = {}
    for path in (ROOT / 'cfg/cfgogl').glob('*/shared_settings.cfg'):
        text = path.read_text(encoding='utf-8', errors='replace')
        if m := re.search(r'^confogl_addcvar votecfgfile "([^"]+)"', text, re.M):
            menu = ROOT / 'addons/sourcemod' / m[1]
            menus[path.parent.name] = menu.read_text(encoding='utf-8', errors='replace') if menu.is_file() else ''
    checked = 0
    for profile, data in manifest['profiles'].items():
        if not data['commit'] or data.get('difficulty_config'):
            continue  # 有动态难度的版本由档位表和模式 cfg 决定，参数都是真实 ConVar。
        votes = {n.lower(): v for n, v in data.get('vote_parameters', {}).items()}
        applied = {n.lower(): v for n, v in data['settings']['parameters'].items()}
        for mode, menu in menus.items():
            if not any(f'vote/Anne/{cfg}"' in menu for cfg in data['versions']):
                continue
            then, plugins = mode_state(data['commit'], mode)
            if not plugins:
                continue  # 当时没有这个模式。
            override = {n.lower(): v for n, v in data.get('mode_parameters', {}).get(mode, {}).items()}
            for plugin in data['plugins']:
                if Path(plugin['original']).stem.lower() not in plugins:
                    continue
                values = {c['name'].lower(): c['value'] for c in plugin['private_cvars'] if c['name']}
                for name in (n.lower() for n in plugin['live_cvars']):
                    values[name] = override.get(name, votes.get(name, applied.get(name)))
                for name, value in values.items():
                    if name in then:
                        assert same_value(then[name], value), f'{profile} {mode}: {name} was {then[name]}, archive uses {value}'
                        checked += 1
    return checked


def check():
    _selftest()
    manifest = json.loads((ARCHIVE / 'manifest.json').read_text())
    spec = json.loads((ROOT / 'scripts/anne_ai_profiles.json').read_text())
    unload = (ROOT / 'cfg/vote/Anne/unloadall.cfg').read_text().splitlines()
    ai_unload_indices, settings_unload_indices = [], []
    count = 0
    expected_files = set()
    parameters = {}
    for profile, data in manifest['profiles'].items():
        assert data['load_order'] == spec['profiles'][profile]['load_order']
        assert data['load_order'][0] == data['settings']['smx']
        assert len(data['load_order']) == len(set(data['load_order']))
        assert set(data['load_order']) == {data['settings']['smx'], *data['compatibility_plugins'], *(p['smx'] for p in data['plugins'])}
        for cfg in data['versions']:
            entry_lines = (ROOT / 'cfg/vote/Anne' / cfg).read_text().splitlines()
            expected_cmd = f'anne_unload_ai vote/Anne/apply/{cfg}'
            assert expected_cmd in entry_lines and 'exec vote/Anne/unloadall.cfg' not in entry_lines, (
                f'{cfg}: must delegate to {expected_cmd} to avoid 8192-byte CCommandBuffer overflow & lock ordering bugs')
            lines = (ROOT / 'cfg/vote/Anne/apply' / cfg).read_text().splitlines()
            label = next(i for i, line in enumerate(lines) if line.startswith('sm_cvar AnnePluginVersion '))
            loads = [line.removeprefix('sm plugins load ') for line in lines[label + 1:] if line.startswith('sm plugins load ')]
            expected = data['load_order'] + data.get('environment_plugins', [])
            if data.get('difficulty_config'):
                expected = expected + ['optional/AnneHappy/annehappy_dynamic_ai_difficulty.smx']
            assert loads == expected, cfg
            for legacy in data['compatibility_plugins']:
                assert (ROOT / 'addons/sourcemod/plugins' / legacy).is_file(), legacy
        for plugin in [data['settings'], *data['plugins']]:
            path = ROOT / 'addons/sourcemod/plugins' / plugin['smx']
            expected_files.add(path)
            image, natives = smx_image(path)
            # 只有动态难度和 Tank 投票要改写的参数允许保留为真实 ConVar。
            assert ('CreateConVar' in natives) == bool(plugin.get('live_cvars')), path
            command = 'sm plugins unload ' + plugin['smx']
            assert unload.count(command) == 1, command
            (settings_unload_indices if plugin is data['settings'] else ai_unload_indices).append(unload.index(command))
            for source, gamedata in plugin.get('gamedata', {}).items():
                assert (ROOT / gamedata).is_file(), gamedata
                assert Path(gamedata).stem.encode() in image, path
            if 'private_cvars' in plugin:
                for value in plugin['private_cvars']:
                    parameters[(profile, Path(plugin['original']).stem, value['name'] or value['handle'])] = value
                if profile in ('25-10', '25-11') and plugin['original'].endswith('/ai_smoker3.sp'):
                    assert b'SmokerTongueVictim::SmokerTongueVictim' not in image, 'Unsafe raw constructor preparation remains'
                    source = (ROOT / plugin['source']).read_text()
                    assert 'g_hSdkSmokerTongueVictim = EndPrepSDKCall()' not in source, 'Unsafe constructor preparation remains'
            count += 1
    assert min(settings_unload_indices) > max(ai_unload_indices), 'Restore engine values only after all AI has stopped'
    actual_files = set((ROOT / 'addons/sourcemod/plugins/optional/AnneHappy/ai_versions').rglob('*.smx'))
    assert actual_files == expected_files, 'Unexpected or missing archive SMX'
    live = {n for d in manifest['profiles'].values() for p in d['plugins'] for n in p['live_cvars']}
    for path in ARCHIVE.rglob('*'):
        if path.suffix in ('.sp', '.inc'):
            text = path.read_text()
            tokens = lex(text)
            for i, token in enumerate(tokens):
                if token.kind == 'identifier' and token.text == 'CreateConVar':
                    assert tokens[i + 2].text.strip('"') in live, (path, tokens[i + 2].text)
    assert parameters['22-06', 'ai_charger_new', 'ai_ChargerCoolTime']['numeric'] == 12
    assert parameters['22-06', 'ai_tank_new', 'ai_TankTarget']['numeric'] == 1
    assert parameters['25-11', 'ai_hunter_2', 'ai_hunter_no_sight_pounce_range']['value'] == '300.0,250.0'
    for version in ('25-10', '25-11'):
        assert parameters[version, 'ai_smoker3', 'ai_smoker3_imm_pull']['numeric'] == 0
    for version in ('26-07', '26-08'):
        archived_settings = manifest['profiles'][version]['settings']['parameters']
        assert archived_settings['inf_ai_difficulty_link'] == '1' and archived_settings['inf_ai_difficulty_fallback_level'] == '3'
        config = manifest['profiles'][version]['difficulty_config']
        assert archived_settings['ah_ai_dynamic_config'] == config.removeprefix('addons/sourcemod/')
        levels = difficulty_levels(config)
        assert set(levels) == {1, 2, 3, 4, 5, 6}, version
        owned = {n.lower() for level in levels.values() for n in level}
        assert not owned & {n.lower() for n in archived_settings}, 'settings would overwrite the difficulty level'
    for profile, data in manifest['profiles'].items():
        assert data['settings']['parameters']['l4d2_disable_si_friendly_staggers'] == '7', profile
        settings_src = (ROOT / data['settings']['source']).read_text()
        assert 'LGO_OnMatchModeUnloaded' in settings_src and 'RestoreSettings()' in settings_src, profile
        settings_img, _ = smx_image(ROOT / 'addons/sourcemod/plugins' / data['settings']['smx'])
        assert b'l4d2_disable_si_friendly_staggers' in settings_img, profile
        assert b'LGO_OnMatchModeUnloaded' in settings_img, profile
        rules = ROOT / 'addons/sourcemod' / data['settings']['parameters']['l4d_target_override_config']
        text = rules.read_text(encoding='utf-8')
        assert text.startswith('// 由 scripts/build_anne_ai_archive.py') and re.search(r'"tank"\s*\{\s*"override"\s+"1"', text), rules
    check_extensions(manifest, spec)
    mode_checked = check_mode_parameters(manifest)
    compat_settings_src = (ROOT / manifest['profiles']['compat']['settings']['source']).read_text()
    assert 'z_max_player_zombies' in compat_settings_src and 'GetBounds(ConVarBound_Upper' in compat_settings_src
    compat_settings_img, compat_settings_natives = smx_image(ROOT / 'addons/sourcemod/plugins' / manifest['profiles']['compat']['settings']['smx'])
    assert b'z_max_player_zombies' in compat_settings_img and 'SetConVarBounds' in compat_settings_natives
    text_img, _ = smx_image(ROOT / 'addons/sourcemod/plugins/optional/AnneHappy/text.smx')
    assert b'anne_unload_ai' in text_img and b'vote/Anne/unloadall.cfg' in text_img, 'text.smx missing anne_unload_ai'
    print(f'PASS: {count} SMXs, {len(parameters)} frozen parameters, 16 version entries, engine restore order, extension interfaces, {mode_checked} per-mode values and compatibility paths')


if __name__ == '__main__':
    check()
