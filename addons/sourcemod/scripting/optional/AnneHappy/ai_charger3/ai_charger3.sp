#pragma semicolon 1
#pragma newdecls required

// 头文件
#include <sourcemod>
#include <sdktools>
#include <left4dhooks>
#include <colors>
#include <treeutil>
#include <logger2>
#include <actions>

// For debug print vector direction, positon
#include <vector_show>

#include "./setup.inc"
#include "../ai_path_movement.inc"
#include "../ai_target_velocity.inc"
#include "../ai_watch_debounce.inc"
#undef REQUIRE_PLUGIN
#include <si_target_limit>
#include <anne_ai_blackboard>
#define REQUIRE_PLUGIN
#include "./stocks.inc"
#include "./state/state.inc"

// 将插件日志前缀改成自己插件的日志前缀
#define PLUGIN_PREFIX "AI-Charger3"
#define ACT_NAME_CHARGER_ATTACK		"ChargerAttack"
#define ACT_NAME_CHARGER_EVADE		"ChargerEvade"
#define ACT_NAME_CHARGE_AT_VICTIM 	"ChargerChargeAtVictim"
#define ACT_NAME_ANNE_CHARGER_BAIT	"AnneChargerBait"

ConVar
	g_cvPluginName,
	g_cvLogLevel;

Logger
	log;

public Plugin myinfo = 
{
	name 			= "Ai-Charger 3.0",
	author 			= "夜羽真白",
	description 	= "Ai Charger 增强 3.0 版本",
	version 		= "1.0.1.25",
	url 			= "https://steamcommunity.com/id/saku_ra/"
}

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax) {
	MarkNativeAsOptional("L4D_NavArea_GetAdjacentAreas");
	return APLRes_Success;
}

public void OnPluginStart() {
	// allow charger to bhop?
	g_cvBhop = CreateConVar("ai_charger3_bhop", "1", "是否允许 Charger 进行在接近状态时连跳操作, 0=禁止, 1=允许", CVAR_FLAGS, true, 0.0, true, 1.0);
	// charger is allowed to bhop when its distance from the target is between [ai_charger3_bhop_min_dist, ai_charger3_bhop_max_dist], if the distance is less than this value, charger will transition to bait state
	g_cvBhopMinDist = CreateConVar("ai_charger3_bhop_min_dist", "100.0", "禁止连跳的最小距离, 小于这个距离转换为博弈状态", CVAR_FLAGS, true, 0.0);
	g_cvBhopMaxDist = CreateConVar("ai_charger3_bhop_max_dist", "9999.0", "允许连跳的最大距离", CVAR_FLAGS, true, 0.0);
	g_cvDirectBhopDist = CreateConVar("ai_charger3_bhop_direct_dist", "400.0", "Charger 在接近状态中切换到朝目标方向直线连跳的距离阈值", CVAR_FLAGS, true, 0.0);
	g_cvBhopImpulse = CreateConVar("ai_charger3_bhop_impulse", "100.0", "普通连跳每跳可通过空中侧移积累的速度上限，受最高速度和落点安全限制", CVAR_FLAGS, true, 0.0);
	g_cvBhopFirstHopRatio = CreateConVar("ai_charger3_bhop_first_hop_ratio", "0.8", "第一跳的空中增速额度比例，0=只转向", CVAR_FLAGS, true, 0.0, true, 1.0);
	// when charger's speed is greater than 'ai_charger3_bhop_min_speed', it is allowed to bhop, and its max bhop speed will not greater than 'ai_charger3_bhop_max_speed'
	g_cvBhopMinSpeed = CreateConVar("ai_charger3_bhop_min_speed", "200", "允许连跳的最小速度", CVAR_FLAGS, true, 0.0);
	g_cvBhopMaxSpeed = CreateConVar("ai_charger3_bhop_max_speed", "800", "连跳的最大限制速度", CVAR_FLAGS, true, 0.0);
	// Whether charger is allowed to perform bhop before charging. 0=Disabled, 1=Enabled
	g_cvBhopBeforeCharge = CreateConVar("ai_charger3_bhop_before_charge", "1", "是否允许在冲锋前进行连跳, 0=禁止, 1=允许", CVAR_FLAGS, true, 0.0, true, 1.0);
	// when charger has no vision of the target survivor, allow it to bhop?
	g_cvBhopNoVision = CreateConVar("ai_charger3_bhop_no_vision", "1", "是否允许Charger无目标视野时进行连跳, 0=禁止, 1=允许", CVAR_FLAGS, true, 0.0, true, 1.0);
	// when charger has no sight of target, it is allowed to bhop when its speed vector and eye angle forward vector within this degree
	g_cvBhopNoVisionMaxAng = CreateConVar("ai_charger3_bhop_nvis_maxang", "90.0", "无生还者视野时速度向量与视角前向向量在这个角度范围内, 允许连跳", CVAR_FLAGS, true, 0.0);
	// when the vector of charger to target and charger's eye angle forward vector within this degree, consider the target is looking at charger
	g_cvTargetWatchMaxDeg = CreateConVar("ai_charger3_target_watch_maxdeg", "22.5", "目标视角与到 Charger 位置向量夹角小于这个值时, 认为目标正在看着 Charger", CVAR_FLAGS, true, 0.0, true, 180.0);
	// when the distance between charger and target is less than this value, disable left/right strafing offset of charger's bhop direction
	g_cvBhopStrafeMinDist = CreateConVar("ai_charger3_bhop_strafe_mindist", "400.0", "与目标小于这个距离时, 禁止连跳方向左右偏移", CVAR_FLAGS, true, 0.0);
	// the minimum angle of random left/right strafing offset for charger's bhop direction. Enable if greater than 0.0, disable this feature if set to -1.0
	g_cvBhopStrafeMinDeg = CreateConVar("ai_charger3_bhop_strafe_mindeg", "30.0", "Charger 连跳方向左右随机偏移 (侧向连跳) 的最小偏移角度, 大于 0.0 启用, -1.0 禁用此功能", CVAR_FLAGS, true, -1.0);
	// the maximum angle of random left/right strafing offset for charger's bhop direction
	g_cvBhopStrafeMaxDeg = CreateConVar("ai_charger3_bhop_strafe_maxdeg", "55.0", "Charger 侧向连跳的最大角度", CVAR_FLAGS, true, 0.0, true, 89.0);
	// The minimum distance from target required for charger to perform single strafe bhop (bhopping is disabled when closer than this distance)
	g_cvBhopStrafeOnceDist = CreateConVar("ai_charger3_bhop_strafe_once_dist", "200.0", "允许 Charger 侧向连跳一次的最小距离 (距离目标点小于这个距离不允许侧向连跳)", CVAR_FLAGS);
	// The minimum distance from target required for charger to perform double strafe bhop (bhopping is disabled when closer than this distance)
	g_cvBhopStrafeTwiceDist = CreateConVar("ai_charger3_bhop_strafe_twice_dist", "400.0", "允许 Charger 侧向连跳两次的最小距离 (距离目标点大于这个距离才允许侧向连跳两次)", CVAR_FLAGS);
	// when the target is holding a melee weapon, the minimum range of the melee bait zone (calculated as melee_range plus this value)
	g_cvMeleeBaitZoneMinRange = CreateConVar("_ai_charger3_melee_bait_minrange", "15.0", "目标拿着近战时, 近战博弈区的最小范围, melee_range + 这个值", CVAR_FLAGS, true, 0.0);
	// when the target is holding a melee weapon, the maximum range of the melee bait zone (calculated as melee_range plus this value)
	g_cvMeleeBaitZoneMaxRange = CreateConVar("_ai_charger3_melee_bait_maxrange", "50.0", "目标拿着近战时, 近战博弈区的最大范围, melee_range + 这个值", CVAR_FLAGS, true, 0.0);
	// when the angle between charger's air velocity direction and the direction from charger to target exceeds this value, perform air velocity modification (air modification: set charger's current velocity direction to the target direction)
	g_cvAirVecModifyMinDegree = CreateConVar("ai_charger3_airvec_modify_min_deg", "45.0", "在空中速度方向与自身到目标方向角度超过这个值进行速度修正", CVAR_FLAGS, true, 0.0);
	// When the angle between charger's air velocity direction and the direction from charger to target exceeds this value, abandon air velocity modification
	g_cvAirVecModifyMaxDegree = CreateConVar("ai_charger3_airvec_modify_max_deg", "89.0", "空中转向允许的最大目标偏角, 最大 89 度以禁止反向修正", CVAR_FLAGS, true, 0.0, true, 89.0);
	// the interval (in seconds) between consecutive air velocity vector modifications for charger
	g_cvAirVecModifyInterval = CreateConVar("ai_charger3_airvec_modify_interval", "0.3", "空中平滑转向达到配置插值强度的基准时间, 实际以 0.05 秒短步长执行", CVAR_FLAGS, true, 0.0);
	// The interpolation factor for charger's air velocity direction modification. Min: 0.0, Max: 1.0. Lower values result in smoother air turning, higher values result in sharper air turning
	g_cvAirVecModifyLerp = CreateConVar("_ai_charger3_airvec_modify_lerp", "0.3", "空中速度方向修正的修正插值因子, 0.1~1.0, 越小转向越平滑, 但是需要更多的帧数, 越大转向越锐利, 需要较少的帧数就可以完成空中转向", CVAR_FLAGS, true, 0.0, true, 1.0);
	// Reduce the strafe speed limit with measured turning, without forcing deceleration.
	g_cvAirTurnSpeedLoss = CreateConVar("ai_charger3_air_turn_speed_loss", "0.12", "每偏离起跳方向 90 度，按此比例扣减本跳的空中增速上限", CVAR_FLAGS, true, 0.0, true, 0.5);
	g_cvAirSpeedFloorRatio = CreateConVar("ai_charger3_air_speed_floor_ratio", "0.50", "低于起跳速度的此比例时停止侧移，不补速", CVAR_FLAGS, true, 0.0, true, 1.0);
	// The maximum angle charger's in-air velocity may deviate from its takeoff direction within one hop (0 = unlimited)
	g_cvAirTurnBudget = CreateConVar("ai_charger3_air_turn_budget", "30.0", "每次离地后空中速度方向最多偏离起跳方向的角度, 用完后按惯性落地, 0 = 不限制", CVAR_FLAGS, true, 0.0, true, 89.0);
	// whether to allow charger to initiate charge while airborne in CHARGING state (Anne-Neri level6, needs l4d_air_abilities_patch_neri)
	g_cvAirCharge = CreateConVar("ai_charger3_air_charge", "0", "是否允许 Charger 在冲锋态离地且满足起冲条件时主动空中冲锋 (配合 l4d_air_abilities_patch_neri, 仅音理档开启), 0=离地禁止冲锋, 1=允许空中冲锋", CVAR_FLAGS, true, 0.0, true, 1.0);
	// the maximum allowed duration (in seconds) for charger to stay in the bait state
	g_cvBaitMaxDuration = CreateConVar("ai_charger3_bait_max_duration", "7.0", "Charger 进入博弈状态的最大允许时间", CVAR_FLAGS, true, 0.0);
	g_cvMeleeBaitOrbit = CreateConVar("ai_charger3_melee_bait_orbit", "1", "近战博弈处于博弈区内时, 沿目标切向绕圈代替原地急停 (0 = 关闭, 保持原地站定)", CVAR_FLAGS, true, 0.0, true, 1.0);
	g_cvMeleeBaitStalemateSwitch = CreateConVar("ai_charger3_melee_bait_stalemate_switch", "0", "近战僵持升级到最后一级 (诱骗与强冲都不可行) 时, 是否允许改冲其他生还者", CVAR_FLAGS, true, 0.0, true, 1.0);
	g_cvMeleeBaitBlacklistDur = CreateConVar("ai_charger3_melee_bait_blacklist_dur", "10.0", "因近战僵持放弃某个目标后, 该目标进入选目标黑名单的时长", CVAR_FLAGS, true, 0.0);
	// the detection interval (in seconds) for charger's probabilistic charge when in the bait state
	g_cvProbChargeChkDur = CreateConVar("ai_charger3_prob_charge_chk_dur", "0.5", "Charger 进入博弈状态概率冲锋的检测间隔", CVAR_FLAGS, true, 0.0);
	// the probability (0.0 to 1.0) of charger performing a probabilistic charge when in the bait state
	g_cvProbChargeProb = CreateConVar("ai_charger3_prob_charge_prob", "0.8", "Charger 进入博弈状态概率冲锋的概率", CVAR_FLAGS, true, 0.0);
	// whether to prohibit charger from retreating: 0=Disabled (allow retreat), 1=Enabled (forbid retreat)
	g_cvAntiRetreat = CreateConVar("ai_charger3_anti_retreat", "1", "是否禁止 Charger 逃跑, 0=禁止, 1=允许", CVAR_FLAGS, true, 0.0, true, 1.0);
	// refresh interval for the target destination used by BehaviorMoveTo while ChargerEvade is intercepted
	g_cvEvadeMoveToRefreshInterval = CreateConVar("ai_charger3_evade_moveto_refresh_interval", "1.0", "ChargerEvade 追击时检查并刷新 BehaviorMoveTo 目标坐标的间隔", CVAR_FLAGS, true, 0.1, true, 10.0);
	// The maximum depth of path segments that charger will look ahead when it is on ground and preparing to bhop (0 = disabled). Controls how far ahead charger scans the current PATH to find suitable landing spots before hopping from ground
	g_cvPathLookAheadMaxDepth = CreateConVar("ai_charger3_path_lookahead_maxdepth", "10", "Charger 向前搜索以当前速度可以一步到达的 PathSegment 的最大深度", CVAR_FLAGS, true, 0.0);
	g_cvActionBait = CreateConVar("ai_charger3_action_bait", "1", "是否启用原生 Actions 子状态机 AnneChargerBait（用 ILocomotion::Approach/FaceTowards 取代地面 TeleportEntity 与 Evade BOT_CMD_MOVE，0=秒切回原路径）", CVAR_FLAGS, true, 0.0, true, 1.0);

	// 兼容 ai_charger_2 的配置。先查找旧 Cvar，支持同一局内从旧版本切换到新版本。
	g_cvLegacyBhop = getOrCreateLegacyConVar("ai_ChargerBhop", "1", "是否开启 Charger 连跳", true, 0.0, true, 1.0);
	g_cvLegacyBhopSpeed = getOrCreateLegacyConVar("ai_ChagrerBhopSpeed", "90.0", "Charger 连跳空中增速额度兼容值", true, 0.0, false, 0.0);
	g_cvLegacyChargeDistance = getOrCreateLegacyConVar("ai_ChargerChargeDistance", "250.0", "Charger 旧版冲锋距离，转换为 3.0 直线连跳阈值", true, 0.0, false, 0.0);
	g_cvLegacyExtraTargetDistance = getOrCreateLegacyConVar("ai_ChargerExtraTargetDistance", "0,350", "Charger 额外目标范围，格式为最小距离,最大距离", false, 0.0, false, 0.0);
	g_cvLegacyAimOffset = getOrCreateLegacyConVar("ai_ChargerAimOffset", "30.0", "目标视角与 Charger 的兼容判定角度", true, 0.0, false, 0.0);
	g_cvLegacyMeleeAvoid = getOrCreateLegacyConVar("ai_ChargerMeleeAvoid", "1", "是否启用 Charger 近战回避", true, 0.0, true, 1.0);
	g_cvLegacyMeleeDamage = getOrCreateLegacyConVar("ai_ChargerMeleeDamage", "350", "Charger 血量低于该值时避免近战目标", true, 0.0, false, 0.0);
	g_cvLegacyTarget = getOrCreateLegacyConVar("ai_ChargerTarget", "1", "Charger 目标选择：1=原生，2=最近，3=人群中心", true, 1.0, true, 3.0);
	g_cvLegacyChargeHeightDiff = getOrCreateLegacyConVar("ai_ChargerChargeHeightDiff", "80.0", "允许直接冲锋的最大高度差，<=0 使用默认值", false, 0.0, false, 0.0);
	g_cvLegacyBhop.AddChangeHook(legacyChargerConfigChanged);
	g_cvLegacyBhopSpeed.AddChangeHook(legacyChargerConfigChanged);
	g_cvLegacyChargeDistance.AddChangeHook(legacyChargerConfigChanged);
	g_cvLegacyExtraTargetDistance.AddChangeHook(legacyChargerConfigChanged);
	g_cvLegacyAimOffset.AddChangeHook(legacyChargerConfigChanged);
	g_cvLegacyMeleeAvoid.AddChangeHook(legacyChargerConfigChanged);
	g_cvLegacyMeleeDamage.AddChangeHook(legacyChargerConfigChanged);
	g_cvLegacyTarget.AddChangeHook(legacyChargerConfigChanged);
	g_cvLegacyChargeHeightDiff.AddChangeHook(legacyChargerConfigChanged);

	// 将插件名称改成自己插件名称
	g_cvPluginName = CreateConVar("ai_charger3_plugin_name", "ai_charger3");

	char cvName[64];
	g_cvPluginName.GetString(cvName, sizeof(cvName));
	FormatEx(cvName, sizeof(cvName), "%s_log_level", cvName);
	// log recording level: 1=Disabled, 2=Console output, 4=Log file output, 8=Chat box output, 16=Server console output, 32=Error file output. Values can be added together for multiple outputs
	g_cvLogLevel = CreateConVar(cvName, "1", "日志记录级别, 1=关闭, 2=控制台输出, 4=log文件输出, 8=聊天框输出, 16=服务器控制台输出, 32=error文件输出, 数字相加", CVAR_FLAGS);

	HookEvent("round_start", evtRoundStart);
	HookEvent("round_end", evtRoundEnd);
	HookEvent("player_spawn", evtPlayerSpawn);
	HookEvent("player_death", evtPlayerDeath);
	HookEvent("player_jump", evtPlayerJump);
	HookEvent("ability_use", evtAbilityUse);

	log = new Logger(PLUGIN_PREFIX, g_cvLogLevel.IntValue);

	// 子模块初始化
	SetUp_OnModuleStart();
	State_OnModuleStart(g_cvPluginName);
	Stock_OnModuleStart(g_cvPluginName);
}

public void OnPluginEnd() {
	for (int client = 1; client <= MaxClients; client++) {
		if ((g_hChargerBaitAction[client] != INVALID_ACTION || g_AiChargers[client].m_bEvadeMoveCommandActive)
			&& IsClientInGame(client) && IsFakeClient(client) && IsPlayerAlive(client)) {
			L4D2_CommandABot(client, 0, BOT_CMD_RESET);
		}
		resetChargerClientState(client);
	}
	SetUp_OnModuleEnd();
	State_OnModuleEnd();
	Stock_OnModuleEnd();
	delete log;
}

public void OnAllPluginsLoaded() {
	SetUp_OnAllPluginsLoaded();
}

public void OnConfigsExecuted() {
	SetUp_OnConfigsExecuted();
	syncLegacyChargerConfig();
}

ConVar getOrCreateLegacyConVar(const char[] name, const char[] defaultValue, const char[] description,
	bool hasMin, float minValue, bool hasMax, float maxValue)
{
	ConVar convar = FindConVar(name);
	if (convar != null)
		return convar;

	if (hasMin && hasMax)
		return CreateConVar(name, defaultValue, description, CVAR_FLAGS, true, minValue, true, maxValue);
	if (hasMin)
		return CreateConVar(name, defaultValue, description, CVAR_FLAGS, true, minValue);
	return CreateConVar(name, defaultValue, description, CVAR_FLAGS);
}

void syncLegacyChargerConfig()
{
	if (g_cvLegacyBhop != null)
		g_cvBhop.SetInt(g_cvLegacyBhop.IntValue);
	if (g_cvLegacyBhopSpeed != null)
		g_cvBhopImpulse.SetFloat(g_cvLegacyBhopSpeed.FloatValue);
	if (g_cvLegacyChargeDistance != null)
		g_cvDirectBhopDist.SetFloat(g_cvLegacyChargeDistance.FloatValue);
	if (g_cvLegacyAimOffset != null)
		g_cvTargetWatchMaxDeg.SetFloat(g_cvLegacyAimOffset.FloatValue);

	g_fLegacyExtraTargetMin = 0.0;
	g_fLegacyExtraTargetMax = 350.0;
	if (g_cvLegacyExtraTargetDistance != null)
	{
		char range[64];
		char values[2][32];
		g_cvLegacyExtraTargetDistance.GetString(range, sizeof(range));
		int count = ExplodeString(range, ",", values, sizeof(values), sizeof(values[]));
		if (count >= 1)
			g_fLegacyExtraTargetMin = StringToFloat(values[0]);
		if (count >= 2)
			g_fLegacyExtraTargetMax = StringToFloat(values[1]);
		if (g_fLegacyExtraTargetMax < g_fLegacyExtraTargetMin)
			g_fLegacyExtraTargetMax = g_fLegacyExtraTargetMin;
	}
}

void legacyChargerConfigChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	syncLegacyChargerConfig();
}

public Action OnPlayerRunCmd(int client, int& buttons, int& impulse, float vel[3], float angles[3], int& weapon) {
	if (!isAiCharger(client))
		return Plugin_Continue;

	beginChargerVisibilityMemo(client);

	// 地面/梯子登记必须每帧、在任何提前返回之前完成, 否则站在地上的帧漏登记会被误判成滞空落地, 让停顿后的第一跳被误判成续跳
	// 传入 onLadder 让梯顶 dismount 那段短暂离地不被当成落地
	bool groundedOnLadder = GetEntityMoveType(client) == MOVETYPE_LADDER;
	bool grounded = groundedOnLadder || IsClientOnGround(client);
	if (grounded) {
		AIPathMovement_Reset(client);
		AIPathMovement_NotifyGrounded(client, groundedOnLadder);
		// 先结算后跳，再允许换目标、退出博弈或处理贴脸威胁。
		if (g_AiChargers[client].m_bBaitBackhopPending) {
			g_AiChargers[client].m_bBaitBackhopPending = false;
			float now = GetGameTime();
			g_AiChargers[client].m_flBaitBackhopLockUntil = now + BAIT_BACKHOP_LOCK_TIME;
			g_AiChargers[client].m_flBaitBackhopReadyAt = now + BAIT_BACKHOP_COOLDOWN;
			if (g_AiChargers[client].m_BhopType == BhopType_BaitRetreat) {
				g_AiChargers[client].m_BhopType = BhopType_None;
				g_AiChargers[client].m_flLastHopSpeed = 0.0;
			}
		}
	}
	// 离地登记同样要在提前返回之前完成, 空中转向预算和落地接跳额度都依赖它
	updateAirTurnTracking(client, grounded);
	if (L4D_IsPlayerStaggering(client) || GetEntityMoveType(client) != MOVETYPE_WALK
		|| GetEntProp(client, Prop_Data, "m_nWaterLevel") > 1) {
		AIPathMovement_Reset(client);
	}

	// BehaviorMoveTo 无法被 actions.ext 捕获, 因此从始终执行的 RunCmd 维护 BOT_CMD_MOVE 的目标坐标
	maintainEvadeMoveCommand(client);

	// 梯子上清除攻击/跳/蹲输入后必须以 Plugin_Changed 返回, 否则按键修改会被丢弃
	static bool ladderButtonsChanged;
	ladderButtonsChanged = false;
	if (GetEntityMoveType(client) == MOVETYPE_LADDER) {
		if (buttons & (IN_ATTACK | IN_JUMP | IN_DUCK))
			ladderButtonsChanged = true;
		buttons &= ~(IN_ATTACK | IN_JUMP | IN_DUCK);
	}

	static int ability;
	ability = getChargeAbilityEnt(client);
	if (!IsValidEdict(ability))
		return ladderButtonsChanged ? Plugin_Changed : Plugin_Continue;
	static bool isCharging;
	isCharging = view_as<bool>(GetEntProp(ability, Prop_Send, "m_isCharging"));
	if (isCharging && g_AiChargers[client].m_bChargeDelayed) {
		g_AiChargers[client].m_bChargeDelayed = false;
		g_AiChargers[client].m_flChargeDelayedUntil = 0.0;
	}

	// 所有状态统一让出原生冲锋、控人及撞停硬直；不能让 Bait 走位或空中修正绕过保护。
	if (isChargerInNativeMotion(client)) {
		AIPathMovement_Reset(client);
		AIPathMovement_ResetHopChain(client);
		g_AiChargers[client].m_bChargeDelayed = false;
		g_AiChargers[client].m_flChargeDelayedUntil = 0.0;
		g_AiChargers[client].m_BhopType = BhopType_None;
		g_AiChargers[client].m_AirStrafe.init();
		ZeroVector(g_AiChargers[client].m_vecAirCorrGoal);
		g_AiChargers[client].m_flLastHopSpeed = 0.0;
		g_AiChargers[client].m_bBhopBeforeCharge = false;
		g_AiChargers[client].m_flFinalBhopStartTime = 0.0;
		return ladderButtonsChanged ? Plugin_Changed : Plugin_Continue;
	}
	
	static int target;
	target = getChargerTarget(client);
	// 选靶和起冲可能相隔多帧。已冲出的碰撞由上面的原生分支处理。
	int betterTarget = g_AiChargers[client].m_iBetterTarget > 0 ? GetClientOfUserId(g_AiChargers[client].m_iBetterTarget) : 0;
	bool pinned = IsClientPinned(target);
	if (pinned || (betterTarget > 0 && betterTarget != target && IsClientPinned(betterTarget))) {
		if (pinned) {
			if (AnneTarget_GetVictimOrDefault(client, 0) == target)
				SITL_CommitVictim(client, 0);
			if (GetClientOfUserId(g_AiChargers[client].m_iTarget) == target)
				g_AiChargers[client].m_iTarget = 0;
		}
		g_AiChargers[client].m_iBetterTarget = 0;
		g_ChargerStateContext[client].transitionTo(CH_STATE_APPROACH);
		buttons &= ~IN_ATTACK;
		return Plugin_Changed;
	}
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target)) {
		if ((buttons & IN_ATTACK) != 0) {
			buttons &= ~IN_ATTACK;
			return Plugin_Changed;
		}
		return ladderButtonsChanged ? Plugin_Changed : Plugin_Continue;
	}

	if (g_ChargerStateContext[client].userId != GetClientUserId(client)) {
		g_AiChargers[client].init();
		AIPathMovement_Reset(client);
		AIPathMovement_ResetHopChain(client);
		clearPathSnapshot(client);
		// 目标变化, 重置状态
		g_ChargerStateContext[client].init(client);
		g_ChargerStateContext[client].transitionTo(CH_STATE_APPROACH);
	}

	// 门会挡住目标视野, 必须先处理, 避免状态机清掉挥拳或继续向门连跳。
	if (tryClawBlockingDoor(client, buttons, vel, angles))
		return Plugin_Changed;

	// 执行当前状态的每帧行为更新操作
	static Action stateResult;
	stateResult = g_ChargerStateContext[client].update(buttons, vel, angles);
	// 空中兜底剥离原生 IN_ATTACK，避免任一状态切换空窗在离地帧触发冲锋；
	// 音理档 (ai_charger3_air_charge 1) 仅放行 CH_STATE_CHARGING 主动发起的非爬梯空中冲锋
	if (!IsClientOnGround(client) && (buttons & IN_ATTACK) != 0
		&& (!g_cvAirCharge.BoolValue
			|| GetEntityMoveType(client) == MOVETYPE_LADDER
			|| g_ChargerStateContext[client].currentStateId != CH_STATE_CHARGING)) {
		buttons &= ~IN_ATTACK;
		stateResult = Plugin_Changed;
	}
	// 这里只接管普通追击连跳。进入 Bait / Locked / Charging 后的空中追踪由 preserveAirChargeLine 输出按键，后跳和原生技能保留自己的输入。
	if (!grounded && AIPathMovement_IsPathHopActive(client) && !(buttons & (IN_ATTACK | IN_ATTACK2))
		&& g_ChargerStateContext[client].currentStateId == CH_STATE_APPROACH && allowToBhop(client)) {
		if (applyChargerAirInput(client, buttons, vel, angles))
			stateResult = Plugin_Changed;
	}
	else if (!grounded && !groundedOnLadder && (buttons & IN_JUMP)) {
		buttons &= ~IN_JUMP;
		stateResult = Plugin_Changed;
	}
	if (ladderButtonsChanged && stateResult == Plugin_Continue)
		stateResult = Plugin_Changed;
	return stateResult;
}

bool tryClawBlockingDoor(int client, int& buttons, float vel[3], float angles[3]) {
	if (GetEntityMoveType(client) == MOVETYPE_LADDER || !IsClientOnGround(client) ||
		isChargerCharging(client) || IsPinningSurvivor(client) ||
		IsValidSurvivor(L4D2_GetQueuedPummelVictim(client)) || L4D_IsPlayerStaggering(client))
		return false;

	float velocity[3];
	GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", velocity);
	// 只在低速受阻时探测, 正常跑动不增加射线也不打断攻击。
	if (getVectorLength2D(velocity) > 50.0)
		return false;

	float eye[3], direction[3], right[3], flatAngles[3], end[3];
	GetClientEyePosition(client, eye);
	flatAngles[1] = angles[1];
	GetAngleVectors(flatAngles, direction, right, NULL_VECTOR);
	float moveSpeed = getVectorLength2D(vel);
	// 优先探测原生寻路的移动方向；原地停住时回退到面朝方向。
	if (moveSpeed > 1.0) {
		ScaleVector(direction, vel[0]);
		ScaleVector(right, vel[1]);
		AddVectors(direction, right, direction);
		NormalizeVector(direction, direction);
	}
	end = direction;
	ScaleVector(end, getChargerClawRange());
	AddVectors(eye, end, end);

	// 保留墙、玩家及其他实体的遮挡, 只检查拳头射程内首先碰到的实体。
	Handle trace = TR_TraceRayFilterEx(eye, end, MASK_SHOT, RayType_EndPoint, chargerDoorTraceFilter, client);
	int door = TR_DidHit(trace) ? TR_GetEntityIndex(trace) : -1;
	delete trace;
	if (door <= MaxClients || !IsValidEntity(door))
		return false;

	char className[64];
	GetEntityClassname(door, className, sizeof(className));
	if (strcmp(className, "prop_door_rotating") != 0 ||
		(L4D_GetDoorFlag(door) & DOOR_FLAG_UNBREAKABLE))
		return false;

	// 用正常挥拳打门, 不直接伤害/删除实体, 也不干预安全门。
	g_ChargerStateContext[client].transitionTo(CH_STATE_APPROACH);
	AIPathMovement_Reset(client);
	GetVectorAngles(direction, angles);
	TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);
	if (moveSpeed > 1.0) {
		// 视角转向寻路方向后以离散满速前进键保持移动方向。
		vel[0] = AI_PATH_MOVEMENT_KEY_SPEED;
		vel[1] = 0.0;
		setForwardBhopInput(buttons, false);
	}
	buttons &= ~(IN_ATTACK | IN_JUMP | IN_DUCK);
	buttons |= IN_ATTACK2;
	setChargerAbilityCooldown(client, 1.0);
	return true;
}

bool chargerDoorTraceFilter(int entity, int contentsMask, any client) {
	return entity != client;
}

void resetChargerClientState(int client) {
	if (client < 1 || client > MaxClients)
		return;

	g_AiChargers[client].init();
	g_hChargerBaitAction[client] = INVALID_ACTION;
	g_ChargerStateContext[client].reset();
	clearBaitTargetBlacklist(client);
	clearChargerForcedTarget(client);
	clearCachedPath(client);
	resetChargerVisibilityMemo(client);
	resetChargerWatchLatch(client);
	AIPathMovement_Reset(client);
	AIPathMovement_ResetHopChain(client);
	AIWatch_ResetAttacker(client);
}

void resetAllChargerClients() {
	for (int client = 1; client <= MaxClients; client++) {
		resetChargerClientState(client);
	}
}

public void OnClientDisconnect(int client) {
	resetChargerClientState(client);
}

void evtRoundStart(Event event, const char[] name, bool dontBroadcast) {
	resetAllChargerClients();
	AITargetVel_ResetAll();
	AIWatch_ResetAll();
}

void evtRoundEnd(Event event, const char[] name, bool dontBroadcast) {

}

void evtPlayerDeath(Event event, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client >= 1 && client <= MaxClients)
		resetChargerClientState(client);
}

void evtPlayerJump(Event event, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (isAiCharger(client))
		AIPathMovement_OnPlayerJump(client);
}

void evtPlayerSpawn(Event event, const char[] name, bool dontBroadcast) {
	static int client;
	client = GetClientOfUserId(event.GetInt("userid"));
	if (client < 1 || client > MaxClients)
		return;

	g_hChargerBaitAction[client] = INVALID_ACTION;
	if (!isAiCharger(client)) {
		resetChargerClientState(client);
		return;
	}
	
	// 新的 charger, 重置状态
	g_AiChargers[client].init();
	clearBaitTargetBlacklist(client);
	clearChargerForcedTarget(client);
	AIPathMovement_Reset(client);
	AIPathMovement_ResetHopChain(client);
	clearPathSnapshot(client);
	AIWatch_ResetAttacker(client);
	g_ChargerStateContext[client].init(client);
	g_ChargerStateContext[client].transitionTo(CH_STATE_APPROACH);
}

void evtAbilityUse(Event event, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (!isAiCharger(client))
		return;

	char abilityName[32];
	event.GetString("ability", abilityName, sizeof(abilityName));
	if (strcmp(abilityName, "ability_charge", false) == 0) {
		g_AiChargers[client].m_bChargeDelayed = false;
		g_AiChargers[client].m_flChargeDelayedUntil = 0.0;
	}
}

public void OnMapStart() {
	GetVectorShowSprite();
	resetChargerClawRangeCache();
	AITargetVel_ResetAll();
	AIWatch_ResetAll();
}

public void OnGameFrame() {
	if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
	    || GetFeatureStatus(FeatureType_Native, "AnneAI_GetTargetVelocity") != FeatureStatus_Available)
		AITargetVel_Tick();
}

public void OnMapEnd() {
	resetChargerClawRangeCache();
	resetAllChargerClients();
	AITargetVel_ResetAll();
	AIWatch_ResetAll();
}

public Action L4D2_OnChooseVictim(int client, int &curTarget) {
	if (!isAiCharger(client))
		return Plugin_Continue;

	// 近战僵持无解时登记的强制目标, 优先于常规选目标逻辑落实一次
	int forcedTarget = getChargerForcedTarget(client);
	if (forcedTarget > 0 && !SITL_TargetCapBlocks(client, forcedTarget))
	{
		clearChargerForcedTarget(client);
		g_AiChargers[client].m_iTarget = GetClientUserId(forcedTarget);
		curTarget = forcedTarget;
		SITL_CommitVictim(client, forcedTarget);
		return Plugin_Changed;
	}

	int selected = selectLegacyCompatibleTarget(client, curTarget);
	// 新目标已达到控制类锁定上限时放弃改写，保持引擎/底层分配结果
	if (selected > 0 && selected != curTarget && SITL_TargetCapBlocks(client, selected))
		selected = 0;
	if (selected > 0 && selected != curTarget)
	{
		curTarget = selected;
		g_AiChargers[client].m_iTarget = GetClientUserId(selected);
		SITL_CommitVictim(client, selected);
		return Plugin_Changed;
	}

	if (IsValidSurvivor(curTarget) && IsPlayerAlive(curTarget))
		g_AiChargers[client].m_iTarget = GetClientUserId(curTarget);
	return Plugin_Continue;
}

bool isLegacyTargetCandidate(int client, int target, const float origin[3], float &distance)
{
	if (target == client || !IsValidSurvivor(target) || !IsPlayerAlive(target))
		return false;
	if (IsClientIncapped(target) || IsClientHanging(target) || IsClientPinned(target))
		return false;
	// 刚因为近战僵持放弃过的目标, 冷却期内不要立刻再选回来
	if (isBaitTargetBlacklisted(client, target))
		return false;

	float targetPos[3];
	GetClientAbsOrigin(target, targetPos);
	distance = GetVectorDistance(origin, targetPos);
	return distance >= g_fLegacyExtraTargetMin && distance <= g_fLegacyExtraTargetMax;
}

int selectLegacyCompatibleTarget(int client, int currentTarget)
{
	if (!g_cvLegacyTarget || g_cvLegacyTarget.IntValue <= 1)
	{
		if (IsValidSurvivor(currentTarget) && IsPlayerAlive(currentTarget) && !IsClientPinned(currentTarget) && !isBaitTargetBlacklisted(client, currentTarget))
			return currentTarget;
		// 黑名单只是偏好, getClosestSurvivorAndValid 不看黑名单, 保证极端情况下不会没有目标
		return getClosestSurvivorAndValid(client);
	}

	float origin[3];
	GetClientAbsOrigin(client, origin);

	int bestTarget = -1;
	float bestDistance = 999999.0;
	float bestScore = 999999999.0;
	int mode = g_cvLegacyTarget.IntValue;

	for (int i = 1; i <= MaxClients; i++)
	{
		float distance;
		if (!isLegacyTargetCandidate(client, i, origin, distance))
			continue;

		if (mode == 2)
		{
			if (distance < bestDistance)
			{
				bestDistance = distance;
				bestTarget = i;
			}
			continue;
		}

		float candidatePos[3];
		GetClientAbsOrigin(i, candidatePos);
		float crowdScore = 0.0;
		for (int j = 1; j <= MaxClients; j++)
		{
			if (j == client || !IsValidSurvivor(j) || !IsPlayerAlive(j))
				continue;

			float survivorPos[3];
			GetClientAbsOrigin(j, survivorPos);
			crowdScore += GetVectorDistance(candidatePos, survivorPos, true);
		}

		if (crowdScore < bestScore)
		{
			bestScore = crowdScore;
			bestTarget = i;
		}
	}

	if (bestTarget > 0)
		return bestTarget;
	if (IsValidSurvivor(currentTarget) && IsPlayerAlive(currentTarget) && !IsClientPinned(currentTarget) && !isBaitTargetBlacklisted(client, currentTarget))
		return currentTarget;
	return getClosestSurvivorAndValid(client);
}

// PathFollower::Update 首次执行晚于 OnPlayerRunCmd, 并且频率大概是 OnPlayerRunCmd 的 1/3
public void AnneNextBot_OnChargerPathSnapshotUpdated(int client) {
		if (!isAiCharger(client))
			return;

		if (g_AiChargers[client].m_bPathInvalidatePending) {
			g_AiChargers[client].m_bPathInvalidatePending = false;
			AnneNextBot_InvalidatePath(client);
			clearCachedPath(client);
			return;
		}

		int count, currentIndex;
		bool complete;
		float age;
		if (!AnneNextBot_GetPathSnapshotInfo(client, count, currentIndex, complete, age) ||
			currentIndex < 0 || currentIndex >= count) {
			clearCachedPath(client);
			return;
		}

		PathSegment curSegment;
		if (!constructPathSegmentFromSnapshot(client, currentIndex, curSegment)) {
			clearCachedPath(client);
			return;
		}
		g_AiChargers[client].m_PathSegment = curSegment;

		// 检查落后的 m_goal；无法在剩余路径中重新定位时，无效化旧路径并等待原生 Action 重新寻路。
		if (!checkGoalIsBehind(client, currentIndex))
			return;

		if (!capturePathSnapshot(client))
			clearCachedPath(client);
}

bool checkGoalIsBehind(int client, int currentIndex) {
		if (!isAiCharger(client))
			return false;

		PathSegment curSeg;
		curSeg = g_AiChargers[client].m_PathSegment;
		if (!curSeg.m_pNavArea)
			return false;

	Address pLastKnownArea = L4D_GetLastKnownArea(client);
	if (!pLastKnownArea) {
		static float pos[3];
		GetClientAbsOrigin(client, pos);
		pos[2] += 20.0;
		pLastKnownArea = view_as<Address>(L4D_GetNearestNavArea(pos, _, _, true, true, TEAM_INFECTED));

			if (!pLastKnownArea) {
				log.error("[CheckGoalIsBehind]: Failed to get client %N's LastKnownArea or nearest NavArea", client);
				return true;
			}
		}

		int count, refreshedCurrent;
		bool complete;
		float age;
		if (!AnneNextBot_GetPathSnapshotInfo(client, count, refreshedCurrent, complete, age))
			return false;
		if (refreshedCurrent != currentIndex)
			currentIndex = refreshedCurrent;

		PathSegment segment;
		for (int index = 0; index <= currentIndex && index < count; index++) {
			if (constructPathSegmentFromSnapshot(client, index, segment) && segment.m_pNavArea == pLastKnownArea)
				return true;
		}

		int matchedIndex = -1;
		for (int index = currentIndex + 1; index < count; index++) {
			if (constructPathSegmentFromSnapshot(client, index, segment) && segment.m_pNavArea == pLastKnownArea) {
				matchedIndex = index;
				break;
			}
		}

		if (matchedIndex >= 0 && AnneNextBot_SetPathGoal(client, matchedIndex)) {
			// 进入匹配 NavArea 不代表已经越过该 Segment 的 GoalPos, 因此不再额外跳到 NextSegment
			// 重新找到了新的 CurrentGoal, 重置空中速度修正坐标
			ZeroVector(g_AiChargers[client].m_vecAirCorrGoal);
			AIPathMovement_Reset(client);
			g_AiChargers[client].m_AirStrafe.init();

			log.debugAll("[CheckGoalIsBehind]: Advanced Charger %N goal after matching future NavArea %d", client, L4D_GetNavAreaID(pLastKnownArea));
			return true;
		}

	/*
	* 如果 LastKnownArea 无法匹配当前 Path 上任何一个节点, 说明 Charger 已经脱离该 Path, 此时需要使旧的 Path 无效化
	* 然后通过 ChargerAttack::Update 这个 Action 重新构造一条新的 Path
	*/
		AnneNextBot_InvalidatePath(client);

	clearCachedPath(client);
	ZeroVector(g_AiChargers[client].m_vecAirCorrGoal);
	AIPathMovement_Reset(client);
	g_AiChargers[client].m_AirStrafe.init();
	g_AiChargers[client].m_BhopType = BhopType_None;

		log.debugAll("[CheckGoalIsBehind]: Invalidated Charger %N path because LastKnownArea %d is absent from the remaining path", client, L4D_GetNavAreaID(pLastKnownArea));
		return false;
}

/**
* 将生还者当前位置解析为适合 BOT_CMD_MOVE 的 Nav 目的地。
* 目标可能站在箱子或处于空中, 因此优先使用当前位置附近的 NavArea,
* LastKnownArea 只作为最后回退, 避免传送后继续使用旧区域。
*/
stock bool getEvadeMoveDestination(int target, float movePos[3]) {
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
		return false;

	static float targetPos[3], navQueryPos[3];
	GetClientAbsOrigin(target, targetPos);

	static Address targetNavArea;
	targetNavArea = L4D2Direct_GetTerrorNavArea(targetPos);

	if (!targetNavArea) {
		navQueryPos = targetPos;
		navQueryPos[2] += 20.0;
		targetNavArea = L4D_GetNearestNavArea(navQueryPos, _, false, true, true, TEAM_SURVIVOR);
	}

	if (!targetNavArea)
		targetNavArea = L4D_GetLastKnownArea(target);

	if (!targetNavArea)
		return false;

	L4D_GetNavAreaCenter(targetNavArea, movePos);
	return true;
}

stock void clearEvadeMoveCommandTracking(int client) {
	g_AiChargers[client].m_bEvadeMoveCommandActive = false;
	g_AiChargers[client].m_bEvadeMoveCommandPending = false;
	g_AiChargers[client].m_flLastEvadeMoveToCheckTime = 0.0;
	ZeroVector(g_AiChargers[client].m_vecEvadeMoveToPos);
}

stock void stopEvadeMoveCommand(int client, const char[] reason) {
	static bool accepted;
	accepted = L4D2_CommandABot(client, 0, BOT_CMD_RESET);

	log.debugAll("[EvadeMoveCommand]: Reset Charger %N command, accepted: %d, reason: %s", client, accepted, reason);
	clearEvadeMoveCommandTracking(client);
}

/**
* actions.ext 无法观察 CommandABot 创建的 BehaviorMoveTo, 因此由 RunCmd 定时维护命令
* 目标 Nav 目的地变化后只 RESET 旧的 CommandABot MOVE 命令; ChargerEvade 恢复时负责读取新坐标并重新下发 MOVE
*/
stock void maintainEvadeMoveCommand(int client) {
	if (!g_AiChargers[client].m_bEvadeMoveCommandActive)
		return;

	if (isChargerActionBaitEnabled()) {
		stopEvadeMoveCommand(client, "switched to AnneChargerBait");
		return;
	}

	if (!g_cvAntiRetreat.BoolValue) {
		stopEvadeMoveCommand(client, "anti-retreat disabled");
		return;
	}

	if (isChargerInNativeMotion(client)) {
		stopEvadeMoveCommand(client, "charging, pinning or staggering");
		return;
	}

	static int target;
	target = getChargerTarget(client);
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target)) {
		stopEvadeMoveCommand(client, "target invalid");
		return;
	}

	/*
	* 检查旧的目标位置是否仍然有效, 目标移动超过 EVADE_MOVETO_REFRESH_MIN_DIST 时, 下达 BOT_CMD_RESET 恢复 Charger 原生行为
	* 如果 ChargerEvade 继续生效, 那么会尝试获取新的目标位置, 下达 BOT_CMD_MOVE 命令
	*/
	static float now;
	now = GetEngineTime();
	if (now - g_AiChargers[client].m_flLastEvadeMoveToCheckTime < g_cvEvadeMoveToRefreshInterval.FloatValue)
		return;

	g_AiChargers[client].m_flLastEvadeMoveToCheckTime = now;

	static float newMovePos[3];
	if (!getEvadeMoveDestination(target, newMovePos)) {
		log.debugAll("[EvadeMoveCommand]: Failed to resolve target %N's current move destination", target);
		return;
	}

	static float movedDist;
	movedDist = GetVectorDistance(g_AiChargers[client].m_vecEvadeMoveToPos, newMovePos);
	if (movedDist < EVADE_MOVETO_REFRESH_MIN_DIST)
		return;

	/*
	* 不在这里更新旧坐标或清除 active 标记。若 RESET 未生效, 下一周期仍会重试
	* 若 RESET 生效, 恢复的 ChargerEvade 会重新下发 MOVE 并写入新坐标
	*/
	static bool accepted;
	accepted = L4D2_CommandABot(client, 0, BOT_CMD_RESET);
	log.debugAll("[EvadeMoveCommand]: Target %N destination moved %.2f units, reset Charger %N command, accepted: %d",
		target, movedDist, client, accepted);
}

// ============================================================
// Action Extension
// ============================================================
public void OnActionCreated(BehaviorAction action, int actor, const char[] name) {
	if (action == INVALID_ACTION || !isAiCharger(actor))
		return;

	if (strcmp(name, ACT_NAME_CHARGER_ATTACK, false) == 0) {
		action.OnUpdate = chargerAttack_OnUpdate;
	}
	if (strcmp(name, ACT_NAME_CHARGER_EVADE, false) == 0) {
		action.OnUpdate = chargerEvade_OnUpdate;
		action.OnEnd = chargerEvade_OnEnd;
	}
	// 防止 charger 刷新距离生还者很近时, 游戏强制冲撞, 但是 APPROACH STATE 同时将 Charger 能力就绪时间设置为 1 秒后, 导致 Charger 原地卡住
	if (strcmp(name, ACT_NAME_CHARGE_AT_VICTIM, false) == 0) {
		action.OnUpdate = chargerChargeAtVictim_OnUpdate;
	}
}

public void OnActionDestroyed(BehaviorAction action, int actor, const char[] name) {
	if (action == INVALID_ACTION)
		return;
	if (actor >= 1 && actor <= MaxClients) {
		if (g_hChargerBaitAction[actor] == action) {
			g_hChargerBaitAction[actor] = INVALID_ACTION;
			clearChargerActionBaitState(actor);
		}
		return;
	}
	for (int i = 1; i <= MaxClients; i++) {
		if (g_hChargerBaitAction[i] == action) {
			g_hChargerBaitAction[i] = INVALID_ACTION;
			clearChargerActionBaitState(i);
		}
	}
}

BehaviorAction createAnneChargerBaitAction() {
	BehaviorAction sub = ActionsManager.Create(ACT_NAME_ANNE_CHARGER_BAIT);
	if (sub == INVALID_ACTION)
		return INVALID_ACTION;

	sub.OnStart = anneChargerBait_OnStart;
	sub.Update = anneChargerBait_OnUpdate;
	sub.OnEnd = anneChargerBait_OnEnd;
	sub.OnShoved = anneChargerBait_OnShoved;
	sub.OnStuck = anneChargerBait_OnStuck;
	return sub;
}

Action chargerAttack_OnUpdate(BehaviorAction action, int actor, float interval, ActionResult result) {
	if (!isAiCharger(actor))
		return Plugin_Continue;
	if (!isChargerActionBaitEnabled())
		return Plugin_Continue;
	if (g_hChargerBaitAction[actor] != INVALID_ACTION)
		return Plugin_Continue;
	if (!g_AiChargers[actor].m_bActionBaitWanted || g_AiChargers[actor].m_eActionBaitMode != CHARGER_ACTION_BAIT_MOVE)
		return Plugin_Continue;

	if (g_ChargerStateContext[actor].currentStateId != CH_STATE_BAIT
		|| GetGameTime() > g_AiChargers[actor].m_flActionBaitValidUntil
		|| isChargerInNativeMotion(actor)
		|| GetEntityMoveType(actor) == MOVETYPE_LADDER) {
		g_AiChargers[actor].m_bActionBaitWanted = false;
		return Plugin_Continue;
	}

	g_AiChargers[actor].m_bActionBaitWanted = false;
	BehaviorAction sub = createAnneChargerBaitAction();
	if (sub == INVALID_ACTION)
		return Plugin_Continue;

	return action.SuspendFor(sub, "AnneChargerBait melee move");
}

Action chargerEvade_OnUpdate(BehaviorAction action, int actor, float interval, ActionResult result) {
	if (!isAiCharger(actor)) {
		return Plugin_Continue;
	}

	if (!g_cvAntiRetreat.BoolValue) {
		clearEvadeMoveCommandTracking(actor);
		return Plugin_Continue;
	}
	// 撞停准备控人的时候有时候会触发 Evade 行为
	if (isChargerInNativeMotion(actor)) {
		return Plugin_Continue;
	}

	// 开启 ai_charger3_action_bait 时，直接用原生子状态机 AnneChargerBait (ILocomotion::Approach) 追击，
	// 取代易挂死的 L4D2_CommandABot(BOT_CMD_MOVE) 及其 RunCmd 看门狗
	if (isChargerActionBaitEnabled()) {
		if (g_hChargerBaitAction[actor] != INVALID_ACTION
			|| isChargeAbilityReady(actor)
			|| GetEntityMoveType(actor) == MOVETYPE_LADDER
			|| GetEngineTime() < g_AiChargers[actor].m_flActionEvadeRetryAt) {
			return Plugin_Continue;
		}
		int chaseTarget = getChargerTarget(actor);
		if (!IsValidSurvivor(chaseTarget) || !IsPlayerAlive(chaseTarget))
			return Plugin_Continue;

		float selfPos[3];
		GetClientAbsOrigin(actor, selfPos);
		g_AiChargers[actor].m_eActionBaitMode = CHARGER_ACTION_EVADE_CHASE;
		g_AiChargers[actor].m_bActionBaitWanted = false;
		g_AiChargers[actor].m_bActionBaitHold = false;
		g_AiChargers[actor].m_flActionEvadeProgressTime = GetEngineTime();
		g_AiChargers[actor].m_vecActionEvadeProgressPos = selfPos;
		g_AiChargers[actor].m_pActionEvadeLastArea = Address_Null;
		g_AiChargers[actor].m_pActionEvadeCurArea = Address_Null;

		BehaviorAction sub = createAnneChargerBaitAction();
		if (sub != INVALID_ACTION)
			return action.SuspendFor(sub, "AnneChargerBait evade chase");

		clearChargerActionBaitState(actor);
		return Plugin_Continue;
	}

	if (g_AiChargers[actor].m_bEvadeMoveCommandActive || g_AiChargers[actor].m_bEvadeMoveCommandPending)
		return Plugin_Continue;

	static int target;
	target = getChargerTarget(actor);
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target)) {
		return Plugin_Continue;
	}
	
	static float movePos[3];
	if (!getEvadeMoveDestination(target, movePos)) {
		log.debugAll("[ChargerEvadeOnUpdate]: Failed to resolve target %N's move destination", target);
		return Plugin_Continue;
	}

	/* static float movePos_cpy[3];
	movePos_cpy = movePos;
	movePos_cpy[2] += 200.0;
	ShowPos(COLOR_GREEN, movePos, movePos_cpy); */

	g_AiChargers[actor].m_vecEvadeMoveToPos = movePos;
	g_AiChargers[actor].m_flLastEvadeMoveToCheckTime = GetEngineTime();
	g_AiChargers[actor].m_bEvadeMoveCommandPending = true;

	// CommandABot 会同步重组 NextBot 行为树，不能在 actions.ext 的 OnUpdate 传播栈内执行。
	RequestFrame(issueEvadeMoveCommandNextFrame, GetClientUserId(actor));
	return Plugin_Continue;
}

Action anneChargerBait_OnStart(BehaviorAction action, int actor, BehaviorAction priorAction, ActionResult result) {
	if (!isAiCharger(actor) || !isChargerActionBaitEnabled())
	{
		// 句柄尚未登记，OnEnd/OnActionDestroyed 的句柄比对不会命中，这里直接复位追击/诱骗模式残留。
		if (actor >= 1 && actor <= MaxClients)
			clearChargerActionBaitState(actor);
		return action.Done("invalid start");
	}

	g_hChargerBaitAction[actor] = action;
	return action.Continue();
}

Action anneChargerBait_OnUpdate(BehaviorAction action, int actor, float interval, ActionResult result) {
	if (!isAiCharger(actor))
		return action.Done("invalid actor");
	if (!isChargerActionBaitEnabled())
		return action.Done("disabled");
	if (isChargerInNativeMotion(actor) || GetEntityMoveType(actor) == MOVETYPE_LADDER)
		return action.Done("native motion or ladder");

	Address loco = chargerGetLocomotionInterface(actor);
	if (loco == Address_Null)
		return action.Done("no locomotion");

	ChargerActionBaitMode mode = g_AiChargers[actor].m_eActionBaitMode;
	if (mode == CHARGER_ACTION_BAIT_MOVE) {
		if (g_ChargerStateContext[actor].currentStateId != CH_STATE_BAIT
			|| GetGameTime() > g_AiChargers[actor].m_flActionBaitValidUntil) {
			return action.Done("bait move ended");
		}
		chargerLocoFaceTowards(loco, g_AiChargers[actor].m_vecActionBaitFace);
		if (!g_AiChargers[actor].m_bActionBaitHold && g_AiChargers[actor].m_flActionBaitWeight > 0.01) {
			chargerLocoApproach(loco, g_AiChargers[actor].m_vecActionBaitGoal, g_AiChargers[actor].m_flActionBaitWeight);
		}
		return action.Continue();
	}

	if (mode == CHARGER_ACTION_EVADE_CHASE) {
		if (!g_cvAntiRetreat.BoolValue)
			return action.Done("anti-retreat disabled");
		if (isChargeAbilityReady(actor))
			return action.Done("charge ready");

		int target = getChargerTarget(actor);
		if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
			return action.Done("target invalid");

		float selfPos[3], targetPos[3], goalPos[3];
		GetClientAbsOrigin(actor, selfPos);
		GetClientAbsOrigin(target, targetPos);

		float nowEngine = GetEngineTime();
		if (GetVectorDistance(selfPos, g_AiChargers[actor].m_vecActionEvadeProgressPos) >= ACTION_EVADE_STALL_DIST) {
			g_AiChargers[actor].m_flActionEvadeProgressTime = nowEngine;
			g_AiChargers[actor].m_vecActionEvadeProgressPos = selfPos;
		} else if (nowEngine - g_AiChargers[actor].m_flActionEvadeProgressTime >= ACTION_EVADE_STALL_TIME) {
			g_AiChargers[actor].m_flActionEvadeRetryAt = nowEngine + 1.0;
			return action.Done("evade chase stalled");
		}

		if (!resolveChargerEvadeApproachGoal(actor, target, goalPos))
			return action.Done("no evade goal");

		chargerLocoApproach(loco, goalPos, 1.0);
		chargerLocoFaceTowards(loco, targetPos);
		return action.Continue();
	}

	return action.Done("idle");
}

void anneChargerBait_OnEnd(BehaviorAction action, int actor, BehaviorAction nextAction, ActionResult result) {
	if (actor >= 1 && actor <= MaxClients && g_hChargerBaitAction[actor] == action) {
		g_hChargerBaitAction[actor] = INVALID_ACTION;
		clearChargerActionBaitState(actor);
	}
}

Action anneChargerBait_OnShoved(BehaviorAction action, int actor, int entity, ActionDesiredResult result) {
	// 与 OnStuck 一致：追击被推断后退避 1s，避免硬直结束瞬间立即重新挂起追击。
	if (actor >= 1 && actor <= MaxClients
		&& g_AiChargers[actor].m_eActionBaitMode == CHARGER_ACTION_EVADE_CHASE)
		g_AiChargers[actor].m_flActionEvadeRetryAt = GetEngineTime() + 1.0;
	return action.TryDone(RESULT_CRITICAL, "shoved");
}

Action anneChargerBait_OnStuck(BehaviorAction action, int actor, ActionDesiredResult result) {
	if (actor >= 1 && actor <= MaxClients) {
		if (g_AiChargers[actor].m_eActionBaitMode == CHARGER_ACTION_BAIT_MOVE)
			flipBaitOrbitDir(actor);
		else if (g_AiChargers[actor].m_eActionBaitMode == CHARGER_ACTION_EVADE_CHASE)
			g_AiChargers[actor].m_flActionEvadeRetryAt = GetEngineTime() + 1.0;
	}
	return action.TryDone(RESULT_CRITICAL, "stuck");
}

void issueEvadeMoveCommandNextFrame(any userId) {
	int actor = GetClientOfUserId(userId);
	if (!isAiCharger(actor))
		return;

	if (!g_AiChargers[actor].m_bEvadeMoveCommandPending)
		return;

	g_AiChargers[actor].m_bEvadeMoveCommandPending = false;
	if (!g_cvAntiRetreat.BoolValue || isChargerInNativeMotion(actor)) {
		clearEvadeMoveCommandTracking(actor);
		return;
	}

	int target = getChargerTarget(actor);
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target)) {
		clearEvadeMoveCommandTracking(actor);
		return;
	}

	g_AiChargers[actor].m_bEvadeMoveCommandActive = true;

	/*
	* accepted 大概率是 false, 不知道为什么, 使用 nb_debug BEHAVIOR 可以看到 BehaviorMoveTo << ChargerEvade << ChargerAttack
	* 但是 actions 拓展的 OnActionCreated 却无法捕捉到 BehaviorMoveTo 的创建, 无论是 raw action 还是验证过的有效 action 都无法捕捉
	*/
	bool accepted = L4D2_CommandABot(actor, target, BOT_CMD_MOVE, g_AiChargers[actor].m_vecEvadeMoveToPos);
	log.debugAll("[ChargerEvadeOnUpdate]: CommandABot MOVE acctpted: %d", accepted);
}

void chargerEvade_OnEnd(BehaviorAction action, int actor, BehaviorAction nextAction, ActionResult result) {
	if (!isAiCharger(actor))
		return;

	clearEvadeMoveCommandTracking(actor);
}

Action chargerChargeAtVictim_OnUpdate(BehaviorAction action, int actor, float interval, ActionResult result) {
	if (!isAiCharger(actor) || isChargerCharging(actor))
		return Plugin_Continue;

	/*
		防止 Charger 刷新后满足冲锋条件, 引擎立即让其冲锋, 但插件进入 APPROACH STATE 会设置能力延时, 导致其无法进行冲锋而在原地罚站
		既然插件接管了, 就必须在 CHARGING STATE 中手动冲锋, 其他不在 CHARGING STATE 中的冲锋都视为非法, 直接停止
	*/
	static int curState;
	curState = g_ChargerStateContext[actor].currentStateId;
	if (curState != CH_STATE_CHARGING) {
		log.debugAll("Charger (%N) try to charge, but in approach state, force stop charge", actor);
		action.Done();
		return Plugin_Changed;
	}
	return Plugin_Continue;
}
