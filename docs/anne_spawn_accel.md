# `anne_spawn_accel` 原生扩展说明：能力清单与替代边界

`anne_spawn_accel`（当前版本 `1.7.3`，源码位于 [`extensions/anne_spawn_accel/`](../extensions/anne_spawn_accel/)）是专为 Left 4 Dead 2 编写的 SourceMod 原生 C++ 空间计算与路网加速扩展，通过 `addons/sourcemod/extensions/anne_spawn_accel.autoload` 自动加载。

与 `anne_fixes` / `anne_nextbot` 不同，`anne_spawn_accel` **不安装引擎 Detour，也不直接替代任何独立的 `.smx` 修复插件**；它通过后台工作线程池（2 个工作线程，队列上限 32）和 C++ 引擎只读内存/射线访问，将原本在 SourcePawn 主线程上极易造成掉帧/卡顿的 Nav 路网搜索、刷点候选排序、落点安全检测与路网距离场选敌下沉为低开销原生接口。

---

## 一、`anne_spawn_accel` 到底解决了哪些问题

### 1. 有向 Nav 路网图构建、持久化缓存与动态 Nav 增量轮询

- **核心接口**：`AnneSpawn_NavGraphStart`、`AnneSpawn_NavGraphPump`、`AnneSpawn_NavGraphStop`、`AnneSpawn_NavGraphGetAreaCount`、`AnneSpawn_NavGraphGetEdgeCount`、`AnneSpawn_NavGraphGetDiagnostics`、`AnneSpawn_NavGraphCollectProgress` / `CollectProgressPage`。
- **底层机制**：在主线程通过 `TheNavAreas` 读取地图 Nav 拓扑、高度差、梯子连接、电梯与动态阻挡位（`CNavArea::BlockedBits`），在后台线程池完成有向图构建、坏 flow 补齐与磁盘缓存读写；支持动态电梯/门桥变化轮询（`warm=true` 时 `0.1s`，空闲自动降至 `1.0s`）。

### 2. 多策略后台刷点候选快照（替代主线程同步图遍历）

- **单目标候选**：`AnneSpawn_NavCandidatesPrepare` / `Collect`，后台反向搜索 `candidate -> targetNav` 有向可达区域并按全队最小距离过滤，分页按路径距离返回。
- **高台加权候选（V2）**：`AnneSpawn_NavCandidatesPrepareRanked` / `CollectRanked`，保持原始路径距离过滤范围不变，同时在范围内按高台系数 `rawDistance * highGroundDistanceScale` 排序，让高处突袭点自然靠前。
- **全队多源候选与满员排除**：`AnneSpawn_NavCandidatesPrepareTeam` / `CollectTeam` / `CollectTeamEx`，一次反向多源搜索构建全队距离场，按进度靠前优先顺序分页输出，并支持在不重建快照的情况下实时排除目标数已满的生还者（`excludedClients`）。
- **性能遥测**：`AnneSpawn_NavCandidatesGetPerf` / `ResetPerf` 导出构建耗时分位（P50/P95/P99/Max）、快照年龄、缓存命中与丢弃统计。

### 3. 单次落点安全与 O(1) 可见性快速判定

- **单次安全检测**：`AnneSpawn_TestPointSafety` / `AnneSpawn_TestPointSafetyEx`，在 C++ 中用 `IEngineTrace` 完成 `MASK_PLAYERSOLID` DropToGround Hull 扫掠（过滤 `CONTENTS_PLAYERCLIP` 与 `env_player_blocker`、限制最大落差 36u 并拦截深水区）、防卡模检测与基于共享生还者眼位快照（`AnneSpawn_SetSurvivorSnapshot`）的可见性判定，直接输出精确落点坐标。
- **O(1) 引擎全可见快筛**：`AnneSpawn_IsAreaCompletelyVisible(Address navArea)`，直接读取引擎 `TerrorNavArea::m_completeSurvivorVisibility`（并兼顾雾效安全回退），在发射线前 O(1) 淘汰必然暴露的候选区域。
- **批量数学与空间加速**：`AnneSpawn_ComputePointGeometry`、`AnneSpawn_ComputeGeometryBatch`（批量算最近生还眼距与扇区）、`AnneSpawn_SelectTopK`、`AnneSpawn_MapNearest2D`（2D 网格最近邻）、`AnneSpawn_PathExists` / `ClearPathCache`（带缓存的引擎 `NavAreaBuildPath` 包装）与 `AnneSpawn_NavGraphGetPathDistance`。

### 4. Phase 7：每生还者反向路网距离场与零射线战术选点 / 动态 A*

- **0.2s 后台双缓冲距离场**：`OnGameFrame` 每 `0.2s` 在后台刷新每名存活生还者的反向有向 Nav 距离场，主线程无锁 O(1) 查询：
  - `AnneSpawn_GetNavDistToSurvivor(fromEntity, survivorClient, outDist)`：查询考虑墙体、楼层、梯子与特感 Nav 阻挡的真实路网距离。
  - `AnneSpawn_PickNearestSurvivorByNav(infectedClient, candidates, numCandidates, outDist)`：在候选生还者中按真实路网距离而非直线距离选出最近目标。
- **零射线伏击/撤退选点**：`AnneSpawn_FindTacticalAmbushSpot`，解析 `.nav` 原生 `CNavArea::m_hidingSpots`（Linux `+0xCC`，缺失时回退中心点），结合 `m_completeSurvivorVisibility`、高台偏好与 35° 准星锥规避，无需运行时射线即可选出伏击/撤退点。
- **动态战术代价 A* 路点**：`AnneSpawn_ComputeTacticalWaypoint`，在内存 NavGraph 上实时规划绕火（活体火区 `+5000` 惩罚）、绕视野/绕 35° 准星锥（`×2.5..×4.0` 侧翼代价）与偏好高台速降（`×0.65`）的战术路点。

---

## 二、可以替代什么？调用方与降级边界

### 核心结论

- **不能替代任何完整 `.smx` 插件**：`anne_spawn_accel` 本身没有玩法事件、刷特节奏或 ConVar 业务控制，它只提供 C++ 原生计算后端。
- **它替代的是各核心插件内部高开销的 SourcePawn 算力路径**，并且全部接入插件均使用 `MarkNativeAsOptional` 做了可选兼容——若未安装扩展或关闭开关，插件可自动降级回原 SourcePawn 路径（性能下降，功能不崩溃）：

| 调用插件 | `anne_spawn_accel` 替代的 SP 昂贵路径 | 缺失扩展时的回退行为 |
| --- | --- | --- |
| `optional/AnneHappy/infected_control.smx`（及 `26-08` 归档版） | 替代主线程 Nav 图距离查询、全队候选点排序、批量几何/TopK 评分以及落点安全射线（由 `inf_spawn_accel_native_safety` 控制，Anne 模式默认启用 `1`）。 | 回退到 SP 刷点候选遍历、SP Trace 落点检测与 Director 兜底。 |
| `optional/AnneHappy/l4d2_Anne_stuck_tank_teleport.smx` | 替代单帧 144~336 个候选点的同步 SP Trace + A* 暴搜，改用 `SetSurvivorSnapshot` + `IsAreaCompletelyVisible` + `TestPointSafetyEx` + `PathExists` 配合跨帧切片状态机。 | 自动回退到 SP 切片 Trace 与 `L4D2_NavAreaBuildPath`。 |
| `optional/AnneHappy/l4d_target_override.smx` | 替代传统直线欧氏距离选敌，改用 `GetNavDistToSurvivor` / `PickNearestSurvivorByNav` 做 O(1) 真实路网有向距离选敌（解决隔墙/上下楼误判最近目标）。 | 自动回退到直线距离选敌。 |
| `optional/AnneHappy/ai_tank3.smx`（`hit_prop.inc` / `actions_reflex.inc`） | 使用 `NavGraphGetPathDistance` / `PathExists` 快速评估 Tank 打铁与绕障是否顺路可达。 | 回退到直线距离/基础可达判断。 |
| `optional/AnneHappy/anne_navgraph_export.sp` & `disabled/test/anne_nav_wave_matrix.sp` | 用于离线导出/测试有向 Nav 图与 12 特刷波指标。 | 仅测试/导出工具使用，正常对局不加载。 |

---

## 三、诊断与构建说明

- 唯一的 ConVar 是 `anne_spawn_accel_nav_attr_filter`（默认 `1`）：从刷点候选中剔除蹲伏、跳跃、Tank 专用和小僵尸专用 Nav 区域。`0` 恢复 1.6.0 之前的候选范围，供 26-8月归档版本使用。
- 所有 Anne 版本共用本扩展。以后改动刷点候选或落点规则必须带开关，并在归档版本里关闭；`scripts/check_anne_ai_archive.py` 会校验。
- 本扩展没有控制台命令，运行状态通过调用方插件日志/命令查看（如 `infected_control` 的 `sm_spawnperf`、`[SpawnPerf][Graph]` 日志，或 `sm exts info` 核对版本 `1.7.3`）。
- **Linux 构建与部署注意**：Linux `.so` 必须静态链接 `-static-libgcc` 与 `-static-libstdc++`（已在 `AMBuilder` 配置），避免动态依赖新 `GCC_*`/`GLIBCXX_*` 符号在 Valve 自带旧 `bin/libgcc_s.so.1` 下 `dlopen` 失败；替换 `.so` 后须重启 SRCDS 容器并用 `sm exts info` 核对实际加载版本号。
- **单元测试**：[`extensions/anne_spawn_accel/tests/nav_graph_test.cpp`](../extensions/anne_spawn_accel/tests/nav_graph_test.cpp) 覆盖有向图构建、距离场与战术 A* 逻辑。
- **相关文件**：
  - 源码：[`extensions/anne_spawn_accel/`](../extensions/anne_spawn_accel/)
  - Gamedata：[`addons/sourcemod/gamedata/anne_spawn_accel.games.txt`](../addons/sourcemod/gamedata/anne_spawn_accel.games.txt)
  - 头文件：[`addons/sourcemod/scripting/include/anne_spawn_accel.inc`](../addons/sourcemod/scripting/include/anne_spawn_accel.inc)
  - CI 构建：[`.github/workflows/build-anne-nextbot-extension.yml`](../.github/workflows/build-anne-nextbot-extension.yml)
