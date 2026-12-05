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
#define REQUIRE_PLUGIN

#define CVAR_FLAG FCVAR_NONE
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

public Plugin myinfo = 
{
		name 			= "Ai Spitter 3.0",
	author 			= "夜羽真白",
		description 	= "Ai Spitter 增强 3.0（anne_nextbot Path Follow）",
		version 		= "3.0.12",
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
	g_hSpitRange;
float
	clientDelay[MAXPLAYERS + 1][8],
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
	spitHoldStallScans[MAXPLAYERS + 1];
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
	g_hBhopSpeed = CreateConVar("ai_SpitterBhopSpeed", "100", "Spitter 连跳推力, 落地后紧接着再起跳时追加, 从跑动直接起跳的第一跳按 ai_SpitterBhopFirstHopRatio 折算", CVAR_FLAG, true, 0.0);
	g_hBhopFirstHopRatio = CreateConVar("ai_SpitterBhopFirstHopRatio", "0.8", "从跑动直接起跳的第一跳可拿到的推力比例, 0.0=不加推力, 1.0=与落地跳相同 (旧行为)", CVAR_FLAG, true, 0.0, true, 1.0);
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
	// HookEvent
	HookEvent("ability_use", abilityUseHandler);
	HookEvent("player_spawn", playerSpawnHandler);
	HookEvent("player_hurt", playerHurtHandler);
	// AddChangeHook
	g_hSpitRange = FindConVar("z_spit_range");
	g_hPinnedPriority.AddChangeHook(pinnedPriorityCvarChangedHandler);
	// GetPriority
	getPinnedPriority();
	// CreateTimer
	delete checkPinnedTimer;
	checkPinnedTimer = CreateTimer(CHECK_PINNED_TIME, checkPinnedAndCrowdTargetHandler, _, TIMER_REPEAT);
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
	if (LibraryExists(ANNE_NEXTBOT_LIBRARY))
	{
		AnneNextBot_SetPathConsumer(AnneNextBotPathConsumer_Spitter, false);
	}
	delete checkPinnedTimer;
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
	// 痰已经吐出去了, 欠账清掉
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

int GetClosestSurvivorDistFast(int spitter)
{
	float selfPos[3], targetPos[3];
	GetClientAbsOrigin(spitter, selfPos);
	float minDistSq = 1.0e18;
	bool found = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i))
			continue;
		GetClientAbsOrigin(i, targetPos);
		float distSq = GetVectorDistance(selfPos, targetPos, true);
		if (distSq < minDistSq)
		{
			minDistSq = distSq;
			found = true;
		}
	}
	return found ? RoundToNearest(SquareRoot(minDistSq)) : -1;
}

public Action OnPlayerRunCmd(int spitter, int& buttons, int& impulse, float vel[3], float angles[3], int& weapon, int& subtype, int& cmdnum, int& tickcount, int& seed, int mouse[2])
{
	if (!isAiSpitter(spitter) || !IsPlayerAlive(spitter)) { return Plugin_Continue; }
	static float velVec[3], eyeAngle[3], curSpeed;
	static int targetDist;
	GetEntPropVector(spitter, Prop_Data, "m_vecVelocity", velVec);
	curSpeed = SquareRoot(Pow(velVec[0], 2.0) + Pow(velVec[1], 2.0));
	if (buttons & (IN_ATTACK | IN_ATTACK2))
		AIPathMovement_Reset(spitter);
	bool onGround = (GetEntityFlags(spitter) & FL_ONGROUND) != 0;
	bool onLadder = GetEntityMoveType(spitter) == MOVETYPE_LADDER;
	bool hasSight = view_as<bool>(GetEntProp(spitter, Prop_Send, "m_hasVisibleThreats"));
	// 首次落地即消费欠账，先于攻击/梯子分支的提前返回；这一帧不能补吐就丢弃，不带到下一跳。
	bool owedSpit = onGround && spitOweTake(spitter);
	// 地面/梯子登记要每帧、在任何提前返回之前完成, 否则站在地上的帧漏登记会被误判成滞空落地, 让停顿后的第一跳白拿一份推力
	// 传入 onLadder 让梯顶 dismount 那段短暂离地不被当成落地
	if (onGround || onLadder)
		AIPathMovement_NotifyGrounded(spitter, onLadder);
	if (onLadder)
	{
		AIPathMovement_Reset(spitter);
		buttons &= ~IN_JUMP;
		buttons &= ~IN_DUCK;
		if (!g_hAirSpit.BoolValue && !onGround && (buttons & IN_ATTACK))
		{
			buttons &= ~IN_ATTACK;
			spitOweMark(spitter);
		}
		return Plugin_Changed;
	}
	// 落地欠的一口和普通攻击输入都能进入等待。等待开始后每个可喷的地面帧继续检查，
	// 避免引擎不再按攻击时，落地已消费的那一口不能在等待结束后补出。
	bool landingSpit = owedSpit && hasSight && !g_hAirSpit.BoolValue;
	bool waitingSpit = spitHoldActive[spitter];
	if (onGround && ((buttons & IN_ATTACK) || landingSpit || waitingSpit) && spitReadyToFire(spitter))
	{
		if (spitHoldShouldSuppress(spitter))
		{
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
	if (buttons & IN_ATTACK)
	{
		if (!g_hAirSpit.BoolValue)
		{
			if (!onGround)
			{
				// 空中吐痰照旧吃掉, 但记下这一跳欠的一口, 落地那一帧由插件补按出去
				buttons &= ~IN_ATTACK;
				spitOweMark(spitter);
				return Plugin_Changed;
			}
			// 只有痰还没放出去时才压住起跳。已经吐出去了 (前摇 / 冷却中) 就别再因为 AI 还按着键黏在地上, 照常连跳
			if (spitReadyToFire(spitter))
			{
				buttons &= ~(IN_JUMP | IN_DUCK);
				return Plugin_Changed;
			}
		}
		else if (delayExpired(spitter, 0, SPITTER_JUMP_DELAY))
		{
			AIPathMovement_Reset(spitter);
			delayStart(spitter, 0);
			buttons |= IN_JUMP;
			return Plugin_Changed;
		}
	}
	if (!onGround)
	{
		if (AIPathMovement_IsPathHopActive(spitter))
		{
			float correctedVelocity[3];
			if (AIPathMovement_ComputePathAirCorrection(spitter, velVec, 25.0, 1.0, 89.0, 0.3, 0.3, 0.12, correctedVelocity))
			{
				velVec = correctedVelocity;
				TeleportEntity(spitter, NULL_VECTOR, NULL_VECTOR, correctedVelocity);
			}
			AIPathMovement_AlignFacing(velVec, angles);
			return Plugin_Changed;
		}
		return Plugin_Continue;
	}
	AIPathMovement_Reset(spitter);
	if (curSpeed <= 150.0 || !g_hAllowBhop.BoolValue) { return Plugin_Continue; }
	targetDist = GetClosestSurvivorDistFast(spitter);
	if (targetDist < 0 || targetDist >= g_hBhopStartDistance.FloatValue) { return Plugin_Continue; }
	// 上次起跳安全检查因地形失败且仍在冷却期内时跳过尝试，避免受阻时每帧重复整套 trace
	if (AIPathMovement_IsRouteCheckThrottled(spitter)) { return Plugin_Continue; }
	GetClientEyeAngles(spitter, eyeAngle);
	bool pathGuided = false;
	float pathGoal[3];
	if (g_hPathBhop.BoolValue && AIPathSnapshot_IsReady(spitter) && !AIPathSnapshot_HasSpecialMoveAhead(spitter, 2))
	{
		float selfPos[3];
		float maxEstimateDist = curSpeed * 0.50;
		if (maxEstimateDist < 130.0)
			maxEstimateDist = 130.0;
		float laneOffset = AIPathSnapshot_GetSuggestedLateralOffset(spitter, g_hPathLaneOffset.FloatValue);
		if (AIPathSnapshot_GetLookAheadGoal(spitter, maxEstimateDist, laneOffset, pathGoal, g_hPathLookAheadDepth.IntValue))
		{
			GetClientAbsOrigin(spitter, selfPos);
			MakeVectorFromPoints(selfPos, pathGoal, eyeAngle);
			eyeAngle[2] = 0.0;
			GetVectorAngles(eyeAngle, eyeAngle);
			pathGuided = true;
		}
	}
	if (pathGuided)
	{
		buttons &= ~(IN_BACK | IN_MOVELEFT | IN_MOVERIGHT | IN_LEFT | IN_RIGHT);
		buttons |= IN_FORWARD;
	}
	buttons |= IN_JUMP;
	buttons |= IN_DUCK;
	float proposedVelocity[3], pushVelocity[3];
	GetAngleVectors(eyeAngle, pushVelocity, NULL_VECTOR, NULL_VECTOR);
	// 从跑动直接起跳的第一跳按 first_hop_ratio 折算推力 (0 = 不加), 完整推力留到落地再起跳时追加, 否则离地瞬间凭空多出一整份速度
	float hopImpulse = AIPathMovement_GetHopImpulse(spitter, g_hBhopSpeed.FloatValue, g_hBhopFirstHopRatio.FloatValue);
	// 推力只保留水平分量, 防止沿视线俯仰方向向上/向下加速；
	// 俯仰 ±90 时水平分量为零, 归一化会退化成纯垂直向量, 此时不加推力
	if (AIPathMovement_NormalizeHorizontal(pushVelocity))
		ScaleVector(pushVelocity, hopImpulse);
	GetEntPropVector(spitter, Prop_Data, "m_vecAbsVelocity", proposedVelocity);
	AddVectors(proposedVelocity, pushVelocity, proposedVelocity);
	// 起跳前限速, 保证安全检查使用的速度与实际推出的速度一致
	AIPathMovement_ClampHorizontalSpeed(proposedVelocity, g_hBhopMaxSpeed.FloatValue);
	if (!AIPathMovement_IsJumpRouteSafe(
		spitter,
		proposedVelocity,
		AIPathMovement_GetJumpAirTime(),
		56.0,
		hasSight,
		89.0
	))
	{
		AIPathMovement_MarkRouteCheckFailure(spitter);
		return Plugin_Continue;
	}
	bool hopped = spitterDoBhop(spitter, buttons, proposedVelocity);
	if (hopped)
	{
		// 消费掉本次落地推力授权, 引擎拒跳时下一帧不会重复领取
		AIPathMovement_MarkHopStart(spitter);
		if (pathGuided)
		{
			AIPathMovement_AlignFacing(proposedVelocity, angles);
			AIPathMovement_BeginPathHop(spitter, pathGoal, AIPathMovement_GetHorizontalSpeed(proposedVelocity), g_hBhopMaxSpeed.FloatValue);
		}
	}
	return Plugin_Changed;
}

public void OnClientDisconnect(int client)
{
	AIPathMovement_Reset(client);
	AIPathMovement_ResetHopChain(client);
	spitOweClear(client);
	spitHoldReset(client);
}

public void OnClientPutInServer(int client)
{
	AIPathMovement_Reset(client);
	AIPathMovement_ResetHopChain(client);
	spitOweClear(client);
	spitHoldReset(client);
	spitLastHurtTime[client] = 0.0;
}

public void playerHurtHandler(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client >= 1 && client <= MaxClients && isAiSpitter(client))
		spitLastHurtTime[client] = GetGameTime();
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
	spitLastHurtTime[client] = 0.0;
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

// 方法
// 起跳速度已在调用方按推力、限速构造并通过路线检查, 这里只负责写回, 保证检查与实际速度一致
bool spitterDoBhop(int client, int& buttons, const float velocity[3])
{
	if ((buttons & IN_FORWARD) || (buttons & IN_MOVELEFT) || (buttons & IN_MOVERIGHT))
	{
		static float velVec[3];
		velVec = velocity;
		TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, velVec);
		return true;
	}
	return false;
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
	static int i, pummelTarget, pouncedTarget, pulledTarget, jockedTarget;
	static float flow;
	static ArrayList flowList;
	pummelTarget = pouncedTarget = pulledTarget = jockedTarget = -1;
	flow = 0.0;
	flowList = new ArrayList(2);
	for (i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i)) { continue; }
		flow = L4D2Direct_GetFlowDistance(i);
		if (flow && flow != -9999.0) { flowList.Set(flowList.Push(flow), i, 1); }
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
	// 没有人被控：若 l4d_target_override 在场则把选靶权交还账本（优先胆汁/倒地），否则选路程最高生还者
	if (!IsValidSurvivor(pummelTarget) && !IsValidSurvivor(pouncedTarget) && !IsValidSurvivor(pulledTarget) && !IsValidSurvivor(jockedTarget))
	{
		if (LibraryExists("l4d_target_override") || flowList.Length < 1)
		{
			delete flowList;
			return -1;
		}
		flowList.Sort(Sort_Descending, Sort_Float);
		i = flowList.Get(0, 1);
		delete flowList;
		return i;
	}
	// 后续按优先级选取被控玩家，不再使用路程列表，先释放防止句柄泄漏
	delete flowList;
	// 根据优先级选取被控玩家
	for (i = 0; i < 6; i++)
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
}

// 结束这次等待并让这一口照常吐出去 (本口不再重新等)
void spitHoldFinish(int client)
{
	spitHoldActive[client] = false;
	spitHoldSpent[client] = true;
}

// 读 l4d_target_override 账本里某只特感当前登记的目标; 插件不可用时返回 0
int spitLedgerVictim(int attacker)
{
	if (GetFeatureStatus(FeatureType_Native, "AnneTarget_GetVictim") != FeatureStatus_Available)
		return 0;
	return AnneTarget_GetVictim(attacker);
}

// 这一口打算吐谁: 优先账本里的目标, 取不到时退回最近的生还者
int spitHoldGetTarget(int spitter)
{
	int target = spitLedgerVictim(spitter);
	if (IsValidSurvivor(target) && IsPlayerAlive(target))
		return target;
	target = GetClosetSurvivor(spitter);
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

// 安全 = 血量够、最近没挨打、没有能自由行动的生还者贴脸。动不了或正在被牛抱走的人威胁不到 Spitter, 不算贴脸。
bool spitIsSafe(int spitter)
{
	int maxHealth = GetEntProp(spitter, Prop_Data, "m_iMaxHealth");
	if (maxHealth <= 0 || float(GetClientHealth(spitter)) / float(maxHealth) < SPIT_SAFE_HEALTH_RATIO)
		return false;
	if (GetGameTime() - spitLastHurtTime[spitter] < SPIT_SAFE_NO_DAMAGE_TIME)
		return false;
	float selfPos[3], pos[3];
	GetClientAbsOrigin(spitter, selfPos);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i) || spitIsImmobilized(i)
			|| GetEntPropEnt(i, Prop_Send, "m_carryAttacker") > 0)
			continue;
		GetClientAbsOrigin(i, pos);
		if (GetVectorDistance(selfPos, pos, true) < SPIT_SAFE_RANGE * SPIT_SAFE_RANGE)
			return false;
	}
	return true;
}

// 找正在扑向 target 的控制类特感 (AI 看账本对齐且没控人、真人内鬼只看距离与未控人), 或正在抱人冲锋中的 Charger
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
		if (IsFakeClient(i) && spitLedgerVictim(i) != target)
			continue;
		GetClientAbsOrigin(i, pos);
		float dist = GetVectorDistance(pos, targetPos);
		if (dist > SPIT_HOLD_COMMIT_RANGE)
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
 */
bool spitHoldShouldSuppress(int spitter)
{
	if (!g_hHoldForControl.BoolValue)
	{
		if (spitHoldActive[spitter]) { spitHoldFinish(spitter); }
		return false;
	}
	if (spitHoldSpent[spitter])
		return false;

	int target = spitHoldGetTarget(spitter);
	// 目标已经动不了 (被控 / 倒地 / 挂边), 现在吐正好
	if (target <= 0 || spitIsImmobilized(target))
	{
		if (spitHoldActive[spitter]) { spitHoldFinish(spitter); }
		return false;
	}
	if (!spitIsSafe(spitter))
	{
		if (spitHoldActive[spitter]) { spitHoldFinish(spitter); }
		return false;
	}

	float now = GetGameTime();
	if (!spitHoldActive[spitter])
	{
		float dist;
		if (!spitFindIncomingControl(target, dist))
			return false;
		float wait = dist / SPIT_HOLD_APPROACH_SPEED;
		if (wait < SPIT_HOLD_MIN_TIME) { wait = SPIT_HOLD_MIN_TIME; }
		if (wait > SPIT_HOLD_MAX_TIME) { wait = SPIT_HOLD_MAX_TIME; }
		spitHoldActive[spitter] = true;
		spitHoldUntil[spitter] = now + wait;
		spitHoldLastDist[spitter] = dist;
		spitHoldNextScan[spitter] = now + SPIT_HOLD_SCAN_INTERVAL;
		spitHoldStallScans[spitter] = 0;
		return true;
	}

	if (now >= spitHoldUntil[spitter])
	{
		spitHoldFinish(spitter);
		return false;
	}
	if (now < spitHoldNextScan[spitter])
		return true;
	spitHoldNextScan[spitter] = now + SPIT_HOLD_SCAN_INTERVAL;

	float dist;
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
