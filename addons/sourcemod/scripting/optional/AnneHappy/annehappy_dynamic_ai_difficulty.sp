#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <anne_db>
#include <anne_ai_version>
#include <colors>
#undef REQUIRE_PLUGIN
#include <confogl>
#include <l4dstats>
#define REQUIRE_PLUGIN

native bool PM_IsStagedExecPending();

#define PLUGIN_VERSION "2027.01.02.1"
#define TEAM_SURVIVOR 2
#define AI_DIFFICULTY_LIBRARY "annehappy_dynamic_ai_difficulty"
#define DEFAULT_CONFIG_PATH "configs/AnneHappy/dynamic_ai_difficulty.cfg"
#define DEFAULT_THRESHOLD_DB_CONFIG "l4dstats"
#define DEFAULT_THRESHOLD_TABLE "ai_dynamic_ppm_thresholds"
#define MIN_AUTO_DIFFICULTY_LEVEL 2
#define MAX_AUTO_DIFFICULTY_LEVEL 4
#define LEGACY_MIN_AUTO_DIFFICULTY_LEVEL 1
#define LEGACY_MAX_AUTO_DIFFICULTY_LEVEL 5
#define LEGACY_DEFAULT_HARD_PPM 43.23
#define MAX_DIFFICULTY_LEVEL 6

ConVar g_cvEnable;
ConVar g_cvCheckInterval;
ConVar g_cvLevel2PPM;
ConVar g_cvLevel3PPM;
ConVar g_cvLevel4PPM;
ConVar g_cvLevel5PPM;
ConVar g_cvFixedLevel;
ConVar g_cvConfigPath;
ConVar g_cvAnneVersion;
ConVar g_cvUseQuarterStats;
ConVar g_cvQuarterMinMinutes;
ConVar g_cvThresholdMode;
ConVar g_cvThresholdDbConfig;
ConVar g_cvThresholdTable;
ConVar g_cvThresholdMaxAge;
ConVar g_cvEnforceInterval;
ConVar g_cvTankBhopOverride;
ConVar g_cvSurvivorMaxIncaps;
ConVar g_cvAnnounce;
ConVar g_cvDebug;
ConVar g_cvCurrentLevel;
ConVar g_cvCurrentMode;
ConVar g_cvCurrentPPM;
ConVar g_cvCurrentLocked;

Database g_hThresholdDb = null;
Handle g_hTimer = null;
Handle g_hThresholdDbReconnectTimer = null;
Handle g_hThresholdDbKeepAliveTimer = null;
int g_iThresholdDbGeneration;
ArrayList g_aControlledCvars = null;
StringMap g_mControlledCvarBaselines = null;
StringMap g_mControlledCvarWrites = null;
ArrayList g_aProfileCvarOrder = null;
StringMap g_mProfileCvarSeen = null;
StringMap g_mLevelProfiles[MAX_DIFFICULTY_LEVEL + 1];
bool g_bLevelSectionPresent[MAX_DIFFICULTY_LEVEL + 1];
bool g_bProfilesLoaded = false;
char g_sLoadedConfigPath[PLATFORM_MAX_PATH];
float g_fNextCheckAt = 0.0;
float g_fNextEnforceAt = 0.0;
float g_fDbLevel2PPM = 0.0;
float g_fDbLevel3PPM = 0.0;
float g_fDbLevel4PPM = 0.0;
float g_fDbLevel5PPM = 0.0;
float g_fCurrentPPM = 0.0;
int g_iCurrentLevel = 0;
int g_iCurrentMode = 0;
int g_iDbThresholdSampleCount = 0;
int g_iDbThresholdUpdatedAt = 0;
int g_iNextThresholdRefreshAt = 0;
bool g_bDifficultyLocked = false;
bool g_bPendingAutoApply = false;
bool g_bSurvivorsLeftStartArea = false;
bool g_bRoundStartSeen = false;
bool g_bThresholdDbConnecting = false;
bool g_bThresholdSchemaReady = false;
bool g_bThresholdQueryInFlight = false;
bool g_bThresholdRefreshPending = false;
bool g_bDbThresholdReady = false;
bool g_bConfigsExecuted = false;
bool g_bDeferredConfigApply = false;
bool g_bMatchUnloading = false;
bool g_bAnneVersionHooked = false;
char g_sDbThresholdSource[32];

#define THRESHOLD_DB_RECONNECT_DELAY 10.0
#define THRESHOLD_DB_KEEPALIVE_INTERVAL 45.0

public Plugin myinfo =
{
    name = "AnneHappy Dynamic AI Difficulty",
    author = "morzlee + ChatGPT",
    description = "根据生还者积分/游玩时间(PPM)动态调整 AnneHappy 特感难度",
    version = PLUGIN_VERSION,
    url = "https://github.com/fantasylidong/CompetitiveWithAnne"
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    RegPluginLibrary(AI_DIFFICULTY_LIBRARY);
    MarkNativeAsOptional("PM_IsStagedExecPending");
    return APLRes_Success;
}

public void OnPluginStart()
{
	LoadTranslations("annehappy_dynamic_ai_difficulty.phrases");
    g_cvEnable = CreateConVar("ah_ai_dynamic_enable", "1", "是否启用 AnneHappy 动态难度", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cvCheckInterval = CreateConVar("ah_ai_dynamic_check_interval", "5.0", "回合定档前，每隔多少秒从 l4d_stats 重试检查一次平均 PPM", FCVAR_NONE, true, 1.0, true, 60.0);
    g_cvLevel2PPM = CreateConVar("ah_ai_dynamic_ppm_normal", "30.89", "26-07/26-08 归档六档模式进入普通难度(2)的 PPM 阈值（现版四档自动最低档已收敛为普通 2）", FCVAR_NONE, true, 0.0);
    g_cvLevel3PPM = CreateConVar("ah_ai_dynamic_ppm_hard", "30.89", "进入困难难度(3)的 l4d_stats 平均 PPM 阈值（对应每日 p60）", FCVAR_NONE, true, 0.0);
    g_cvLevel4PPM = CreateConVar("ah_ai_dynamic_ppm_expert", "63.70", "进入专家难度(4)的 l4d_stats 平均 PPM 阈值（对应每日 p90）", FCVAR_NONE, true, 0.0);
    g_cvLevel5PPM = CreateConVar("ah_ai_dynamic_ppm_extreme", "77.57", "26-07/26-08 归档六档模式进入极限难度(5)的 PPM 阈值（现版四档极限档已归并至专家 4）", FCVAR_NONE, true, 0.0);
    g_cvFixedLevel = CreateConVar("ah_ai_dynamic_fixed_level", "0", "固定动态难度：0=自动，2=普通，3=困难，4=专家，6=音理（归档 26-07/26-08 支持 1=简单/5=极限，现版自动归并至 2/4）", FCVAR_NONE, true, 0.0, true, 6.0);
    g_cvConfigPath = CreateConVar("ah_ai_dynamic_config", DEFAULT_CONFIG_PATH, "难度配置文件路径，相对 addons/sourcemod", FCVAR_NONE);
    g_cvConfigPath.AddChangeHook(OnDynamicProfileSourceChanged);
    BindAnneVersionCvar();
    g_cvUseQuarterStats = CreateConVar("ah_ai_dynamic_use_quarter_stats", "0", "是否优先使用季度积分/季度时间计算玩家 PPM；当前季度数据失真时应关闭", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cvQuarterMinMinutes = CreateConVar("ah_ai_dynamic_quarter_min_minutes", "300", "玩家本季度样本低于该分钟数时回退使用总积分 PPM", FCVAR_NONE, true, 0.0);
    g_cvThresholdMode = CreateConVar("ah_ai_dynamic_threshold_mode", "1", "PPM 阈值来源：0=使用本 cfg 固定阈值，1=从数据库读取每日分位阈值", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cvThresholdDbConfig = CreateConVar("ah_ai_dynamic_threshold_db_config", DEFAULT_THRESHOLD_DB_CONFIG, "每日 PPM 阈值数据库配置名，对应 databases.cfg", FCVAR_NONE);
    g_cvThresholdTable = CreateConVar("ah_ai_dynamic_threshold_table", DEFAULT_THRESHOLD_TABLE, "每日 PPM 阈值表名，只允许字母数字下划线", FCVAR_NONE);
    g_cvThresholdMaxAge = CreateConVar("ah_ai_dynamic_threshold_max_age", "172800", "数据库阈值最大有效秒数；0=不检查过期，默认2天", FCVAR_NONE, true, 0.0);
    g_cvEnforceInterval = CreateConVar("ah_ai_dynamic_enforce_interval", "0.0", "难度锁定后每隔多少秒重刷当前档位 cvar；0=关闭，避免覆盖投票或手动 sm_cvar", FCVAR_NONE, true, 0.0, true, 60.0);
    g_cvTankBhopOverride = CreateConVar("ah_ai_dynamic_tank_bhop_override", "-1", "Tank 连跳覆盖：-1=跟随档位配置，0=强制关闭，1=强制开启", FCVAR_NONE, true, -1.0, true, 1.0);
    g_cvSurvivorMaxIncaps = CreateConVar("ah_ai_dynamic_survivor_max_incaps", "2", "动态难度应用时强制恢复的生还者最大倒地次数；-1=不处理", FCVAR_NONE, true, -1.0, true, 10.0);
    g_cvAnnounce = CreateConVar("ah_ai_dynamic_announce", "1", "调档时是否在聊天框提示", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cvDebug = CreateConVar("ah_ai_dynamic_debug", "0", "是否输出动态难度调试日志", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cvCurrentLevel = CreateConVar("ah_ai_dynamic_current_level", "0", "当前回合动态难度：0=未定档，2=普通，3=困难，4=专家，6=音理", FCVAR_DONTRECORD, true, 0.0, true, 6.0);
    g_cvCurrentMode = CreateConVar("ah_ai_dynamic_current_mode", "0", "当前回合动态难度来源：0=自动，1=固定", FCVAR_DONTRECORD, true, 0.0, true, 1.0);
    g_cvCurrentPPM = CreateConVar("ah_ai_dynamic_current_ppm", "0.0", "当前回合自动定档使用的平均个人 PPM；固定模式为 0", FCVAR_DONTRECORD, true, 0.0);
    g_cvCurrentLocked = CreateConVar("ah_ai_dynamic_current_locked", "0", "当前回合动态难度是否已经锁定", FCVAR_DONTRECORD, true, 0.0, true, 1.0);
    ConVar versionCvar = CreateConVar("ah_ai_dynamic_version", PLUGIN_VERSION, "AnneHappy Dynamic AI Difficulty version", FCVAR_NONE | FCVAR_DONTRECORD);
    versionCvar.SetString(PLUGIN_VERSION, false, false);

    HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
    HookEvent("player_team", Event_PlayerTeam);
    HookEvent("player_left_start_area", Event_PlayerLeftStartArea, EventHookMode_PostNoCopy);

    RegConsoleCmd("sm_aippm", Cmd_ShowPPM, "显示当前 AnneHappy 动态难度和 PPM");
    RegAdminCmd("sm_aidiff", Cmd_SetDifficulty, ADMFLAG_CONFIG, "sm_aidiff <0|2|3|4|6> 设置动态难度；0=自动，2=普通，3=困难，4=专家，6=音理");
    RegAdminCmd("sm_aidiff_reload", Cmd_ReloadDifficulty, ADMFLAG_CONFIG, "重新读取难度配置并应用当前难度");

    StartDifficultyTimer();
}

bool IsConfoglMatchLoadPending()
{
    ConVar reloaded = FindConVar("confogl_match_reloaded");
    if (reloaded != null && reloaded.BoolValue)
        return true;

    if (GetFeatureStatus(FeatureType_Native, "PM_IsStagedExecPending") == FeatureStatus_Available
        && PM_IsStagedExecPending())
        return true;

    if (GetFeatureStatus(FeatureType_Native, "LGO_IsMatchModeLoaded") == FeatureStatus_Available
        && !LGO_IsMatchModeLoaded())
        return true;

    return false;
}

public void OnAllPluginsLoaded()
{
    BindAnneVersionCvar();
}

void BindAnneVersionCvar()
{
    if (g_cvAnneVersion == null)
        g_cvAnneVersion = FindConVar("AnnePluginVersion");
    if (g_cvAnneVersion != null && !g_bAnneVersionHooked)
    {
        g_cvAnneVersion.AddChangeHook(OnDynamicProfileSourceChanged);
        g_bAnneVersionHooked = true;
    }
}

void OnDynamicProfileSourceChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    if (StrEqual(oldValue, newValue))
        return;

    ClearProfileCache();
    if (g_bMatchUnloading || !g_bConfigsExecuted || !g_cvEnable.BoolValue || g_bDeferredConfigApply || IsConfoglMatchLoadPending())
        return;

    if (g_iCurrentMode == 1 && g_cvFixedLevel.IntValue > 0)
    {
        int fixedLevel = ClampLevel(g_cvFixedLevel.IntValue);
        if (ApplyDifficulty(fixedLevel, true))
            PublishCurrentDifficulty();
        return;
    }

    if (!TryApplyAutoDifficulty(true, ShouldLockAutoDifficulty()))
    {
        if (ApplyDifficulty(GetMinAutoDifficultyLevel(), true))
        {
            g_iCurrentMode = 0;
            g_fCurrentPPM = 0.0;
            PublishCurrentDifficulty();
        }
    }
}

bool UsesLegacySixTierDifficulty()
{
    return AnneAI_IsArchivedVersion();
}

int GetMinAutoDifficultyLevel()
{
    return UsesLegacySixTierDifficulty() ? LEGACY_MIN_AUTO_DIFFICULTY_LEVEL : MIN_AUTO_DIFFICULTY_LEVEL;
}

public void OnConfigsExecuted()
{
    BindAnneVersionCvar();
    g_bConfigsExecuted = true;
    StartDifficultyTimer();
    RequestThresholdRefresh(true);

    // Wait until Confogl finishes confogl.cfg / confogl_setcvars so writing
    // controlled CVars (such as tongue_miss_delay) never pollutes Confogl's CVSE_oldval.
    if (IsConfoglMatchLoadPending())
    {
        g_bDeferredConfigApply = true;
        return;
    }

    g_bDeferredConfigApply = false;
    EnforceSurvivorLifeCvars();
    PrepareRoundDifficulty(true);
}

public void Frame_ApplyAfterMatchLoaded(any data)
{
    if (g_bMatchUnloading || !g_bConfigsExecuted || !g_bDeferredConfigApply)
        return;

    if (IsConfoglMatchLoadPending())
    {
        RequestFrame(Frame_ApplyAfterMatchLoaded);
        return;
    }

    g_bDeferredConfigApply = false;
    EnforceSurvivorLifeCvars();
    PrepareRoundDifficulty(true);
}

public void OnMapEnd()
{
    RestoreControlledCvars(true);
    g_bConfigsExecuted = false;
    g_bDeferredConfigApply = false;
    g_bRoundStartSeen = false;
    StopDifficultyTimer();
    // 数据库连接跨图复用，不在过图时断开；若有跨图在途查询，保留锁直至回调自然收尾。
}

public void LGO_OnMatchModeLoaded()
{
    g_bMatchUnloading = false;
    if (g_bDeferredConfigApply && g_bConfigsExecuted)
        RequestFrame(Frame_ApplyAfterMatchLoaded);
}

public void LGO_OnMatchModeUnloaded()
{
    // 先撤销档位覆盖，再由 Confogl 恢复进入模式前的值。
    g_bMatchUnloading = true;
    g_bDeferredConfigApply = false;
    StopDifficultyTimer();
    RestoreControlledCvars(true);
}

public void OnPluginEnd()
{
    if (g_bAnneVersionHooked && g_cvAnneVersion != null)
    {
        g_cvAnneVersion.RemoveChangeHook(OnDynamicProfileSourceChanged);
        g_bAnneVersionHooked = false;
    }
    StopDifficultyTimer();
    RestoreControlledCvars(true);
    g_bThresholdRefreshPending = false;
    StopThresholdDbReconnect();
    CloseThresholdDb();
    // SourceMod 不会在插件卸载时删除已创建的 ConVar。把状态位清零，
    // 避免 server_name / HUD / text 继续读取残留档位造成房间名污染。
    ClearPublishedDifficulty();
}

void StartDifficultyTimer()
{
    if (g_bMatchUnloading || g_hTimer != null)
        return;

    g_hTimer = CreateTimer(5.0, Timer_CheckDifficulty, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

void StopDifficultyTimer()
{
    if (g_hTimer == null)
        return;

    KillTimer(g_hTimer);
    g_hTimer = null;
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
    g_bRoundStartSeen = true;
    g_fNextCheckAt = 0.0;
    g_fNextEnforceAt = 0.0;
    g_fCurrentPPM = 0.0;
    g_iCurrentLevel = 0;
    g_iCurrentMode = 0;
    g_bDifficultyLocked = false;
    g_bPendingAutoApply = true;
    g_bSurvivorsLeftStartArea = false;
    PublishCurrentDifficulty();
    EnforceSurvivorLifeCvars();

    RequestThresholdRefresh(false);
    PrepareRoundDifficulty(true);
}

public void Event_PlayerLeftStartArea(Event event, const char[] name, bool dontBroadcast)
{
    g_bSurvivorsLeftStartArea = true;

    if (!g_cvEnable.BoolValue)
        return;

    if (g_cvFixedLevel.IntValue > 0)
    {
        if (g_bDifficultyLocked)
            return;

        ApplyFixedDifficultyIfNeeded(true);
        if (!g_bDifficultyLocked)
        {
            g_bPendingAutoApply = true;
            return;
        }

        if (g_cvAnnounce.BoolValue)
            CPrintLevelPhraseToChatAll("DynamicAIDifficulty_DynamicDifficultyRoundLocked", g_iCurrentLevel);
        return;
    }

    // The round-start result is provisional because team changes can finish after
    // round_start. Recalculate from the exact survivor roster before locking.
    if (!TryApplyAutoDifficulty(true, true))
    {
        if (!ApplyDifficulty(GetMinAutoDifficultyLevel(), true))
        {
            g_bPendingAutoApply = true;
            return;
        }

        g_iCurrentMode = 0;
        g_fCurrentPPM = 0.0;
    }

    g_bDifficultyLocked = true;
    g_bPendingAutoApply = false;
    PublishCurrentDifficulty();

    if (g_cvAnnounce.BoolValue)
    {
        CPrintLevelPhraseToChatAll("DynamicAIDifficulty_DynamicDifficultyRoundLocked", g_iCurrentLevel);
    }
}

public void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
    if (!g_cvEnable.BoolValue || g_cvFixedLevel.IntValue > 0 || g_bSurvivorsLeftStartArea)
        return;

    int oldTeam = event.GetInt("oldteam");
    int newTeam = event.GetInt("team");
    if (oldTeam != TEAM_SURVIVOR && newTeam != TEAM_SURVIVOR)
        return;

    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client > 0 && IsFakeClient(client))
        return;

    // A survivor joining, leaving, or switching to spectator invalidates the
    // provisional PPM snapshot. The repeating timer will refresh it in saferoom.
    g_bDifficultyLocked = false;
    g_bPendingAutoApply = true;
    g_fNextCheckAt = 0.0;
    g_fCurrentPPM = 0.0;
    PublishCurrentDifficulty();
}

public Action Timer_CheckDifficulty(Handle timer)
{
    if (!g_bConfigsExecuted || !g_cvEnable.BoolValue || g_bDeferredConfigApply || IsConfoglMatchLoadPending())
        return Plugin_Continue;

    float now = GetGameTime();
    if (g_bDifficultyLocked)
    {
        EnforceLockedDifficulty(now);
        return Plugin_Continue;
    }

    if (!g_bPendingAutoApply)
        return Plugin_Continue;

    if (g_fNextCheckAt > now)
        return Plugin_Continue;

    g_fNextCheckAt = now + g_cvCheckInterval.FloatValue;

    if (ApplyFixedDifficultyIfNeeded(false))
        return Plugin_Continue;

    TryApplyAutoDifficulty(false, ShouldLockAutoDifficulty());
    return Plugin_Continue;
}

void EnforceLockedDifficulty(float now)
{
    if (g_iCurrentLevel <= 0)
        return;

    float interval = g_cvEnforceInterval.FloatValue;
    if (interval <= 0.0 || g_fNextEnforceAt > now)
        return;

    g_fNextEnforceAt = now + interval;
    int applied;
    bool success = ApplyProfileCvars(g_iCurrentLevel, applied);
    if (success && g_cvDebug.BoolValue)
        LogMessage("[AnneHappyAI] enforced locked level=%d applied=%d", g_iCurrentLevel, applied);
    else if (!success)
        LogError("[AnneHappyAI] failed to enforce locked level=%d", g_iCurrentLevel);
}

void PrepareRoundDifficulty(bool silent)
{
    if (!g_bConfigsExecuted || !g_cvEnable.BoolValue || g_bDifficultyLocked || g_bDeferredConfigApply || IsConfoglMatchLoadPending())
        return;

    if (ApplyFixedDifficultyIfNeeded(silent))
        return;

    if (g_iCurrentLevel <= 0)
    {
        if (!ApplyDifficulty(GetMinAutoDifficultyLevel(), true))
        {
            g_bPendingAutoApply = true;
            return;
        }

        g_iCurrentMode = 0;
        g_fCurrentPPM = 0.0;
        PublishCurrentDifficulty();
    }

    g_bPendingAutoApply = true;
    TryApplyAutoDifficulty(silent, ShouldLockAutoDifficulty());
}

bool ShouldLockAutoDifficulty()
{
    // If the plugin was loaded mid-round, round_start was not observable and
    // there may be no later saferoom event available to finalize the result.
    return !g_bRoundStartSeen || g_bSurvivorsLeftStartArea;
}

bool ApplyFixedDifficultyIfNeeded(bool silent)
{
    int fixedLevel = g_cvFixedLevel.IntValue;
    if (fixedLevel <= 0)
        return false;

    if (!ApplyDifficulty(ClampLevel(fixedLevel), true))
    {
        g_bPendingAutoApply = true;
        return true;
    }

    g_bDifficultyLocked = true;
    g_bPendingAutoApply = false;
    g_iCurrentMode = 1;
    g_fCurrentPPM = 0.0;
    PublishCurrentDifficulty();

    if (!silent && g_cvAnnounce.BoolValue)
    {
        CPrintLevelPhraseToChatAll("DynamicAIDifficulty_FixedDynamicDifficulty", g_iCurrentLevel);
    }

    return true;
}

bool TryApplyAutoDifficulty(bool silent, bool lockDifficulty = false)
{
    if (ShouldWaitForThresholdRefresh())
    {
        g_bPendingAutoApply = true;
        return false;
    }

    if (!StatsNativeReady())
    {
        g_bPendingAutoApply = true;
        return false;
    }

    int players;
    int totalScore;
    int totalMinutes;
    int quarterPlayers;
    int fallbackPlayers;
    float ppm;
    if (!GetSurvivorStatsPPM(ppm, players, totalScore, totalMinutes, quarterPlayers, fallbackPlayers))
    {
        g_bPendingAutoApply = true;
        return false;
    }

    int level = GetLevelForPPM(ppm);
    if (!ApplyDifficulty(level, silent, ppm, totalScore, totalMinutes, players, quarterPlayers, fallbackPlayers))
    {
        g_bPendingAutoApply = true;
        return false;
    }

    g_bDifficultyLocked = lockDifficulty;
    g_bPendingAutoApply = false;
    g_iCurrentMode = 0;
    g_fCurrentPPM = ppm;
    PublishCurrentDifficulty();

    if (g_cvDebug.BoolValue)
        LogMessage("[AnneHappyAI] stats_players=%d quarter_players=%d fallback_players=%d score=%d minutes=%d avg_player_ppm=%.2f level=%d", players, quarterPlayers, fallbackPlayers, totalScore, totalMinutes, ppm, g_iCurrentLevel);

    return true;
}

public Action Cmd_ShowPPM(int client, int args)
{
    if (!StatsNativeReady())
    {
        ReplyToCommand(client, "[AnneHappyAI] l4d_stats native 不可用，暂时无法计算 PPM。");
        return Plugin_Handled;
    }

    int players;
    int totalScore;
    int totalMinutes;
    int quarterPlayers;
    int fallbackPlayers;
    float ppm;
    if (!GetSurvivorStatsPPM(ppm, players, totalScore, totalMinutes, quarterPlayers, fallbackPlayers))
    {
        ReplyToCommand(client, "[AnneHappyAI] 当前没有可用的真人生还者 l4d_stats 数据。");
        return Plugin_Handled;
    }

    int transTarget = client > 0 ? client : LANG_SERVER;
    char levelName[16];
    char thresholdSource[48];
    char thresholdValues[64];
    char lockedLabel[16];
    GetLevelName(g_iCurrentLevel, levelName, sizeof(levelName), client);
    GetThresholdSourceName(thresholdSource, sizeof(thresholdSource));
    Format(lockedLabel, sizeof(lockedLabel), "%T", g_bDifficultyLocked ? "DynamicAIDifficulty_LockedYes" : "DynamicAIDifficulty_LockedNo", transTarget);
    if (UsesLegacySixTierDifficulty())
    {
        float ppmNormal, ppmHard, ppmExpert, ppmExtreme;
        GetLegacyActiveThresholds(ppmNormal, ppmHard, ppmExpert, ppmExtreme);
        FormatEx(thresholdValues, sizeof(thresholdValues), "%.2f/%.2f/%.2f/%.2f", ppmNormal, ppmHard, ppmExpert, ppmExtreme);
    }
    else
    {
        float ppmHard;
        float ppmExpert;
        GetActiveThresholds(ppmHard, ppmExpert);
        FormatEx(thresholdValues, sizeof(thresholdValues), "%.2f/%.2f", ppmHard, ppmExpert);
    }

    ReplyToCommand(client, "%T", "DynamicAIDifficulty_ShowPPMStatus", transTarget,
        g_iCurrentLevel, levelName, ppm, totalScore, totalMinutes, players, quarterPlayers, fallbackPlayers,
        thresholdSource, thresholdValues, lockedLabel, g_cvFixedLevel.IntValue);
    return Plugin_Handled;
}

public Action Cmd_SetDifficulty(int client, int args)
{
    if (args < 1)
    {
        int transTarget = client > 0 ? client : LANG_SERVER;
        ReplyToCommand(client, "%T",
            UsesLegacySixTierDifficulty() ? "DynamicAIDifficulty_UsageSixTier" : "DynamicAIDifficulty_UsageFourTier",
            transTarget);
        return Plugin_Handled;
    }

    char arg[8];
    GetCmdArg(1, arg, sizeof(arg));
    int level = StringToInt(arg);
    if (level <= 0)
    {
        g_cvFixedLevel.SetInt(0, true, false);
        // Server console/RCON is an operational override and must apply immediately.
        if (g_bSurvivorsLeftStartArea && client != 0)
        {
            ReplyToCommand(client, "[AnneHappyAI] 已切换为自动难度，将从下一回合开始生效；当前回合难度不变。");
            if (g_cvAnnounce.BoolValue)
                CPrintToChatAll("%t", "DynamicAIDifficulty_SwitchedAutomaticDifficultyTakeEffect");
            return Plugin_Handled;
        }

        g_iCurrentMode = 0;
        g_fCurrentPPM = 0.0;
        g_bDifficultyLocked = false;
        g_bPendingAutoApply = true;

        if (!TryApplyAutoDifficulty(false, ShouldLockAutoDifficulty()))
        {
            // Do not retain a fixed high-tier profile while automatic PPM data is unavailable.
            ApplyDifficulty(GetMinAutoDifficultyLevel(), true);
            PublishCurrentDifficulty();
        }

        ReplyToCommand(client, "[AnneHappyAI] 已切换为自动难度。");
        if (g_cvAnnounce.BoolValue)
            CPrintToChatAll("%t", "DynamicAIDifficulty_SwitchedAutomaticDifficulty");
        return Plugin_Handled;
    }

    level = ClampLevel(level);
    g_cvFixedLevel.SetInt(level, true, false);
    if (g_bSurvivorsLeftStartArea && client != 0)
    {
        char levelName[16];
        GetLevelName(level, levelName, sizeof(levelName), client);
        ReplyToCommand(client, "[AnneHappyAI] 已固定难度为 %d(%s)，将从下一回合开始生效；当前回合难度不变。", level, levelName);
        if (g_cvAnnounce.BoolValue)
            CPrintLevelPhraseToChatAll("DynamicAIDifficulty_DifficultyNextRoundFixedDifficulty", level);
        return Plugin_Handled;
    }

    if (!ApplyDifficulty(level, true))
    {
        g_bPendingAutoApply = true;
        ReplyToCommand(client, "[AnneHappyAI] 应用固定难度失败，当前回合不会锁定新难度；请检查动态难度配置和日志。档位=%d。", level);
        return Plugin_Handled;
    }

    g_bDifficultyLocked = true;
    g_bPendingAutoApply = false;
    g_iCurrentMode = 1;
    g_fCurrentPPM = 0.0;
    PublishCurrentDifficulty();

    char levelName[16];
    GetLevelName(level, levelName, sizeof(levelName), client);
    ReplyToCommand(client, "[AnneHappyAI] 已固定难度为 %d(%s)", level, levelName);
    if (g_cvAnnounce.BoolValue)
        CPrintLevelPhraseToChatAll("DynamicAIDifficulty_DifficultyCurrentRoundFixed", level);
    return Plugin_Handled;
}

public Action Cmd_ReloadDifficulty(int client, int args)
{
    RequestThresholdRefresh(true);

    if (g_iCurrentLevel <= 0)
    {
        LoadDifficultyProfiles(true);
        ReplyToCommand(client, "[AnneHappyAI] 当前还没有定档，无法重载应用。");
        return Plugin_Handled;
    }

    int applied;
    if (!ApplyProfileCvars(g_iCurrentLevel, applied, true))
    {
        ReplyToCommand(client, "[AnneHappyAI] 重载当前难度 %d 失败，未确认新的 cvar 状态；请检查日志。", g_iCurrentLevel);
        return Plugin_Handled;
    }

    ReplyToCommand(client, "[AnneHappyAI] 已重新读取配置并应用当前难度 %d，应用 %d 个 cvar。", g_iCurrentLevel, applied);
    return Plugin_Handled;
}

void ClearPublishedDifficulty()
{
    g_iCurrentLevel = 0;
    g_iCurrentMode = 0;
    g_fCurrentPPM = 0.0;
    g_bDifficultyLocked = false;
    if (g_cvCurrentLevel != null)
        PublishCurrentDifficulty();
}

void PublishCurrentDifficulty()
{
    g_cvCurrentLevel.SetInt(g_iCurrentLevel, false, false);
    g_cvCurrentMode.SetInt(g_iCurrentMode, false, false);
    g_cvCurrentPPM.SetFloat(g_fCurrentPPM, false, false);
    g_cvCurrentLocked.SetInt(g_bDifficultyLocked ? 1 : 0, false, false);
}

bool StatsNativeReady()
{
    return GetFeatureStatus(FeatureType_Native, "l4dstats_GetClientScore") == FeatureStatus_Available
        && GetFeatureStatus(FeatureType_Native, "l4dstats_GetClientPlayTime") == FeatureStatus_Available;
}

bool QuarterStatsReady()
{
    return GetFeatureStatus(FeatureType_Native, "l4dstats_GetClientQuarterScore") == FeatureStatus_Available
        && GetFeatureStatus(FeatureType_Native, "l4dstats_GetClientQuarterPlayTime") == FeatureStatus_Available;
}

bool GetSurvivorStatsPPM(float &ppm, int &players, int &totalScore, int &totalMinutes, int &quarterPlayers, int &fallbackPlayers)
{
    ppm = 0.0;
    players = 0;
    totalScore = 0;
    totalMinutes = 0;
    quarterPlayers = 0;
    fallbackPlayers = 0;

    bool quarterReady = g_cvUseQuarterStats.BoolValue && QuarterStatsReady();
    int minQuarterMinutes = g_cvQuarterMinMinutes.IntValue;
    float totalPlayerPPM = 0.0;

    for (int client = 1; client <= MaxClients; client++)
    {
        if (!IsClientInGame(client) || IsFakeClient(client) || GetClientTeam(client) != TEAM_SURVIVOR)
            continue;

        int selectedScore;
        int selectedMinutes;
        bool selectedQuarter = false;
        if (quarterReady)
        {
            int quarterMinutes = l4dstats_GetClientQuarterPlayTime(client);
            if (quarterMinutes >= minQuarterMinutes)
            {
                selectedScore = l4dstats_GetClientQuarterScore(client);
                selectedMinutes = quarterMinutes;
                selectedQuarter = true;
            }
            else
            {
                selectedScore = l4dstats_GetClientScore(client);
                selectedMinutes = l4dstats_GetClientPlayTime(client);
            }
        }
        else
        {
            selectedScore = l4dstats_GetClientScore(client);
            selectedMinutes = l4dstats_GetClientPlayTime(client);
        }

        if (selectedMinutes <= 0)
            continue;

        if (selectedScore < 0)
            selectedScore = 0;

        players++;
        if (selectedQuarter)
            quarterPlayers++;
        else
            fallbackPlayers++;

        totalScore += selectedScore;
        totalMinutes += selectedMinutes;
        totalPlayerPPM += float(selectedScore) / float(selectedMinutes);
    }

    if (players <= 0)
        return false;

    ppm = totalPlayerPPM / float(players);
    return true;
}

int GetLevelForPPM(float ppm)
{
    if (UsesLegacySixTierDifficulty())
    {
        int legacyLevel = LEGACY_MIN_AUTO_DIFFICULTY_LEVEL;
        float ppmNormal, ppmHardLegacy, ppmExpertLegacy, ppmExtreme;
        GetLegacyActiveThresholds(ppmNormal, ppmHardLegacy, ppmExpertLegacy, ppmExtreme);

        if (ppm >= ppmExtreme)
            legacyLevel = LEGACY_MAX_AUTO_DIFFICULTY_LEVEL;
        else if (ppm >= ppmExpertLegacy)
            legacyLevel = 4;
        else if (ppm >= ppmHardLegacy)
            legacyLevel = 3;
        else if (ppm >= ppmNormal)
            legacyLevel = 2;

        return ClampLevel(legacyLevel, LEGACY_MAX_AUTO_DIFFICULTY_LEVEL);
    }

    int level = MIN_AUTO_DIFFICULTY_LEVEL;
    float ppmHard;
    float ppmExpert;
    GetActiveThresholds(ppmHard, ppmExpert);

    if (ppm >= ppmExpert)
        level = MAX_AUTO_DIFFICULTY_LEVEL;
    else if (ppm >= ppmHard)
        level = 3;

    return ClampLevel(level, MAX_AUTO_DIFFICULTY_LEVEL);
}

void GetLegacyActiveThresholds(float &ppmNormal, float &ppmHard, float &ppmExpert, float &ppmExtreme)
{
    if (UseDbThresholds())
    {
        ppmNormal = g_fDbLevel2PPM;
        ppmHard = g_fDbLevel3PPM;
        ppmExpert = g_fDbLevel4PPM;
        ppmExtreme = g_fDbLevel5PPM;
        return;
    }

    ppmNormal = g_cvLevel2PPM.FloatValue;
    ppmHard = g_cvLevel3PPM.FloatValue;
    if (ppmHard <= ppmNormal)
        ppmHard = LEGACY_DEFAULT_HARD_PPM;
    ppmExpert = g_cvLevel4PPM.FloatValue;
    ppmExtreme = g_cvLevel5PPM.FloatValue;
}

void GetActiveThresholds(float &ppmHard, float &ppmExpert)
{
    if (UseDbThresholds())
    {
        ppmHard = g_fDbLevel2PPM;
        ppmExpert = g_fDbLevel4PPM;
        return;
    }

    ppmHard = g_cvLevel3PPM.FloatValue;
    ppmExpert = g_cvLevel4PPM.FloatValue;
}

bool UseDbThresholds()
{
    if (!g_cvThresholdMode.BoolValue || !g_bDbThresholdReady)
        return false;

    int maxAge = g_cvThresholdMaxAge.IntValue;
    if (maxAge > 0 && g_iDbThresholdUpdatedAt > 0 && GetTime() - g_iDbThresholdUpdatedAt > maxAge)
        return false;

    return true;
}

bool ShouldWaitForThresholdRefresh()
{
    if (!g_cvThresholdMode.BoolValue || UseDbThresholds())
        return false;

    return g_bThresholdDbConnecting || g_bThresholdQueryInFlight;
}

void GetThresholdSourceName(char[] buffer, int maxlen)
{
    if (!UseDbThresholds())
    {
        strcopy(buffer, maxlen, "cfg");
        return;
    }

    FormatEx(buffer, maxlen, "db:%s/%d", g_sDbThresholdSource, g_iDbThresholdSampleCount);
}

void RequestThresholdRefresh(bool force)
{
    if (!g_cvThresholdMode.BoolValue)
        return;

    int now = GetTime();
    if (!force && g_iNextThresholdRefreshAt > now)
        return;

    if (g_bThresholdDbConnecting || g_bThresholdQueryInFlight)
    {
        g_bThresholdRefreshPending = true;
        return;
    }

    g_bThresholdRefreshPending = false;
    g_iNextThresholdRefreshAt = now + 300;

    if (g_hThresholdDb == null)
    {
        ConnectThresholdDb();
        return;
    }

    if (!g_bThresholdSchemaReady)
    {
        CreateThresholdTable();
        return;
    }

    QueryThresholdRow();
}

void FinishThresholdQueryChain()
{
    g_bThresholdQueryInFlight = false;
    if (g_bThresholdRefreshPending)
    {
        g_bThresholdRefreshPending = false;
        RequestThresholdRefresh(true);
    }
}

void ConnectThresholdDb()
{
    if (g_hThresholdDb != null || g_bThresholdDbConnecting)
        return;

    char configName[64];
    g_cvThresholdDbConfig.GetString(configName, sizeof(configName));
    TrimString(configName);
    if (configName[0] == '\0')
        strcopy(configName, sizeof(configName), DEFAULT_THRESHOLD_DB_CONFIG);

    if (!SQL_CheckConfig(configName))
    {
        LogError("[AnneHappyAI] threshold database config not found: %s", configName);
        ScheduleThresholdDbReconnect();
        return;
    }

    // 阈值查询全是线程查询，连接也异步获取，不在主线程阻塞。
    g_bThresholdDbConnecting = true;
    AnneDB_ConnectCompat(SQL_OnThresholdDbConnected, configName, ++g_iThresholdDbGeneration);
}

public void SQL_OnThresholdDbConnected(Database db, const char[] error, any data)
{
    if (data != g_iThresholdDbGeneration)
    {
        delete db;
        return;
    }

    g_bThresholdDbConnecting = false;

    if (db == null)
    {
        LogError("[AnneHappyAI] failed to connect threshold database: %s", error);
        ScheduleThresholdDbReconnect();
        return;
    }

    if (g_hThresholdDb != null)
    {
        delete db;
        return;
    }

    g_hThresholdDb = db;

    if (!AnneDB_SetCharsetIfOwned(g_hThresholdDb, "utf8mb4") && g_cvDebug.BoolValue)
        LogMessage("[AnneHappyAI] failed to set threshold database charset utf8mb4");

    // 共享连接由 anne_db 保活；只有回退到自己的连接时才需要本插件保活。
    if (!AnneDB_IsShared(g_hThresholdDb))
        StartThresholdDbKeepAlive();

    CreateThresholdTable();
}

bool IsThresholdDbConnectionLostError(const char[] error)
{
    return StrContains(error, "Lost connection", false) != -1
        || StrContains(error, "server has gone away", false) != -1
        || StrContains(error, "communication packets", false) != -1;
}

void CloseThresholdDb()
{
    StopThresholdDbKeepAlive();

    if (g_hThresholdDb != null)
    {
        delete g_hThresholdDb;
        g_hThresholdDb = null;
    }

    // 让在途的连接回调失效。
    g_iThresholdDbGeneration++;
    g_bThresholdDbConnecting = false;
    g_bThresholdQueryInFlight = false;
    g_bThresholdSchemaReady = false;
}

void ScheduleThresholdDbReconnect(const char[] error = "")
{
    if (error[0] != '\0' && !IsThresholdDbConnectionLostError(error))
        return;

    g_iNextThresholdRefreshAt = 0;
    CloseThresholdDb();

    if (g_hThresholdDbReconnectTimer == null)
        g_hThresholdDbReconnectTimer = CreateTimer(THRESHOLD_DB_RECONNECT_DELAY, Timer_ReconnectThresholdDb);
}

void StopThresholdDbReconnect()
{
    if (g_hThresholdDbReconnectTimer == null)
        return;

    KillTimer(g_hThresholdDbReconnectTimer);
    g_hThresholdDbReconnectTimer = null;
}

void StartThresholdDbKeepAlive()
{
    if (g_hThresholdDbKeepAliveTimer != null)
        return;

    g_hThresholdDbKeepAliveTimer = CreateTimer(THRESHOLD_DB_KEEPALIVE_INTERVAL, Timer_ThresholdDbKeepAlive, _, TIMER_REPEAT);
}

void StopThresholdDbKeepAlive()
{
    if (g_hThresholdDbKeepAliveTimer == null)
        return;

    KillTimer(g_hThresholdDbKeepAliveTimer);
    g_hThresholdDbKeepAliveTimer = null;
}

public Action Timer_ThresholdDbKeepAlive(Handle timer, any data)
{
    if (g_hThresholdDbKeepAliveTimer != timer)
        return Plugin_Stop;

    if (g_hThresholdDb == null)
    {
        g_hThresholdDbKeepAliveTimer = null;
        return Plugin_Stop;
    }

    g_hThresholdDb.Query(SQL_OnThresholdDbKeepAlive, "SELECT 1", g_iThresholdDbGeneration);
    return Plugin_Continue;
}

public void SQL_OnThresholdDbKeepAlive(Database db, DBResultSet results, const char[] error, any data)
{
    if (data != g_iThresholdDbGeneration || g_hThresholdDb == null)
        return;

    if (results == null)
    {
        LogError("[AnneHappyAI] threshold database keepalive failed: %s", error);
        ScheduleThresholdDbReconnect(error);
    }
}

public Action Timer_ReconnectThresholdDb(Handle timer, any data)
{
    g_hThresholdDbReconnectTimer = null;
    ConnectThresholdDb();
    return Plugin_Stop;
}

bool GetThresholdTableName(char[] table, int maxlen)
{
    g_cvThresholdTable.GetString(table, maxlen);
    TrimString(table);
    if (table[0] == '\0')
        strcopy(table, maxlen, DEFAULT_THRESHOLD_TABLE);

    for (int i = 0; table[i] != '\0'; i++)
    {
        int c = table[i];
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_')
            continue;

        LogError("[AnneHappyAI] invalid threshold table name: %s", table);
        return false;
    }

    return true;
}

void CreateThresholdTable()
{
    if (g_hThresholdDb == null || g_bThresholdQueryInFlight)
        return;

    char table[64];
    if (!GetThresholdTableName(table, sizeof(table)))
        return;

    char query[1024];
    FormatEx(query, sizeof(query),
        "CREATE TABLE IF NOT EXISTS `%s` ("
        ... "`id` tinyint unsigned NOT NULL DEFAULT 1,"
        ... "`source` varchar(32) NOT NULL DEFAULT 'daily',"
        ... "`sample_count` int NOT NULL DEFAULT 0,"
        ... "`ppm_p60` float NOT NULL DEFAULT 30.89,"
        ... "`ppm_p75` float NOT NULL DEFAULT 43.23,"
        ... "`ppm_p90` float NOT NULL DEFAULT 63.70,"
        ... "`ppm_p95` float NOT NULL DEFAULT 77.57,"
        ... "`updated_at` int NOT NULL DEFAULT 0,"
        ... "PRIMARY KEY (`id`)"
        ... ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4",
        table);

    g_bThresholdQueryInFlight = true;
    g_hThresholdDb.Query(SQL_OnThresholdTableCreated, query, g_iThresholdDbGeneration);
}

public void SQL_OnThresholdTableCreated(Database db, DBResultSet results, const char[] error, any data)
{
    if (data != g_iThresholdDbGeneration || g_hThresholdDb == null)
        return;

    g_bThresholdQueryInFlight = false;

    if (error[0] != '\0')
    {
        LogError("[AnneHappyAI] failed to create threshold table: %s", error);
        ScheduleThresholdDbReconnect(error);
        if (!IsThresholdDbConnectionLostError(error))
            FinishThresholdQueryChain();
        return;
    }

    g_bThresholdSchemaReady = true;
    CheckThresholdP95Column();
    if (!g_bThresholdQueryInFlight)
        FinishThresholdQueryChain();
}

void CheckThresholdP95Column()
{
    if (g_hThresholdDb == null || g_bThresholdQueryInFlight)
        return;

    char table[64];
    if (!GetThresholdTableName(table, sizeof(table)))
        return;

    char query[512];
    FormatEx(query, sizeof(query),
        "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = '%s' AND COLUMN_NAME = 'ppm_p95'",
        table);

    g_bThresholdQueryInFlight = true;
    g_hThresholdDb.Query(SQL_OnThresholdP95ColumnChecked, query, g_iThresholdDbGeneration);
}

public void SQL_OnThresholdP95ColumnChecked(Database db, DBResultSet results, const char[] error, any data)
{
    if (data != g_iThresholdDbGeneration || g_hThresholdDb == null)
        return;

    g_bThresholdQueryInFlight = false;

    if (error[0] != '\0')
    {
        LogError("[AnneHappyAI] failed to check threshold ppm_p95 column: %s", error);
        ScheduleThresholdDbReconnect(error);
        if (IsThresholdDbConnectionLostError(error))
            return;
        QueryThresholdRow();
        if (!g_bThresholdQueryInFlight)
            FinishThresholdQueryChain();
        return;
    }

    if (results != null && SQL_FetchRow(results) && SQL_FetchInt(results, 0) > 0)
    {
        QueryThresholdRow();
        if (!g_bThresholdQueryInFlight)
            FinishThresholdQueryChain();
        return;
    }

    AddThresholdP95Column();
    if (!g_bThresholdQueryInFlight)
        FinishThresholdQueryChain();
}

void AddThresholdP95Column()
{
    if (g_hThresholdDb == null || g_bThresholdQueryInFlight)
        return;

    char table[64];
    if (!GetThresholdTableName(table, sizeof(table)))
        return;

    char query[256];
    FormatEx(query, sizeof(query), "ALTER TABLE `%s` ADD COLUMN `ppm_p95` float NOT NULL DEFAULT 77.57 AFTER `ppm_p90`", table);

    g_bThresholdQueryInFlight = true;
    g_hThresholdDb.Query(SQL_OnThresholdP95ColumnAdded, query, g_iThresholdDbGeneration);
}

public void SQL_OnThresholdP95ColumnAdded(Database db, DBResultSet results, const char[] error, any data)
{
    if (data != g_iThresholdDbGeneration || g_hThresholdDb == null)
        return;

    g_bThresholdQueryInFlight = false;

    if (error[0] != '\0')
    {
        LogError("[AnneHappyAI] failed to add threshold ppm_p95 column: %s", error);
        ScheduleThresholdDbReconnect(error);
        if (!IsThresholdDbConnectionLostError(error))
            FinishThresholdQueryChain();
        return;
    }

    QueryThresholdRow();
    if (!g_bThresholdQueryInFlight)
        FinishThresholdQueryChain();
}

void QueryThresholdRow()
{
    if (g_hThresholdDb == null || g_bThresholdQueryInFlight)
        return;

    char table[64];
    if (!GetThresholdTableName(table, sizeof(table)))
        return;

    char query[512];
    FormatEx(query, sizeof(query), "SELECT ppm_p60, ppm_p75, ppm_p90, ppm_p95, sample_count, updated_at, source FROM `%s` WHERE id = 1 LIMIT 1", table);

    g_bThresholdQueryInFlight = true;
    g_bThresholdRefreshPending = false;
    g_hThresholdDb.Query(SQL_OnThresholdRowLoaded, query, g_iThresholdDbGeneration);
}

public void SQL_OnThresholdRowLoaded(Database db, DBResultSet results, const char[] error, any data)
{
    if (data != g_iThresholdDbGeneration || g_hThresholdDb == null)
        return;

    g_bThresholdQueryInFlight = false;

    if (error[0] != '\0')
    {
        LogError("[AnneHappyAI] failed to load threshold row: %s", error);
        ScheduleThresholdDbReconnect(error);
        if (!IsThresholdDbConnectionLostError(error))
            FinishThresholdQueryChain();
        return;
    }

    if (results == null || !SQL_FetchRow(results))
    {
        if (g_cvDebug.BoolValue)
            LogMessage("[AnneHappyAI] threshold row not found, using cfg thresholds");
        FinishThresholdQueryChain();
        return;
    }

    float ppmNormal = SQL_FetchFloat(results, 0);
    float ppmHard = SQL_FetchFloat(results, 1);
    float ppmExpert = SQL_FetchFloat(results, 2);
    float ppmExtreme = SQL_FetchFloat(results, 3);
    int sampleCount = SQL_FetchInt(results, 4);
    int updatedAt = SQL_FetchInt(results, 5);
    char source[32];
    SQL_FetchString(results, 6, source, sizeof(source));
    if (source[0] == '\0')
        strcopy(source, sizeof(source), "daily");

    if (sampleCount <= 0 || updatedAt <= 0 || ppmNormal <= 0.0 || ppmHard < ppmNormal || ppmExpert < ppmHard || ppmExtreme < ppmExpert)
    {
        LogError("[AnneHappyAI] invalid threshold row: sample=%d updated=%d p60=%.2f p75=%.2f p90=%.2f p95=%.2f",
            sampleCount, updatedAt, ppmNormal, ppmHard, ppmExpert, ppmExtreme);
        FinishThresholdQueryChain();
        return;
    }

    g_fDbLevel2PPM = ppmNormal;
    g_fDbLevel3PPM = ppmHard;
    g_fDbLevel4PPM = ppmExpert;
    g_fDbLevel5PPM = ppmExtreme;
    g_iDbThresholdSampleCount = sampleCount;
    g_iDbThresholdUpdatedAt = updatedAt;
    strcopy(g_sDbThresholdSource, sizeof(g_sDbThresholdSource), source);
    g_bDbThresholdReady = true;

    if (g_cvDebug.BoolValue)
    {
        LogMessage("[AnneHappyAI] loaded db thresholds source=%s sample=%d updated=%d p60=%.2f p75=%.2f p90=%.2f p95=%.2f",
            g_sDbThresholdSource, g_iDbThresholdSampleCount, g_iDbThresholdUpdatedAt,
            g_fDbLevel2PPM, g_fDbLevel3PPM, g_fDbLevel4PPM, g_fDbLevel5PPM);
    }

    FinishThresholdQueryChain();
}

void GetLevelName(int level, char[] buffer, int maxlen, int client = LANG_SERVER)
{
    char phrase[64];
    GetLevelNamePhrase(level, phrase, sizeof(phrase));
    Format(buffer, maxlen, "%T", phrase, client > 0 ? client : LANG_SERVER);
}

void GetLevelNamePhrase(int level, char[] buffer, int maxlen)
{
    if (level <= 0)
    {
        strcopy(buffer, maxlen, "DynamicAIDifficulty_LevelUnset");
        return;
    }

    switch (ClampLevel(level))
    {
        case 1:
        {
            strcopy(buffer, maxlen, "DynamicAIDifficulty_LevelEasy");
        }
        case 2:
        {
            strcopy(buffer, maxlen, "DynamicAIDifficulty_LevelNormal");
        }
        case 3:
        {
            strcopy(buffer, maxlen, "DynamicAIDifficulty_LevelHard");
        }
        case 4:
        {
            strcopy(buffer, maxlen, "DynamicAIDifficulty_LevelExpert");
        }
        case 5:
        {
            strcopy(buffer, maxlen, "DynamicAIDifficulty_LevelExtreme");
        }
        default:
        {
            strcopy(buffer, maxlen, "DynamicAIDifficulty_LevelNeri");
        }
    }
}

void CPrintLevelPhraseToChatAll(const char[] phrase, int level)
{
    for (int client = 1; client <= MaxClients; client++)
    {
        if (!IsClientInGame(client))
            continue;

        char levelName[16];
        GetLevelName(level, levelName, sizeof(levelName), client);
        CPrintToChat(client, "%t", phrase, levelName);
    }
}

void CPrintAutoDifficultyToChatAll(float ppm, int players, int score, int minutes, int quarterPlayers, int fallbackPlayers, int level)
{
    for (int client = 1; client <= MaxClients; client++)
    {
        if (!IsClientInGame(client))
            continue;

        char levelName[16];
        GetLevelName(level, levelName, sizeof(levelName), client);
        CPrintToChat(client, "%t", "DynamicAIDifficulty_L4DStatsAveragePersonalPPM", ppm, players, score, minutes, quarterPlayers, fallbackPlayers, levelName);
    }
}

bool ApplyDifficulty(int level, bool force, float ppm = 0.0, int score = 0, int minutes = 0, int players = 0, int quarterPlayers = 0, int fallbackPlayers = 0)
{
    level = ClampLevel(level);

    int applied;
    if (!ApplyProfileCvars(level, applied))
    {
        LogError("[AnneHappyAI] rejected difficulty level=%d because its profile was not applied completely", level);
        return false;
    }

    // Only publish the new level after the complete profile has been accepted.
    g_iCurrentLevel = level;

    if (g_cvAnnounce.BoolValue && !force)
        CPrintAutoDifficultyToChatAll(ppm, players, score, minutes, quarterPlayers, fallbackPlayers, level);

    return true;
}

int ClampLevel(int level, int maxLevel = MAX_DIFFICULTY_LEVEL)
{
    if (UsesLegacySixTierDifficulty())
    {
        if (level < LEGACY_MIN_AUTO_DIFFICULTY_LEVEL)
            return LEGACY_MIN_AUTO_DIFFICULTY_LEVEL;
        if (level > maxLevel)
            return maxLevel;
        return level;
    }

    if (level <= MIN_AUTO_DIFFICULTY_LEVEL)
        return MIN_AUTO_DIFFICULTY_LEVEL;
    if (level == 3)
        return 3;
    if (level <= 5 || maxLevel < MAX_DIFFICULTY_LEVEL)
        return MAX_AUTO_DIFFICULTY_LEVEL;
    return MAX_DIFFICULTY_LEVEL;
}

void BuildDifficultyConfigPath(char[] path, int maxlen)
{
    char relativePath[PLATFORM_MAX_PATH];
    g_cvConfigPath.GetString(relativePath, sizeof(relativePath));
    TrimString(relativePath);

    if (relativePath[0] == '\0')
        strcopy(relativePath, sizeof(relativePath), DEFAULT_CONFIG_PATH);

    BuildPath(Path_SM, path, maxlen, "%s", relativePath);
}

bool IsPureNumericString(const char[] s)
{
    int i = 0;
    if (s[0] == '-' || s[0] == '+')
        i++;

    bool hasDigit = false;
    bool hasDot = false;
    for (; s[i] != '\0'; i++)
    {
        int c = s[i];
        if (c >= '0' && c <= '9')
        {
            hasDigit = true;
        }
        else if (c == '.' && !hasDot)
        {
            hasDot = true;
        }
        else
        {
            return false;
        }
    }

    return hasDigit;
}

bool ConVarValuesEquivalent(const char[] currentValue, const char[] targetValue)
{
    if (strcmp(currentValue, targetValue) == 0)
        return true;

    if (IsPureNumericString(currentValue) && IsPureNumericString(targetValue))
        return FloatAbs(StringToFloat(currentValue) - StringToFloat(targetValue)) <= 0.00001;

    return false;
}

bool SetControlledCvar(const char[] name, ConVar cvar, const char[] value)
{
    char current[128];
    cvar.GetString(current, sizeof(current));
    if (ConVarValuesEquivalent(current, value))
        return false;

    EnsureControlledCvarStores();
    if (!g_mControlledCvarBaselines.ContainsKey(name))
        g_aControlledCvars.PushString(name);
    if (!g_mControlledCvarWrites.ContainsKey(name))
        g_mControlledCvarBaselines.SetString(name, current);

    cvar.SetString(value, true, false);
    cvar.GetString(current, sizeof(current));
    g_mControlledCvarWrites.SetString(name, current);
    return true;
}

bool RestoreControlledCvar(const char[] name)
{
    char applied[128], current[128], baseline[128];
    if (!g_mControlledCvarWrites.GetString(name, applied, sizeof(applied)))
        return false;

    // 档位已退出。管理员或其他插件在最后一次写入之后接管的值应保留。
    g_mControlledCvarWrites.Remove(name);
    ConVar cvar = FindConVar(name);
    if (cvar == null || !g_mControlledCvarBaselines.GetString(name, baseline, sizeof(baseline)))
        return false;

    cvar.GetString(current, sizeof(current));
    if (!ConVarValuesEquivalent(current, applied) || ConVarValuesEquivalent(current, baseline))
        return false;

    cvar.SetString(baseline, true, false);
    return true;
}

bool ApplyTankBhopOverride(bool &written)
{
    written = false;
    int overrideValue = g_cvTankBhopOverride.IntValue;
    if (overrideValue < 0)
        return false;

    ConVar cvar = FindConVar("ai_tank_bhop");
    if (cvar == null)
    {
        if (g_cvDebug.BoolValue)
            LogMessage("[AnneHappyAI] tank bhop override cvar not found: ai_tank_bhop");

        return false;
    }

    if (cvar.IntValue != overrideValue)
    {
        char value[16];
        IntToString(overrideValue, value, sizeof(value));
        written = SetControlledCvar("ai_tank_bhop", cvar, value);
    }
    return true;
}

void EnsureControlledCvarStores()
{
    if (g_aControlledCvars == null)
        g_aControlledCvars = new ArrayList(ByteCountToCells(64));

    if (g_mControlledCvarBaselines == null)
        g_mControlledCvarBaselines = new StringMap();

    if (g_mControlledCvarWrites == null)
        g_mControlledCvarWrites = new StringMap();
}

void ClearProfileCache()
{
    delete g_aProfileCvarOrder;
    g_aProfileCvarOrder = null;
    delete g_mProfileCvarSeen;
    g_mProfileCvarSeen = null;

    for (int level = 1; level <= MAX_DIFFICULTY_LEVEL; level++)
    {
        delete g_mLevelProfiles[level];
        g_mLevelProfiles[level] = null;
        g_bLevelSectionPresent[level] = false;
    }

    g_bProfilesLoaded = false;
    g_sLoadedConfigPath[0] = '\0';
}

bool LoadDifficultyProfiles(bool forceReload = false)
{
    char path[PLATFORM_MAX_PATH];
    BuildDifficultyConfigPath(path, sizeof(path));

    if (!forceReload && g_bProfilesLoaded && strcmp(path, g_sLoadedConfigPath) == 0)
        return true;

    KeyValues kv = new KeyValues("AnneHappyDynamicAIDifficulty");
    if (!kv.ImportFromFile(path))
    {
        LogError("[AnneHappyAI] Failed to read difficulty config: %s", path);
        delete kv;
        return false;
    }

    EnsureControlledCvarStores();
    ArrayList newOrder = new ArrayList(ByteCountToCells(64));
    StringMap newSeen = new StringMap();
    StringMap newLevels[MAX_DIFFICULTY_LEVEL + 1];
    bool newPresent[MAX_DIFFICULTY_LEVEL + 1];
    bool hasKnownCvar = false;

    for (int level = 1; level <= MAX_DIFFICULTY_LEVEL; level++)
    {
        char levelKey[16];
        FormatEx(levelKey, sizeof(levelKey), "level%d", level);

        kv.Rewind();
        if (!kv.JumpToKey(levelKey))
            continue;

        newPresent[level] = true;
        newLevels[level] = new StringMap();

        if (!kv.GotoFirstSubKey(false))
            continue;

        do
        {
            char cvarName[64];
            char value[128];
            kv.GetSectionName(cvarName, sizeof(cvarName));
            kv.GetString(NULL_STRING, value, sizeof(value), "");
            if (cvarName[0] == '\0' || value[0] == '\0')
                continue;

            newLevels[level].SetString(cvarName, value);
            if (!newSeen.ContainsKey(cvarName))
            {
                newSeen.SetValue(cvarName, 1);
                newOrder.PushString(cvarName);
            }
            if (!hasKnownCvar && FindConVar(cvarName) != null)
                hasKnownCvar = true;
        }
        while (kv.GotoNextKey(false));
    }

    delete kv;

    if (!hasKnownCvar)
    {
        LogError("[AnneHappyAI] No known cvars found in config: %s", path);
        delete newOrder;
        delete newSeen;
        for (int level = 1; level <= MAX_DIFFICULTY_LEVEL; level++)
            delete newLevels[level];
        return false;
    }

    ClearProfileCache();
    g_aProfileCvarOrder = newOrder;
    g_mProfileCvarSeen = newSeen;
    for (int level = 1; level <= MAX_DIFFICULTY_LEVEL; level++)
    {
        g_mLevelProfiles[level] = newLevels[level];
        g_bLevelSectionPresent[level] = newPresent[level];
    }
    g_bProfilesLoaded = true;
    strcopy(g_sLoadedConfigPath, sizeof(g_sLoadedConfigPath), path);
    return true;
}

int RestoreControlledCvars(bool clearStores = false)
{
    int restored = 0;
    if (g_aControlledCvars != null && g_mControlledCvarBaselines != null)
    {
        for (int i = 0; i < g_aControlledCvars.Length; i++)
        {
            char cvarName[64];
            g_aControlledCvars.GetString(i, cvarName, sizeof(cvarName));
            if (RestoreControlledCvar(cvarName))
                restored++;
        }
    }

    if (clearStores)
    {
        ClearProfileCache();
        delete g_aControlledCvars;
        delete g_mControlledCvarBaselines;
        delete g_mControlledCvarWrites;
        g_aControlledCvars = null;
        g_mControlledCvarBaselines = null;
        g_mControlledCvarWrites = null;
    }

    return restored;
}

void EnforceSurvivorLifeCvars()
{
    int maxIncaps = g_cvSurvivorMaxIncaps.IntValue;
    if (g_bMatchUnloading || maxIncaps < 0)
        return;

    ConVar cvar = FindConVar("survivor_max_incapacitated_count");
    if (cvar == null)
        return;

    if (cvar.IntValue != maxIncaps)
    {
        char value[16];
        IntToString(maxIncaps, value, sizeof(value));
        SetControlledCvar("survivor_max_incapacitated_count", cvar, value);
    }
}

bool ApplyProfileCvars(int level, int &applied, bool forceReload = false)
{
    applied = 0;
    if (g_bMatchUnloading || !LoadDifficultyProfiles(forceReload))
        return false;

    int clampedLevel = ClampLevel(level);
    char levelKey[16];
    FormatEx(levelKey, sizeof(levelKey), "level%d", clampedLevel);

    if (!g_bLevelSectionPresent[clampedLevel] || g_mLevelProfiles[clampedLevel] == null)
    {
        LogError("[AnneHappyAI] Missing or invalid section \"%s\" in config: %s", levelKey, g_sLoadedConfigPath);
        return false;
    }

    int changed = 0;
    int restored = 0;
    int skipped = 0;
    int missing = 0;
    int tankBhopOverride = g_cvTankBhopOverride.IntValue;
    bool tankBhopHandled = false;

    // 热重载删掉的旧受控 cvar：按 diff 恢复基线，避免遗留脏值。
    if (g_aControlledCvars != null && g_mControlledCvarBaselines != null && g_mProfileCvarSeen != null)
    {
        for (int i = 0; i < g_aControlledCvars.Length; i++)
        {
            char cvarName[64];
            g_aControlledCvars.GetString(i, cvarName, sizeof(cvarName));
            if (g_mProfileCvarSeen.ContainsKey(cvarName)
                || (tankBhopOverride >= 0 && StrEqual(cvarName, "ai_tank_bhop", false))
                || (g_cvSurvivorMaxIncaps.IntValue >= 0 && StrEqual(cvarName, "survivor_max_incapacitated_count", false)))
                continue;

            if (RestoreControlledCvar(cvarName))
                restored++;
            else
                skipped++;
        }
    }

    // 统一按 diff 写入：目标值与当前值等价时跳过 SetString，避免无意义的 replicate 广播与插件反复启停。
    int orderCount = g_aProfileCvarOrder != null ? g_aProfileCvarOrder.Length : 0;
    for (int i = 0; i < orderCount; i++)
    {
        char cvarName[64];
        char targetValue[128];
        g_aProfileCvarOrder.GetString(i, cvarName, sizeof(cvarName));

        bool inLevel = g_mLevelProfiles[clampedLevel].GetString(cvarName, targetValue, sizeof(targetValue));
        if (tankBhopOverride >= 0 && StrEqual(cvarName, "ai_tank_bhop", false))
        {
            IntToString(tankBhopOverride, targetValue, sizeof(targetValue));
            tankBhopHandled = true;
            inLevel = true;
        }

        if (inLevel)
        {
            ConVar cvar = FindConVar(cvarName);
            if (cvar == null)
            {
                if (g_cvDebug.BoolValue)
                    LogMessage("[AnneHappyAI] config cvar not found: %s", cvarName);
                missing++;
                continue;
            }

            if (SetControlledCvar(cvarName, cvar, targetValue))
                changed++;
            else
                skipped++;
            applied++;
        }
        else if (RestoreControlledCvar(cvarName))
            restored++;
    }

    bool overrideWritten = false;
    if (!tankBhopHandled && ApplyTankBhopOverride(overrideWritten))
    {
        applied++;
        if (overrideWritten)
            changed++;
        else
            skipped++;
    }

    EnforceSurvivorLifeCvars();

    if (applied <= 0)
    {
        LogError("[AnneHappyAI] No cvars applied from section \"%s\" in config: %s", levelKey, g_sLoadedConfigPath);
        return false;
    }
    else if (g_cvDebug.BoolValue)
    {
        int controlled = g_aControlledCvars != null ? g_aControlledCvars.Length : 0;
        LogMessage("[AnneHappyAI] controlled=%d section=\"%s\" cvars=%d changed=%d restored=%d skipped=%d missing=%d",
            controlled, levelKey, applied, changed, restored, skipped, missing);
    }

    return true;
}
