# CompetitiveWithAnne

**All-in-One Left 4 Dead 2 Server Platform for AnneHappy SI Coop, Campaign/Realism/Mutation, and Competitive Versus**

[简体中文](README.md) | English · [Changelog](Update_log.en.md) · [Native Extensions (ZH)](docs/extensions.md) · [Database Setup (ZH)](docs/database.md) · [Plugin Commands (ZH)](docs/plugin_commands.md) · [Dedicated Server Guide (ZH)](docs/dedicated_server_install.md)

---

## Overview

**CompetitiveWithAnne** is an open-source, modern Left 4 Dead 2 dedicated server package integrating the **AnneHappy multi-SI enhanced AI ecosystem**, **Campaign / Realism / Hard Eight (Mutation 4) profiles**, and **mainstream Competitive Versus configs (ZoneMod, NextMod, Promod, EQ, etc.)**.

Originally forked from [`SirPlease/L4D2-Competitive-Rework`](https://github.com/SirPlease/L4D2-Competitive-Rework) and merged with AnneHappy's Special Infected AI and spawning stack, this project has undergone fundamental architectural changes — including three in-house C++ SourceMod extensions (`anne_fixes`, `anne_nextbot`, `anne_spawn_accel`), directed Nav graph & distance-field spawning, a 1:1 mirrored `plugins/` ↔ `scripting/` layout, versioned AI archives, and automated repository policy checks. **It is now maintained as a standalone project and no longer tracks upstream as a fork.**

---

## System Requirements & Core Mechanics

> [!IMPORTANT]
> - **Recommended OS**: Hosting on **Linux** is strongly recommended. Windows is supported for standard plugins and cross-platform extensions, though several native extensions and engine-level patches are Linux-only.
> - **Linux GLIBC Requirement**: Ensure your Linux host runs **`GLIBC 2.35`** or newer (Ubuntu 22.04+ / Debian 12+), or certain native extensions will fail to load.
> - **SourceMod Version**: Only **SourceMod 1.12+** is supported (bundled in the repository for convenience).

- **Slot Control (`mv_maxplayers`)**: `cfg/server.cfg` uses **`mv_maxplayers`** instead of `sv_maxplayers` to prevent slot counts from being overwritten on every map change. On matchmode unload, the slot limit resets to the value in `cfg/server.cfg`.
- **Layered Plugin Execution**: Every Confogl matchmode executes three plugin lists via `confogl_match_execcfg_plugins`:
  1. **`cfg/generalfixes.cfg`** — Crucial engine and gameplay fixes loaded across all matchmodes.
  2. **`cfg/cfgogl/<mode>/confogl_plugins.cfg`** — Mode-specific plugins.
  3. **`cfg/sharedplugins.cfg`** — Server-owner shared extensions (stats, votes, HUD, admin tools, map rotation).
- **Matchmode Lifecycle (`plugin_manager`)**:
  - Matchmode loading, switching, and unloading are managed by **`plugins/plugin_manager.smx`**, which unloads plugins in reverse load order (LIFO). Without `plugin_manager.smx`, matchmodes will not load or switch.
  - Plugins listed in **`cfg/protectedplugins.cfg`** (by default `left4dhooks.smx` and `fixes/command_buffer.smx`) remain loaded across matchmode transitions. Only protect plugins whose state must survive reloads or that other plugins depend on during their own `OnPluginEnd`.
  - If you author a custom matchmode, **the last line of `confogl_off.cfg` must be `pm_unload_plugins refresh`**. Do not manually lock or unlock plugin loading in configs.

---

## Included Matchmodes

Matchmodes can be voted in-game via `!match` (`sm_match`). Full definitions live in [`addons/sourcemod/configs/matchmodes.txt`](addons/sourcemod/configs/matchmodes.txt):

### 1. AnneHappy Multi-SI & Custom Modes
- **`annehappy`** (Standard AnneHappy Pill Coop) · **`annehappy_hardcore`** (Hardcore Pill Coop) · **`annehappy_shotgun`** (Shotgun Hardcore)
- **`hunters`** (1vHT Hunter Training/Challenge) · **`alone`** (Solo Multi-SI Challenge) · **`witchparty`** (Witch Party) · **`allcharger`** (All-Charger Rush)

### 2. Campaign, Realism & Mutation Modes
- **Anne Enhanced**: `coop` (Anne Campaign), `realism` (Anne Realism), `mutation4` (Anne Hard Eight)
- **Pure Vanilla & Solo**: `purecoop` / `purecoop_solo`, `purerealism` / `purerealism_solo`, `puremutation4` / `puremutation4_solo`, `purecommunity5` (Death's Door)
- **Not0721 Profiles**: 22 curated `not0721_*` profiles covering Campaign, Mutation 4, Realism, and Realism Expert (`community5` / `community2`).

### 3. Competitive Versus Modes
- **ZoneMod `2.9.2b`**: `zonemod` (4v4), `zoneretro`, `zm3v3` / `zm2v2` / `zm1v1`
- **ZoneHunters `2.9.2b`**: `zonehunters` (4v4), `zh3v3` / `zh2v2` / `zh1v1`
- **NextMod `1.0.5`**: `nextmod` (4v4), `nextmod3v3` / `nextmod2v2` / `nextmod1v1`
- **Acemod Revamped `1.3`**: `acemodrv` (4v4), `amrv3v3` / `amrv2v2` / `amrv1v1`
- **Equilibrium `3.0c`**: `eq` (4v4), `eq3v3` / `eq2v2` / `eq1v1`
- **Additional Tournament Configs**: `neomod` (NeoMod Tourney `0.4a`), `pmelite` (Promod Elite `1.1`), `deadman` (Deadman `5.0.3`), `apex` (Apex `1.1.2`)

---

## In-Game Voting & Versioned SI AI System

- **Common In-Game Vote & Admin Entry Points** (see [`docs/plugin_commands.md`](docs/plugin_commands.md) for all 460+ commands):
  - `!match` (`sm_match`): Switch matchmodes (AnneHappy pill coop, Campaign/Realism/Mutation, or Competitive Versus).
  - `!vote` (`sm_vote`): Mode-specific gameplay votes powered by `cfg/vote/` (SI cap, wave interval, weapon presets `AnneHappy` / `zonemod` / `AnneHappy2608` / `AnneHappyPlus2608` / `AnneHappyOld` / `AnneHappyPlusOld` — `2027-01` multiplayer only offers the first two, while single-player `Alone` / `1vHunters` and `26-08`-or-older archived versions offer all six, with Plus presets still requiring 10+ SI outside single-player — Tank toggles/bhop, multi-survivor settings, and historical SI AI versions).
  - `!spawnvote`: AnneHappy spawning strategy and distance preset vote menu (`spawn_vote_menu.smx`).
  - `!mapvote` / `!chmap`: Vote to change official or installed custom campaigns.
  - `!slots`: Vote to adjust open player slots dynamically.
- **Versioned SI AI Archives**: In addition to the active SI AI & `infected_control` stack, historical milestone snapshots are frozen under `addons/sourcemod/plugins/optional/AnneHappy/ai_versions/` and [`scripts/anne_ai_profiles.json`](scripts/anne_ai_profiles.json). Players can switch back to historical AI eras via `!vote` in-game, and engine ConVar bounds are restored cleanly on unload. Routine fixes target active sources only (never roll monthly versions or edit `scripting/archive/AnneHappy/` unless explicitly archiving; verified by `check_anne_ai_archive.py`, `build_anne_ai_archive.py --check`, and `check_infected_version_wiring.py`).
- **Generated Version Configs**: `cfg/vote/Anne/*.cfg`, `unloadall.cfg`, and archived sources are generated by `scripts/build_anne_ai_archive.py` from `scripts/anne_ai_profiles.json`; do not edit them by hand. Bug fixes for an archived version go in `scripts/anne_ai_patches/<version>.patch`. Values a mode had to itself go in `mode_parameters`; targeting rules are exported through `target_rules`.
- **Native Extensions**: Every version shares the latest extensions. Newer behavior an archived version did not have is turned off with ConVars in that version's `environment`. Any change to the spawn rules in an extension needs a switch; `check_anne_ai_archive.py` verifies the interfaces and candidate rules.

---

## Download & Deployment

### 1. Choosing a Release Archive

Download the latest packaged overlay from the [**Releases**](../../releases) page and extract its `left4dead2/` contents over your server's **`left4dead2/`** directory (release archives already bundle required models, sounds, and materials):

| Archive | External MySQL | Use Case |
| --- | --- | --- |
| `CompetitiveWithAnne-<date>.tar.gz` | **Required** | Full deployment with player stats, SourceBans++, MySQL-backed RPG shop, anti-cheat logging, and dynamic AI difficulty persistence. Initialize tables in one step using the full [`database.sql`](database.sql) baseline (see [`docs/database.md`](docs/database.md)). |
| `CompetitiveWithAnne-<date>-nomysql.tar.gz` | **Not Required** | Out-of-the-box community/personal deployment without external MySQL. Strips 17 external-DB plugins and their `.cfg` load lines, and swaps `extend/rpg.smx` with a standalone DB-free build. |

> To modify or recompile plugins from source, clone this repository directly instead of using a release archive.

### 2. Required Configuration Adjustments for Self-Hosting

Two checked-in configs target Anne's private allowlisted servers by default. **Update them before running your own public/community server:**

#### (1) Crash Reporting — Accelerator ([`addons/sourcemod/configs/core.cfg`](addons/sourcemod/configs/core.cfg))
> [!IMPORTANT]
> The checked-in `core.cfg` points to Anne's private HTTP crash endpoints, which only accept public IPs from Anne's private SourceBans allowlist (HTTP is used intentionally because the bundled Accelerator/libcurl build lacks HTTPS support). **Do not reuse those private URLs.**
>
> Replace them with Accelerator's official endpoints and set `MinidumpAccount` to your own SteamID64:
> ```text
> "MinidumpUrl"        "http://crash.limetech.org/submit"
> "MinidumpSymbolUrl"  "http://crash.limetech.org/symbols/submit"
> "MinidumpBinaryUrl"  "http://crash.limetech.org/binary/submit"
> ```

#### (2) Network Quality Hints & Telemetry ([`cfg/sourcemod/network_quality_hint.cfg`](cfg/sourcemod/network_quality_hint.cfg))
`network_quality_hint` probes client-to-server packet loss and server-to-client choke every second, evaluating each `nqh_check_interval` window by its average for local chat warnings (`nqh_loss_limit "2"`, `nqh_choke_limit "5"`).
- While the plugin ConVar defaults to `nqh_report_enable "0"`, this repository sets **`nqh_report_enable "1"`** in `cfg/sourcemod/network_quality_hint.cfg` for Anne's website-whitelisted servers (requires `SteamWorks` to upload incidents exceeding `nqh_report_loss_limit` 5% / `nqh_report_choke_limit` 20%).
- **If your server is not on the website whitelist, set `nqh_report_enable "0"`** in `cfg/sourcemod/network_quality_hint.cfg`. Local detection and warnings continue to work normally.

#### (3) `join` Auto-Updater & Database Settings
- `join.smx` reads `join_autoupdate` from each mode's `shared_settings.cfg` and `cfg/confogl_personalize.cfg`. The current default is **`join_autoupdate 0`** (auto-update off); set it to `1` without MySQL, or `2` once your database is configured.
- When deploying the full database archive, see [`docs/database.md`](docs/database.md): import [`database.sql`](database.sql) to bootstrap the `chat` and `l4d2stats` schemas (only the full latest `database.sql` baseline is maintained; no separate incremental migration scripts are provided — diff your existing schema against `database.sql` when upgrading), and configure consistent MySQL credentials across all sections in `addons/sourcemod/configs/databases.cfg` so `extend/anne_db.smx` deduplicates connection pools properly.

<details>
<summary><strong>Click to expand: <code>nomysql</code> plugin removals and replacements</strong></summary>

Across all non-`disabled/` plugins, **17 `.smx` binaries** directly access external MySQL or require external DB providers. The `nomysql` archive applies the following rules:

- **Kept (Local SQLite only)**: `l4d2_map_vote.smx` and `optional/AnneHappy/spawn_vote_menu.smx` (`storage-local`).
- **Replaced**: `extend/rpg.smx` is overwritten with the DB-free `disabled/rpg.smx` build so existing `.cfg` load lines remain valid.
- **Graceful fallback**: Active and archived `infected_control` builds skip persistent traitor quota gates when `anne_traitor_quota.smx` is absent. `hextags_lite.smx`, `punch_angle.smx`, `l4d_hats.smx`, `l4d2_item_hint.smx`, and `join.smx` do not directly query MySQL and remain included. `extend/rygive.smx` is also kept: when the `rpg` section in `databases.cfg` cannot connect, the admin `!noff` toggle is stored in `clientprefs` only, and the plugin keeps retrying the connection with error-log notices.
- **Removed 17 plugins (along with their `.cfg` load entries)**:
  ```text
  extend/l4d_stats.smx
  extend/sbpp_admcfg.smx
  extend/sbpp_checker.smx
  extend/sbpp_comms.smx
  extend/sbpp_main.smx
  extend/sbpp_report.smx
  extend/lilac.smx
  extend/chatlog.smx
  extend/veterans.smx
  extend/l4d2_damage_show.smx
  extend/l4d2_blacklist.smx
  extend/l4d2_hitsound.smx
  extend/l4d2_scripted_hud.smx
  extend/global_chat.smx
  extend/l4d_player_count_unload_mode.smx
  optional/AnneHappy/annehappy_dynamic_ai_difficulty.smx
  optional/AnneHappy/anne_traitor_quota.smx
  ```
</details>

---

## Native C++ Extensions

This repository bundles three in-house C++ SourceMod extensions (sources under [`extensions/`](extensions/)), a custom-patched `actions` build, and third-party crash/engine fix extensions. See [`docs/extensions.md`](docs/extensions.md) for the complete architecture manual:

| Extension | Version | Summary | Docs |
| --- | --- | --- | --- |
| **`anne_fixes`** | `1.5.2` | Engine-level Linux `COM_ParseLine` UTF-8 comment truncation fix, console `FindPicker*` null guard, `SendServerInfo` baseline splitting against `Scenes` stringtable overflow, `CChainsaw::Drop` & `ProcessMovement` dangling pointer guards, shove-teammate Jockey rescue, 100-tick tap-shove lagcomp continuation with mid-air pounce rewind skip, native hot-path aggregation for 11 collision/movement/shooting/vomit-hitbox plugins, and reliable single-recipient sound delivery | [`docs/anne_fixes.md`](docs/anne_fixes.md) |
| **`anne_nextbot`** | `1.4.2` | `SurvivorBot::IsReachable` null guard, Steam server details throttling, redundant Bot `PostClientActive` skip, per-class NextBot tick scheduling, single `PathFollower::Update` detour with bounded snapshot broker, and C++ path lookahead / jump safety traces | [`docs/anne_nextbot.md`](docs/anne_nextbot.md) |
| **`anne_spawn_accel`** | `1.7.3` | 2-thread background directed Nav graph builder & cache, multi-strategy spawn candidate snapshots, single-pass `DropToGround` landing safety & O(1) LOS screening, 0.2s double-buffered per-survivor reverse distance field, and zero-ray tactical ambush/A* pathing | [`docs/anne_spawn_accel.md`](docs/anne_spawn_accel.md) |
| **`actions` (patched)** | `3.7.6-anne.2` | Enables `INCLUDE_ACTIONS_CONSTRUCTOR` and fixes `ClearUserData` leaks, double-frees, and nested callback iterator invalidation crashes in upstream `3.7.6` | [`extensions/actions/README.md`](extensions/actions/README.md) |

---

## Repository Layout & Development

- **`addons/sourcemod/plugins/` & `scripting/`**: SourcePawn `.sp` files in `scripting/` mirror the exact relative paths of `.smx` binaries in `plugins/` (e.g., `plugins/optional/AnneHappy/infected_control.smx` ↔ `scripting/optional/AnneHappy/infected_control.sp`). Stock SourceMod sources stay under `scripting/sourcemod/`, and frozen historical AI profiles live under `scripting/archive/AnneHappy/`.
- **Compiling Plugins**:
  ```bash
  # Compile via local Docker (ubuntu:22.04 amd64) and write directly to the mirrored plugins/ path
  SPCOMP_BACKEND=docker scripts/spcomp-docker.sh addons/sourcemod/scripting/optional/AnneHappy/infected_control.sp
  ```
- **Stripper (`zonemod_anne`) & Custom-Map Nav Rules**:
  - Mirror applicable official-map `cfg/stripper/zonemod` changes into `cfg/stripper/zonemod_anne`, and run `python3 scripts/stripper/expand_global_filters.py` after editing `cfg/stripper/zonemod_anne/global_filters.cfg`.
  - Adding blocking entities/props or ladder/Nav blockers in custom-map `cfg/stripper/zonemod_anne/maps/<map>.cfg` **requires** a matching VScript fix under [`scripts/vscripts/nav_fixes/`](scripts/vscripts/nav_fixes/) or custom Nav override under [`maps/anne_nav/`](maps/anne_nav/) so `anne_spawn_accel`'s directed Nav graph does not treat sealed areas as reachable spawn candidates (enforced by `scripts/check_stripper_anne.py`).
- **Policy & Regression Validation**:
  ```bash
  python3 -B scripts/check_repo_policy.py --diff HEAD
  python3 -B scripts/check_infected_wave_timing.py
  ```
  > Any gameplay, plugin, config, or native extension change must update all four changelogs (`Update_log.md`, `Update_log.en.md`, `Update_log.ja.md`, `Update_log.ko.md`) with semantically consistent entries.

---

## Related Projects

- **[Anne Server Browser (`fantasylidong/Anne-`)](https://github.com/fantasylidong/Anne-)**: Cross-platform (Windows / macOS / Linux) standalone L4D2 server browser supporting Steam Master Server queries, custom groups, and SourceBans feeds.
- **[Anne Assets (`fantasylidong/anne`)](https://github.com/fantasylidong/anne)**: Source repository for models, sounds, and materials bundled into packaged Release archives.

---

## Issues & Credits

When opening an issue, please include the active matchmode name, deployment variant (full / `nomysql` / custom build), server OS, reproduction steps, and relevant error logs (`addons/sourcemod/logs/errors_*.log`) or Accelerator crash links.

### Credits
- **AnneHappy Core & Maintenance**: morzlee (creator & maintainer), Caibiiii, HoongDou, Moyu
- **AnneHappy Major Contributions**: GlowingTree880, umlka, fdxx, Derpduck, Easy, and all Anne community players who tested and reported bugs
- **Competitive Rework Foundation & Plugins/Maps**: Sir (SirPlease), Visor, Prodigysim, Confogl Team, AlliedModders LLC., A1m`, Dr!fter, Forgetest, Jahze, Lux, Silvers, XutaxKamay, Accelerator74, Arti, AtomicStryker, Backwards, BHaType, Blade, Buster, Canadarox, CircleSquared, Darkid, DarkNoghri, Dcx, Devilesk, Die Teetasse, Disawar1, Don, Dragokas, Dr. Gregory House, Epilimic, Estoopi, Griffin, Harry Potter, Jacob, Luckylock, Madcap, Mr. Zero, Nielsen, Powerlord, Rena, Sheo, Spoon, Stabby, Step, Tabun, Target, TheTrick, V10, Vintik, VoiDeD, xoxo, $atanic $pirit, Aiden, Mart.

> If your open-source work is included here and we missed crediting you, please open an issue and we will gladly add your name right away.
