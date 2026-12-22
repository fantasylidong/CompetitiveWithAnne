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
#undef REQUIRE_PLUGIN
#include <l4d_target_override>
#include <anne_ai_blackboard>
#define REQUIRE_PLUGIN

#define CVAR_FLAGS FCVAR_NONE
#define SMOKER_WATCH_DEBOUNCE						0.08
#define SMOKER_WATCH_STRAFE_ANGLE					65.0
#define SMOKER_COOP_WINDOW							2.5
#define SMOKER_COOP_RADIUS							450.0
// 将插件日志前缀改成自己插件的日志前缀
#define PLUGIN_PREFIX "Ai-Smoker3"

#define GAMEDATA "l4d2_ai_smoker3"
#define LOCO_GAMEDATA "l4d2_ai_charger3"
#define SIG_GET_RUN_TOP_SPEED						"CTerrorPlayer::GetRunTopSpeed"

#define ACT_NAME_TONGUE_VICTIM						"SmokerTongueVictim"
#define ACT_NAME_RETREAT							"SmokerRetreatToCover"
#define ACT_NAME_ATTACK								"SmokerAttack"
#define ACT_NAME_ANNE_COVER							"AnneSmokerCover"
#define COVER_ACTION_WANTED_TIMEOUT					0.50
#define COVER_ACTION_INJURED_RETRY_COOLDOWN			0.60

#define DEFAULT_TONGUE_RANGE						750.0
// IsVisibleToPlayer 引擎修饰位: VMT_DISREGARD_FOV(0x1) | VMT_DISREGARD_LIGHT(0x2) | VMT_DISREGARD_OBSCURED(0x4)
#define VIS_IGNORE_ALL								7
#define RETREAT_SEARCH_DIST_FAR						500.0
#define RETREAT_SEARCH_DIST_NEAR					300.0
#define RETREAT_MIN_STEP_DIST						120.0
#define RETREAT_PATH_MAX_LEN						1200.0
#define RETREAT_ARRIVE_DIST							72.0
#define RETREAT_MAX_DURATION						3.5
#define RETREAT_WANTED_TTL							4.0
#define RETREAT_STALL_TIME							0.8
#define RETREAT_STALL_DIST							48.0
#define RETREAT_RETRY_COOLDOWN						2.0
#define RETREAT_MAX_CANDS							18
#define RETREAT_MAX_PATH_CHECKS						8
#define RETREAT_SAMPLES_PER_TICK					6
#define RETREAT_EVALS_PER_TICK						1
#define RETREAT_SEARCH_TIMEOUT						0.5
#define RETREAT_SEARCH_MAX_DRIFT					150.0
#define BHOP_CHECK_FAIL_COOLDOWN					0.18
#define BHOP_CHECK_TIME_HORIZON						0.6
#define BHOP_CHECK_MIN_DIST							96.0
#define BHOP_CHECK_MAX_DIST							360.0
#define TARGET_VIS_CACHE_TTL						0.08
#define TARGET_VIS_CLOSE_CACHE_TTL					0.05
#define TARGET_VIS_CLOSE_DIST						200.0
#define MOVE_CMD_RESET_SETTLE_TIME					0.12
#define NATIVE_EXPOSED_STALL_TIME					0.9
#define NATIVE_INCAP_EXPOSE_DIST					350.0
#define CHASE_REFRESH_MIN_INTERVAL					0.5
#define CHASE_REFRESH_MOVE_DIST						40.0
#define CHASE_GOAL_ARRIVE_DIST						48.0
#define CHASE_SWITCH_TARGET_MARGIN					50.0
#define CHASE_STALL_TIME							1.0
#define CHASE_FALLBACK_MAX_DURATION					2.5
#define CHASE_ANTI_RETREAT_MAX_DURATION				6.0
#define CHASE_RETRY_COOLDOWN						0.8
#define CHASE_CLAW_RANGE							85.0
// 外围放声诱敌参数
#define SMOKER_LURE_ATTACK_DIST						320.0
#define SMOKER_LURE_INNER_DIST						450.0
#define SMOKER_LURE_OUTER_DIST						900.0
#define SMOKER_LURE_SOUND_INTERVAL					2.6
#define SMOKER_LURE_SIDE_INTERVAL					1.8

enum SmokerMoveCmdMode {
	SMOKER_CMD_NONE = 0,
	SMOKER_CMD_RETREAT,
	SMOKER_CMD_CHASE
};

enum RetreatSearchPhase {
	RETREAT_SEARCH_IDLE = 0,
	RETREAT_SEARCH_SAMPLING,
	RETREAT_SEARCH_EVALUATING
};

ConVar
	g_cvPluginName,
	g_cvEnableBhop,
	g_cvBhopImpulse,
	g_cvBhopNoVision,
	g_cvBhopMinSpeed,
	g_cvBhopMaxSpeed,
	g_cvBhopMinDist,
	g_cvBhopMaxDist,
	g_cvBhopSideMinAng,
	g_cvBhopSideMaxAng,
	g_cvAirVecModifyDegree,
	g_cvBhopNoVisionMaxAng,
	g_cvAirVecModifyMaxDegree,
	g_cvAirVecModifyInterval,
	g_cvJumpPull,
	g_cvPullBackVision,
	g_cvAntiRetreat,
	g_cvMove2NewTarInterval,
	g_cvStopSmokerWarnSnd,
	g_cvActionCover,
	g_cvLogLevel;

ConVar
	cvTongueRange;

float
	g_fTongueRange;

bool
	g_bLateLoad,
	g_bWarnSoundHooked,
	g_bSmokerLocoReady,
	g_bSmokerActionsCreateReady;

Logger log;

Handle
	g_hSdkGetRunTopSpeed,
	g_hSdkMyNextBotPointer,
	g_hSdkGetLocomotion,
	g_hSdkLocoApproach,
	g_hSdkLocoFaceTowards;

ArrayList
	g_hSmokerNavScratch;

BehaviorAction
	g_hSmokerCoverAction[MAXPLAYERS + 1] = { INVALID_ACTION, ... };

enum struct AiSmoker {
	int		m_iUserId;					// 当前槽位绑定的 userid，用于跨生命周期兜底重置
	int		m_iTarget;					// 当前目标的 userId
	bool	m_bIsMove2ChangeTar;		// 是否是无技能追击时转换目标
	float	m_flLastAirModifyTime;		// 上次防止连跳过头空中速度修正时间
	bool	m_bIsVisible2Target;		// 当前目标是否可见
	bool 	m_bToggleSide;				// 连跳时方向是否向左偏移, 若向左偏移, 则下次连跳向右偏移
	int		m_iTongueCutVictim;			// 断舌目标的 userId
	bool	m_bTongueCutCheckPending;	// 等待下一帧确认舌头是否真的被清除
	bool	m_bTongueCutRetreatWanted;	// 断舌确认后等待定身/硬直结束再下发撤离移动
	float	m_flRetreatWantedStart;		// 请求断舌撤离的时间
	SmokerMoveCmdMode m_eMoveCmdMode;	// 当前激活的 BOT_CMD_MOVE 模式
	bool	m_bFallbackChase;			// 无路可退时临时逼近挥爪（非 anti_retreat 常驻追击）
	float	m_vecMoveCmdGoal[3];		// 当前 BOT_CMD_MOVE 目标坐标
	float	m_flMoveCmdStart;			// 当前 BOT_CMD_MOVE 开始时间 (GameTime)
	float	m_flLastChaseCheckTime;		// 上次无技能追击刷新检查时间 (EngineTime)
	float	m_flMoveProgressTime;		// 上次确认发生有效位移的时间 (EngineTime)
	float	m_vecMoveProgressPos[3];	// 上次确认位移的位置
	float	m_flCooldownIdleSince;		// 原生无技能状态下的停滞计时起点 (EngineTime)
	float	m_vecCooldownIdlePos[3];	// 原生无技能状态下的停滞采样点
	float	m_flMoveCmdSettleUntil;		// BOT_CMD_RESET 后等待 NextBot Behavior::Update 消化完成的截止时间 (EngineTime)
	float	m_flNextRetreatRetryTime;	// 撤离失败/停滞后的重试退避截止时间 (EngineTime)
	float	m_flNextChaseRetryTime;		// 追击失败/停滞后的重试退避截止时间 (EngineTime)
	int		m_iVisCacheTarget;			// 目标直视缓存对应的 userId
	float	m_flVisCacheTime;			// 上次目标直视查询时间 (EngineTime)
	int		m_iClawVisCacheTarget;		// 近身挥爪直视缓存对应的 userId
	float	m_flClawVisCacheTime;		// 上次近身挥爪直视查询时间 (EngineTime)
	bool	m_bClawVisCacheResult;		// 近身挥爪直视缓存结果
	float	m_flNextBhopCheckTime;		// nextTickPosCheck 失败后的冷却截止时间 (EngineTime)
	bool	m_bCoverActionWanted;		// 等待挂起原生子状态机 AnneSmokerCover
	bool	m_bCoverActionActive;		// 原生子状态机 AnneSmokerCover 是否正在执行
	float	m_flCoverWantedAt;			// 请求挂起 AnneSmokerCover 的时间 (EngineTime)
	float	m_flCoverStartTime;			// AnneSmokerCover 启动时间 (GameTime)
	float	m_vecCoverGoal[3];			// AnneSmokerCover 掩体目标点
	Address	m_pCoverLastArea;			// AnneSmokerCover 绕障上一次经过的 NavArea
	Address	m_pCoverCurArea;			// AnneSmokerCover 当前所在 NavArea
	float	m_flLureNextSound;			// 外围诱敌下次发声时间
	float	m_flLureNextSideFlip;		// 外围诱敌下次换边时间
	int		m_iLureSide;				// 外围诱敌横向游荡方向 (-1/1)
	int		m_iLureSoundToggle;			// 外围诱敌声效轮换计数

	void initData() {
		this.m_iUserId = 0;
		this.m_iTarget = -1;
		this.m_bIsMove2ChangeTar = false;
		this.m_flLastAirModifyTime = 0.0;
		this.m_bIsVisible2Target = false;
		this.m_bToggleSide = false;
		this.m_iTongueCutVictim = 0;
		this.m_bTongueCutCheckPending = false;
		this.m_bTongueCutRetreatWanted = false;
		this.m_flRetreatWantedStart = 0.0;
		this.m_eMoveCmdMode = SMOKER_CMD_NONE;
		this.m_bFallbackChase = false;
		this.m_vecMoveCmdGoal = NULL_VECTOR;
		this.m_flMoveCmdStart = 0.0;
		this.m_flLastChaseCheckTime = 0.0;
		this.m_flMoveProgressTime = 0.0;
		this.m_vecMoveProgressPos = NULL_VECTOR;
		this.m_flCooldownIdleSince = 0.0;
		this.m_vecCooldownIdlePos = NULL_VECTOR;
		this.m_flMoveCmdSettleUntil = 0.0;
		this.m_flNextRetreatRetryTime = 0.0;
		this.m_flNextChaseRetryTime = 0.0;
		this.m_iVisCacheTarget = 0;
		this.m_flVisCacheTime = 0.0;
		this.m_iClawVisCacheTarget = 0;
		this.m_flClawVisCacheTime = 0.0;
		this.m_bClawVisCacheResult = false;
		this.m_flNextBhopCheckTime = 0.0;
		this.m_bCoverActionWanted = false;
		this.m_bCoverActionActive = false;
		this.m_flCoverWantedAt = 0.0;
		this.m_flCoverStartTime = 0.0;
		this.m_vecCoverGoal = NULL_VECTOR;
		this.m_pCoverLastArea = Address_Null;
		this.m_pCoverCurArea = Address_Null;
		this.m_flLureNextSound = 0.0;
		this.m_flLureNextSideFlip = 0.0;
		this.m_iLureSide = 1;
		this.m_iLureSoundToggle = 0;
	}
}
AiSmoker g_AiSmokers[MAXPLAYERS + 1];
bool g_bSmokerLureSoundsPrecached;

// 跨帧切片撤离搜索状态（分散 18 方向选点 + A* + 可见性，消除单帧毛刺）
RetreatSearchPhase g_eRetreatSearchPhase[MAXPLAYERS + 1];
int g_iRetreatSearchThreat[MAXPLAYERS + 1];
bool g_bRetreatSearchFallbackChase[MAXPLAYERS + 1];
float g_flRetreatSearchStartTime[MAXPLAYERS + 1];
Address g_pRetreatStartArea[MAXPLAYERS + 1];
float g_vecRetreatOrigin[MAXPLAYERS + 1][3];
float g_vecRetreatAwayAngles[MAXPLAYERS + 1][3];
float g_flRetreatCurMinSurvDist[MAXPLAYERS + 1];
float g_flRetreatCurThreatDist[MAXPLAYERS + 1];
bool g_bRetreatHasThreat[MAXPLAYERS + 1];
float g_vecRetreatThreatPos[MAXPLAYERS + 1][3];
int g_iRetreatSampleCursor[MAXPLAYERS + 1];
int g_iRetreatCandCount[MAXPLAYERS + 1];
int g_iRetreatEvalCursor[MAXPLAYERS + 1];
bool g_bRetreatFoundVisibleFallback[MAXPLAYERS + 1];
float g_vecRetreatBestVisiblePos[MAXPLAYERS + 1][3];
Address g_pRetreatCandAreas[MAXPLAYERS + 1][RETREAT_MAX_CANDS];
float g_vecRetreatCandPos[MAXPLAYERS + 1][RETREAT_MAX_CANDS][3];
float g_flRetreatCandMinSurvDist[MAXPLAYERS + 1][RETREAT_MAX_CANDS];
float g_flRetreatCandThreatDist[MAXPLAYERS + 1][RETREAT_MAX_CANDS];
float g_flRetreatCandScore[MAXPLAYERS + 1][RETREAT_MAX_CANDS];

#include "../../archive/AnneHappy/stocks.sp"

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max) {
	EngineVersion test = GetEngineVersion();
    //API
	if (test != Engine_Left4Dead && test != Engine_Left4Dead2) {
		strcopy(error, err_max, "Plugin Supports L4D(2) Only!");
		return APLRes_SilentFailure;
	}
	g_bLateLoad = late;
	MarkNativeAsOptional("L4D_NavArea_GetAdjacentAreas");
	return APLRes_Success;
}

public Plugin myinfo = 
{
	name 			= "Ai-Smoker 3.0",
	author 			= "夜羽真白",
	description 	= "Ai-Smoker 增强 3.0 版本",
	version 		= "1.0.1.8",
	url 			= "https://steamcommunity.com/id/saku_ra/"
}

public void OnPluginStart() {

	// bhop enable?
	g_cvEnableBhop = CreateConVar("ai_smoker3_bhop", "1", "是否允许Smoker进行连跳操作", CVAR_FLAGS, true, 0.0, true, 1.0);
	// Smoker can continue to bhop when he has no target survivor's sight
	g_cvBhopNoVision = CreateConVar("ai_smoker3_bhop_no_vision", "1", "是否允许无目标视野情况下进行连跳操作", CVAR_FLAGS, true, 0.0, true, 1.0);
	// used to control the speed acceleration during Smoker each jump from the ground
	g_cvBhopImpulse = CreateConVar("ai_SmokerBhopSpeed", "120", "连跳加速度", CVAR_FLAGS, true, 0.0);
	// when Smoker's speed is higher than 'ai_smoker3_bhop_min_speed', he is allowed to bhop, and his max bhop speed will not above 'ai_smoker3_bhop_max_speed'
	g_cvBhopMinSpeed = CreateConVar("ai_smoker3_bhop_min_speed", "200", "允许连跳的最小速度", CVAR_FLAGS, true, 0.0);
	g_cvBhopMaxSpeed = CreateConVar("ai_smoker3_bhop_max_speed", "1000", "连跳时的最大速度", CVAR_FLAGS, true, 0.0);
	// Smoker can bhop when he and his target are within the distance (ai_smoker3_bhop_min_dist, ai_smoker3_bhop_max_dist) 
	g_cvBhopMinDist = CreateConVar("ai_smoker3_bhop_min_dist", "75", "允许连跳的最小距离, 与目标距离小于这个值不允许连跳", CVAR_FLAGS, true, 0.0);
	g_cvBhopMaxDist = CreateConVar("ai_smoker3_bhop_max_dist", "9999", "允许连跳的最大距离, 与目标距离大于这个值时不允许连跳", CVAR_FLAGS, true, 0.0);
	// when Smoker bhop towards his target, the direction of velocity vector will deviate horizontally by [ai_smoker3_bhop_side_minang, ai_smoker3_bhop_side_maxang]
	g_cvBhopSideMinAng = CreateConVar("ai_smoker3_bhop_side_minang", "15.0", "连跳时连跳方向最小左右侧偏角度", CVAR_FLAGS, true, 0.0, true, 180.0);
	g_cvBhopSideMaxAng = CreateConVar("ai_smoker3_bhop_side_maxang", "30.0", "连跳时连跳方向最大左右侧偏角度", CVAR_FLAGS, true, 0.0, true, 180.0);
	// when Smoker has no sight of any survivors, he is allowed to bhop when his speed vector and eye angle forward vector within this degree
	g_cvBhopNoVisionMaxAng = CreateConVar("_ai_smoker3_bhop_nvis_maxang", "75.0", "无生还者视野时速度向量与视角前向向量在这个角度范围内, 允许连跳", CVAR_FLAGS, true, 0.0);
	// when the angle that Smoker's speed vector and his direction vector towards the target is within (ai_smoker3_airvec_modify_degree, ai_smoker3_airvec_modify_degree_max), when Smoker is in air, Smoker will modify the speed vector at interval: ai_smoker3_airvec_modify_interval (this will push Smoker to his target direction)
	g_cvAirVecModifyDegree = CreateConVar("ai_smoker3_airvec_modify_degree", "50.0", "在空中速度方向与自身到目标方向角度超过这个值进行速度修正", CVAR_FLAGS, true, 0.0);
	g_cvAirVecModifyMaxDegree = CreateConVar("ai_smoker3_airvec_modify_degree_max", "105.0", "在空中速度方向与自身到目标方向角度超过这个值不进行速度修正", CVAR_FLAGS, true, 0.0);
	g_cvAirVecModifyInterval = CreateConVar("ai_smoker3_airvec_modify_interval", "0.3", "空中速度修正间隔", CVAR_FLAGS, true, 0.1);
	g_cvJumpPull = CreateConVar("ai_smoker3_jump_pull", "0", "是否允许 Smoker 已在空中时主动吐舌；不额外强制起跳，原连跳逻辑照常", CVAR_FLAGS, true, 0.0, true, 1.0);
	// allow Smoker to turn it's vision to behind when he is pulling survivor
	g_cvPullBackVision = CreateConVar("ai_smoker3_pull_back_vision", "0", "是否允许Smoker拉人时视角转向背后", CVAR_FLAGS, true, 0.0, true, 1.0);

	// prevent smoker from retreating to cover when he has no ability?
	g_cvAntiRetreat = CreateConVar("ai_smoker3_anti_retreat", "0", "是否防止Smoker无技能时逃跑 (将无技能逃跑改为追击)", CVAR_FLAGS, true, 0.0, true, 1.0);
	// when move to target and has no ability, the time interval for detecting the nearest survivor and changing targets (it is recommended not to be less than 0.5, otherwise it will cause Smoker movement lagging)
	g_cvMove2NewTarInterval = CreateConVar("ai_smoker3_move2_newtar_interval", "1.0", "无技能追击时, 检测距离最近的生还者并更换目标的时间间隔 (建议不要小于 0.5 否则会导致Smoker移动卡顿)", CVAR_FLAGS, true, 0.0);

	// stop the warning sound effect when Smoker is about to fire his tongue?
	g_cvStopSmokerWarnSnd = CreateConVar("ai_smoker3_stop_warn_snd", "0", "是否停止Smoker准备吐舌时发出的警告音效", CVAR_FLAGS, true, 0.0, true, 1.0);
	g_cvActionCover = CreateConVar("ai_smoker3_action_cover", "1", "是否使用原生 Actions 子状态机 AnneSmokerCover (ILocomotion::Approach) 替代掩体撤离 BOT_CMD_MOVE", CVAR_FLAGS, true, 0.0, true, 1.0);

	// 将插件名称改成自己插件名称
	g_cvPluginName = CreateConVar("ai_smoker3_plugin_name", "ai_smoker3");

	char cvName[64];
	g_cvPluginName.GetString(cvName, sizeof(cvName));
	FormatEx(cvName, sizeof(cvName), "%s_log_level", cvName);
	g_cvLogLevel = CreateConVar(cvName, "32", "日志记录级别, 1=关闭, 2=控制台输出, 4=log文件输出, 8=聊天框输出, 16=服务器控制台输出, 32=error文件输出, 数字相加", CVAR_FLAGS);

	HookEvent("round_start", evtRoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_spawn", evtPlayerSpawn);
	HookEvent("player_death", evtPlayerDeath);
	HookEvent("tongue_pull_stopped", evtTonguePullStopped);
	HookEvent("tongue_release", evtTongueRelease);

	log = new Logger(PLUGIN_PREFIX, g_cvLogLevel.IntValue);
	g_hSmokerNavScratch = new ArrayList();

	// 按需挂载声音 Hook，避免未启用时每次全服音效触发回调
	g_cvStopSmokerWarnSnd.AddChangeHook(cvStopSmokerWarnSndChangeHook);
	syncWarnSoundHook();

	if (g_bLateLoad) {
		for (int i = 1; i <= MaxClients; i++) {
			g_AiSmokers[i].initData();
			g_hSmokerCoverAction[i] = INVALID_ACTION;
			resetRetreatSearch(i);
			if (isAiSmoker(i))
				g_AiSmokers[i].m_iUserId = GetClientUserId(i);
		}
	}

}

public void OnAllPluginsLoaded() {
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "gamedata/%s.txt", GAMEDATA);
	if (!FileExists(path))
		SetFailState("Mising required gamedata file: %s.", path);

	GameData hGamedata = new GameData(GAMEDATA);
	if (!hGamedata)
		SetFailState("Failed to load %s gamedata.", GAMEDATA);

	// ============================================================
	// Read SDK function 'CTerrorPlayer::GetRunTopSpeed'
	// ============================================================
	StartPrepSDKCall(SDKCall_Entity);
	PrepSDKCall_SetFromConf(hGamedata, SDKConf_Signature, SIG_GET_RUN_TOP_SPEED);
	PrepSDKCall_SetReturnInfo(SDKType_Float, SDKPass_Plain);
	g_hSdkGetRunTopSpeed = EndPrepSDKCall();
	if (!g_hSdkGetRunTopSpeed)
		SetFailState("Failed to find signature: %s in gamedata file: %s.", SIG_GET_RUN_TOP_SPEED, GAMEDATA);

	delete hGamedata;
	initSmokerLocomotionAndActions();
}

public void OnConfigsExecuted() {
	if (!cvTongueRange)
		cvTongueRange = FindConVar("tongue_range");
	g_fTongueRange = !cvTongueRange ? DEFAULT_TONGUE_RANGE : cvTongueRange.FloatValue;
	if (cvTongueRange)
		cvTongueRange.AddChangeHook(cvTongueRangeChangeHook);
	syncWarnSoundHook();
}

public void OnPluginEnd() {
	if (g_bWarnSoundHooked) {
		RemoveNormalSoundHook(sndHookSmokerWarn);
		g_bWarnSoundHooked = false;
	}
	for (int client = 1; client <= MaxClients; client++) {
		if ((g_AiSmokers[client].m_eMoveCmdMode != SMOKER_CMD_NONE || g_hSmokerCoverAction[client] != INVALID_ACTION)
			&& IsClientInGame(client) && IsFakeClient(client) && IsPlayerAlive(client)) {
			L4D2_CommandABot(client, 0, BOT_CMD_RESET);
		}
		g_AiSmokers[client].initData();
		g_hSmokerCoverAction[client] = INVALID_ACTION;
		resetRetreatSearch(client);
	}
	delete g_hSmokerNavScratch;
	g_hSmokerNavScratch = null;
	shutdownSmokerLocomotion();
	delete log;
	delete g_hSdkGetRunTopSpeed;
}

public void OnMapStart() {
	g_bSmokerLureSoundsPrecached = false;
	ensureSmokerLureSoundsPrecached();
}

public void OnMapEnd() {
	g_bSmokerLureSoundsPrecached = false;
	for (int i = 1; i <= MaxClients; i++) {
		g_AiSmokers[i].initData();
		g_hSmokerCoverAction[i] = INVALID_ACTION;
		resetRetreatSearch(i);
	}
}

public void OnClientDisconnect(int client) {
	if (client > 0 && client <= MaxClients) {
		g_AiSmokers[client].initData();
		g_hSmokerCoverAction[client] = INVALID_ACTION;
		resetRetreatSearch(client);
	}
}

void evtRoundStart(Event event, const char[] name, bool dontBroadcast) {
	for (int i = 1; i <= MaxClients; i++) {
		g_AiSmokers[i].initData();
		g_hSmokerCoverAction[i] = INVALID_ACTION;
		resetRetreatSearch(i);
	}
}

void evtPlayerSpawn(Event event, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients)
		return;

	// 不依赖 isAiSmoker 过滤幽灵态，确保跨生命周期彻底清零命令与状态
	resetSmokerState(client, true);
	if (IsClientInGame(client))
		g_AiSmokers[client].m_iUserId = GetClientUserId(client);
}

void evtPlayerDeath(Event event, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients)
		return;

	g_AiSmokers[client].initData();
	g_hSmokerCoverAction[client] = INVALID_ACTION;
	resetRetreatSearch(client);
}

void queuePostPullRetreatCheck(int smoker, int victim) {
	if (!isAiSmoker(smoker))
		return;

	resetRetreatSearch(smoker);
	if (IsValidSurvivor(victim))
		g_AiSmokers[smoker].m_iTongueCutVictim = GetClientUserId(victim);

	if (!g_AiSmokers[smoker].m_bTongueCutCheckPending) {
		g_AiSmokers[smoker].m_bTongueCutCheckPending = true;
		RequestFrame(confirmTongueCutNextFrame, GetClientUserId(smoker));
	}
}

void evtTonguePullStopped(Event event, const char[] name, bool dontBroadcast) {
	int smoker = GetClientOfUserId(event.GetInt("smoker"));
	int victim = GetClientOfUserId(event.GetInt("victim"));
	queuePostPullRetreatCheck(smoker, victim);
}

void evtTongueRelease(Event event, const char[] name, bool dontBroadcast) {
	int smoker = GetClientOfUserId(event.GetInt("userid"));
	int victim = GetClientOfUserId(event.GetInt("victim"));
	queuePostPullRetreatCheck(smoker, victim);
}

void confirmTongueCutNextFrame(any userId) {
	int smoker = GetClientOfUserId(userId);
	if (!isAiSmoker(smoker) || !g_AiSmokers[smoker].m_bTongueCutCheckPending)
		return;

	g_AiSmokers[smoker].m_bTongueCutCheckPending = false;
	if (isTongueActivelyEngaged(smoker)) {
		g_AiSmokers[smoker].m_iTongueCutVictim = 0;
		return;
	}

	// 不在下一帧提前用 isSmokerReadyToAttack 丢弃撤离请求，避免与 l4d2_tongue_timer 的同帧 RequestFrame 产生加载顺序竞态；
	// 等收舌定身 (m_tongueState == 4) 与硬直结束进入 maintainSmokerCooldownBehavior 时再统一判定是否冷却完毕。
	g_AiSmokers[smoker].m_bTongueCutRetreatWanted = true;
	g_AiSmokers[smoker].m_flRetreatWantedStart = GetGameTime();
}

stock void resetRetreatSearch(int client) {
	if (client <= 0 || client > MaxClients)
		return;

	g_eRetreatSearchPhase[client] = RETREAT_SEARCH_IDLE;
	g_iRetreatSearchThreat[client] = 0;
	g_bRetreatSearchFallbackChase[client] = false;
	g_flRetreatSearchStartTime[client] = 0.0;
	g_pRetreatStartArea[client] = Address_Null;
	g_vecRetreatOrigin[client] = NULL_VECTOR;
	g_vecRetreatAwayAngles[client] = NULL_VECTOR;
	g_flRetreatCurMinSurvDist[client] = 0.0;
	g_flRetreatCurThreatDist[client] = 0.0;
	g_bRetreatHasThreat[client] = false;
	g_vecRetreatThreatPos[client] = NULL_VECTOR;
	g_iRetreatSampleCursor[client] = 0;
	g_iRetreatCandCount[client] = 0;
	g_iRetreatEvalCursor[client] = 0;
	g_bRetreatFoundVisibleFallback[client] = false;
	g_vecRetreatBestVisiblePos[client] = NULL_VECTOR;
}

stock void resetSmokerState(int client, bool issueResetIfActive) {
	if (issueResetIfActive && g_AiSmokers[client].m_eMoveCmdMode != SMOKER_CMD_NONE
		&& IsClientInGame(client) && IsFakeClient(client) && IsPlayerAlive(client)) {
		L4D2_CommandABot(client, 0, BOT_CMD_RESET);
	}
	g_AiSmokers[client].initData();
	g_hSmokerCoverAction[client] = INVALID_ACTION;
	resetRetreatSearch(client);
}

stock void clearMoveCommandTracking(int smoker) {
	if (g_AiSmokers[smoker].m_bFallbackChase)
		g_AiSmokers[smoker].m_bIsMove2ChangeTar = false;
	g_AiSmokers[smoker].m_eMoveCmdMode = SMOKER_CMD_NONE;
	g_AiSmokers[smoker].m_bFallbackChase = false;
	g_AiSmokers[smoker].m_vecMoveCmdGoal = NULL_VECTOR;
	g_AiSmokers[smoker].m_flMoveCmdStart = 0.0;
	g_AiSmokers[smoker].m_flLastChaseCheckTime = 0.0;
	g_AiSmokers[smoker].m_flMoveProgressTime = 0.0;
	g_AiSmokers[smoker].m_vecMoveProgressPos = NULL_VECTOR;
	g_AiSmokers[smoker].m_flCooldownIdleSince = 0.0;
	g_AiSmokers[smoker].m_vecCooldownIdlePos = NULL_VECTOR;
	resetRetreatSearch(smoker);
}

stock void resetMoveCommand(int smoker, const char[] reason) {
	if (g_AiSmokers[smoker].m_eMoveCmdMode != SMOKER_CMD_NONE) {
		if (IsClientInGame(smoker) && IsFakeClient(smoker) && IsPlayerAlive(smoker))
			L4D2_CommandABot(smoker, 0, BOT_CMD_RESET);
		// NextBot 事件在下次 Behavior::Update 才应用，RESET 后短暂等待消化再允许下发新 MOVE，防止同帧覆写 m_eventResult 或双层堆叠 BehaviorMoveTo
		g_AiSmokers[smoker].m_flMoveCmdSettleUntil = GetEngineTime() + MOVE_CMD_RESET_SETTLE_TIME;
		log.debugAll("Move command reset, Smoker(%N), mode=%d, reason=%s", smoker, view_as<int>(g_AiSmokers[smoker].m_eMoveCmdMode), reason);
	}

	clearMoveCommandTracking(smoker);
}

stock Address getClientNavArea(int client, int team = TEAM_INFECTED) {
	float pos[3];
	GetClientAbsOrigin(client, pos);

	Address area = L4D2Direct_GetTerrorNavArea(pos);
	if (area)
		return area;

	float queryPos[3];
	queryPos = pos;
	queryPos[2] += 20.0;
	area = L4D_GetNearestNavArea(queryPos, 200.0, false, false, true, team);
	if (area)
		return area;

	return L4D_GetLastKnownArea(client);
}

stock bool getClientNavPos(int target, float movePos[3]) {
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
		return false;

	float targetPos[3];
	GetClientAbsOrigin(target, targetPos);

	// 目标直接站在 NavMesh 上时使用其精确位置，避免大块 NavArea 中心离目标过远够不到爪击
	if (L4D2Direct_GetTerrorNavArea(targetPos)) {
		movePos = targetPos;
		return true;
	}

	float queryPos[3];
	queryPos = targetPos;
	queryPos[2] += 20.0;
	Address area = L4D_GetNearestNavArea(queryPos, 250.0, false, true, true, TEAM_SURVIVOR);
	if (!area)
		area = L4D_GetLastKnownArea(target);
	if (!area)
		return false;

	L4D_GetNavAreaCenter(area, movePos);
	return true;
}

stock bool isValidStandingSurvivor(int client) {
	return IsValidSurvivor(client) && IsPlayerAlive(client)
		&& !IsClientPinned(client) && !IsClientIncapped(client) && !IsClientHanging(client);
}

stock float getMinStandingSurvivorDist(const float pos[3], int fallbackThreat = 0) {
	float bestDist = 1.0e9;
	float survPos[3];
	for (int i = 1; i <= MaxClients; i++) {
		if (!isValidStandingSurvivor(i))
			continue;
		GetClientAbsOrigin(i, survPos);
		float d = GetVectorDistance(pos, survPos);
		if (d < bestDist)
			bestDist = d;
	}
	if (bestDist < 1.0e8)
		return bestDist;

	if (IsValidSurvivor(fallbackThreat) && IsPlayerAlive(fallbackThreat)) {
		GetClientAbsOrigin(fallbackThreat, survPos);
		return GetVectorDistance(pos, survPos);
	}
	return 0.0;
}

stock bool isPointVisibleToStandingSurvivors(const float point[3], int extraThreat = 0, Address navArea = Address_Null) {
	float testPos[3];
	testPos = point;
	int areaFlags = view_as<int>(navArea);
	bool anyStanding = false;
	for (int i = 1; i <= MaxClients; i++) {
		if (!isValidStandingSurvivor(i))
			continue;
		anyStanding = true;
		if (L4D2_IsVisibleToPlayer(i, TEAM_SURVIVOR, VIS_IGNORE_ALL, areaFlags, testPos))
			return true;
	}
	if (!anyStanding && IsValidSurvivor(extraThreat) && IsPlayerAlive(extraThreat)) {
		return L4D2_IsVisibleToPlayer(extraThreat, TEAM_SURVIVOR, VIS_IGNORE_ALL, areaFlags, testPos);
	}
	return false;
}

stock void getSmokerTargetVelocity(int target, float vel[3]) {
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_GetTargetVelocity") == FeatureStatus_Available
		&& AnneAI_GetTargetVelocity(target, vel))
	{
		return;
	}
	GetEntPropVector(target, Prop_Data, "m_vecAbsVelocity", vel);
}

stock bool isSmokerWatchedBy(int smoker, int survivor, float maxAngleDeg, bool fallback = true) {
	if (!IsValidSurvivor(survivor) || !IsPlayerAlive(survivor))
		return false;
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_IsSurvivorWatchingClient") == FeatureStatus_Available)
	{
		return AnneAI_IsSurvivorWatchingClient(survivor, smoker, maxAngleDeg, SMOKER_WATCH_DEBOUNCE);
	}
	return fallback;
}

stock bool isSmokerCoopWindowActive(int target, const float targetPos[3]) {
	if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		|| GetFeatureStatus(FeatureType_Native, "AnneAI_GetRecentTeamAttack") != FeatureStatus_Available)
	{
		return false;
	}
	float ageSec, attackPos[3];
	int victim;
	if (!AnneAI_GetRecentTeamAttack(ageSec, attackPos, victim))
		return false;
	if (ageSec < 0.0 || ageSec > SMOKER_COOP_WINDOW)
		return false;
	if (victim == target)
		return true;
	return GetVectorDistance(targetPos, attackPos) <= SMOKER_COOP_RADIUS;
}

stock bool isSmokerTargetInvulnerable(int target) {
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
		return false;
	if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		|| GetFeatureStatus(FeatureType_Native, "AnneAI_IsSurvivorInvulnerable") != FeatureStatus_Available)
	{
		return false;
	}
	return AnneAI_IsSurvivorInvulnerable(target);
}

stock int findExposingSurvivor(int smoker) {
	float smokerPos[3], smokerEye[3], survPos[3];
	GetClientAbsOrigin(smoker, smokerPos);
	GetClientEyePosition(smoker, smokerEye);

	int bestWatching = 0;
	float bestWatchingDistSq = 1.0e18;
	int bestStanding = 0;
	float bestStandingDistSq = 1.0e18;
	int bestIncap = 0;
	float bestIncapDistSq = NATIVE_INCAP_EXPOSE_DIST * NATIVE_INCAP_EXPOSE_DIST;

	for (int i = 1; i <= MaxClients; i++) {
		if (!IsValidSurvivor(i) || !IsPlayerAlive(i))
			continue;

		GetClientAbsOrigin(i, survPos);
		float distSq = GetVectorDistance(smokerPos, survPos, true);
		bool standing = !IsClientIncapped(i) && !IsClientHanging(i);
		if (standing) {
			bool watching = isSmokerWatchedBy(smoker, i, 75.0, false);
			if (watching) {
				if (distSq < bestWatchingDistSq && L4D2_IsVisibleToPlayer(i, TEAM_SURVIVOR, VIS_IGNORE_ALL, 0, smokerEye)) {
					bestWatchingDistSq = distSq;
					bestWatching = i;
				}
			}
			if (distSq >= bestStandingDistSq)
				continue;
			if (L4D2_IsVisibleToPlayer(i, TEAM_SURVIVOR, VIS_IGNORE_ALL, 0, smokerEye)) {
				bestStandingDistSq = distSq;
				bestStanding = i;
			}
		} else if (distSq < bestIncapDistSq) {
			if (L4D2_IsVisibleToPlayer(i, TEAM_SURVIVOR, VIS_IGNORE_ALL, 0, smokerEye)) {
				bestIncapDistSq = distSq;
				bestIncap = i;
			}
		}
	}

	if (bestWatching > 0)
		return bestWatching;
	return bestStanding > 0 ? bestStanding : bestIncap;
}

stock void issueRetreatMove(int smoker, const float movePos[3]) {
	float smokerPos[3], goalPos[3];
	GetClientAbsOrigin(smoker, smokerPos);
	goalPos = movePos;
	float nowEngine = GetEngineTime();

	if (isSmokerActionCoverEnabled()) {
		g_AiSmokers[smoker].m_bCoverActionWanted = true;
		g_AiSmokers[smoker].m_flCoverWantedAt = nowEngine;
		g_AiSmokers[smoker].m_vecCoverGoal = goalPos;
		g_AiSmokers[smoker].m_flCoverStartTime = GetGameTime();
		g_AiSmokers[smoker].m_flMoveProgressTime = nowEngine;
		g_AiSmokers[smoker].m_vecMoveProgressPos = smokerPos;
		g_AiSmokers[smoker].m_flCooldownIdleSince = 0.0;
		g_AiSmokers[smoker].m_pCoverLastArea = Address_Null;
		g_AiSmokers[smoker].m_pCoverCurArea = Address_Null;
		log.debugAll("AnneSmokerCover queued, Smoker(%N) -> (%.0f, %.0f, %.0f)", smoker, goalPos[0], goalPos[1], goalPos[2]);
		return;
	}

	g_AiSmokers[smoker].m_eMoveCmdMode = SMOKER_CMD_RETREAT;
	g_AiSmokers[smoker].m_bFallbackChase = false;
	g_AiSmokers[smoker].m_vecMoveCmdGoal = goalPos;
	g_AiSmokers[smoker].m_flMoveCmdStart = GetGameTime();
	g_AiSmokers[smoker].m_flMoveProgressTime = nowEngine;
	g_AiSmokers[smoker].m_vecMoveProgressPos = smokerPos;
	g_AiSmokers[smoker].m_flCooldownIdleSince = 0.0;

	L4D2_CommandABot(smoker, 0, BOT_CMD_MOVE, goalPos);
	log.debugAll("Retreat move issued, Smoker(%N) -> (%.0f, %.0f, %.0f)", smoker, goalPos[0], goalPos[1], goalPos[2]);
}

stock void tryStartFallbackChase(int smoker, int threat, float nowEngine) {
	if (nowEngine < g_AiSmokers[smoker].m_flNextChaseRetryTime)
		return;

	int chaseTarget = isValidStandingSurvivor(threat) ? threat : getClosestSurvivorAndValid(smoker);
	if (isValidStandingSurvivor(chaseTarget)) {
		if (startChaseMove(smoker, chaseTarget, true)) {
			g_AiSmokers[smoker].m_iTarget = GetClientUserId(chaseTarget);
			g_AiSmokers[smoker].m_bIsMove2ChangeTar = true;
		} else {
			g_AiSmokers[smoker].m_flNextChaseRetryTime = nowEngine + CHASE_RETRY_COOLDOWN;
		}
	}
}

stock void finishRetreatSearchFailed(int smoker, float nowEngine) {
	bool fallbackChase = g_bRetreatSearchFallbackChase[smoker];
	int threat = GetClientOfUserId(g_iRetreatSearchThreat[smoker]);
	resetRetreatSearch(smoker);
	if (!fallbackChase)
		return;

	g_AiSmokers[smoker].m_flNextRetreatRetryTime = nowEngine + RETREAT_RETRY_COOLDOWN;
	tryStartFallbackChase(smoker, threat, nowEngine);
}

stock bool beginRetreatSearch(int smoker, int threat, bool fallbackChaseOnFail) {
	resetRetreatSearch(smoker);

	Address startArea = getClientNavArea(smoker, TEAM_INFECTED);
	if (!startArea)
		return false;

	float smokerPos[3];
	GetClientAbsOrigin(smoker, smokerPos);

	// 计算远离附近可动生还者的合力方向，避免背对被拉者却直撞另一名队友
	float away[3] = {0.0, 0.0, 0.0};
	float survPos[3], delta[3];
	for (int i = 1; i <= MaxClients; i++) {
		if (!isValidStandingSurvivor(i))
			continue;
		GetClientAbsOrigin(i, survPos);
		MakeVectorFromPoints(survPos, smokerPos, delta);
		delta[2] = 0.0;
		float d = GetVectorLength(delta);
		if (d <= 0.01 || d > 900.0)
			continue;
		float weight = 1.0 / (d > 64.0 ? d : 64.0);
		away[0] += (delta[0] / d) * weight;
		away[1] += (delta[1] / d) * weight;
	}

	if (NormalizeVector(away, away) <= 0.01 && IsValidSurvivor(threat) && IsPlayerAlive(threat)) {
		GetClientAbsOrigin(threat, survPos);
		MakeVectorFromPoints(survPos, smokerPos, away);
		away[2] = 0.0;
	}

	float awayAngles[3];
	if (NormalizeVector(away, away) <= 0.01) {
		GetClientEyeAngles(smoker, awayAngles);
		awayAngles[0] = 0.0;
		awayAngles[1] += 180.0;
		GetAngleVectors(awayAngles, away, NULL_VECTOR, NULL_VECTOR);
	}
	GetVectorAngles(away, awayAngles);

	float curMinSurvDist = getMinStandingSurvivorDist(smokerPos, threat);
	float curThreatDist = 0.0;
	float threatPos[3] = {0.0, 0.0, 0.0};
	bool hasThreat = IsValidSurvivor(threat) && IsPlayerAlive(threat);
	if (hasThreat) {
		GetClientAbsOrigin(threat, threatPos);
		curThreatDist = GetVectorDistance(smokerPos, threatPos);
	}

	g_eRetreatSearchPhase[smoker] = RETREAT_SEARCH_SAMPLING;
	g_iRetreatSearchThreat[smoker] = hasThreat ? GetClientUserId(threat) : 0;
	g_bRetreatSearchFallbackChase[smoker] = fallbackChaseOnFail;
	g_flRetreatSearchStartTime[smoker] = GetEngineTime();
	g_pRetreatStartArea[smoker] = startArea;
	g_vecRetreatOrigin[smoker] = smokerPos;
	g_vecRetreatAwayAngles[smoker] = awayAngles;
	g_flRetreatCurMinSurvDist[smoker] = curMinSurvDist;
	g_flRetreatCurThreatDist[smoker] = curThreatDist;
	g_bRetreatHasThreat[smoker] = hasThreat;
	g_vecRetreatThreatPos[smoker] = threatPos;
	g_iRetreatSampleCursor[smoker] = 0;
	g_iRetreatCandCount[smoker] = 0;
	g_iRetreatEvalCursor[smoker] = 0;
	g_bRetreatFoundVisibleFallback[smoker] = false;
	return true;
}

// 跨帧推进撤离找点状态机：
// - SAMPLING 阶段每帧最多采样 RETREAT_SAMPLES_PER_TICK(6) 个方向（3 帧完成 18 方向选点）
// - EVALUATING 阶段每帧最多评估 RETREAT_EVALS_PER_TICK(1) 次同步 A* + 可见性，命中安全掩体即早停下发移动
stock void stepRetreatSearch(int smoker) {
	if (g_eRetreatSearchPhase[smoker] == RETREAT_SEARCH_IDLE)
		return;

	float nowEngine = GetEngineTime();
	if (!g_pRetreatStartArea[smoker] || nowEngine - g_flRetreatSearchStartTime[smoker] > RETREAT_SEARCH_TIMEOUT) {
		finishRetreatSearchFailed(smoker, nowEngine);
		return;
	}

	float curPos[3];
	GetClientAbsOrigin(smoker, curPos);
	if (GetVectorDistance(curPos, g_vecRetreatOrigin[smoker]) > RETREAT_SEARCH_MAX_DRIFT) {
		resetRetreatSearch(smoker);
		return;
	}

	if (g_eRetreatSearchPhase[smoker] == RETREAT_SEARCH_SAMPLING) {
		static const float yawOffsets[] = {0.0, 35.0, -35.0, 70.0, -70.0, 110.0, -110.0, 145.0, -145.0};
		static const float searchDists[] = {RETREAT_SEARCH_DIST_FAR, RETREAT_SEARCH_DIST_NEAR};
		int totalSamples = sizeof(searchDists) * sizeof(yawOffsets);
		int threat = GetClientOfUserId(g_iRetreatSearchThreat[smoker]);
		bool hasThreat = g_bRetreatHasThreat[smoker];
		int candCount = g_iRetreatCandCount[smoker];
		int processed = 0;

		while (g_iRetreatSampleCursor[smoker] < totalSamples && processed < RETREAT_SAMPLES_PER_TICK) {
			int idx = g_iRetreatSampleCursor[smoker]++;
			processed++;
			int dIdx = idx / sizeof(yawOffsets);
			int yIdx = idx % sizeof(yawOffsets);

			float sampleAngles[3], direction[3], queryPos[3], navCenter[3];
			sampleAngles = g_vecRetreatAwayAngles[smoker];
			sampleAngles[1] += yawOffsets[yIdx];
			GetAngleVectors(sampleAngles, direction, NULL_VECTOR, NULL_VECTOR);
			queryPos = g_vecRetreatOrigin[smoker];
			queryPos[0] += direction[0] * searchDists[dIdx];
			queryPos[1] += direction[1] * searchDists[dIdx];
			queryPos[2] += 20.0;

			Address navArea = L4D_GetNearestNavArea(queryPos, 200.0, false, false, true, TEAM_INFECTED);
			if (!navArea || navArea == g_pRetreatStartArea[smoker])
				continue;

			bool dup = false;
			for (int k = 0; k < candCount; k++) {
				if (g_pRetreatCandAreas[smoker][k] == navArea) {
					dup = true;
					break;
				}
			}
			if (dup)
				continue;

			L4D_GetNavAreaCenter(navArea, navCenter);
			float moveDist = GetVectorDistance(g_vecRetreatOrigin[smoker], navCenter);
			if (moveDist < RETREAT_MIN_STEP_DIST)
				continue;

			float minSurvDist = getMinStandingSurvivorDist(navCenter, threat);
			float threatDist = hasThreat ? GetVectorDistance(g_vecRetreatThreatPos[smoker], navCenter) : minSurvDist;
			float score = minSurvDist - moveDist * 0.15;

			if (candCount >= RETREAT_MAX_CANDS)
				continue;

			int insertAt = candCount;
			while (insertAt > 0 && g_flRetreatCandScore[smoker][insertAt - 1] < score) {
				g_pRetreatCandAreas[smoker][insertAt] = g_pRetreatCandAreas[smoker][insertAt - 1];
				g_vecRetreatCandPos[smoker][insertAt] = g_vecRetreatCandPos[smoker][insertAt - 1];
				g_flRetreatCandMinSurvDist[smoker][insertAt] = g_flRetreatCandMinSurvDist[smoker][insertAt - 1];
				g_flRetreatCandThreatDist[smoker][insertAt] = g_flRetreatCandThreatDist[smoker][insertAt - 1];
				g_flRetreatCandScore[smoker][insertAt] = g_flRetreatCandScore[smoker][insertAt - 1];
				insertAt--;
			}
			g_pRetreatCandAreas[smoker][insertAt] = navArea;
			g_vecRetreatCandPos[smoker][insertAt] = navCenter;
			g_flRetreatCandMinSurvDist[smoker][insertAt] = minSurvDist;
			g_flRetreatCandThreatDist[smoker][insertAt] = threatDist;
			g_flRetreatCandScore[smoker][insertAt] = score;
			candCount++;
		}
		g_iRetreatCandCount[smoker] = candCount;

		if (g_iRetreatSampleCursor[smoker] >= totalSamples) {
			if (candCount <= 0) {
				finishRetreatSearchFailed(smoker, nowEngine);
				return;
			}
			g_eRetreatSearchPhase[smoker] = RETREAT_SEARCH_EVALUATING;
			g_iRetreatEvalCursor[smoker] = 0;
		}
		return;
	}

	// RETREAT_SEARCH_EVALUATING
	int maxPathChecks = g_iRetreatCandCount[smoker] < RETREAT_MAX_PATH_CHECKS ? g_iRetreatCandCount[smoker] : RETREAT_MAX_PATH_CHECKS;
	int threat = GetClientOfUserId(g_iRetreatSearchThreat[smoker]);
	int evaluated = 0;

	while (g_iRetreatEvalCursor[smoker] < maxPathChecks && evaluated < RETREAT_EVALS_PER_TICK) {
		int i = g_iRetreatEvalCursor[smoker]++;
		evaluated++;

		if (!L4D2_NavAreaBuildPath(g_pRetreatStartArea[smoker], g_pRetreatCandAreas[smoker][i], RETREAT_PATH_MAX_LEN, TEAM_INFECTED, false))
			continue;

		float eyeTest[3];
		eyeTest = g_vecRetreatCandPos[smoker][i];
		eyeTest[2] += 48.0;
		if (!isPointVisibleToStandingSurvivors(eyeTest, threat, g_pRetreatCandAreas[smoker][i])) {
			float destPos[3];
			destPos = g_vecRetreatCandPos[smoker][i];
			resetRetreatSearch(smoker);
			issueRetreatMove(smoker, destPos);
			return;
		}

		if (!g_bRetreatFoundVisibleFallback[smoker]
			&& (g_flRetreatCandMinSurvDist[smoker][i] > g_flRetreatCurMinSurvDist[smoker] + 80.0
				|| (g_bRetreatHasThreat[smoker] && g_flRetreatCandThreatDist[smoker][i] > g_flRetreatCurThreatDist[smoker] + 120.0))) {
			g_vecRetreatBestVisiblePos[smoker] = g_vecRetreatCandPos[smoker][i];
			g_bRetreatFoundVisibleFallback[smoker] = true;
		}
	}

	if (g_iRetreatEvalCursor[smoker] >= maxPathChecks) {
		if (g_bRetreatFoundVisibleFallback[smoker]) {
			float destPos[3];
			destPos = g_vecRetreatBestVisiblePos[smoker];
			resetRetreatSearch(smoker);
			issueRetreatMove(smoker, destPos);
			return;
		}
		finishRetreatSearchFailed(smoker, nowEngine);
	}
}

stock bool startChaseMove(int smoker, int target, bool isFallback) {
	if (!isValidStandingSurvivor(target))
		return false;

	float movePos[3];
	if (!getClientNavPos(target, movePos))
		return false;

	resetRetreatSearch(smoker);

	float smokerPos[3];
	GetClientAbsOrigin(smoker, smokerPos);
	float nowEngine = GetEngineTime();

	g_AiSmokers[smoker].m_eMoveCmdMode = SMOKER_CMD_CHASE;
	g_AiSmokers[smoker].m_bFallbackChase = isFallback;
	g_AiSmokers[smoker].m_vecMoveCmdGoal = movePos;
	g_AiSmokers[smoker].m_flMoveCmdStart = GetGameTime();
	g_AiSmokers[smoker].m_flLastChaseCheckTime = nowEngine;
	g_AiSmokers[smoker].m_flMoveProgressTime = nowEngine;
	g_AiSmokers[smoker].m_vecMoveProgressPos = smokerPos;
	g_AiSmokers[smoker].m_flCooldownIdleSince = 0.0;

	L4D2_CommandABot(smoker, 0, BOT_CMD_MOVE, movePos);
	log.debugAll("Chase move issued, Smoker(%N) -> %N (fallback=%d)", smoker, target, isFallback);
	return true;
}

stock bool maintainSmokerMoveCommand(int smoker, int& buttons, float angles[3]) {
	if (g_AiSmokers[smoker].m_eMoveCmdMode == SMOKER_CMD_NONE)
		return false;

	if (isTongueActivelyEngaged(smoker)) {
		// BehaviorMoveTo 已自行退出并回到原生拉人行为，只清本地跟踪态，不再下发 BOT_CMD_RESET 干扰当前行为栈
		clearMoveCommandTracking(smoker);
		return false;
	}
	if (GetEntityMoveType(smoker) == MOVETYPE_LADDER) {
		resetMoveCommand(smoker, "on ladder");
		return false;
	}

	float nowGame = GetGameTime();
	float nowEngine = GetEngineTime();
	float elapsed = nowGame - g_AiSmokers[smoker].m_flMoveCmdStart;

	if (isSmokerReadyToAttack(smoker)) {
		g_AiSmokers[smoker].m_bIsMove2ChangeTar = false;
		resetMoveCommand(smoker, "tongue ready");
		return false;
	}

	// 收舌定身或被推硬直期间暂停停滞计时，避免误判卡死
	float smokerPos[3];
	GetClientAbsOrigin(smoker, smokerPos);
	if (isTongueOut(smoker) || L4D_IsPlayerStaggering(smoker)) {
		g_AiSmokers[smoker].m_flMoveProgressTime = nowEngine;
		g_AiSmokers[smoker].m_vecMoveProgressPos = smokerPos;
		return false;
	}

	if (GetVectorDistance(smokerPos, g_AiSmokers[smoker].m_vecMoveProgressPos) >= RETREAT_STALL_DIST) {
		g_AiSmokers[smoker].m_flMoveProgressTime = nowEngine;
		g_AiSmokers[smoker].m_vecMoveProgressPos = smokerPos;
	}

	if (g_AiSmokers[smoker].m_eMoveCmdMode == SMOKER_CMD_RETREAT) {
		if (GetVectorDistance(smokerPos, g_AiSmokers[smoker].m_vecMoveCmdGoal) <= RETREAT_ARRIVE_DIST) {
			resetMoveCommand(smoker, "retreat arrived");
			return false;
		}
		if (nowEngine - g_AiSmokers[smoker].m_flMoveProgressTime >= RETREAT_STALL_TIME) {
			g_AiSmokers[smoker].m_flNextRetreatRetryTime = nowEngine + RETREAT_RETRY_COOLDOWN;
			resetMoveCommand(smoker, "retreat stalled");
			return false;
		}
		if (elapsed >= RETREAT_MAX_DURATION) {
			resetMoveCommand(smoker, "retreat timeout");
			return false;
		}
		return false;
	}

	// SMOKER_CMD_CHASE
	if (!g_AiSmokers[smoker].m_bFallbackChase && !g_cvAntiRetreat.BoolValue) {
		g_AiSmokers[smoker].m_bIsMove2ChangeTar = false;
		resetMoveCommand(smoker, "anti-retreat disabled");
		return false;
	}

	float maxDuration = g_AiSmokers[smoker].m_bFallbackChase ? CHASE_FALLBACK_MAX_DURATION : CHASE_ANTI_RETREAT_MAX_DURATION;
	if (elapsed >= maxDuration) {
		resetMoveCommand(smoker, "chase timeout");
		return false;
	}

	int target = getSmokerTarget(smoker);
	if (!isValidStandingSurvivor(target)) {
		g_AiSmokers[smoker].m_bIsMove2ChangeTar = false;
		resetMoveCommand(smoker, "chase target invalid");
		return false;
	}

	float targetPos[3], targetEye[3];
	GetClientAbsOrigin(target, targetPos);
	GetClientEyePosition(target, targetEye);
	float distToTarget = GetVectorDistance(smokerPos, targetPos);

	bool buttonsChanged = false;
	if (distToTarget <= CHASE_CLAW_RANGE && getCachedClawVisibility(smoker, target, targetEye)) {
		// BOT_CMD_MOVE 会抑制原生挥爪，进入近战距离时主动对准目标并补发右键挥爪（用 VIS_IGNORE_ALL 忽略当前朝向 FOV 限制）
		float smokerEye[3], aimVec[3];
		GetClientEyePosition(smoker, smokerEye);
		MakeVectorFromPoints(smokerEye, targetEye, aimVec);
		GetVectorAngles(aimVec, angles);
		angles[2] = 0.0;
		TeleportEntity(smoker, NULL_VECTOR, angles, NULL_VECTOR);
		buttons &= ~(IN_JUMP | IN_DUCK);
		buttons |= IN_ATTACK2;
		buttonsChanged = true;
		g_AiSmokers[smoker].m_flMoveProgressTime = nowEngine;
		g_AiSmokers[smoker].m_vecMoveProgressPos = smokerPos;
	} else if (nowEngine - g_AiSmokers[smoker].m_flMoveProgressTime >= CHASE_STALL_TIME) {
		g_AiSmokers[smoker].m_flNextChaseRetryTime = nowEngine + CHASE_RETRY_COOLDOWN;
		g_AiSmokers[smoker].m_bIsMove2ChangeTar = false;
		resetMoveCommand(smoker, "chase stalled");
		return false;
	}

	float refreshInterval = g_cvMove2NewTarInterval.FloatValue;
	if (refreshInterval < CHASE_REFRESH_MIN_INTERVAL)
		refreshInterval = CHASE_REFRESH_MIN_INTERVAL;

	if (nowEngine - g_AiSmokers[smoker].m_flLastChaseCheckTime >= refreshInterval) {
		g_AiSmokers[smoker].m_flLastChaseCheckTime = nowEngine;
		int nearestTar = getClosestSurvivorAndValid(smoker);
		if (isValidStandingSurvivor(nearestTar) && nearestTar != target) {
			float nearestPos[3];
			GetClientAbsOrigin(nearestTar, nearestPos);
			if (GetVectorDistance(smokerPos, nearestPos) + CHASE_SWITCH_TARGET_MARGIN < distToTarget) {
				g_AiSmokers[smoker].m_iTarget = GetClientUserId(nearestTar);
				g_AiSmokers[smoker].m_bIsMove2ChangeTar = true;
				target = nearestTar;
			}
		}

		float newMovePos[3];
		bool reachedOldGoal = GetVectorDistance(smokerPos, g_AiSmokers[smoker].m_vecMoveCmdGoal) <= CHASE_GOAL_ARRIVE_DIST && distToTarget > CHASE_CLAW_RANGE;
		if (getClientNavPos(target, newMovePos)
			&& (reachedOldGoal || GetVectorDistance(g_AiSmokers[smoker].m_vecMoveCmdGoal, newMovePos) >= CHASE_REFRESH_MOVE_DIST)) {
			resetMoveCommand(smoker, reachedOldGoal ? "chase goal reached" : "chase target moved");
		}
	}

	return buttonsChanged;
}

stock void maintainSmokerCooldownBehavior(int smoker) {
	if (g_AiSmokers[smoker].m_eMoveCmdMode != SMOKER_CMD_NONE) {
		resetRetreatSearch(smoker);
		return;
	}

	float nowEngineCheck = GetEngineTime();
	if (g_AiSmokers[smoker].m_bCoverActionActive) {
		resetRetreatSearch(smoker);
		return;
	}
	if (g_AiSmokers[smoker].m_bCoverActionWanted) {
		if (!isSmokerActionCoverEnabled() || nowEngineCheck - g_AiSmokers[smoker].m_flCoverWantedAt > COVER_ACTION_WANTED_TIMEOUT) {
			g_AiSmokers[smoker].m_bCoverActionWanted = false;
		} else {
			resetRetreatSearch(smoker);
			return;
		}
	}

	if (isSmokerReadyToAttack(smoker) || L4D_IsPlayerStaggering(smoker) || GetEntityMoveType(smoker) == MOVETYPE_LADDER) {
		resetRetreatSearch(smoker);
		g_AiSmokers[smoker].m_flCooldownIdleSince = 0.0;
		if (isSmokerReadyToAttack(smoker)) {
			g_AiSmokers[smoker].m_bTongueCutRetreatWanted = false;
			g_AiSmokers[smoker].m_iTongueCutVictim = 0;
			g_AiSmokers[smoker].m_bIsMove2ChangeTar = false;
		}
		return;
	}

	float nowGame = GetGameTime();
	float nowEngine = GetEngineTime();

	// 等待上一次 BOT_CMD_RESET 经过至少一个 NextBot Behavior::Update 周期再发新 MOVE
	if (nowEngine < g_AiSmokers[smoker].m_flMoveCmdSettleUntil)
		return;

	// 1. 开启无技能防逃跑时，由 OnPlayerRunCmd 直接驱动追击（不先执行断舌撤离）
	if (g_cvAntiRetreat.BoolValue) {
		resetRetreatSearch(smoker);
		g_AiSmokers[smoker].m_bTongueCutRetreatWanted = false;
		g_AiSmokers[smoker].m_iTongueCutVictim = 0;
		if (!g_AiSmokers[smoker].m_bTongueCutCheckPending && nowEngine >= g_AiSmokers[smoker].m_flNextChaseRetryTime) {
			int target = getSmokerTarget(smoker);
			if (!isValidStandingSurvivor(target))
				target = getClosestSurvivorAndValid(smoker);
			if (isValidStandingSurvivor(target)) {
				g_AiSmokers[smoker].m_iTarget = GetClientUserId(target);
				if (!startChaseMove(smoker, target, false))
					g_AiSmokers[smoker].m_flNextChaseRetryTime = nowEngine + CHASE_RETRY_COOLDOWN;
			}
		}
		return;
	}

	// 2. 断舌/松舌后（含速清、拖拽打断、绞杀倒地或地形断舌）在定身与硬直结束后启动跨帧撤离寻点
	if (g_AiSmokers[smoker].m_bTongueCutRetreatWanted) {
		resetRetreatSearch(smoker);
		g_AiSmokers[smoker].m_bTongueCutRetreatWanted = false;
		if (nowGame - g_AiSmokers[smoker].m_flRetreatWantedStart <= RETREAT_WANTED_TTL) {
			int victim = GetClientOfUserId(g_AiSmokers[smoker].m_iTongueCutVictim);
			if (!IsValidSurvivor(victim) || !IsPlayerAlive(victim))
				victim = getClosestSurvivorAndValid(smoker);
			g_AiSmokers[smoker].m_iTongueCutVictim = 0;

			if (IsValidSurvivor(victim) && IsPlayerAlive(victim) && beginRetreatSearch(smoker, victim, false)) {
				stepRetreatSearch(smoker);
				return;
			}
		} else {
			g_AiSmokers[smoker].m_iTongueCutVictim = 0;
		}
	}

	// 若跨帧撤离找点正在进行中，推进本帧切片（找到安全点后会立即下发移动）
	if (g_eRetreatSearchPhase[smoker] != RETREAT_SEARCH_IDLE) {
		stepRetreatSearch(smoker);
		return;
	}

	// 3. 默认逃跑模式：原生 SmokerRetreatToCover 正常移动时不干预；
	//    若暴露在生还者视野内却持续原地不动，优先跨帧找可达掩体撤离，无路可退时短时逼近挥爪避免罚站。
	float smokerPos[3];
	GetClientAbsOrigin(smoker, smokerPos);
	if (g_AiSmokers[smoker].m_flCooldownIdleSince <= 0.0
		|| GetVectorDistance(smokerPos, g_AiSmokers[smoker].m_vecCooldownIdlePos) >= RETREAT_STALL_DIST) {
		g_AiSmokers[smoker].m_flCooldownIdleSince = nowEngine;
		g_AiSmokers[smoker].m_vecCooldownIdlePos = smokerPos;
		return;
	}

	if (nowEngine - g_AiSmokers[smoker].m_flCooldownIdleSince < NATIVE_EXPOSED_STALL_TIME)
		return;

	g_AiSmokers[smoker].m_flCooldownIdleSince = nowEngine;
	g_AiSmokers[smoker].m_vecCooldownIdlePos = smokerPos;

	int threat = findExposingSurvivor(smoker);
	if (threat <= 0)
		return;

	if (nowEngine >= g_AiSmokers[smoker].m_flNextRetreatRetryTime) {
		if (beginRetreatSearch(smoker, threat, true)) {
			stepRetreatSearch(smoker);
			return;
		}
		g_AiSmokers[smoker].m_flNextRetreatRetryTime = nowEngine + RETREAT_RETRY_COOLDOWN;
	}

	tryStartFallbackChase(smoker, threat, nowEngine);
}

void syncWarnSoundHook() {
	bool shouldHook = (g_cvStopSmokerWarnSnd != null && g_cvStopSmokerWarnSnd.BoolValue);
	if (shouldHook && !g_bWarnSoundHooked) {
		AddNormalSoundHook(sndHookSmokerWarn);
		g_bWarnSoundHooked = true;
	} else if (!shouldHook && g_bWarnSoundHooked) {
		RemoveNormalSoundHook(sndHookSmokerWarn);
		g_bWarnSoundHooked = false;
	}
}

void cvStopSmokerWarnSndChangeHook(ConVar convar, const char[] oldValue, const char[] newValue) {
	syncWarnSoundHook();
}

Action sndHookSmokerWarn(int clients[MAXPLAYERS], int& numClients, char sample[PLATFORM_MAX_PATH], int& entity,
						int& channel, float& volume, int& level, int& pitch, int& flags, char soundEntry[PLATFORM_MAX_PATH], int& seed) {
	if (!g_cvStopSmokerWarnSnd.BoolValue)
		return Plugin_Continue;
	if (entity <= 0 || entity > MaxClients || !isAiSmoker(entity))
		return Plugin_Continue;
	if ((StrContains(sample, "Smoker_Warn", false) >= 0) || (StrContains(sample, "Smoker_LaunchTongue", false) >= 0)) {
		return Plugin_Stop;
	}
	return Plugin_Continue;
}

void cvTongueRangeChangeHook(ConVar convar, const char[] oldValue, const char[] newValue) {
	g_fTongueRange = convar.FloatValue;
}

stock bool getCachedTargetVisibility(int client, int target, const float targetEyePos[3], float dist) {
	float nowEngine = GetEngineTime();
	int targetUserId = GetClientUserId(target);
	float ttl = (dist <= TARGET_VIS_CLOSE_DIST) ? TARGET_VIS_CLOSE_CACHE_TTL : TARGET_VIS_CACHE_TTL;
	if (targetUserId > 0
		&& g_AiSmokers[client].m_iVisCacheTarget == targetUserId
		&& g_AiSmokers[client].m_flVisCacheTime > 0.0
		&& nowEngine >= g_AiSmokers[client].m_flVisCacheTime
		&& (nowEngine - g_AiSmokers[client].m_flVisCacheTime) < ttl) {
		return g_AiSmokers[client].m_bIsVisible2Target;
	}

	float eyePos[3];
	eyePos = targetEyePos;
	bool visible = L4D2_IsVisibleToPlayer(client, TEAM_INFECTED, 0, 0, eyePos);
	g_AiSmokers[client].m_iVisCacheTarget = targetUserId;
	g_AiSmokers[client].m_flVisCacheTime = nowEngine;
	g_AiSmokers[client].m_bIsVisible2Target = visible;
	return visible;
}

stock bool getCachedClawVisibility(int smoker, int target, const float targetEyePos[3]) {
	float nowEngine = GetEngineTime();
	int targetUserId = GetClientUserId(target);
	if (targetUserId > 0
		&& g_AiSmokers[smoker].m_iClawVisCacheTarget == targetUserId
		&& g_AiSmokers[smoker].m_flClawVisCacheTime > 0.0
		&& nowEngine >= g_AiSmokers[smoker].m_flClawVisCacheTime
		&& (nowEngine - g_AiSmokers[smoker].m_flClawVisCacheTime) < TARGET_VIS_CACHE_TTL) {
		return g_AiSmokers[smoker].m_bClawVisCacheResult;
	}

	float eyePos[3];
	eyePos = targetEyePos;
	bool visible = L4D2_IsVisibleToPlayer(smoker, TEAM_INFECTED, VIS_IGNORE_ALL, 0, eyePos);
	g_AiSmokers[smoker].m_iClawVisCacheTarget = targetUserId;
	g_AiSmokers[smoker].m_flClawVisCacheTime = nowEngine;
	g_AiSmokers[smoker].m_bClawVisCacheResult = visible;
	return visible;
}

// ============================================================
// Main
// ============================================================
public Action OnPlayerRunCmd(int client, int& buttons, int& impulse, float vel[3], float angles[3], int& weapon) {
	if (!isAiSmoker(client))
		return Plugin_Continue;

	int userId = GetClientUserId(client);
	if (g_AiSmokers[client].m_iUserId != userId) {
		resetSmokerState(client, true);
		g_AiSmokers[client].m_iUserId = userId;
	}

	bool hadActiveMoveCmd = (g_AiSmokers[client].m_eMoveCmdMode != SMOKER_CMD_NONE);
	bool cmdChangedButtons = maintainSmokerMoveCommand(client, buttons, angles);

	// 舌头伸出期间不连跳、不做空中速度修正；这些用 TeleportEntity 直接改速度，会绕开 l4d_air_abilities_patch 的定身
	if (isTongueOut(client)) {
		resetRetreatSearch(client);
		checkShouldBackVision(client);
		return cmdChangedButtons ? Plugin_Changed : Plugin_Continue;
	}

	if (!hadActiveMoveCmd)
		maintainSmokerCooldownBehavior(client);

	static int target;
	target = getSmokerTarget(client);
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
		return cmdChangedButtons ? Plugin_Changed : Plugin_Continue;

	static float pos[3], targetPos[3], dist;
	GetClientAbsOrigin(client, pos);
	GetClientEyePosition(target, targetPos);
	dist = GetVectorDistance(pos, targetPos);
	
	bool visible = getCachedTargetVisibility(client, target, targetPos, dist);

	bool onGround = IsClientOnGround(client);
	bool smokerReady = isSmokerReadyToAttack(client);

	// 外围放声诱敌模式（由 infected_control + 共享黑板下发）：
	// 保持外围游荡放声吸引生还调位，生还贴近且直视时放行拉人，命中即结束诱敌并放行主力波。
	if (AnneAI_IsLureActiveSafe(client)) {
		if (!(smokerReady && visible && dist <= SMOKER_LURE_ATTACK_DIST)) {
			applySmokerLureRoamCmd(client, pos, targetPos, dist, buttons, vel, angles);
			return Plugin_Changed;
		}
	}

	// 目标处于无敌帧时暂不吐舌，避免白白浪费舌头冷却
	bool suppressedAttack = false;
	if ((buttons & IN_ATTACK) && smokerReady && isSmokerTargetInvulnerable(target)) {
		buttons &= ~IN_ATTACK;
		suppressedAttack = true;
	}

	// 非音理档禁止空中吐舌：离地帧兜底剥离原生 AI 的 IN_ATTACK
	if (!g_cvJumpPull.BoolValue && !onGround && (buttons & IN_ATTACK)) {
		buttons &= ~IN_ATTACK;
		suppressedAttack = true;
	}

	// 非音理档地面蓄力/出舌期不再叠加连跳；已按下 IN_ATTACK 的出舌帧剥离跳/蹲，避免边跳边蓄力或落地滑空出舌
	bool blockGroundBhopForPull = !g_cvJumpPull.BoolValue && onGround && smokerReady
		&& ((buttons & IN_ATTACK) != 0 || isTargetEnterAttackRange(client, target, dist));
	if (blockGroundBhopForPull && (buttons & IN_ATTACK) != 0 && (buttons & (IN_JUMP | IN_DUCK)) != 0) {
		buttons &= ~(IN_JUMP | IN_DUCK);
		suppressedAttack = true;
	}

	// 无法立刻攻击时, 判断是否允许进行连跳操作（近身挥爪帧及非音理档地面准备拉人期不叠加起跳）
	Action bhopResult = (cmdChangedButtons || blockGroundBhopForPull)
		? Plugin_Continue
		: checkeEnableBhop(client, target, buttons, pos, targetPos, dist, visible);
	// 梯子上同样没有 m_hGroundEntity，但爬梯不算空中，不能在梯子上强制吐舌；有活跃 MOVE 命令或 AnneSmokerCover 撤离时也不抢发吐舌
	bool forceAirPull = g_cvJumpPull.BoolValue && g_AiSmokers[client].m_eMoveCmdMode == SMOKER_CMD_NONE
		&& !g_AiSmokers[client].m_bCoverActionActive
		&& !onGround && GetEntityMoveType(client) != MOVETYPE_LADDER
		&& smokerReady && isTargetEnterAttackRange(client, target, dist);
	if (forceAirPull)
		buttons |= IN_ATTACK;
	// 是否允许拉人时视角转向背后
	checkShouldBackVision(client);
	return (cmdChangedButtons || forceAirPull || suppressedAttack) ? Plugin_Changed : bhopResult;
}

void ensureSmokerLureSoundsPrecached() {
	if (g_bSmokerLureSoundsPrecached)
		return;

	PrecacheScriptSound("SmokerZombie.Recognize");
	PrecacheScriptSound("SmokerZombie.Warn");
	PrecacheScriptSound("SmokerZombie.Breathe");
	g_bSmokerLureSoundsPrecached = true;
}

void applySmokerLureRoamCmd(int client, const float selfPos[3], const float targetPos[3],
	float dist, int& buttons, float vel[3], const float angles[3]) {
	buttons &= ~(IN_ATTACK | IN_ATTACK2 | IN_JUMP);

	float now = GetGameTime();
	if (now >= g_AiSmokers[client].m_flLureNextSound) {
		ensureSmokerLureSoundsPrecached();
		if ((g_AiSmokers[client].m_iLureSoundToggle & 1) == 0)
			EmitGameSoundToAll("SmokerZombie.Recognize", client);
		else if (!g_cvStopSmokerWarnSnd.BoolValue)
			EmitGameSoundToAll("SmokerZombie.Warn", client);
		else
			EmitGameSoundToAll("SmokerZombie.Breathe", client);
		g_AiSmokers[client].m_iLureSoundToggle++;
		g_AiSmokers[client].m_flLureNextSound = now + SMOKER_LURE_SOUND_INTERVAL;
	}

	if (now >= g_AiSmokers[client].m_flLureNextSideFlip) {
		if (g_AiSmokers[client].m_flLureNextSideFlip <= 0.0)
			g_AiSmokers[client].m_iLureSide = (GetRandomInt(0, 1) == 0) ? -1 : 1;
		else
			g_AiSmokers[client].m_iLureSide = (g_AiSmokers[client].m_iLureSide >= 0) ? -1 : 1;
		g_AiSmokers[client].m_flLureNextSideFlip = now + SMOKER_LURE_SIDE_INTERVAL;
	}

	if (dist > SMOKER_LURE_OUTER_DIST)
		return;

	float dx = targetPos[0] - selfPos[0];
	float dy = targetPos[1] - selfPos[1];
	float hLen = SquareRoot(dx * dx + dy * dy);
	if (hLen <= 1.0)
		return;
	dx /= hLen;
	dy /= hLen;

	float sideSign = float(g_AiSmokers[client].m_iLureSide);
	float sideX = -dy * sideSign;
	float sideY =  dx * sideSign;
	float moveX = sideX;
	float moveY = sideY;
	if (dist < SMOKER_LURE_INNER_DIST) {
		moveX = -dx * 0.55 + sideX * 0.80;
		moveY = -dy * 0.55 + sideY * 0.80;
	}

	float mLen = SquareRoot(moveX * moveX + moveY * moveY);
	if (mLen <= 0.001)
		return;
	moveX /= mLen;
	moveY /= mLen;

	float flatAng[3], fwd[3], right[3];
	flatAng[0] = 0.0;
	flatAng[1] = angles[1];
	flatAng[2] = 0.0;
	GetAngleVectors(flatAng, fwd, right, NULL_VECTOR);

	float fwdProj = moveX * fwd[0] + moveY * fwd[1];
	float rightProj = moveX * right[0] + moveY * right[1];
	vel[0] = fwdProj * 320.0;
	vel[1] = rightProj * 320.0;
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

/**
* 检测目标是否进入到 tongue_range 范围内
* @param client Smoker 客户端索引
* @param target 目标索引
* @param dist 传入的检测距离
* @return bool 是否进入攻击范围
**/
stock bool isTargetEnterAttackRange(int client, int target, const float dist) {
	if (!isAiSmoker(client) || !IsValidSurvivor(target) || !IsPlayerAlive(target))
		return false;
	if (isSmokerTargetInvulnerable(target))
		return false;
	// 检查是否可以直视目标
	if (!g_AiSmokers[client].m_bIsVisible2Target)
		return false;
	// 保留一点余量
	return dist <= (g_fTongueRange * 0.95);
}

// ============================================================
// Pulling Survivor Turn Vision Back 拉人时是否允许视角转向身后
// ============================================================
Action checkShouldBackVision(int client) {
	if (!g_cvPullBackVision.BoolValue || !isAiSmoker(client))
		return Plugin_Continue;
	
	static int animSeq;
	animSeq = GetEntProp(client, Prop_Send, "m_nSequence");
	// Smoker 拉人时, 30 ACT_HOP, 把人拉到面前后 31 ACT_LEAP
	if (animSeq < 0 || (animSeq != L4D2_ACT_HOP && animSeq != L4D2_ACT_LEAP))
		return Plugin_Continue;

	static int victim;
	victim = GetEntPropEnt(client, Prop_Send, "m_tongueVictim");
	if (!IsValidSurvivor(victim) || !IsPlayerAlive(victim))
		return Plugin_Continue;

	static float pos[3], targetPos[3], vDir[3];
	GetClientAbsOrigin(client, pos);
	GetClientAbsOrigin(victim, targetPos);
	MakeVectorFromPoints(pos, targetPos, vDir);
	GetVectorAngles(vDir, vDir);
	vDir[1] += 180.0;
	vDir[1] = angleNormalize(vDir[1]);
	
	TeleportEntity(client, NULL_VECTOR, vDir, NULL_VECTOR);
	return Plugin_Continue;
}

/**
* 获取 Smoker 舌头状态 (0=空闲, 1=无目标出手, 2=飞行中, 3=命中拉人/绞杀, 4=断舌掉落回收)
* @param client 客户端索引
* @return int 舌头状态
**/
stock int getTongueState(int client) {
	int ability = GetEntPropEnt(client, Prop_Send, "m_customAbility");
	if (ability > MaxClients && HasEntProp(ability, Prop_Send, "m_tongueState"))
		return GetEntProp(ability, Prop_Send, "m_tongueState");
	return 0;
}

/**
* 检查 Smoker 舌头是否正在出手、飞行或拉住目标（不含断舌后的掉落回收态 4）
* 不再硬编码动画序列 30/31，避免出舌飞行期或 smoker_anim_fix 覆盖序列时误判为未拉人
* @param client 客户端索引
* @return bool 舌头是否正在使用
**/
stock bool isTongueActivelyEngaged(int client) {
	if (!isAiSmoker(client))
		return false;

	int victim = GetEntPropEnt(client, Prop_Send, "m_tongueVictim");
	if (IsValidSurvivor(victim) && IsPlayerAlive(victim))
		return true;

	int state = getTongueState(client);
	return (state == 1 || state == 2 || state == 3);
}

/**
* 检查 Smoker 舌头是否伸出 (出舌、拉人、收舌), 与原版拉人定身 CTongue::IsTongueActive 的判定一致
* @param client 客户端索引
* @return bool 舌头是否伸出
**/
stock bool isTongueOut(int client) {
	if (getTongueState(client) != 0)
		return true;
	return GetEntPropEnt(client, Prop_Send, "m_tongueVictim") > 0;
}

/**
* 检查 Smoker 技能是否冷却完毕
* @param client 客户端索引
* @return bool 是否冷却完毕
**/
stock bool isSmokerReadyToAttack(int client) {
	if (!isAiSmoker(client))
		return false;

	int ability = GetEntPropEnt(client, Prop_Send, "m_customAbility");
	if (ability <= MaxClients || !IsValidEdict(ability))
		return false;

	return GetGameTime() >= GetEntPropFloat(ability, Prop_Send, "m_timestamp");
}

// ============================================================
// Bhop 连跳操作
// ============================================================
Action checkeEnableBhop(int client, int target, int& buttons, const float pos[3], const float targetPos[3], const float dist, const bool visible) {
	if (!g_cvEnableBhop.BoolValue || !isAiSmoker(client) || !IsValidSurvivor(target))
		return Plugin_Continue;
	// 无生还视野不允许连跳
	if (!g_cvBhopNoVision.BoolValue && !visible)
		return Plugin_Continue;
	if (L4D_IsPlayerStaggering(client))
		return Plugin_Continue;

	if (GetEntityMoveType(client) == MOVETYPE_LADDER || GetEntProp(client, Prop_Data, "m_nWaterLevel") > 1)
		return Plugin_Continue;
	
	static float vecVel[3], speed;
	GetEntPropVector(client, Prop_Data, "m_vecVelocity", vecVel);
	speed = SquareRoot(Pow(vecVel[0], 2.0) + Pow(vecVel[1], 2.0));
	if (speed < g_cvBhopMinSpeed.FloatValue)
		return Plugin_Continue;

	if (dist < g_cvBhopMinDist.FloatValue || dist > g_cvBhopMaxDist.FloatValue)
		return Plugin_Continue;

	static float vAbsVelVec[3], vTargetAbsVelVec[3];
	GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", vAbsVelVec);
	getSmokerTargetVelocity(target, vTargetAbsVelVec);

	// 撤离/无技能逃跑或当前速度明显背离目标时，沿自身速度方向连跳，绝不把逃跑速度反向瞬移回生还者脸上
	bool isRetreating = (g_AiSmokers[client].m_eMoveCmdMode == SMOKER_CMD_RETREAT)
		|| g_AiSmokers[client].m_bCoverActionActive
		|| (!isSmokerReadyToAttack(client) && !g_cvAntiRetreat.BoolValue && g_AiSmokers[client].m_eMoveCmdMode != SMOKER_CMD_CHASE);
	float toTargetHoriz[3], velHoriz[3];
	toTargetHoriz[0] = targetPos[0] - pos[0];
	toTargetHoriz[1] = targetPos[1] - pos[1];
	toTargetHoriz[2] = 0.0;
	velHoriz[0] = vecVel[0];
	velHoriz[1] = vecVel[1];
	velHoriz[2] = 0.0;
	bool movingTowardTarget = false;
	if (!isRetreating && visible && NormalizeVector(toTargetHoriz, toTargetHoriz) > 0.01 && NormalizeVector(velHoriz, velHoriz) > 0.01) {
		movingTowardTarget = (GetVectorDotProduct(velHoriz, toTargetHoriz) > 0.35);
	}

	if (IsClientOnGround(client)) {
		float nowEngine = GetEngineTime();
		if (nowEngine < g_AiSmokers[client].m_flNextBhopCheckTime)
			return Plugin_Continue;
		if (!nextTickPosCheck(client, movingTowardTarget, vecVel, speed)) {
			g_AiSmokers[client].m_flNextBhopCheckTime = nowEngine + BHOP_CHECK_FAIL_COOLDOWN;
			return Plugin_Continue;
		}
		static float vPredict[3], vDir[3], vFwd[3], vRight[3];
		// 不可见目标或正在远离/撤离时, 沿当前速度方向连跳加速
		if (!movingTowardTarget) {
			vFwd[0] = vecVel[0];
			vFwd[1] = vecVel[1];
			vFwd[2] = 0.0;
			NormalizeVector(vFwd, vFwd);
			vDir = vFwd;
		} else {
			// 计算目标预测位置（优先共享黑板平滑预测，无黑板时回退原速度叠加）
			float leadSec = dist / (speed + g_cvBhopImpulse.FloatValue + 1.0);
			if (leadSec < 0.15)
				leadSec = 0.15;
			else if (leadSec > 0.55)
				leadSec = 0.55;
			if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
				|| GetFeatureStatus(FeatureType_Native, "AnneAI_PredictTargetPos") != FeatureStatus_Available
				|| !AnneAI_PredictTargetPos(target, leadSec, vPredict))
			{
				AddVectors(targetPos, vTargetAbsVelVec, vPredict);
			}
			MakeVectorFromPoints(pos, vPredict, vDir);
			vDir[2] = 0.0;
			NormalizeVector(vDir, vDir);
			// vFwd 为加速度方向向量, vDir 为到目标方向向量
			vFwd = vDir;
			// 目标正注视 Smoker 且无跨特感协同窗口时做左右侧偏规避，背对或队友协同集火时直扑到位
			if (g_cvBhopSideMaxAng.FloatValue > 0.0
				&& !isSmokerCoopWindowActive(target, targetPos)
				&& isSmokerWatchedBy(client, target, SMOKER_WATCH_STRAFE_ANGLE, true)) {
				static float vFwdAng[3], yawOff;
				GetVectorAngles(vFwd, vFwdAng);
				yawOff = GetRandomFloatInRange(g_cvBhopSideMinAng.FloatValue, g_cvBhopSideMaxAng.FloatValue);
				if (!g_AiSmokers[client].m_bToggleSide)
					yawOff = -yawOff;
				g_AiSmokers[client].m_bToggleSide = !g_AiSmokers[client].m_bToggleSide;
				// 应用水平方向偏移
				vFwdAng[1] = angleNormalize(vFwdAng[1] + yawOff);
				// 转回向量
				GetAngleVectors(vFwdAng, vFwd, NULL_VECTOR, NULL_VECTOR);
			}
		}

		buttons |= IN_DUCK;
		buttons |= IN_JUMP;

		static bool fwdOnly, backOnly, leftOnly, rightOnly;
		fwdOnly = ((buttons & IN_FORWARD) && !(buttons & IN_BACK));
		backOnly = ((buttons & IN_BACK) && !(buttons & IN_FORWARD));
		leftOnly = ((buttons & IN_MOVELEFT) && !(buttons & IN_MOVERIGHT));
		rightOnly = ((buttons & IN_MOVERIGHT) && !(buttons & IN_MOVELEFT));

		// Smoker 在有生还者视野时可能也会向后走或转身逃跑, 因此只在实际逼近目标时替换前向速度向量
		if (fwdOnly) {
			if (!movingTowardTarget) {
				// 不可见或正在逃跑/绕路, vFwd 为当前速度方向, 沿当前速度方向叠加加速度
				vFwd[2] = 0.0;
				NormalizeVector(vFwd, vFwd);
				ScaleVector(vFwd, g_cvBhopImpulse.FloatValue);
				AddVectors(vAbsVelVec, vFwd, vAbsVelVec);
				clampBhopHorizontalSpeed(vAbsVelVec);
				TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, vAbsVelVec);
			} else {
				// 有生还者视野且正在逼近, 使用带左右侧偏的前向向量替换当前速度向量, 达到轨迹左右摆动效果
				NormalizeVector(vFwd, vFwd);
				ScaleVector(vFwd, (speed + g_cvBhopImpulse.FloatValue));
				AddVectors(vAbsVelVec, vFwd, vAbsVelVec);
				clampBhopHorizontalSpeed(vFwd);
				TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, vFwd);
			}
		} else if (backOnly && speed > 0.0) {
			vFwd[0] = vecVel[0];
			vFwd[1] = vecVel[1];
			vFwd[2] = 0.0;
			NormalizeVector(vFwd, vFwd);
			ScaleVector(vFwd, g_cvBhopImpulse.FloatValue);
			AddVectors(vAbsVelVec, vFwd, vAbsVelVec);
			clampBhopHorizontalSpeed(vAbsVelVec);
			// 向后连跳, 使用当前速度方向作为加速度方向
			TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, vAbsVelVec);
		} else if (rightOnly ^ leftOnly) {
			if (!movingTowardTarget) {
				// 不可见或正在远离/撤离时，纯侧移也沿已通过 nextTickPosCheck 校验的当前水平速度方向叠加加速
				vFwd[0] = vecVel[0];
				vFwd[1] = vecVel[1];
				vFwd[2] = 0.0;
				if (NormalizeVector(vFwd, vFwd) > 0.01) {
					ScaleVector(vFwd, g_cvBhopImpulse.FloatValue);
					AddVectors(vAbsVelVec, vFwd, vAbsVelVec);
					clampBhopHorizontalSpeed(vAbsVelVec);
					TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, vAbsVelVec);
				}
			} else {
				// 朝向目标且纯侧移：Source 右手系下 Fwd × Up 为右向量，确保右移向右推、左移向左推
				static float baseFwd[3];
				baseFwd[0] = vDir[0];
				baseFwd[1] = vDir[1];
				baseFwd[2] = 0.0;
				GetVectorCrossProduct(baseFwd, {0.0, 0.0, 1.0}, vRight);
				if (NormalizeVector(vRight, vRight) > 0.01) {
					ScaleVector(vRight, g_cvBhopImpulse.FloatValue * (rightOnly ? 1.0 : -1.0));
					AddVectors(vAbsVelVec, vRight, vAbsVelVec);
					clampBhopHorizontalSpeed(vAbsVelVec);
					TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, vAbsVelVec);
				}
			}
		}
		return Plugin_Changed;
	}

	// 检查空速是否大于限制速度
	if (g_cvBhopMaxSpeed.FloatValue > 0.0 && speed > g_cvBhopMaxSpeed.FloatValue) {
		NormalizeVector(vecVel, vecVel);
		ScaleVector(vecVel, g_cvBhopMaxSpeed.FloatValue);
		SetEntPropVector(client, Prop_Data, "m_vecVelocity", vecVel);
	}
	// 逃跑/撤离期间不做朝向目标的空中速度修正
	if (isRetreating)
		return Plugin_Continue;

	// 在空中的时候, 检查是否连跳过头
	static float angle, vDir[3], vAbsVelVecCpy[3];
	vAbsVelVecCpy = vAbsVelVec;
	NormalizeVector(vAbsVelVec, vAbsVelVec);
	MakeVectorFromPoints(pos, targetPos, vDir);
	NormalizeVector(vDir, vDir);
	vAbsVelVec[2] = vDir[2] = 0.0;

	static float dx, dz, pitch;
	dx = SquareRoot(Pow(targetPos[0] - pos[0], 2.0) + Pow(targetPos[1] - pos[1], 2.0));
	if (dx <= 1.0)
		return Plugin_Continue;
	dz = targetPos[2] - pos[2];
	pitch = RadToDeg(ArcTangent(dz / dx));
	// 如果玩家处在Smoker上方或者下方, 俯仰角大于 45 度, 放弃速度修正
	// if target is above or below Smoker, pitch > 45°, give up air velocity vector direction modify
	if (FloatAbs(pitch) > 45.0)
		return Plugin_Continue;

	// 计算夹角, 夹角不超过范围, 且可视, 没有按后退键才允许修正
	angle = RadToDeg(ArcCosine(GetVectorDotProduct(vAbsVelVec, vDir)));
	if (visible
		&& angle > g_cvAirVecModifyDegree.FloatValue && angle < g_cvAirVecModifyMaxDegree.FloatValue
		&& GetEngineTime() - g_AiSmokers[client].m_flLastAirModifyTime > g_cvAirVecModifyInterval.FloatValue
		&& ((buttons & IN_FORWARD) && !(buttons & IN_BACK))) {
			log.debugAll("%N triggered air speed modify, current vector angle: %.2f", client, angle);
			static float runTopSpeed;
			runTopSpeed = SDKCall(g_hSdkGetRunTopSpeed, client);
			ScaleVector(vDir, runTopSpeed + g_cvBhopImpulse.FloatValue);
			log.debugAll("%N's run top speed: %.2f, speed vec len: %.2f, new vector length: %.2f", client, runTopSpeed, speed, GetVectorLength(vDir));
			vDir[2] = vAbsVelVecCpy[2];
			// 应用新的速度方向
			TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, vDir);
			g_AiSmokers[client].m_flLastAirModifyTime = GetEngineTime();
	}

	return Plugin_Continue;
}

/**
* 起跳帧限速: 只压水平分量到 g_cvBhopMaxSpeed, 保留 Z 速度。
* 原来只在空中帧限速, 起跳那一帧可以超限, 造成单跳距离异常。
*/
stock void clampBhopHorizontalSpeed(float vel[3]) {
	static float maxSpeed, hSpeed;
	maxSpeed = g_cvBhopMaxSpeed.FloatValue;
	if (maxSpeed <= 0.0)
		return;

	hSpeed = SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]);
	if (hSpeed <= maxSpeed)
		return;

	vel[0] *= maxSpeed / hSpeed;
	vel[1] *= maxSpeed / hSpeed;
}

stock bool nextTickPosCheck(int client, bool visible, const float curVel[3], float horizSpeed) {
	if (!isAiSmoker(client))
		return false;

	float dirVel[3];
	dirVel[0] = curVel[0];
	dirVel[1] = curVel[1];
	dirVel[2] = 0.0;
	if (NormalizeVector(dirVel, dirVel) <= 0.01)
		return false;

	// 无视野角度拒绝无需任何 trace，前置可避免无效射线空烧
	if (!visible) {
		float eyeAng[3], eyeDir[3];
		GetClientEyeAngles(client, eyeAng);
		GetAngleVectors(eyeAng, eyeDir, NULL_VECTOR, NULL_VECTOR);
		eyeDir[2] = 0.0;
		if (NormalizeVector(eyeDir, eyeDir) <= 0.01)
			return false;
		float dot = GetVectorDotProduct(eyeDir, dirVel);
		if (dot > 1.0)
			dot = 1.0;
		else if (dot < -1.0)
			dot = -1.0;
		float angle = RadToDeg(ArcCosine(dot));
		if (floatIsNan(angle) || angle > g_cvBhopNoVisionMaxAng.FloatValue)
			return false;
	}

	float pos[3], endPos[3];
	GetClientAbsOrigin(client, pos);
	// 按合理跳跃水平前探距离计算终点（不再使用 1 秒超长前探），并用标准玩家 Hull（32x32）避免门口/走廊必撞
	float checkDist = horizSpeed * BHOP_CHECK_TIME_HORIZON;
	if (checkDist < BHOP_CHECK_MIN_DIST)
		checkDist = BHOP_CHECK_MIN_DIST;
	else if (checkDist > BHOP_CHECK_MAX_DIST)
		checkDist = BHOP_CHECK_MAX_DIST;
	endPos[0] = pos[0] + dirVel[0] * checkDist;
	endPos[1] = pos[1] + dirVel[1] * checkDist;
	endPos[2] = pos[2];

	static const float hullMins[3] = {-16.0, -16.0, 10.0};
	static const float hullMaxs[3] = {16.0, 16.0, 72.0};
	Handle hTrace = TR_TraceHullFilterEx(pos, endPos, hullMins, hullMaxs, MASK_PLAYERSOLID, _TraceWallFilter, client);
	float downStart[3];
	downStart = endPos;
	if (TR_StartSolid(hTrace)) {
		delete hTrace;
		return false;
	}
	if (TR_DidHit(hTrace)) {
		// 防止下次连跳速度方向撞墙 (速度方向与墙的法向量垂直为 180 度)
		float rayEndPos[3], hitNormal[3];
		TR_GetEndPosition(rayEndPos, hTrace);
		TR_GetPlaneNormal(hTrace, hitNormal);
		NormalizeVector(hitNormal, hitNormal);
		float wallDot = GetVectorDotProduct(hitNormal, dirVel);
		if (wallDot > 1.0)
			wallDot = 1.0;
		else if (wallDot < -1.0)
			wallDot = -1.0;
		if (RadToDeg(ArcCosine(wallDot)) > 165.0) {
			delete hTrace;
			return false;
		}
		downStart = rayEndPos;
	}
	delete hTrace;

	// 检测落点下方是否有地面且不会落入 trigger_hurt / 虚空
	downStart[2] += 10.0;
	float downPos[3];
	downPos = downStart;
	downPos[2] -= 1000.0;
	hTrace = TR_TraceHullFilterEx(downStart, downPos, {-16.0, -16.0, 0.0}, {16.0, 16.0, 0.0}, MASK_PLAYERSOLID, _TraceWallFilter, client);
	if (!TR_DidHit(hTrace)) {
		delete hTrace;
		return false;
	}

	int hitEnt = TR_GetEntityIndex(hTrace);
	if (IsValidEntity(hitEnt)) {
		char className[32];
		GetEntityClassname(hitEnt, className, sizeof(className));
		if (strcmp(className, "trigger_hurt", false) == 0) {
			delete hTrace;
			return false;
		}
	}
	delete hTrace;
	return true;
}

// ============================================================
// 目标缓存
// ============================================================
int getSmokerTarget(int smoker) {
	int target = GetClientOfUserId(g_AiSmokers[smoker].m_iTarget);
	return g_AiSmokers[smoker].m_bIsMove2ChangeTar ? target : AnneTarget_GetVictimOrDefault(smoker, target);
}

public Action L4D2_OnChooseVictim(int smoker, int &curTarget) {
	if (!isAiSmoker(smoker) || !IsValidSurvivor(curTarget))
		return Plugin_Continue;
	// Smoker 无能力强制追击目标且处于切换更近目标状态时, 不覆盖
	if (g_AiSmokers[smoker].m_bIsMove2ChangeTar)
		return Plugin_Continue;

	int prevTarget = GetClientOfUserId(g_AiSmokers[smoker].m_iTarget);
	if (!IsValidSurvivor(prevTarget) || prevTarget != curTarget) {
		g_AiSmokers[smoker].m_iTarget = GetClientUserId(curTarget);
		g_AiSmokers[smoker].m_flVisCacheTime = 0.0;
	}

	return Plugin_Continue;
}

// ============================================================
// Actions Hook 防止卡死、技能就绪快速恢复与 AnneSmokerCover 原生子状态机
// ============================================================
void initSmokerLocomotionAndActions() {
	shutdownSmokerLocomotion();
	g_bSmokerActionsCreateReady =
		GetFeatureStatus(FeatureType_Native, "ActionsManager.Create") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "BehaviorAction.SuspendFor") == FeatureStatus_Available;

	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "gamedata/%s.txt", LOCO_GAMEDATA);
	if (!FileExists(path))
		return;

	GameData gd = new GameData(LOCO_GAMEDATA);
	if (gd == null)
		return;

	StartPrepSDKCall(SDKCall_Raw);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "CBaseEntity::MyNextBotPointer")) {
		PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
		g_hSdkMyNextBotPointer = EndPrepSDKCall();
	}

	StartPrepSDKCall(SDKCall_Raw);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "INextBot::GetLocomotionInterface")) {
		PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
		g_hSdkGetLocomotion = EndPrepSDKCall();
	}

	StartPrepSDKCall(SDKCall_Raw);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "ILocomotion::Approach")) {
		PrepSDKCall_AddParameter(SDKType_Vector, SDKPass_ByRef);
		PrepSDKCall_AddParameter(SDKType_Float, SDKPass_Plain);
		g_hSdkLocoApproach = EndPrepSDKCall();
	}

	StartPrepSDKCall(SDKCall_Raw);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "ILocomotion::FaceTowards")) {
		PrepSDKCall_AddParameter(SDKType_Vector, SDKPass_ByRef);
		g_hSdkLocoFaceTowards = EndPrepSDKCall();
	}

	delete gd;
	g_bSmokerLocoReady = (g_hSdkMyNextBotPointer != null && g_hSdkGetLocomotion != null
		&& g_hSdkLocoApproach != null && g_hSdkLocoFaceTowards != null);
	if (!g_bSmokerLocoReady)
		shutdownSmokerLocomotion();
}

void shutdownSmokerLocomotion() {
	g_bSmokerLocoReady = false;
	delete g_hSdkMyNextBotPointer;
	g_hSdkMyNextBotPointer = null;
	delete g_hSdkGetLocomotion;
	g_hSdkGetLocomotion = null;
	delete g_hSdkLocoApproach;
	g_hSdkLocoApproach = null;
	delete g_hSdkLocoFaceTowards;
	g_hSdkLocoFaceTowards = null;
}

bool isSmokerActionCoverEnabled() {
	return g_cvActionCover != null && g_cvActionCover.BoolValue
		&& g_bSmokerLocoReady && g_bSmokerActionsCreateReady;
}

Address getSmokerLocomotionInterface(int client) {
	if (!g_bSmokerLocoReady || client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Address_Null;
	Address ent = GetEntityAddress(client);
	if (ent == Address_Null)
		return Address_Null;
	Address nb = view_as<Address>(SDKCall(g_hSdkMyNextBotPointer, ent));
	if (nb == Address_Null)
		return Address_Null;
	return view_as<Address>(SDKCall(g_hSdkGetLocomotion, nb));
}

void smokerLocoApproach(Address loco, const float goal[3], float weight = 1.0) {
	if (loco == Address_Null || g_hSdkLocoApproach == null)
		return;
	float pos[3];
	pos = goal;
	SDKCall(g_hSdkLocoApproach, loco, pos, weight);
}

void smokerLocoFaceTowards(Address loco, const float target[3]) {
	if (loco == Address_Null || g_hSdkLocoFaceTowards == null)
		return;
	float pos[3];
	pos = target;
	SDKCall(g_hSdkLocoFaceTowards, loco, pos);
}

bool isSmokerCoverHullClear(int smoker, const float from[3], const float to[3]) {
	float s[3], e[3];
	s = from;
	e = to;
	s[2] += 28.0;
	e[2] += 28.0;
	Handle tr = TR_TraceHullFilterEx(
		s,
		e,
		{-16.0, -16.0, -10.0},
		{16.0, 16.0, 24.0},
		MASK_PLAYERSOLID,
		_TraceWallFilter,
		smoker
	);
	bool blocked = TR_StartSolid(tr) || TR_DidHit(tr);
	delete tr;
	return !blocked;
}

void resolveSmokerCoverApproachGoal(int smoker, const float finalGoal[3], float outGoal[3]) {
	float selfPos[3];
	GetClientAbsOrigin(smoker, selfPos);
	if (isSmokerCoverHullClear(smoker, selfPos, finalGoal)) {
		outGoal = finalGoal;
		return;
	}

	Address curArea = getClientNavArea(smoker, TEAM_INFECTED);
	if (curArea != Address_Null && curArea != g_AiSmokers[smoker].m_pCoverCurArea) {
		g_AiSmokers[smoker].m_pCoverLastArea = g_AiSmokers[smoker].m_pCoverCurArea;
		g_AiSmokers[smoker].m_pCoverCurArea = curArea;
	}

	if (curArea != Address_Null && g_hSmokerNavScratch != null
		&& GetFeatureStatus(FeatureType_Native, "L4D_NavArea_GetAdjacentAreas") == FeatureStatus_Available) {
		float bestScore = 1.0e18;
		bool foundAdj = false;
		float bestCenter[3];

		for (int dir = 0; dir < 4; dir++) {
			g_hSmokerNavScratch.Clear();
			int n = L4D_NavArea_GetAdjacentAreas(curArea, dir, g_hSmokerNavScratch);
			for (int i = 0; i < n; i++) {
				Address adj = view_as<Address>(g_hSmokerNavScratch.Get(i));
				if (adj == Address_Null || adj == curArea)
					continue;
				float center[3];
				L4D_GetNavAreaCenter(adj, center);
				float score = GetVectorDistance(center, finalGoal);
				if (adj == g_AiSmokers[smoker].m_pCoverLastArea)
					score += 240.0;
				if (score < bestScore && isSmokerCoverHullClear(smoker, selfPos, center)) {
					bestScore = score;
					bestCenter = center;
					foundAdj = true;
				}
			}
		}
		if (foundAdj) {
			outGoal = bestCenter;
			return;
		}
	}

	outGoal = finalGoal;
}

BehaviorAction createAnneSmokerCoverAction() {
	BehaviorAction sub = ActionsManager.Create(ACT_NAME_ANNE_COVER);
	if (sub == INVALID_ACTION)
		return INVALID_ACTION;

	sub.OnStart = anneSmokerCover_OnStart;
	sub.Update = anneSmokerCover_OnUpdate;
	sub.OnEnd = anneSmokerCover_OnEnd;
	sub.OnShoved = anneSmokerCover_OnShoved;
	sub.OnInjured = anneSmokerCover_OnInjured;
	sub.OnStuck = anneSmokerCover_OnStuck;
	return sub;
}

Action trySuspendForSmokerCover(BehaviorAction action, int actor) {
	if (!isSmokerActionCoverEnabled()
		|| !g_AiSmokers[actor].m_bCoverActionWanted
		|| g_hSmokerCoverAction[actor] != INVALID_ACTION
		|| isTongueActivelyEngaged(actor)
		|| g_cvAntiRetreat.BoolValue
		|| GetEntityMoveType(actor) == MOVETYPE_LADDER
		|| L4D_IsPlayerStaggering(actor)) {
		return Plugin_Continue;
	}

	g_AiSmokers[actor].m_bCoverActionWanted = false;
	BehaviorAction sub = createAnneSmokerCoverAction();
	if (sub == INVALID_ACTION)
		return Plugin_Continue;

	return action.SuspendFor(sub, "AnneSmokerCover");
}

public void OnActionCreated(BehaviorAction action, int actor, const char[] name) {
	if (action == INVALID_ACTION || !isAiSmoker(actor))
		return;

	// 防止 Smoker 舌头被切断或松舌后卡在 TongueVictim 行为
	if (strcmp(name, ACT_NAME_TONGUE_VICTIM, false) == 0) {
		action.OnUpdate = onSmokerTongueVictimOnUpdate;
	}

	// 无条件挂钩 SmokerRetreatToCover（避免 l4d2_tongue_timer 下一帧才改冷却时漏挂）
	if (strcmp(name, ACT_NAME_RETREAT, false) == 0) {
		action.OnUpdate = onSmokerRetreatOnUpdate;
	}

	if (strcmp(name, ACT_NAME_ATTACK, false) == 0) {
		action.OnUpdate = onSmokerAttackOnUpdate;
	}
}

public void OnActionDestroyed(BehaviorAction action, int actor, const char[] name) {
	if (action == INVALID_ACTION)
		return;
	if (actor >= 1 && actor <= MaxClients) {
		if (g_hSmokerCoverAction[actor] == action) {
			g_hSmokerCoverAction[actor] = INVALID_ACTION;
			g_AiSmokers[actor].m_bCoverActionActive = false;
			g_AiSmokers[actor].m_bCoverActionWanted = false;
		}
		return;
	}
	for (int i = 1; i <= MaxClients; i++) {
		if (g_hSmokerCoverAction[i] == action) {
			g_hSmokerCoverAction[i] = INVALID_ACTION;
			g_AiSmokers[i].m_bCoverActionActive = false;
			g_AiSmokers[i].m_bCoverActionWanted = false;
		}
	}
}

Action onSmokerAttackOnUpdate(BehaviorAction action, int actor, float interval, ActionResult result) {
	if (!isAiSmoker(actor))
		return Plugin_Continue;
	return trySuspendForSmokerCover(action, actor);
}

/**
* 检测 Smoker 技能未冷却完毕且没有在使用舌头时是否卡在 TongueVictim 行为中，若卡住则结束该行为
* SmokerTongueVictim 行为每帧的更新函数
* @param action 当前动作
* @param actor 动作父实体
* @param interval 上一次调用到这次调用的间隔时间
* @param result 上一次执行子行为的返回结果
* @return Action
**/
Action onSmokerTongueVictimOnUpdate(BehaviorAction action, int actor, float interval, ActionResult result) {
	if (!isAiSmoker(actor))
		return Plugin_Continue;

	// 仅在舌头未冷却完毕且不再处于出手/飞行/拉人状态时结束残留 TongueVictim
	if (!isSmokerReadyToAttack(actor) && !isTongueActivelyEngaged(actor)) {
		action.Done((g_AiSmokers[actor].m_bTongueCutCheckPending || g_AiSmokers[actor].m_bTongueCutRetreatWanted) ? "Tongue cut, retreat" : "Tongue unavailable");
		return Plugin_Changed;
	}
	return Plugin_Continue;
}

/**
* SmokerRetreatToCover 每帧回调：
* - 绝不在 Actions 回调栈内直接调用 L4D2_CommandABot，移动命令全部交由 OnPlayerRunCmd 安全下发与复位
* - 开启 ai_smoker3_action_cover 时可直接 SuspendFor(AnneSmokerCover) 取代 BOT_CMD_MOVE，彻底消除互斥发呆
* - 技能冷却结束后若未拉人，立刻结束 Retreat 交回 SmokerAttack 寻找拉人位置
**/
Action onSmokerRetreatOnUpdate(BehaviorAction action, int actor, float interval, ActionResult result) {
	if (!isAiSmoker(actor))
		return Plugin_Continue;

	// 拉人期间不干预
	if (isTongueActivelyEngaged(actor))
		return Plugin_Continue;

	// 技能已冷却就绪，立刻退出 Retreat 回到攻击决策
	if (isSmokerReadyToAttack(actor)) {
		g_AiSmokers[actor].m_bIsMove2ChangeTar = false;
		g_AiSmokers[actor].m_bCoverActionWanted = false;
		action.Done("Tongue ready");
		return Plugin_Changed;
	}

	return trySuspendForSmokerCover(action, actor);
}

Action anneSmokerCover_OnStart(BehaviorAction action, int actor, BehaviorAction priorAction, ActionResult result) {
	if (!isAiSmoker(actor) || !isSmokerActionCoverEnabled())
		return action.Done("invalid start");

	g_hSmokerCoverAction[actor] = action;
	g_AiSmokers[actor].m_bCoverActionActive = true;
	g_AiSmokers[actor].m_bCoverActionWanted = false;
	g_AiSmokers[actor].m_flCoverStartTime = GetGameTime();
	g_AiSmokers[actor].m_flMoveProgressTime = GetEngineTime();
	GetClientAbsOrigin(actor, g_AiSmokers[actor].m_vecMoveProgressPos);
	return action.Continue();
}

Action anneSmokerCover_OnUpdate(BehaviorAction action, int actor, float interval, ActionResult result) {
	if (!isAiSmoker(actor))
		return action.Done("invalid actor");
	if (!isSmokerActionCoverEnabled())
		return action.Done("disabled");
	if (g_cvAntiRetreat.BoolValue)
		return action.Done("anti-retreat enabled");
	if (isTongueActivelyEngaged(actor))
		return action.Done("tongue engaged");
	if (GetEntityMoveType(actor) == MOVETYPE_LADDER || L4D_IsPlayerStaggering(actor))
		return action.Done("ladder or staggering");

	float nowGame = GetGameTime();
	float nowEngine = GetEngineTime();
	float smokerPos[3];
	GetClientAbsOrigin(actor, smokerPos);

	// 技能冷却就绪且目标进入绝佳拉舌窗口（非无敌帧、在射程内且可视），立刻切回拉人
	if (isSmokerReadyToAttack(actor)) {
		int target = getSmokerTarget(actor);
		if (IsValidSurvivor(target) && IsPlayerAlive(target) && !isSmokerTargetInvulnerable(target)) {
			float targetEye[3];
			GetClientEyePosition(target, targetEye);
			float dist = GetVectorDistance(smokerPos, targetEye);
			if (dist <= (g_fTongueRange * 0.95) && getCachedTargetVisibility(actor, target, targetEye, dist)) {
				g_AiSmokers[actor].m_bIsMove2ChangeTar = false;
				return action.Done("prime tongue window");
			}
		}
		if (nowGame - g_AiSmokers[actor].m_flCoverStartTime >= 0.8) {
			g_AiSmokers[actor].m_bIsMove2ChangeTar = false;
			return action.Done("tongue ready");
		}
	}

	float distToCover = GetVectorDistance(smokerPos, g_AiSmokers[actor].m_vecCoverGoal);
	if (distToCover <= RETREAT_ARRIVE_DIST)
		return action.Done("cover arrived");

	if (nowGame - g_AiSmokers[actor].m_flCoverStartTime >= RETREAT_MAX_DURATION)
		return action.Done("cover timeout");

	if (isTongueOut(actor)) {
		g_AiSmokers[actor].m_flMoveProgressTime = nowEngine;
		g_AiSmokers[actor].m_vecMoveProgressPos = smokerPos;
	} else if (GetVectorDistance(smokerPos, g_AiSmokers[actor].m_vecMoveProgressPos) >= RETREAT_STALL_DIST) {
		g_AiSmokers[actor].m_flMoveProgressTime = nowEngine;
		g_AiSmokers[actor].m_vecMoveProgressPos = smokerPos;
	} else if (nowEngine - g_AiSmokers[actor].m_flMoveProgressTime >= RETREAT_STALL_TIME) {
		g_AiSmokers[actor].m_flNextRetreatRetryTime = nowEngine + RETREAT_RETRY_COOLDOWN;
		return action.Done("cover stalled");
	}

	Address loco = getSmokerLocomotionInterface(actor);
	if (loco == Address_Null)
		return action.Done("no locomotion");

	float approachGoal[3];
	resolveSmokerCoverApproachGoal(actor, g_AiSmokers[actor].m_vecCoverGoal, approachGoal);
	smokerLocoApproach(loco, approachGoal, 1.0);

	// 接近掩体边角时提前回眸盯住生还者卡角，其余时段面向行进路点保持高速顺滑绕障
	if (distToCover <= RETREAT_ARRIVE_DIST * 1.8) {
		int target = getSmokerTarget(actor);
		if (IsValidSurvivor(target) && IsPlayerAlive(target)) {
			float targetPos[3];
			GetClientAbsOrigin(target, targetPos);
			smokerLocoFaceTowards(loco, targetPos);
		} else {
			smokerLocoFaceTowards(loco, approachGoal);
		}
	} else {
		smokerLocoFaceTowards(loco, approachGoal);
	}

	return action.Continue();
}

void anneSmokerCover_OnEnd(BehaviorAction action, int actor, BehaviorAction nextAction, ActionResult result) {
	if (actor >= 1 && actor <= MaxClients && g_hSmokerCoverAction[actor] == action) {
		g_hSmokerCoverAction[actor] = INVALID_ACTION;
		g_AiSmokers[actor].m_bCoverActionActive = false;
		g_AiSmokers[actor].m_bCoverActionWanted = false;
		g_AiSmokers[actor].m_flCoverStartTime = 0.0;
	}
}

Action anneSmokerCover_OnShoved(BehaviorAction action, int actor, int entity, ActionDesiredResult result) {
	if (actor >= 1 && actor <= MaxClients)
		g_AiSmokers[actor].m_flNextRetreatRetryTime = GetEngineTime() + COVER_ACTION_INJURED_RETRY_COOLDOWN;
	return action.TryDone(RESULT_CRITICAL, "shoved");
}

Action anneSmokerCover_OnInjured(BehaviorAction action, int actor, Address takedamageinfo, ActionDesiredResult result) {
	if (actor >= 1 && actor <= MaxClients)
		g_AiSmokers[actor].m_flNextRetreatRetryTime = GetEngineTime() + COVER_ACTION_INJURED_RETRY_COOLDOWN;
	return action.TryDone(RESULT_CRITICAL, "injured");
}

Action anneSmokerCover_OnStuck(BehaviorAction action, int actor, ActionDesiredResult result) {
	if (actor >= 1 && actor <= MaxClients)
		g_AiSmokers[actor].m_flNextRetreatRetryTime = GetEngineTime() + RETREAT_RETRY_COOLDOWN;
	return action.TryDone(RESULT_CRITICAL, "stuck");
}

stock int getClosestSurvivorAndValid(int smoker, int excludeTar = -1) {
	if (!isAiSmoker(smoker))
		return -1;

	static float pos[3], targetPos[3];
	GetClientAbsOrigin(smoker, pos);
	int bestTarget = -1;
	float bestDistSq = 1.0e18;
	for (int i = 1; i <= MaxClients; i++) {
		if (i == smoker || i == excludeTar)
			continue;
		if (!IsValidSurvivor(i) || !IsPlayerAlive(i) || IsClientPinned(i) || IsClientIncapped(i) || IsClientHanging(i))
			continue;

		GetClientAbsOrigin(i, targetPos);
		float distSq = GetVectorDistance(pos, targetPos, true);
		if (distSq < bestDistSq) {
			bestDistSq = distSq;
			bestTarget = i;
		}
	}
	return bestTarget;
}
