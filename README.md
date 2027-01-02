# CompetitiveWithAnne

**Left 4 Dead 2 AnneHappy 药役 / 战役 / 竞技对抗一体化服务端整合包**

简体中文 | [English](README.en.md) · [更新日志](Update_log.md) · [原生扩展手册](docs/extensions.md) · [数据库部署说明](docs/database.md) · [插件命令索引](docs/plugin_commands.md) · [服务器安装指南](docs/dedicated_server_install.md)

---

## 项目简介

**CompetitiveWithAnne** 是面向《求生之路 2》（Left 4 Dead 2）的开源现代化服务端整合平台，集成了 **AnneHappy 多特药役生态**、**战役 / 写实 / 绝境多配置体系** 与 **主流竞技对抗模式（ZoneMod / NextMod / Promod / EQ 等）**。

本项目早期衍生自 [`SirPlease/L4D2-Competitive-Rework`](https://github.com/SirPlease/L4D2-Competitive-Rework) 并融合 AnneHappy 特感 AI 与刷特体系。随着自研 C++ 原生扩展（`anne_fixes`、`anne_nextbot`、`anne_spawn_accel`）、有向 Nav 路网与距离场刷特架构、源码与运行时 1:1 镜像目录、多版本特感 AI 归档及自动化策略校验工具链的深度重构，**本仓库现已作为独立项目自主演进，不再跟随原上游仓库保持 Fork 同步**。

---

## 运行环境与核心机制

> [!IMPORTANT]
> - **推荐服务端系统**：强烈建议使用 **Linux** 部署（支持 Windows，但部分原生扩展与引擎层补丁仅限 Linux）。
> - **Linux 运行库要求**：系统 **`GLIBC` 版本需不低于 `2.35`**（如 Ubuntu 22.04+ / Debian 12+），否则部分原生扩展将无法加载。
> - **SourceMod 版本**：仅支持 **SourceMod 1.12** 及以上版本（仓库已随包附带，开箱即用）。

- **最大人数控制（`mv_maxplayers`）**：`cfg/server.cfg` 中使用 ConVar **`mv_maxplayers`** 替代 `sv_maxplayers`，防止每次换图时人数上限被引擎重置；当模式卸载时，人数上限会自动恢复为 `cfg/server.cfg` 中的设定值。
- **插件分层加载**：每个 Confogl 模式加载时会按 `confogl_match_execcfg_plugins` 依次执行：
  1. **`cfg/generalfixes.cfg`** —— 全模式共用的底层漏洞与稳定性修复插件；
  2. **`cfg/cfgogl/<mode>/confogl_plugins.cfg`** —— 当前模式专属插件；
  3. **`cfg/sharedplugins.cfg`** —— 服主全局常驻扩展插件（如积分、投票、HUD、管理与地图切换组件）。
- **模式生命周期管理（`plugin_manager`）**：
  - 模式的加载、切换与卸载由 **`plugins/plugin_manager.smx`** 统一接管（按后进先出逆序安全卸载插件）；缺失该插件将导致任何模式无法加载或切换。
  - 列入 **`cfg/protectedplugins.cfg`** 的插件（默认 `left4dhooks.smx` 与 `fixes/command_buffer.smx`）在模式切换期间常驻不卸载。仅当其他插件在卸载阶段依赖某插件、或其内部状态必须跨模式重载保留时才应加入保护列表。
  - 若自行编写新模式配置，**`confogl_off.cfg` 的最后一行必须为 `pm_unload_plugins refresh`**，切勿在配置中手动锁定或解锁插件加载状态。

---

## 内置模式矩阵

游戏内可通过 `!match`（`sm_match`）菜单投票加载以下四大类模式（完整定义见 [`addons/sourcemod/configs/matchmodes.txt`](addons/sourcemod/configs/matchmodes.txt)）：

### 1. AnneHappy 药役与特色模式
| 配置代号 | 模式名称 | 说明 |
| --- | --- | --- |
| `annehappy` | 普通药役 | AnneHappy 标准多特感强化 AI 药役模式，支持投票调节特感数量、刷特策略与历史 AI 版本回退 |
| `annehappy_hardcore` | 硬核药役模式 | 更高压的资源与特感强度配置 |
| `annehappy_shotgun` | 喷子硬核模式 | 单喷/霰弹枪主题硬核药役配置 |
| `hunters` | 1vHT 模式 | 纯 Hunter 强化特感练习与挑战模式 |
| `alone` | 单人装逼模式 | 单人多特挑战配置 |
| `witchparty` | 女巫派对 | 多 Witch 特色娱乐药役模式 |
| `allcharger` | 牛牛冲刺大逃亡 | 全 Charger 冲锋特色娱乐模式 |

### 2. 战役 / 写实 / 绝境模式
- **Anne 强化系列**：`coop`（Anne战役）、`realism`（Anne写实）、`mutation4`（Anne绝境）
- **纯净原味与单通系列**：`purecoop` / `purecoop_solo`（纯净战役及单通）、`purerealism` / `purerealism_solo`（纯净写实及单通）、`puremutation4` / `puremutation4_solo`（纯净绝境及单通）、`purecommunity5`（纯净死亡之门）
- **Not0721 细分配置集**：内置 22 套 `not0721_*` 战役、绝境、写实与写专（`community5` / `community2`）细分难度与主题配置（详见 `cfg/cfgogl/not0721_*`）。

### 3. 竞技对抗模式（Competitive Versus）
- **ZoneMod `2.9.2b`**：`zonemod`（4v4）、`zoneretro`（Retro）、`zm3v3` / `zm2v2` / `zm1v1`
- **ZoneHunters `2.9.2b`**：`zonehunters`（4v4）、`zh3v3` / `zh2v2` / `zh1v1`
- **NextMod `1.0.5`**：`nextmod`（4v4）、`nextmod3v3` / `nextmod2v2` / `nextmod1v1`
- **Acemod Revamped `1.3`**：`acemodrv`（4v4）、`amrv3v3` / `amrv2v2` / `amrv1v1`
- **Equilibrium `3.0c`**：`eq`（4v4）、`eq3v3` / `eq2v2` / `eq1v1`
- **其他经典赛事配置**：`neomod`（NeoMod Tourney `0.4a`）、`pmelite`（Promod Elite `1.1`）、`deadman`（Deadman `5.0.3`）、`apex`（Apex `1.1.2`）

---

## 游戏内投票菜单与特感 AI 版本体系

### 1. 高频游戏内管理与投票入口
完整命令表（共 460+ 条）见 **[插件命令索引](docs/plugin_commands.md)**，日常游玩与服主管理最常使用的入口如下：

| 聊天 / 控制台命令 | 功能说明 |
| --- | --- |
| `!match`（`sm_match`） | 打开模式切换投票菜单（加载/切换药役、战役、写实、绝境或竞技对抗模式） |
| `!vote`（`sm_vote`） | 打开当前模式的玩法投票菜单（基于 `cfg/vote/` 切换特感数量、刷新间隔、武器预设（`AnneHappy` / `zonemod` / `AnneHappy2608` / `AnneHappyPlus2608` / `AnneHappyOld` / `AnneHappyPlusOld`；`2027-01` 多人只开放前两套，单人模式 `Alone` / `1vHunters` 与 `26-08` 及更早历史版本开放全部 6 套，Plus 类在非单人模式仍需 10 特以上）、Tank 开关/连跳、多人生还配置及历史特感 AI 版本） |
| `!spawnvote` | Anne 药役模式下的刷特策略与距离预设投票菜单（`spawn_vote_menu.smx`） |
| `!mapvote` / `!chmap` | 发起官方地图或已安装的第三方地图换图投票 |
| `!slots` | 动态投票调整当前服务器开放的玩家槽位数 |

### 2. 特感 AI 历史版本归档与回退机制
除当前活跃迭代的最新特感 AI 与刷特架构外，本仓库在 `addons/sourcemod/plugins/optional/AnneHappy/ai_versions/` 与 [`scripts/anne_ai_profiles.json`](scripts/anne_ai_profiles.json) 中完整冻结归档了多个历史里程碑版本（从早期兼容层 `compat`、`22-06` 到近期月度归档快照）：
- **一键游戏内切换**：玩家可通过 `!vote` 菜单随时回退体验历史时期的特感 AI 行为、刷特节奏与时代专属参数；切换或卸载时会自动还原引擎 ConVar 上下界，互不污染。
- **二次开发边界**：日常 Bug 修复或 ConVar 调优直接修改当前活跃源码，**请勿擅自滚动月度版本号或改动 `scripting/archive/AnneHappy/` 下的冻结快照**；归档完整性由 `scripts/check_anne_ai_archive.py`、`scripts/build_anne_ai_archive.py --check` 与 `scripts/check_infected_version_wiring.py` 自动保护。
- **切换配置生成**：`cfg/vote/Anne/*.cfg`、`unloadall.cfg` 与归档源码均由 `scripts/build_anne_ai_archive.py` 按 `scripts/anne_ai_profiles.json` 生成，不要手改；归档版本的 Bug 修复写成 `scripts/anne_ai_patches/<版本>.patch`。各模式当时的专属参数写在 `mode_parameters`，选靶规则由 `target_rules` 导出。
- **原生扩展**：所有版本共用最新扩展，旧版不需要的新行为用 ConVar 关闭（写在该版本的 `environment`）。扩展改动刷点规则时必须带开关，`check_anne_ai_archive.py` 会校验接口和候选规则。

---

## 下载与快速部署

### 1. 选择合适的 Release 整合包

前往 [**Releases 页面**](../../releases) 下载最新稳定整合包（打包内已合并模型、音效与材质资源，可直接解压覆盖至服务端 **`left4dead2/`** 目录）：

| 发布包名称 | 外部 MySQL 依赖 | 适用场景 |
| --- | --- | --- |
| `CompetitiveWithAnne-<日期>.tar.gz` | **需要** | 完整功能部署（含积分统计、SourceBans++、MySQL 版 RPG 商店、反作弊入库、动态 AI 难度持久化等），使用根目录完整 [`database.sql`](database.sql) 一步建表（详见 **[数据库部署说明](docs/database.md)**） |
| `CompetitiveWithAnne-<日期>-nomysql.tar.gz` | **不需要** | 个人或社区开箱即用部署；自动移除 17 个外部数据库依赖插件及其 `.cfg` 加载项，并将 `extend/rpg.smx` 替换为无数据库构建 |

> 首次在 Linux VPS / 独立服务器上从零安装 L4D2 服务端，请参考 **[Linux 独立服务器从零搭建指南](docs/dedicated_server_install.md)**。若需二次开发或重新编译插件，请直接 `git clone` 本仓库。

### 2. 自行部署必改配置项（重要）

仓库检出配置中有两处默认面向 Anne 私有白名单服务器，**社区自行部署时请务必按下方说明调整**：

#### (1) Accelerator 崩溃报告（[`addons/sourcemod/configs/core.cfg`](addons/sourcemod/configs/core.cfg)）
> [!IMPORTANT]
> 仓库内的 `core.cfg` 默认指向 AnneWeb 私有 HTTP 上传接口，仅接收 Anne 私服 SourceBans 白名单内的公网 IP（因随包 Accelerator/libcurl 构建不支持 HTTPS 而采用 HTTP）。**请勿复用该私有地址**。
>
> 自行部署请改回 Accelerator 官方崩溃、符号与二进制上传接口，并将 `MinidumpAccount` 改为你自己的 SteamID64：
> ```text
> "MinidumpUrl"        "http://crash.limetech.org/submit"
> "MinidumpSymbolUrl"  "http://crash.limetech.org/symbols/submit"
> "MinidumpBinaryUrl"  "http://crash.limetech.org/binary/submit"
> ```

#### (2) 网络质量监控与上报（[`cfg/sourcemod/network_quality_hint.cfg`](cfg/sourcemod/network_quality_hint.cfg)）
`network_quality_hint` 在本地每秒采样客户端上行丢包（Loss）与服务端下行拥塞（Choke），按 `nqh_check_interval` 窗口均值触发本地聊天预警（默认阈值 `nqh_loss_limit "2"`、`nqh_choke_limit "5"`）。
- 插件源码默认 `nqh_report_enable "0"`（仅本地提示，不上传），但仓库内 `cfg/sourcemod/network_quality_hint.cfg` 为 Anne 白名单服务器显式设为 `"1"`（依赖 `SteamWorks` 将高于 `nqh_report_loss_limit` 5% / `nqh_report_choke_limit` 20% 的异常事件上报至网站）。
- **非 Anne 网站白名单服务器部署时，请在 `cfg/sourcemod/network_quality_hint.cfg` 中将 `nqh_report_enable` 设为 `"0"`**，本地检测与聊天提示不受影响。

#### (3) `join` 核心插件自动更新与数据库配置
- `join.smx` 不生成独立 cfg，由各模式 `shared_settings.cfg` 与 `cfg/confogl_personalize.cfg` 控制 `join_autoupdate`，当前默认 **`join_autoupdate 0`**（关闭自动更新）；需要时无外部数据库设为 **`1`**，配置好自身数据库后设为 **`2`**。
- 使用完整数据库包时，请阅读 **[MySQL 数据库部署与 `anne_db` 连接中枢说明](docs/database.md)**：导入根目录完整的 [`database.sql`](database.sql) 初始化 `chat` 与 `l4d2stats` 库（本仓库只维护最新完整 `database.sql`，不单独提供历史增量迁移脚本；旧库升级可直接对比新旧 `database.sql` 交由 AI 生成差异 SQL），并在 `addons/sourcemod/configs/databases.cfg` 中统一填入你自己的 MySQL 连接凭据（Anne 私服数据库不对外开放）。

<details>
<summary><strong>点击展开：<code>nomysql</code> 无外部数据库包裁剪与替换明细</strong></summary>

排查全部非 `disabled/` 启用插件后，共有 **17 个 `.smx`** 直接访问外部 MySQL 或强依赖外部数据库前置。`nomysql` 构建的处理规则如下：

- **保留本地 SQLite 插件**：保留 `l4d2_map_vote.smx`（仅本地 SQLite）与 `optional/AnneHappy/spawn_vote_menu.smx`（默认 `storage-local` SQLite）。
- **无数据库版替换**：使用 `disabled/rpg.smx` 覆盖 `extend/rpg.smx`，保持插件路径与 `.cfg` 加载项不变。
- **可选持久化优雅降级**：当前版及历史归档版 `infected_control` 通过可选 provider `anne_traitor_quota.smx` 读写配额；移除后自动跳过持久化门槛正常运行。`hextags_lite.smx`、`punch_angle.smx`、`l4d_hats.smx`、`l4d2_item_hint.smx` 与 `join.smx` 不直接访问数据库，在 `nomysql` 包中继续保留。`extend/rygive.smx` 也会保留：`databases.cfg` 的 `rpg` 段连不上时，管理员 `!noff` 开关只存 `clientprefs`，插件会定期重试连接并在错误日志中提示。
- **移除的 17 个插件（同时自动清理 `cfg/` 中对应加载行）**：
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

## 原生扩展（C++ Extensions）架构

仓库在 `addons/sourcemod/extensions/` 中随包集成了 **三大自研 C++ 原生扩展**、**定制补丁版 `actions`** 以及全套引擎防崩与基础设施扩展。完整依赖关系、替代边界与排障指南见 **[原生扩展总览手册](docs/extensions.md)**：

| 扩展名称 | 当前版本 | 核心职责概览 | 专文文档 |
| --- | --- | --- | --- |
| **`anne_fixes`** | `1.5.2` | Linux `COM_ParseLine` UTF-8 中文注释防截断、`FindPicker*` 空指针防崩、`SendServerInfo` 字符串表基线分批防溢出、电锯掉落与移动碰撞缓存悬垂指针防护、推击解救 Jockey、100-tick 点按推击滞后补偿延续及飞扑特感跳过回溯，以及 11 个高频碰撞/移动/射击/呕吐 Hitbox 修复插件的热路径原生聚合与可靠单播音效通道 | [`docs/anne_fixes.md`](docs/anne_fixes.md) |
| **`anne_nextbot`** | `1.4.2` | `SurvivorBot::IsReachable` 空指针防崩、Steam 服务器详情节流、跳过 Bot 冗余 `PostClientActive` 扫描、NextBot 分兵种刷新调度、`PathFollower::Update` 唯一 Detour 与有界快照分发、C++ 路径前瞻与跳跃安全射线 | [`docs/anne_nextbot.md`](docs/anne_nextbot.md) |
| **`anne_spawn_accel`** | `1.7.3` | 后台双线程有向 Nav 路网图构建与缓存、多策略刷点候选快照、单次 `DropToGround` 落点安全与 O(1) 可见性快筛、0.2s 双缓冲每生还者反向路网距离场、零射线伏击选点与动态战术代价 A* | [`docs/anne_spawn_accel.md`](docs/anne_spawn_accel.md) |
| **`actions`（定制版）** | `3.7.6-anne.2` | 开启 `INCLUDE_ACTIONS_CONSTRUCTOR`，修复上游 `3.7.6` 中 `ClearUserData` 残留、重复释放与嵌套回调重入导致的链表迭代器失效崩溃，支撑 7 大特感 AI 插件运行 | [`extensions/actions/README.md`](extensions/actions/README.md) |

---

## 仓库目录结构与开发编译

```text
CompetitiveWithAnne/
├── addons/sourcemod/
│   ├── extensions/                 # 自研与第三方原生扩展 (.so / .dll / .autoload)
│   ├── gamedata/                   # 引擎签名、偏移与虚表 GameData
│   ├── configs/                    # matchmodes.txt、core.cfg 等核心配置
│   ├── translations/               # 多语言翻译短语文件
│   ├── plugins/                    # 运行时已编译插件 (.smx)
│   │   ├── fixes/                  # 全模式通用底层修复插件
│   │   ├── optional/               # 通用对抗与模式按需加载插件
│   │   │   └── AnneHappy/          # Anne 专属特感 AI、刷特控制、投票及 ai_versions/ 归档
│   │   ├── extend/                 # 积分、RPG、帽子、HUD、SourceBans++ 等常驻扩展插件
│   │   ├── duoren/                 # 多人生还者相关组件
│   │   └── disabled/               # 默认不自动加载的备用构建与测试插件（切勿整目录加载）
│   └── scripting/                  # SourcePawn 源码 (.sp / .inc)，与 plugins/ 相对路径 1:1 镜像
│       ├── sourcemod/              # SourceMod 官方基础插件源码
│       └── archive/AnneHappy/      # 冻结的历史月份特感 AI 与刷特归档源码
├── cfg/
│   ├── server.cfg                  # 服务端主配置（Tickrate、网络速率、mv_maxplayers）
│   ├── generalfixes.cfg            # 所有模式共享加载的修复插件列表
│   ├── sharedplugins.cfg           # 所有模式共享加载的扩展插件列表
│   ├── protectedplugins.cfg        # plugin_manager 跨模式常驻保护列表
│   ├── cfgogl/                     # 各模式独立目录（confogl.cfg / shared_cvars.cfg / shared_settings.cfg）
│   ├── stripper/                   # Stripper 地图实体修改（zonemod / zonemod_anne 等）
│   ├── vote/                       # 游戏内 !vote 武器、人数、特感 AI 版本等投票预设
│   └── mixmap/                     # 混图池配置
├── extensions/                     # anne_fixes / anne_nextbot / anne_spawn_accel C++ 源码与 actions 补丁
├── maps/anne_nav/                  # 定制地图 Nav 路网覆盖文件
├── scripts/
│   ├── vscripts/nav_fixes/         # VScript 地图 Nav 动态修复脚本
│   ├── spcomp-docker.sh            # SourcePawn 容器化 / 远程 Linux 编译脚本
│   └── check_*.py / test_*.py      # 仓库策略门禁、Stripper 审计与回归测试套件
├── database.sql                    # MySQL 最新完整表结构基线（chat 与 l4d2stats 库）
└── docs/                           # 架构文档、数据库指南、命令索引、Tank 3D 演示与安装指南
```

### 编译插件与本地校验

1. **编译 SourcePawn 插件**：
   源码树 `addons/sourcemod/scripting/` 与 `addons/sourcemod/plugins/` 采用 **1:1 相对路径镜像**。使用 [`scripts/spcomp-docker.sh`](scripts/spcomp-docker.sh) 编译时，若省略输出路径，将自动写回对应的 `plugins/` 子目录（支持 `SPCOMP_BACKEND=docker` 本地容器编译或 `SPCOMP_BACKEND=ssh` 远程编译）：
   ```bash
   # 使用本地 Docker (ubuntu:22.04 amd64) 编译并自动输出到 plugins/ 对应位置
   SPCOMP_BACKEND=docker scripts/spcomp-docker.sh addons/sourcemod/scripting/optional/AnneHappy/infected_control.sp

   # 或显式指定输出路径
   SPCOMP_BACKEND=docker scripts/spcomp-docker.sh addons/sourcemod/scripting/extend/join.sp addons/sourcemod/plugins/extend/join.smx
   ```
2. **地图修改（Stripper `zonemod_anne`）与第三方地图 Nav 适配规范**：
   - **双轨镜像同步**：官方地图实体修改如在 `cfg/stripper/zonemod` 调整并同样适用于药役模式，须同步镜像至 `cfg/stripper/zonemod_anne`。
   - **全局过滤器展开**：修改 `cfg/stripper/zonemod_anne/global_filters.cfg` 后，须执行 `python3 scripts/stripper/expand_global_filters.py` 将全局过滤块展开同步到各地图配置。
   - **第三方地图阻挡与路网一致性**：在第三方地图 `cfg/stripper/zonemod_anne/maps/<map>.cfg` 中新增阻挡实体（如 `env_physics_blocker`、`env_player_blocker`、实体道具堵路或梯子/Nav 阻挡块）时，**必须同步配套 [`scripts/vscripts/nav_fixes/`](scripts/vscripts/nav_fixes/) 下的对应 Nav 修复脚本或 [`maps/anne_nav/`](maps/anne_nav/) 定制 `.nav`**，否则 `anne_spawn_accel` 有向 Nav 路网仍会将被封堵区域判定为可达刷点，导致特感卡死（该规则由 `scripts/check_stripper_anne.py` 自动强制校验）。
3. **运行仓库策略与回归检查**：
   修改插件、配置、翻译或 Stripper 规则后，请运行仓库统一策略校验脚本：
   ```bash
   python3 -B scripts/check_repo_policy.py --diff HEAD
   python3 -B scripts/check_infected_wave_timing.py
   ```
   > 注：凡涉及玩法、插件、配置或原生扩展改动，均须同步更新四语更新日志：`Update_log.md`、`Update_log.en.md`、`Update_log.ja.md` 与 `Update_log.ko.md`（由 `check_update_logs.py` 自动校验）。

### 其他常见注意事项
- **测试目录隔离**：正常部署切勿加载 `plugins/disabled/test` 下的任何插件（SourceMod 存在加载同子目录单插件时可能误加载目录内其余插件的已知问题）。
- **客户端 Mod（Addons）开关**：本包默认允许客户端使用本地 Mod；如需举办严格纯净的竞技对抗比赛，请在 `cfg/server.cfg` / `cfg/addonconfig.cfg` 中调整 `l4d2_addons_eclipse` 限制。
- **武器与回合统计特性**：小刀采用 TLS 更新前属性且仅在药役模式刷新，标准竞技对抗不刷小刀；AnneHappy 药役基于对抗地图与梯子/Nav 兼容机制运行，过关结算面板会保留整章累计统计（单回合详细伤害与 MVP 由 `survivor_mvp` 独立播报）。

---

## 文档导航

- **[原生扩展（Extensions）总览手册](docs/extensions.md)**
  - [`anne_fixes` 修复清单与可替代范围](docs/anne_fixes.md)
  - [`anne_nextbot` 调度、快照与引擎守护说明](docs/anne_nextbot.md)
  - [`anne_spawn_accel` 有向路网与刷点加速说明](docs/anne_spawn_accel.md)
  - [`actions` 定制补丁说明](extensions/actions/README.md)
- **[MySQL 数据库部署与 `anne_db` 连接中枢说明](docs/database.md)**
- **[插件命令索引（玩家 / 管理员 / 配置命令全表）](docs/plugin_commands.md)**
- **[Tank AI 3D 行为对照交互演示](docs/tank3d/README.md)**
- **[Linux 独立服务器从零搭建指南](docs/dedicated_server_install.md)**
- **多语言更新日志**：[简体中文](Update_log.md) · [English](Update_log.en.md) · [日本語](Update_log.ja.md) · [한국어](Update_log.ko.md)

---

## 相关配套项目

- **[Anne刷服器 (`fantasylidong/Anne-`)](https://github.com/fantasylidong/Anne-)**：跨平台（Windows / macOS / Linux）独立 L4D2 服务器查询与刷服客户端，支持 Steam Master Server、手动分组及 SourceBans 订阅源。
- **[Anne 资源仓库 (`fantasylidong/anne`)](https://github.com/fantasylidong/anne)**：存放构建 Release 整合包时自动合并的模型、音效与材质资源文件（`models/`、`sound/`、`materials/`）。

---

## 问题反馈（Issues）

发起 Issue 前请先完整阅读本 README 及相关扩展/命令文档。提交 Bug 反馈时请尽量提供：
1. 运行的模式配置名称（如 `annehappy`、`coop`、`zonemod` 等）与部署方式（完整包 / `nomysql` / 源码自编译）；
2. 服务端操作系统（Linux 发行版版本或 Windows）以及 `sm exts list` / `sm plugins list` 输出；
3. 清晰的复现步骤、`addons/sourcemod/logs/` 下的错误日志（`errors_*.log`）或 Accelerator 崩溃报告链接。

---

## 致谢（Credits）

### AnneHappy 核心与社区贡献
- **架构与长期维护**：morzlee（本项目创建者与维护者）
- **原 Anne 分支奠基**：Caibiiii、HoongDou、Moyu
- **核心玩法与技术贡献**：GlowingTree880（特感 AI 能力强化重要贡献）、umlka（战役/对抗兼容机制完美方案）、fdxx（多项高质量基础插件）
- **地图与配置调优**：Derpduck、morzlee、Easy
- **测试与问题反馈**：感谢所有 Anne 电信服及社区玩家在实战中提交的宝贵测试反馈与 Bug 报告！

### 竞技对抗基础平台与开源插件生态（`L4D2-Competitive-Rework` & AlliedModders）
- **基础框架与核心推进**：Sir（SirPlease）、Visor、Prodigysim、Confogl Team、AlliedModders LLC.、A1m`、Dr!fter、Forgetest、Jahze、Lux、Silvers、XutaxKamay
- **插件与扩展作者**：Accelerator74、Arti、AtomicStryker、Backwards、BHaType、Blade、Buster、Canadarox、CircleSquared、Darkid、DarkNoghri、Dcx、Devilesk、Die Teetasse、Disawar1、Don、Dragokas、Dr. Gregory House、Epilimic、Estoopi、Griffin、Harry Potter、Jacob、Luckylock、Madcap、Mr. Zero、Nielsen、Powerlord、Rena、Sheo、Spoon、Stabby、Step、Tabun、Target、TheTrick、V10、Vintik、VoiDeD、xoxo、$atanic $pirit
- **竞技地图重制**：Aiden、Derpduck、Mart

> 如果本项目使用了你的开源成果而遗漏了署名，深表歉意！请随时提交 Issue 告知你所贡献的插件、扩展或地图修改，我们会第一时间补上署名。
