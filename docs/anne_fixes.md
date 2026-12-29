# `anne_fixes` 原生扩展说明：修复清单与可替代范围

`anne_fixes`（当前版本 `1.5.2`，源码位于 [`extensions/anne_fixes/`](../extensions/anne_fixes/)）是专为 Left 4 Dead 2 编写的 SourceMod 原生 C++ 扩展，通过 `addons/sourcemod/extensions/anne_fixes.autoload` 在服务端启动最早期自动加载，不随 `sm plugins unload_all` 或模式切换卸载。

它的职责分成**两大类**：

1. **独立引擎层根治补丁**：扩展加载即生效，**不依赖任何 `.smx` 插件**。
2. **高频热路径原生聚合与可靠通道**：把 11 个常用修复/功能插件里高频跨 C++→SourcePawn 边界的碰撞过滤、移动、射击、Hitbox 和不可靠音效发送收拢到原生 C++ 中，并通过 ConVar 支持运行期热切换回退到原插件。

> [!IMPORTANT]
> **切勿盲目删除伴生 `.smx` 插件**：除「引擎层独立修复」外，M1 / M2 / M3 各模块采用**按伴生插件注册激活**机制（由对应 `.smx` 调用 `AnneFixes_SetPassFilterRule` / `AnneFixes_SetModulePlugin` 注册后才生效，插件卸载或暂停即自动关闭）。具体哪些能力可直接替代、哪些插件仍必须保留加载，见下方[第二节](#二可以替代哪些东西不能直接删什么)。

---

## 一、`anne_fixes` 到底修了哪些东西

### 1. 引擎层独立修复（默认常驻，不依赖任何 `.smx`）

| 能力 | 开关 ConVar（默认 `1`） | 底层挂钩 / 补丁点 | 修复的具体问题 | 平台 |
| --- | --- | --- | --- | --- |
| **CFG UTF-8 中文注释防截断** | `anne_fixes_cfg_utf8_fix` | `engine_srv.so!COM_ParseLine` 4 字节原地补丁（4 处 `movsbl` `0F BE` → `movzbl` `0F B6`，启动时校验 30 字节锚点，热切 `0` 或卸载时还原） | Linux x86 上 `char` 为有符号类型，`COM_ParseLine()` 遇到 UTF-8 中文/全角标点字节（`0x80..0xFF`，转为负数 `< ' '`）会把当前行截断并吞掉后续中文，导致 `//` 注释后面的英文词被当成独立控制台命令执行（典型现象：控制台刷大量 `Unknown command`、`global_chat.cfg` 注释触发 `Usage: kick < name >`、`shared_settings.cfg` 注释里的 `Jockey` 在 `sv_cheats 1` 下直接触发空指针段错误）。 | Linux |
| **控制台 Picker 命令空指针防护** | `anne_fixes_picker_null_guard` | `server_srv.so` 静态 Detour：`FindPickerEntityClass`、`FindPickerEntity`、`FindEntityClassForward` | L4D2 原生调试/作弊命令（如 `jockey`、`jockeyme` 等）在服务端控制台、`.cfg` 或 RCON 中执行时 `UTIL_GetCommandClient()` 返回 `NULL`，未判空即传入 `FindPickerEntityClass` / `FindPickerEntity` → `CBasePlayer::EyeVectors` 引发 `SIGSEGV (0x00000000)`。扩展在入口拦截 `pPlayer == nullptr` 直接返回 `nullptr`，防止空指针崩溃。 | Linux |
| **SendServerInfo 基线分批发送** | `anne_fixes_serverinfo_split` | `engine_srv.so` Detour：`CBaseClient::SendServerInfo`、`SVC_CreateStringTable::WriteToBuffer` + `CNetChan::CreateFragmentsFromBuffer` | 原版 `CBaseClient::SendServerInfo()` 将全部网络字符串表基线塞入同一个 `228,000 B`（`NET_MAX_PAYLOAD`）`bf_write` 缓冲区；当三方图缺失 `stringtable_dictionary.dct`（如 `l4d2_ic_2_1`、`l4d2_ic2_2`、`PR2_Park_F`）或 `c5m1_waterfront_sndscape` 导致写到 `Scenes` 表时总字节超限，引擎触发 `Host_Error("Overflow error writing string table baseline Scenes")` 炸服。扩展在即将超限前（保留 4 KB 给尾部表与 `NET_SignonState`）先将已写内容刷入 `CNetChan` 有序可靠分片队列 `FRAG_NORMAL_STREAM` 并复用缓冲区，保持原版客户端 100% 兼容且不再触发基线溢出崩溃。 | Linux |
| **电锯掉落悬垂玩家指针防护** | `anne_fixes_chainsaw_drop_guard` | `server_srv.so` Detour：`CChainsaw::Drop` + `CChainsaw::UpdateOwnerAndViewmodel` | 原版 `CChainsaw` 将持有人缓存在裸指针 `m_pPlayer`（`+0x1804`），只在 `Deploy`/`PrimaryAttack`/`Holster` 调用 `UpdateOwnerAndViewmodel()` 刷新，而在 `CChainsaw::Drop()` 入口遗漏刷新（且掉落后刻意保留 `m_pPlayer`，供 `CChainsaw::ItemPostFrame()` 燃料耗尽路径在 `DropWeapon()` 后继续调用 `GiveNamedItem("weapon_pistol")` 与 `SwitchToNextBestWeapon`）；当前任持有人丢下电锯后退服或临时 Bot 被销毁释放，后续生还者/AI Bot 在手持主武器状态下拾取该电锯但未切出（如 `l4d2_pickup.smx` 阻止自动切副武器），再次丢弃该电锯时 `CChainsaw::Drop()` 会对悬垂的旧 `m_pPlayer` 调用 `RumbleEffect` 引发虚表/野指针 `SIGSEGV`。扩展仅在 `Drop` 前通过安全 `m_hOwner` 句柄调用 `UpdateOwnerAndViewmodel()` 同步当前有效主人（不在 `Drop` 后清零，避免破坏燃料耗尽路径）。 | Linux |
| **移动碰撞缓存跨阶段悬垂指针防护** | `anne_fixes_tracelist_guard` | `server_srv.so` Detour：`CGameMovement::ProcessMovement` + `CTerrorGameMovement::UnblockPusher` | 原版 `CGameMovement::SetupMovementBounds()` 将移动玩家周边的实体裸指针 `IHandleEntity*` 缓存在全局单例 `m_pTraceListData`（`+0x7cc`），但 `ProcessMovement()` 退出时未调用 `Reset()`；若后续 `Physics_RunThinkFunctions` 中该包围盒内的实体被销毁释放，旋转门/移动实体执行 `PerformRotatePush -> CTerrorGameMovement::UnblockPusher -> GameMovementTraceHull` 时会因命中残留包围盒而直接遍历含已释放裸指针的旧列表引发 `SIGSEGV / SEGV_ACCERR`。扩展在 `ProcessMovement` 退出时立即 `Reset()` 清空缓存列表，并在 `UnblockPusher` 期间临时屏蔽 `m_pTraceListData` 强制走实时射线追踪（同时保持嵌套 Bot 推门的外层缓存完整）。 | Linux |
| **推击队友转发解救 Jockey** | `anne_fixes_jockey_shove_rescue` | `CTerrorWeapon::OnHit` + `CTerrorWeapon::TestSwingCollision` Detour | 原版 `CTerrorWeapon::OnHit` 在检查 `z_gun_survivor_friend_push` 前仅转发了 `m_tongueOwner`/`m_pounceAttacker`/`m_pummelAttacker`，遗漏 `m_jockeyAttacker`（被放在 `z_gun_survivor_friend_push 0` 提前返回之后，且只调 `OnShovedBySurvivor` 而跳过 `OnStunned -> OnRideEnded`）；同时 `TestSwingCollision` 在队友腾空（`GetGroundEntity() == NULL`）或偏离准星超 `18.2°`（`dot < 0.95`）时跳过 `OnHit`，而 `CBaseBeltItem::OnHit`（药丸/肾上腺素）遇队友直接返回 `false`。扩展在 `OnHit` 与 `TestSwingCollision` 双层补齐 `m_jockeyAttacker` 转发，并通过虚表调用 `weapon->OnHit(tr, vecDir, true)` 完整触发 `OnStunned -> OnRideEnded`、`OnShovedBySurvivor` 与所有插件转发，且不改变原 `z_gun_survivor_friend_push 0` 规则或推击扫掠中止返回值。 | Linux / Windows |
| **100-tick 点按右键推击滞后补偿延续** | `anne_fixes_shove_lagcomp` | `CTerrorWeapon::DoSwing` + `CTerrorPlayer::WantsLagCompensationOnEntity` Detour | 原版 `WantsLagCompensationOnEntity` 在玩家松开攻击/右键后仅凭硬编码的 `5 ticks` 窗口放行滞后补偿；在 100-tick 服务器上 `5 ticks` 仅 `50ms`，短于 `0.2s` 推击扫掠到达准星中心的时间（`100ms`），导致点按 M2 推击中后段（50ms–200ms）完全失去滞后补偿。扩展追踪正在执行 `CTerrorWeapon::DoSwing()` 的存活生还者，在其 `DoSwing()` 调用栈内对已松开按键的只读 `CUserCmd` 副本补上 `IN_ATTACK2`，既延续整个推击窗口的滞后补偿，又完整保留原版对 `m_jockeyVictim != NULL`（骑乘态父子实体）的拒判保护，且非 `DoSwing()` 路径仅 1 次指针比较开销。 | Linux / Windows |
| **飞扑特感推击跳过滞后补偿倒回** | `anne_fixes_shove_air_nolagcomp` | `CTerrorWeapon::DoSwing` + `CTerrorPlayer::WantsLagCompensationOnEntity` Detour | 迎面飞扑的空中/踩人头顶 Jockey 与飞扑态 Hunter（`m_isAttemptingToPounce != 0`）触发骑乘/扑倒的 `OnTouch` 按服务端实时位置判定；若 `DoSwing()` 推击对它们回溯 `RTT + lerp`，会把迎面 700+ u/s 的有效扫中时间窗从约 `84ms` 压缩为 `max(0, 84ms - (RTT + lerp))`（高延迟下直接归零）。扩展在 `DoSwing()` 调用栈内对上述飞扑特感返回 `false` 按实时位置扫掠，同时保留对地面/横向走位特感及开枪空爆（非 `DoSwing` 路径）的滞后补偿。 | Linux / Windows |

### 2. M1：碰撞过滤聚合（`anne_fixes_passfilter`，默认 `1`）

通过单个 C++ Detour 拦截 `PassServerEntityFilter`（外加 `CTongue::UpdateTongueTarget` 深度跟踪），配合 `O(1)` 实体标签缓存数组 `g_EntTag[2049]`，在 C++ 侧统一判定以下 6 条高频碰撞过滤规则（原实现需经 `collisionhook.ext` 对每次实体碰撞触发 `CH_PassFilter` 跨虚拟机回调）：

| 规则掩码（`AnneFixesPassFilterRule`） | 伴生插件 | 修复的具体问题 |
| --- | --- | --- |
| `LadderCollision` (`1 << 0`) | `l4d2_fix_ladder_collision.smx` | 移除生还者与特感专用梯子（`func_simpleladder`，`m_iTeamNum == 3`）的服务端实体碰撞。 |
| `CollisionAdjust` (`1 << 1`) | `optional/l4d2_collision_adjustments.smx` | 按配置控制 Tank 石头穿透普通感染者（`collision_tankrock_common`）、被 Smoker 拖拽的生还者穿透普通感染者（`collision_smoker_common`）、Tank 石头穿透倒地/死亡生还者（`collision_tankrock_incap`）。 |
| `JockeyedLadder` (`1 << 2`) | `fixes/l4d2_jockeyed_ladder_fix.smx` | 忽略被 Jockey 骑乘的生还者与 `*ladder*` 实体的碰撞，修复骑乘状态下卡梯子缓慢滑落。 |
| `PunchBlock` (`1 << 3`) | `fixes/l4d_fix_punch_block.smx` | 检测正在挥拳的存活 Tank 与普通感染者的包围盒/挥拳位置，避免小丧尸挡住 Tank 挥拳判定。 |
| `TongueBlock` (`1 << 4`) | `fixes/l4d_tongue_block_fix.smx` | 按 `tongue_fly_through_teammate` / `tongue_tip_through_teammate` 标志位，使 Smoker 飞行中的舌头及 `UpdateTongueTarget` 舌尖探测穿透普通特感队友或 Tank。 |
| `SpitSpread` (`1 << 5`) | `fixes/l4d2_spit_spread_patch.smx` | 在 Spitter 痰液引爆对象、`insect_swarm` 或死亡 Spitter 扩散检测中，忽略玩家、`weapon_*` 及插件同步的过滤类名实体，防止痰液扩散被遮挡（同时保持 `worldspawn` 保护）。 |

> 说明：`PassServerEntityFilter` Detour 在 `collisionhook` 加载后按需懒挂载，并在所有 M1 伴生插件卸载/暂停时立即拆除，保证与 `collisionhook` 严格按 LIFO 顺序卸载恢复；同时仍继续调用原函数链，不会跳过引擎自身或第三方 `CH_PassFilter` 监听者的碰撞判定。

### 3. M2：移动与射击热路径修复（3 个独立 ConVar，默认均 `1`）

| 开关 ConVar | 伴生插件 | 底层 Detour | 修复的具体问题 |
| --- | --- | --- | --- |
| `anne_fixes_rocketjump` | `fixes/l4d_fix_rocket_jump.smx` | `CGameMovement::SetGroundEntity` | 当生还者踩上或离开不可站立的“地面”（特感、Witch、普通感染者、`*_projectile` 投射物）时保存并还原 `m_vecBaseVelocity`，修复被异常弹飞（火箭跳 bug）。 |
| `anne_fixes_firebullets` | `fixes/firebulletsfix.smx` | `CTerrorPlayer::PlayerRunCommand` + `CTerrorPlayer::Weapon_ShootPosition` | 在每帧移动前直接调用原函数指针（零重入）缓存真人存活生还者的开火位置，随后覆写 `Weapon_ShootPosition` 返回值，修复移动中子弹发射位置偏移；替代原插件对所有玩家挂 `OnPlayerRunCmd` + DHooks 虚表钩子 + `SDKCall` 的高频开销。 |
| `anne_fixes_ladderblock` | `fixes/l4d2_ladderblock.smx` | `CTerrorPlayer::Touch` | 2 条指令 `MOVETYPE_LADDER` 快速路径：爬梯玩家接触上方敌方堵梯玩家时将其向上微抬（在梯子上 `z += 2.5`）或施加向上速度（`vz = 251.0`），遵守 `stop_trolls_flags`、`stop_trolls_immune`、排除 AI Tank、免疫冲锋中 Charger；替代原插件全玩家 `SDKHook_Touch` 回调。 |

### 4. M3：Boomer 呕吐 Hitbox 碰撞修复（`anne_fixes_vomit_hitboxes`，默认 `1`）

| 开关 ConVar | 伴生插件 | 底层 Detour | 修复的具体问题 |
| --- | --- | --- | --- |
| `anne_fixes_vomit_hitboxes` | `l4d2_vomit_collision_fix.smx` | `CVomit::PhysicsSolidMaskForEntity`、`CVomitParticle::PhysicsSolidMaskForEntity`、`CTerrorPlayer::TestHitboxes` | 场上存在已中胆汁且倒地（非挂边）/被扑/被砸的生还者时，为呕吐射线加上 `CONTENTS_HITBOX` 并仅对这类生还者放行 `TestHitboxes`（其余非呕吐 trace 2 指令短路放行），使 Boomer 呕吐穿透已中胆汁的倒地/被控生还者命中后方目标，同时消除原 DHooks 逐实体/逐玩家挂载引起的喷胆汁期子弹/霰弹帧耗时尖峰。 |

### 5. 可靠单播音效通道（`anne_fixes_reliable_sound`，默认 `1`）

| 开关 ConVar | 使用方插件 | 提供 Native | 修复的具体问题 |
| --- | --- | --- | --- |
| `anne_fixes_reliable_sound` | `extend/l4d2_hitsound.smx`（及其他可复用插件） | `AnneFixes_EmitSoundToClientReliable`、`AnneFixes_StopSoundToClient` | 经 `SH_CALL` 直调 `IEngineSound::EmitSound` 并走可靠网络流 `SVC_Sounds` 单播发声/停声，绕过 `AddNormalSoundHook` 中其他插件 `Plugin_Changed` 将可靠过滤器降级为不可靠，同时绕过不可靠队列 `CGameClient::m_Sounds`（`sv_multiplayer_sounds`）截断与公网 UDP 丢包，并在发送前实时校验 `soundprecache` 与协议标志位。 |

---

## 二、可以替代哪些东西？不能直接删什么？

按**能否直接移除替代**，分为以下 4 个层级：

### A. 已完全独立替代（无需任何额外插件或规避手段）

1. **Linux `.cfg` UTF-8 中文注释防截断**：有了 `anne_fixes_cfg_utf8_fix`，不需要额外写 SourceScramble 补丁插件，也不再需要为防引擎截断而手工清空仓库里 150+ 份 `.cfg` 及插件自动生成的 `cfg/sourcemod/*.cfg` 中的中文注释。
2. **服务端控制台 `jockey` / `jockeyme` 防崩插件**：有了 `anne_fixes_picker_null_guard`，不需要再写 `AddCommandListener` 拦截无客户端上下文调用 `jockey`，也不需要额外的 SourceScramble 空指针补丁。
3. **推击被骑队友救 Jockey 与 100-tick 推击滞后补偿修复**：由 `anne_fixes_jockey_shove_rescue` 与 `anne_fixes_shove_lagcomp` 在扩展内直接独立常驻修复，无需开启 `z_gun_survivor_friend_push 1`，也无需额外 SP 补丁插件。

### B. 热路径逻辑已 100% 替代，但**当前设计仍需保留原 `.smx` 加载**（4 个插件）

以下 4 个插件在 `anne_fixes` 激活时，自身核心钩子已**完全卸载或短路让权**，扩展已完整实现它们的全部修复逻辑：

| 插件 | `anne_fixes` 激活时原插件实际在做什么 | 为什么当前不能直接删 `.smx` |
| --- | --- | --- |
| `fixes/l4d2_jockeyed_ladder_fix.smx` | `CH_PassFilter` 首行立即 `return Plugin_Continue`（仅保留注册/回退） | 扩展的 `JockeyedLadder` 规则依赖该插件加载时调用 `AnneFixes_SetPassFilterRule` 激活；一旦卸载，扩展会自动关闭该规则。 |
| `fixes/l4d_fix_rocket_jump.smx` | 关闭自身 `CGameMovement::SetGroundEntity` DHooks Detour（零运行开销） | 扩展的 `RocketJump` 模块依赖该插件调用 `AnneFixes_SetModulePlugin` 激活，以便按模式控制开关并在 `anne_fixes_rocketjump 0` 时热回退。 |
| `fixes/firebulletsfix.smx` | 摘除全部玩家 `Weapon_ShootPosition` Hook，`OnPlayerRunCmd` 首行短路返回 | 同上，依赖该插件激活 `FireBullets` 模块并在 `anne_fixes_firebullets 0` 时回退。 |
| `l4d2_vomit_collision_fix.smx` | 摘除全部呕吐实体与玩家的 DHooks 钩子（零运行开销） | 同上，依赖该插件激活 `VomitHitboxes` 模块并在 `anne_fixes_vomit_hitboxes 0` 时回退。 |

> **后续演进参考**：如果未来不再需要按模式开关这 4 项修复、也不需要回退到 SP 版本，只需把 `anne_fixes` 内对应的 `g_ActivePassMask` / `g_ModulePluginActive` 门控改为默认常驻，即可彻底移除这 4 个 `.smx`（及其独立 gamedata）。

### C. 仅替代高频热路径，原 `.smx` **存在不可替代的逻辑，绝对不能删除**（7 个插件）

| 插件 | `anne_fixes` 替代的部分 | 原 `.smx` 仍承担的不可替代职责 |
| --- | --- | --- |
| `l4d2_fix_ladder_collision.smx` | 服务端碰撞过滤 `CH_PassFilter` | 仍负责 `SDKHook_SetTransmit`，阻止向生还者下发特感梯子网络实体以消除客户端预测抖动/回弹。 |
| `optional/l4d2_collision_adjustments.smx` | 碰撞过滤 `CH_PassFilter` | 仍负责 3 个业务 ConVar（`collision_tankrock_common` / `collision_smoker_common` / `collision_tankrock_incap`）以及 `tongue_grab` / `tongue_release` / `round_start` 状态同步。 |
| `fixes/l4d_fix_punch_block.smx` | 碰撞过滤 `CH_PassFilter` | 仍负责 `SweepFist` 的 SourceScramble 内存补丁。 |
| `fixes/l4d_tongue_block_fix.smx` | 碰撞过滤 `CH_PassFilter` 与 `UpdateTongueTarget` 状态 | 仍负责 4 处 SourceScramble 内存补丁及 `tongue_tip_through_teammate` / `tongue_fly_through_teammate` ConVar 管理。 |
| `fixes/l4d2_spit_spread_patch.smx` | 碰撞过滤 `CH_PassFilter` | 仍负责 6 处 SourceScramble 内存补丁、2 个 DHooks Detour（`Detonate` / `PhysicsSolidMaskForEntity`）、5 个 ConVar、`spit_spread_saferoom_except` 命令、安全屋/水体/道具伤害逻辑和过滤类名同步。 |
| `fixes/l4d2_ladderblock.smx` | 全玩家 `SDKHook_Touch` 梯子碰撞检测与推人逻辑 | 仍负责 `stop_trolls_flags` / `stop_trolls_immune` ConVar 及 `charger_charge_start` / `charger_charge_end` 状态同步。 |
| `extend/l4d2_hitsound.smx` | 可靠单播发声/停声发送通道（替代 `EmitSoundToClient`） | 菜单、MySQL 玩家偏好、伤害/击杀/爆头事件、覆盖图标和节流逻辑全部仍在插件内。 |

### D. 第三方基础扩展能否移除？

| 扩展 | 能否移除 | 原因 |
| --- | --- | --- |
| `collisionhook.ext` | **不能** | M1 仅聚合热路径判定并继续链式调用 `collisionhook` 以兼容第三方 `CH_PassFilter` 监听者，且上述 6 个伴生插件编译期依赖 `collisionhook` 作为热切 `0` 时的回退。 |
| `dhooks.ext` | **不能** | 全服大量其他修复与业务插件（以及 M2/M3 插件热切 `0` 时的回退路径）仍依赖 DHooks。 |
| `sourcescramble.ext` | **不能** | `l4d_fix_punch_block`、`l4d_tongue_block_fix`、`l4d2_spit_spread_patch` 及其他二进制补丁插件（如 `l4d2_clientprintf_disconnect_fix`、`zombie_spawn_fix`）仍依赖 SourceScramble。 |

---

## 三、全部 ConVar 与诊断命令

所有 ConVar 均使用 `FCVAR_NONE`，支持在服务端控制台或 RCON 运行期热切（`1` 启用原生路径，`0` 立即回退原插件或还原引擎原字节）：

| ConVar / 命令 | 默认值 | 说明 |
| --- | --- | --- |
| `anne_fixes_passfilter` | `1` | 启用 M1 `PassServerEntityFilter` 碰撞过滤聚合（`0` 回退至各插件 `CH_PassFilter`）。 |
| `anne_fixes_rocketjump` | `1` | 启用 M2 `CGameMovement::SetGroundEntity` 火箭跳修复（`0` 回退至 `l4d_fix_rocket_jump.smx`）。 |
| `anne_fixes_firebullets` | `1` | 启用 M2 开火位置修复（`0` 回退至 `firebulletsfix.smx`）。 |
| `anne_fixes_ladderblock` | `1` | 启用 M2 堵梯推开修复（`0` 回退至 `l4d2_ladderblock.smx`）。 |
| `anne_fixes_vomit_hitboxes` | `1` | 启用 M3 Boomer 呕吐 Hitbox 修复（`0` 回退至 `l4d2_vomit_collision_fix.smx`）。 |
| `anne_fixes_reliable_sound` | `1` | 启用可靠单播音效原生接口（`0` 时 `l4d2_hitsound.smx` 自动回退 `EmitSoundToClient`）。 |
| `anne_fixes_cfg_utf8_fix` | `1` | Linux `engine_srv.so!COM_ParseLine` UTF-8 无符号字节补丁（`0` 实时恢复原始 `movsbl` 字节）。 |
| `anne_fixes_picker_null_guard` | `1` | `FindPickerEntityClass` / `FindPickerEntity` / `FindEntityClassForward` 空玩家指针防护。 |
| `anne_fixes_serverinfo_split` | `1` | `CBaseClient::SendServerInfo` 字符串表基线即将超出 `228,000 B` 时自动分批刷入 `CNetChan` 可靠分片队列，防止 `Overflow error writing string table baseline Scenes` 崩溃（`0` 实时关闭回退原版单包逻辑）。 |
| `anne_fixes_chainsaw_drop_guard` | `1` | 在 `CChainsaw::Drop` 前通过 `UpdateOwnerAndViewmodel()` 从安全句柄 `m_hOwner` 同步 `CChainsaw::m_pPlayer` / `m_pViewModel`（不在 `Drop` 后清零以保持燃料耗尽自动换手枪路径完整），消除未切出电锯跨持有人掉落时的悬垂指针 `SIGSEGV`。 |
| `anne_fixes_tracelist_guard` | `1` | 在 `CGameMovement::ProcessMovement` 退出时 `Reset()` `m_pTraceListData`，并在 `CTerrorGameMovement::UnblockPusher` 期间屏蔽残留缓存列表，消除门推人复用已销毁实体裸指针崩溃。 |
| `anne_fixes_jockey_shove_rescue` | `1` | 推击命中被骑队友时将推击转发给骑乘中的 Jockey（覆盖 `z_gun_survivor_friend_push 0`、队友腾空、偏角超 `18.2°` 及药丸/肾上腺素推击路径）。 |
| `anne_fixes_shove_lagcomp` | `1` | 100-tick 服务器点按 M2 期间在 `CTerrorWeapon::DoSwing()` 全程保持滞后补偿有效，同时保留骑乘态 `m_jockeyVictim != NULL` 的原版排除保护。 |
| `anne_fixes_shove_air_nolagcomp` | `1` | 在 `CTerrorWeapon::DoSwing()` 中对空中/踩玩家头顶的 Jockey 与飞扑态 Hunter（`m_isAttemptingToPounce != 0`）跳过滞后补偿倒回，按实时位置判定扫中，同时保留地面特感推击与枪械射击的滞后补偿。 |
| `sm_anne_fixes_status` | 控制台命令 | 输出版本、错误计数、实体标签统计、各模块 `cvar`/`plugin`/`detour` 状态及命中计数；验收引擎独立修复时关注 `Engine cfg_utf8_fix(...) picker_null_guard(...) serverinfo_split(...) chainsaw_drop_guard(cvar=1 ready=1 detour=1 calls=... resynced=...) tracelist_guard(cvar=1 detours=1/1 resets=... pusherGuarded=...)` 与 `Shove jockey_rescue(...) lagcomp(...)`。 |

---

## 四、文件清单与构建方式

- 扩展源码：[`extensions/anne_fixes/`](../extensions/anne_fixes/)（`extension.cpp`、`extension.h`、`smsdk_config.h`、`AMBuilder`、`version.rc`）
- 签名与虚表偏移：[`addons/sourcemod/gamedata/anne_fixes.games.txt`](../addons/sourcemod/gamedata/anne_fixes.games.txt)
- SourcePawn 头文件：[`addons/sourcemod/scripting/include/anne_fixes.inc`](../addons/sourcemod/scripting/include/anne_fixes.inc)
- 运行时产物与自加载声明：[`addons/sourcemod/extensions/anne_fixes.autoload`](../addons/sourcemod/extensions/anne_fixes.autoload)、`anne_fixes.ext.2.l4d2.so`（Linux）、`anne_fixes.ext.2.l4d2.dll`（Windows）
- CI 构建流程：[`.github/workflows/build-anne-nextbot-extension.yml`](../.github/workflows/build-anne-nextbot-extension.yml)（推送 `extensions/anne_fixes/**` 时自动产出 Linux `.so` 与 Windows `.dll`）
