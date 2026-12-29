# `anne_nextbot` 原生扩展说明：修复清单与可替代范围

`anne_nextbot`（当前版本 `1.4.2`，源码位于 [`extensions/anne_nextbot/`](../extensions/anne_nextbot/)）是专为 Left 4 Dead 2 编写的 SourceMod 原生 C++ 扩展，通过 `addons/sourcemod/extensions/anne_nextbot.autoload` 自动加载。

它把 NextBot 分兵种刷新调度、`PathFollower` 路径快照分发、路径安全射线检测以及 3 项引擎/服务端高频崩溃与卡顿守护收拢到 C++ 层，彻底消除多插件重复挂同一 Detour 和高频跨虚拟机调用开销。

---

## 一、`anne_nextbot` 到底修了/做了哪些东西

### 1. 引擎与服务端独立守护（默认常驻，不依赖任何 `.smx`）

| 能力 | 开关 ConVar（默认 `1`） | 底层 Detour | 解决的具体问题 | 平台 |
| --- | --- | --- | --- | --- |
| **`SurvivorBot::IsReachable` 空指针防崩** | `anne_nextbot_isreachable_fix` | `server_srv.so!SurvivorBot::IsReachable(CBaseEntity*)` | 修复 Valve 引擎经典崩溃（Source-1-Games #3432）：生还者 Bot 在解析已失效句柄后将 `NULL` 实体指针传入 `SurvivorBot::IsReachable` 触发空指针段错误。扩展在入口直接拦截 `!entity` 返回 `false`。 | Linux |
| **Steam 服务器详情上报合并节流** | `anne_nextbot_throttle_server_details` | `engine_srv.so!CSteam3Server::SendUpdatedServerDetails()` | 高特感/多 Bot 频繁生成与踢出时，引擎每变动一次就触发 `SendUpdatedServerDetails`，引起不必要的 Steam 详情打包与主线程尖峰。扩展使用 `1.5s` dirty-flag 节流合并冗余调用，同时对**真人人数变化和换图** 0 延迟立即放行，保证 A2S_INFO 与在线人数实时准确。 | Linux |
| **跳过 Bot 冗余 `PostClientActive` 全实体扫描** | `anne_nextbot_skip_bot_postclientactive` | `server_srv.so!CServerGameClients::ClientActive` + `EndRestoreEntities` | 开图首次预热完成（`mapPrimed`）后，对已双确认的 FakeClient（特感/生还 Bot）在 `ClientActive` 窗口内临时屏蔽重复的全图实体 `PostClientActive` 遍历，降低连续刷特时的单帧卡顿。 | Linux |

### 2. NextBot 分类型刷新频率调度（原生替代高频 DHooks）

- **底层 Detour**：`NextBotManager::Register`、`NextBotManager::UnRegister`、`NextBotManager::ShouldUpdate`（Linux & Windows 均支持；仅在 `AnneNextBot_Configure(true, ...)` 启用后动态激活）。
- **解决的问题**：维护内部 Bot 指针与兵种缓存，按兵种独立间隔（Common、Smoker、Boomer、Hunter、Spitter、Jockey、Charger、Witch、Tank、SurvivorBot）在 C++ 侧拦截 `ShouldUpdate` 决定本 tick 是否跳过更新，避免每帧对每个 AI 实体做 SourcePawn DHooks 回调与句柄/类名查询。

### 3. `PathFollower::Update` 唯一 Detour 与有界路径快照 Broker

- **底层 Detour**：`PathFollower::Update(INextBot*)`（仅在有消费者注册 `AnneNextBot_SetPathConsumer` 时激活）。
- **解决的问题**：
  - 统一作为全服**唯一的 `PathFollower::Update` Detour**，防止多个特感 AI 插件互相套娃挂同一个 Detour 或冲突。
  - 在 C++ 侧将 `PathFollower` 路径段安全复制到有界值快照（包含 `navArea`、`traverseType`、`goal[3]`、`segmentType`、`pathForward[3]`、`length`、`distanceFromStart`），再通过 7 个分兵种 Forward（`AnneNextBot_OnTankPathSnapshotUpdated` 等）通知对应 AI 插件，SourcePawn 侧不再直接持有或解引用脆弱的 `PathFollower`/`PathSegment` 裸指针；同时为 `26-07` 归档 Tank / Charger AI 按需兼容触发旧版双参数回调（`AnneNextBot_OnTankPathFollowerUpdate`、`AICharger3_OnPathFollowerUpdate`）。
  - 提供 `AnneNextBot_SetPathGoal` / `AnneNextBot_InvalidatePath`（仅允许在对应快照更新 Forward 内安全写回路径目标或失效路径）。

### 4. 原生 C++ 路径前瞻与跳跃安全射线检测

- **提供 Native**：`AnneNextBot_GetLookAheadGoal`、`AnneNextBot_IsJumpRouteSafe`。
- **解决的问题**：把特感连跳/绕障时的多步路径前瞻目标选取、落点地面探测（带有限值检查、速度/滞空钳制与 64 次采样上限保护）和视线夹角判定全部下沉到 C++ 直接调用 `IEngineTrace`，消除 SourcePawn 侧高频 `TR_TraceRayFilter` 回调开销。

---

## 二、可以替代哪些东西？不能直接删什么？

### A. Linux 环境下已完全独立替代（默认常驻，不依赖原插件注册）

1. **`duoren/IsReachable_Detour.smx`（Linux 端）**：
   - `anne_nextbot_isreachable_fix` 启动即生效且**不依赖 `IsReachable_Detour.smx` 注册**。
   - 现行 `duoren/IsReachable_Detour.sp` 检测到 `AnneNextBot_IsReachableFixActive() == true` 时会自动卸下自身 DHooks Detour（零开销），仅在热切 `anne_nextbot_isreachable_fix 0` 或未加载 `anne_nextbot` 时作为回退兜底。
   - 结论：**纯 Linux 环境且始终启用 `anne_nextbot` 时可完全替代该插件**；如需保留热切回退能力，继续保留即可（运行期无性能损耗）。
2. **任何针对 Steam `SendUpdatedServerDetails` 刷特节流或 Bot `ClientActive` 卡顿的独立补丁插件**：均已由扩展原生内置，无需额外安装同类插件。

### B. 仅接管高频热路径，原 `.smx` **仍须保留，不能直接删除**

| 插件 / 模块 | `anne_nextbot` 替代的部分 | 原插件仍承担的不可替代职责 |
| --- | --- | --- |
| `optional/AnneHappy/l4d2_npc_manager.smx` | 全部高频 DHooks Detour（`NextBotManager::Register` / `UnRegister` / `ShouldUpdate`） | 仍负责 11 个配置 ConVar（`nb_uf_onoff`、`nb_uf_Common`、各特感与 `nb_uf_sb` 等），并在加载或 ConVar 变更时通过 `AnneNextBot_Configure` 下发给扩展；同时在卸载时关闭原生调度器并在无扩展时回退 DHooks。 |
| `optional/AnneHappy/ai_tank3.sp`、`ai_charger3`、`ai_boomer_3.sp`、`ai_spitter_3.sp`、`ai_path_movement.inc`（及 26-07 / 26-08 归档版） | 各自的 `PathFollower::Update` Detour、裸路径段内存读取与跳跃安全射线探测 | 仍负责各自的全部特感 AI 决策、技能释放、连跳控制与业务 ConVar；扩展只提供路径快照与射线算力。 |

---

## 三、ConVar、接口与诊断命令

| ConVar / 命令 | 默认值 | 说明 |
| --- | --- | --- |
| `anne_nextbot_isreachable_fix` | `1` | 启用 C++ 版 `SurvivorBot::IsReachable` 空指针防护（`0` 时 `IsReachable_Detour.smx` 自动切回 DHooks 兜底）。 |
| `anne_nextbot_throttle_server_details` | `1` | 合并 Bot 变动引起的 `CSteam3Server::SendUpdatedServerDetails` 频繁调用（真人与换图立即放行）。 |
| `anne_nextbot_skip_bot_postclientactive` | `1` | 地图预热完成后，跳过已确认 FakeClient 的冗余全实体 `PostClientActive` 扫描。 |
| `sm_anne_nextbot_status` | 控制台命令 | 输出调度器命中/节流次数、7 类特感 `PathFollower` 消费者状态与延迟、3 项引擎守护激活/拦截统计以及原生路径前瞻/跳跃检测统计。 |

---

## 四、文件清单与构建

- 扩展源码：[`extensions/anne_nextbot/`](../extensions/anne_nextbot/)
- 签名与虚表偏移：[`addons/sourcemod/gamedata/anne_nextbot.games.txt`](../addons/sourcemod/gamedata/anne_nextbot.games.txt)
- SourcePawn 头文件：[`addons/sourcemod/scripting/include/anne_nextbot.inc`](../addons/sourcemod/scripting/include/anne_nextbot.inc)
- 运行时产物：`addons/sourcemod/extensions/anne_nextbot.{autoload,ext.2.l4d2.so,ext.2.l4d2.dll}`
- CI 构建：[`.github/workflows/build-anne-nextbot-extension.yml`](../.github/workflows/build-anne-nextbot-extension.yml)
