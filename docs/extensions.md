# 原生扩展（Extensions）总览手册

本仓库在 `addons/sourcemod/extensions/` 中随包集成了 **Anne 自研三大原生扩展**、**Anne 定制补丁版 `actions`**，以及多个第三方修复与基础设施扩展。本文集中说明每个扩展**修了什么 / 做什么、被哪些插件依赖、能否替代或移除**。

---

## 一、Anne 自研三大原生扩展（源码均在本仓库 `extensions/` 维护）

三者均带 `.autoload` 自加载文件，并由 [`.github/workflows/build-anne-nextbot-extension.yml`](../.github/workflows/build-anne-nextbot-extension.yml) 统一产出 Linux `.so` 与 Windows `.dll`：

| 扩展 | 版本 | 核心职责与修复内容 | 能否替代原插件 | 详细文档 |
| --- | --- | --- | --- | --- |
| **`anne_fixes`** | `1.5.2` | **8 项引擎层独立修复**（Linux `COM_ParseLine` UTF-8 中文注释防截断、`FindPicker*` 空指针防崩、`SendServerInfo` 基线分批防溢出、电锯 `Drop` 悬垂玩家指针防护、`ProcessMovement` 碰撞缓存跨阶段防护、推击队友转发解救 Jockey、100-tick 点按推击滞后补偿延续、飞扑特感推击跳过滞后补偿倒回）+ **M1** 6 条 `PassServerEntityFilter` 碰撞规则聚合 + **M2** 火箭跳/开火位置/堵梯 + **M3** 呕吐 Hitbox + **可靠单播音效通道** | 8 项引擎层修复加载即生效（无需 `.smx`）；11 个伴生修复插件的热路径已原生接管，**当前均须保留 `.smx`** 以按模式激活或提供配置/内存补丁 | [`docs/anne_fixes.md`](anne_fixes.md) |
| **`anne_nextbot`** | `1.4.1` | **3 项独立引擎守护**（`SurvivorBot::IsReachable` 空指针防崩、`SendUpdatedServerDetails` 1.5s 合并节流、跳过 Bot 冗余 `PostClientActive` 扫描）+ **NextBot 分兵种刷新调度** + **`PathFollower::Update` 唯一 Detour 与有界快照 Broker** + **C++ 路径前瞻与跳跃安全射线** | **Linux 下可完全独立替代 `duoren/IsReachable_Detour.smx`**（默认常驻不依赖注册）；`l4d2_npc_manager.smx` 与各特感 AI 插件仍须保留负责 ConVar 与业务决策 | [`docs/anne_nextbot.md`](anne_nextbot.md) |
| **`anne_spawn_accel`** | `1.7.3` | 后台 2 线程有向 Nav 路网图构建与缓存、单目标/高台/全队/排除满员目标的刷点候选快照、单次 DropToGround 落点安全与 O(1) 可见性快筛、批量几何/TopK/路径缓存、**0.2s 双缓冲每生还者反向路网距离场**与**零射线伏击选点 / 动态战术代价 A*** | 纯算力/Native 加速扩展，**不替代完整 `.smx`**；为 `infected_control`、`l4d2_Anne_stuck_tank_teleport`、`l4d_target_override`、`ai_tank3` 替代主线程昂贵 SP 算力路径，缺扩展自动降级 | [`docs/anne_spawn_accel.md`](anne_spawn_accel.md) |

---

## 二、Anne 定制补丁版第三方扩展

| 扩展 | 版本 / 补丁 | 修复与增强内容 | 依赖插件 / 能否移除 | 详细文档 |
| --- | --- | --- | --- | --- |
| **`actions.ext`**（`.autoload`） | `3.7.6-anne.2`（[`actions-3.7.6-anne.2.patch`](../extensions/actions/actions-3.7.6-anne.2.patch)） | 开启 `INCLUDE_ACTIONS_CONSTRUCTOR` 支持自定义 Behavior Action；修复 `ClearUserData` 残留、重复释放/Pending 悬垂、嵌套回调重入导致监听者链表迭代器失效崩溃；兼容 Linux Clang 并注入 SHA-1 Build-ID | **不能移除，且 Linux 勿回退未打补丁上游版**。被 7 个特感 AI 插件（`ai_tank3`/`ai_charger3`/`ai_boomer_3`/`ai_spitter_3`/`ai_smoker3`/`ai_hunter_2`/`ai_jockey_2`）以及 `l4d_fix_common_shove`、`l4d2_block_bot_pills`、`l4d2_witch_pursuit_manager` 依赖 | [`extensions/actions/README.md`](../extensions/actions/README.md) |

---

## 三、随包第三方引擎修复 / 崩溃诊断扩展（`.autoload`）

以下扩展均自动加载，直接修复 L4D2 引擎层崩溃或负责崩溃转储，**均不应随意删除**：

| 扩展 | 作用与修复内容 | 备注 |
| --- | --- | --- |
| **`accelerator.ext`**（Linux） | Breakpad 进程内崩溃捕获扩展，在 SRCDS 段错误时生成 `minidump.dmp` 与堆栈签名，并按 `addons/sourcemod/configs/core.cfg` 上传至崩溃收集平台 | 仓库 `core.cfg` 默认指向 Anne 私有接口，社区自行部署请按 `README` 改回 `crash.limetech.org` |
| **`cutlrbtreefix.ext`**（`0.3.2`，Linux） | 修复 Valve 引擎 `CUtlRBTree` 在大量实体/定时器/网络表变动时可能触发的越界与崩溃 | 仅 Linux；上游 L4D2 通用引擎稳定性修复 |
| **`impactfix.ext`**（Linux / Windows） | 修复引擎物理碰撞/命中（Impact）相关的已知崩溃问题 | 引擎层独立修复，无配套 `.smx` |
| **`l4d2_resolve_collision_fix.ext`**（Linux / Windows） | 修复 L4D2 `ResolvePlayerCollision` 玩家碰撞解算引发的引擎崩溃或异常卡死 | 引擎层独立修复，无配套 `.smx` |

---

## 四、随包第三方能力与基础设施扩展

| 扩展 | 作用 | 主要依赖插件（本仓库活跃使用） | 能否移除 |
| --- | --- | --- | --- |
| **`dhooks.ext`** | 动态 Detour 与虚表 Hook（SourceMod 1.12 集成版） | `left4dhooks` 及大量 `fixes/`、`optional/`、`duoren/` 插件（含 `anne_fixes`/`anne_nextbot` 回退路径） | **不能** |
| **`sourcescramble.ext`**（`0.8.2.2`） | 基于 GameData 的引擎/服务端二进制内存补丁与内存分配 | `l4d2_clientprintf_disconnect_fix`、`zombie_spawn_fix`、`l4d_fix_punch_block`、`l4d_tongue_block_fix`、`l4d2_spit_spread_patch`、`charger_collision_patch` 等 | **不能** |
| **`collisionhook.ext`** | 拦截 `PassServerEntityFilter` 并向 SP 暴露 `CH_PassFilter` Forward | 6 个 M1 碰撞修复插件（编译依赖及 `anne_fixes_passfilter 0` 回退，及第三方 `CH_PassFilter` 监听者） | **不能** |
| **`builtinvotes.ext`**（`0.8.1`） | 提供 L4D2 原生风格投票面板（F1/F2）接口 | 15 个投票相关插件（`match_vote`、`l4d2_map_vote`、`slots_vote`、`l4d_boss_vote`、`vote` 等） | **不能** |
| **`sendproxy.ext`**（Linux） | 按客户端定制网络表属性（`SendProp`）下发值 | `extend/l4d2_scripted_hud.sp`（按玩家文本行数定制 HUD 高度）、`extend/l4d_random_beam_item.sp`（按玩家开关/定制光束，缺失时降级） | 若需保留个性化 HUD/光束则**不能** |
| **`sendtable.ext`**（Linux / Windows） | 修改网络表 `SendProp` 位宽与属性定义 | `l4d2_ammo_bit_widener_ext.sp`（将 `m_iAmmo` 10→16 位、`m_iClip1` 8→16 位，支持 HUD 显示 >1023 备弹与 >255 弹匣） | 若需大备弹/弹匣 HUD 显示则**不能** |
| **`SteamWorks.ext`**（Linux） | 提供 HTTP 请求、Steam 组/游戏状态查询与网络辅助接口 | `extend/join.sp`、`extend/hextags.sp`、`extend/updater.sp`、`extend/l4d_player_count_unload_mode.sp`、`optional/AnneHappy/text.sp`、`optional/network_quality_hint.sp` | **不能** |
| **`rip.ext`**（`1.3.2`，Linux） | REST in Pawn（异步 HTTP/JSON 客户端） | `extend/veterans.sp` | 若启用 `veterans.smx` 则**不能** |
| **`updater.ext`** / **`webternet.ext`** | 旧版自动更新与底层 HTTP 传输支持 | 与 `extend/updater.sp` 及 `join` 更新通道配套 | 视是否启用在线更新插件而定 |
| **`socket.ext`**（Linux） | 通用 TCP/UDP Socket 扩展（遗留兼容随包保留） | 当前非 `archive/`/`disabled/` 活跃源码中无直接 `#include <socket>` | 若无外部自定义插件使用，属可选冗余 |

> **SourceMod 官方内置基础扩展**（随 SourceMod `1.12.0.7263` 附带，均属基础依赖，不可删除）：`bintools.ext`、`clientprefs.ext`、`dbi.mysql.ext`、`dbi.pgsql.ext`、`dbi.sqlite.ext`、`geoip.ext`、`regex.ext`、`sdkhooks.ext`、`sdktools.ext`、`topmenus.ext`。

---

## 五、Linux 生产部署与排障通用注意

1. **静态链接运行库**：Valve L4D2 Linux 服务端自带较老的 `bin/libgcc_s.so.1` 与 `libstdc++.so.6`。自行编译或更新 `anne_fixes` / `anne_nextbot` / `anne_spawn_accel` / `actions` 时务必保留 `-static-libgcc -static-libstdc++`（已写入各自 `AMBuilder`），否则 `dlopen` 会因缺少 `GCC_*`/`GLIBCXX_*` 符号静默失败。
2. **更换 `.so` 必须重启进程**：Linux 下 `sm exts unload` / `load` 可能复用进程已映射的旧共享库，更新扩展二进制后请重启 SRCDS 容器并用 `sm exts list`、`sm exts info`、`sm_anne_fixes_status`、`sm_anne_nextbot_status` 核对实际加载版本号与补丁/Detour 激活状态。
3. **快速隔离排障**：`anne_fixes` 与 `anne_nextbot` 的所有核心模块均配有独立 ConVar（默认 `1`），线上定位疑难问题时可先通过 RCON 热切对应 ConVar 为 `0` 观察回退表现，无需立即删除扩展二进制。
