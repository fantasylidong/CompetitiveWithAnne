#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <colors>
#include <sdktools>

#undef REQUIRE_PLUGIN
#include <caster_system>
#include <l4dstats>
#include <confogl>
#define REQUIRE_PLUGIN

// Optional private plugin (extend/anne_status_privacy.smx) relay-entry API.
native bool AnneStatusPrivacy_IsClientViaRelay(int client);
native bool AnneStatusPrivacy_IsClientRelayKnown(int client);
native bool AnneStatusPrivacy_RequestRelayCheck(int client);

// Optional plugin_manager.smx staged-load state query.
native bool PM_IsStagedExecPending();

#define PLUGIN_VERSION               "2.0.3-coop-bandwidth-relay"
#define RATE_REAPPLY_COOLDOWN        0.5
#define RELAY_RECHECK_DELAY_SECONDS  8.0

enum L4DTeam
{
	L4DTeam_Unassigned = 0,
	L4DTeam_Spectator  = 1,
	L4DTeam_Survivor   = 2,
	L4DTeam_Infected   = 3
};

enum StatusRates
{
	RatesLimit = 0,
	RatesFree  = 1,
};

enum struct Player
{
	float       LastAdjusted;
	StatusRates Status;
	int         AppliedTick;
	int         AppliedRate;
	bool        IsApplying;
	bool        FrameRecheckQueued;
	bool        RetryTimerQueued;
	bool        RateCheckRetried;
	int         ProfileGen;
}

bool
	g_bCasterSystem,
	g_bL4DStatsAvail,
	g_bConfoglAvail,
	g_bStatusPrivacyAvail,
	g_bLateload,
	g_bCapturedNetVars,
	g_bApplyingFloor,
	g_bPolicyQueued,
	g_bUnloadingMatch,
	g_bMatchLoadSettling,
	g_bManagingCoopNbFreq,
	g_bHasSavedNbUpdateFreq,
	g_bDisabledNpcManager;

float
	g_fSavedNbUpdateFreq = 0.1,
	g_fLastAppliedCoopNbFreq = 0.1;

int
	g_iSavedNbUfOnOff = 1;

ConVar
	sv_mincmdrate,
	sv_maxcmdrate,
	sv_minupdaterate,
	sv_maxupdaterate,
	sv_minrate,
	sv_maxrate,
	sv_client_min_interp_ratio,
	sv_client_max_interp_ratio,
	g_cvMpGameMode,
	g_cvReadyCfgName,
	g_cvMatchReloaded,
	g_cvMatchChange,
	g_cvNbUpdateFrequency,
	cv_fullSpecNum,        // specrates_fulltickspecnum
	cv_forceSpec,          // specrates_force_spec
	cv_coopLimitEnable,    // specrates_coop_limit_enable
	cv_coopMidScore,       // specrates_coop_mid_score
	cv_coopHighScore,      // specrates_coop_high_score
	cv_coopNbDefault,      // specrates_coop_nb_default
	cv_coopNbHigh,         // specrates_coop_nb_high
	cv_relaySpecLimit;     // specrates_relay_spec_limit

char g_sNetVars[8][16];
Player g_Players[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name        = "Lightweight Spectating & Coop Bandwidth Limiter",
	author      = "Visor, lechuga, 东(merge), morzlee",
	description = "Per-client rate/tickrate policies for PvE coop tiers, Anne/versus, relay spectators, and dynamic coop nb_update_frequency",
	version     = PLUGIN_VERSION,
	url         = "https://github.com/fantasylidong/CompetitiveWithAnne"
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	CreateNative("SetStatusRates", Native_SetStatusRates);
	CreateNative("GetStatusRates", Native_GetStatusRates);

	MarkNativeAsOptional("AnneStatusPrivacy_IsClientViaRelay");
	MarkNativeAsOptional("AnneStatusPrivacy_IsClientRelayKnown");
	MarkNativeAsOptional("AnneStatusPrivacy_RequestRelayCheck");
	MarkNativeAsOptional("PM_IsStagedExecPending");

	g_bLateload = late;
	RegPluginLibrary("specrates");
	return APLRes_Success;
}

public void OnAllPluginsLoaded()
{
	RefreshOptionalLibraries();
	BindReadyCfgNameConVar();
	QueuePolicyRefresh();
}

public void OnLibraryRemoved(const char[] name)
{
	if (StrEqual(name, "caster_system", true))
		g_bCasterSystem = false;
	else if (StrEqual(name, "l4d_stats", true))
		g_bL4DStatsAvail = false;
	else if (StrEqual(name, "confogl", true))
		g_bConfoglAvail = false;
	else if (StrEqual(name, "anne_status_privacy", true))
		g_bStatusPrivacyAvail = false;
}

public void OnLibraryAdded(const char[] name)
{
	if (StrEqual(name, "caster_system", true))
	{
		g_bCasterSystem = true;
		RecalcAllSpectatorRates();
	}
	else if (StrEqual(name, "l4d_stats", true))
	{
		g_bL4DStatsAvail = true;
		RecalcAllClientRates(false);
		UpdateCoopNbUpdateFrequency();
	}
	else if (StrEqual(name, "confogl", true))
	{
		g_bConfoglAvail = true;
		BindReadyCfgNameConVar();
		QueuePolicyRefresh();
	}
	else if (StrEqual(name, "anne_status_privacy", true))
	{
		g_bStatusPrivacyAvail = true;
		RecalcAllSpectatorRates();
	}
}

public void OnPluginStart()
{
	LoadTranslations("specrates.phrases");

	sv_mincmdrate               = FindConVar("sv_mincmdrate");
	sv_maxcmdrate               = FindConVar("sv_maxcmdrate");
	sv_minupdaterate            = FindConVar("sv_minupdaterate");
	sv_maxupdaterate            = FindConVar("sv_maxupdaterate");
	sv_minrate                  = FindConVar("sv_minrate");
	sv_maxrate                  = FindConVar("sv_maxrate");
	sv_client_min_interp_ratio  = FindConVar("sv_client_min_interp_ratio");
	sv_client_max_interp_ratio  = FindConVar("sv_client_max_interp_ratio");
	g_cvMpGameMode              = FindConVar("mp_gamemode");
	g_cvMatchReloaded           = FindConVar("confogl_match_reloaded");
	g_cvMatchChange             = FindConVar("confogl_match_change");
	g_cvNbUpdateFrequency       = FindConVar("nb_update_frequency");
	BindReadyCfgNameConVar();

	if (sv_mincmdrate != null)    sv_mincmdrate.AddChangeHook(OnServerRateCvarChanged);
	if (sv_maxcmdrate != null)    sv_maxcmdrate.AddChangeHook(OnServerRateCvarChanged);
	if (sv_minupdaterate != null) sv_minupdaterate.AddChangeHook(OnServerRateCvarChanged);
	if (sv_maxupdaterate != null) sv_maxupdaterate.AddChangeHook(OnServerRateCvarChanged);
	if (sv_minrate != null)       sv_minrate.AddChangeHook(OnServerRateCvarChanged);
	if (sv_maxrate != null)       sv_maxrate.AddChangeHook(OnServerRateCvarChanged);
	if (g_cvMpGameMode != null)   g_cvMpGameMode.AddChangeHook(OnModeCvarChanged);

	// 旁观超额阈值：超过后（除管理员/解说）一律 30 tick
	cv_fullSpecNum = CreateConVar(
		"specrates_fulltickspecnum",
		"4",
		"旁观超过这个数量后（除管理员与解说），其余人全部30tick，无视积分",
		FCVAR_NONE, true, 0.0
	);
	cv_fullSpecNum.AddChangeHook(OnPolicyCvarChanged);

	// 全局强制旁观限速开关
	cv_forceSpec = CreateConVar(
		"specrates_force_spec",
		"0",
		"开启后：旁观均30tick；管理员/解说旁观为60tick；对局内不受影响",
		FCVAR_NONE, true, 0.0, true, 1.0
	);
	cv_forceSpec.AddChangeHook(OnPolicyCvarChanged);

	// PvE 战役带宽与刷新率限速配置
	cv_coopLimitEnable = CreateConVar(
		"specrates_coop_limit_enable",
		"1",
		"开启后：全部 PvE 战役模式按积分分级限制非管理员 tick/rate 并动态调节 nb_update_frequency",
		FCVAR_NONE, true, 0.0, true, 1.0
	);
	cv_coopLimitEnable.AddChangeHook(OnPolicyCvarChanged);

	cv_coopMidScore = CreateConVar(
		"specrates_coop_mid_score",
		"100000",
		"战役模式非管理员达到 60tick 以及提升 nb_update_frequency 所需最低积分（>=）",
		FCVAR_NONE, true, 0.0
	);
	cv_coopMidScore.AddChangeHook(OnPolicyCvarChanged);

	cv_coopHighScore = CreateConVar(
		"specrates_coop_high_score",
		"1000000",
		"战役模式非管理员达到 100tick 所需最低积分（>=）",
		FCVAR_NONE, true, 0.0
	);
	cv_coopHighScore.AddChangeHook(OnPolicyCvarChanged);

	cv_coopNbDefault = CreateConVar(
		"specrates_coop_nb_default",
		"0.1",
		"战役模式对局内无管理员且无达标高分玩家时恢复的 nb_update_frequency 默认值",
		FCVAR_NONE, true, 0.01, true, 1.0
	);
	cv_coopNbDefault.AddChangeHook(OnPolicyCvarChanged);

	cv_coopNbHigh = CreateConVar(
		"specrates_coop_nb_high",
		"0.024",
		"战役模式对局内有管理员或达标高分玩家时设置的 nb_update_frequency",
		FCVAR_NONE, true, 0.01, true, 1.0
	);
	cv_coopNbHigh.AddChangeHook(OnPolicyCvarChanged);

	cv_relaySpecLimit = CreateConVar(
		"specrates_relay_spec_limit",
		"1",
		"开启后：经中转入口连接的旁观者强制 30tick，管理员例外",
		FCVAR_NONE, true, 0.0, true, 1.0
	);
	cv_relaySpecLimit.AddChangeHook(OnPolicyCvarChanged);

	RegConsoleCmd("sm_specrates", Cmd_SetRates60, "当你分数>=30W时手动设置旁观60tick");
	RegAdminCmd("sm_adminrates", Cmd_AdminRates, ADMFLAG_GENERIC, "管理员手动提升：对局128tick/旁观100tick");

	HookEvent("player_team", OnTeamChange);

	RefreshOptionalLibraries();
	CaptureBaselineNetVars(false);

	if (g_bLateload)
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			ResetPlayerState(i);
		}
		QueuePolicyRefresh();
	}
}

public void OnPluginEnd()
{
	g_bUnloadingMatch = true;
	RestoreServerRateFloor();
	RestoreCoopNbUpdateFrequency();
}

public void OnMapStart()
{
	g_bUnloadingMatch = false;
	g_bMatchLoadSettling = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		g_Players[i].FrameRecheckQueued = false;
		g_Players[i].RetryTimerQueued = false;
		g_Players[i].RateCheckRetried = false;
		g_Players[i].ProfileGen++;
	}
	BindReadyCfgNameConVar();
}

public void OnConfigsExecuted()
{
	g_bUnloadingMatch = false;
	BindReadyCfgNameConVar();
	CaptureBaselineNetVars(true);
	QueuePolicyRefresh();
}

public void LGO_OnMatchModeLoaded()
{
	g_bUnloadingMatch = false;
	g_bMatchLoadSettling = true;
	BindReadyCfgNameConVar();
	RequestFrame(Frame_FinishMatchModeLoaded);
}

public void LGO_OnMatchModeUnloaded()
{
	g_bUnloadingMatch = true;
	g_bMatchLoadSettling = false;
	RestoreCoopNbUpdateFrequency();
	RestoreServerRateFloor();
}

void Frame_FinishMatchModeLoaded()
{
	if (!g_bMatchLoadSettling || g_bUnloadingMatch)
		return;

	g_bMatchLoadSettling = false;
	if (IsMatchTransitionInProgress())
	{
		g_bMatchLoadSettling = true;
		RequestFrame(Frame_FinishMatchModeLoaded);
		return;
	}

	g_bPolicyQueued = true;
	Frame_ApplyPolicyAfterConfigs();
}

// 多个速率 CVar 经常在同一帧被 cfg 一起覆盖，只需同步一次。
void QueuePolicyRefresh()
{
	if (g_bPolicyQueued || g_bUnloadingMatch || g_bMatchLoadSettling)
		return;

	g_bPolicyQueued = true;
	RequestFrame(Frame_ApplyPolicyAfterConfigs);
}

void Frame_ApplyPolicyAfterConfigs()
{
	if (!g_bPolicyQueued)
		return;

	g_bPolicyQueued = false;
	if (IsMatchTransitionInProgress())
		return;

	BindReadyCfgNameConVar();
	CaptureBaselineNetVars(false);
	ApplyServerRateFloor();
	UpdateCoopNbUpdateFrequency();
	RecalcAllClientRates(true, true);
}

public void OnClientPutInServer(int client)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return;

	ResetPlayerState(client);

	int userid = GetClientUserId(client);
	CreateTimer(1.0, TimerAdjustRates, userid, TIMER_FLAG_NO_MAPCHANGE);
	CreateTimer(RELAY_RECHECK_DELAY_SECONDS, TimerRecheckRelaySpectator, userid, TIMER_FLAG_NO_MAPCHANGE);

	RequestFrame(Frame_OnClientStateChanged, userid);
}

public void OnClientPostAdminCheck(int client)
{
	if (!IsValidClient(client))
		return;

	AdjustRates(client, true);
	UpdateCoopNbUpdateFrequency();
}

public void OnClientDisconnect_Post(int client)
{
	if (client > 0 && client <= MaxClients)
		ResetPlayerState(client);

	UpdateCoopNbUpdateFrequency();
	RecalcAllSpectatorRates();
}

public void l4dstats_SuccessGetPlayerTime(int client)
{
	if (!IsValidClient(client))
		return;

	AdjustRates(client, true);
	UpdateCoopNbUpdateFrequency();
}

public void AnneStatusPrivacy_OnClientRelayStatusChanged(int client, bool viaRelay)
{
	#pragma unused viaRelay

	if (!IsValidClient(client))
		return;

	if (L4D_GetClientTeam(client) == L4DTeam_Spectator)
		AdjustRates(client, true);
}

/* -------------------------- 事件与指令 -------------------------- */

void OnTeamChange(Event event, const char[] name, bool dontBroadcast)
{
	if (event.GetBool("isbot") || event.GetBool("disconnect"))
		return;

	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if (!client || !IsClientConnected(client) || IsFakeClient(client))
		return;

	// 下一帧 team 已更新：立即重算战役 nb_update_frequency 与旁观超额状态
	RequestFrame(Frame_OnClientStateChanged, userid);
	CreateTimer(1.0, TimerAdjustRates, userid, TIMER_FLAG_NO_MAPCHANGE);

	L4DTeam newTeam = view_as<L4DTeam>(event.GetInt("team"));
	if (newTeam == L4DTeam_Spectator)
	{
		CreateTimer(RELAY_RECHECK_DELAY_SECONDS, TimerRecheckRelaySpectator, userid, TIMER_FLAG_NO_MAPCHANGE);
	}
}

void Frame_OnClientStateChanged(int userid)
{
	int client = GetClientOfUserId(userid);
	if (IsValidClient(client))
	{
		AdjustRates(client, true);
		if (L4D_GetClientTeam(client) == L4DTeam_Spectator
			&& !HasAdminRateAccess(client)
			&& cv_relaySpecLimit.BoolValue
			&& !IsClientViaRelay(client))
		{
			RequestClientRelayCheck(client);
		}
	}

	RecalcAllSpectatorRates();
	UpdateCoopNbUpdateFrequency();
}

Action TimerAdjustRates(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (!IsValidClient(client))
		return Plugin_Stop;

	AdjustRates(client, true);
	UpdateCoopNbUpdateFrequency();
	return Plugin_Stop;
}

Action TimerRecheckRelaySpectator(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (!IsValidClient(client))
		return Plugin_Stop;

	if (!cv_relaySpecLimit.BoolValue || L4D_GetClientTeam(client) != L4DTeam_Spectator || HasAdminRateAccess(client))
		return Plugin_Stop;

	if (IsClientViaRelay(client))
	{
		AdjustRates(client, true);
		return Plugin_Stop;
	}

	// 兜底复查：避免进服初段恰好早于 Anne-compressor 的 3~5 秒 MySQL 上报周期
	RequestClientRelayCheck(client);
	return Plugin_Stop;
}

public void OnClientSettingsChanged(int client)
{
	if (!IsValidClient(client))
		return;

	if (g_Players[client].IsApplying)
		return;

	AdjustRates(client, false);
}

public Action Cmd_SetRates60(int client, int args)
{
	if (!IsValidClient(client))
		return Plugin_Continue;
	if (IsMatchTransitionInProgress())
		return Plugin_Handled;

	if (L4D_GetClientTeam(client) != L4DTeam_Spectator)
	{
		AdjustRates(client, true);
		CPrintToChat(client, "%t", "Specrates_SpecRatesSpectatorOnly");
		return Plugin_Handled;
	}

	bool isAdmin  = HasAdminRateAccess(client);
	bool isCaster = (g_bCasterSystem && IsClientCaster(client));

	if (cv_forceSpec != null && cv_forceSpec.BoolValue && !isAdmin && !isCaster)
	{
		ApplyRateProfile(client, 30, 10000, true);
		CPrintToChat(client, "%t", "Specrates_SpecRatesForceSpecEnabled");
		return Plugin_Handled;
	}

	if (cv_relaySpecLimit != null && cv_relaySpecLimit.BoolValue && !isAdmin && IsClientViaRelay(client))
	{
		ApplyRateProfile(client, 30, 10000, true);
		CPrintToChat(client, "%t", "Specrates_SpecRatesRelaySpectatorLimited");
		return Plugin_Handled;
	}

	if (!isAdmin && !isCaster)
	{
		if (GetClientScoreSafe(client) < 300000)
		{
			CPrintToChat(client, "%t", "Specrates_SpecRatesScoreLess30");
			return Plugin_Handled;
		}
		if (GetSpecCount() > cv_fullSpecNum.IntValue)
		{
			CPrintToChat(client, "%t", "Specrates_SpecRatesNumberSpectatorsExceeds", cv_fullSpecNum.IntValue);
			return Plugin_Handled;
		}
	}

	// 强制 60tick 旁观
	ApplyRateProfile(client, 60, 20000, true);
	CPrintToChat(client, "%t", "Specrates_SpecRatesSet60tick");
	return Plugin_Handled;
}

public Action Cmd_AdminRates(int client, int args)
{
	if (!IsValidClient(client))
		return Plugin_Continue;
	if (IsMatchTransitionInProgress())
		return Plugin_Handled;

	L4DTeam team = L4D_GetClientTeam(client);
	if (team == L4DTeam_Survivor || team == L4DTeam_Infected)
	{
		ApplyRateProfile(client, 128, GetFull128Rate(), true);
		UpdateCoopNbUpdateFrequency();
		CPrintToChat(client, "%t", "Specrates_SpecRatesAdministratorMatchSet");
	}
	else
	{
		if (cv_forceSpec != null && cv_forceSpec.BoolValue)
		{
			ApplyRateProfile(client, 60, 20000, true);
			CPrintToChat(client, "%t", "Specrates_SpecRatesSet60tick");
		}
		else
		{
			ApplyServerDefaultSpectator(client, true);
			CPrintToChat(client, "%t", "Specrates_SpecRatesAdministratorSpectatorSet");
		}
	}
	return Plugin_Handled;
}

/* -------------------------- 逻辑核心 -------------------------- */

void AdjustRates(int client, bool force, bool refreshBounds = false)
{
	if (!IsValidClient(client) || IsMatchTransitionInProgress())
		return;

	L4DTeam team     = L4D_GetClientTeam(client);
	bool   isAdmin   = HasAdminRateAccess(client);
	bool   isCaster  = (g_bCasterSystem && IsClientCaster(client));
	int    score     = GetClientScoreSafe(client);

	int targetTick = 0;
	int targetRate = 0;

	if (team == L4DTeam_Survivor || team == L4DTeam_Infected)
	{
		if (isAdmin)
		{
			targetTick = 128;
			targetRate = GetFull128Rate();
		}
		else if (IsCoopBandwidthPolicyActive())
		{
			int highScore = cv_coopHighScore.IntValue;
			int midScore  = cv_coopMidScore.IntValue;

			if (score >= highScore)
			{
				targetTick = 100;
				targetRate = GetFull100Rate();
			}
			else if (score >= midScore)
			{
				targetTick = 60;
				targetRate = 60000;
			}
			else
			{
				// 30tick 也为尸潮等大快照预留带宽。
				targetTick = 30;
				targetRate = 60000;
			}
		}
		else
		{
			// Anne 系列与传统对抗：非管理员统一 100tick
			targetTick = 100;
			targetRate = GetFull100Rate();
		}
	}
	else if (team == L4DTeam_Spectator)
	{
		// 1. 全局强制旁观限速优先：管理员/解说 = 60；其他 = 30
		if (cv_forceSpec != null && cv_forceSpec.BoolValue)
		{
			if (isAdmin || isCaster)
			{
				targetTick = 60;
				targetRate = 20000;
			}
			else
			{
				targetTick = 30;
				targetRate = 10000;
			}
		}
		// 2. 走中转入口的旁观者：除管理员外一律 30tick
		else if (cv_relaySpecLimit != null && cv_relaySpecLimit.BoolValue && !isAdmin && IsClientViaRelay(client))
		{
			targetTick = 30;
			targetRate = 10000;
		}
		// 3. 旁观人数超额时：除管理员/解说外一律 30tick
		else if (!isAdmin && !isCaster && GetSpecCount() > cv_fullSpecNum.IntValue)
		{
			targetTick = 30;
			targetRate = 10000;
		}
		// 4. 管理员/解说（直连或管理员豁免）：服务器默认（通常 100tick）
		else if (isAdmin || isCaster)
		{
			ApplyServerDefaultSpectator(client, force, refreshBounds);
			return;
		}
		// 5. 非管理员直连旁观：>= 30W -> 60tick，否则 30tick
		else if (score >= 300000)
		{
			targetTick = 60;
			targetRate = 20000;
		}
		else
		{
			targetTick = 30;
			targetRate = 10000;
		}
	}
	else
	{
		return;
	}

	ApplyRateProfile(client, targetTick, targetRate, force, refreshBounds);
}

void ApplyServerDefaultSpectator(int client, bool force, bool refreshBounds = false)
{
	int defaultTick = StringToInt(g_sNetVars[3]);
	if (defaultTick <= 0)
		defaultTick = 100;
	if (defaultTick > 100)
		defaultTick = 100;

	ApplyRateProfile(client, defaultTick, GetFull100Rate(), force, refreshBounds);
}

void ApplyRateProfile(int client, int tick, int rateBytes, bool force, bool refreshBounds = false, bool fromRetryTimer = false)
{
	if (!IsValidClient(client) || tick <= 0 || rateBytes <= 0)
		return;

	float now = GetEngineTime();
	if (now - g_Players[client].LastAdjusted >= RATE_REAPPLY_COOLDOWN)
		g_Players[client].RateCheckRetried = false;

	bool syncBounds = refreshBounds || g_Players[client].AppliedTick != tick || g_Players[client].AppliedRate != rateBytes;
	if (!force && !syncBounds && (g_Players[client].FrameRecheckQueued || g_Players[client].RetryTimerQueued))
		return;

	char current[16];
	bool updateNeedsWrite = !GetClientInfo(client, "cl_updaterate", current, sizeof(current))
		|| StringToInt(current) != tick;
	bool cmdNeedsWrite = !GetClientInfo(client, "cl_cmdrate", current, sizeof(current))
		|| StringToInt(current) != tick;
	int dataRate = GetClientDataRate(client);
	bool rateNeedsWrite = dataRate != rateBytes
		|| (GetClientInfo(client, "rate", current, sizeof(current)) && current[0] != '\0' && StringToInt(current) != rateBytes);
	if (!syncBounds && !rateNeedsWrite && !cmdNeedsWrite && !updateNeedsWrite)
		return;

	// 真正换档和显式强制写入不受冷却影响；冷却期内同档漂移仅排队一次 0.5s 补查。
	if (!force && !syncBounds && now - g_Players[client].LastAdjusted < RATE_REAPPLY_COOLDOWN)
	{
		if (!g_Players[client].RetryTimerQueued && !g_Players[client].RateCheckRetried)
		{
			g_Players[client].RetryTimerQueued = true;
			DataPack pack;
			CreateDataTimer(RATE_REAPPLY_COOLDOWN, Timer_RecheckClientRate, pack, TIMER_FLAG_NO_MAPCHANGE);
			pack.WriteCell(GetClientUserId(client));
			pack.WriteCell(g_Players[client].ProfileGen);
		}
		return;
	}

	char sTick[16], sRate[16];
	IntToString(tick, sTick, sizeof(sTick));
	IntToString(rateBytes, sRate, sizeof(sRate));

	g_Players[client].IsApplying   = true;
	g_Players[client].LastAdjusted = now;
	g_Players[client].AppliedTick  = tick;
	g_Players[client].AppliedRate  = rateBytes;
	if (syncBounds)
	{
		g_Players[client].ProfileGen++;
		g_Players[client].RetryTimerQueued = false;
	}

	// 全局复制可能覆盖个人上下限，即使此时 userinfo 仍与目标一致。
	if (syncBounds)
	{
		if (sv_mincmdrate != null)    sv_mincmdrate.ReplicateToClient(client, sTick);
		if (sv_maxcmdrate != null)    sv_maxcmdrate.ReplicateToClient(client, sTick);
		if (sv_minupdaterate != null) sv_minupdaterate.ReplicateToClient(client, sTick);
		if (sv_maxupdaterate != null) sv_maxupdaterate.ReplicateToClient(client, sTick);
		if (sv_minrate != null)       sv_minrate.ReplicateToClient(client, sRate);
		if (sv_maxrate != null)       sv_maxrate.ReplicateToClient(client, sRate);
	}

	// 从旁观回到对局时优先解除低 rate。
	if (rateNeedsWrite)
		SetClientInfo(client, "rate", sRate);
	if (cmdNeedsWrite)
		SetClientInfo(client, "cl_cmdrate", sTick);
	if (updateNeedsWrite)
		SetClientInfo(client, "cl_updaterate", sTick);

	g_Players[client].IsApplying = false;
	g_Players[client].RateCheckRetried = fromRetryTimer;
	if (syncBounds && !g_Players[client].FrameRecheckQueued)
	{
		g_Players[client].FrameRecheckQueued = true;
		RequestFrame(Frame_RecheckClientRate, GetClientUserId(client));
	}
}

void Frame_RecheckClientRate(int userid)
{
	int client = GetClientOfUserId(userid);
	if (!IsValidClient(client) || !g_Players[client].FrameRecheckQueued)
		return;

	g_Players[client].FrameRecheckQueued = false;
	if (IsMatchTransitionInProgress() || g_Players[client].AppliedTick <= 0 || g_Players[client].AppliedRate <= 0)
		return;

	// 换档后的下一帧直接绕过冷却修补漂移，抢在 ratemonitor 0.1s 换队检查前生效；
	// syncBounds 为 false，不会再次排入下一帧复查。
	ApplyRateProfile(client, g_Players[client].AppliedTick, g_Players[client].AppliedRate, true, false, false);
}

Action Timer_RecheckClientRate(Handle timer, DataPack pack)
{
	pack.Reset();
	int userid = pack.ReadCell();
	int gen = pack.ReadCell();

	int client = GetClientOfUserId(userid);
	if (!IsValidClient(client) || gen != g_Players[client].ProfileGen)
		return Plugin_Stop;

	g_Players[client].RetryTimerQueued = false;
	if (IsMatchTransitionInProgress() || g_Players[client].AppliedTick <= 0 || g_Players[client].AppliedRate <= 0)
		return Plugin_Stop;

	// 冷却窗口内的单次兜底补查：以当前档位为准，避免旧回调把快速换队的玩家写回上一档。
	ApplyRateProfile(client, g_Players[client].AppliedTick, g_Players[client].AppliedRate, true, false, true);
	return Plugin_Stop;
}

/* -------------------------- 战役 nb_update_frequency 动态控制 -------------------------- */

void UpdateCoopNbUpdateFrequency()
{
	if (IsMatchTransitionInProgress())
		return;

	if (!IsCoopBandwidthPolicyActive())
	{
		RestoreCoopNbUpdateFrequency();
		return;
	}

	if (g_cvNbUpdateFrequency == null)
		g_cvNbUpdateFrequency = FindConVar("nb_update_frequency");

	if (g_cvNbUpdateFrequency == null)
		return;

	if (!g_bManagingCoopNbFreq)
	{
		g_fSavedNbUpdateFreq = g_cvNbUpdateFrequency.FloatValue;
		g_bHasSavedNbUpdateFreq = true;
	}

	// 防呆：若战役模式中仍加载了 l4d2_npc_manager，记录原值并关闭其接管以使 nb_update_frequency 真正生效
	ConVar cvNbUfOnOff = FindConVar("nb_uf_onoff");
	if (cvNbUfOnOff != null && cvNbUfOnOff.IntValue != 0)
	{
		if (!g_bDisabledNpcManager)
			g_iSavedNbUfOnOff = cvNbUfOnOff.IntValue;
		g_bDisabledNpcManager = true;
		cvNbUfOnOff.SetInt(0);
	}

	bool hasQualifiedActivePlayer = HasQualifiedCoopActivePlayer();
	float targetFreq = hasQualifiedActivePlayer ? cv_coopNbHigh.FloatValue : cv_coopNbDefault.FloatValue;

	g_bManagingCoopNbFreq = true;
	g_fLastAppliedCoopNbFreq = targetFreq;
	if (FloatAbs(g_cvNbUpdateFrequency.FloatValue - targetFreq) > 0.0001)
		g_cvNbUpdateFrequency.SetFloat(targetFreq);
}

void RestoreCoopNbUpdateFrequency()
{
	if (g_bDisabledNpcManager)
	{
		ConVar cvNbUfOnOff = FindConVar("nb_uf_onoff");
		if (cvNbUfOnOff != null && cvNbUfOnOff.IntValue == 0)
		{
			int restoreVal = (g_iSavedNbUfOnOff > 0) ? g_iSavedNbUfOnOff : 1;
			cvNbUfOnOff.SetInt(restoreVal);
		}
		g_bDisabledNpcManager = false;
	}

	if (g_bManagingCoopNbFreq && g_bHasSavedNbUpdateFreq)
	{
		if (g_cvNbUpdateFrequency == null)
			g_cvNbUpdateFrequency = FindConVar("nb_update_frequency");

		// 仅当 nb_update_frequency 仍为本插件设置的战役值时才回调恢复，避免覆盖新模式（如 confogl_rates.cfg）的显式设定
		if (g_cvNbUpdateFrequency != null
			&& FloatAbs(g_cvNbUpdateFrequency.FloatValue - g_fLastAppliedCoopNbFreq) <= 0.0001
			&& FloatAbs(g_cvNbUpdateFrequency.FloatValue - g_fSavedNbUpdateFreq) > 0.0001)
		{
			g_cvNbUpdateFrequency.SetFloat(g_fSavedNbUpdateFreq);
		}
	}

	ResetCoopNbTracking();
}

void ResetCoopNbTracking()
{
	g_bManagingCoopNbFreq = false;
	g_bHasSavedNbUpdateFreq = false;
	g_bDisabledNpcManager = false;
	g_iSavedNbUfOnOff = 1;
}

bool IsMatchTransitionInProgress()
{
	if (g_bUnloadingMatch || g_bMatchLoadSettling)
		return true;

	if (GetFeatureStatus(FeatureType_Native, "PM_IsStagedExecPending") == FeatureStatus_Available
		&& PM_IsStagedExecPending())
	{
		return true;
	}

	if (g_cvMatchReloaded == null)
		g_cvMatchReloaded = FindConVar("confogl_match_reloaded");
	if (g_cvMatchReloaded != null && g_cvMatchReloaded.BoolValue)
		return true;

	if (g_cvMatchChange == null)
		g_cvMatchChange = FindConVar("confogl_match_change");
	if (g_cvMatchChange != null)
	{
		char pendingMatch[64];
		g_cvMatchChange.GetString(pendingMatch, sizeof(pendingMatch));
		TrimString(pendingMatch);
		if (pendingMatch[0] != '\0')
			return true;
	}

	return false;
}

bool HasQualifiedCoopActivePlayer()
{
	int midScore = cv_coopMidScore.IntValue;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsValidClient(i))
			continue;

		// 旁观者不触发提频，保持默认 0.1
		L4DTeam team = L4D_GetClientTeam(i);
		if (team != L4DTeam_Survivor && team != L4DTeam_Infected)
			continue;

		if (HasAdminRateAccess(i))
			return true;

		if (GetClientScoreSafe(i) >= midScore)
			return true;
	}
	return false;
}

/* -------------------------- 模式识别 -------------------------- */

bool IsCoopBandwidthPolicyActive()
{
	if (cv_coopLimitEnable == null || !cv_coopLimitEnable.BoolValue)
		return false;

	return IsPveCampaignMode();
}

bool IsPveCampaignMode()
{
	// 1. Anne 系列模式（虽然 mp_gamemode 是 versus，这里显式排除以防扩展配置）
	if (IsAnneSeriesMatchMode())
		return false;

	// 2. 其余模式按 mp_gamemode 判定：对抗/清道夫类不限速，其余 PvE 战役/写实/绝境/突变均限速
	if (g_cvMpGameMode == null)
		g_cvMpGameMode = FindConVar("mp_gamemode");

	if (g_cvMpGameMode == null)
		return false;

	char mode[64];
	g_cvMpGameMode.GetString(mode, sizeof(mode));
	TrimString(mode);

	if (mode[0] == '\0')
		return false;

	if (StrEqual(mode, "versus", false)
		|| StrEqual(mode, "teamversus", false)
		|| StrEqual(mode, "scavenge", false)
		|| StrEqual(mode, "teamscavenge", false)
		|| StrEqual(mode, "realismversus", false)
		|| StrEqual(mode, "teamrealismversus", false)
		|| StrEqual(mode, "mutation12", false)
		|| StrEqual(mode, "mutation13", false)
		|| StrEqual(mode, "mutation15", false)
		|| StrEqual(mode, "mutation18", false)
		|| StrEqual(mode, "mutation19", false))
	{
		return false;
	}

	return true;
}

bool IsAnneSeriesMatchMode()
{
	if (g_bConfoglAvail
		&& GetFeatureStatus(FeatureType_Native, "LGO_IsMatchModeLoaded") == FeatureStatus_Available
		&& !LGO_IsMatchModeLoaded())
	{
		return false;
	}

	BindReadyCfgNameConVar();
	if (g_cvReadyCfgName == null)
		return false;

	char cfgName[128];
	g_cvReadyCfgName.GetString(cfgName, sizeof(cfgName));
	if (cfgName[0] == '\0')
		return false;

	// AnneCoop、AnneRealism 和 AnneMutation4 仍使用战役分档。
	return StrContains(cfgName, "AnneHappy", false) != -1
		|| StrContains(cfgName, "AllCharger", false) != -1
		|| StrContains(cfgName, "1vHunters", false) != -1
		|| StrContains(cfgName, "WitchParty", false) != -1
		|| StrContains(cfgName, "Alone", false) != -1;
}

void BindReadyCfgNameConVar()
{
	if (g_cvReadyCfgName != null)
		return;

	g_cvReadyCfgName = FindConVar("l4d_ready_cfg_name");
	if (g_cvReadyCfgName != null)
		g_cvReadyCfgName.AddChangeHook(OnModeCvarChanged);
}

/* -------------------------- 服务器底层速率底限管理 -------------------------- */

int GetServerTickRateSafe()
{
	float interval = GetTickInterval();
	if (interval <= 0.0)
		return 100;

	int tick = RoundToNearest(1.0 / interval);
	return tick > 0 ? tick : 100;
}

void CaptureBaselineNetVars(bool allowRefreshFromExternal)
{
	if (g_bApplyingFloor)
		return;

	int serverTick = GetServerTickRateSafe();
	bool isHighTickServer = serverTick > 30;
	if (!g_bCapturedNetVars)
	{
		if (sv_mincmdrate != null)              sv_mincmdrate.GetString(g_sNetVars[0], sizeof(g_sNetVars[]));
		if (sv_maxcmdrate != null)              sv_maxcmdrate.GetString(g_sNetVars[1], sizeof(g_sNetVars[]));
		if (sv_minupdaterate != null)           sv_minupdaterate.GetString(g_sNetVars[2], sizeof(g_sNetVars[]));
		if (sv_maxupdaterate != null)           sv_maxupdaterate.GetString(g_sNetVars[3], sizeof(g_sNetVars[]));
		if (sv_minrate != null)                 sv_minrate.GetString(g_sNetVars[4], sizeof(g_sNetVars[]));
		if (sv_maxrate != null)                 sv_maxrate.GetString(g_sNetVars[5], sizeof(g_sNetVars[]));
		if (sv_client_min_interp_ratio != null) sv_client_min_interp_ratio.GetString(g_sNetVars[6], sizeof(g_sNetVars[]));
		if (sv_client_max_interp_ratio != null) sv_client_max_interp_ratio.GetString(g_sNetVars[7], sizeof(g_sNetVars[]));

		// 避免在已被降底限后的热重载或 !rmatch 恢复期间把 30 / 10000 误存为原始基线。
		if (StringToInt(g_sNetVars[1]) <= 0)
			IntToString(serverTick, g_sNetVars[1], sizeof(g_sNetVars[]));
		if (StringToInt(g_sNetVars[3]) <= 0)
			IntToString(serverTick, g_sNetVars[3], sizeof(g_sNetVars[]));

		if (isHighTickServer)
		{
			int fallbackMinTick = serverTick > 100 ? 100 : serverTick;
			int maxCmd = StringToInt(g_sNetVars[1]);
			int maxUpd = StringToInt(g_sNetVars[3]);
			int minCmdFallback = (maxCmd > 30 && maxCmd < fallbackMinTick) ? maxCmd : fallbackMinTick;
			int minUpdFallback = (maxUpd > 30 && maxUpd < fallbackMinTick) ? maxUpd : fallbackMinTick;
			int minRateFallback = fallbackMinTick * 1000;

			if (StringToInt(g_sNetVars[0]) <= 30)
				IntToString(minCmdFallback, g_sNetVars[0], sizeof(g_sNetVars[]));
			if (StringToInt(g_sNetVars[2]) <= 30)
				IntToString(minUpdFallback, g_sNetVars[2], sizeof(g_sNetVars[]));
			if (StringToInt(g_sNetVars[4]) <= 10000)
				IntToString(minRateFallback, g_sNetVars[4], sizeof(g_sNetVars[]));
		}

		if (g_sNetVars[5][0] == '\0' || StringToInt(g_sNetVars[5]) < 0)
			IntToString(serverTick * 1000, g_sNetVars[5], sizeof(g_sNetVars[]));

		g_bCapturedNetVars = true;
		return;
	}

	if (!allowRefreshFromExternal)
		return;

	char buf[16];
	if (sv_mincmdrate != null)
	{
		sv_mincmdrate.GetString(buf, sizeof(buf));
		if (!isHighTickServer || StringToInt(buf) > 30)
			strcopy(g_sNetVars[0], sizeof(g_sNetVars[]), buf);
	}
	if (sv_maxcmdrate != null)
	{
		sv_maxcmdrate.GetString(buf, sizeof(buf));
		if (StringToInt(buf) > 0)
			strcopy(g_sNetVars[1], sizeof(g_sNetVars[]), buf);
	}
	if (sv_minupdaterate != null)
	{
		sv_minupdaterate.GetString(buf, sizeof(buf));
		if (!isHighTickServer || StringToInt(buf) > 30)
			strcopy(g_sNetVars[2], sizeof(g_sNetVars[]), buf);
	}
	if (sv_maxupdaterate != null)
	{
		sv_maxupdaterate.GetString(buf, sizeof(buf));
		if (StringToInt(buf) > 0)
			strcopy(g_sNetVars[3], sizeof(g_sNetVars[]), buf);
	}
	if (sv_minrate != null)
	{
		sv_minrate.GetString(buf, sizeof(buf));
		if (!isHighTickServer || StringToInt(buf) > 10000)
			strcopy(g_sNetVars[4], sizeof(g_sNetVars[]), buf);
	}
	if (sv_maxrate != null)
	{
		sv_maxrate.GetString(buf, sizeof(buf));
		if (buf[0] != '\0' && StringToInt(buf) >= 0)
			strcopy(g_sNetVars[5], sizeof(g_sNetVars[]), buf);
	}
}

void ApplyServerRateFloor()
{
	if (IsMatchTransitionInProgress())
		return;

	g_bApplyingFloor = true;
	if (sv_minupdaterate != null && sv_minupdaterate.IntValue > 30)
		sv_minupdaterate.SetInt(30);
	if (sv_mincmdrate != null && sv_mincmdrate.IntValue > 30)
		sv_mincmdrate.SetInt(30);
	if (sv_minrate != null && sv_minrate.IntValue > 10000)
		sv_minrate.SetInt(10000);
	g_bApplyingFloor = false;
}

void RestoreServerRateFloor()
{
	if (!g_bCapturedNetVars)
		return;

	g_bApplyingFloor = true;
	if (sv_mincmdrate != null && g_sNetVars[0][0] != '\0')
		sv_mincmdrate.SetString(g_sNetVars[0]);
	if (sv_minupdaterate != null && g_sNetVars[2][0] != '\0')
		sv_minupdaterate.SetString(g_sNetVars[2]);
	if (sv_minrate != null && g_sNetVars[4][0] != '\0')
		sv_minrate.SetString(g_sNetVars[4]);
	g_bApplyingFloor = false;

	// 全局上限本身没变，需撤销已下发的个人上下限，并清掉残留复查状态。
	for (int i = 1; i <= MaxClients; i++)
	{
		g_Players[i].FrameRecheckQueued = false;
		g_Players[i].RetryTimerQueued = false;
		g_Players[i].RateCheckRetried = false;
		g_Players[i].ProfileGen++;

		if (!IsValidClient(i) || g_Players[i].AppliedTick == 0)
			continue;

		if (sv_mincmdrate != null && g_sNetVars[0][0] != '\0')    sv_mincmdrate.ReplicateToClient(i, g_sNetVars[0]);
		if (sv_maxcmdrate != null && g_sNetVars[1][0] != '\0')    sv_maxcmdrate.ReplicateToClient(i, g_sNetVars[1]);
		if (sv_minupdaterate != null && g_sNetVars[2][0] != '\0') sv_minupdaterate.ReplicateToClient(i, g_sNetVars[2]);
		if (sv_maxupdaterate != null && g_sNetVars[3][0] != '\0') sv_maxupdaterate.ReplicateToClient(i, g_sNetVars[3]);
		if (sv_minrate != null && g_sNetVars[4][0] != '\0')       sv_minrate.ReplicateToClient(i, g_sNetVars[4]);
		if (sv_maxrate != null && g_sNetVars[5][0] != '\0')       sv_maxrate.ReplicateToClient(i, g_sNetVars[5]);
		g_Players[i].AppliedTick = 0;
		g_Players[i].AppliedRate = 0;
	}
}

void OnServerRateCvarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if (g_bApplyingFloor)
		return;

	int val = StringToInt(newValue);
	bool isHighTickServer = GetServerTickRateSafe() > 30;
	if (convar == sv_mincmdrate)
	{
		if (!isHighTickServer || val > 30)
			strcopy(g_sNetVars[0], sizeof(g_sNetVars[]), newValue);
	}
	else if (convar == sv_maxcmdrate)
	{
		if (val > 0)
			strcopy(g_sNetVars[1], sizeof(g_sNetVars[]), newValue);
	}
	else if (convar == sv_minupdaterate)
	{
		if (!isHighTickServer || val > 30)
			strcopy(g_sNetVars[2], sizeof(g_sNetVars[]), newValue);
	}
	else if (convar == sv_maxupdaterate)
	{
		if (val > 0)
			strcopy(g_sNetVars[3], sizeof(g_sNetVars[]), newValue);
	}
	else if (convar == sv_minrate)
	{
		if (!isHighTickServer || val > 10000)
			strcopy(g_sNetVars[4], sizeof(g_sNetVars[]), newValue);
	}
	else if (convar == sv_maxrate)
	{
		if (newValue[0] != '\0' && val >= 0)
			strcopy(g_sNetVars[5], sizeof(g_sNetVars[]), newValue);
	}

	QueuePolicyRefresh();
}

int GetFull100Rate()
{
	int baseMin = StringToInt(g_sNetVars[4]);
	if (baseMin >= 60000 && baseMin <= 128000)
		return baseMin;
	return 100000;
}

int GetFull128Rate()
{
	int baseMax = StringToInt(g_sNetVars[5]);
	if (baseMax >= 100000)
		return baseMax;
	return 128000;
}

/* -------------------------- 工具函数 -------------------------- */

void RefreshOptionalLibraries()
{
	g_bCasterSystem       = LibraryExists("caster_system");
	g_bL4DStatsAvail      = LibraryExists("l4d_stats");
	g_bConfoglAvail       = LibraryExists("confogl");
	g_bStatusPrivacyAvail = LibraryExists("anne_status_privacy");
}

void ResetPlayerState(int client)
{
	if (client <= 0 || client > MaxClients)
		return;

	g_Players[client].LastAdjusted = 0.0;
	g_Players[client].Status       = RatesLimit;
	g_Players[client].AppliedTick  = 0;
	g_Players[client].AppliedRate  = 0;
	g_Players[client].IsApplying   = false;
	g_Players[client].FrameRecheckQueued = false;
	g_Players[client].RetryTimerQueued   = false;
	g_Players[client].RateCheckRetried   = false;
	g_Players[client].ProfileGen++;
}

void OnModeCvarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if (IsMatchTransitionInProgress())
		return;

	QueuePolicyRefresh();
}

void OnPolicyCvarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	RecalcAllClientRates(true);
	UpdateCoopNbUpdateFrequency();
}

void RecalcAllClientRates(bool force, bool refreshBounds = false)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClient(i))
			AdjustRates(i, force, refreshBounds);
	}
}

void RecalcAllSpectatorRates()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClient(i) && L4D_GetClientTeam(i) == L4DTeam_Spectator)
			AdjustRates(i, true);
	}
}

int GetSpecCount()
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClient(i) && L4D_GetClientTeam(i) == L4DTeam_Spectator)
			count++;
	}
	return count;
}

bool HasAdminRateAccess(int client)
{
	return CheckCommandAccess(client, "sm_adminrates", ADMFLAG_GENERIC);
}

int GetClientScoreSafe(int client)
{
	if (!g_bL4DStatsAvail || !IsValidClient(client))
		return 0;

	if (GetFeatureStatus(FeatureType_Native, "l4dstats_IsClientScoreReady") == FeatureStatus_Available
		&& l4dstats_IsClientScoreReady(client) == 0)
	{
		return 0;
	}

	if (GetFeatureStatus(FeatureType_Native, "l4dstats_GetClientScore") != FeatureStatus_Available)
		return 0;

	return l4dstats_GetClientScore(client);
}

bool IsClientViaRelay(int client)
{
	if (!g_bStatusPrivacyAvail || !IsValidClient(client))
		return false;

	if (GetFeatureStatus(FeatureType_Native, "AnneStatusPrivacy_IsClientViaRelay") != FeatureStatus_Available)
		return false;

	return AnneStatusPrivacy_IsClientViaRelay(client);
}

void RequestClientRelayCheck(int client)
{
	if (!g_bStatusPrivacyAvail || !IsValidClient(client))
		return;

	if (GetFeatureStatus(FeatureType_Native, "AnneStatusPrivacy_RequestRelayCheck") != FeatureStatus_Available)
		return;

	AnneStatusPrivacy_RequestRelayCheck(client);
}

// Natives
int Native_SetStatusRates(Handle plugin, int numParams)
{
	int         client = GetNativeCell(1);
	StatusRates status = view_as<StatusRates>(GetNativeCell(2));

	if (client > 0 && client <= MaxClients)
	{
		g_Players[client].Status = status;
		AdjustRates(client, true);
	}
	return 0;
}

any Native_GetStatusRates(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients)
		return RatesLimit;

	return g_Players[client].Status;
}

bool IsValidClient(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client);
}

stock L4DTeam L4D_GetClientTeam(int client)
{
	return view_as<L4DTeam>(GetClientTeam(client));
}
