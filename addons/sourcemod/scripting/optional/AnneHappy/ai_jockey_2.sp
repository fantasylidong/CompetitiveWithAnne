#pragma semicolon 1
#pragma newdecls required

// 头文件
#include <sourcemod>
#include <sdktools>
#include <left4dhooks>
#include <treeutil>
#include "ai_path_movement.inc"
#include "ai_watch_debounce.inc"
#undef REQUIRE_PLUGIN
#include <si_target_limit>
#include <anne_ai_blackboard>
#define REQUIRE_PLUGIN
#undef REQUIRE_EXTENSIONS
#include <actions>
#define REQUIRE_EXTENSIONS

#define CVAR_FLAG FCVAR_NONE
#define SPECIAL_JUMP_DIST 250.0
#define BACK_JUMP_DIST 70.0
#define FREEZE_MAX_TIME 0.8
#define BAIT_MIN_TIME 0.20
#define SHOVE_INTERVAL 1.0
#define SHOVE_REACTION_TIME 0.20
#define MAX_BHOP_BASE_SPEED 400.0
#define JOCKEY_MIN_JUMP_SPEED 275.0
#define JOCKEY_WATCH_DEBOUNCE 0.10
#define JOCKEY_COOP_WINDOW 2.5
#define JOCKEY_COOP_RADIUS 450.0
#define JOCKEY_LEAD_MAX_TIME 0.35
#define JOCKEY_SHOVE_REACT_ARM_TTL 2.2
#define JOCKEY_SHOVE_EVADE_TIME 0.55
#define JOCKEY_STUCK_EVADE_TIME 0.45
#define JOCKEY_BAIT_WANTED_TIMEOUT 0.35
#define JOCKEY_BAIT_PUNISH_WINDOW 0.35
#define LOCO_GAMEDATA "l4d2_ai_charger3"
#define DEBUG_ALL 0

enum AimType
{
	AimEye,
	AimBody,
	AimChest
};
enum
{
	ACTION_FROZEN,
	ACTION_JUMP_BACK,
	ACTION_JUMP_HIGH,
	ACTION_COUNT
};

public Plugin myinfo = 
{
	name 			= "Ai_Jockey 2.0 版本",
	author 			= "Breezy，High Cookie，Standalone，Newteee，cravenge，Harry，Sorallll，PaimonQwQ，夜羽真白",
	description 	= "觉得Ai猴子太弱了？ Try this！",
	version 		= "2026.12.12",
	url 			= "https://steamcommunity.com/id/saku_ra/"
}

// ConVars
ConVar g_hBhopSpeed, g_hStartHopDistance, g_hJockeyStumbleRadius, g_hShovedCooldown,
		g_hSpecialJumpAngle, g_hSpecialJumpChance, g_hActionChance, g_hAllowInterControl, g_hBackVision,
		g_hActionReflex, g_hActionBait;
// Ints
int g_iState[MAXPLAYERS + 1][8], g_iActionArray[ACTION_COUNT];
// Float
float g_fShovedTime[MAXPLAYERS + 1] = {0.0}, g_fNoActionTime[MAXPLAYERS + 1][2], g_fPlayerShovedTime[MAXPLAYERS + 1] = {0.0};
// Bools
bool
	g_bCanAttackPinned[MAXPLAYERS + 1] = { false },
	g_bCanBackVision[MAXPLAYERS + 1] = { false },
	g_bAllowInterControl = false;
// StringMap
StringMap interControlMap = null;

// Actions.ext + ILocomotion 原生反射与 AnneJockeyBait 子状态机资源（可选，缺失时优雅降级）
Handle
	g_hSdkMyNextBotPointer = null,
	g_hSdkGetLocomotion = null,
	g_hSdkLocoApproach = null,
	g_hSdkLocoFaceTowards = null;
bool
	g_bActionsExtReady = false,
	g_bLocoReady = false;
BehaviorAction
	g_hJockeyBaitAction[MAXPLAYERS + 1] = { INVALID_ACTION, ... };
bool
	g_bJockeyBaitWanted[MAXPLAYERS + 1] = { false, ... },
	g_bShoveReactArmed[MAXPLAYERS + 1] = { false, ... };
int
	g_iJockeyBaitTarget[MAXPLAYERS + 1] = { 0, ... }, // 本轮已抽过骗推的目标 UserID，也是反扑唯一允许的目标
	g_iJockeyBaitMode[MAXPLAYERS + 1] = { 0, ... },
	g_iJockeyBaitSide[MAXPLAYERS + 1] = { 1, ... },
	g_iLastShovedTick[MAXPLAYERS + 1] = { -1, ... },
	g_iLastStuckTick[MAXPLAYERS + 1] = { -1, ... },
	g_iShoveEvadeSide[MAXPLAYERS + 1] = { 1, ... },
	g_iStuckSide[MAXPLAYERS + 1] = { 1, ... };
float
	g_fJockeyBaitWantedAt[MAXPLAYERS + 1] = { 0.0, ... },
	g_fJockeyBaitEnd[MAXPLAYERS + 1] = { 0.0, ... },
	g_fJockeyBaitPunishUntil[MAXPLAYERS + 1] = { 0.0, ... },
	g_fShoveReactExpire[MAXPLAYERS + 1] = { 0.0, ... },
	g_fShoveEvadeUntil[MAXPLAYERS + 1] = { 0.0, ... },
	g_fStuckEvadeUntil[MAXPLAYERS + 1] = { 0.0, ... },
	g_fStuckLastJump[MAXPLAYERS + 1] = { 0.0, ... },
	g_vecShoveAwayDir[MAXPLAYERS + 1][3];

public void OnPluginStart()
{
	g_hBhopSpeed = CreateConVar("ai_JockeyBhopSpeed", "80.0", "Jockey 连跳的速度", CVAR_FLAG, true, 0.0);
	g_hStartHopDistance = CreateConVar("ai_JockeyStartHopDistance", "800", "Jockey 距离生还者多少距离开始主动连跳", CVAR_FLAG, true, 0.0);
	g_hJockeyStumbleRadius = CreateConVar("ai_JockeyStumbleRadius", "50", "Jockey 骑到人后会对多少范围内的生还者产生硬直效果", CVAR_FLAG, true, 0.0);
	// 骗推设置
	g_hSpecialJumpAngle = CreateConVar("ai_JockeySpecialJumpAngle", "60", "当目标正在看着 Jockey 并与其处于这个角度之内，Jockey 会尝试骗推", CVAR_FLAG, true, 0.0, true, 180.0);
	g_hSpecialJumpChance = CreateConVar("ai_JockeySpecialJumpChance", "60", "Jockey 每轮接近同一目标时执行骗推的概率", CVAR_FLAG, true, 0.0, true, 100.0);
	g_hActionChance = CreateConVar("ai_jockeyNoActionChance", "20,20,60", "Jockey 执行以下行为的概率（冻结行动 [时间 0 - FREEZE_MAX_TIME 秒随机]，向后跳，高跳）逗号分割", CVAR_FLAG, true, 0.0, true, 100.0);
	g_hAllowInterControl = CreateConVar("ai_JockeyAllowInterControl", "0", "Jockey 优先找被这些特感控制的生还者，抢控或补控（不想要这个功能可以设置为 0）", CVAR_FLAG);
	g_hBackVision = CreateConVar("ai_JockeyBackVision", "50", "Jockey 在空中时将会以这个概率向当前视角反方向看", CVAR_FLAG, true, 0.0, true, 100.0);
	g_hShovedCooldown = CreateConVar("ai_JockeyShovedCooldown", "3.0", "Jockey 被推后多少秒内禁止再次扑跳（对齐对抗规则中被推 Jockey 的 jumpcap 封锁标准时长）", CVAR_FLAG, true, 0.0);
	g_hActionReflex = CreateConVar("ai_jockey_action_reflex", "1", "启用原生 Actions OnShoved/OnStuck 事件反射（被推拉距变向与受卡脱困，无 actions.ext 自动降级）", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hActionBait = CreateConVar("ai_jockey_action_bait", "1", "启用原生 Actions 子状态机 AnneJockeyBait 替代骗推 MOVETYPE_NONE 冻结（0 或无 actions.ext 回退原逻辑）", CVAR_FLAG, true, 0.0, true, 1.0);
	// HookEvent
	HookEvent("round_start", evt_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_spawn", evt_PlayerSpawn, EventHookMode_Pre);
	HookEvent("player_death", evt_PlayerDeath);
	HookEvent("player_shoved", evt_PlayerShoved);
	HookEvent("jockey_ride", evt_JockeyRide);
	// AddChangeHook
	g_hActionChance.AddChangeHook(GetActionPercent_Cvars);
	g_hAllowInterControl.AddChangeHook(GetInterControl_Cvars);
	// GetActionPercent
	getActionPercent();
	// BuildStringMap
	interControlMap = new StringMap();
	// GetInterControlInfected
	getInterControlInfected();
	InitJockeyActionsAndLoco();
}

public void OnAllPluginsLoaded()
{
	RefreshJockeyActionsAvailability();
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsFakeClient(i) && IsPlayerAlive(i))
		{
			if (GetEntityMoveType(i) == MOVETYPE_NONE)
				SetEntityMoveType(i, MOVETYPE_WALK);
			if (g_hJockeyBaitAction[i] != INVALID_ACTION)
				L4D2_CommandABot(i, 0, BOT_CMD_RESET);
		}
		ResetJockeyClientState(i);
	}
	ShutdownJockeyLoco();
	delete interControlMap;
}

public void OnMapEnd()
{
	for (int i = 1; i <= MaxClients; i++)
		ResetJockeyClientState(i);
	AIWatch_ResetAll();
}

public void OnClientDisconnect(int client)
{
	if (client >= 1 && client <= MaxClients)
	{
		ResetJockeyClientState(client);
		AIWatch_ResetAttacker(client);
	}
}

void evt_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	for (int i = 1; i <= MaxClients; i++)
		ResetJockeyClientState(i);
	AIWatch_ResetAll();
}

void ResetJockeyClientState(int client)
{
	if (client < 1 || client > MaxClients)
		return;
	g_bCanAttackPinned[client] = false;
	g_bCanBackVision[client] = false;
	g_fShovedTime[client] = 0.0;
	g_fPlayerShovedTime[client] = 0.0;
	g_fNoActionTime[client][0] = 0.0;
	g_fNoActionTime[client][1] = 0.0;
	for (int k = 0; k < sizeof(g_iState[]); k++)
		g_iState[client][k] = 0;
	g_hJockeyBaitAction[client] = INVALID_ACTION;
	g_bJockeyBaitWanted[client] = false;
	g_iJockeyBaitTarget[client] = 0;
	g_iJockeyBaitMode[client] = 0;
	g_iJockeyBaitSide[client] = 1;
	g_fJockeyBaitWantedAt[client] = 0.0;
	g_fJockeyBaitEnd[client] = 0.0;
	g_fJockeyBaitPunishUntil[client] = 0.0;
	g_bShoveReactArmed[client] = false;
	g_fShoveReactExpire[client] = 0.0;
	g_fShoveEvadeUntil[client] = 0.0;
	g_fStuckEvadeUntil[client] = 0.0;
	g_fStuckLastJump[client] = 0.0;
	g_iLastShovedTick[client] = -1;
	g_iLastStuckTick[client] = -1;
	g_vecShoveAwayDir[client][0] = 0.0;
	g_vecShoveAwayDir[client][1] = 0.0;
	g_vecShoveAwayDir[client][2] = 0.0;
	AIPathMovement_Reset(client);
	AIPathMovement_ResetHopChain(client);
}

void GetActionPercent_Cvars(ConVar convar, const char[] oldValue, const char[] newValue) { getActionPercent(); }
void GetInterControl_Cvars(ConVar convar, const char[] oldValue, const char[] newValue) { getInterControlInfected(); }

public Action OnPlayerRunCmd(int jockey, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (!IsAiJockey(jockey) || !IsPlayerAlive(jockey)) { return Plugin_Continue; }
	MoveType moveType = GetEntityMoveType(jockey);
	if (moveType == MOVETYPE_NONE)
		return Plugin_Continue;
	// 在梯子上，禁止跳与蹲
	if (moveType == MOVETYPE_LADDER)
	{
		g_bJockeyBaitWanted[jockey] = false;
		g_fJockeyBaitPunishUntil[jockey] = 0.0;
		g_fShoveEvadeUntil[jockey] = 0.0;
		g_fStuckEvadeUntil[jockey] = 0.0;
		AIPathMovement_Reset(jockey);
		buttons &= ~IN_JUMP;
		buttons &= ~IN_DUCK;
		return Plugin_Changed;
	}
	if (L4D_IsPlayerStaggering(jockey) || IsPinningSurvivor(jockey))
	{
		g_bJockeyBaitWanted[jockey] = false;
		g_fJockeyBaitPunishUntil[jockey] = 0.0;
		AIPathMovement_Reset(jockey);
		return Plugin_Continue;
	}
	float now = GetGameTime();
	// 推击硬直刚结束：把 OnShoved 预装的拉距/横向变向反制转为激活窗口
	if (g_bShoveReactArmed[jockey])
	{
		g_bShoveReactArmed[jockey] = false;
		if (now <= g_fShoveReactExpire[jockey] && IsJockeyActionReflexEnabled())
			g_fShoveEvadeUntil[jockey] = now + JOCKEY_SHOVE_EVADE_TIME;
	}
	// 被推抑制期内：不做任何扑跳增强，严格压制原生 AI 的 leap，同时允许拉距/横向变向反制走位
	if (IsShoveSuppressed(jockey))
	{
		g_bJockeyBaitWanted[jockey] = false;
		g_fJockeyBaitPunishUntil[jockey] = 0.0;
		AIPathMovement_Reset(jockey);
		bool changed = false;
		if (buttons & IN_ATTACK)
		{
			buttons &= ~IN_ATTACK;
			changed = true;
		}
		if (ApplyJockeyShoveEvadeCmd(jockey, now, buttons, vel, angles))
			changed = true;
		return changed ? Plugin_Changed : Plugin_Continue;
	}
	// 原生 AnneJockeyBait 子 Action 活跃/排队期间：交由 ILocomotion::Approach/FaceTowards 平滑诱骗，不叠加 bhop/TeleportEntity
	if (g_hJockeyBaitAction[jockey] != INVALID_ACTION)
	{
		AIPathMovement_Reset(jockey);
		int blocked = IN_ATTACK | IN_JUMP;
		if (buttons & blocked)
		{
			buttons &= ~blocked;
			return Plugin_Changed;
		}
		return Plugin_Continue;
	}
	if (g_bJockeyBaitWanted[jockey])
	{
		if (now - g_fJockeyBaitWantedAt[jockey] > JOCKEY_BAIT_WANTED_TIMEOUT || now >= g_fJockeyBaitEnd[jockey])
		{
			g_bJockeyBaitWanted[jockey] = false;
		}
		else
		{
			AIPathMovement_Reset(jockey);
			int blocked = IN_ATTACK | IN_JUMP;
			if (buttons & blocked)
			{
				buttons &= ~blocked;
				return Plugin_Changed;
			}
			return Plugin_Continue;
		}
	}
	// 原生 OnStuck 脱困转向（低速/受卡时必须在 fCurrentSpeed <= 130 之前执行）
	if (ApplyJockeyStuckEvadeCmd(jockey, now, buttons, vel, angles))
		return Plugin_Changed;
	// 急停后可低速反扑一次，仍需原目标可见且技能就绪。
	if (g_fJockeyBaitPunishUntil[jockey] > now && IsGrounded(jockey))
	{
		int punishTarget = GetClientOfUserId(g_iJockeyBaitTarget[jockey]);
		if (punishTarget > 0 && punishTarget == GetJockeyTarget(jockey) && CanJockeyPunish(jockey, punishTarget))
		{
			float pSelf[3], pTarget[3];
			GetClientAbsOrigin(jockey, pSelf);
			GetClientAbsOrigin(punishTarget, pTarget);
			if (GetVectorDistance(pSelf, pTarget) <= SPECIAL_JUMP_DIST + 20.0)
			{
				g_fJockeyBaitPunishUntil[jockey] = 0.0;
				buttons |= IN_ATTACK;
				SetState(jockey, 0, IN_ATTACK);
				return Plugin_Changed;
			}
		}
		g_fJockeyBaitPunishUntil[jockey] = 0.0;
	}
	if (!view_as<bool>(GetEntProp(jockey, Prop_Send, "m_hasVisibleThreats")))
	{
		return Plugin_Continue;
	}

	float fSpeed[3] = {0.0};
	GetEntPropVector(jockey, Prop_Data, "m_vecVelocity", fSpeed);
	float fCurrentSpeed = SquareRoot(fSpeed[0] * fSpeed[0] + fSpeed[1] * fSpeed[1]);
	if (fCurrentSpeed <= 130.0) { return Plugin_Continue; }

	int iTarget = GetJockeyTarget(jockey);
	if (!IsValidSurvivor(iTarget) || !IsPlayerAlive(iTarget)) { return Plugin_Continue; }

	// 当前 Jockey 有效，目标有效，进行其他操作
	float fJockeyPos[3] = {0.0}, fTargetPos[3] = {0.0};
	GetClientAbsOrigin(jockey, fJockeyPos);
	GetClientAbsOrigin(iTarget, fTargetPos);
	float fDistance = GetVectorDistance(fJockeyPos, fTargetPos);
	if (fDistance > SPECIAL_JUMP_DIST + 45.0)
		g_iJockeyBaitTarget[jockey] = 0;
	// 距离不在连跳处理区间时不进行操作
	if (fDistance > g_hStartHopDistance.FloatValue || fDistance < 40.0) { return Plugin_Continue; }

	float fAimPos[3];
	float refSpeed = fCurrentSpeed > JOCKEY_MIN_JUMP_SPEED ? fCurrentSpeed : JOCKEY_MIN_JUMP_SPEED;
	GetJockeyPredictedTargetPos(iTarget, fJockeyPos, fTargetPos, refSpeed, fAimPos);
	bool coopActive = IsJockeyCoopWindowActive(iTarget, fTargetPos);

	if (IsGrounded(jockey))
	{
		AIPathMovement_Reset(jockey);
		if (g_bCanBackVision[jockey]) { g_bCanBackVision[jockey] = false; }
		// Jockey 距离目标的距离小于 SPECIAL_JUMP_DIST
		if (fDistance <= SPECIAL_JUMP_DIST)
		{
			// 如果目标没有正在看着 Jockey，或队友刚发起协同攻击牵制生还者，则直接骑乘
			if (!IsTargetWatchingAttacker(jockey, iTarget, g_hSpecialJumpAngle.IntValue) || coopActive)
			{
				#if DEBUG_ALL
					PrintToServer("[Ai-Jockey] Target not watching or coop signal active, attacking directly");
				#endif
				buttons |= IN_ATTACK;
				SetState(jockey, 0, IN_ATTACK);
				return Plugin_Changed;
			}
			// 推击结算后仍未推中任何特感，才允许加速反扑。
			if (IsMissedShove(jockey, iTarget, now) && CanJockeyPunish(jockey, iTarget))
			{
				#if DEBUG_ALL
					PrintToConsoleAll("[Ai-Jockey]：目标：%N 正在推的 cd 内，直接进行攻击", iTarget);
				#endif
				buttons |= IN_ATTACK;
				float subtractVec[3] = {0.0}, eyeAngleVec[3] = {0.0};
				SubtractVectors(fAimPos, fJockeyPos, subtractVec);
				GetVectorAngles(subtractVec, eyeAngleVec);
				if (AIPathMovement_NormalizeHorizontal(subtractVec))
				{
					float punishSpeed = GetJockeyMinActionSpeed(fCurrentSpeed);
					ScaleVector(subtractVec, punishSpeed);
					subtractVec[2] = fSpeed[2];
					TeleportEntity(jockey, NULL_VECTOR, eyeAngleVec, subtractVec);
				}
				else
				{
					TeleportEntity(jockey, NULL_VECTOR, eyeAngleVec, NULL_VECTOR);
				}
				SetState(jockey, 0, IN_ATTACK);
				return Plugin_Changed;
			}
			// 同一轮贴近只抽一次，落空、低速和短暂丢失视野都不重抽。
			if (fDistance >= BACK_JUMP_DIST && (GetState(jockey, 0) & IN_JUMP)
				&& g_iJockeyBaitTarget[jockey] != GetClientUserId(iTarget))
			{
				g_iJockeyBaitTarget[jockey] = GetClientUserId(iTarget);
				if (getRandomIntInRange(1, 100) > g_hSpecialJumpChance.IntValue)
					return Plugin_Continue;

				int actionPercent = getRandomIntInRange(1, 100);
				// 概率骗推：actions.ext 可用且 ai_jockey_action_bait=1 时升级为原生 AnneJockeyBait 子 Action，
				// 否则保留已修复的 MOVETYPE_NONE -> MOVETYPE_WALK 回退路径
				if (actionPercent <= g_iActionArray[ACTION_FROZEN]
					&& g_fNoActionTime[jockey][0] == 0.0)
				{
					if (IsJockeyActionBaitReady())
					{
						float baitDur = getRandomFloatInRange(BAIT_MIN_TIME, FREEZE_MAX_TIME);
						g_bJockeyBaitWanted[jockey] = true;
						g_fJockeyBaitWantedAt[jockey] = now;
						g_fJockeyBaitEnd[jockey] = now + baitDur;
						g_iJockeyBaitMode[jockey] = getRandomIntInRange(0, 2);
						g_iJockeyBaitSide[jockey] = getRandomIntInRange(0, 1) ? 1 : -1;
						g_fJockeyBaitPunishUntil[jockey] = 0.0;
						buttons &= ~(IN_ATTACK | IN_JUMP);
						#if DEBUG_ALL
							PrintToServer("[Ai-Jockey] Start AnneJockeyBait(mode=%d) %.2fs", g_iJockeyBaitMode[jockey], baitDur);
						#endif
					}
					else
					{
						g_fNoActionTime[jockey][0] = now;
						g_fNoActionTime[jockey][1] = getRandomFloatInRange(0.0, FREEZE_MAX_TIME);
						SetEntityMoveType(jockey, MOVETYPE_NONE);
						CreateTimer(g_fNoActionTime[jockey][1], setMoveTypeToCustomHandler, GetClientUserId(jockey), TIMER_FLAG_NO_MAPCHANGE);
						#if DEBUG_ALL
							PrintToConsoleAll("[Ai-Jockey]：目前概率：%d，冻结 Jockey：%.2f 秒，时间戳：%.2f", actionPercent, g_fNoActionTime[jockey][1], GetGameTime());
						#endif
					}
				}
				else if (actionPercent > g_iActionArray[ACTION_FROZEN]
					&& actionPercent <= g_iActionArray[ACTION_JUMP_BACK]
					&& (fDistance > 0.0 && fDistance <= SPECIAL_JUMP_DIST))
				{
					// 距离大于 BACK_JUMP_DIST 且小于 250，Jockey 向后跳：2D 水平归一化、保证 >= 跑速 275 且不覆写 Z 轴
					float subtractVec[3] = {0.0}, subAngel[3] = {0.0};
					SubtractVectors(fJockeyPos, fTargetPos, subtractVec);
					if (AIPathMovement_NormalizeHorizontal(subtractVec))
					{
						GetVectorAngles(subtractVec, subAngel);
						subAngel[0] = 0.0;
						subAngel[2] = 0.0;
						float backSpeed = GetJockeyMinActionSpeed(fCurrentSpeed);
						ScaleVector(subtractVec, backSpeed);
						subtractVec[2] = fSpeed[2];
						buttons |= IN_JUMP;
						TeleportEntity(jockey, NULL_VECTOR, subAngel, subtractVec);
						SetState(jockey, 0, IN_ATTACK);
					}
					#if DEBUG_ALL
						PrintToConsoleAll("[Ai-Jockey]：目前概率：%d，Jockey 向后跳", actionPercent);
					#endif
				}
				else if (actionPercent > g_iActionArray[ACTION_JUMP_BACK]
					&& actionPercent <= g_iActionArray[ACTION_JUMP_HIGH])
				{
					// 高跳：视角抬高起扑，水平速度按 2D 归一化且不低于跑速 275，不覆写 Z 轴
					float highDir[3] = {0.0}, highVel[3] = {0.0};
					SubtractVectors(fAimPos, fJockeyPos, highDir);
					if (AIPathMovement_NormalizeHorizontal(highDir))
					{
						GetVectorAngles(highDir, angles);
					}
					angles[0] = getRandomFloatInRange(20.0, 35.0) * -1.0;
					angles[2] = 0.0;
					float highSpeed = CapJockeyBhopBaseSpeed(fCurrentSpeed);
					if (highSpeed < JOCKEY_MIN_JUMP_SPEED)
						highSpeed = JOCKEY_MIN_JUMP_SPEED;
					if (AIPathMovement_NormalizeHorizontal(highDir))
					{
						highVel[0] = highDir[0] * highSpeed;
						highVel[1] = highDir[1] * highSpeed;
						highVel[2] = fSpeed[2];
						TeleportEntity(jockey, NULL_VECTOR, angles, highVel);
					}
					else
					{
						TeleportEntity(jockey, NULL_VECTOR, angles, NULL_VECTOR);
					}
					buttons |= IN_ATTACK;
					SetState(jockey, 0, IN_ATTACK);
					#if DEBUG_ALL
						PrintToConsoleAll("[Ai-Jockey]：目前概率：%d，Jockey 高跳，角度：%.2f", actionPercent, angles[0]);
					#endif
				}
				return Plugin_Changed;
			}
		}
		else
		{
			float eyeAngles[3] = {0.0}, eyeAngleVec[3] = {0.0};
			SubtractVectors(fAimPos, fJockeyPos, eyeAngleVec);
			GetVectorAngles(eyeAngleVec, eyeAngles);
			// Jockey 和生还者距离超过 SPECIAL_JUMP_DIST，正常连跳靠近预测目标
			if (!coopActive && IsTargetWatchingAttacker(jockey, iTarget, g_hSpecialJumpAngle.IntValue))
			{
				// 50% 概率向左向右跳
				if (getRandomIntInRange(0, 1)) { eyeAngles[1] += getRandomIntInRange(10, 30); }
				else { eyeAngles[1] -= getRandomIntInRange(10, 30); }
				eyeAngles[0] = 0.0;
				eyeAngles[2] = 0.0;
				GetAngleVectors(eyeAngles, eyeAngleVec, NULL_VECTOR, NULL_VECTOR);
				if (AIPathMovement_NormalizeHorizontal(eyeAngleVec))
				{
					float tempspeed = CapJockeyBhopBaseSpeed(fCurrentSpeed);
					float hopSpeed = tempspeed + g_hBhopSpeed.FloatValue;
					if (hopSpeed < JOCKEY_MIN_JUMP_SPEED)
						hopSpeed = JOCKEY_MIN_JUMP_SPEED;
					ScaleVector(eyeAngleVec, hopSpeed);
					eyeAngleVec[2] = fSpeed[2];
					buttons |= IN_JUMP;
					if (jockeyDoBhop(jockey, buttons, eyeAngles, eyeAngleVec))
					{
						SetState(jockey, 0, IN_JUMP);
						AIPathMovement_BeginPathHop(jockey, fAimPos, hopSpeed, MAX_BHOP_BASE_SPEED + g_hBhopSpeed.FloatValue);
						#if DEBUG_ALL
							PrintToConsoleAll("[Ai-Jockey]：目标正在看着 Jockey，随机角度：%.2f %.2f %.2f", eyeAngles[0], eyeAngles[1], eyeAngles[2]);
						#endif
					}
				}
				return Plugin_Changed;
			}
			else if (!g_bCanAttackPinned[jockey])
			{
				if (AIPathMovement_NormalizeHorizontal(eyeAngleVec))
				{
					float tempspeed = CapJockeyBhopBaseSpeed(fCurrentSpeed);
					float hopSpeed = tempspeed + g_hBhopSpeed.FloatValue;
					if (hopSpeed < JOCKEY_MIN_JUMP_SPEED)
						hopSpeed = JOCKEY_MIN_JUMP_SPEED;
					ScaleVector(eyeAngleVec, hopSpeed);
					eyeAngleVec[2] = fSpeed[2];
					buttons |= IN_JUMP;
					if (jockeyDoBhop(jockey, buttons, eyeAngles, eyeAngleVec))
					{
						SetState(jockey, 0, IN_JUMP);
						AIPathMovement_BeginPathHop(jockey, fAimPos, hopSpeed, MAX_BHOP_BASE_SPEED + g_hBhopSpeed.FloatValue);
					}
				}
				#if DEBUG_ALL
					PrintToConsoleAll("[Ai-Jockey]：目标没有看着 Jockey，对着目标开始普通连跳");
				#endif
				return Plugin_Changed;
			}
		}
	}
	else
	{
		buttons &= ~IN_JUMP;
		buttons &= ~IN_ATTACK;
		if (GetState(jockey, 0) & IN_ATTACK && g_hBackVision.IntValue > 0 && getRandomIntInRange(1, 100) <= g_hBackVision.IntValue)
		{
			#if DEBUG_ALL
				PrintToConsoleAll("[Ai-Jockey]：获取到的概率在 g_hBackVision 之内，jockey 在空中允许向后看");
			#endif
			g_bCanBackVision[jockey] = true;
			SetState(jockey, 0, IN_JUMP);
		}
		else if (GetState(jockey, 0) & IN_ATTACK) { SetState(jockey, 0, IN_JUMP); }

		// 恢复平滑空中修正：仅对插件发起的接近连跳做受控水平转向（不篡改扑跳弧线、不覆写 Z 轴）
		if (AIPathMovement_IsPathHopActive(jockey) && !IsJockeyLeaping(jockey) && !g_bCanBackVision[jockey])
		{
			float airDir[3], correctedVel[3];
			MakeVectorFromPoints(fJockeyPos, fAimPos, airDir);
			airDir[2] = 0.0;
			float dist2D = AIPathMovement_GetDistance2D(fJockeyPos, fAimPos);
			if (AIPathMovement_ComputeAirCorrectionToward(
				jockey, fSpeed, airDir, dist2D, 32.0, 12.0, 75.0, 0.25, 0.25, 0.12, correctedVel))
			{
				TeleportEntity(jockey, NULL_VECTOR, NULL_VECTOR, correctedVel);
			}
		}

		// 距离 <= 2 * SPECIAL_JUMP_DIST 时，概率跳的时候向后看
		if (fDistance <= SPECIAL_JUMP_DIST * 2.0 && g_bCanBackVision[jockey])
		{
			float subtractVec[3] = {0.0}, eyeAngleVec[3] = {0.0};
			SubtractVectors(fTargetPos, fJockeyPos, subtractVec);
			NegateVector(subtractVec);
			NormalizeVector(subtractVec, subtractVec);
			GetVectorAngles(subtractVec, eyeAngleVec);
			TeleportEntity(jockey, NULL_VECTOR, eyeAngleVec, NULL_VECTOR);
		}
	}
	return Plugin_Continue;
}

public Action L4D2_OnChooseVictim(int specialInfected, int &curTarget)
{
	if (!g_bAllowInterControl) { return Plugin_Continue; }
	if (!IsAiJockey(specialInfected) || !IsPlayerAlive(specialInfected)) { return Plugin_Continue; }
	char interControlName[32] = {'\0'};
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && IsClientPinned(i))
		{
			IntToString(GetClientPinnedInfectedType(i), interControlName, sizeof(interControlName));
			if (!interControlMap.ContainsKey(interControlName)) { continue; }
			// 该生还者已达到控制类锁定上限时跳过，找下一个可抢控目标
			if (SITL_TargetCapBlocks(specialInfected, i)) { continue; }
			curTarget = i;
			g_bCanAttackPinned[specialInfected] = true;
			SITL_CommitVictim(specialInfected, i);
			return Plugin_Changed;
		}
	}
	g_bCanAttackPinned[specialInfected] = false;
	return Plugin_Continue;
}

public void L4D_OnSwingStart(int client, int weapon)
{
	if (!IsValidSurvivor(client) || !IsPlayerAlive(client)) { return; }
	g_fPlayerShovedTime[client] = GetGameTime();
}

// ***************
//		Stuff
// ***************
public Action setMoveTypeToCustomHandler(Handle timer, int userId)
{
	int client = GetClientOfUserId(userId);
	if (!IsAiJockey(client) || !IsPlayerAlive(client)) { return Plugin_Continue; }
	if (GetEntityMoveType(client) == MOVETYPE_NONE)
	{
		SetEntityMoveType(client, MOVETYPE_WALK);
	}
	g_fNoActionTime[client][0] = g_fNoActionTime[client][1] = 0.0;
	#if (DEBUG_ALL)
	{
		PrintToConsoleAll("[Ai-Jockey]：解冻 Jockey，时间戳：%.2f", GetGameTime());
	}
	#endif
	return Plugin_Continue;
}

// 延迟求值：先查 l4d_target_override 账本，仅在账本无效时才回退扫最近可动生还者
int GetJockeyTarget(int jockey)
{
	if (g_bCanAttackPinned[jockey])
		return GetClientAimTarget(jockey, true);

	if (GetFeatureStatus(FeatureType_Native, "AnneTarget_GetVictim") == FeatureStatus_Available)
	{
		int victim = AnneTarget_GetVictim(jockey);
		if (victim != jockey && IsValidSurvivor(victim) && IsPlayerAlive(victim))
			return victim;
	}
	return GetClosestMobileSurvivorFast(jockey);
}

int GetClosestMobileSurvivorFast(int client)
{
	float selfPos[3], targetPos[3];
	GetClientAbsOrigin(client, selfPos);
	int best = -1;
	float bestDistSq = 1.0e18;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i) || IsClientIncapped(i) || IsClientPinned(i))
			continue;
		GetClientAbsOrigin(i, targetPos);
		float distSq = GetVectorDistance(selfPos, targetPos, true);
		if (distSq < bestDistSq)
		{
			bestDistSq = distSq;
			best = i;
		}
	}
	return best;
}

public Action evt_PlayerShoved(Event event, const char[] name, bool dontBroadcast)
{
	int iShovedPlayer = GetClientOfUserId(event.GetInt("userid"));
	int iAttacker = GetClientOfUserId(event.GetInt("attacker"));
	if (IsValidSurvivor(iAttacker) && IsValidInfected(iShovedPlayer))
		g_fPlayerShovedTime[iAttacker] = 0.0;
	if (IsAiJockey(iShovedPlayer))
	{
		RecordJockeyShoved(iShovedPlayer, iAttacker);
	}
	return Plugin_Continue;
}

public Action evt_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client >= 1 && client <= MaxClients)
		ResetJockeyClientState(client);
	return Plugin_Continue;
}

public Action evt_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int iSpawnPlayer = GetClientOfUserId(event.GetInt("userid"));
	if (!IsAiJockey(iSpawnPlayer)) { return Plugin_Continue; }
	ResetJockeyClientState(iSpawnPlayer);
	AIWatch_ResetAttacker(iSpawnPlayer);
	SetState(iSpawnPlayer, 0, IN_JUMP);
	return Plugin_Continue;
}

public void evt_JockeyRide(Event event, const char[] name, bool dontBroadcast)
{
	int attacker = GetClientOfUserId(event.GetInt("userid"));
	int victim = GetClientOfUserId(event.GetInt("victim"));
	if (attacker > 0 && IsAiJockey(attacker))
	{
		if (GetEntityMoveType(attacker) == MOVETYPE_NONE)
		{
			SetEntityMoveType(attacker, MOVETYPE_WALK);
		}
		g_fNoActionTime[attacker][0] = g_fNoActionTime[attacker][1] = 0.0;
		g_bCanBackVision[attacker] = false;
		g_fShovedTime[attacker] = 0.0;
		g_bJockeyBaitWanted[attacker] = false;
		g_iJockeyBaitTarget[attacker] = 0;
		g_fJockeyBaitPunishUntil[attacker] = 0.0;
		g_bShoveReactArmed[attacker] = false;
		g_fShoveEvadeUntil[attacker] = 0.0;
		g_fStuckEvadeUntil[attacker] = 0.0;
		AIPathMovement_Reset(attacker);
	}
	if (IsCoop() && attacker > 0 && victim > 0)
	{
		StumbleByStanders(victim, attacker);
	}
}

bool IsCoop()
{
	if (LibraryExists("versus_coop_mode"))
		return true;
	static char sGameMode[16];
	sGameMode[0] = 0;
	FindConVar("mp_gamemode").GetString(sGameMode, sizeof(sGameMode));
	return strcmp(sGameMode, "versus", false) != 0 && strcmp(sGameMode, "scavenge", false) != 0;
}

void StumbleByStanders(int pinnedSurvivor, int pinner) 
{
	static float pinnedSurvivorPos[3], pos[3], dir[3];
	GetClientAbsOrigin(pinnedSurvivor, pinnedSurvivorPos);
	for(int i = 1; i <= MaxClients; i++) 
	{
		if(IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == 2)
		{
			if(i != pinnedSurvivor && i != pinner && !IsClientPinned(i)) 
			{
				GetClientAbsOrigin(i, pos);
				SubtractVectors(pos, pinnedSurvivorPos, dir);
				if(GetVectorLength(dir) <= g_hJockeyStumbleRadius.FloatValue)
				{
					// vecSource is a world position: stagger pushes bystanders away from the ridden survivor
					L4D_StaggerPlayer(i, pinnedSurvivor, pinnedSurvivorPos);
				}
			}
		} 
	}
}

// ***** 方法 *****
bool IsAiJockey(int client)
{
	return client > 0 && client <= MaxClients
		&& IsClientInGame(client)
		&& GetClientTeam(client) == TEAM_INFECTED
		&& IsFakeClient(client)
		&& GetInfectedClass(client) == ZC_JOCKEY;
}

// 优先使用共享黑板防抖视线判定，黑板未加载时回退到本地 ai_watch_debounce.inc
bool IsTargetWatchingAttacker(int attacker, int target, int offset)
{
	if (GetClientTeam(attacker) != TEAM_INFECTED || !IsPlayerAlive(attacker))
		return false;
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
		return false;
	if (IsClientPinned(target))
		return false;

	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_IsSurvivorWatchingClient") == FeatureStatus_Available)
	{
		return AnneAI_IsSurvivorWatchingClient(target, attacker, float(offset), JOCKEY_WATCH_DEBOUNCE);
	}

	bool candidate = AIWatch_SmoothedAngle(attacker, target) <= AIWatch_LimitDeg(attacker, target, float(offset));
	return AIWatch_Latch(attacker, target, candidate);
}

float GetJockeyMinActionSpeed(float currentSpeed)
{
	float speed = g_hBhopSpeed.FloatValue * 2.5;
	float baseSpeed = CapJockeyBhopBaseSpeed(currentSpeed);
	if (speed < baseSpeed)
		speed = baseSpeed;
	if (speed < JOCKEY_MIN_JUMP_SPEED)
		speed = JOCKEY_MIN_JUMP_SPEED;
	return speed;
}

bool IsMissedShove(int jockey, int target, float now)
{
	float elapsed = now - g_fPlayerShovedTime[target];
	return g_fPlayerShovedTime[target] > 0.0 && elapsed > SHOVE_REACTION_TIME && elapsed < SHOVE_INTERVAL
		&& (g_fShovedTime[jockey] <= 0.0 || now - g_fShovedTime[jockey] >= SHOVE_INTERVAL);
}

bool CanJockeyPunish(int jockey, int target)
{
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target) || IsClientIncapped(target)
		|| IsClientHanging(target) || IsClientPinned(target))
		return false;

	int ability = GetEntPropEnt(jockey, Prop_Send, "m_customAbility");
	if (ability <= MaxClients || !IsValidEntity(ability) || IsJockeyLeaping(jockey)
		|| GetGameTime() < GetEntPropFloat(ability, Prop_Send, "m_nextActivationTimer", 1))
		return false;

	float eye[3];
	GetClientEyePosition(target, eye);
	return L4D2_IsVisibleToPlayer(jockey, TEAM_INFECTED, 0, 0, eye);
}

bool IsJockeyLeaping(int jockey)
{
	int ability = GetEntPropEnt(jockey, Prop_Send, "m_customAbility");
	if (ability <= MaxClients || !IsValidEntity(ability))
		return false;
	if (HasEntProp(ability, Prop_Send, "m_isLeaping") && GetEntProp(ability, Prop_Send, "m_isLeaping") != 0)
		return true;
	return false;
}

void GetJockeyPredictedTargetPos(int target, const float jockeyPos[3], const float rawTargetPos[3], float refSpeed, float outPos[3])
{
	outPos = rawTargetPos;
	if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		|| GetFeatureStatus(FeatureType_Native, "AnneAI_PredictTargetPos") != FeatureStatus_Available)
	{
		return;
	}

	float dist = AIPathMovement_GetDistance2D(jockeyPos, rawTargetPos);
	float leadSec = (refSpeed > 1.0) ? (dist / refSpeed) : 0.0;
	if (leadSec > JOCKEY_LEAD_MAX_TIME)
		leadSec = JOCKEY_LEAD_MAX_TIME;
	if (leadSec < 0.05)
		return;

	float pred[3];
	if (AnneAI_PredictTargetPos(target, leadSec, pred))
	{
		outPos[0] = pred[0];
		outPos[1] = pred[1];
		outPos[2] = rawTargetPos[2];
	}
}

bool IsJockeyCoopWindowActive(int target, const float targetPos[3])
{
	if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		|| GetFeatureStatus(FeatureType_Native, "AnneAI_GetRecentTeamAttack") != FeatureStatus_Available)
	{
		return false;
	}

	float ageSec, attackPos[3];
	int victim;
	if (!AnneAI_GetRecentTeamAttack(ageSec, attackPos, victim))
		return false;
	if (ageSec < 0.0 || ageSec > JOCKEY_COOP_WINDOW)
		return false;
	if (victim == target)
		return true;
	return GetVectorDistance(targetPos, attackPos) <= JOCKEY_COOP_RADIUS;
}

void SetState(int client, int no, int value)
{
	g_iState[client][no] = value;
}

int GetState(int client, int no)
{
	return g_iState[client][no];
}

float CapJockeyBhopBaseSpeed(float speed)
{
	return speed > MAX_BHOP_BASE_SPEED ? MAX_BHOP_BASE_SPEED : speed;
}

// 被推抑制期：被推后 ai_JockeyShovedCooldown 秒内不允许再次扑跳（对齐对抗规则的 jumpcap 封锁时长）
bool IsShoveSuppressed(int client)
{
	return g_fShovedTime[client] > 0.0
		&& GetGameTime() - g_fShovedTime[client] < g_hShovedCooldown.FloatValue;
}

bool jockeyDoBhop(int client, int &buttons, float ang[3], float vec[3])
{
	if (IsShoveSuppressed(client))
	{
		buttons &= ~IN_JUMP;
		return false;
	}
	if (buttons & IN_FORWARD || buttons & IN_MOVELEFT || buttons & IN_MOVERIGHT)
	{
		TeleportEntity(client, NULL_VECTOR, ang, vec);
		return true;
	}
	return false;
}

int getRandomIntInRange(int min, int max)
{
	return (GetURandomInt() % (max - min + 1)) + min;
}
float getRandomFloatInRange(float min, float max)
{
	return GetURandomFloat() * (max - min) + min;
}
void getActionPercent()
{
	int total = 0;
	char cvarString[64] = {'\0'}, actionArray[ACTION_COUNT][16];
	g_hActionChance.GetString(cvarString, sizeof(cvarString));
	int count = ExplodeString(cvarString, ",", actionArray, sizeof(actionArray), sizeof(actionArray[]));
	for (int i = 0; i < ACTION_COUNT; i++)
	{
		int val = 0;
		if (i < count)
		{
			TrimString(actionArray[i]);
			val = StringToInt(actionArray[i]);
			if (val < 0)
				val = 0;
		}
		total += val;
		g_iActionArray[i] = total;
	}
}
void getInterControlInfected()
{
	if (interControlMap != null) { interControlMap.Clear(); }
	g_bAllowInterControl = false;
	char cvarString[64] = {'\0'}, interControlArray[ZC_CHARGER][8];
	g_hAllowInterControl.GetString(cvarString, sizeof(cvarString));
	TrimString(cvarString);
	if (cvarString[0] == '\0' || strcmp(cvarString, "0") == 0)
	{
		for (int i = 1; i <= MaxClients; i++)
			g_bCanAttackPinned[i] = false;
		return;
	}
	int count = ExplodeString(cvarString, ",", interControlArray, sizeof(interControlArray), sizeof(interControlArray[]));
	for (int i = 0; i < count; i++)
	{
		TrimString(interControlArray[i]);
		if (interControlArray[i][0] != '\0' && strcmp(interControlArray[i], "0") != 0)
		{
			interControlMap.SetString(interControlArray[i], "");
			g_bAllowInterControl = true;
		}
	}
	if (!g_bAllowInterControl)
	{
		for (int i = 1; i <= MaxClients; i++)
			g_bCanAttackPinned[i] = false;
	}
}

// =========================================================================
// Actions.ext 原生反射 (OnShoved / OnStuck) 与 AnneJockeyBait 子状态机
// =========================================================================

void RefreshJockeyActionsAvailability()
{
	g_bActionsExtReady =
		GetFeatureStatus(FeatureType_Native, "ActionsManager.Create") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "BehaviorAction.SuspendFor") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "__action_setlistener") == FeatureStatus_Available;
}

void InitJockeyActionsAndLoco()
{
	RefreshJockeyActionsAvailability();
	ShutdownJockeyLoco();

	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "gamedata/%s.txt", LOCO_GAMEDATA);
	if (!FileExists(path))
		return;

	GameData gd = new GameData(LOCO_GAMEDATA);
	if (gd == null)
		return;

	StartPrepSDKCall(SDKCall_Raw);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "CBaseEntity::MyNextBotPointer"))
	{
		PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
		g_hSdkMyNextBotPointer = EndPrepSDKCall();
	}

	StartPrepSDKCall(SDKCall_Raw);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "INextBot::GetLocomotionInterface"))
	{
		PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
		g_hSdkGetLocomotion = EndPrepSDKCall();
	}

	StartPrepSDKCall(SDKCall_Raw);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "ILocomotion::Approach"))
	{
		PrepSDKCall_AddParameter(SDKType_Vector, SDKPass_ByRef);
		PrepSDKCall_AddParameter(SDKType_Float, SDKPass_Plain);
		g_hSdkLocoApproach = EndPrepSDKCall();
	}

	StartPrepSDKCall(SDKCall_Raw);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "ILocomotion::FaceTowards"))
	{
		PrepSDKCall_AddParameter(SDKType_Vector, SDKPass_ByRef);
		g_hSdkLocoFaceTowards = EndPrepSDKCall();
	}

	delete gd;
	g_bLocoReady = (g_hSdkMyNextBotPointer != null && g_hSdkGetLocomotion != null
		&& g_hSdkLocoApproach != null && g_hSdkLocoFaceTowards != null);
	if (!g_bLocoReady)
		ShutdownJockeyLoco();
}

void ShutdownJockeyLoco()
{
	g_bLocoReady = false;
	delete g_hSdkMyNextBotPointer;
	g_hSdkMyNextBotPointer = null;
	delete g_hSdkGetLocomotion;
	g_hSdkGetLocomotion = null;
	delete g_hSdkLocoApproach;
	g_hSdkLocoApproach = null;
	delete g_hSdkLocoFaceTowards;
	g_hSdkLocoFaceTowards = null;
}

bool IsJockeyActionReflexEnabled()
{
	return g_hActionReflex != null && g_hActionReflex.BoolValue;
}

bool IsJockeyActionBaitReady()
{
	return g_bActionsExtReady && g_bLocoReady && g_hActionBait != null && g_hActionBait.BoolValue;
}

Address GetJockeyLocomotion(int client)
{
	if (!g_bLocoReady || client < 1 || client > MaxClients || !IsClientInGame(client))
		return Address_Null;
	Address ent = GetEntityAddress(client);
	if (ent == Address_Null)
		return Address_Null;
	Address nb = view_as<Address>(SDKCall(g_hSdkMyNextBotPointer, ent));
	if (nb == Address_Null)
		return Address_Null;
	return view_as<Address>(SDKCall(g_hSdkGetLocomotion, nb));
}

void JockeyLocoApproach(Address loco, const float goal[3], float weight = 1.0)
{
	if (loco == Address_Null || g_hSdkLocoApproach == null)
		return;
	float pos[3];
	pos = goal;
	SDKCall(g_hSdkLocoApproach, loco, pos, weight);
}

void JockeyLocoFaceTowards(Address loco, const float target[3])
{
	if (loco == Address_Null || g_hSdkLocoFaceTowards == null)
		return;
	float pos[3];
	pos = target;
	SDKCall(g_hSdkLocoFaceTowards, loco, pos);
}

void RecordJockeyShoved(int jockey, int shover)
{
	int tick = GetGameTickCount();
	if (g_iLastShovedTick[jockey] == tick)
		return;
	g_iLastShovedTick[jockey] = tick;

	float now = GetGameTime();
	g_fShovedTime[jockey] = now;
	g_bJockeyBaitWanted[jockey] = false;
	g_fJockeyBaitPunishUntil[jockey] = 0.0;
	AIPathMovement_Reset(jockey);

	if (!IsJockeyActionReflexEnabled())
		return;

	float away[3] = { 0.0, 0.0, 0.0 };
	if (shover >= 1 && shover <= MaxClients && IsClientInGame(shover))
	{
		float selfPos[3], shoverPos[3];
		GetClientAbsOrigin(jockey, selfPos);
		GetClientAbsOrigin(shover, shoverPos);
		SubtractVectors(selfPos, shoverPos, away);
	}
	else
	{
		float eyeAng[3];
		GetClientEyeAngles(jockey, eyeAng);
		eyeAng[0] = 0.0;
		eyeAng[1] += 180.0;
		eyeAng[2] = 0.0;
		GetAngleVectors(eyeAng, away, NULL_VECTOR, NULL_VECTOR);
	}
	if (AIPathMovement_NormalizeHorizontal(away))
	{
		g_vecShoveAwayDir[jockey] = away;
		g_iShoveEvadeSide[jockey] = getRandomIntInRange(0, 1) ? 1 : -1;
		g_bShoveReactArmed[jockey] = true;
		g_fShoveReactExpire[jockey] = now + JOCKEY_SHOVE_REACT_ARM_TTL;
	}
}

void RecordJockeyStuck(int jockey)
{
	int tick = GetGameTickCount();
	if (g_iLastStuckTick[jockey] == tick)
		return;
	g_iLastStuckTick[jockey] = tick;

	AIPathMovement_Reset(jockey);
	g_bJockeyBaitWanted[jockey] = false;
	if (!IsJockeyActionReflexEnabled())
		return;

	g_iStuckSide[jockey] = (g_iStuckSide[jockey] >= 0) ? -1 : 1;
	g_fStuckEvadeUntil[jockey] = GetGameTime() + JOCKEY_STUCK_EVADE_TIME;
}

void ApplyJockeyWorldSteerCmd(const float worldDir[3], const float angles[3], int &buttons, float vel[3])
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

bool ApplyJockeyShoveEvadeCmd(int jockey, float now, int &buttons, float vel[3], const float angles[3])
{
	if (!IsJockeyActionReflexEnabled() || now >= g_fShoveEvadeUntil[jockey] || !IsGrounded(jockey))
		return false;

	float away[3];
	away = g_vecShoveAwayDir[jockey];
	if (!AIPathMovement_NormalizeHorizontal(away))
		return false;

	float sideSign = float(g_iShoveEvadeSide[jockey]);
	float moveDir[3];
	moveDir[0] = away[0] * 0.65 + (-away[1] * sideSign) * 0.76;
	moveDir[1] = away[1] * 0.65 + (away[0] * sideSign) * 0.76;
	moveDir[2] = 0.0;
	if (!AIPathMovement_NormalizeHorizontal(moveDir))
		return false;

	ApplyJockeyWorldSteerCmd(moveDir, angles, buttons, vel);
	buttons &= ~IN_JUMP;
	return true;
}

bool ApplyJockeyStuckEvadeCmd(int jockey, float now, int &buttons, float vel[3], const float angles[3])
{
	if (!IsJockeyActionReflexEnabled() || now >= g_fStuckEvadeUntil[jockey] || !IsGrounded(jockey))
		return false;

	float flatAng[3], fwd[3], right[3], moveDir[3];
	flatAng[0] = 0.0;
	flatAng[1] = angles[1];
	flatAng[2] = 0.0;
	GetAngleVectors(flatAng, fwd, right, NULL_VECTOR);

	float sideSign = float(g_iStuckSide[jockey]);
	moveDir[0] = right[0] * sideSign * 0.85 - fwd[0] * 0.35;
	moveDir[1] = right[1] * sideSign * 0.85 - fwd[1] * 0.35;
	moveDir[2] = 0.0;
	if (!AIPathMovement_NormalizeHorizontal(moveDir))
		return false;

	ApplyJockeyWorldSteerCmd(moveDir, angles, buttons, vel);
	float curVel[3];
	GetEntPropVector(jockey, Prop_Data, "m_vecVelocity", curVel);
	if (SquareRoot(curVel[0] * curVel[0] + curVel[1] * curVel[1]) < 40.0
		&& now - g_fStuckLastJump[jockey] >= 0.35)
	{
		g_fStuckLastJump[jockey] = now;
		buttons |= IN_JUMP;
	}
	return true;
}

public void OnActionCreated(BehaviorAction action, int actor, const char[] name)
{
	if (!g_bActionsExtReady || action == INVALID_ACTION || !IsAiJockey(actor))
		return;

	if (strcmp(name, "JockeyAttack", false) == 0)
	{
		action.Update = OnJockeyAttackUpdate;
		action.OnShoved = OnJockeyNativeShoved;
		action.OnStuck = OnJockeyNativeStuck;
	}
	else if (strcmp(name, "JockeyBehavior", false) == 0 || strcmp(name, "JockeyAssault", false) == 0)
	{
		action.OnShoved = OnJockeyNativeShoved;
		action.OnStuck = OnJockeyNativeStuck;
	}
	else if (strcmp(name, "JockeyLeap", false) == 0)
	{
		action.OnShoved = OnJockeyNativeShoved;
	}
}

public void OnActionDestroyed(BehaviorAction action, int actor, const char[] name)
{
	if (action == INVALID_ACTION)
		return;
	if (actor >= 1 && actor <= MaxClients)
	{
		if (g_hJockeyBaitAction[actor] == action)
		{
			g_hJockeyBaitAction[actor] = INVALID_ACTION;
			g_bJockeyBaitWanted[actor] = false;
		}
		return;
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_hJockeyBaitAction[i] == action)
		{
			g_hJockeyBaitAction[i] = INVALID_ACTION;
			g_bJockeyBaitWanted[i] = false;
		}
	}
}

Action OnJockeyNativeShoved(BehaviorAction action, int actor, int entity, ActionDesiredResult result)
{
	if (IsAiJockey(actor) && IsPlayerAlive(actor))
		RecordJockeyShoved(actor, entity);
	return Plugin_Continue;
}

Action OnJockeyNativeStuck(BehaviorAction action, int actor, ActionDesiredResult result)
{
	if (IsAiJockey(actor) && IsPlayerAlive(actor))
		RecordJockeyStuck(actor);
	return Plugin_Continue;
}

Action OnJockeyAttackUpdate(BehaviorAction action, int actor, float interval, ActionResult result)
{
	if (!IsAiJockey(actor) || !IsPlayerAlive(actor))
		return Plugin_Continue;
	if (!g_bJockeyBaitWanted[actor] || g_hJockeyBaitAction[actor] != INVALID_ACTION)
		return Plugin_Continue;

	float now = GetGameTime();
	if (!IsJockeyActionBaitReady()
		|| now - g_fJockeyBaitWantedAt[actor] > JOCKEY_BAIT_WANTED_TIMEOUT
		|| now >= g_fJockeyBaitEnd[actor]
		|| L4D_IsPlayerStaggering(actor)
		|| IsPinningSurvivor(actor)
		|| IsShoveSuppressed(actor)
		|| GetEntityMoveType(actor) == MOVETYPE_LADDER)
	{
		g_bJockeyBaitWanted[actor] = false;
		return Plugin_Continue;
	}

	g_bJockeyBaitWanted[actor] = false;
	BehaviorAction sub = ActionsManager.Create("AnneJockeyBait");
	if (sub == INVALID_ACTION)
		return Plugin_Continue;

	sub.OnStart = AnneJockeyBait_OnStart;
	sub.Update = AnneJockeyBait_Update;
	sub.OnEnd = AnneJockeyBait_OnEnd;
	sub.OnShoved = AnneJockeyBait_OnShoved;
	sub.OnInjured = AnneJockeyBait_OnInjured;
	sub.OnStuck = AnneJockeyBait_OnStuck;
	return action.SuspendFor(sub, "AnneJockeyBait");
}

Action AnneJockeyBait_OnStart(BehaviorAction action, int actor, BehaviorAction priorAction, ActionResult result)
{
	if (!IsAiJockey(actor) || !IsPlayerAlive(actor) || !IsJockeyActionBaitReady())
		return action.Done("invalid start");

	g_hJockeyBaitAction[actor] = action;
	AIPathMovement_Reset(actor);
	return action.Continue();
}

Action AnneJockeyBait_Update(BehaviorAction action, int actor, float interval, ActionResult result)
{
	if (!IsAiJockey(actor) || !IsPlayerAlive(actor))
		return action.Done("invalid actor");
	if (!IsJockeyActionBaitReady())
		return action.Done("disabled");
	if (L4D_IsPlayerStaggering(actor) || IsPinningSurvivor(actor) || IsShoveSuppressed(actor)
		|| GetEntityMoveType(actor) == MOVETYPE_LADDER)
	{
		return action.Done("interrupted");
	}

	float now = GetGameTime();
	int target = GetClientOfUserId(g_iJockeyBaitTarget[actor]);
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target) || IsClientIncapped(target) || IsClientHanging(target)
		|| IsClientPinned(target) || target != GetJockeyTarget(actor))
		return action.Done("target invalid");

	float selfPos[3], targetPos[3];
	GetClientAbsOrigin(actor, selfPos);
	GetClientAbsOrigin(target, targetPos);
	float dist = GetVectorDistance(selfPos, targetPos);

	if (now >= g_fJockeyBaitEnd[actor])
	{
		g_fJockeyBaitPunishUntil[actor] = now + JOCKEY_BAIT_PUNISH_WINDOW;
		return action.Done("bait finished");
	}
	if (dist < BACK_JUMP_DIST)
	{
		g_fJockeyBaitPunishUntil[actor] = now + JOCKEY_BAIT_PUNISH_WINDOW;
		return action.Done("target close");
	}
	if (dist > SPECIAL_JUMP_DIST + 45.0)
		return action.Done("target far");

	if (!IsTargetWatchingAttacker(actor, target, g_hSpecialJumpAngle.IntValue)
		|| IsJockeyCoopWindowActive(target, targetPos)
		|| IsMissedShove(actor, target, now))
	{
		g_fJockeyBaitPunishUntil[actor] = now + JOCKEY_BAIT_PUNISH_WINDOW;
		return action.Done("punish window");
	}

	Address loco = GetJockeyLocomotion(actor);
	if (loco == Address_Null)
		return action.Done("no locomotion");

	float away[3], goalPos[3];
	SubtractVectors(selfPos, targetPos, away);
	if (!AIPathMovement_NormalizeHorizontal(away))
		return action.Done("degenerate dir");

	float sideSign = float(g_iJockeyBaitSide[actor]);
	float sideX = -away[1] * sideSign;
	float sideY = away[0] * sideSign;

	JockeyLocoFaceTowards(loco, targetPos);
	goalPos = selfPos;
	switch (g_iJockeyBaitMode[actor])
	{
		case 0:
		{
			// 平滑急停 + 微侧步诱推
			goalPos[0] += away[0] * 18.0 + sideX * 22.0;
			goalPos[1] += away[1] * 18.0 + sideY * 22.0;
			JockeyLocoApproach(loco, goalPos, 0.5);
		}
		case 1:
		{
			// 短退步拉出推击范围诱推
			goalPos[0] += away[0] * 68.0 + sideX * 18.0;
			goalPos[1] += away[1] * 68.0 + sideY * 18.0;
			JockeyLocoApproach(loco, goalPos, 1.0);
		}
		default:
		{
			// 侧步绕角诱推
			goalPos[0] += sideX * 72.0 + away[0] * 16.0;
			goalPos[1] += sideY * 72.0 + away[1] * 16.0;
			JockeyLocoApproach(loco, goalPos, 1.0);
		}
	}

	return action.Continue();
}

void AnneJockeyBait_OnEnd(BehaviorAction action, int actor, BehaviorAction nextAction, ActionResult result)
{
	if (actor >= 1 && actor <= MaxClients && g_hJockeyBaitAction[actor] == action)
	{
		g_hJockeyBaitAction[actor] = INVALID_ACTION;
		g_bJockeyBaitWanted[actor] = false;
	}
}

Action AnneJockeyBait_OnShoved(BehaviorAction action, int actor, int entity, ActionDesiredResult result)
{
	if (IsAiJockey(actor) && IsPlayerAlive(actor))
		RecordJockeyShoved(actor, entity);
	return action.TryDone(RESULT_CRITICAL, "shoved");
}

Action AnneJockeyBait_OnInjured(BehaviorAction action, int actor, Address takedamageinfo, ActionDesiredResult result)
{
	if (IsAiJockey(actor) && IsPlayerAlive(actor) && !IsShoveSuppressed(actor))
		g_fJockeyBaitPunishUntil[actor] = GetGameTime() + JOCKEY_BAIT_PUNISH_WINDOW;
	return action.TryDone(RESULT_CRITICAL, "injured");
}

Action AnneJockeyBait_OnStuck(BehaviorAction action, int actor, ActionDesiredResult result)
{
	if (IsAiJockey(actor) && IsPlayerAlive(actor))
		RecordJockeyStuck(actor);
	return action.TryDone(RESULT_CRITICAL, "stuck");
}
