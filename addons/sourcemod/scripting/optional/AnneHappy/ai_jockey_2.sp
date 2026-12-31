#pragma semicolon 1
#pragma newdecls required

// 头文件
#include <sourcemod>
#include <sdktools>
#include <dhooks>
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
#define HIGH_JUMP_MIN_DIST 130.0
#define HIGH_JUMP_MAX_HEIGHT_ADV 32.0
#define HIGH_JUMP_MIN_HEADROOM 56.0
#define HIGH_JUMP_PITCH_MIN 10.0
#define HIGH_JUMP_PITCH_MAX 18.0
#define FREEZE_MAX_TIME 0.8
#define BAIT_MIN_TIME 0.20
#define SHOVE_REACTION_TIME 0.20
#define MAX_BHOP_BASE_SPEED 400.0
#define JOCKEY_MIN_JUMP_SPEED 275.0
#define JOCKEY_JUMPCAP_BLOCK_DEFAULT 3.0
#define JOCKEY_WATCH_DEBOUNCE 0.10
#define JOCKEY_COOP_WINDOW 2.5
#define JOCKEY_COOP_RADIUS 450.0
#define JOCKEY_LEAD_MAX_TIME 0.35
#define JOCKEY_SHOVE_REACT_ARM_TTL 2.2
#define JOCKEY_SHOVE_EVADE_TIME 0.55
#define JOCKEY_STUCK_EVADE_TIME 0.45
#define JOCKEY_BAIT_WANTED_TIMEOUT 0.35
#define JOCKEY_BAIT_PUNISH_WINDOW 0.35
#define JOCKEY_BAIT_RESET_DIST (SPECIAL_JUMP_DIST + 45.0)
#define JOCKEY_BAIT_STEP_TIME 0.10
#define JOCKEY_BACKSTEP_TIME 0.40
#define JOCKEY_ABILITY_GAMEDATA "l4d2_si_ability"
#define LOCO_GAMEDATA "l4d2_ai_charger3"
#define MAX_ENTITIES 2049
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
	version 		= "2026.12.29.1",
	url 			= "https://steamcommunity.com/id/saku_ra/"
}

// ConVars
ConVar g_hBhopSpeed, g_hBhopFirstHopRatio, g_hStartHopDistance, g_hJockeyStumbleRadius, g_hShovedCooldown,
		g_hSpecialJumpAngle, g_hSpecialJumpChance, g_hActionChance, g_hAllowInterControl, g_hBackVision,
		g_hActionReflex, g_hActionBait, g_hSwingDuration, g_hJumpCapBlockTime;
// Ints
int g_iState[MAXPLAYERS + 1][8], g_iActionArray[ACTION_COUNT], g_iShovedUserId[MAXPLAYERS + 1];
// Float
float g_fShovedTime[MAXPLAYERS + 1], g_fJumpCapBlockUntil[MAXPLAYERS + 1], g_fSwingResolvedAt[MAXPLAYERS + 1], g_fSwingCooldownEnd[MAXPLAYERS + 1],
	g_fJockeyStandBaitUntil[MAXPLAYERS + 1];
Handle g_hCLeapOnTouch = null;
// Bools
bool
	g_bCanAttackPinned[MAXPLAYERS + 1] = { false },
	g_bCanBackVision[MAXPLAYERS + 1] = { false },
	g_bAllowInterControl = false,
	g_bAbilityHooked[MAX_ENTITIES];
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
	g_hJockeyBaitParent[MAXPLAYERS + 1] = { INVALID_ACTION, ... },
	g_hJockeyBaitAction[MAXPLAYERS + 1] = { INVALID_ACTION, ... };
bool
	g_bJockeyBaitWanted[MAXPLAYERS + 1] = { false, ... },
	g_bShoveReactArmed[MAXPLAYERS + 1] = { false, ... };
int
	g_iJockeyBaitTarget[MAXPLAYERS + 1] = { 0, ... }, // 本轮已抽过骗推的目标 UserID，也是反扑唯一允许的目标
	g_iJockeyBaitMode[MAXPLAYERS + 1] = { 0, ... },
	g_iJockeyBaitSide[MAXPLAYERS + 1] = { 1, ... },
	g_iJockeyPunishTick[MAXPLAYERS + 1] = { -1, ... },
	g_iLastShovedTick[MAXPLAYERS + 1] = { -1, ... },
	g_iLastStuckTick[MAXPLAYERS + 1] = { -1, ... },
	g_iShoveEvadeSide[MAXPLAYERS + 1] = { 1, ... },
	g_iStuckSide[MAXPLAYERS + 1] = { 1, ... };
float
	g_fJockeyBackstepUntil[MAXPLAYERS + 1],
	g_fJockeyBaitStepUntil[MAXPLAYERS + 1],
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
	g_hBhopSpeed = CreateConVar("ai_JockeyBhopSpeed", "80.0", "普通连跳每跳可通过空中侧移积累的速度上限，也用于近身反扑速度", CVAR_FLAG, true, 0.0);
	g_hBhopFirstHopRatio = CreateConVar("ai_JockeyBhopFirstHopRatio", "1.0", "从跑动直接起跳时的空中增速额度比例，0=只转向，1=与落地接跳相同", CVAR_FLAG, true, 0.0, true, 1.0);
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
	g_hActionBait = CreateConVar("ai_jockey_action_bait", "1", "启用原生 Actions 子状态机 AnneJockeyBait 替代纯输入停驻骗推（0 或无 actions.ext 回退纯松键停驻）", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hSwingDuration = FindConVar("z_gun_swing_duration");
	g_hJumpCapBlockTime = FindConVar("l4d2_jumpcap_block_time");
	// HookEvent
	HookEvent("round_start", evt_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_spawn", evt_PlayerSpawn, EventHookMode_Pre);
	HookEvent("player_death", evt_PlayerDeath);
	HookEvent("player_shoved", evt_PlayerShoved);
	HookEvent("player_jump", evt_PlayerJump);
	HookEvent("player_bot_replace", evt_PlayerBotReplace);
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
	InitJockeyLeapTouchHook();
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsAiJockey(i) && IsPlayerAlive(i))
		{
			SetState(i, 0, IN_JUMP);
			HookJockeyLeapAbility(i);
		}
	}
	InitJockeyActionsAndLoco();
}

public void OnAllPluginsLoaded()
{
	if (g_hJumpCapBlockTime == null)
		g_hJumpCapBlockTime = FindConVar("l4d2_jumpcap_block_time");
	RefreshJockeyActionsAvailability();
}

public void OnLibraryAdded(const char[] name)
{
	if (StrEqual(name, "actionslib", false) || StrEqual(name, "Actions", false))
		RefreshJockeyActionsAvailability();
}

public void OnLibraryRemoved(const char[] name)
{
	if (!StrEqual(name, "actionslib", false) && !StrEqual(name, "Actions", false))
		return;
	g_bActionsExtReady = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		g_hJockeyBaitParent[i] = INVALID_ACTION;
		g_hJockeyBaitAction[i] = INVALID_ACTION;
		g_bJockeyBaitWanted[i] = false;
	}
}

public void OnPluginEnd()
{
	bool actionsReady = g_bActionsExtReady;
	bool canRemoveListener = actionsReady
		&& GetFeatureStatus(FeatureType_Native, "__action_removelistener") == FeatureStatus_Available;
	bool canCommand = GetFeatureStatus(FeatureType_Native, "L4D2_CommandABot") == FeatureStatus_Available;
	g_bActionsExtReady = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsAiJockey(i) && IsPlayerAlive(i))
		{
			if (canRemoveListener)
			{
				BehaviorAction parent = g_hJockeyBaitParent[i];
				if (parent != INVALID_ACTION
					&& (parent == ActionsManager.GetAction(i, "JockeyAttack")
						|| parent == ActionsManager.GetAction(i, "JockeyAssault")))
				{
					__action_removelistener(parent, __action_processor_Update, OnJockeyAttackUpdate, false);
					__action_removelistener(parent, __action_processor_OnShoved, OnJockeyNativeShoved, false);
					__action_removelistener(parent, __action_processor_OnStuck, OnJockeyNativeStuck, false);
				}
				BehaviorAction behavior = ActionsManager.GetAction(i, "JockeyBehavior");
				if (behavior != INVALID_ACTION)
				{
					__action_removelistener(behavior, __action_processor_OnShoved, OnJockeyNativeShoved, false);
					__action_removelistener(behavior, __action_processor_OnStuck, OnJockeyNativeStuck, false);
				}
				BehaviorAction leap = ActionsManager.GetAction(i, "JockeyLeap");
				if (leap != INVALID_ACTION)
					__action_removelistener(leap, __action_processor_OnShoved, OnJockeyNativeShoved, false);
			}
			BehaviorAction bait = g_hJockeyBaitAction[i];
			if (bait == INVALID_ACTION && actionsReady)
				bait = ActionsManager.GetAction(i, "AnneJockeyBait");
			if (bait != INVALID_ACTION && canCommand)
			{
				// 通过 BOT_CMD_RESET 同步触发 AnneJockeyBait_OnCommandResume -> TryDone(RESULT_CRITICAL)，
				// 在插件卸载并移除监听者前把待执行的 DONE 结果写入 NextBot 行为树。
				if (actionsReady)
					bait.OnCommandResume = AnneJockeyBait_OnCommandResume;
				L4D2_CommandABot(i, 0, BOT_CMD_RESET);
			}
		}
		g_hJockeyBaitParent[i] = INVALID_ACTION;
		ResetJockeyClientState(i);
	}
	for (int i = 0; i < sizeof(g_bAbilityHooked); i++)
		g_bAbilityHooked[i] = false;
	delete g_hCLeapOnTouch;
	g_hCLeapOnTouch = null;
	ShutdownJockeyLoco();
	delete interControlMap;
}

public void OnMapEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		g_hJockeyBaitParent[i] = INVALID_ACTION;
		ResetJockeyClientState(i);
	}
	for (int i = 0; i < sizeof(g_bAbilityHooked); i++)
		g_bAbilityHooked[i] = false;
	AIWatch_ResetAll();
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (entity <= MaxClients || entity >= sizeof(g_bAbilityHooked))
		return;

	g_bAbilityHooked[entity] = false;

	if (g_hCLeapOnTouch != null && classname[0] == 'a' && strcmp(classname, "ability_leap") == 0)
		RequestFrame(Frame_CheckLeapAbility, EntIndexToEntRef(entity));
}

public void OnEntityDestroyed(int entity)
{
	if (entity > MaxClients && entity < sizeof(g_bAbilityHooked))
		g_bAbilityHooked[entity] = false;
}

public void OnClientDisconnect(int client)
{
	if (client >= 1 && client <= MaxClients)
	{
		g_hJockeyBaitParent[client] = INVALID_ACTION;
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
	g_iShovedUserId[client] = 0;
	g_fShovedTime[client] = 0.0;
	g_fJumpCapBlockUntil[client] = 0.0;
	g_fSwingResolvedAt[client] = 0.0;
	g_fSwingCooldownEnd[client] = 0.0;
	g_fJockeyStandBaitUntil[client] = 0.0;
	for (int k = 0; k < sizeof(g_iState[]); k++)
		g_iState[client][k] = 0;
	g_hJockeyBaitAction[client] = INVALID_ACTION;
	CancelJockeyBait(client);
	g_iJockeyBaitTarget[client] = 0;
	g_iJockeyBaitMode[client] = 0;
	g_iJockeyBaitSide[client] = 1;
	g_fJockeyBaitWantedAt[client] = 0.0;
	g_fJockeyBaitEnd[client] = 0.0;
	g_fJockeyBaitStepUntil[client] = 0.0;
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

// 取消当前动作时保留抽签结果，只有离开本轮接近范围才重抽。
void CancelJockeyBait(int jockey)
{
	g_bJockeyBaitWanted[jockey] = false;
	g_fJockeyBaitPunishUntil[jockey] = 0.0;
	g_iJockeyPunishTick[jockey] = -1;
	g_fJockeyBackstepUntil[jockey] = 0.0;
}

void ResetJockeyApproach(int jockey)
{
	CancelJockeyBait(jockey);
	g_iJockeyBaitTarget[jockey] = 0;
	SetState(jockey, 0, IN_JUMP);
}

// 按原目标的实际位置复位，不依赖当前锁定、视野或跑速。
float CheckJockeyApproach(int jockey, int &target)
{
	target = GetClientOfUserId(g_iJockeyBaitTarget[jockey]);
	if (IsValidSurvivor(target) && IsPlayerAlive(target))
	{
		float selfPos[3], targetPos[3];
		GetClientAbsOrigin(jockey, selfPos);
		GetClientAbsOrigin(target, targetPos);
		float distSq = GetVectorDistance(selfPos, targetPos, true);
		if (distSq <= JOCKEY_BAIT_RESET_DIST * JOCKEY_BAIT_RESET_DIST)
			return distSq;
	}
	ResetJockeyApproach(jockey);
	target = 0;
	return 0.0;
}

bool IsJockeyBaitPending(int jockey, float now)
{
	return g_bJockeyBaitWanted[jockey] && IsJockeyActionBaitReady()
		&& now - g_fJockeyBaitWantedAt[jockey] <= JOCKEY_BAIT_WANTED_TIMEOUT && now < g_fJockeyBaitEnd[jockey];
}

// JockeyLeap 也会直接启动技能，单独清除 IN_ATTACK 拦不住这条路径。
public Action L4D2_ActivateAbility_Jockey(int client, int ability)
{
	if (!IsAiJockey(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	float now = GetGameTime();
	if (IsShoveSuppressed(client) || g_fJockeyStandBaitUntil[client] > now
		|| g_hJockeyBaitAction[client] != INVALID_ACTION || IsJockeyBaitPending(client, now)
		|| g_fJockeyBackstepUntil[client] > now
		|| (g_fJockeyBaitPunishUntil[client] > now && g_iJockeyPunishTick[client] != GetGameTickCount()))
		return Plugin_Handled;

	// 被推后在 jumpcap 封锁期内若仍踩在生还者头顶，禁止直接借头顶起扑秒控。
	if (IsJumpCapBlocked(client) && IsValidSurvivor(GetEntPropEnt(client, Prop_Send, "m_hGroundEntity")))
		return Plugin_Handled;

	// 原生直接起扑会在下一次 RunCmd 前读 EyeVectors 写入 m_queuedLeap。
	// 同层（高差 <= m_flStepSize）且视线通畅时仅修正水平 yaw，保留 pitch 与原生起扑物理，避免高速连跳后歪扑。
	if (GetEntProp(client, Prop_Send, "m_isGhost") || GetEntPropEnt(client, Prop_Send, "m_jockeyVictim") > 0
		|| L4D_IsPlayerStaggering(client) || GetEntityMoveType(client) != MOVETYPE_WALK || !IsGrounded(client)
		|| (!GetEntProp(client, Prop_Send, "m_hasVisibleThreats") && !AIPathMovement_HasHopSight(client, GetJockeyTarget(client)))
		|| ability <= MaxClients || !IsValidEntity(ability)
		|| GetEntProp(ability, Prop_Send, "m_isLeaping"))
		return Plugin_Continue;

	float queued[3];
	GetEntPropVector(ability, Prop_Send, "m_queuedLeap", queued);
	if (GetVectorLength(queued, true) > 0.0)
		return Plugin_Continue;

	int target = GetJockeyTarget(client);
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
		return Plugin_Continue;

	float selfPos[3], targetPos[3], eye[3], aim[3];
	GetClientAbsOrigin(client, selfPos);
	GetClientAbsOrigin(target, targetPos);
	float stepHeight = GetEntPropFloat(client, Prop_Send, "m_flStepSize");
	if (stepHeight <= 0.0 || FloatAbs(targetPos[2] - selfPos[2]) > stepHeight)
		return Plugin_Continue;

	GetClientEyePosition(client, eye);
	targetPos[2] += 45.0;
	Handle trace = TR_TraceRayFilterEx(eye, targetPos, MASK_VISIBLE, RayType_EndPoint, JockeyLeapAimFilter, client);
	bool visible = !TR_DidHit(trace) || TR_GetEntityIndex(trace) == target;
	delete trace;
	if (!visible)
		return Plugin_Continue;

	float dx = targetPos[0] - eye[0];
	float dy = targetPos[1] - eye[1];
	if (dx * dx + dy * dy < 1.0)
		return Plugin_Continue;

	GetClientEyeAngles(client, aim);
	aim[1] = RadToDeg(ArcTangent2(dy, dx));
	TeleportEntity(client, NULL_VECTOR, aim, NULL_VECTOR);
	return Plugin_Continue;
}

public bool JockeyLeapAimFilter(int entity, int mask, any client)
{
	return entity != client;
}

// l4d2_si_ability 缺失时的降级路径；正常情况下已由 CLeap::OnTouch 提前拦截。
public Action L4D2_OnJockeyRide(int victim, int attacker)
{
	if (g_hCLeapOnTouch != null || !IsAiJockey(attacker) || !IsPlayerAlive(attacker))
		return Plugin_Continue;
	if (!IsValidSurvivor(victim) || !IsPlayerAlive(victim))
		return Plugin_Continue;

	int ability = GetEntPropEnt(attacker, Prop_Send, "m_customAbility");
	return ShouldBlockJockeyTouch(attacker, ability) ? Plugin_Handled : Plugin_Continue;
}

// 后撤输入要经过引擎加速才会反向。只在实际速度已反向且落点安全时起跳。
bool ApplyJockeyBackstep(int jockey, int target, float now, int &buttons, float vel[3], const float angles[3])
{
	if (now >= g_fJockeyBackstepUntil[jockey] || !IsGrounded(jockey) || GetEntityMoveType(jockey) != MOVETYPE_WALK
		|| GetEntProp(jockey, Prop_Data, "m_nWaterLevel") > 1 || !IsJockeyBaitTargetValid(target)
		|| target != GetJockeyTarget(jockey) || IsJockeyLeaping(jockey))
		return false;

	float selfPos[3], targetPos[3], away[3], velocity[3];
	GetClientAbsOrigin(jockey, selfPos);
	GetClientAbsOrigin(target, targetPos);
	SubtractVectors(selfPos, targetPos, away);
	if (!AIPathMovement_NormalizeHorizontal(away))
		return false;

	GetEntPropVector(jockey, Prop_Data, "m_vecVelocity", velocity);
	float speed = AIPathMovement_GetHorizontalSpeed(velocity);
	bool ready = speed >= 130.0 && GetVectorDotProduct(away, velocity) > 0.5 * speed
		&& !(GetClientButtons(jockey) & IN_JUMP);
	if (ready)
	{
		if (!AIPathMovement_IsJumpRouteSafe(jockey, velocity, AIPathMovement_GetJumpAirTime(), 56.0, true, 0.0))
			return false;
	}
	else
	{
		// 后撤助跑也要有落脚点，不能等退下断崖后才检查跳跃路线。
		float groundZ, step[3];
		step = selfPos;
		step[0] += away[0] * 24.0;
		step[1] += away[1] * 24.0;
		if (!AIPathMovement_TryFindGround(jockey, step, selfPos[2], true, 56.0, groundZ))
			return false;
	}

	buttons &= ~(IN_ATTACK | IN_JUMP);
	AIPathMovement_MoveInput(buttons, vel, angles, away);
	if (ready)
	{
		buttons |= IN_JUMP;
		SetState(jockey, 0, IN_ATTACK);
	}
	return true;
}

// 只有引擎实际开始反扑才消费窗口。若按键未生效，松键后仍可在窗口内重试。
public void L4D2_ActivateAbility_Jockey_Post(int client, int ability)
{
	if (IsAiJockey(client) && g_fJockeyBaitPunishUntil[client] > 0.0
		&& g_iJockeyPunishTick[client] == GetGameTickCount() && IsJockeyLeaping(client))
	{
		g_fJockeyBaitPunishUntil[client] = 0.0;
		SetState(client, 0, IN_ATTACK);
	}
}

public Action OnPlayerRunCmd(int jockey, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (!IsAiJockey(jockey) || !IsPlayerAlive(jockey)) { return Plugin_Continue; }
	int baitTarget;
	float baitDistSq;
	if (g_iJockeyBaitTarget[jockey] != 0)
		baitDistSq = CheckJockeyApproach(jockey, baitTarget);
	MoveType moveType = GetEntityMoveType(jockey);
	bool grounded = IsGrounded(jockey);
	if (grounded || moveType == MOVETYPE_LADDER)
		AIPathMovement_NotifyGrounded(jockey, moveType == MOVETYPE_LADDER);
	if (moveType != MOVETYPE_WALK || grounded || GetEntProp(jockey, Prop_Data, "m_nWaterLevel") > 1)
		AIPathMovement_Reset(jockey);
	// 本插件不再冻结 Jockey。被其他插件冻结时取消骗推并让出控制。
	if (moveType == MOVETYPE_NONE)
	{
		CancelJockeyBait(jockey);
		g_fJockeyStandBaitUntil[jockey] = 0.0;
		return Plugin_Continue;
	}
	// 在梯子上，禁止跳与蹲
	if (moveType == MOVETYPE_LADDER)
	{
		CancelJockeyBait(jockey);
		g_fJockeyStandBaitUntil[jockey] = 0.0;
		g_fShoveEvadeUntil[jockey] = 0.0;
		g_fStuckEvadeUntil[jockey] = 0.0;
		AIPathMovement_Reset(jockey);
		buttons &= ~IN_JUMP;
		buttons &= ~IN_DUCK;
		return Plugin_Changed;
	}
	if (L4D_IsPlayerStaggering(jockey) || IsPinningSurvivor(jockey))
	{
		CancelJockeyBait(jockey);
		g_fJockeyStandBaitUntil[jockey] = 0.0;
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
	// 被推抑制期内：不做任何扑跳增强，严格压制原生 AI 的 leap 与跳跃，同时允许拉距/横向变向反制走位
	if (IsShoveSuppressed(jockey))
	{
		CancelJockeyBait(jockey);
		g_fJockeyStandBaitUntil[jockey] = 0.0;
		AIPathMovement_Reset(jockey);
		bool changed = false;
		if (buttons & (IN_ATTACK | IN_JUMP))
		{
			buttons &= ~(IN_ATTACK | IN_JUMP);
			changed = true;
		}
		if (ApplyJockeyShoveEvadeCmd(jockey, now, buttons, vel, angles))
			changed = true;
		return changed ? Plugin_Changed : Plugin_Continue;
	}
	if (g_fJockeyStandBaitUntil[jockey] > 0.0)
	{
		if (now >= g_fJockeyStandBaitUntil[jockey] || !grounded || moveType != MOVETYPE_WALK
			|| !IsJockeyBaitTargetValid(baitTarget) || baitTarget != GetJockeyTarget(jockey))
		{
			g_fJockeyStandBaitUntil[jockey] = 0.0;
		}
		else
		{
			// 纯输入松键急停骗推，不冻结 MoveType。
			AIPathMovement_Reset(jockey);
			buttons &= ~(IN_ATTACK | IN_JUMP | IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
			vel[0] = 0.0;
			vel[1] = 0.0;
			return Plugin_Changed;
		}
	}
	if (g_bJockeyBaitWanted[jockey] && !IsJockeyBaitPending(jockey, now))
		g_bJockeyBaitWanted[jockey] = false;
	if (g_hJockeyBaitAction[jockey] != INVALID_ACTION || g_bJockeyBaitWanted[jockey])
	{
		AIPathMovement_Reset(jockey);
		buttons &= ~(IN_ATTACK | IN_JUMP);
		// 急停档只做一次短侧步，之后松开方向键，避免上一帧的移动输入继续生效。
		if (g_hJockeyBaitAction[jockey] != INVALID_ACTION && g_iJockeyBaitMode[jockey] == 0
			&& now >= g_fJockeyBaitStepUntil[jockey])
		{
			buttons &= ~(IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
			vel[0] = vel[1] = 0.0;
		}
		return Plugin_Changed;
	}
	// 原生 OnStuck 脱困转向（低速/受卡时必须在 fCurrentSpeed <= 130 之前执行）
	if (ApplyJockeyStuckEvadeCmd(jockey, now, buttons, vel, angles))
		return Plugin_Changed;
	if (g_fJockeyBackstepUntil[jockey] > 0.0)
	{
		if (ApplyJockeyBackstep(jockey, baitTarget, now, buttons, vel, angles))
			return Plugin_Changed;
		g_fJockeyBackstepUntil[jockey] = 0.0;
		if (grounded)
			SetState(jockey, 0, IN_JUMP);
		else
		{
			buttons &= ~(IN_ATTACK | IN_JUMP);
			return Plugin_Changed;
		}
	}
	// 短暂遮挡、距离稍远或技能尚未就绪时继续追路，在剩余窗口内重试。
	if (g_fJockeyBaitPunishUntil[jockey] > 0.0)
	{
		if (now >= g_fJockeyBaitPunishUntil[jockey] || !IsJockeyBaitTargetValid(baitTarget)
			|| baitTarget != GetJockeyTarget(jockey))
		{
			g_fJockeyBaitPunishUntil[jockey] = 0.0;
		}
		else
		{
			buttons &= ~IN_ATTACK;
			if (grounded && !(buttons & IN_ATTACK2) && !(GetClientButtons(jockey) & IN_ATTACK)
				&& baitDistSq <= (SPECIAL_JUMP_DIST + 20.0) * (SPECIAL_JUMP_DIST + 20.0)
				&& CanJockeyPunish(jockey, baitTarget))
			{
				float origin[3], aim[3];
				GetClientEyePosition(jockey, origin);
				GetClientEyePosition(baitTarget, aim);
				SubtractVectors(aim, origin, aim);
				// 居高临下反扑时压平向下俯角，避免按脚部/负 Z 陡俯砸地；低打高仍保留仰角对准目标。
				if (aim[2] < 0.0)
					aim[2] = 0.0;
				if (AIPathMovement_GetHorizontalSpeed(aim) > 0.01)
				{
					GetVectorAngles(aim, angles);
					if (angles[0] > 180.0)
						angles[0] -= 360.0;
					if (angles[0] < -45.0)
						angles[0] = -45.0;
					else if (angles[0] > 0.0)
						angles[0] = 0.0;
					angles[2] = 0.0;
				}
				g_iJockeyPunishTick[jockey] = GetGameTickCount();
				buttons &= ~IN_JUMP;
				buttons |= IN_ATTACK;
			}
			return Plugin_Changed;
		}
	}
	bool groundChanged = false;
	if (grounded && moveType == MOVETYPE_WALK && !(buttons & (IN_ATTACK | IN_ATTACK2)))
	{
		if (AIPathMovement_ClearStaleJump(jockey, buttons))
			groundChanged = true;
		if (AIPathMovement_BoostGroundMove(buttons, vel))
			groundChanged = true;
	}
	// 原生值约 0.5 秒才按视角刷新一次。连跳甩头时补查遮挡，避免目标侧移或擦身后丢掉空中控制。
	if (!view_as<bool>(GetEntProp(jockey, Prop_Send, "m_hasVisibleThreats"))
		&& !AIPathMovement_HasHopSight(jockey, GetJockeyTarget(jockey)))
	{
		return groundChanged ? Plugin_Changed : Plugin_Continue;
	}

	float fSpeed[3] = {0.0};
	GetEntPropVector(jockey, Prop_Data, "m_vecVelocity", fSpeed);
	float fCurrentSpeed = SquareRoot(fSpeed[0] * fSpeed[0] + fSpeed[1] * fSpeed[1]);
	if (fCurrentSpeed <= 130.0) { return groundChanged ? Plugin_Changed : Plugin_Continue; }

	int iTarget = GetJockeyTarget(jockey);
	if (!IsValidSurvivor(iTarget) || !IsPlayerAlive(iTarget)) { return groundChanged ? Plugin_Changed : Plugin_Continue; }

	// 当前 Jockey 有效，目标有效，进行其他操作
	float fJockeyPos[3] = {0.0}, fTargetPos[3] = {0.0};
	GetClientAbsOrigin(jockey, fJockeyPos);
	GetClientAbsOrigin(iTarget, fTargetPos);
	float fDistance = GetVectorDistance(fJockeyPos, fTargetPos);
	// 距离不在连跳处理区间时不进行操作
	if (fDistance > g_hStartHopDistance.FloatValue || fDistance < 40.0) { return groundChanged ? Plugin_Changed : Plugin_Continue; }

	float fAimPos[3];
	float refSpeed = fCurrentSpeed > JOCKEY_MIN_JUMP_SPEED ? fCurrentSpeed : JOCKEY_MIN_JUMP_SPEED;
	GetJockeyPredictedTargetPos(iTarget, fJockeyPos, fTargetPos, refSpeed, fAimPos);
	bool coopActive = IsJockeyCoopWindowActive(iTarget, fTargetPos);

	if (grounded)
	{
		if (g_bCanBackVision[jockey]) { g_bCanBackVision[jockey] = false; }
		// Jockey 距离目标的距离小于 SPECIAL_JUMP_DIST
		if (fDistance <= SPECIAL_JUMP_DIST)
		{
			// 如果目标没有正在看着 Jockey，或队友刚发起协同攻击牵制生还者，则直接骑乘
			if (!IsTargetWatchingAttacker(jockey, iTarget, g_hSpecialJumpAngle.IntValue) || coopActive)
			{
				// 协同信号可能来自附近另一人，仍需确认当前目标；显式抢控沿用原规则。
				if (coopActive && !g_bCanAttackPinned[jockey] && !CanJockeyPunish(jockey, iTarget))
					return groundChanged ? Plugin_Changed : Plugin_Continue;
				#if DEBUG_ALL
					PrintToServer("[Ai-Jockey] Target not watching or coop signal active, attacking directly");
				#endif
				buttons |= IN_ATTACK;
				SetState(jockey, 0, IN_ATTACK);
				return Plugin_Changed;
			}
			// 推击结算（0.2s）后仍未推中任何特感，才允许纯输入对齐并反扑（绝不写入实体速度），避免刚抬手就跳进推击里白给。
			if (IsMissedShove(jockey, iTarget, now) && CanJockeyPunish(jockey, iTarget))
			{
				#if DEBUG_ALL
					PrintToConsoleAll("[Ai-Jockey]：目标：%N 正在推的 cd 内，直接进行攻击", iTarget);
				#endif
				buttons |= IN_ATTACK;
				float subtractVec[3] = {0.0}, eyeAngleVec[3] = {0.0};
				SubtractVectors(fAimPos, fJockeyPos, subtractVec);
				if (subtractVec[2] < 0.0)
					subtractVec[2] = 0.0;
				GetVectorAngles(subtractVec, eyeAngleVec);
				eyeAngleVec[2] = 0.0;
				angles = eyeAngleVec;
				TeleportEntity(jockey, NULL_VECTOR, eyeAngleVec, NULL_VECTOR);
				if (AIPathMovement_NormalizeHorizontal(subtractVec))
					AIPathMovement_MoveInput(buttons, vel, angles, subtractVec);
				SetState(jockey, 0, IN_ATTACK);
				return Plugin_Changed;
			}
			// 同一轮贴近只抽一次，落空、低速和短暂丢失视野都不重抽。
			if (fDistance >= BACK_JUMP_DIST && (GetState(jockey, 0) & IN_JUMP)
				&& g_iJockeyBaitTarget[jockey] != GetClientUserId(iTarget))
			{
				g_iJockeyBaitTarget[jockey] = GetClientUserId(iTarget);
				if (getRandomIntInRange(1, 100) > g_hSpecialJumpChance.IntValue)
					return groundChanged ? Plugin_Changed : Plugin_Continue;

				int actionPercent = getRandomIntInRange(1, 100);
				// 概率骗推：actions.ext 可用且 ai_jockey_action_bait=1 时升级为原生 AnneJockeyBait 子 Action，
				// 否则使用纯输入松键急停骗推（零 MOVETYPE_NONE 修改）。
				if (actionPercent <= g_iActionArray[ACTION_FROZEN]
					&& moveType == MOVETYPE_WALK && g_fJockeyStandBaitUntil[jockey] <= now)
				{
					if (IsJockeyActionBaitReady() && g_hJockeyBaitParent[jockey] != INVALID_ACTION)
					{
						if (!CanQueueJockeyBait(jockey))
							return groundChanged ? Plugin_Changed : Plugin_Continue;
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
						float duration = getRandomFloatInRange(BAIT_MIN_TIME, FREEZE_MAX_TIME);
						g_fJockeyStandBaitUntil[jockey] = now + duration;
						buttons &= ~(IN_ATTACK | IN_JUMP | IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
						vel[0] = 0.0;
						vel[1] = 0.0;
						#if DEBUG_ALL
							PrintToServer("[Ai-Jockey] Stand bait: chance=%d duration=%.2fs time=%.2f", actionPercent, duration, GetGameTime());
						#endif
					}
				}
				else if (actionPercent > g_iActionArray[ACTION_FROZEN]
					&& actionPercent <= g_iActionArray[ACTION_JUMP_BACK]
					&& (fDistance > 0.0 && fDistance <= SPECIAL_JUMP_DIST))
				{
					g_fJockeyBackstepUntil[jockey] = now + JOCKEY_BACKSTEP_TIME;
					if (!ApplyJockeyBackstep(jockey, iTarget, now, buttons, vel, angles))
					{
						g_fJockeyBackstepUntil[jockey] = 0.0;
						return groundChanged ? Plugin_Changed : Plugin_Continue;
					}
					#if DEBUG_ALL
						PrintToConsoleAll("[Ai-Jockey]：目前概率：%d，Jockey 向后跳", actionPercent);
					#endif
				}
				else if (actionPercent > g_iActionArray[ACTION_JUMP_BACK]
					&& actionPercent <= g_iActionArray[ACTION_JUMP_HIGH])
				{
					// 高跳收敛：仅调整仰角与朝向并走原生起扑技能，绝不覆写实体速度。
					if (!CanJockeyHighJump(jockey, iTarget, fJockeyPos, fTargetPos))
						return groundChanged ? Plugin_Changed : Plugin_Continue;

					float highDir[3] = {0.0};
					SubtractVectors(fAimPos, fJockeyPos, highDir);
					bool hasDir = AIPathMovement_NormalizeHorizontal(highDir);
					if (hasDir)
					{
						GetVectorAngles(highDir, angles);
					}
					angles[0] = getRandomFloatInRange(HIGH_JUMP_PITCH_MIN, HIGH_JUMP_PITCH_MAX) * -1.0;
					angles[2] = 0.0;
					TeleportEntity(jockey, NULL_VECTOR, angles, NULL_VECTOR);
					if (hasDir)
						AIPathMovement_MoveInput(buttons, vel, angles, highDir);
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
			bool watched = !coopActive && IsTargetWatchingAttacker(jockey, iTarget, g_hSpecialJumpAngle.IntValue);
			float cap = MAX_BHOP_BASE_SPEED + g_hBhopSpeed.FloatValue;
			if ((!watched && g_bCanAttackPinned[jockey]) || !(buttons & (IN_FORWARD | IN_MOVELEFT | IN_MOVERIGHT))
				|| !AIPathMovement_CanHop(jockey, fCurrentSpeed, cap) || AIPathMovement_IsRouteCheckThrottled(jockey))
				return groundChanged ? Plugin_Changed : Plugin_Continue;
			if (!AIPathMovement_IsJumpRouteSafe(jockey, fSpeed, AIPathMovement_GetJumpAirTime(), 56.0, true, 0.0))
			{
				AIPathMovement_MarkRouteCheckFailure(jockey);
				return groundChanged ? Plugin_Changed : Plugin_Continue;
			}
			float direction[3];
			SubtractVectors(fAimPos, fJockeyPos, direction);
			if (!AIPathMovement_NormalizeHorizontal(direction))
				return groundChanged ? Plugin_Changed : Plugin_Continue;
			float arcAngle = 20.0;
			float arcSide = 0.0;
			if (watched)
			{
				arcAngle = float(getRandomIntInRange(10, 30));
				arcSide = getRandomIntInRange(0, 1) ? 1.0 : -1.0;
			}
			buttons &= ~(IN_DUCK | IN_BACK);
			SetState(jockey, 0, IN_JUMP);
			AIPathMovement_BeginPathHop(jockey, fAimPos, fCurrentSpeed, cap,
				AIPathMovement_GetStrafeAllowance(jockey, g_hBhopSpeed.FloatValue, g_hBhopFirstHopRatio.FloatValue),
				arcAngle, arcSide);
			AIPathMovement_AirInput(jockey, buttons, vel, angles, fSpeed);
			buttons |= IN_JUMP;
			return Plugin_Changed;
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
				g_AIPathMovementState[jockey].course = correctedVel;
			}
			AIPathMovement_AirInput(jockey, buttons, vel, angles, fSpeed);
			return Plugin_Changed;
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
		return Plugin_Changed;
	}
	return groundChanged ? Plugin_Changed : Plugin_Continue;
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
	// 只认这一次挥推的冷却，梯子等后续禁推不能延长空推窗口。
	float now = GetGameTime();
	float duration = g_hSwingDuration != null ? g_hSwingDuration.FloatValue : SHOVE_REACTION_TIME;
	g_fSwingResolvedAt[client] = now + (duration > SHOVE_REACTION_TIME ? duration : SHOVE_REACTION_TIME);
	float cooldown = GetEntPropFloat(client, Prop_Send, "m_flNextShoveTime");
	if (cooldown > now)
	{
		g_fSwingCooldownEnd[client] = cooldown;
		return;
	}
	// 引擎尚未写入本次冷却时下一帧再取；期间命中会清零标记，不会被补成空推。
	g_fSwingCooldownEnd[client] = -1.0;
	RequestFrame(Frame_CaptureSwingCooldown, GetClientUserId(client));
}

void Frame_CaptureSwingCooldown(int userId)
{
	int client = GetClientOfUserId(userId);
	if (client <= 0 || g_fSwingCooldownEnd[client] != -1.0)
		return;
	float cooldown = IsClientInGame(client) ? GetEntPropFloat(client, Prop_Send, "m_flNextShoveTime") : 0.0;
	g_fSwingCooldownEnd[client] = cooldown > GetGameTime() ? cooldown : 0.0;
}

// ***************
//		Stuff
// ***************
void evt_PlayerJump(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (IsAiJockey(client))
		AIPathMovement_OnPlayerJump(client);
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

void RecordShoveHit(int attacker, int victim)
{
	if (IsValidSurvivor(attacker) && IsValidInfected(victim))
		g_fSwingCooldownEnd[attacker] = 0.0;
	if (IsAiJockey(victim) && IsPlayerAlive(victim))
		RecordJockeyShoved(victim, attacker);
}

public void evt_PlayerShoved(Event event, const char[] name, bool dontBroadcast)
{
	RecordShoveHit(GetClientOfUserId(event.GetInt("attacker")), GetClientOfUserId(event.GetInt("userid")));
}

// 接触时推开 Jockey 的原生路径不一定派发 player_shoved。
public void L4D_OnShovedBySurvivor_Post(int client, int victim, const float vecDir[3])
{
	RecordShoveHit(client, victim);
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
	int userId = event.GetInt("userid");
	int iSpawnPlayer = GetClientOfUserId(userId);
	if (!IsAiJockey(iSpawnPlayer)) { return Plugin_Continue; }
	ResetJockeyClientState(iSpawnPlayer);
	AIWatch_ResetAttacker(iSpawnPlayer);
	SetState(iSpawnPlayer, 0, IN_JUMP);
	HookJockeyLeapAbility(iSpawnPlayer);
	if (g_hCLeapOnTouch != null)
		RequestFrame(Frame_HookClientLeapAbility, userId);
	return Plugin_Continue;
}

void evt_PlayerBotReplace(Event event, const char[] name, bool dontBroadcast)
{
	int bot = GetClientOfUserId(event.GetInt("bot"));
	if (IsAiJockey(bot) && IsPlayerAlive(bot))
		HookJockeyLeapAbility(bot);
}

public void evt_JockeyRide(Event event, const char[] name, bool dontBroadcast)
{
	int attacker = GetClientOfUserId(event.GetInt("userid"));
	int victim = GetClientOfUserId(event.GetInt("victim"));
	if (attacker > 0 && IsAiJockey(attacker))
	{
		g_fJockeyStandBaitUntil[attacker] = 0.0;
		g_bCanBackVision[attacker] = false;
		g_iShovedUserId[attacker] = 0;
		g_fShovedTime[attacker] = 0.0;
		g_fJumpCapBlockUntil[attacker] = 0.0;
		ResetJockeyApproach(attacker);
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

// 等挥推扫掠结束（至少 0.2 秒）确认未推中任何特感，才判定空推反扑，避免生还者刚按右键就起跳送进推击/宽容窗。
bool IsMissedShove(int jockey, int target, float now)
{
	return now > g_fSwingResolvedAt[target] && now < g_fSwingCooldownEnd[target]
		&& now < GetEntPropFloat(target, Prop_Send, "m_flNextShoveTime") && !IsShoveSuppressed(jockey);
}

bool IsJockeyBaitTargetValid(int target)
{
	return IsValidSurvivor(target) && IsPlayerAlive(target) && !IsClientIncapped(target)
		&& !IsClientHanging(target) && !IsClientPinned(target);
}

bool CanJockeyPunish(int jockey, int target)
{
	if (!IsJockeyBaitTargetValid(target))
		return false;

	int ability = GetEntPropEnt(jockey, Prop_Send, "m_customAbility");
	if (ability <= MaxClients || !IsValidEntity(ability) || IsJockeyLeaping(jockey)
		|| GetGameTime() < GetEntPropFloat(ability, Prop_Send, "m_nextActivationTimer", 1)
		|| GetGameTime() < GetEntPropFloat(ability, Prop_Send, "m_activationSupressedTimer", 1))
		return false;

	float eye[3];
	GetClientEyePosition(target, eye);
	return L4D2_IsVisibleToPlayer(jockey, TEAM_INFECTED, AIPathMovement_GetSightModifiers(jockey), 0, eye);
}

bool CanJockeyHighJump(int jockey, int target, const float jockeyPos[3], const float targetPos[3])
{
	if (AIPathMovement_GetDistance2D(jockeyPos, targetPos) < HIGH_JUMP_MIN_DIST)
		return false;
	if (jockeyPos[2] - targetPos[2] > HIGH_JUMP_MAX_HEIGHT_ADV)
		return false;
	if (!CanJockeyPunish(jockey, target))
		return false;

	float ceilStart[3], ceilEnd[3];
	ceilStart[0] = jockeyPos[0];
	ceilStart[1] = jockeyPos[1];
	ceilStart[2] = jockeyPos[2] + 48.0;
	ceilEnd[0] = ceilStart[0];
	ceilEnd[1] = ceilStart[1];
	ceilEnd[2] = ceilStart[2] + HIGH_JUMP_MIN_HEADROOM;
	TR_TraceRay(ceilStart, ceilEnd, MASK_SOLID_BRUSHONLY, RayType_EndPoint);
	return !TR_DidHit();
}

void InitJockeyLeapTouchHook()
{
	delete g_hCLeapOnTouch;
	g_hCLeapOnTouch = null;

	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "gamedata/%s.txt", JOCKEY_ABILITY_GAMEDATA);
	if (!FileExists(path))
		return;

	GameData gd = new GameData(JOCKEY_ABILITY_GAMEDATA);
	if (gd == null)
		return;

	int offset = gd.GetOffset("CBaseAbility::OnTouch");
	delete gd;
	if (offset == -1)
		return;

	g_hCLeapOnTouch = DHookCreate(offset, HookType_Entity, ReturnType_Void, ThisPointer_CBaseEntity, CLeap_OnTouch);
	if (g_hCLeapOnTouch != null)
		DHookAddParam(g_hCLeapOnTouch, HookParamType_CBaseEntity);
}

void Frame_CheckLeapAbility(any entRef)
{
	int entity = EntRefToEntIndex(entRef);
	if (entity <= MaxClients || entity >= sizeof(g_bAbilityHooked) || !IsValidEntity(entity))
		return;

	TryHookLeapAbility(entity);
}

void Frame_HookClientLeapAbility(any userId)
{
	int client = GetClientOfUserId(userId);
	if (IsAiJockey(client) && IsPlayerAlive(client))
		HookJockeyLeapAbility(client);
}

void HookJockeyLeapAbility(int jockey)
{
	if (g_hCLeapOnTouch == null)
		return;

	int ability = GetEntPropEnt(jockey, Prop_Send, "m_customAbility");
	if (ability > MaxClients && ability < sizeof(g_bAbilityHooked) && IsValidEntity(ability))
		TryHookLeapAbility(ability);
}

void TryHookLeapAbility(int ability)
{
	if (g_hCLeapOnTouch == null || ability <= MaxClients || ability >= sizeof(g_bAbilityHooked)
		|| g_bAbilityHooked[ability] || !IsValidEntity(ability))
		return;

	int owner = GetEntPropEnt(ability, Prop_Send, "m_owner");
	if (!IsAiJockey(owner))
		return;

	if (DHookEntity(g_hCLeapOnTouch, false, ability) != INVALID_HOOK_ID)
		g_bAbilityHooked[ability] = true;
}

MRESReturn CLeap_OnTouch(int ability, DHookParam hParams)
{
	if (hParams.IsNull(1))
		return MRES_Ignored;

	int jockey = GetEntPropEnt(ability, Prop_Send, "m_owner");
	if (!IsAiJockey(jockey) || !IsPlayerAlive(jockey))
		return MRES_Ignored;

	int survivor = hParams.Get(1);
	if (!IsValidSurvivor(survivor) || !IsPlayerAlive(survivor))
		return MRES_Ignored;

	if (ShouldBlockJockeyTouch(jockey, ability))
		return MRES_Supercede;

	return MRES_Ignored;
}

bool IsAbilityLeaping(int ability)
{
	return ability > MaxClients && IsValidEntity(ability)
		&& HasEntProp(ability, Prop_Send, "m_isLeaping")
		&& GetEntProp(ability, Prop_Send, "m_isLeaping", 1) > 0;
}

float GetJockeyJumpCapBlockDuration()
{
	float blockTime = g_hJumpCapBlockTime != null ? g_hJumpCapBlockTime.FloatValue : JOCKEY_JUMPCAP_BLOCK_DEFAULT;
	if (blockTime < 0.0)
		blockTime = 0.0;
	float shoveCooldown = g_hShovedCooldown != null ? g_hShovedCooldown.FloatValue : 0.0;
	return shoveCooldown > blockTime ? shoveCooldown : blockTime;
}

bool IsJumpCapBlocked(int client)
{
	return g_fJumpCapBlockUntil[client] > 0.0
		&& g_iShovedUserId[client] == GetClientUserId(client)
		&& GetGameTime() <= g_fJumpCapBlockUntil[client];
}

bool ShouldBlockJockeyTouch(int jockey, int ability)
{
	if (IsShoveSuppressed(jockey))
		return true;
	return !IsAbilityLeaping(ability) && IsJumpCapBlocked(jockey);
}

bool IsJockeyLeaping(int jockey)
{
	int ability = GetEntPropEnt(jockey, Prop_Send, "m_customAbility");
	return IsAbilityLeaping(ability);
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

// 被推抑制期：被推后 ai_JockeyShovedCooldown 秒内不允许再次扑跳（对齐对抗规则的 jumpcap 封锁时长）
bool IsShoveSuppressed(int client)
{
	return g_fShovedTime[client] > 0.0
		&& g_iShovedUserId[client] == GetClientUserId(client)
		&& GetGameTime() - g_fShovedTime[client] < g_hShovedCooldown.FloatValue;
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

void RefreshJockeyActionsAvailability(bool hookExisting = false)
{
	if (g_bActionsExtReady)
		return;

	g_bActionsExtReady =
		GetFeatureStatus(FeatureType_Native, "ActionsManager.Create") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "BehaviorAction.SuspendFor") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "BehaviorAction.Continue") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "BehaviorAction.Done") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "BehaviorAction.TryDone") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "ActionsManager.GetAction") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "BehaviorAction.IsSuspended.get") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "__action_setlistener") == FeatureStatus_Available;
	// 插件热载时补挂已有行为。若 Actions 扩展更晚加载，等它登记新行为后再挂钩。
	if (!g_bActionsExtReady || !hookExisting)
		return;

	static const char names[][] = {"JockeyAttack", "JockeyAssault", "JockeyBehavior", "JockeyLeap"};
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsAiJockey(i) || !IsPlayerAlive(i))
			continue;
		for (int k = 0; k < sizeof(names); k++)
			OnActionCreated(ActionsManager.GetAction(i, names[k]), i, names[k]);
		BehaviorAction orphanBait = ActionsManager.GetAction(i, "AnneJockeyBait");
		if (orphanBait != INVALID_ACTION)
		{
			orphanBait.Update = AnneJockeyBait_Update;
			orphanBait.OnEnd = AnneJockeyBait_OnEnd;
			orphanBait.OnCommandResume = AnneJockeyBait_OnCommandResume;
		}
	}
}

bool CanQueueJockeyBait(int jockey)
{
	// 只查询已挂上 Update 且仍在当前行为树中的动作。
	BehaviorAction parent = g_hJockeyBaitParent[jockey];
	return parent != INVALID_ACTION
		&& (parent == ActionsManager.GetAction(jockey, "JockeyAttack")
			|| parent == ActionsManager.GetAction(jockey, "JockeyAssault"))
		&& !parent.IsSuspended;
}

void InitJockeyActionsAndLoco()
{
	RefreshJockeyActionsAvailability(true);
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
	g_iShovedUserId[jockey] = GetClientUserId(jockey);
	g_fShovedTime[jockey] = now;
	float jumpCapDur = GetJockeyJumpCapBlockDuration();
	g_fJumpCapBlockUntil[jockey] = jumpCapDur > 0.0 ? (now + jumpCapDur) : 0.0;
	CancelJockeyBait(jockey);
	AIPathMovement_Reset(jockey);

	if (!IsJockeyActionReflexEnabled())
		return;

	float away[3] = { 0.0, 0.0, 0.0 };
	bool hasAway = false;
	if (shover >= 1 && shover <= MaxClients && IsClientInGame(shover))
	{
		float selfPos[3], shoverPos[3];
		GetClientAbsOrigin(jockey, selfPos);
		GetClientAbsOrigin(shover, shoverPos);
		if (AIPathMovement_GetDistance2D(selfPos, shoverPos) >= 16.0)
		{
			SubtractVectors(selfPos, shoverPos, away);
			hasAway = AIPathMovement_NormalizeHorizontal(away);
		}
		// 垂直正上方被推时水平分量退化：改按推击者水平朝向推离，避免硬直后仍留在头顶。
		if (!hasAway)
		{
			float shoverAng[3];
			GetClientEyeAngles(shover, shoverAng);
			shoverAng[0] = 0.0;
			shoverAng[2] = 0.0;
			GetAngleVectors(shoverAng, away, NULL_VECTOR, NULL_VECTOR);
			hasAway = AIPathMovement_NormalizeHorizontal(away);
		}
	}
	if (!hasAway)
	{
		float eyeAng[3];
		GetClientEyeAngles(jockey, eyeAng);
		eyeAng[0] = 0.0;
		eyeAng[1] += 180.0;
		eyeAng[2] = 0.0;
		GetAngleVectors(eyeAng, away, NULL_VECTOR, NULL_VECTOR);
		hasAway = AIPathMovement_NormalizeHorizontal(away);
	}
	if (hasAway)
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
	CancelJockeyBait(jockey);
	if (!IsJockeyActionReflexEnabled())
		return;

	g_iStuckSide[jockey] = (g_iStuckSide[jockey] >= 0) ? -1 : 1;
	g_fStuckEvadeUntil[jockey] = GetGameTime() + JOCKEY_STUCK_EVADE_TIME;
}

void ApplyJockeyWorldSteerCmd(const float worldDir[3], const float angles[3], int &buttons, float vel[3])
{
	AIPathMovement_MoveInput(buttons, vel, angles, worldDir);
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

	if (strcmp(name, "JockeyAttack", false) == 0 || strcmp(name, "JockeyAssault", false) == 0)
	{
		action.Update = OnJockeyAttackUpdate;
		g_hJockeyBaitParent[actor] = action;
		action.OnShoved = OnJockeyNativeShoved;
		action.OnStuck = OnJockeyNativeStuck;
	}
	else if (strcmp(name, "JockeyBehavior", false) == 0)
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
		if (g_hJockeyBaitParent[actor] == action)
			g_hJockeyBaitParent[actor] = INVALID_ACTION;
		if (g_hJockeyBaitAction[actor] == action)
		{
			g_hJockeyBaitAction[actor] = INVALID_ACTION;
			g_bJockeyBaitWanted[actor] = false;
		}
		return;
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_hJockeyBaitParent[i] == action)
			g_hJockeyBaitParent[i] = INVALID_ACTION;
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
	int target;
	CheckJockeyApproach(actor, target);
	if (!IsJockeyBaitPending(actor, now) || !IsJockeyBaitTargetValid(target) || target != GetJockeyTarget(actor)
		|| L4D_IsPlayerStaggering(actor)
		|| IsPinningSurvivor(actor)
		|| IsShoveSuppressed(actor)
		|| GetEntityMoveType(actor) != MOVETYPE_WALK)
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
	sub.OnCommandResume = AnneJockeyBait_OnCommandResume;
	action.SuspendFor(sub, "AnneJockeyBait");
	return Plugin_Handled;
}

Action AnneJockeyBait_OnStart(BehaviorAction action, int actor, BehaviorAction priorAction, ActionResult result)
{
	if (!IsAiJockey(actor) || !IsPlayerAlive(actor) || !IsJockeyActionBaitReady())
		return action.Done("invalid start");

	g_hJockeyBaitAction[actor] = action;
	g_fJockeyBaitStepUntil[actor] = GetGameTime() + JOCKEY_BAIT_STEP_TIME;
	AIPathMovement_Reset(actor);
	return action.Continue();
}

Action AnneJockeyBait_Update(BehaviorAction action, int actor, float interval, ActionResult result)
{
	if (!IsAiJockey(actor) || !IsPlayerAlive(actor))
		return action.Done("invalid actor");
	if (g_hJockeyBaitAction[actor] != action || !IsJockeyActionBaitReady())
		return action.Done("disabled");
	if (L4D_IsPlayerStaggering(actor) || IsPinningSurvivor(actor) || IsShoveSuppressed(actor)
		|| GetEntityMoveType(actor) != MOVETYPE_WALK)
	{
		return action.Done("interrupted");
	}

	float now = GetGameTime();
	int target = GetClientOfUserId(g_iJockeyBaitTarget[actor]);
	if (!IsJockeyBaitTargetValid(target) || target != GetJockeyTarget(actor))
		return action.Done("target invalid");

	float selfPos[3], targetPos[3];
	GetClientAbsOrigin(actor, selfPos);
	GetClientAbsOrigin(target, targetPos);
	float dist = GetVectorDistance(selfPos, targetPos);

	if (dist > JOCKEY_BAIT_RESET_DIST)
	{
		ResetJockeyApproach(actor);
		return action.Done("target far");
	}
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
			// Approach 的权重不控制移动速度，微侧步结束后只保持朝向。
			if (now < g_fJockeyBaitStepUntil[actor])
			{
				goalPos[0] += sideX * 22.0;
				goalPos[1] += sideY * 22.0;
				JockeyLocoApproach(loco, goalPos);
			}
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
	if (IsAiJockey(actor) && IsPlayerAlive(actor) && g_hJockeyBaitAction[actor] == action
		&& g_iJockeyBaitTarget[actor] != 0 && !IsShoveSuppressed(actor))
		g_fJockeyBaitPunishUntil[actor] = GetGameTime() + JOCKEY_BAIT_PUNISH_WINDOW;
	return action.TryDone(RESULT_CRITICAL, "injured");
}

Action AnneJockeyBait_OnStuck(BehaviorAction action, int actor, ActionDesiredResult result)
{
	if (IsAiJockey(actor) && IsPlayerAlive(actor))
		RecordJockeyStuck(actor);
	return action.TryDone(RESULT_CRITICAL, "stuck");
}

Action AnneJockeyBait_OnCommandResume(BehaviorAction action, int actor, ActionDesiredResult result)
{
	// 使用默认 NULL_STRING 原因，避免插件卸载后悬挂插件内字符串指针。
	return action.TryDone(RESULT_CRITICAL);
}
