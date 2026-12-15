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
#include <actions>
#define REQUIRE_EXTENSIONS

#define CVAR_FLAG FCVAR_NONE
#define EYE_ANGLE_UP_HEIGHT 15.0
#define COMMAND_INTERVAL 1.0
#define PLAYER_HEIGHT 72.0
// 平滑转身：对准判定容差、单个目标最长转向时间与对准后最长停留时间（秒，独立于服务器 tickrate）
#define SPRAY_ALIGN_TOLERANCE 2.0
#define SPRAY_TURN_MAX_TIME 1.2
#define SPRAY_DWELL_HUMAN_TIME 0.10
#define SPRAY_DWELL_PARTICLE_TIME 0.35
#define SPRAY_REFRESH_INTERVAL 0.12
#define SPRAY_COOP_WINDOW 2.5
#define SHOVE_SUPPRESS_TIME 1.5
#define BOOMER_SHOVE_REACT_ARM_TTL 2.2
#define BOOMER_SHOVE_EVADE_TIME 0.55
#define BOOMER_STUCK_EVADE_TIME 0.45
// 排序键偏移：普通目标整体后移一圈，倒地 / 被控目标恒排在前面
#define SPRAY_HELPLESS_SORT_OFFSET 360.0
// 被挡住的倒地 / 被控目标再后移一圈：先扫能直接喷到的人，最后再试这些人
#define SPRAY_HIDDEN_SORT_OFFSET 720.0
#define DEBUG_ALL 0

enum AimType
{
	AimEye,
	AimBody,
	AimChest
};

public Plugin myinfo = 
{
		name 			= "Ai Boomer 3.0",
	author 			= "夜羽真白",
		description 	= "Ai Boomer 增强 3.0（anne_nextbot Path Follow）",
		version 		= "3.0.15",
	url 			= "https://steamcommunity.com/id/saku_ra/"
}

ConVar
	g_hAllowBhop,
	g_hBhopSpeed,
	g_hBhopFirstHopRatio,
	g_hBhopMaxSpeed,
	g_hBhopStartDistance,
	g_hJumpVomit,
	g_hPathBhop,
	g_hPathLookAheadDepth,
	g_hPathLaneOffset,
	g_hUpVision,
	g_hTurnVision,
	g_hBileFindRange,
	g_hVomitRange,
	g_hVomitMaxDmgDist,
	g_hHumanVomit,
	g_hTurnInterval,
	g_hAllowAutoFrame,
	g_hSprayTurnRate,
	g_hActionReflex;

// Actions.ext 原生反射状态（OnShoved / OnStuck，无 actions.ext 时自动降级）
bool
	g_bActionsExtReady = false,
	g_bBoomerShoveArmed[MAXPLAYERS + 1] = { false, ... };
int
	g_iBoomerLastShovedTick[MAXPLAYERS + 1] = { -1, ... },
	g_iBoomerLastStuckTick[MAXPLAYERS + 1] = { -1, ... },
	g_iBoomerShoveSide[MAXPLAYERS + 1] = { 1, ... },
	g_iBoomerStuckSide[MAXPLAYERS + 1] = { 1, ... };
float
	g_fBoomerShoveArmExpire[MAXPLAYERS + 1] = { 0.0, ... },
	g_fBoomerShoveEvadeUntil[MAXPLAYERS + 1] = { 0.0, ... },
	g_fBoomerStuckEvadeUntil[MAXPLAYERS + 1] = { 0.0, ... },
	g_fBoomerStuckLastJump[MAXPLAYERS + 1] = { 0.0, ... },
	g_vecBoomerShoveAway[MAXPLAYERS + 1][3];

// 上一帧是否在喷吐，用来识别喷吐开始与结束的边沿
bool
	wasSpraying[MAXPLAYERS + 1] = { false, ... };

// 被推后的短暂抑制截止时间（独立于引擎 z_vomit_interval 冷却，不覆盖自然冷却）
float
	g_fShoveSuppressUntil[MAXPLAYERS + 1] = { 0.0, ... },
	g_fVomitRetryAt[MAXPLAYERS + 1];

// 喷吐期间插件自己维护的视角（不读 bot 每帧被 AI 改写的眼角），以及当前目标已转向/停留的时间（秒）
float
	sprayAim[MAXPLAYERS + 1][3],
	sprayTurnElapsed[MAXPLAYERS + 1],
	sprayDwellElapsed[MAXPLAYERS + 1];

// 当前扫喷目标队列索引与动态补扫状态
int
	sprayTargetIndex[MAXPLAYERS + 1];
float
	g_fSprayNextRefresh[MAXPLAYERS + 1] = { 0.0, ... };
bool
	g_bSprayQueuedVisible[MAXPLAYERS + 1][MAXPLAYERS + 1];

// Lists
ArrayList
	targetList[MAXPLAYERS + 1] = { null };

// 最近生还者缓存（GetClosetSurvivor 内部有排序开销，无需每帧刷新）
#define CLOSEST_TARGET_CACHE_TIME 0.2
int cachedClosestTarget[MAXPLAYERS + 1] = { 0, ... };
float nextClosestTargetRefresh[MAXPLAYERS + 1] = { 0.0, ... };

// 喷吐前主目标直视短缓存（防贴墙空喷的同时控制 Trace 频次）
#define VOMIT_SIGHT_CACHE_TIME 0.05
int g_iVomitSightTarget[MAXPLAYERS + 1] = { 0, ... };
float g_fVomitSightExpiry[MAXPLAYERS + 1] = { 0.0, ... };
bool g_bVomitSightResult[MAXPLAYERS + 1] = { false, ... };

int GetCachedClosestSurvivor(int client)
{
	float now = GetGameTime();
	int cached = cachedClosestTarget[client];
	if (now < nextClosestTargetRefresh[client] && IsValidSurvivor(cached) && IsPlayerAlive(cached))
		return cached;

	cached = GetClosetSurvivor(client);
	cachedClosestTarget[client] = cached;
	nextClosestTargetRefresh[client] = now + CLOSEST_TARGET_CACHE_TIME;
	return cached;
}

public void OnPluginStart()
{
	// CreateConVars
	g_hAllowBhop = CreateConVar("ai_BoomerBhop", "1", "是否开启 Boomer 连跳", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hBhopSpeed = CreateConVar("ai_BoomerBhopSpeed", "150.0", "Boomer 连跳推力, 落地后紧接着再起跳时追加, 从跑动直接起跳的第一跳按 ai_BoomerBhopFirstHopRatio 折算", CVAR_FLAG, true, 0.0);
	g_hBhopFirstHopRatio = CreateConVar("ai_BoomerBhopFirstHopRatio", "0.8", "从跑动直接起跳的第一跳可拿到的推力比例, 0.0=不加推力, 1.0=与落地跳相同 (旧行为)", CVAR_FLAG, true, 0.0, true, 1.0);
	// Boomer 使用独立的水平速度上限；动态难度按本职业六档值配置，不再与 Charger 上限联动
	g_hBhopMaxSpeed = CreateConVar("ai_BoomerBhopMaxSpeed", "1000.0", "Boomer 连跳的最大水平速度, 0=不限制", CVAR_FLAG, true, 0.0);
	g_hBhopStartDistance = CreateConVar("ai_BoomerBhopStartDistance", "2500.0", "Boomer 距离最近生还者多远时开始连跳", CVAR_FLAG, true, 0.0);
	g_hJumpVomit = CreateConVar("ai_BoomerJumpVomit", "0", "是否允许 Boomer 已在空中时主动喷吐；不额外强制起跳，原连跳逻辑照常", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hPathBhop = CreateConVar("ai_boomer3_path_bhop", "1", "是否优先使用 anne_nextbot 路径前视连跳", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hPathLookAheadDepth = CreateConVar("ai_boomer3_path_lookahead_depth", "5", "路径连跳最大前视节点数", CVAR_FLAG, true, 1.0, true, 16.0);
	g_hPathLaneOffset = CreateConVar("ai_boomer3_path_lane_offset", "10.0", "路径连跳的最大稳定侧向分流距离", CVAR_FLAG, true, 0.0, true, 40.0);
	g_hUpVision = CreateConVar("ai_BoomerUpVision", "1", "Boomer 喷吐时是否上抬视角", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hTurnVision = CreateConVar("ai_BoomerTurnVision", "1", "Boomer 喷吐时是否旋转视角", CVAR_FLAG, true, 0.0, true, 1.0);

	// 保留旧强喷 ConVar 仅作配置兼容；禁止脚本直接给生还者刷胆汁状态，命中完全交给引擎喷吐判定
	CreateConVar("ai_BoomerForceBile", "0", "保留兼容旧配置（已废弃，不再强制给生还者刷胆汁状态）", CVAR_FLAG, true, 0.0, true, 1.0);

	g_hBileFindRange = CreateConVar("ai_BoomerBileFindRange", "300", "在这个距离内有被控或倒地的生还 Boomer 会优先攻击，0 = 禁用", CVAR_FLAG, true, 0.0);
	g_hTurnInterval = CreateConVar("ai_BoomerTurnInterval", "15", "ai_BoomerSprayTurnRate = 0 且关闭自动计算时，按 30 tick 折算每个目标的停留帧数", CVAR_FLAG, true, 0.0);
	CreateConVar("ai_BoomerDegreeForceBile", "0", "保留兼容旧配置（已废弃，不再强制给生还者刷胆汁状态）", CVAR_FLAG, true, 0.0);
	g_hAllowAutoFrame = CreateConVar("ai_BoomerAutoFrame", "1", "ai_BoomerSprayTurnRate = 0 时是否按夹角自动计算停留时间", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hSprayTurnRate = CreateConVar("ai_BoomerSprayTurnRate", "120.0", "喷吐时每秒最多转多少度（按 tick 时间步进），像真人一样依次扫过目标；0 = 直接对准", CVAR_FLAG, true, 0.0, true, 720.0);
	g_hActionReflex = CreateConVar("ai_boomer3_action_reflex", "1", "启用原生 Actions OnShoved/OnStuck 事件反射（被推拉距变向与受卡脱困，无 actions.ext 自动降级）", CVAR_FLAG, true, 0.0, true, 1.0);

	/* 其他 Cvar */
	g_hVomitRange = FindConVar("z_vomit_range");
	g_hVomitMaxDmgDist = FindConVar("z_vomit_maxdamagedist");

	// HookEvents
	HookEvent("player_spawn", evt_PlayerSpawn);
	HookEvent("player_death", evt_PlayerDeath);
	HookEvent("player_shoved", evt_PlayerShoved);
	HookEvent("round_start", evt_RoundStart);
	RefreshBoomerActionsAvailability();
}

public void OnAllPluginsLoaded()
{
	RefreshBoomerActionsAvailability();
	if (!LibraryExists(ANNE_NEXTBOT_LIBRARY) || !AnneNextBot_IsActive())
		SetFailState("ai_boomer3 requires anne_nextbot");
	if (!AIPathSnapshot_Setup())
		SetFailState("ai_boomer3 failed to prepare path snapshot calls");
	if (!AnneNextBot_SetPathConsumer(AnneNextBotPathConsumer_Boomer, true))
		SetFailState("ai_boomer3 failed to enable the anne_nextbot path broker");
	g_hHumanVomit = FindConVar("l4d2_boomer_human_vomit");
}

public void OnConfigsExecuted()
{
	if (g_hHumanVomit == null)
		g_hHumanVomit = FindConVar("l4d2_boomer_human_vomit");
}

public void OnMapEnd()
{
	for (int i = 0; i <= MaxClients; i++)
		ResetBoomerState(i);
}

public void OnPluginEnd()
{
	if (LibraryExists(ANNE_NEXTBOT_LIBRARY))
	{
		AnneNextBot_SetPathConsumer(AnneNextBotPathConsumer_Boomer, false);
	}
	for (int i = 0; i < MAXPLAYERS + 1; i++)
	{
		ResetBoomerState(i);
		delete targetList[i];
		targetList[i] = null;
	}
}

public void OnClientDisconnect(int client)
{
	ResetBoomerState(client);
	AIPathMovement_Reset(client);
	AIPathMovement_ResetHopChain(client);
}

public void AnneNextBot_OnBoomerPathSnapshotUpdated(int client)
{
    if (IsBoomer(client) && !AIPathSnapshot_IsReady(client))
        AIPathMovement_Reset(client);
}

/* 回合开始，重置状态 */
public void evt_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	for (int i = 0; i < MAXPLAYERS + 1; i++)
	{
		ResetBoomerState(i);
		cachedClosestTarget[i] = 0;
		nextClosestTargetRefresh[i] = 0.0;
		AIPathMovement_Reset(i);
		AIPathMovement_ResetHopChain(i);
	}
}

public void evt_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client >= 1 && client <= MaxClients)
		ResetBoomerState(client);
}

public void evt_PlayerShoved(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	if (!IsBoomer(client)) { return; }
	RecordBoomerShoved(client, attacker);
}

public void evt_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (!IsBoomer(client)) { return; }
	ResetBoomerState(client);
	AIPathMovement_Reset(client);
	AIPathMovement_ResetHopChain(client);
	// Build ArrayList
	if (targetList[client] != null) { targetList[client].Clear(); }
	else { targetList[client] = new ArrayList(2); }
}

void ResetSprayQueue(int client)
{
	if (client < 0 || client > MaxClients) { return; }
	if (targetList[client] != null) { targetList[client].Clear(); }
	sprayTargetIndex[client] = 0;
	sprayTurnElapsed[client] = 0.0;
	sprayDwellElapsed[client] = 0.0;
	g_fSprayNextRefresh[client] = 0.0;
	for (int i = 0; i <= MaxClients; i++)
		g_bSprayQueuedVisible[client][i] = false;
}

void ResetBoomerState(int client)
{
	if (client < 0 || client > MaxClients) { return; }
	ResetSprayQueue(client);
	wasSpraying[client] = false;
	g_fShoveSuppressUntil[client] = 0.0;
	g_fVomitRetryAt[client] = 0.0;
	cachedClosestTarget[client] = 0;
	nextClosestTargetRefresh[client] = 0.0;
	g_iVomitSightTarget[client] = 0;
	g_fVomitSightExpiry[client] = 0.0;
	g_bVomitSightResult[client] = false;
	g_bBoomerShoveArmed[client] = false;
	g_iBoomerLastShovedTick[client] = -1;
	g_iBoomerLastStuckTick[client] = -1;
	g_fBoomerShoveArmExpire[client] = 0.0;
	g_fBoomerShoveEvadeUntil[client] = 0.0;
	g_fBoomerStuckEvadeUntil[client] = 0.0;
	g_fBoomerStuckLastJump[client] = 0.0;
	g_vecBoomerShoveAway[client][0] = 0.0;
	g_vecBoomerShoveAway[client][1] = 0.0;
	g_vecBoomerShoveAway[client][2] = 0.0;
}

bool CanSeeVomitTarget(int client, int target, const float selfEye[3], const float targetEye[3])
{
	float now = GetGameTime();
	int targetUserId = GetClientUserId(target);
	if (targetUserId != 0
		&& g_iVomitSightTarget[client] == targetUserId
		&& now < g_fVomitSightExpiry[client])
	{
		return g_bVomitSightResult[client];
	}

	Handle hTrace = TR_TraceRayFilterEx(selfEye, targetEye, MASK_VISIBLE, RayType_EndPoint, TR_VomitClientFilter, client);
	int hitEnt = TR_DidHit(hTrace) ? TR_GetEntityIndex(hTrace) : -1;
	bool visible = (hitEnt == -1 || hitEnt == target || IsValidSurvivor(hitEnt));
	delete hTrace;

	g_iVomitSightTarget[client] = targetUserId;
	g_fVomitSightExpiry[client] = now + VOMIT_SIGHT_CACHE_TIME;
	g_bVomitSightResult[client] = visible;
	return visible;
}

bool IsHumanVomitActive()
{
	return g_hHumanVomit != null && g_hHumanVomit.BoolValue;
}

bool IsVomitAbilityReady(int ability)
{
	return IsValidEntity(ability) && GetGameTime() >= GetEntPropFloat(ability, Prop_Send, "m_nextActivationTimer", 1);
}

bool IsBoomerSpraying(int client)
{
	if (!IsBoomer(client) || !IsPlayerAlive(client) || L4D_IsPlayerStaggering(client))
		return false;
	int ability = GetEntPropEnt(client, Prop_Send, "m_customAbility");
	return IsValidEntity(ability) && GetEntProp(ability, Prop_Send, "m_isSpraying") != 0;
}

bool IsShoveSuppressed(int client)
{
	return g_fShoveSuppressUntil[client] > GetGameTime();
}

float GetEffectiveSprayRange()
{
	float range = (g_hVomitRange != null) ? g_hVomitRange.FloatValue : 300.0;
	if (IsHumanVomitActive() && g_hVomitMaxDmgDist != null && g_hVomitMaxDmgDist.FloatValue > 0.0)
		return g_hVomitMaxDmgDist.FloatValue;
	return range;
}

float GetSprayDwellTime(float turnAngle)
{
	if (g_hSprayTurnRate.FloatValue > 0.0)
		return IsHumanVomitActive() ? SPRAY_DWELL_HUMAN_TIME : SPRAY_DWELL_PARTICLE_TIME;

	float dwell = g_hAllowAutoFrame.BoolValue ? (turnAngle / 90.0) : (g_hTurnInterval.FloatValue / 30.0);
	float minDwell = IsHumanVomitActive() ? SPRAY_DWELL_HUMAN_TIME : SPRAY_DWELL_PARTICLE_TIME;
	return (dwell > minDwell) ? dwell : minDwell;
}

bool IsSurvivorBiledNow(int client)
{
	return client >= 1 && client <= MaxClients && IsClientInGame(client)
		&& GetEntPropFloat(client, Prop_Send, "m_itTimer", 1) > GetGameTime();
}

// 本帧是否由插件接管了喷吐视角：bot 的 usercmd 视角会在移动处理时盖掉 TeleportEntity 写的眼角，
// 所以接管时还要把同一个角度写回 usercmd，否则平滑转身会被 bot AI 自己的转向打断成大跳。
bool sprayAimWritten[MAXPLAYERS + 1];

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3])
{
	if (!IsBoomer(client) || !IsPlayerAlive(client)) { return Plugin_Continue; }

	sprayAimWritten[client] = false;
	Action result = BoomerRunCmd(client, buttons, vel, angles);
	// 即使这帧没有可扫的目标，限速扫喷结束前仍沿用最后的视角。
	bool holdSprayAim = wasSpraying[client] && g_hTurnVision.BoolValue && g_hSprayTurnRate.FloatValue > 0.0;
	if (holdSprayAim && !sprayAimWritten[client])
	{
		float eyeAngles[3];
		GetClientEyeAngles(client, eyeAngles);
		if (FloatAbs(NormalizeSprayAngle(eyeAngles[0] - sprayAim[client][0])) > 0.01
			|| FloatAbs(NormalizeSprayAngle(eyeAngles[1] - sprayAim[client][1])) > 0.01)
		{
			TeleportEntity(client, NULL_VECTOR, sprayAim[client], NULL_VECTOR);
		}
	}
	if (sprayAimWritten[client] || holdSprayAim)
	{
		angles[0] = sprayAim[client][0];
		angles[1] = sprayAim[client][1];
		angles[2] = 0.0;
		return Plugin_Changed;
	}
	return result;
}

Action BoomerRunCmd(int client, int &buttons, float vel[3], float angles[3])
{
	float self_pos[3], self_eye_pos[3], targetPos[3], target_eye_pos[3], vec_speed[3], aim_angles[3], vel_buffer[3], targetDist, cur_speed;
	int flags, target, ability, isAbilityUsing;
	int oldButtons = buttons;
	bool has_sight;

	flags = GetEntityFlags(client);
	bool onGround = (flags & FL_ONGROUND) != 0;
	bool onLadder = GetEntityMoveType(client) == MOVETYPE_LADDER;
	// 地面/梯子登记要每帧、在任何提前返回之前完成 (包括下面 ability 无效的返回), 否则站在地上的帧漏登记会被误判成滞空落地, 让停顿后的第一跳白拿一份推力
	// 传入 onLadder 让梯顶 dismount 那段短暂离地不被当成落地
	if (onGround || onLadder)
		AIPathMovement_NotifyGrounded(client, onLadder);

	target = AnneTarget_GetVictimOrDefault(client, 0);
	if (!IsValidSurvivor(target))
		target = GetCachedClosestSurvivor(client);
	ability = GetEntPropEnt(client, Prop_Send, "m_customAbility");
	if (!IsValidEntity(ability))
	{
		ResetSprayQueue(client);
		wasSpraying[client] = false;
		return Plugin_Continue;
	}
	if (targetList[client] == null) { targetList[client] = new ArrayList(2); }

	has_sight = view_as<bool>(GetEntProp(client, Prop_Send, "m_hasVisibleThreats"));
	isAbilityUsing = GetEntProp(ability, Prop_Send, "m_isSpraying");
	bool staggering = L4D_IsPlayerStaggering(client);
	bool sprayingNow = (isAbilityUsing != 0) && !staggering;
	bool abilityReady = !sprayingNow && IsVomitAbilityReady(ability);
	bool shoveSuppressed = IsShoveSuppressed(client);
	float dt = GetTickInterval();

	GetEntPropVector(client, Prop_Data, "m_vecVelocity", vec_speed);
	cur_speed = SquareRoot(Pow(vec_speed[0], 2.0) + Pow(vec_speed[1], 2.0));
	if (onGround || onLadder)
		AIPathMovement_Reset(client);
	else if (sprayingNow || (buttons & (IN_ATTACK | IN_ATTACK2)))
		AIPathMovement_Reset(client);
	bool pathAirFacing = AIPathMovement_IsPathHopActive(client) && !onGround && !onLadder;
	if (pathAirFacing)
	{
		float correctedVelocity[3];
		if (AIPathMovement_ComputePathAirCorrection(client, vec_speed, 25.0, 1.0, 89.0, 0.3, 0.3, 0.12, correctedVelocity))
		{
			vec_speed = correctedVelocity;
			TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, correctedVelocity);
		}
		AIPathMovement_AlignFacing(vec_speed, angles);
	}

	GetClientAbsOrigin(client, self_pos);
	GetClientEyePosition(client, self_eye_pos);

	// 跟踪真实喷吐起止边沿：开始时重建队列，结束或被打断时立刻清空，彻底杜绝非喷吐期残留队列接管视角
	bool sprayStarted = sprayingNow && !wasSpraying[client];
	bool sprayEnded = !sprayingNow && wasSpraying[client];
	wasSpraying[client] = sprayingNow;
	if (sprayStarted)
	{
		GetClientEyeAngles(client, sprayAim[client]);
		ResetSprayQueue(client);
		if (g_hTurnVision.BoolValue)
			BuildSprayQueue(client);
	}
	else if (sprayEnded)
	{
		ResetSprayQueue(client);
	}

	if (IsValidSurvivor(target)) {
		GetEntPropVector(target, Prop_Send, "m_vecOrigin", targetPos);
		GetClientEyePosition(target, target_eye_pos);
		targetDist = GetVectorDistance(self_pos, targetPos);
	}

	float effectiveRange = GetEffectiveSprayRange();

	// === 喷吐前预瞄 / 关闭扫喷时的单目标跟踪（不强制刷胆汁，仅调整视角） ==========
	if (!pathAirFacing && has_sight && IsValidSurvivor(target) && !shoveSuppressed && targetDist <= effectiveRange)
	{
		bool shouldAimPrimary = (!sprayingNow && abilityReady && !staggering)
			|| (sprayingNow && (!g_hTurnVision.BoolValue || targetList[client].Length < 1));
		if (shouldAimPrimary)
		{
			ComputeAimAngles(client, target, aim_angles, AimEye);

			// 粒子模式保留喷吐仰角补偿；真人直线射线模式无重力下坠，不强抬仰角
			if (g_hUpVision.BoolValue && !IsHumanVomitActive())
				LiftVomitAim(aim_angles[0], targetDist, self_eye_pos[2] - target_eye_pos[2]);
			ApplySprayAim(client, aim_angles, sprayingNow);
		}
	}

	// === 喷吐中多目标平滑扫喷（仅在真实喷吐期间运行，完全交由引擎判定命中） ==========
	if (!pathAirFacing && sprayingNow && g_hTurnVision.BoolValue)
	{
		// 喷吐持续期间按节流周期动态补扫新进入射程/视野的生还者，避免开喷瞬间未露面者漏扫
		RefreshSprayQueue(client);
	}
	if (!pathAirFacing && sprayingNow && targetList[client].Length >= 1 && g_hTurnVision.BoolValue)
	{
		while (sprayTargetIndex[client] < targetList[client].Length)
		{
			int turnTarget = targetList[client].Get(sprayTargetIndex[client], 1);
			float turnAngle = targetList[client].Get(sprayTargetIndex[client], 0);
			// 排序键里普通目标带了一圈偏移，这里还原成真实夹角
			while (turnAngle >= SPRAY_HELPLESS_SORT_OFFSET) { turnAngle -= SPRAY_HELPLESS_SORT_OFFSET; }

			if (!IsValidSurvivor(turnTarget) || !IsPlayerAlive(turnTarget) || IsSurvivorBiledNow(turnTarget))
			{
				#if DEBUG_ALL
					if (IsValidSurvivor(turnTarget) && IsSurvivorBiledNow(turnTarget))
						PrintToConsoleAll("[Ai-Boomer]：目标：%N 已在喷吐状态，切下一个", turnTarget);
				#endif
				sprayTargetIndex[client] += 1;
				sprayTurnElapsed[client] = 0.0;
				sprayDwellElapsed[client] = 0.0;
				continue;
			}

			float turnTargetPos[3], turnTargetEye[3];
			GetClientAbsOrigin(turnTarget, turnTargetPos);
			GetClientEyePosition(turnTarget, turnTargetEye);
			if (GetVectorDistance(self_eye_pos, turnTargetEye) > effectiveRange)
			{
				sprayTargetIndex[client] += 1;
				sprayTurnElapsed[client] = 0.0;
				sprayDwellElapsed[client] = 0.0;
				continue;
			}
			float turnDist = GetVectorDistance(self_pos, turnTargetPos);

			/* 视野转向 & 上抬 */
			ComputeAimAngles(client, turnTarget, aim_angles, AimEye);
			if (g_hUpVision.BoolValue && !IsHumanVomitActive())
				LiftVomitAim(aim_angles[0], turnDist, self_eye_pos[2] - turnTargetEye[2]);

			// 按每秒 ai_BoomerSprayTurnRate 度平滑转过去；未对准前只转身、不计停留时间
			if (!ApplySprayAim(client, aim_angles, true))
			{
				sprayTurnElapsed[client] += dt;
				if (sprayTurnElapsed[client] >= SPRAY_TURN_MAX_TIME)
				{
					sprayTurnElapsed[client] = 0.0;
					sprayDwellElapsed[client] = 0.0;
					sprayTargetIndex[client] += 1;
				}
				break;
			}
			sprayTurnElapsed[client] = 0.0;

			// 已对准目标：短暂停留等待引擎真实喷吐命中（被掩体或队友挡住则超时后切下一个，绝不强制刷状态）
			float dwellLimit = GetSprayDwellTime(turnAngle);
			#if DEBUG_ALL
				PrintToConsoleAll("[Ai-Boomer]：下一个目标是：%N，角度：%.2f°，检测帧数：%d", turnTarget, turnAngle, RoundToNearest(dwellLimit / dt));
			#endif
			sprayDwellElapsed[client] += dt;
			if (sprayDwellElapsed[client] >= dwellLimit)
			{
				sprayTargetIndex[client] += 1;
				sprayDwellElapsed[client] = 0.0;
			}
			break;
		}
	}

	// 默认只允许落地主动喷吐；音理开关仅解除空中限制，不改变连跳决策和触发距离。
	// 先做所有廉价条件判断，再对主目标本身做带短缓存的视线校验，防 m_hasVisibleThreats 误触贴墙空喷。
	bool validVomitTarget = IsValidSurvivor(target) && has_sight;
	bool canUseVomitHere = !onLadder && (onGround || g_hJumpVomit.BoolValue);
	float vomitRange = (g_hVomitRange != null) ? g_hVomitRange.FloatValue : 300.0;
	if (!sprayingNow && (!canUseVomitHere || staggering || shoveSuppressed))
	{
		buttons &= ~IN_ATTACK;
	}
	if (validVomitTarget && canUseVomitHere && !staggering && !shoveSuppressed && abilityReady
		&& targetDist <= 0.8 * vomitRange
		&& CanSeeVomitTarget(client, target, self_eye_pos, target_eye_pos))
	{
		buttons |= IN_FORWARD;
		// 提前一直按住攻击时，引擎可能收不到新的按下事件。仅在仍就绪且未起喷时松开一帧。
		float now = GetGameTime();
		if (g_fVomitRetryAt[client] == 0.0)
			g_fVomitRetryAt[client] = now + 0.5;
		else if (now >= g_fVomitRetryAt[client])
		{
			g_fVomitRetryAt[client] = 0.0;
			buttons &= ~(IN_ATTACK | IN_ATTACK2 | IN_JUMP);
			return Plugin_Changed;
		}
		buttons |= IN_ATTACK;
	}
	else
		g_fVomitRetryAt[client] = 0.0;

	// === 倒地/被控近战：有条件触发；若正在喷吐或本帧喷吐则清掉右键（修正 A） =========
	// 只有喷吐不可用（在引擎 CD/被推）或当前没视线时，才允许右键；先判廉价布尔条件再做视线检测
	if (!sprayingNow && (!abilityReady || shoveSuppressed || !has_sight)
		&& IsValidSurvivor(target) && (IsClientIncapped(target) || IsClientPinned(target)) && targetDist <= 80.0)
	{
		if (FloatAbs(self_pos[2] - targetPos[2]) <= PLAYER_HEIGHT)
		{
			if (L4D2_IsVisibleToPlayer(client, TEAM_INFECTED, 0, 0, target_eye_pos))
			{
				buttons |= IN_ATTACK2;
			}
		}
	}

	// 若已决定喷吐，则强制取消右键，避免动画被抢（修正 A 兜底）
	if (sprayingNow || (buttons & IN_ATTACK))
	{
		buttons &= ~IN_ATTACK2;
	}

	// 非音理档在地面准备喷吐时禁止同帧叠加连跳，避免 150u–240u 区间内起跳离地顶掉地面喷吐
	bool blockBhopForGroundVomit = !g_hJumpVomit.BoolValue && onGround && abilityReady && !sprayingNow && (buttons & IN_ATTACK) != 0;
	if (blockBhopForGroundVomit)
	{
		buttons &= ~(IN_JUMP | IN_DUCK);
	}

	// 有有效路径时允许在拐角等无直视场景继续沿 PathFollower 连跳。
	// 上次起跳安全检查因地形失败且仍在冷却期内时跳过尝试，避免受阻时每帧重复整套 trace。
	AIPathSnapshotSegment edge, landing;
	AIPathRoute route = AIPathRoute_Default;
	if (onGround && !onLadder && g_hAllowBhop.BoolValue && g_hPathBhop.BoolValue && IsValidSurvivor(target)
		&& targetDist < g_hBhopStartDistance.FloatValue)
		route = AIPathSnapshot_GroundRoute(client, edge, landing);
	bool canUsePath = route == AIPathRoute_Ground;
	bool atDrop = route == AIPathRoute_Drop || route == AIPathRoute_NativeDrop;
	if (!atDrop && !sprayingNow && !blockBhopForGroundVomit && g_hAllowBhop.BoolValue && IsValidSurvivor(target) && (has_sight || canUsePath) && (flags & FL_ONGROUND)
		&& ((0.5 * vomitRange) < targetDist && targetDist < g_hBhopStartDistance.FloatValue)
		&& cur_speed > 160.0 && !AIPathMovement_IsRouteCheckThrottled(client))
	{
		float bhopTarget[3];
		bhopTarget = targetPos;
		bool pathGuided = false;
		if (canUsePath)
		{
			float maxEstimateDist = cur_speed * 0.42;
			if (maxEstimateDist < 110.0)
				maxEstimateDist = 110.0;
			float laneOffset = AIPathSnapshot_GetSuggestedLateralOffset(client, g_hPathLaneOffset.FloatValue);
			pathGuided = AIPathSnapshot_GetLookAheadGoal(client, maxEstimateDist, laneOffset, bhopTarget, g_hPathLookAheadDepth.IntValue);
		}
		bool hasMoveInput = (buttons & (IN_FORWARD | IN_MOVELEFT | IN_MOVERIGHT)) != 0;
		if (pathGuided || hasMoveInput)
		{
			// 从跑动直接起跳的第一跳按 first_hop_ratio 折算推力 (0 = 不加), 完整推力留到落地再起跳时追加, 否则离地瞬间凭空多出一整份速度
			float hopImpulse = AIPathMovement_GetHopImpulse(client, g_hBhopSpeed.FloatValue, g_hBhopFirstHopRatio.FloatValue);
			vel_buffer = CalculateVel(self_pos, bhopTarget, hopImpulse);
			float proposedVelocity[3];
			BuildBhopVelocity(client, vel_buffer, hopImpulse > 0.0, proposedVelocity);
			float airTime = AIPathMovement_GetJumpAirTime();
			// 路线检查使用起跳后的实际速度而不是单独的推力向量, 第一跳没有推力时才能检查到真正的落点；
			// 路径引导与非路径直追分支均由 AIPathMovement_IsJumpRouteSafe 统一完成撞墙与坠崖防护
			if (!AIPathMovement_IsJumpRouteSafe(client, proposedVelocity, airTime, 56.0, has_sight, 89.0))
			{
				if (!pathGuided || !has_sight || !hasMoveInput)
				{
					AIPathMovement_MarkRouteCheckFailure(client);
					return (pathAirFacing || buttons != oldButtons) ? Plugin_Changed : Plugin_Continue;
				}

				bhopTarget = targetPos;
				vel_buffer = CalculateVel(self_pos, bhopTarget, hopImpulse);
				BuildBhopVelocity(client, vel_buffer, hopImpulse > 0.0, proposedVelocity);
				pathGuided = false;
				if (!AIPathMovement_IsJumpRouteSafe(client, proposedVelocity, airTime, 56.0, true, 89.0))
				{
					AIPathMovement_MarkRouteCheckFailure(client);
					return (pathAirFacing || buttons != oldButtons) ? Plugin_Changed : Plugin_Continue;
				}
			}
			if (pathGuided)
			{
				buttons &= ~(IN_BACK | IN_MOVELEFT | IN_MOVERIGHT | IN_LEFT | IN_RIGHT);
				buttons |= IN_FORWARD;
			}
			if (Do_Bhop(client, buttons, proposedVelocity))
			{
				buttons |= IN_JUMP;
				buttons |= IN_DUCK;
				// 消费掉本次落地推力授权, 引擎拒跳时下一帧不会重复领取
				AIPathMovement_MarkHopStart(client);
				if (pathGuided)
				{
					AIPathMovement_AlignFacing(proposedVelocity, angles);
					AIPathMovement_BeginPathHop(client, bhopTarget, AIPathMovement_GetHorizontalSpeed(proposedVelocity), g_hBhopMaxSpeed.FloatValue);
				}
				return Plugin_Changed;
			}
		}
	}

	/* 爬梯子时，禁止连跳，蹲下与喷吐 */
	if (onLadder)
	{
		buttons &= ~IN_ATTACK;
		buttons &= ~IN_ATTACK2;
		buttons &= ~IN_JUMP;
		buttons &= ~IN_DUCK;
		return (pathAirFacing || buttons != oldButtons) ? Plugin_Changed : Plugin_Continue;
	}

	// 原生 Actions OnShoved / OnStuck 反射：非喷吐/非硬直地面态执行平滑拉距变向或短时脱困转向
	bool reflexSteered = false;
	if (!staggering)
	{
		float now = GetGameTime();
		if (g_bBoomerShoveArmed[client])
		{
			g_bBoomerShoveArmed[client] = false;
			if (now <= g_fBoomerShoveArmExpire[client] && IsBoomerActionReflexEnabled())
				g_fBoomerShoveEvadeUntil[client] = now + BOOMER_SHOVE_EVADE_TIME;
		}
		if (onGround && !sprayingNow && !(buttons & IN_ATTACK))
		{
			reflexSteered = ApplyBoomerShoveEvadeCmd(client, now, buttons, vel, angles)
				|| ApplyBoomerStuckEvadeCmd(client, now, buttons, vel, angles);
		}
	}
	// 喷吐、受推回避和脱困优先。高台续跳沿用平地的首跳比例、落地加速和限速。
	if (route == AIPathRoute_Drop && !reflexSteered && !staggering && !sprayingNow && !shoveSuppressed &&
		!(buttons & (IN_ATTACK | IN_ATTACK2)))
	{
		float hopVelocity[3];
		if (cur_speed > 160.0 && targetDist > 0.5 * vomitRange)
		{
			float impulse = AIPathMovement_GetHopImpulse(client, g_hBhopSpeed.FloatValue, g_hBhopFirstHopRatio.FloatValue);
			vel_buffer = CalculateVel(self_pos, edge.goal, impulse);
			BuildBhopVelocity(client, vel_buffer, impulse > 0.0, hopVelocity);
		}
		if (AIPathSnapshot_MoveDrop(client, edge, landing, buttons, vel, angles, targetPos, hopVelocity, has_sight ? 0.0 : 89.0))
			return Plugin_Changed;
	}
	return (pathAirFacing || reflexSteered || buttons != oldButtons) ? Plugin_Changed : Plugin_Continue;
}

bool TR_VomitClientFilter(int entity, int contentsMask, int self)
{
	/* 被喷的玩家，射线可以通过 */
	if (IsSurvivorBiledNow(entity)) { return false; }
	return entity != self;
}

// 获取目标：在范围内优先选最近且未被喷过的倒地/被控生还者（消除按槽位序覆盖最近目标的退化）
public Action L4D2_OnChooseVictim(int specialInfected, int &curTarget)
{
	if (IsBoomer(specialInfected) && IsPlayerAlive(specialInfected))
	{
		float eyePos[3] = {0.0}, targetEyePos[3] = {0.0};
		GetClientEyePosition(specialInfected, eyePos);
		float maxRange = g_hBileFindRange.FloatValue;
		if (maxRange <= 0.0)
			return Plugin_Continue;
		float maxRangeSq = maxRange * maxRange;

		int bestTarget = -1;
		bool bestUnbiled = false;
		float bestDistSq = maxRangeSq + 1.0;

		for (int i = 1; i <= MaxClients; i++)
		{
			if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i))
				continue;
			if (!IsClientIncapped(i) && !IsClientPinned(i))
				continue;

			GetClientEyePosition(i, targetEyePos);
			float dx = eyePos[0] - targetEyePos[0];
			float dy = eyePos[1] - targetEyePos[1];
			float distSq = dx * dx + dy * dy;
			if (distSq > maxRangeSq)
				continue;

			bool unbiled = !IsSurvivorBiledNow(i);
			// 未被喷的目标恒优先于已被喷的；同层按水平距离平方升序取最近，不可能超越当前最优时跳过射线
			if (bestTarget != -1)
			{
				if (bestUnbiled && !unbiled)
					continue;
				if (bestUnbiled == unbiled && distSq >= bestDistSq)
					continue;
			}

			Handle hTrace = TR_TraceRayFilterEx(eyePos, targetEyePos, MASK_VISIBLE, RayType_EndPoint, TR_VomitClientFilter, specialInfected);
			bool visible = !TR_DidHit(hTrace) || TR_GetEntityIndex(hTrace) == i;
			delete hTrace;
			if (!visible)
				continue;

			bestTarget = i;
			bestUnbiled = unbiled;
			bestDistSq = distSq;
		}

		if (bestTarget != -1)
		{
			curTarget = bestTarget;
			SITL_CommitVictim(specialInfected, bestTarget);
			return Plugin_Changed;
		}
	}
	return Plugin_Continue;
}

// 当生还被胖子喷中时，若本次喷吐尚未建队列则按同一规则补建
public Action L4D_OnVomitedUpon(int victim, int &attacker, bool &boomerExplosion)
{
	// 排除爆炸溅射、无效攻击者以及非喷吐期延迟命中，防止喷吐结束后重建残留队列
	if (boomerExplosion || attacker < 1 || attacker > MaxClients || !IsClientInGame(attacker) || !IsBoomerSpraying(attacker)) { return Plugin_Continue; }
	if (!g_hTurnVision.BoolValue) { return Plugin_Continue; }
	if (targetList[attacker] == null) { targetList[attacker] = new ArrayList(2); }
	if (targetList[attacker].Length > 0) { return Plugin_Continue; }

	BuildSprayQueue(attacker);
	return Plugin_Continue;
}

// 方法，是否 AI 胖子
bool IsBoomer(int client)
{
	return view_as<bool>(GetInfectedClass(client) == view_as<int>(ZC_BOOMER) && IsFakeClient(client));
}

// 计算与目标之间的向量（只取水平方向, 垂直高度交给跳跃本身, 防止向高处目标起跳时被向上推出“飞天”）
float[] CalculateVel(float self_pos[3], float target_pos[3], float force)
{
	float vecbuffer[3] = {0.0};
	SubtractVectors(target_pos, self_pos, vecbuffer);
	// 目标恰好在正上/正下方时水平分量为零, 归一化会退化成纯垂直向量, 这里直接放弃本次推力
	if (!AIPathMovement_NormalizeHorizontal(vecbuffer))
		return vecbuffer;
	ScaleVector(vecbuffer, force);
	return vecbuffer;
}

// 由当前速度与本次推力构造起跳速度, 路线检查与实际 Teleport 使用同一份速度
void BuildBhopVelocity(int client, const float push[3], bool applyMinSpeed, float outVelocity[3])
{
	GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", outVelocity);
	AddVectors(outVelocity, push, outVelocity);
	// 叠加式推速必须封顶, 否则连续连跳会无限累积出“飞天大跳”
	AIPathMovement_ClampHorizontalSpeed(outVelocity, g_hBhopMaxSpeed.FloatValue);
	// 连跳最低速度只在真正追加推力的那一跳兜底; 第一跳保持跑动速度起跳, 不能借这里偷偷加速
	if (applyMinSpeed && GetVectorLength(outVelocity) <= 250.0)
	{
		NormalizeVector(outVelocity, outVelocity);
		ScaleVector(outVelocity, 251.0);
	}
}

// 胖子连跳（起跳速度已由调用方通过 AIPathMovement_IsJumpRouteSafe 完成撞墙与坠崖校验，此处直接写回）
bool Do_Bhop(int client, int buttons, const float velocity[3])
{
	if (buttons & (IN_FORWARD | IN_MOVELEFT | IN_MOVERIGHT))
	{
		float vel[3];
		vel = velocity;
		TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, vel);
		return true;
	}
	return false;
}

void ComputeAimAngles(int client, int target, float angles[3], AimType type = AimEye)
{
	float selfpos[3], targetpos[3], lookat[3];
	GetClientEyePosition(client, selfpos);
	if (IsHumanVomitActive() && type == AimEye)
	{
		float eyePos[3];
		GetClientAbsOrigin(target, targetpos);
		GetClientEyePosition(target, eyePos);
		targetpos[2] = (targetpos[2] + eyePos[2]) * 0.5;
	}
	else
	{
		switch (type)
		{
			case AimEye:  { GetClientEyePosition(target, targetpos); }
			case AimBody: { GetClientAbsOrigin(target, targetpos); }
			case AimChest:
			{
				GetClientAbsOrigin(target, targetpos);
				targetpos[2] += 45.0;
			}
		}
	}
	MakeVectorFromPoints(selfpos, targetpos, lookat);
	GetVectorAngles(lookat, angles);
}

void LiftVomitAim(float &pitch, float distance, float eyeHeightDelta)
{
	float factor = (eyeHeightDelta > 0.0) ? 1.5 : 0.8;
	pitch -= distance / (PLAYER_HEIGHT * factor);

	// Source 中正俯角代表向下；喷吐接管视角时始终保留最少 5 度仰角。
	if (pitch > -5.0)
		pitch = -5.0;
}

// 把视角写到 aim；喷吐中且开了限速时按每秒 ai_BoomerSprayTurnRate 度步进（独立于 tickrate）。
// 返回是否已经对准（限速关闭或不在喷吐时总是 true）。
bool ApplySprayAim(int client, const float aim[3], bool spraying)
{
	float rate = g_hSprayTurnRate.FloatValue;
	if (!spraying || rate <= 0.0)
	{
		float snap[3];
		snap = aim;
		TeleportEntity(client, NULL_VECTOR, snap, NULL_VECTOR);
		if (spraying)
		{
			sprayAim[client] = snap;
			sprayAimWritten[client] = true;
		}
		return true;
	}

	float maxStep = rate * GetTickInterval();
	bool aligned = true;
	for (int axis = 0; axis < 2; axis++)
	{
		float delta = NormalizeSprayAngle(aim[axis] - sprayAim[client][axis]);
		if (FloatAbs(delta) > SPRAY_ALIGN_TOLERANCE)
			aligned = false;
		if (delta > maxStep) { delta = maxStep; }
		else if (delta < -maxStep) { delta = -maxStep; }
		sprayAim[client][axis] = NormalizeSprayAngle(sprayAim[client][axis] + delta);
	}
	sprayAim[client][2] = 0.0;
	TeleportEntity(client, NULL_VECTOR, sprayAim[client], NULL_VECTOR);
	sprayAimWritten[client] = true;
	return aligned;
}

float NormalizeSprayAngle(float angle)
{
	while (angle > 180.0) { angle -= 360.0; }
	while (angle <= -180.0) { angle += 360.0; }
	return angle;
}

static float getAngleFromAimYaw(int attacker, const float refAngles[3], int target)
{
	if (!IsBoomer(attacker) || !IsPlayerAlive(attacker) || !IsValidSurvivor(target) || !IsPlayerAlive(target)) { return -1.0; }
	float selfEyePos[3], targetEyePos[3], resultPos[3], refYawAngles[3], selfEyeVector[3];
	GetClientEyePosition(attacker, selfEyePos);
	GetClientEyePosition(target, targetEyePos);
	selfEyePos[2] = targetEyePos[2] = 0.0;
	MakeVectorFromPoints(selfEyePos, targetEyePos, resultPos);
	if (NormalizeVector(resultPos, resultPos) <= 0.0) { return 0.0; }
	refYawAngles[0] = 0.0;
	refYawAngles[1] = refAngles[1];
	refYawAngles[2] = 0.0;
	GetAngleVectors(refYawAngles, selfEyeVector, NULL_VECTOR, NULL_VECTOR);
	NormalizeVector(selfEyeVector, selfEyeVector);
	float dot = GetVectorDotProduct(selfEyeVector, resultPos);
	if (dot > 1.0) { dot = 1.0; }
	else if (dot < -1.0) { dot = -1.0; }
	return RadToDeg(ArcCosine(dot));
}

int SortSprayQueueAsc(int index1, int index2, Handle array, Handle hndl)
{
	ArrayList list = view_as<ArrayList>(array);
	float key1 = list.Get(index1, 0);
	float key2 = list.Get(index2, 0);
	return FloatCompare(key1, key2);
}

int GetBoomerCoopAttackVictim()
{
	if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		|| GetFeatureStatus(FeatureType_Native, "AnneAI_GetRecentTeamAttack") != FeatureStatus_Available)
	{
		return 0;
	}
	float ageSec, attackPos[3];
	int victim;
	if (!AnneAI_GetRecentTeamAttack(ageSec, attackPos, victim))
		return 0;
	if (ageSec < 0.0 || ageSec > SPRAY_COOP_WINDOW)
		return 0;
	return victim;
}

bool IsTargetPendingInSprayQueue(int client, int target)
{
	if (targetList[client] == null)
		return false;
	for (int idx = sprayTargetIndex[client]; idx < targetList[client].Length; idx++)
	{
		if (targetList[client].Get(idx, 1) == target)
			return true;
	}
	return false;
}

void InsertSortedSprayEntry(int client, int startIdx, float sortKey, int target)
{
	int len = targetList[client].Length;
	int insertPos = len;
	for (int idx = startIdx; idx < len; idx++)
	{
		float existingKey = targetList[client].Get(idx, 0);
		if (sortKey < existingKey)
		{
			insertPos = idx;
			break;
		}
	}

	int newRow = targetList[client].Push(sortKey);
	targetList[client].Set(newRow, target, 1);
	if (insertPos < newRow)
	{
		targetList[client].ShiftUp(insertPos);
		targetList[client].Set(insertPos, sortKey, 0);
		targetList[client].Set(insertPos, target, 1);
		// ShiftUp 在尾部多插一行，pop 掉原末尾重复项
		targetList[client].Erase(targetList[client].Length - 1);
	}
}

// 本次喷吐的目标队列：倒地 / 被控及协同集火目标整组排在最前，
// 组内与普通目标都按离当前视线的夹角从小到大排（显式按浮点键排序），Boomer 顺着一个方向扫过去而不是按槽位序乱甩。
// 倒地 / 被控目标眼位很低，常被矮掩体或救人的队友挡住，所以看不见也保留在队列里，
// 但排到所有能直接喷到的目标之后，避免一开始就转向墙后的人空耗喷吐时间；已经被喷的人不进队列。
void BuildSprayQueue(int client)
{
	float eyePos[3], targetEyePos[3];
	float effectiveRange = GetEffectiveSprayRange();
	int coopVictim = GetBoomerCoopAttackVictim();
	GetClientEyePosition(client, eyePos);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i) || IsSurvivorBiledNow(i)) { continue; }
		GetClientEyePosition(i, targetEyePos);
		if (GetVectorDistance(eyePos, targetEyePos) > effectiveRange) { continue; }
		bool helpless = IsClientIncapped(i) || IsClientPinned(i);
		Handle trace = TR_TraceRayFilterEx(eyePos, targetEyePos, MASK_VISIBLE, RayType_EndPoint, TR_VomitClientFilter, client);
		bool visible = !TR_DidHit(trace) || TR_GetEntityIndex(trace) == i;
		delete trace;
		if (!visible && !helpless) { continue; }
		float angle = getAngleFromAimYaw(client, sprayAim[client], i);
		if (angle < 0.0) { continue; }
		bool highPriority = helpless || (i == coopVictim);
		float sortOffset = !visible ? SPRAY_HIDDEN_SORT_OFFSET : (highPriority ? 0.0 : SPRAY_HELPLESS_SORT_OFFSET);
		int row = targetList[client].Push(angle + sortOffset);
		targetList[client].Set(row, i, 1);
		g_bSprayQueuedVisible[client][i] = visible;
	}
	if (targetList[client].Length > 1) { targetList[client].SortCustom(SortSprayQueueAsc); }
	g_fSprayNextRefresh[client] = GetGameTime() + SPRAY_REFRESH_INTERVAL;
}

// 扫喷持续期间动态补扫：将新进入射程/视野的未沾胆汁生还者按当前视角夹角有序补入剩余队列
void RefreshSprayQueue(int client)
{
	if (targetList[client] == null)
		return;

	float now = GetGameTime();
	if (now < g_fSprayNextRefresh[client])
		return;
	g_fSprayNextRefresh[client] = now + SPRAY_REFRESH_INTERVAL;

	float eyePos[3], targetEyePos[3];
	float effectiveRange = GetEffectiveSprayRange();
	int coopVictim = GetBoomerCoopAttackVictim();
	GetClientEyePosition(client, eyePos);

	// 若当前仍有正在瞄准的目标，新目标插在当前目标之后；若原队列已扫完，则直接从队尾续扫
	int insertStart = sprayTargetIndex[client];
	if (insertStart < targetList[client].Length)
		insertStart += 1;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i) || IsSurvivorBiledNow(i))
			continue;
		if (g_bSprayQueuedVisible[client][i] || IsTargetPendingInSprayQueue(client, i))
			continue;

		GetClientEyePosition(i, targetEyePos);
		if (GetVectorDistance(eyePos, targetEyePos) > effectiveRange)
			continue;

		Handle trace = TR_TraceRayFilterEx(eyePos, targetEyePos, MASK_VISIBLE, RayType_EndPoint, TR_VomitClientFilter, client);
		bool visible = !TR_DidHit(trace) || TR_GetEntityIndex(trace) == i;
		delete trace;
		if (!visible)
			continue;

		float angle = getAngleFromAimYaw(client, sprayAim[client], i);
		if (angle < 0.0)
			continue;

		bool highPriority = IsClientIncapped(i) || IsClientPinned(i) || (i == coopVictim);
		float sortOffset = highPriority ? 0.0 : SPRAY_HELPLESS_SORT_OFFSET;
		InsertSortedSprayEntry(client, insertStart, angle + sortOffset, i);
		g_bSprayQueuedVisible[client][i] = true;
	}
}

// =========================================================================
// Actions.ext 原生反射 (OnShoved / OnStuck，无 actions.ext 时自动降级)
// =========================================================================

void RefreshBoomerActionsAvailability()
{
	g_bActionsExtReady =
		GetFeatureStatus(FeatureType_Native, "__action_setlistener") == FeatureStatus_Available;
}

bool IsBoomerActionReflexEnabled()
{
	return g_hActionReflex != null && g_hActionReflex.BoolValue;
}

void RecordBoomerShoved(int client, int shover)
{
	int tick = GetGameTickCount();
	if (g_iBoomerLastShovedTick[client] == tick)
		return;
	g_iBoomerLastShovedTick[client] = tick;

	float now = GetGameTime();
	AIPathMovement_Reset(client);
	// 被推立刻中止本次扫喷状态，仅记录独立短抑制窗口，不覆盖引擎 z_vomit_interval 自然冷却
	ResetSprayQueue(client);
	wasSpraying[client] = false;
	g_fShoveSuppressUntil[client] = now + SHOVE_SUPPRESS_TIME;

	if (!IsBoomerActionReflexEnabled())
		return;

	float away[3] = { 0.0, 0.0, 0.0 };
	if (shover >= 1 && shover <= MaxClients && IsClientInGame(shover))
	{
		float selfPos[3], shoverPos[3];
		GetClientAbsOrigin(client, selfPos);
		GetClientAbsOrigin(shover, shoverPos);
		SubtractVectors(selfPos, shoverPos, away);
	}
	else
	{
		float eyeAng[3];
		GetClientEyeAngles(client, eyeAng);
		eyeAng[0] = 0.0;
		eyeAng[1] += 180.0;
		eyeAng[2] = 0.0;
		GetAngleVectors(eyeAng, away, NULL_VECTOR, NULL_VECTOR);
	}
	if (AIPathMovement_NormalizeHorizontal(away))
	{
		g_vecBoomerShoveAway[client] = away;
		g_iBoomerShoveSide[client] = (GetRandomInt(0, 1) == 0) ? -1 : 1;
		g_bBoomerShoveArmed[client] = true;
		g_fBoomerShoveArmExpire[client] = now + BOOMER_SHOVE_REACT_ARM_TTL;
	}
}

void RecordBoomerStuck(int client)
{
	int tick = GetGameTickCount();
	if (g_iBoomerLastStuckTick[client] == tick)
		return;
	g_iBoomerLastStuckTick[client] = tick;

	AIPathMovement_Reset(client);
	if (!IsBoomerActionReflexEnabled())
		return;

	g_iBoomerStuckSide[client] = (g_iBoomerStuckSide[client] >= 0) ? -1 : 1;
	g_fBoomerStuckEvadeUntil[client] = GetGameTime() + BOOMER_STUCK_EVADE_TIME;
}

void ApplyBoomerWorldSteerCmd(const float worldDir[3], const float angles[3], int &buttons, float vel[3])
{
	float flatAng[3], fwd[3], right[3];
	flatAng[0] = 0.0;
	flatAng[1] = angles[1];
	flatAng[2] = 0.0;
	GetAngleVectors(flatAng, fwd, right, NULL_VECTOR);

	float fwdProj = worldDir[0] * fwd[0] + worldDir[1] * fwd[1];
	float rightProj = worldDir[0] * right[0] + worldDir[1] * right[1];
	vel[0] = fwdProj * 450.0;
	vel[1] = rightProj * 450.0;
	buttons &= ~(IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
	if (fwdProj > 0.25)
		buttons |= IN_FORWARD;
	else if (fwdProj < -0.25)
		buttons |= IN_BACK;
	if (rightProj > 0.25)
		buttons |= IN_MOVERIGHT;
	else if (rightProj < -0.25)
		buttons |= IN_MOVELEFT;
}

bool ApplyBoomerShoveEvadeCmd(int client, float now, int &buttons, float vel[3], const float angles[3])
{
	if (!IsBoomerActionReflexEnabled() || now >= g_fBoomerShoveEvadeUntil[client])
		return false;

	float away[3];
	away = g_vecBoomerShoveAway[client];
	if (!AIPathMovement_NormalizeHorizontal(away))
		return false;

	float sideSign = float(g_iBoomerShoveSide[client]);
	float moveDir[3];
	moveDir[0] = away[0] * 0.65 + (-away[1] * sideSign) * 0.76;
	moveDir[1] = away[1] * 0.65 + (away[0] * sideSign) * 0.76;
	moveDir[2] = 0.0;
	if (!AIPathMovement_NormalizeHorizontal(moveDir))
		return false;

	ApplyBoomerWorldSteerCmd(moveDir, angles, buttons, vel);
	buttons &= ~IN_JUMP;
	return true;
}

bool ApplyBoomerStuckEvadeCmd(int client, float now, int &buttons, float vel[3], const float angles[3])
{
	if (!IsBoomerActionReflexEnabled() || now >= g_fBoomerStuckEvadeUntil[client])
		return false;

	float flatAng[3], fwd[3], right[3], moveDir[3];
	flatAng[0] = 0.0;
	flatAng[1] = angles[1];
	flatAng[2] = 0.0;
	GetAngleVectors(flatAng, fwd, right, NULL_VECTOR);

	float sideSign = float(g_iBoomerStuckSide[client]);
	moveDir[0] = right[0] * sideSign * 0.85 - fwd[0] * 0.35;
	moveDir[1] = right[1] * sideSign * 0.85 - fwd[1] * 0.35;
	moveDir[2] = 0.0;
	if (!AIPathMovement_NormalizeHorizontal(moveDir))
		return false;

	ApplyBoomerWorldSteerCmd(moveDir, angles, buttons, vel);
	float curVel[3];
	GetEntPropVector(client, Prop_Data, "m_vecVelocity", curVel);
	if (SquareRoot(curVel[0] * curVel[0] + curVel[1] * curVel[1]) < 35.0
		&& now - g_fBoomerStuckLastJump[client] >= 0.35)
	{
		g_fBoomerStuckLastJump[client] = now;
		buttons |= IN_JUMP;
	}
	return true;
}

public void OnActionCreated(BehaviorAction action, int actor, const char[] name)
{
	if (!g_bActionsExtReady || action == INVALID_ACTION || !IsBoomer(actor))
		return;

	if (strcmp(name, "BoomerBehavior", false) == 0
		|| strcmp(name, "BoomerAttack", false) == 0
		|| strcmp(name, "BoomerAssault", false) == 0
		|| strcmp(name, "BoomerRetreatToCover", false) == 0)
	{
		action.OnShoved = OnBoomerNativeShoved;
		action.OnStuck = OnBoomerNativeStuck;
	}
	else if (strcmp(name, "BoomerVomitOnVictim", false) == 0 || strcmp(name, "BoomerHide", false) == 0)
	{
		action.OnShoved = OnBoomerNativeShoved;
	}
}

Action OnBoomerNativeShoved(BehaviorAction action, int actor, int entity, ActionDesiredResult result)
{
	if (IsBoomer(actor) && IsPlayerAlive(actor))
		RecordBoomerShoved(actor, entity);
	return Plugin_Continue;
}

Action OnBoomerNativeStuck(BehaviorAction action, int actor, ActionDesiredResult result)
{
	if (IsBoomer(actor) && IsPlayerAlive(actor))
		RecordBoomerStuck(actor);
	return Plugin_Continue;
}
