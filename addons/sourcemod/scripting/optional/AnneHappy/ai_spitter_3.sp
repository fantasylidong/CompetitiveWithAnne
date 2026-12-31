#pragma semicolon 1
#pragma newdecls required

// 头文件
#include <sourcemod>
#include <sdktools>
#include <left4dhooks>
#include <treeutil>
#include <anne_nextbot>
#include "ai_path_snapshot.inc"
#include "ai_path_movement.inc"
#undef REQUIRE_PLUGIN
#include <si_target_limit>
#include <anne_ai_blackboard>
#define REQUIRE_PLUGIN
#undef REQUIRE_EXTENSIONS
#include <dhooks>
#define REQUIRE_EXTENSIONS

#define CVAR_FLAG FCVAR_NONE
#define SPIT_ARC_GAMEDATA "anne_ai_spitter_arc"
#define SPIT_ARC_FUNCTION "CSpitterProjectile::Create"
// 经 server_srv.so 0x54c165 实证：CSpitterProjectile::Create 写入 m_flGravity = 0.75f，引信 1.5s
#define SPIT_PROJ_GRAVITY_SCALE 0.75
#define SPIT_ARC_DEFAULT_GRAVITY 800.0
#define SPIT_ARC_DEFAULT_SPEED 900.0
#define SPIT_ARC_MIN_RANGE 120.0
#define SPIT_ARC_MAX_RANGE 950.0
#define SPIT_ARC_MIN_FLIGHT 0.08
#define SPIT_ARC_MAX_FLIGHT 1.32
#define SPIT_ARC_MAX_PITCH_DEG 58.0
#define SPIT_ARC_MAX_YAW_DEG 15.0
#define SPIT_ARC_MAX_LEAD 0.50
#define SPIT_ARC_AIM_Z_OFFSET 18.0
#define SPIT_ARC_TRACE_STEPS 4
#define SPITTER_JUMP_DELAY 1.0
#define CHECK_PINNED_TIME 1.0
#define SPITTER_KILL_DELAY 10.0
// 空中欠下的那一口吐痰最多保留多久 (比一跳滞空 ~0.77 秒稍长, 只认当前这一跳欠的)
#define SPIT_OWE_TTL 1.0
// 有界等待控手: 目标还能自由走动、但有控制类特感正扑向他时, 先压住这一口, 等对方控住再吐
#define SPIT_HOLD_MAX_TIME 2.0				// 单次等待硬上限
#define SPIT_HOLD_MIN_TIME 0.5				// 控手很近时也至少给这么久
#define SPIT_HOLD_APPROACH_SPEED 220.0		// 估算控手到位时间用的接近速度
#define SPIT_HOLD_COMMIT_RANGE 400.0		// 控手离目标多近才算"正扑向他"
#define SPIT_HOLD_STALL_SCANS 5				// 控手连续这么多次扫描没有靠近就放弃等待
#define SPIT_HOLD_SCAN_INTERVAL 0.1			// 等待期间的复查间隔
// 自身安全门: 任一条件不满足时不开始等待, 已有的等待立即放弃
#define SPIT_SAFE_HEALTH_RATIO 0.5
#define SPIT_SAFE_NO_DAMAGE_TIME 1.5
#define SPIT_SAFE_RANGE 300.0				// 能自由行动的生还者贴到这个距离内就不等
#define SPIT_SAFE_RUSH_RANGE 420.0			// 生还者在该距离内高速冲向 Spitter 时立即吐痰不等
#define SPIT_SAFE_RUSH_SPEED 150.0			// 判定生还者正向 Spitter 逼近的平滑速度阈值
#define SPIT_SAFE_WATCH_RANGE 500.0			// 生还者在该距离内持续注视 Spitter 时不等，避免被点杀
#define SPIT_WATCH_DEBOUNCE 0.10
#define SPIT_COOP_WINDOW 2.0
#define SPIT_INVULN_HOLD_TIME 0.60			// 避让无敌帧单次最长等待时长（仍受 SPIT_HOLD_MAX_TIME 与自身安全约束）

public Plugin myinfo = 
{
		name 			= "Ai Spitter 3.0",
	author 			= "夜羽真白",
		description 	= "Ai Spitter 增强 3.0（anne_nextbot Path Follow）",
		version 		= "3.0.15",
	url 			= "https://steamcommunity.com/id/saku_ra/"
}

ConVar
	g_hAllowBhop,
	g_hBhopSpeed,
	g_hBhopFirstHopRatio,
	g_hBhopMaxSpeed,
	g_hBhopStartDistance,
	g_hPathBhop,
	g_hPathLookAheadDepth,
	g_hPathLaneOffset,
	g_hTargetPolicy,
	g_hPinnedPriority,
	g_hKilledAfterSpit,
	g_hAirSpit,
	g_hHoldForControl,
	g_hBallisticArc,
	g_hSpitRange,
	g_hSpitLatency,
	g_hGravity,
	g_hSpitVelocity;
DynamicDetour
	g_hDetourSpitCreate = null;
int
	g_iSpitTargetOffset = -1,
	spitArcTargetUserId[MAXPLAYERS + 1],
	g_iArcTraceOwner = 0,
	g_iArcTraceTarget = 0;
float
	clientDelay[MAXPLAYERS + 1][8],
	spitWindupUntil[MAXPLAYERS + 1],
	// 空中被吃掉的那一口吐痰登记的时间, 0.0 = 没有欠着的
	spitOweTime[MAXPLAYERS + 1],
	// 有界等待控手的状态
	spitHoldUntil[MAXPLAYERS + 1],
	spitHoldLastDist[MAXPLAYERS + 1],
	spitHoldNextScan[MAXPLAYERS + 1],
	spitLastHurtTime[MAXPLAYERS + 1];
bool
	spitHoldActive[MAXPLAYERS + 1],
	// 这一口已经等过一次了: 等待结束后直接吐, 不再反复重新开始等待
	spitHoldSpent[MAXPLAYERS + 1];
int
	spitHoldStallScans[MAXPLAYERS + 1],
	spitHoldTargetUserId[MAXPLAYERS + 1];
int
	pinnedPriority[6] = {0},
	crowdedTarget = -1;
Handle
	checkPinnedTimer = null;

enum
{
	DEFAULT_TARGET = 1,
	NEAREST_TARGET,
	PINNED_TARGET,
	CROWDED_TARGET
}

public void OnPluginStart()
{
	g_hAllowBhop = CreateConVar("ai_SpitterBhop", "1", "是否开启 Spitter 连跳功能", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hBhopSpeed = CreateConVar("ai_SpitterBhopSpeed", "100", "普通连跳每跳可通过空中侧移积累的速度上限，受最高速度和落点安全限制", CVAR_FLAG, true, 0.0);
	g_hBhopFirstHopRatio = CreateConVar("ai_SpitterBhopFirstHopRatio", "0.8", "从跑动直接起跳时的空中增速额度比例，0=只转向", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hBhopMaxSpeed = CreateConVar("ai_SpitterBhopMaxSpeed", "1000.0", "Spitter 连跳的最大水平速度, 0=不限制", CVAR_FLAG, true, 0.0);
	g_hBhopStartDistance = CreateConVar("ai_SpitterBhopStartDistance", "2500.0", "Spitter 距离最近生还者多远时开始连跳", CVAR_FLAG, true, 0.0);
	g_hPathBhop = CreateConVar("ai_spitter3_path_bhop", "1", "是否优先使用 anne_nextbot 路径前视连跳", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hPathLookAheadDepth = CreateConVar("ai_spitter3_path_lookahead_depth", "6", "路径连跳最大前视节点数", CVAR_FLAG, true, 1.0, true, 16.0);
	g_hPathLaneOffset = CreateConVar("ai_spitter3_path_lane_offset", "12.0", "路径连跳的最大稳定侧向分流距离", CVAR_FLAG, true, 0.0, true, 40.0);
	g_hTargetPolicy = CreateConVar("ai_SpitterTarget", "3", "Spitter 目标选择：1=默认 2=最近 3=被控优先，否则第一个生还 4=人多处", CVAR_FLAG, true, 1.0, true, 4.0);
	g_hPinnedPriority = CreateConVar("ai_SpitterPinnedPr", "6,3,1,5", "被控目标优先级（被控特感编号，逗号分隔）", CVAR_FLAG);
	g_hKilledAfterSpit = CreateConVar("ai_SpiiterDieAfterSpit", "0", "是否开启 Spitter 吐完痰后处死功能", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hAirSpit = CreateConVar("ai_spitter3_air_spit", "0", "是否允许 AI Spitter 空中吐痰, 0=禁止, 1=允许", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hHoldForControl = CreateConVar("ai_spitter3_hold_for_control", "1", "目标还能自由走动、且有控制类特感正扑向他时, 是否先等对方控住再吐 (最多 2 秒, 自身危险时不等)", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hBallisticArc = CreateConVar("ai_spitter3_ballistic_arc", "1", "是否对 AI Spitter 起手锁定的目标启用有限预判和抛物线越障（单发、原始冷却）", CVAR_FLAG, true, 0.0, true, 1.0);
	// HookEvent
	HookEvent("round_start", roundStartHandler, EventHookMode_PostNoCopy);
	HookEvent("ability_use", abilityUseHandler);
	HookEvent("player_spawn", playerSpawnHandler);
	HookEvent("player_death", playerDeathHandler);
	HookEvent("player_hurt", playerHurtHandler);
	HookEvent("player_jump", playerJumpHandler);
	HookEvent("lunge_pounce", survivorPinnedHandler);
	HookEvent("tongue_grab", survivorPinnedHandler);
	HookEvent("jockey_ride", survivorPinnedHandler);
	HookEvent("charger_pummel_start", survivorPinnedHandler);
	HookEvent("player_incapacitated", survivorStateChangedHandler);
	HookEvent("player_ledge_grab", survivorStateChangedHandler);
	// AddChangeHook
	g_hSpitRange = FindConVar("z_spit_range");
	g_hSpitLatency = FindConVar("z_spit_latency");
	g_hGravity = FindConVar("sv_gravity");
	g_hSpitVelocity = FindConVar("z_spit_velocity");
	g_hPinnedPriority.AddChangeHook(pinnedPriorityCvarChangedHandler);
	// GetPriority
	getPinnedPriority();
	// CreateTimer
	delete checkPinnedTimer;
	checkPinnedTimer = CreateTimer(CHECK_PINNED_TIME, checkPinnedAndCrowdTargetHandler, _, TIMER_REPEAT);
	initSpitterBallisticDetour();
}

public void OnAllPluginsLoaded()
{
	if (!LibraryExists(ANNE_NEXTBOT_LIBRARY) || !AnneNextBot_IsActive())
		SetFailState("ai_spitter3 requires anne_nextbot");
	if (!AIPathSnapshot_Setup())
		SetFailState("ai_spitter3 failed to prepare path snapshot calls");
	if (!AnneNextBot_SetPathConsumer(AnneNextBotPathConsumer_Spitter, true))
		SetFailState("ai_spitter3 failed to enable the anne_nextbot path broker");
}

public void OnPluginEnd()
{
	shutdownSpitterBallisticDetour();
	if (LibraryExists(ANNE_NEXTBOT_LIBRARY))
	{
		AnneNextBot_SetPathConsumer(AnneNextBotPathConsumer_Spitter, false);
	}
	delete checkPinnedTimer;
}

public void OnMapEnd()
{
	resetAllSpitterStates();
}

void roundStartHandler(Event event, const char[] name, bool dontBroadcast)
{
	resetAllSpitterStates();
}

void resetAllSpitterStates()
{
	crowdedTarget = -1;
	for (int i = 1; i <= MaxClients; i++)
		resetSpitterClientState(i);
}

void resetSpitterClientState(int client)
{
	if (client < 1 || client > MaxClients)
		return;
	AIPathMovement_Reset(client);
	AIPathMovement_ResetHopChain(client);
	spitOweClear(client);
	spitHoldReset(client);
	spitArcTargetUserId[client] = 0;
	spitLastHurtTime[client] = 0.0;
	spitWindupUntil[client] = 0.0;
	for (int k = 0; k < sizeof(clientDelay[]); k++)
		clientDelay[client][k] = 0.0;
}

public void AnneNextBot_OnSpitterPathSnapshotUpdated(int client)
{
	if (isAiSpitter(client) && !AIPathSnapshot_IsReady(client))
		AIPathMovement_Reset(client);
}

void pinnedPriorityCvarChangedHandler(ConVar convar, const char[] oldValue, const char[] newValue)
{
	getPinnedPriority();
}

public void abilityUseHandler(Event event, const char[] name, bool dontBroadcast)
{
	int userId = event.GetInt("userid");
	int client = GetClientOfUserId(userId);
	if (!isAiSpitter(client)) { return; }
	char ability[32];
	event.GetString("ability", ability, sizeof(ability));
	if (!StrEqual(ability, "ability_spit")) { return; }

	// ability_use 在前摇开始时触发。只锁定引擎本次攻击的实际目标。
	spitWindupUntil[client] = GetGameTime() + g_hSpitLatency.FloatValue + GetTickInterval();
	int target = getSpitTarget(client);
	spitArcTargetUserId[client] = (target > 0 && g_hBallisticArc.BoolValue) ? GetClientUserId(target) : 0;
	spitOweClear(client);
	spitHoldReset(client);
	if (!g_hKilledAfterSpit.BoolValue) { return; }
	if (IsPlayerAlive(client)) { CreateTimer(SPITTER_KILL_DELAY, killSpitterHandler, userId, TIMER_FLAG_NO_MAPCHANGE); }
}

public Action killSpitterHandler(Handle timer, int userId)
{
	int client = GetClientOfUserId(userId);
	if (!isAiSpitter(client) || !IsPlayerAlive(client)) { return Plugin_Continue; }
	ForcePlayerSuicide(client);
	return Plugin_Continue;
}

int GetClosestSurvivorDistFast(int spitter, int &closest)
{
	float selfPos[3], targetPos[3];
	GetClientAbsOrigin(spitter, selfPos);
	float minDistSq = 1.0e18;
	closest = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i))
			continue;
		GetClientAbsOrigin(i, targetPos);
		float distSq = GetVectorDistance(selfPos, targetPos, true);
		if (distSq < minDistSq)
		{
			minDistSq = distSq;
			closest = i;
		}
	}
	return closest > 0 ? RoundToNearest(SquareRoot(minDistSq)) : -1;
}

// RunCmd 之后仍可能离地或被其他插件补按攻击。只拦本次起手，不碰已发出的酸液和死亡酸。
public Action L4D2_ActivateAbility_Spitter(int client, int ability)
{
	if (client < 1 || client > MaxClients || !IsClientInGame(client) || !isAiSpitter(client))
		return Plugin_Continue;
	if (GetEntityMoveType(client) == MOVETYPE_LADDER)
		return Plugin_Handled;
	if (!g_hAirSpit.BoolValue && !(GetEntityFlags(client) & FL_ONGROUND))
	{
		spitOweMark(client);
		return Plugin_Handled;
	}
	return Plugin_Continue;
}

public Action OnPlayerRunCmd(int spitter, int& buttons, int& impulse, float vel[3], float angles[3], int& weapon, int& subtype, int& cmdnum, int& tickcount, int& seed, int mouse[2])
{
	if (!isAiSpitter(spitter) || !IsPlayerAlive(spitter)) { return Plugin_Continue; }
	static float velVec[3], curSpeed;
	static int targetDist;
	GetEntPropVector(spitter, Prop_Data, "m_vecVelocity", velVec);
	curSpeed = SquareRoot(Pow(velVec[0], 2.0) + Pow(velVec[1], 2.0));
	bool onGround = (GetEntityFlags(spitter) & FL_ONGROUND) != 0;
	bool onLadder = GetEntityMoveType(spitter) == MOVETYPE_LADDER;
	bool hasSight = view_as<bool>(GetEntProp(spitter, Prop_Send, "m_hasVisibleThreats"));
	// 连跳甩头会让原生值短暂失真，补查遮挡以免落地补吐被丢掉。
	if (!hasSight)
	{
		int sightTarget = getSpitTarget(spitter);
		hasSight = AIPathMovement_HasHopSight(spitter, sightTarget > 0 ? sightTarget : spitLedgerVictim(spitter));
	}
	bool buttonsChanged = false;
	// 首次落地即消费欠账，先于攻击/梯子分支的提前返回；这一帧不能补吐就丢弃，不带到下一跳。
	bool owedSpit = onGround && spitOweTake(spitter);
	// 提前登记落地，防止原地停顿被误判为续跳。
	// 传入 onLadder 让梯顶 dismount 那段短暂离地不被当成落地
	if (onGround || onLadder)
		AIPathMovement_NotifyGrounded(spitter, onLadder);
	if (onLadder)
	{
		AIPathMovement_Reset(spitter);
		buttons &= ~(IN_JUMP | IN_DUCK | IN_ATTACK);
		spitOweClear(spitter);
		return Plugin_Changed;
	}
	// 出弹前不让连跳把这一口带到空中。出弹后正常移动，取消攻击由前摇时限兜底。
	if (onGround && !g_hAirSpit.BoolValue && GetGameTime() < spitWindupUntil[spitter])
	{
		buttons &= ~IN_JUMP;
		return Plugin_Changed;
	}
	if ((buttons & IN_ATTACK2) || !g_hAllowBhop.BoolValue || L4D_IsPlayerStaggering(spitter) || GetEntityMoveType(spitter) != MOVETYPE_WALK || GetEntProp(spitter, Prop_Data, "m_nWaterLevel") > 1)
		AIPathMovement_Reset(spitter);
	// 落地欠的一口和普通攻击输入都能进入等待。等待开始后每个可喷的地面帧继续检查，
	// 避免引擎不再按攻击时，落地已消费的那一口不能在等待结束后补出。
	bool landingSpit = owedSpit && hasSight && !g_hAirSpit.BoolValue;
	bool waitingSpit = spitHoldActive[spitter];
	bool checkedSpitReady = false;
	bool spitReady = false;
	if (onGround && ((buttons & IN_ATTACK) || landingSpit || waitingSpit))
	{
		checkedSpitReady = true;
		spitReady = spitReadyToFire(spitter);
		if (spitReady)
		{
			int target = getSpitTarget(spitter);
			if (waitingSpit && (target <= 0 || GetClientOfUserId(spitHoldTargetUserId[spitter]) != target))
			{
				// 改选或目标失效时结束本口等待，既不补按，也不重新计时。
				spitHoldFinish(spitter);
				waitingSpit = false;
			}
			if (((buttons & IN_ATTACK) || landingSpit || waitingSpit) && spitHoldShouldSuppress(spitter, target))
			{
				AIPathMovement_Reset(spitter);
				buttons &= ~IN_ATTACK;
				return Plugin_Changed;
			}
			if (landingSpit || (waitingSpit && hasSight))
			{
				AIPathMovement_Reset(spitter);
				buttons |= IN_ATTACK;
				buttons &= ~(IN_JUMP | IN_DUCK);
				return Plugin_Changed;
			}
		}
	}
	if (buttons & IN_ATTACK)
	{
		if (!g_hAirSpit.BoolValue)
		{
			if (!onGround)
			{
				// 空中吐痰照旧吃掉, 但记下这一跳欠的一口, 落地那一帧由插件补按出去；
				// 未放行吐痰时不重置 AIPathMovement，避免打断本次路径连跳的空中修正。
				buttons &= ~IN_ATTACK;
				spitOweMark(spitter);
				buttonsChanged = true;
			}
			else if (checkedSpitReady ? spitReady : spitReadyToFire(spitter))
			{
				// 就绪时按地面攻击处理，出弹后冷却期间照常连跳。
				AIPathMovement_Reset(spitter);
				buttons &= ~(IN_JUMP | IN_DUCK);
				return Plugin_Changed;
			}
		}
		else
		{
			AIPathMovement_Reset(spitter);
			if (delayExpired(spitter, 0, SPITTER_JUMP_DELAY))
			{
				delayStart(spitter, 0);
				buttons |= IN_JUMP;
				return Plugin_Changed;
			}
		}
	}
	if (!onGround)
	{
		if (AIPathMovement_IsPathHopActive(spitter))
		{
			float correctedVelocity[3];
			if (AIPathMovement_ComputePathAirCorrection(spitter, velVec, 25.0, 1.0, 89.0, 0.3, 0.3, 0.12, correctedVelocity))
			{
				g_AIPathMovementState[spitter].course = correctedVelocity;
			}
			AIPathMovement_AirInput(spitter, buttons, vel, angles, velVec);
			return Plugin_Changed;
		}
		if (buttons & IN_JUMP)
		{
			buttons &= ~IN_JUMP;
			buttonsChanged = true;
		}
		return buttonsChanged ? Plugin_Changed : Plugin_Continue;
	}
	AIPathMovement_Reset(spitter);
	if (!spitHoldActive[spitter] && !(buttons & (IN_ATTACK | IN_ATTACK2)) && !L4D_IsPlayerStaggering(spitter)
		&& GetEntityMoveType(spitter) == MOVETYPE_WALK)
	{
		if (AIPathMovement_ClearStaleJump(spitter, buttons))
			buttonsChanged = true;
		if (AIPathMovement_BoostGroundMove(buttons, vel))
			buttonsChanged = true;
	}
	if (!g_hAllowBhop.BoolValue) { return buttonsChanged ? Plugin_Changed : Plugin_Continue; }
	AIPathSnapshotSegment edge, landing;
	AIPathRoute route = AIPathRoute_Default;
	if (g_hPathBhop.BoolValue)
		route = AIPathSnapshot_GroundRoute(spitter, edge, landing);
	if (route == AIPathRoute_NativeDrop) { return buttonsChanged ? Plugin_Changed : Plugin_Continue; }
	if (route != AIPathRoute_Drop && curSpeed <= 150.0) { return buttonsChanged ? Plugin_Changed : Plugin_Continue; }
	int closest;
	targetDist = GetClosestSurvivorDistFast(spitter, closest);
	if (targetDist < 0 || targetDist >= g_hBhopStartDistance.FloatValue) { return buttonsChanged ? Plugin_Changed : Plugin_Continue; }
	if (route == AIPathRoute_Drop)
	{
		if ((buttons & (IN_ATTACK | IN_ATTACK2)) || spitHoldActive[spitter] || L4D_IsPlayerStaggering(spitter))
			return buttonsChanged ? Plugin_Changed : Plugin_Continue;
		int target = getSpitTarget(spitter);
		if (target <= 0)
			target = spitLedgerVictim(spitter);
		if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
			target = closest;
		// 高处能直接吐到当前目标时保留原生攻击机会。
		if (hasSight && (checkedSpitReady ? spitReady : spitReadyToFire(spitter)))
		{
			float eye[3], targetEye[3];
			GetClientEyePosition(spitter, eye);
			GetClientEyePosition(target, targetEye);
			if (GetVectorDistance(eye, targetEye) <= g_hSpitRange.FloatValue &&
				L4D2_IsVisibleToPlayer(spitter, TEAM_INFECTED, AIPathMovement_GetSightModifiers(spitter), 0, targetEye))
				return buttonsChanged ? Plugin_Changed : Plugin_Continue;
		}
		float targetPos[3], hopVelocity[3];
		GetClientAbsOrigin(target, targetPos);
		if (curSpeed > 150.0 && AIPathMovement_CanHop(spitter, curSpeed, g_hBhopMaxSpeed.FloatValue))
			hopVelocity = velVec;
		return (AIPathSnapshot_MoveDrop(spitter, edge, landing, buttons, vel, angles, targetPos, hopVelocity,
			hasSight ? 0.0 : 89.0) || buttonsChanged) ? Plugin_Changed : Plugin_Continue;
	}
	// 上次起跳安全检查因地形失败且仍在冷却期内时跳过尝试，避免受阻时每帧重复整套 trace
	if (AIPathMovement_IsRouteCheckThrottled(spitter)) { return buttonsChanged ? Plugin_Changed : Plugin_Continue; }
	if (!AIPathMovement_CanHop(spitter, curSpeed, g_hBhopMaxSpeed.FloatValue)) { return buttonsChanged ? Plugin_Changed : Plugin_Continue; }
	bool pathGuided = false;
	float pathGoal[3];
	if (route == AIPathRoute_Ground)
	{
		float maxEstimateDist = curSpeed * 0.50;
		if (maxEstimateDist < 130.0)
			maxEstimateDist = 130.0;
		float laneOffset = AIPathSnapshot_GetSuggestedLateralOffset(spitter, g_hPathLaneOffset.FloatValue);
		if (AIPathSnapshot_GetLookAheadGoal(spitter, maxEstimateDist, laneOffset, pathGoal, g_hPathLookAheadDepth.IntValue))
		{
			pathGuided = true;
		}
	}
	if (!pathGuided && !(buttons & (IN_FORWARD | IN_MOVELEFT | IN_MOVERIGHT)))
		return buttonsChanged ? Plugin_Changed : Plugin_Continue;
	float chaseGoal[3];
	GetClientAbsOrigin(closest, chaseGoal);
	if (!AIPathMovement_IsJumpRouteSafe(
		spitter,
		velVec,
		AIPathMovement_GetJumpAirTime(),
		56.0,
		hasSight,
		89.0
	))
	{
		AIPathMovement_MarkRouteCheckFailure(spitter);
		return buttonsChanged ? Plugin_Changed : Plugin_Continue;
	}
	float allowance = AIPathMovement_GetStrafeAllowance(spitter, g_hBhopSpeed.FloatValue, g_hBhopFirstHopRatio.FloatValue);
	// 侧跳相对追击方向换边，短距离导航点只用来避障和转弯。
	float chaseEye[3];
	GetClientEyePosition(closest, chaseEye);
	bool clear = L4D2_IsVisibleToPlayer(spitter, TEAM_INFECTED, AIPathMovement_GetSightModifiers(spitter), 0, chaseEye);
	if (pathGuided && !clear)
		chaseGoal = pathGoal;
	buttons &= ~(IN_DUCK | IN_BACK);
	AIPathMovement_BeginPathHop(spitter, chaseGoal, curSpeed, g_hBhopMaxSpeed.FloatValue, allowance,
		clear && targetDist > 300 ? 20.0 : 0.0, 0.0, hasSight ? 0.0 : 89.0);
	AIPathMovement_AirInput(spitter, buttons, vel, angles, velVec);
	buttons |= IN_JUMP;
	return Plugin_Changed;
}

public void OnClientDisconnect(int client)
{
	if (client >= 1 && client <= MaxClients)
		spitHoldInvalidateTarget(GetClientUserId(client));
	resetSpitterClientState(client);
}

public void OnClientPutInServer(int client)
{
	resetSpitterClientState(client);
}

public void playerHurtHandler(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client >= 1 && client <= MaxClients && isAiSpitter(client))
	{
		spitLastHurtTime[client] = GetGameTime();
		// 挨打立即打破 0.1s 缓存，下帧马上按危险状态放行吐痰
		spitHoldNextScan[client] = 0.0;
	}
}

public void playerJumpHandler(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client >= 1 && client <= MaxClients && isAiSpitter(client))
		AIPathMovement_OnPlayerJump(client);
}

public void playerDeathHandler(Event event, const char[] name, bool dontBroadcast)
{
	int userId = event.GetInt("userid");
	spitHoldInvalidateTarget(userId);
	int client = GetClientOfUserId(userId);
	if (client >= 1 && client <= MaxClients)
		resetSpitterClientState(client);
}

public void survivorPinnedHandler(Event event, const char[] name, bool dontBroadcast)
{
	spitHoldInvalidateTarget(event.GetInt("victim"));
}

public void survivorStateChangedHandler(Event event, const char[] name, bool dontBroadcast)
{
	spitHoldInvalidateTarget(event.GetInt("userid"));
}

// 重生时清掉上一条命残留的落地授权, 与 Boomer / Charger 的 player_spawn 重置对齐
public void playerSpawnHandler(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client < 1 || client > MaxClients)
		return;
	AIPathMovement_ResetHopChain(client);
	spitOweClear(client);
	spitHoldReset(client);
	spitArcTargetUserId[client] = 0;
	spitLastHurtTime[client] = 0.0;
	spitWindupUntil[client] = 0.0;
}

public Action L4D2_OnChooseVictim(int specialInfected, int &curTarget)
{
	if (!isAiSpitter(specialInfected) || !IsPlayerAlive(specialInfected)) { return Plugin_Continue; }
	static int newTarget;
	static float selfPos[3], targetPos[3];
	GetClientAbsOrigin(specialInfected, selfPos);
	switch (g_hTargetPolicy.IntValue)
	{
		case NEAREST_TARGET:
		{
			newTarget = GetClosetSurvivor(specialInfected);
			if (!IsValidSurvivor(newTarget) || !IsPlayerAlive(newTarget)) { return Plugin_Continue; }
			curTarget = newTarget;
			SITL_CommitVictim(specialInfected, newTarget);
			return Plugin_Changed;
		}
		case PINNED_TARGET:
		{
			int livePinned = getTargetByPriority();
			if (IsValidSurvivor(livePinned) && IsPlayerAlive(livePinned))
			{
				GetEntPropVector(livePinned, Prop_Send, "m_vecOrigin", targetPos);
				if (GetVectorDistance(selfPos, targetPos) > g_hSpitRange.FloatValue) { return Plugin_Continue; }
				curTarget = livePinned;
				SITL_CommitVictim(specialInfected, livePinned);
				return Plugin_Changed;
			}
			// 无常规 4 控目标时，响应共享黑板的跨特感进攻协同信号（如队友刚胆汁/打倒/开撞）
			float coopAge, coopPos[3];
			int coopVictim;
			if (getSpitterCoopAttack(coopAge, coopPos, coopVictim)
				&& coopAge <= SPIT_COOP_WINDOW
				&& IsValidSurvivor(coopVictim) && IsPlayerAlive(coopVictim)
				&& !isSpitterTargetInvulnerable(coopVictim))
			{
				GetEntPropVector(coopVictim, Prop_Send, "m_vecOrigin", targetPos);
				if (GetVectorDistance(selfPos, targetPos) <= g_hSpitRange.FloatValue)
				{
					curTarget = coopVictim;
					SITL_CommitVictim(specialInfected, coopVictim);
					return Plugin_Changed;
				}
			}
		}
		case CROWDED_TARGET:
		{
			if (IsValidSurvivor(crowdedTarget) && IsPlayerAlive(crowdedTarget))
			{
				GetEntPropVector(crowdedTarget, Prop_Send, "m_vecOrigin", targetPos);
				if (GetVectorDistance(selfPos, targetPos) > g_hSpitRange.FloatValue) { return Plugin_Continue; }
				curTarget = crowdedTarget;
				SITL_CommitVictim(specialInfected, crowdedTarget);
				return Plugin_Changed;
			}
		}
	}
	return Plugin_Continue;
}

bool isAiSpitter(int client)
{
	return GetInfectedClass(client) == ZC_SPITTER && IsFakeClient(client);
}

// 空中被吃掉的那一口吐痰: 记下时间, 落地那一帧补按
void spitOweMark(int client)
{
	if (client < 1 || client > MaxClients) { return; }
	spitOweTime[client] = GetGameTime();
}

void spitOweClear(int client)
{
	if (client < 1 || client > MaxClients) { return; }
	spitOweTime[client] = 0.0;
}

bool spitOweTake(int client)
{
	if (client < 1 || client > MaxClients) { return false; }
	float owe = spitOweTime[client];
	spitOweClear(client);
	if (owe <= 0.0) { return false; }
	float now = GetGameTime();
	// 过期或换图后 GameTime 回卷都按没欠处理
	return owe <= now && now - owe <= SPIT_OWE_TTL;
}

// 技能还能不能放出去: m_nextActivationTimer 的时间戳已过。
// 吐痰期间引擎会把它顶到很远 (前摇) 再换成真正的冷却, 所以痰一出去这里就是 false。
// 读不到 ability 时按"还能放"处理, 维持旧行为。
bool spitReadyToFire(int client)
{
	int ability = GetEntPropEnt(client, Prop_Send, "m_customAbility");
	if (!IsValidEntity(ability)) { return true; }
	return GetGameTime() >= GetEntPropFloat(ability, Prop_Send, "m_nextActivationTimer", 1);
}

void delayStart(int client, int no)
{
	if (!IsValidClient(client)) { return; }
	clientDelay[client][no] = GetGameTime();
}

bool delayExpired(int client, int no, float ttl)
{
	return GetGameTime() - clientDelay[client][no] > ttl;
}

void getPinnedPriority()
{
	char priority[32] = {'\0'}, result[6][4];
	g_hPinnedPriority.GetString(priority, sizeof(priority));
	ExplodeString(priority, ",", result, 6, 4);
	for (int i = 0; i < 6; i++)
	{
		if (result[i][0] == '\0') { continue; }
		pinnedPriority[i] = StringToInt(result[i]);
	}
}

public Action checkPinnedAndCrowdTargetHandler(Handle timer)
{
	if (g_hTargetPolicy.IntValue == CROWDED_TARGET)
		crowdedTarget = getCrowdTarget();
	return Plugin_Continue;
}

int getTargetByPriority()
{
	int pummelTarget = -1, pouncedTarget = -1, pulledTarget = -1, jockedTarget = -1;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i)) { continue; }
		// 检测被撞
		if (GetEntPropEnt(i, Prop_Send, "m_pummelAttacker") > 0)
		{
			pummelTarget = i;
			continue;
		}
		// 检测被扑
		if (GetEntPropEnt(i, Prop_Send, "m_pounceAttacker") > 0)
		{
			pouncedTarget = i;
			continue;
		}
		// 检测被拉
		if (GetEntPropEnt(i, Prop_Send, "m_tongueOwner") > 0)
		{
			pulledTarget = i;
			continue;
		}
		// 检测被骑
		if (GetEntPropEnt(i, Prop_Send, "m_jockeyAttacker") > 0)
		{
			jockedTarget = i;
			continue;
		}
	}
	// 没有人被控：若 l4d_target_override 在场则直接跳过路程查询并把选靶权交还账本（优先胆汁/倒地），
	// 否则无分配选出路程最高生还者
	if (!IsValidSurvivor(pummelTarget) && !IsValidSurvivor(pouncedTarget) && !IsValidSurvivor(pulledTarget) && !IsValidSurvivor(jockedTarget))
	{
		if (LibraryExists("l4d_target_override"))
			return -1;

		int bestTarget = -1;
		float bestFlow = -1.0e9;
		for (int i = 1; i <= MaxClients; i++)
		{
			if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i)) { continue; }
			float flow = L4D2Direct_GetFlowDistance(i);
			if (flow != 0.0 && flow != -9999.0 && (bestTarget == -1 || flow > bestFlow))
			{
				bestFlow = flow;
				bestTarget = i;
			}
		}
		return bestTarget;
	}
	// 根据优先级选取被控玩家
	for (int i = 0; i < 6; i++)
	{
		switch (pinnedPriority[i])
		{
			case ZC_SMOKER: { if (IsValidSurvivor(pulledTarget)) { return pulledTarget; } }
			case ZC_HUNTER: { if (IsValidSurvivor(pouncedTarget)) { return pouncedTarget; } }
			case ZC_JOCKEY: { if (IsValidSurvivor(jockedTarget)) { return jockedTarget; } }
			case ZC_CHARGER: { if (IsValidSurvivor(pummelTarget)) { return pummelTarget; } }
		}
	}
	return -1;
}

int getCrowdTarget()
{
	static int i, j, index;
	static float selfPos[3], targetPos[3];
	static ArrayList flowList;
	flowList = new ArrayList(2);
	for (i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR	|| !IsPlayerAlive(i)) { continue; }
		GetClientAbsOrigin(i, selfPos);
		index = flowList.Push(i);
		// Push 只写入块内第一格，第二格（距离和）需要显式清零
		flowList.Set(index, 0.0, 1);
		for (j = 1; j <= MaxClients; j++)
		{
			if (!IsClientInGame(j) || GetClientTeam(j) != TEAM_SURVIVOR	|| !IsPlayerAlive(j) || i == j) { continue; }
			GetEntPropVector(j, Prop_Send, "m_vecOrigin", targetPos);
			flowList.Set(index, view_as<float>(flowList.Get(index, 1)) + GetVectorDistance(selfPos, targetPos), 1);
		}
	}
	if (flowList.Length < 1)
	{
		delete flowList;
		return -1;
	}
	flowList.SortCustom(sortByDistanceAsc);
	i = flowList.Get(0, 0);
	delete flowList;
	return i;
}

int sortByDistanceAsc(int index1, int index2, ArrayList array, Handle hndl)
{
	return FloatCompare(array.Get(index1, 1), array.Get(index2, 1));
}

// ===================== 有界等待控手 =====================

void spitHoldReset(int client)
{
	if (client < 1 || client > MaxClients) { return; }
	spitHoldActive[client] = false;
	spitHoldSpent[client] = false;
	spitHoldUntil[client] = 0.0;
	spitHoldLastDist[client] = 0.0;
	spitHoldNextScan[client] = 0.0;
	spitHoldStallScans[client] = 0;
	spitHoldTargetUserId[client] = 0;
}

// 结束这次等待并让这一口照常吐出去 (本口不再重新等)
void spitHoldFinish(int client)
{
	spitHoldActive[client] = false;
	spitHoldSpent[client] = true;
	spitHoldNextScan[client] = 0.0;
	spitHoldTargetUserId[client] = 0;
}

// 目标被控 / 倒地 / 挂边 / 死亡 / 断开时，立即让等待该目标的 Spitter 失效 0.1s 缓存
void spitHoldInvalidateTarget(int targetUserId)
{
	if (targetUserId <= 0)
		return;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (spitHoldTargetUserId[i] == targetUserId)
			spitHoldNextScan[i] = 0.0;
	}
}

// 读 l4d_target_override 账本里某只特感当前登记的目标; 插件不可用时返回 0
int spitLedgerVictim(int attacker)
{
	if (GetFeatureStatus(FeatureType_Native, "AnneTarget_GetVictim") != FeatureStatus_Available)
		return 0;
	return AnneTarget_GetVictim(attacker);
}

// Spitter 的原生吐痰目标可能与最近一次选靶记录不同。
int getSpitTarget(int spitter)
{
	int target = g_iSpitTargetOffset > 0 ? GetEntDataEnt2(spitter, g_iSpitTargetOffset) : spitLedgerVictim(spitter);
	return (IsValidSurvivor(target) && IsPlayerAlive(target)) ? target : 0;
}

bool spitIsImmobilized(int client)
{
	return GetEntPropEnt(client, Prop_Send, "m_pummelAttacker") > 0
		|| GetEntPropEnt(client, Prop_Send, "m_pounceAttacker") > 0
		|| GetEntPropEnt(client, Prop_Send, "m_tongueOwner") > 0
		|| GetEntPropEnt(client, Prop_Send, "m_jockeyAttacker") > 0
		|| IsClientIncapped(client)
		|| IsClientHanging(client);
}

// ===================== 共享黑板辅助（平滑速度 / 视线防抖 / 协同信号 / 无敌帧） =====================

void getSpitterTargetVelocity(int target, float vel[3])
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_GetTargetVelocity") == FeatureStatus_Available
		&& AnneAI_GetTargetVelocity(target, vel))
	{
		return;
	}
	GetEntPropVector(target, Prop_Data, "m_vecAbsVelocity", vel);
}

bool isSpitterWatchedBy(int spitter, int survivor, float maxAngleDeg)
{
	if (!IsValidSurvivor(survivor) || !IsPlayerAlive(survivor))
		return false;
	if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		|| GetFeatureStatus(FeatureType_Native, "AnneAI_IsSurvivorWatchingClient") != FeatureStatus_Available)
	{
		return false;
	}
	return AnneAI_IsSurvivorWatchingClient(survivor, spitter, maxAngleDeg, SPIT_WATCH_DEBOUNCE);
}

bool getSpitterCoopAttack(float &ageSec, float pos[3], int &victim)
{
	if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		|| GetFeatureStatus(FeatureType_Native, "AnneAI_GetRecentTeamAttack") != FeatureStatus_Available)
	{
		ageSec = 0.0;
		pos[0] = pos[1] = pos[2] = 0.0;
		victim = 0;
		return false;
	}
	return AnneAI_GetRecentTeamAttack(ageSec, pos, victim);
}

bool isSpitterTargetInvulnerable(int target)
{
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
		return false;
	if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		|| GetFeatureStatus(FeatureType_Native, "AnneAI_IsSurvivorInvulnerable") != FeatureStatus_Available)
	{
		return false;
	}
	return AnneAI_IsSurvivorInvulnerable(target);
}

// 安全 = 血量够、最近没挨打、没有能自由行动的生还者贴脸/高速逼近/持续瞄准。动不了或正在被牛抱走的人威胁不到 Spitter, 不算贴脸。
bool spitIsSafe(int spitter)
{
	int maxHealth = GetEntProp(spitter, Prop_Data, "m_iMaxHealth");
	if (maxHealth <= 0 || float(GetClientHealth(spitter)) / float(maxHealth) < SPIT_SAFE_HEALTH_RATIO)
		return false;
	if (GetGameTime() - spitLastHurtTime[spitter] < SPIT_SAFE_NO_DAMAGE_TIME)
		return false;
	float selfPos[3], pos[3], survVel[3], toSpitter[3];
	GetClientAbsOrigin(spitter, selfPos);
	float safeRangeSq = SPIT_SAFE_RANGE * SPIT_SAFE_RANGE;
	float rushRangeSq = SPIT_SAFE_RUSH_RANGE * SPIT_SAFE_RUSH_RANGE;
	float watchRangeSq = SPIT_SAFE_WATCH_RANGE * SPIT_SAFE_WATCH_RANGE;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i) || spitIsImmobilized(i)
			|| GetEntPropEnt(i, Prop_Send, "m_carryAttacker") > 0)
			continue;
		GetClientAbsOrigin(i, pos);
		float distSq = GetVectorDistance(selfPos, pos, true);
		if (distSq < safeRangeSq)
			return false;
		// 借助共享黑板平滑速度识别正向 Spitter 冲刺逼近的生还者，避免等控白给
		if (distSq < rushRangeSq)
		{
			getSpitterTargetVelocity(i, survVel);
			MakeVectorFromPoints(pos, selfPos, toSpitter);
			toSpitter[2] = 0.0;
			if (AIPathMovement_NormalizeHorizontal(toSpitter)
				&& (survVel[0] * toSpitter[0] + survVel[1] * toSpitter[1]) >= SPIT_SAFE_RUSH_SPEED)
			{
				return false;
			}
		}
		// 借助共享黑板防抖视线识别正在稳定架枪瞄准自己的生还者，立即出痰
		if (distSq < watchRangeSq && isSpitterWatchedBy(spitter, i, 45.0))
			return false;
	}
	return true;
}

// 只等针对同一人的控制。AI 查选靶记录，真人内鬼查准星，已经被抱走的目标等落地。
bool spitFindIncomingControl(int target, float &distOut)
{
	if (GetEntPropEnt(target, Prop_Send, "m_carryAttacker") > 0)
	{
		distOut = 0.0;
		return true;
	}

	float targetPos[3], pos[3];
	GetClientAbsOrigin(target, targetPos);
	bool found = false;
	distOut = 0.0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_INFECTED || !IsPlayerAlive(i))
			continue;
		int zc = GetInfectedClass(i);
		if (zc != ZC_SMOKER && zc != ZC_HUNTER && zc != ZC_JOCKEY && zc != ZC_CHARGER)
			continue;
		if (GetEntProp(i, Prop_Send, "m_isGhost") || IsPinningSurvivor(i))
			continue;
		GetClientAbsOrigin(i, pos);
		float dist = GetVectorDistance(pos, targetPos);
		if (dist > SPIT_HOLD_COMMIT_RANGE)
			continue;
		if ((IsFakeClient(i) ? spitLedgerVictim(i) : GetClientAimTarget(i, true)) != target)
			continue;
		if (!found || dist < distOut)
		{
			distOut = dist;
			found = true;
		}
	}
	return found;
}

/**
 * true = 这一帧先不吐。
 * 只推迟不取消: 目标被控住、控手到不了、超时、停滞或自身危险时都立刻放行这一口。
 * 全分支统一按 SPIT_HOLD_SCAN_INTERVAL (0.1s) 节流目标/被控/安全/控手扫描，
 * 并由目标被控/倒地/死亡/断开及自身受伤事件即时失效缓存，避免 100Hz 重复扫全员。
 */
bool spitHoldShouldSuppress(int spitter, int target)
{
	if (!g_hHoldForControl.BoolValue)
	{
		if (spitHoldActive[spitter]) { spitHoldFinish(spitter); }
		return false;
	}
	if (spitHoldSpent[spitter])
		return false;

	float now = GetGameTime();
	// 换图或 GameTime 回卷兜底
	if (spitHoldNextScan[spitter] > now + SPIT_HOLD_SCAN_INTERVAL)
		spitHoldNextScan[spitter] = 0.0;

	if (spitHoldActive[spitter])
	{
		if (now >= spitHoldUntil[spitter])
		{
			spitHoldFinish(spitter);
			return false;
		}
		if (now < spitHoldNextScan[spitter])
			return true;
	}
	else if (now < spitHoldNextScan[spitter])
	{
		return false;
	}

	spitHoldNextScan[spitter] = now + SPIT_HOLD_SCAN_INTERVAL;

	// 避开生还者无敌帧（刚被救起/刚解控）：仅在自身安全且未耗尽等待额度时短暂压住这一口
	if (target > 0 && isSpitterTargetInvulnerable(target))
	{
		if (!spitIsSafe(spitter))
		{
			spitHoldTargetUserId[spitter] = 0;
			if (spitHoldActive[spitter]) { spitHoldFinish(spitter); }
			return false;
		}
		if (!spitHoldActive[spitter])
		{
			spitHoldActive[spitter] = true;
			spitHoldUntil[spitter] = now + SPIT_INVULN_HOLD_TIME;
			spitHoldLastDist[spitter] = 0.0;
			spitHoldStallScans[spitter] = 0;
			spitHoldTargetUserId[spitter] = GetClientUserId(target);
		}
		return true;
	}

	// 目标已经动不了 (被控 / 倒地 / 挂边), 现在吐正好
	if (target <= 0 || spitIsImmobilized(target))
	{
		spitHoldTargetUserId[spitter] = 0;
		if (spitHoldActive[spitter]) { spitHoldFinish(spitter); }
		return false;
	}
	if (!spitIsSafe(spitter))
	{
		spitHoldTargetUserId[spitter] = 0;
		if (spitHoldActive[spitter]) { spitHoldFinish(spitter); }
		return false;
	}

	float dist;
	if (!spitHoldActive[spitter])
	{
		if (!spitFindIncomingControl(target, dist))
		{
			spitHoldTargetUserId[spitter] = 0;
			return false;
		}
		float wait = dist / SPIT_HOLD_APPROACH_SPEED;
		if (wait < SPIT_HOLD_MIN_TIME) { wait = SPIT_HOLD_MIN_TIME; }
		if (wait > SPIT_HOLD_MAX_TIME) { wait = SPIT_HOLD_MAX_TIME; }
		spitHoldActive[spitter] = true;
		spitHoldUntil[spitter] = now + wait;
		spitHoldLastDist[spitter] = dist;
		spitHoldStallScans[spitter] = 0;
		spitHoldTargetUserId[spitter] = GetClientUserId(target);
		return true;
	}

	if (!spitFindIncomingControl(target, dist))
	{
		spitHoldFinish(spitter);
		return false;
	}
	// 控手没有在靠近 (被挡住 / 在绕路), 连续几次就不等了
	if (dist >= spitHoldLastDist[spitter] - 1.0)
	{
		if (++spitHoldStallScans[spitter] >= SPIT_HOLD_STALL_SCANS)
		{
			spitHoldFinish(spitter);
			return false;
		}
	}
	else
	{
		spitHoldStallScans[spitter] = 0;
	}
	spitHoldLastDist[spitter] = dist;
	return true;
}

// ===================== 严格单发正常冷却：CSpitterProjectile::Create 抛物线越障/补控优化 =====================

void initSpitterBallisticDetour()
{
	shutdownSpitterBallisticDetour();
	if (GetFeatureStatus(FeatureType_Native, "DynamicDetour.FromConf") != FeatureStatus_Available)
		return;

	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "gamedata/%s.txt", SPIT_ARC_GAMEDATA);
	if (!FileExists(path))
		return;

	GameData gd = new GameData(SPIT_ARC_GAMEDATA);
	if (gd == null)
		return;

	g_iSpitTargetOffset = gd.GetOffset("Spitter::m_hSpitTarget");
	if (g_iSpitTargetOffset <= 0)
	{
		delete gd;
		LogMessage("[ai_spitter_3] No verified spit target offset. Keeping native spit trajectories.");
		return;
	}
	g_hDetourSpitCreate = DynamicDetour.FromConf(gd, SPIT_ARC_FUNCTION);
	delete gd;

	if (g_hDetourSpitCreate == null)
	{
		LogError("[ai_spitter_3] Failed to setup %s detour from %s; ballistic arc disabled.", SPIT_ARC_FUNCTION, SPIT_ARC_GAMEDATA);
		return;
	}

	if (!g_hDetourSpitCreate.Enable(Hook_Pre, OnSpitterProjectileCreatePre))
	{
		LogError("[ai_spitter_3] Failed to enable %s Pre detour; ballistic arc disabled.", SPIT_ARC_FUNCTION);
		delete g_hDetourSpitCreate;
		g_hDetourSpitCreate = null;
	}
}

void shutdownSpitterBallisticDetour()
{
	if (g_hDetourSpitCreate != null)
	{
		g_hDetourSpitCreate.Disable(Hook_Pre, OnSpitterProjectileCreatePre);
		delete g_hDetourSpitCreate;
		g_hDetourSpitCreate = null;
	}
}

void predictSpitBallisticAimPos(int target, bool immobilized, float leadSec, const float rawTargetPos[3], float outAim[3])
{
	outAim = rawTargetPos;
	if (!immobilized && leadSec > 0.02)
	{
		if (leadSec > SPIT_ARC_MAX_LEAD)
			leadSec = SPIT_ARC_MAX_LEAD;
		float pred[3];
		if (AnneAI_PredictTargetPosSafe(target, leadSec, pred))
		{
			outAim[0] = pred[0];
			outAim[1] = pred[1];
		}
	}
	outAim[2] = rawTargetPos[2] + SPIT_ARC_AIM_Z_OFFSET;
}

bool solveSpitLowArc(const float startPos[3], const float aimPos[3], float speed, float gravity, float outVel[3], float &outFlight)
{
	float dx = aimPos[0] - startPos[0];
	float dy = aimPos[1] - startPos[1];
	float dz = aimPos[2] - startPos[2];
	float horiz = SquareRoot(dx * dx + dy * dy);
	if (horiz < 1.0 || speed <= 100.0 || gravity <= 1.0)
		return false;

	float s2 = speed * speed;
	float s4 = s2 * s2;
	float disc = s4 - gravity * (gravity * horiz * horiz + 2.0 * dz * s2);
	if (disc < 0.0)
		return false;

	float tanTheta = (s2 - SquareRoot(disc)) / (gravity * horiz);
	float pitchRad = ArcTangent(tanTheta);
	if (RadToDeg(pitchRad) > SPIT_ARC_MAX_PITCH_DEG)
		return false;

	float cosT = Cosine(pitchRad);
	if (cosT <= 0.05)
		return false;

	float flight = horiz / (speed * cosT);
	if (flight < SPIT_ARC_MIN_FLIGHT || flight > SPIT_ARC_MAX_FLIGHT)
		return false;

	float invH = 1.0 / horiz;
	float vh = speed * cosT;
	outVel[0] = dx * invH * vh;
	outVel[1] = dy * invH * vh;
	outVel[2] = speed * Sine(pitchRad);
	outFlight = flight;
	return true;
}

bool solveSpitTimedArc(const float startPos[3], const float aimPos[3], float flight, float speedCap, float gravity, float outVel[3])
{
	if (flight < SPIT_ARC_MIN_FLIGHT || flight > SPIT_ARC_MAX_FLIGHT || gravity <= 1.0)
		return false;

	float dx = aimPos[0] - startPos[0];
	float dy = aimPos[1] - startPos[1];
	float dz = aimPos[2] - startPos[2];
	float horiz = SquareRoot(dx * dx + dy * dy);
	if (horiz < SPIT_ARC_MIN_RANGE * 0.8 || horiz > SPIT_ARC_MAX_RANGE * 1.05)
		return false;

	outVel[0] = dx / flight;
	outVel[1] = dy / flight;
	outVel[2] = (dz + 0.5 * gravity * flight * flight) / flight;

	float speedSq = outVel[0] * outVel[0] + outVel[1] * outVel[1] + outVel[2] * outVel[2];
	if (speedSq <= 1.0 || speedSq > speedCap * speedCap)
		return false;

	float vh = SquareRoot(outVel[0] * outVel[0] + outVel[1] * outVel[1]);
	if (vh <= 1.0)
		return false;
	if (RadToDeg(ArcTangent(outVel[2] / vh)) > SPIT_ARC_MAX_PITCH_DEG)
		return false;

	return true;
}

bool TR_SpitArcFilter(int entity, int contentsMask)
{
	if (entity == g_iArcTraceOwner || entity == g_iArcTraceTarget)
		return false;
	if (entity >= 1 && entity <= MaxClients && IsClientInGame(entity) && GetClientTeam(entity) == TEAM_INFECTED)
		return false;
	if (entity > MaxClients && IsValidEntity(entity))
	{
		char cls[32];
		GetEntityClassname(entity, cls, sizeof(cls));
		if (strcmp(cls, "infected") == 0 || strcmp(cls, "witch") == 0)
			return false;
	}
	return true;
}

bool isSpitArcClear(int owner, int target, const float startPos[3], const float vel[3], float gravity, float flight)
{
	static const float mins[3] = { -4.0, -4.0, -4.0 };
	static const float maxs[3] = {  4.0,  4.0,  4.0 };

	float checkEnd = flight * 0.94;
	if (checkEnd <= 0.02)
		return false;

	g_iArcTraceOwner = owner;
	g_iArcTraceTarget = target;

	float prev[3], curr[3];
	prev = startPos;
	for (int step = 1; step <= SPIT_ARC_TRACE_STEPS; step++)
	{
		float t = checkEnd * (float(step) / float(SPIT_ARC_TRACE_STEPS));
		curr[0] = startPos[0] + vel[0] * t;
		curr[1] = startPos[1] + vel[1] * t;
		curr[2] = startPos[2] + vel[2] * t - 0.5 * gravity * t * t;

		Handle tr = TR_TraceHullFilterEx(prev, curr, mins, maxs, MASK_SOLID, TR_SpitArcFilter);
		bool blocked = TR_StartSolid(tr) || TR_DidHit(tr);
		delete tr;
		if (blocked)
			return false;
		prev = curr;
	}
	return true;
}

MRESReturn OnSpitterProjectileCreatePre(DHookReturn hReturn, DHookParam hParams)
{
	#pragma unused hReturn
	if (hParams.IsNull(1) || hParams.IsNull(3) || hParams.IsNull(5))
		return MRES_Ignored;

	int owner = hParams.Get(5);
	if (owner < 1 || owner > MaxClients || !IsClientInGame(owner) || !IsPlayerAlive(owner) || !isAiSpitter(owner))
		return MRES_Ignored;

	spitWindupUntil[owner] = 0.0;
	float startPos[3], origVel[3];
	hParams.GetVector(1, startPos);
	hParams.GetVector(3, origVel);

	int target = GetClientOfUserId(spitArcTargetUserId[owner]);
	spitArcTargetUserId[owner] = 0;
	if (!g_hBallisticArc.BoolValue || target <= 0 || target != getSpitTarget(owner))
		return MRES_Ignored;
	int ability = GetEntPropEnt(owner, Prop_Send, "m_customAbility");
	if (ability <= MaxClients || !IsValidEntity(ability) || !HasEntProp(ability, Prop_Send, "m_bHasBeenActivated")
		|| !GetEntProp(ability, Prop_Send, "m_bHasBeenActivated"))
		return MRES_Ignored;

	float baseGravity = (g_hGravity != null && g_hGravity.FloatValue > 1.0) ? g_hGravity.FloatValue : SPIT_ARC_DEFAULT_GRAVITY;
	float effGravity = baseGravity * SPIT_PROJ_GRAVITY_SCALE;

	// 严格钳制在原版初速上限内，绝不超速作弊；并硬拦截低速掉酸/非正常吐酸调用
	float origSpeed = GetVectorLength(origVel);
	if (origSpeed < 200.0)
		return MRES_Ignored;

	float speedCap = (g_hSpitVelocity != null && g_hSpitVelocity.FloatValue > 100.0) ? g_hSpitVelocity.FloatValue : SPIT_ARC_DEFAULT_SPEED;
	if (origSpeed < speedCap)
		speedCap = origSpeed;

	float rawTargetPos[3];
	GetClientAbsOrigin(target, rawTargetPos);
	bool immobilized = spitIsImmobilized(target);

	float rawDist = GetVectorDistance(startPos, rawTargetPos);
	if (rawDist < SPIT_ARC_MIN_RANGE || rawDist > SPIT_ARC_MAX_RANGE)
		return MRES_Ignored;
	float estFlight = rawDist / (speedCap * 0.88);
	if (estFlight < 0.10)
		estFlight = 0.10;
	else if (estFlight > 0.90)
		estFlight = 0.90;

	float aimPos[3], candVel[3];
	float lowFlight = 0.0;
	bool hasSolution = false;

	// 1. 优先求解最快低弧（动态目标做 1 次飞行时长自洽精修）
	predictSpitBallisticAimPos(target, immobilized, estFlight, rawTargetPos, aimPos);
	float predDist = GetVectorDistance(startPos, aimPos);
	if (predDist >= SPIT_ARC_MIN_RANGE && predDist <= SPIT_ARC_MAX_RANGE
		&& solveSpitLowArc(startPos, aimPos, speedCap, effGravity, candVel, lowFlight))
	{
		if (!immobilized && FloatAbs(lowFlight - estFlight) > 0.08)
		{
			float refinedAim[3], refinedVel[3], refinedFlight;
			predictSpitBallisticAimPos(target, false, lowFlight, rawTargetPos, refinedAim);
			float refDist = GetVectorDistance(startPos, refinedAim);
			if (refDist >= SPIT_ARC_MIN_RANGE && refDist <= SPIT_ARC_MAX_RANGE
				&& solveSpitLowArc(startPos, refinedAim, speedCap, effGravity, refinedVel, refinedFlight))
			{
				aimPos = refinedAim;
				candVel = refinedVel;
				lowFlight = refinedFlight;
			}
		}

		if (isSpitArcClear(owner, target, startPos, candVel, effGravity, lowFlight))
			hasSolution = true;
	}

	// 2. 低弧被矮墙/栏杆/掩体阻挡时，尝试 3 档中弧越障（全程限制飞行时间 <= 1.32s < 1.5s 引信，且 |v| <= speedCap）
	if (!hasSolution)
	{
		float baseFlight = (lowFlight >= SPIT_ARC_MIN_FLIGHT) ? lowFlight : estFlight;
		static const float arcFlightOffsets[3] = { 0.24, 0.48, 0.72 };
		for (int i = 0; i < sizeof(arcFlightOffsets); i++)
		{
			float tryFlight = baseFlight + arcFlightOffsets[i];
			if (tryFlight > SPIT_ARC_MAX_FLIGHT)
				tryFlight = SPIT_ARC_MAX_FLIGHT;
			if (tryFlight <= baseFlight + 0.06)
				continue;

			predictSpitBallisticAimPos(target, immobilized, tryFlight, rawTargetPos, aimPos);
			float midDist = GetVectorDistance(startPos, aimPos);
			if (midDist < SPIT_ARC_MIN_RANGE || midDist > SPIT_ARC_MAX_RANGE)
				continue;

			if (solveSpitTimedArc(startPos, aimPos, tryFlight, speedCap, effGravity, candVel)
				&& isSpitArcClear(owner, target, startPos, candVel, effGravity, tryFlight))
			{
				hasSolution = true;
				break;
			}
		}
	}

	if (!hasSolution)
		return MRES_Ignored;

	// 最终防越界与 NaN 校验：绝不允许超过原版初速上限
	if (candVel[0] != candVel[0] || candVel[1] != candVel[1] || candVel[2] != candVel[2])
		return MRES_Ignored;

	// 只限制水平方向的修正，保留同方向越障需要的仰角。
	float arcDir[3];
	arcDir = candVel;
	if (!AIPathMovement_NormalizeHorizontal(origVel) || !AIPathMovement_NormalizeHorizontal(arcDir)
		|| GetVectorDotProduct(origVel, arcDir) < Cosine(DegToRad(SPIT_ARC_MAX_YAW_DEG)))
		return MRES_Ignored;

	float finalSpeed = GetVectorLength(candVel);
	if (finalSpeed <= 1.0)
		return MRES_Ignored;
	if (finalSpeed > speedCap)
	{
		float scale = speedCap / finalSpeed;
		candVel[0] *= scale;
		candVel[1] *= scale;
		candVel[2] *= scale;
	}

	// 仅修改这唯一一发正常吐酸投射物的 vecVelocity，绝不多吐、绝不改冷却
	hParams.SetVector(3, candVel);
	return MRES_ChangedHandled;
}
