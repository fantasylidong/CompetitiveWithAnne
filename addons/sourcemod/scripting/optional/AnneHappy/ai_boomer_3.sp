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
#define EYE_ANGLE_UP_HEIGHT 15.0
#define NAV_MESH_HEIGHT 20.0
#define FALL_DETECT_HEIGHT 120.0
#define COMMAND_INTERVAL 1.0
#define PLAYER_HEIGHT 72.0
#define TURN_ANGLE_DIVIDE 3.0
// 平滑转身：对准判定容差与单个目标最多占用的帧数（转不到就换下一个）
#define SPRAY_ALIGN_TOLERANCE 2.0
#define SPRAY_TURN_MAX_FRAMES 40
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
		version 		= "3.0.12",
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
	g_hForceBile,
	g_hBileFindRange,
	g_hVomitRange,
	g_hVomitMaxDmgDist,
	g_hHumanVomit,
	g_hVomitDuration,
	g_hVomitInterval,
	g_hTurnInterval,
	g_hAllowInDegreeForceBile,
	g_hAllowAutoFrame,
	g_hSprayTurnRate;

// Bools
bool
	can_bile[MAXPLAYERS + 1] = { true, ... },
	in_bile_interval[MAXPLAYERS + 1] = { false, ... },
	// 上一帧是否在喷吐，用来识别喷吐开始的那一帧
	wasSpraying[MAXPLAYERS + 1] = { false, ... };

// 按槽位跟踪 Boomer 定时器，防止死亡后同槽位新 Boomer 被前世定时器干扰
Handle
	g_hBileTimer[MAXPLAYERS + 1] = { null, ... },
	g_hAbilityTimer[MAXPLAYERS + 1] = { null, ... };

// 喷吐期间插件自己维护的视角（不读 bot 每帧被 AI 改写的眼角），以及当前目标已转向的帧数
float sprayAim[MAXPLAYERS + 1][3];
int sprayTurnFrames[MAXPLAYERS + 1];

// Ints，bile_frame 0 位：当前目标索引，1 位：循环次数
int
	bile_frame[MAXPLAYERS + 1][2],
	/* 第二次强制喷吐检测，0位：当前检测帧数，1位：目标检测帧数 */
	secondCheckFrame[MAXPLAYERS + 1];

// Lists
ArrayList
	targetList[MAXPLAYERS + 1] = { null };

// 最近生还者缓存（GetClosetSurvivor 内部有排序开销，无需每帧刷新）
#define CLOSEST_TARGET_CACHE_TIME 0.2
int cachedClosestTarget[MAXPLAYERS + 1] = { 0, ... };
float nextClosestTargetRefresh[MAXPLAYERS + 1] = { 0.0, ... };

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

	// 注意：保持默认 0（关闭），以符合“不要打开强制胆汁”的要求
	g_hForceBile = CreateConVar("ai_BoomerForceBile", "0", "是否开启生还者到 Boomer 喷吐范围内强制被喷", CVAR_FLAG, true, 0.0, true, 1.0);

	g_hBileFindRange = CreateConVar("ai_BoomerBileFindRange", "300", "在这个距离内有被控或倒地的生还 Boomer 会优先攻击，0 = 禁用", CVAR_FLAG, true, 0.0);
	g_hTurnInterval = CreateConVar("ai_BoomerTurnInterval", "15", "Boomer 喷吐旋转视角时每隔多少帧转移一个目标", CVAR_FLAG, true, 0.0);
	// 在角度内是否允许强制喷吐
	g_hAllowInDegreeForceBile = CreateConVar("ai_BoomerDegreeForceBile", "10", "是否允许目标和 Boomer 视角处在这个角度内且能看到目标头部强制喷吐，0 = 禁用", CVAR_FLAG, true, 0.0);
	g_hAllowAutoFrame = CreateConVar("ai_BoomerAutoFrame", "1", "是否允许 Boomer 根据目标的角度自动计算视野在下一个目标的帧数", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hSprayTurnRate = CreateConVar("ai_BoomerSprayTurnRate", "4.0", "喷吐时每帧最多转多少度，像真人一样依次扫过目标；0 = 直接对准（旧行为）", CVAR_FLAG, true, 0.0, true, 180.0);

	/* 其他 Cvar */
	g_hVomitRange = FindConVar("z_vomit_range");
	g_hVomitMaxDmgDist = FindConVar("z_vomit_maxdamagedist");
	g_hVomitDuration = FindConVar("z_vomit_duration");
	g_hVomitInterval = FindConVar("z_vomit_interval");

	// HookEvents
	HookEvent("player_spawn", evt_PlayerSpawn);
	HookEvent("player_death", evt_PlayerDeath);
	HookEvent("player_shoved", evt_PlayerShoved);
	HookEvent("round_start", evt_RoundStart);

	// SetConVars
	SetConVarFloat(FindConVar("boomer_exposed_time_tolerance"), 10000.0);
	SetConVarFloat(FindConVar("boomer_vomit_delay"), 0.1);
}

public void OnAllPluginsLoaded()
{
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
		ClearBoomerTimers(i);
}

public void OnPluginEnd()
{
	if (LibraryExists(ANNE_NEXTBOT_LIBRARY))
	{
		AnneNextBot_SetPathConsumer(AnneNextBotPathConsumer_Boomer, false);
	}
	FindConVar("boomer_exposed_time_tolerance").RestoreDefault();
	FindConVar("boomer_vomit_delay").RestoreDefault();
	for (int i = 0; i < MAXPLAYERS + 1; i++)
	{
		ClearBoomerTimers(i);
		delete targetList[i];
		targetList[i] = null;
	}
}

public void OnClientDisconnect(int client)
{
	ClearBoomerTimers(client);
	AIPathMovement_Reset(client);
	AIPathMovement_ResetHopChain(client);
}

public void AnneNextBot_OnBoomerPathSnapshotUpdated(int client)
{
    if (IsBoomer(client) && !AIPathSnapshot_IsReady(client))
        AIPathMovement_Reset(client);
}

/* 回合开始，重置状态与定时器 */
public void evt_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	for (int i = 0; i < MAXPLAYERS + 1; i++)
	{
		ClearBoomerTimers(i);
		can_bile[i] = true;
		in_bile_interval[i] = false;
		wasSpraying[i] = false;
		secondCheckFrame[i] = 0;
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
		ClearBoomerTimers(client);
}

public void evt_PlayerShoved(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (!IsBoomer(client)) { return; }
	AIPathMovement_Reset(client);
	in_bile_interval[client] = true;
	ScheduleAbilityTimer(client, 1.5);
}

public void evt_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (!IsBoomer(client)) { return; }
	ClearBoomerTimers(client);
	can_bile[client] = true;
	in_bile_interval[client] = false;
	AIPathMovement_Reset(client);
	AIPathMovement_ResetHopChain(client);
	bile_frame[client][0] = bile_frame[client][1] = 0;
	wasSpraying[client] = false;
	sprayTurnFrames[client] = 0;
	// Build ArrayList
	if (targetList[client] != null) { targetList[client].Clear(); }
	else { targetList[client] = new ArrayList(2); }
}

void ClearBoomerTimers(int client)
{
	if (client < 0 || client > MaxClients) { return; }
	if (g_hBileTimer[client] != null)
	{
		delete g_hBileTimer[client];
		g_hBileTimer[client] = null;
	}
	if (g_hAbilityTimer[client] != null)
	{
		delete g_hAbilityTimer[client];
		g_hAbilityTimer[client] = null;
	}
}

void ScheduleBileTimer(int client, float delay)
{
	if (client < 1 || client > MaxClients) { return; }
	if (g_hBileTimer[client] != null)
	{
		delete g_hBileTimer[client];
		g_hBileTimer[client] = null;
	}
	g_hBileTimer[client] = CreateTimer(delay, Timer_ResetBile, GetClientUserId(client));
}

void ScheduleAbilityTimer(int client, float delay)
{
	if (client < 1 || client > MaxClients) { return; }
	if (g_hAbilityTimer[client] != null)
	{
		delete g_hAbilityTimer[client];
		g_hAbilityTimer[client] = null;
	}
	g_hAbilityTimer[client] = CreateTimer(delay, Timer_ResetAbility, GetClientUserId(client));
}

bool IsHumanVomitActive()
{
	return g_hHumanVomit != null && g_hHumanVomit.BoolValue;
}

float GetEffectiveSprayRange()
{
	float range = (g_hVomitRange != null) ? g_hVomitRange.FloatValue : 300.0;
	if (IsHumanVomitActive() && g_hVomitMaxDmgDist != null && g_hVomitMaxDmgDist.FloatValue > range)
		return g_hVomitMaxDmgDist.FloatValue;
	return range;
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
	Action result = BoomerRunCmd(client, buttons, angles);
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

Action BoomerRunCmd(int client, int &buttons, float angles[3])
{
	float self_pos[3], self_eye_pos[3], targetPos[3], target_eye_pos[3], vec_speed[3], aim_angles[3], vel_buffer[3], targetDist, cur_speed;
	int flags, target, ability, isAbilityUsing, i;
	bool has_sight;

	flags = GetEntityFlags(client);
	bool onGround = (flags & FL_ONGROUND) != 0;
	bool onLadder = GetEntityMoveType(client) == MOVETYPE_LADDER;
	// 地面/梯子登记要每帧、在任何提前返回之前完成 (包括下面 ability 无效的返回), 否则站在地上的帧漏登记会被误判成滞空落地, 让停顿后的第一跳白拿一份推力
	// 传入 onLadder 让梯顶 dismount 那段短暂离地不被当成落地
	if (onGround || onLadder)
		AIPathMovement_NotifyGrounded(client, onLadder);

	target = AnneTarget_GetVictimOrDefault(client, GetCachedClosestSurvivor(client));
	ability = GetEntPropEnt(client, Prop_Send, "m_customAbility");
	if (!IsValidEntity(ability))
	{
		wasSpraying[client] = false;
		return Plugin_Continue;
	}
	if (targetList[client] == null) { targetList[client] = new ArrayList(2); }

	has_sight = view_as<bool>(GetEntProp(client, Prop_Send, "m_hasVisibleThreats"));
	isAbilityUsing = GetEntProp(ability, Prop_Send, "m_isSpraying");

	GetEntPropVector(client, Prop_Data, "m_vecVelocity", vec_speed);
	cur_speed = SquareRoot(Pow(vec_speed[0], 2.0) + Pow(vec_speed[1], 2.0));
	if (onGround || onLadder)
		AIPathMovement_Reset(client);
	else if (isAbilityUsing || (buttons & (IN_ATTACK | IN_ATTACK2)))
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

	// 喷吐开始的那一帧：从当前视角起步，并立刻建好本次喷吐的目标队列（不再等第一发命中后才建）
	bool sprayStarted = isAbilityUsing && !wasSpraying[client];
	wasSpraying[client] = isAbilityUsing != 0;
	if (sprayStarted)
	{
		GetClientEyeAngles(client, sprayAim[client]);
		sprayTurnFrames[client] = 0;
		// 上一次喷吐的队列只在插件自己按喷吐键时由 Timer_ResetBile 清掉；引擎 AI 自己喷的那一次没有这个定时器，
		// 残留的队列会让这一次既不初次对准（要求队列为空）也不扫喷（索引已走完）。每次喷吐开始都重建。
		targetList[client].Clear();
		bile_frame[client][0] = bile_frame[client][1] = 0;
		if (g_hTurnVision.BoolValue)
			BuildSprayQueue(client);
	}

	if (IsValidSurvivor(target)) {
		GetEntPropVector(target, Prop_Send, "m_vecOrigin", targetPos);
		GetClientEyePosition(target, target_eye_pos);
		targetDist = GetVectorDistance(self_pos, targetPos);
	}

	// === 初次对准 + 贴脸仰角兜底（修正 C） =========================================
	if (!pathAirFacing && has_sight && IsValidSurvivor(target) && !in_bile_interval[client] && targetList[client].Length < 1)
	{
		if (targetDist <= GetEffectiveSprayRange())
		{
			ComputeAimAngles(client, target, aim_angles, AimEye);

			// 粒子模式保留喷吐仰角补偿；真人直线射线模式无重力下坠，不强抬仰角
			if (g_hUpVision.BoolValue && !IsHumanVomitActive())
				LiftVomitAim(aim_angles[0], targetDist, self_eye_pos[2] - target_eye_pos[2]);
			ApplySprayAim(client, aim_angles, isAbilityUsing != 0);

			/* 判断第一个目标是否需要强行被喷，boomer 能力使用后过一个目标帧数延时再做一次检测 */
			if (g_hAllowInDegreeForceBile.BoolValue && isInAimOffset(client, target, g_hAllowInDegreeForceBile.FloatValue) && !IsSurvivorBiledNow(target) && isAbilityUsing)
			{
				if (secondCheckFrame[target] < g_hTurnInterval.IntValue) { secondCheckFrame[target]++; }
				else if (secondCheck(client, target))
				{
					#if DEBUG_ALL
						PrintToConsoleAll("[Ai-Boomer]：%N 第一个目标是：%N 二次检测通过，强制被喷", client, target);
					#endif
					L4D_CTerrorPlayer_OnVomitedUpon(target, client);
					secondCheckFrame[target] = 0;
				}
			}
		}
	}

	// === 旋转多目标（修正 B：重算距离 + 眼睛高度差 + 贴脸仰角兜底） =================
	if (!pathAirFacing && targetList[client].Length >= 1 && !in_bile_interval[client] && g_hTurnVision.BoolValue)
	{
		/* 当前喷吐目标索引小于胖子目标数 */
		if (bile_frame[client][0] < targetList[client].Length)
		{
			/* 获得下一个要转向的目标 */
			int turnTarget = targetList[client].Get(bile_frame[client][0], 1);
			float turnAngle = targetList[client].Get(bile_frame[client][0], 0);
			// 排序键里普通目标带了一圈偏移，这里还原成真实夹角
			while (turnAngle >= SPRAY_HELPLESS_SORT_OFFSET) { turnAngle -= SPRAY_HELPLESS_SORT_OFFSET; }

			if (!IsValidSurvivor(turnTarget) || !IsPlayerAlive(turnTarget))
			{
				bile_frame[client][0] += 1;
				bile_frame[client][1] = 0;
				return Plugin_Continue;
			}

			float turnTargetPos[3], turnTargetEye[3];
			GetClientAbsOrigin(turnTarget, turnTargetPos);
			GetClientEyePosition(turnTarget, turnTargetEye);
			float turnDist = GetVectorDistance(self_pos, turnTargetPos);

			/* 视野转向 & 上抬 */
			ComputeAimAngles(client, turnTarget, aim_angles, AimEye);
			if (g_hUpVision.BoolValue && !IsHumanVomitActive())
				LiftVomitAim(aim_angles[0], turnDist, self_eye_pos[2] - turnTargetEye[2]);
			// 每帧最多转 ai_BoomerSprayTurnRate 度；还没转到位时只转身，不计停留帧、不判强制喷吐
			if (!ApplySprayAim(client, aim_angles, isAbilityUsing != 0))
			{
				if (++sprayTurnFrames[client] >= SPRAY_TURN_MAX_FRAMES)
				{
					sprayTurnFrames[client] = 0;
					bile_frame[client][0] += 1;
					bile_frame[client][1] = 0;
				}
				return Plugin_Continue;
			}
			sprayTurnFrames[client] = 0;

			/* 强制喷吐检测，帧数确认 */
			// 平滑转身时转向本身已经花了时间，对准后只需短暂停留；直接对准时沿用按夹角折算帧数的旧逻辑
			int targetFrame;
			if (g_hSprayTurnRate.FloatValue > 0.0) { targetFrame = 2; }
			else { targetFrame = g_hAllowAutoFrame.BoolValue ? RoundToNearest(turnAngle / TURN_ANGLE_DIVIDE) : g_hTurnInterval.IntValue; }
			#if DEBUG_ALL
				PrintToConsoleAll("[Ai-Boomer]：下一个目标是：%N，角度：%.2f°，检测帧数：%d", turnTarget, turnAngle, targetFrame);
			#endif

			/* 当前 targetFrame = 0，代表目标就在面前，无需再次检测，直接强制被喷即可 */
			if (g_hAllowInDegreeForceBile.BoolValue && g_hAllowAutoFrame.BoolValue && targetFrame == 0)
			{
				if (!IsSurvivorBiledNow(turnTarget))
					L4D_CTerrorPlayer_OnVomitedUpon(turnTarget, client);
				secondCheckFrame[turnTarget] = 0;
				bile_frame[client][0] += 1;
				return Plugin_Continue;
			}

			if (bile_frame[client][1] < targetFrame)
			{
				bile_frame[client][1] += 1;
				if (g_hAllowInDegreeForceBile.BoolValue)
				{
					if (IsSurvivorBiledNow(turnTarget))
					{
						#if DEBUG_ALL
							PrintToConsoleAll("[Ai-Boomer]：目标：%N 已在喷吐状态，切下一个", turnTarget);
						#endif
						bile_frame[client][1] = secondCheckFrame[turnTarget] = 0;
						bile_frame[client][0] += 1;
						return Plugin_Continue;
					}

					// 用当前 Boomer 的停留帧，在切下一个目标之前做补判。
					if (bile_frame[client][1] == targetFrame && secondCheck(client, turnTarget))
					{
						#if DEBUG_ALL
							PrintToConsoleAll("[Ai-Boomer]：%N 当前目标：%N，二次检测通过，强制被喷", client, turnTarget);
						#endif
						L4D_CTerrorPlayer_OnVomitedUpon(turnTarget, client);
						secondCheckFrame[turnTarget] = 0;
					}
				}
			}
			/* 没喷完，但是一个目标帧数满了，目标索引 + 1，继续喷下一个目标 */
			else
			{
				bile_frame[client][0] += 1;
				bile_frame[client][1] = 0;
			}
		}
	}

	// 默认只允许落地主动喷吐；音理开关仅解除空中限制，不改变连跳决策和触发距离。
	bool validVomitTarget = IsValidSurvivor(target) && has_sight;
	bool canUseVomitHere = onGround || g_hJumpVomit.BoolValue;
	if (validVomitTarget && canUseVomitHere && targetDist <= 0.8 * g_hVomitRange.FloatValue
		&& !in_bile_interval[client] && can_bile[client])
	{
		buttons |= IN_FORWARD;
		buttons |= IN_ATTACK;
		ScheduleBileTimer(client, g_hVomitDuration.FloatValue);
		can_bile[client] = false;
	}

	// === 倒地/被控近战：有条件触发；若本帧喷吐则清掉右键（修正 A） ================
	if (IsValidSurvivor(target) && (IsClientIncapped(target) || IsClientPinned(target)) && targetDist <= 80.0)
	{
		if (FloatAbs(self_pos[2] - targetPos[2]) <= PLAYER_HEIGHT)
		{
			float tgtEye[3];
			GetClientEyePosition(target, tgtEye);
			if (L4D2_IsVisibleToPlayer(client, TEAM_INFECTED, 0, 0, tgtEye))
			{
				// 只有喷吐不可用（在CD/被推）或当前没视线时，才允许右键
				if (!can_bile[client] || in_bile_interval[client] || !has_sight)
				{
					buttons |= IN_ATTACK2;
				}
			}
		}
	}

	// 若已决定喷吐，则强制取消右键，避免动画被抢（修正 A 兜底）
	if (buttons & IN_ATTACK)
	{
		buttons &= ~IN_ATTACK2;
	}

	// === 强行被喷（保持存在，但默认 Cvar=0 不会生效；你说“不要打开”） ============
	if (g_hForceBile.BoolValue && (buttons & IN_ATTACK) && !in_bile_interval[client] && IsValidSurvivor(target))
	{
		in_bile_interval[client] = true;
		for (i = 1; i <= MaxClients; i++)
		{
			if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i)) { continue; }
			float target_eye_pos2[3];
			GetClientEyePosition(i, target_eye_pos2);
			if (GetVectorDistance(self_eye_pos, target_eye_pos2) > g_hVomitRange.FloatValue) { continue; }
			Handle trace = TR_TraceRayFilterEx(self_eye_pos, target_eye_pos2, MASK_VISIBLE, RayType_EndPoint, TR_VomitClientFilter, client);
			if (!TR_DidHit(trace) || TR_GetEntityIndex(trace) == i)
			{
				#if DEBUG_ALL
					PrintToConsoleAll("[Ai-Boomer]：开启强制被喷：目标：%N，强制被喷", i);
				#endif
				delete trace;
				L4D_CTerrorPlayer_OnVomitedUpon(i, client);
			}
			delete trace;
		}
		ScheduleAbilityTimer(client, g_hVomitInterval.FloatValue);
	}

	// 有有效路径时允许在拐角等无直视场景继续沿 PathFollower 连跳。
	// 上次起跳安全检查因地形失败且仍在冷却期内时跳过尝试，避免受阻时每帧重复整套 trace。
	bool canUsePath = g_hPathBhop.BoolValue && AIPathSnapshot_IsReady(client) && !AIPathSnapshot_HasSpecialMoveAhead(client, 2);
	if (g_hAllowBhop.BoolValue && IsValidSurvivor(target) && (has_sight || canUsePath) && (flags & FL_ONGROUND)
		&& ((0.5 * g_hVomitRange.FloatValue) < targetDist && targetDist < g_hBhopStartDistance.FloatValue)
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
		// 从跑动直接起跳的第一跳按 first_hop_ratio 折算推力 (0 = 不加), 完整推力留到落地再起跳时追加, 否则离地瞬间凭空多出一整份速度
		float hopImpulse = AIPathMovement_GetHopImpulse(client, g_hBhopSpeed.FloatValue, g_hBhopFirstHopRatio.FloatValue);
		vel_buffer = CalculateVel(self_pos, bhopTarget, hopImpulse);
		float proposedVelocity[3];
		BuildBhopVelocity(client, vel_buffer, hopImpulse > 0.0, proposedVelocity);
		float airTime = AIPathMovement_GetJumpAirTime();
		// 路线检查使用起跳后的实际速度而不是单独的推力向量, 第一跳没有推力时才能检查到真正的落点
		if (!AIPathMovement_IsJumpRouteSafe(client, proposedVelocity, airTime, 56.0, has_sight, 89.0))
		{
			if (!pathGuided || !has_sight)
			{
				AIPathMovement_MarkRouteCheckFailure(client);
				return pathAirFacing ? Plugin_Changed : Plugin_Continue;
			}

			bhopTarget = targetPos;
			vel_buffer = CalculateVel(self_pos, bhopTarget, hopImpulse);
			BuildBhopVelocity(client, vel_buffer, hopImpulse > 0.0, proposedVelocity);
			pathGuided = false;
			if (!AIPathMovement_IsJumpRouteSafe(client, proposedVelocity, airTime, 56.0, true, 89.0))
			{
				AIPathMovement_MarkRouteCheckFailure(client);
				return pathAirFacing ? Plugin_Changed : Plugin_Continue;
			}
		}
		if (pathGuided)
		{
			buttons &= ~(IN_BACK | IN_MOVELEFT | IN_MOVERIGHT | IN_LEFT | IN_RIGHT);
			buttons |= IN_FORWARD;
		}
		buttons |= IN_JUMP;
		buttons |= IN_DUCK;
		if (Do_Bhop(client, buttons, proposedVelocity))
		{
			// 消费掉本次落地推力授权, 引擎拒跳时下一帧不会重复领取
			AIPathMovement_MarkHopStart(client);
			if (pathGuided)
			{
				AIPathMovement_AlignFacing(proposedVelocity, angles);
				AIPathMovement_BeginPathHop(client, bhopTarget, AIPathMovement_GetHorizontalSpeed(proposedVelocity), g_hBhopMaxSpeed.FloatValue);
			}
			return Plugin_Changed;
		}
		AIPathMovement_MarkRouteCheckFailure(client);
	}

	/* 爬梯子时，禁止连跳，蹲下与喷吐 */
	if (GetEntityMoveType(client) & MOVETYPE_LADDER)
	{
		buttons &= ~IN_ATTACK;
		buttons &= ~IN_ATTACK2;
		buttons &= ~IN_JUMP;
		buttons &= ~IN_DUCK;
	}
	return pathAirFacing ? Plugin_Changed : Plugin_Continue;
}

bool secondCheck(int client, int target)
{
	if (!IsBoomer(client) || !IsPlayerAlive(client) || !IsValidSurvivor(target) || !IsPlayerAlive(target)) { return false; }
	/* 目标有效，检测角度，可见性，距离 */
	float selfPos[3] = {0.0}, targetPos[3] = {0.0}, dist;
	GetClientEyePosition(client, selfPos);
	GetClientEyePosition(target, targetPos);
	dist = GetVectorDistance(selfPos, targetPos);
	if (dist > GetEffectiveSprayRange() || !isInAimOffset(client, target, g_hAllowInDegreeForceBile.FloatValue) || IsSurvivorBiledNow(target)) { return false; }
	Handle trace = TR_TraceRayFilterEx(selfPos, targetPos, MASK_VISIBLE, RayType_EndPoint, TR_VomitClientFilter, client);
	if (!TR_DidHit(trace) || TR_GetEntityIndex(trace) == target)
	{
		delete trace;
		return true;
	}
	delete trace;
	return false;
}

bool TR_VomitClientFilter(int entity, int contentsMask, int self)
{
	/* 被喷的玩家，射线可以通过 */
	if (IsSurvivorBiledNow(entity)) { return false; }
	return entity != self;
}

// 重置胖子能力使用限制
public Action Timer_ResetAbility(Handle timer, int userId)
{
	int client = GetClientOfUserId(userId);
	if (client >= 1 && client <= MaxClients && g_hAbilityTimer[client] == timer)
		g_hAbilityTimer[client] = null;
	if (IsBoomer(client) && IsPlayerAlive(client))
	{
		can_bile[client] = true;
		in_bile_interval[client] = false;
	}
	return Plugin_Stop;
}

public Action Timer_ResetBile(Handle timer, int userId)
{
	int client = GetClientOfUserId(userId);
	if (client >= 1 && client <= MaxClients && g_hBileTimer[client] == timer)
		g_hBileTimer[client] = null;
	if (IsBoomer(client) && IsPlayerAlive(client))
	{
		can_bile[client] = false;
		in_bile_interval[client] = true;
		// 喷吐时间过后，清除目标集合数据
		if (targetList[client] != null) targetList[client].Clear();
		bile_frame[client][0] = bile_frame[client][1] = 0;
		ScheduleAbilityTimer(client, g_hVomitInterval.FloatValue);
	}
	return Plugin_Stop;
}

// 获取目标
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
		// 寻找范围内符合要求的玩家，优先找被控或者倒地的
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && GetClientTeam(i) == TEAM_SURVIVOR && IsPlayerAlive(i) && (IsClientIncapped(i) || IsClientPinned(i)))
			{
				GetClientEyePosition(i, targetEyePos);
				float dx = eyePos[0] - targetEyePos[0];
				float dy = eyePos[1] - targetEyePos[1];
				if ((dx * dx + dy * dy) <= maxRangeSq)
				{
					Handle hTrace = TR_TraceRayFilterEx(eyePos, targetEyePos, MASK_VISIBLE, RayType_EndPoint, TR_VomitClientFilter, specialInfected);
					if (!TR_DidHit(hTrace) || TR_GetEntityIndex(hTrace) == i)
					{
						delete hTrace;
						curTarget = i;
						SITL_CommitVictim(specialInfected, i);
						return Plugin_Changed;
					}
					delete hTrace;
				}
			}
		}
	}
	return Plugin_Continue;
}

// 当生还被胖子喷中时，开始计算范围内的玩家
public Action L4D_OnVomitedUpon(int victim, int &attacker, bool &boomerExplosion)
{
	// attacker 可能为 0（胆汁弹、Boomer 爆炸溅射），无效或非 AI Boomer 不构建转喷队列
	if (attacker < 1 || attacker > MaxClients || !IsClientInGame(attacker) || !IsBoomer(attacker)) { return Plugin_Continue; }
	/* 每次喷吐排除当前被喷目标与已经被喷了的目标，选择最近目标继续喷吐 */
	if (targetList[attacker] == null) { targetList[attacker] = new ArrayList(2); }
	// 已存在转喷队列时不重复构建，防止强喷同步触发本 forward 时目标重复膨胀
	if (targetList[attacker].Length > 0) { return Plugin_Continue; }

	// 当前 Boomer 目标集合中没有目标（例如喷吐开始时射程内没人），按同一规则补建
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

// 检测下一帧的位置是否会撞墙或向下受到伤害或会掉落
bool Dont_HitWall_Or_Fall(int client, float vel[3])
{
	bool hullrayhit = false;
	int down_hullray_hitent = -1;
	char down_hullray_hitent_classname[16] = {'\0'};
	float selfpos[3] = {0.0}, resultpos[3] = {0.0}, mins[3] = {0.0}, maxs[3] = {0.0}, hullray_endpos[3] = {0.0}, down_hullray_startpos[3] = {0.0}, down_hullray_endpos[3] = {0.0}, down_hullray_hitpos[3] = {0.0};

	GetClientAbsOrigin(client, selfpos);
	AddVectors(selfpos, vel, resultpos);
	GetClientMins(client, mins);
	GetClientMaxs(client, maxs);

	selfpos[2] += NAV_MESH_HEIGHT;
	resultpos[2] += NAV_MESH_HEIGHT;

	// 由自身位置 +NAV_MESH_HEIGHT 高度 向前射出大小为 mins，maxs 的固体，检测前方 NAV_MESH_HEIGHT 距离是否能撞到，撞到则不允许连跳
	Handle hTrace = TR_TraceHullFilterEx(selfpos, resultpos, mins, maxs, MASK_NPCSOLID_BRUSHONLY, TR_EntityFilter);
	if (TR_DidHit(hTrace))
	{
		hullrayhit = true;
		TR_GetEndPosition(hullray_endpos, hTrace);
		if (GetVectorDistance(selfpos, hullray_endpos) <= NAV_MESH_HEIGHT)
		{
			delete hTrace;
			return false;
		}
	}
	delete hTrace;

	resultpos[2] -= NAV_MESH_HEIGHT;

	// 没有撞到，说明前方无障碍物；撞到且距离 > NAV_MESH_HEIGHT，则从撞停点还原脚底高度向下检测悬崖/伤害体
	if (!hullrayhit)
	{
		down_hullray_startpos = resultpos;
	}
	else
	{
		down_hullray_startpos = hullray_endpos;
		down_hullray_startpos[2] -= NAV_MESH_HEIGHT;
	}
	CopyVectors(down_hullray_startpos, down_hullray_endpos);
	down_hullray_endpos[2] -= 100000.0;

	Handle hDownTrace = TR_TraceHullFilterEx(down_hullray_startpos, down_hullray_endpos, mins, maxs, MASK_NPCSOLID_BRUSHONLY, TR_EntityFilter);
	if (TR_DidHit(hDownTrace))
	{
		TR_GetEndPosition(down_hullray_hitpos, hDownTrace);
		// 如果向下的射线撞到的位置减去起始位置的高度大于 FALL_DETECT_HEIGHT 则说明会掉下去，返回 false
		if (FloatAbs(down_hullray_startpos[2] - down_hullray_hitpos[2]) > FALL_DETECT_HEIGHT)
		{
			delete hDownTrace;
			return false;
		}
		down_hullray_hitent = TR_GetEntityIndex(hDownTrace);
		GetEdictClassname(down_hullray_hitent, down_hullray_hitent_classname, sizeof(down_hullray_hitent_classname));
		if (strcmp(down_hullray_hitent_classname, "trigger_hurt") == 0)
		{
			delete hDownTrace;
			return false;
		}
		delete hDownTrace;
		return true;
	}
	delete hDownTrace;
	return false;
}

bool TR_EntityFilter(int entity, int mask)
{
	if (entity > 0 && entity <= MaxClients) { return false; }
	else
	{
		char classname[32] = {'\0'};
		GetEdictClassname(entity, classname, sizeof(classname));
		if (strcmp(classname, "infected") == 0 || strcmp(classname, "witch") == 0 || strcmp(classname, "prop_physics") == 0 || strcmp(classname, "tank_rock") == 0) { return false; }
	}
	return true;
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

// 胖子连跳
bool Do_Bhop(int client, int &buttons, const float velocity[3])
{
	if (buttons & IN_FORWARD || buttons & IN_MOVELEFT || buttons & IN_MOVERIGHT) { if (ClientPush(client, velocity)) { return true; } }
	return false;
}

bool ClientPush(int client, const float velocity[3])
{
	float vel[3];
	vel = velocity;
	if (Dont_HitWall_Or_Fall(client, vel))
	{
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

static bool isInAimOffset(int attacker, int target, float offset)
{
	if (!IsBoomer(attacker) || !IsPlayerAlive(attacker) || !IsValidSurvivor(target) || !IsPlayerAlive(target)) { return false; }
	static float angle;
	angle = getSelfTargetAngle(attacker, target);
	return angle != -1.0 && angle <= offset;
}

static float getSelfTargetAngle(int attacker, int target)
{
	if (!IsBoomer(attacker) || !IsPlayerAlive(attacker) || !IsValidSurvivor(target) || !IsPlayerAlive(target)) { return -1.0; }
	static float selfEyePos[3], targetEyePos[3], resultPos[3], selfEyeVector[3];
	// 和目标的方向向量，要在 NormalizeVector 前将向量 xz 方向设置为 0
	GetClientEyePosition(attacker, selfEyePos);
	GetClientEyePosition(target, targetEyePos);
	selfEyePos[2] = targetEyePos[2] = 0.0;
	MakeVectorFromPoints(selfEyePos, targetEyePos, resultPos);
	NormalizeVector(resultPos, resultPos);
	// 自己眼睛看的方向向量
	GetClientEyeAngles(attacker, selfEyePos);
	selfEyePos[0] = selfEyePos[2] = 0.0;
	GetAngleVectors(selfEyePos, selfEyeVector, NULL_VECTOR, NULL_VECTOR);
	NormalizeVector(selfEyeVector, selfEyeVector);
	return RadToDeg(ArcCosine(GetVectorDotProduct(selfEyeVector, resultPos)));
}

// 把视角写到 aim；喷吐中且开了限速时每帧最多转 ai_BoomerSprayTurnRate 度。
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

	bool aligned = true;
	for (int axis = 0; axis < 2; axis++)
	{
		float delta = NormalizeSprayAngle(aim[axis] - sprayAim[client][axis]);
		if (FloatAbs(delta) > SPRAY_ALIGN_TOLERANCE)
			aligned = false;
		if (delta > rate) { delta = rate; }
		else if (delta < -rate) { delta = -rate; }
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

// 本次喷吐的目标队列：倒地 / 被控的人整组排在最前（最没法躲，身上压着的特感还会挡胆汁，越早喷越好），
// 组内与普通目标都按离当前视线的夹角从小到大排，Boomer 顺着一个方向扫过去而不是左右甩头。
// 倒地 / 被控目标眼位很低，常被矮掩体或救人的队友挡住，所以看不见也保留在队列里，
// 但排到所有能直接喷到的目标之后，避免一开始就转向墙后的人空耗喷吐时间；已经被喷的人不进队列。
void BuildSprayQueue(int client)
{
	float eyePos[3], targetEyePos[3];
	float effectiveRange = GetEffectiveSprayRange();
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
		float angle = getSelfTargetAngle(client, i);
		if (angle < 0.0) { continue; }
		float sortOffset = !visible ? SPRAY_HIDDEN_SORT_OFFSET : (helpless ? 0.0 : SPRAY_HELPLESS_SORT_OFFSET);
		targetList[client].Set(targetList[client].Push(angle + sortOffset), i, 1);
	}
	if (targetList[client].Length > 1) { targetList[client].Sort(Sort_Ascending, Sort_Float); }
}
