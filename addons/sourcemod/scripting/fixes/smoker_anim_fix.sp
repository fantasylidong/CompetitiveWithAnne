#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <left4dhooks>

// ====================================================================================================
// >> DEFINES & PLUGIN INFO
// ====================================================================================================

public Plugin myinfo =
{
    name        = "Smoker Animation Fix (windowed & safe reset, end-on-grab option)",
    author      = "HoongDou, edited by ChatGPT for morzlee",
    description = "Fix AI Smoker tongue animation to match human players (with window, robust resets, and end-on-grab option)",
    version     = "2.0",
    url         = "https://github.com/HoongDou/L4D2-HoongDou-Project"
};

// ====================================================================================================
// >> Globals
// ====================================================================================================

// ConVars
ConVar g_cvEnabled;                // 是否启用
ConVar g_cvHoldWindow;             // 起手强制动画的持续窗口（秒）
ConVar g_cvSafetyTimer;            // 起手兜底复位时间（秒）
ConVar g_cvEndOnGrab;              // 抓住瞬间是否立即结束覆盖窗口（更贴近原生）

// Cached ConVar values
bool  g_bEnabled     = true;
float g_fHoldWindow  = 0.6;
float g_fSafetyTimer = 2.0;
bool  g_bEndOnGrab   = true;

// State Tracking
bool   g_bTongueAttacking[MAXPLAYERS + 1];  // 当前是否处于“吐舌动画强制期”
float  g_fTongueWindow[MAXPLAYERS + 1];     // 强制期截止时间（EngineTime）
bool   g_bAnimHooked[MAXPLAYERS + 1];       // 是否已为该 client 启用 left4dhooks AnimHook
Handle g_hSafetyTimer[MAXPLAYERS + 1];      // 起手兜底定时器

// ====================================================================================================
// >> PLUGIN CORE
// ====================================================================================================

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    if (GetEngineVersion() != Engine_Left4Dead2)
    {
        strcopy(error, err_max, "Plugin supports L4D2 only.");
        return APLRes_SilentFailure;
    }
    return APLRes_Success;
}

public void OnPluginStart()
{
    // 事件：技能/抓住/释放（核心三件套）
    HookEvent("ability_use",    Event_AbilityUse);
    HookEvent("tongue_grab",    Event_TongueGrab);
    HookEvent("tongue_release", Event_TongueRelease);

    // 事件：复位相关（尽量覆盖所有边界）
    HookEvent("player_death",       Event_PlayerDeath);
    HookEvent("player_spawn",       Event_PlayerSpawn);
    HookEvent("player_team",        Event_PlayerTeam);
    HookEvent("bot_player_replace", Event_PlayerSwap);   // 人/机互换
    HookEvent("player_bot_replace", Event_PlayerSwap);

    HookEvent("round_end",       Event_RoundEnd,      EventHookMode_PostNoCopy);
    HookEvent("map_transition",  Event_MapTransition, EventHookMode_PostNoCopy);
    HookEvent("mission_lost",    Event_MissionLost,   EventHookMode_PostNoCopy);

    // ConVars
    g_cvEnabled     = CreateConVar("smoker_anim_fix_enabled", "1",
                                   "Enable smoker animation fix", FCVAR_NONE, true, 0.0, true, 1.0);

    g_cvHoldWindow  = CreateConVar("smoker_anim_fix_hold_window", "0.6",
                                   "Seconds we force tongue animation after ability start.", FCVAR_NONE, true, 0.0, true, 2.0);

    g_cvSafetyTimer = CreateConVar("smoker_anim_fix_safety_timer", "2.0",
                                   "Safety timer to reset tongue flag after ability start.", FCVAR_NONE, true, 0.5, true, 5.0);

    g_cvEndOnGrab   = CreateConVar("smoker_anim_fix_end_on_grab", "1",
                                   "End the hold window immediately when tongue grabs a target.", FCVAR_NONE, true, 0.0, true, 1.0);

    g_cvEnabled.AddChangeHook(OnConVarChanged);
    g_cvHoldWindow.AddChangeHook(OnConVarChanged);
    g_cvSafetyTimer.AddChangeHook(OnConVarChanged);
    g_cvEndOnGrab.AddChangeHook(OnConVarChanged);

    RefreshConVars();
    AutoExecConfig(true, "l4d2_smoker_anim_fix");
}

public void OnConfigsExecuted()
{
    RefreshConVars();
}

void OnConVarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    RefreshConVars();
    if (!g_bEnabled)
    {
        ResetAllSmokers(true);
    }
}

void RefreshConVars()
{
    g_bEnabled     = g_cvEnabled.BoolValue;
    g_fHoldWindow  = g_cvHoldWindow.FloatValue;
    g_fSafetyTimer = g_cvSafetyTimer.FloatValue;
    g_bEndOnGrab   = g_cvEndOnGrab.BoolValue;
}

public void OnPluginEnd()
{
    ResetAllSmokers(true);
}

public void OnMapStart()
{
    ResetAllSmokers(false);
}

public void OnMapEnd()
{
    // Timers carry TIMER_FLAG_NO_MAPCHANGE (only null handles), but explicitly call AnimHookDisable
    // so left4dhooks decrements its refcount and disables the global SelectWeightedSequence detour.
    for (int i = 1; i <= MaxClients; i++)
    {
        g_bTongueAttacking[i] = false;
        g_fTongueWindow[i]    = 0.0;
        g_hSafetyTimer[i]     = null;
        DisableSmokerAnimHook(i);
    }
}

public void OnClientDisconnect(int client)
{
    ResetSmokerState(client, true);
}

public void OnClientPutInServer(int client)
{
    ResetSmokerState(client, true);
}

// ====================================================================================================
// >> EVENT HANDLERS
// ====================================================================================================

void Event_AbilityUse(Event event, const char[] name, bool dontBroadcast)
{
    if (!g_bEnabled)
        return;

    int userid = event.GetInt("userid");
    int client = GetClientOfUserId(userid);

    if (!IsValidSmoker(client))
        return;

    char ability[32];
    event.GetString("ability", ability, sizeof(ability));
    int context = event.GetInt("context");

    // context==1: start
    if (StrEqual(ability, "ability_tongue") && context == 1)
    {
        g_bTongueAttacking[client] = true;
        g_fTongueWindow[client]    = GetEngineTime() + g_fHoldWindow;

        // 先按需挂载单 client 动画钩子，使下方 DoAnimationEvent 触发的选序列一并受控
        EnsureSmokerAnimHook(client);

        // 只在起手踢一次动画（与原版 CTerrorPlayer::DoAnimationEvent(client, 4, 1) 语义一致）
        L4D2Direct_DoAnimationEvent(client, 4, 1);

        // 起手兜底（可配）
        delete g_hSafetyTimer[client];
        g_hSafetyTimer[client] = CreateTimer(g_fSafetyTimer, Timer_ResetTongueFlag, userid, TIMER_FLAG_NO_MAPCHANGE);
    }
}

void Event_TongueGrab(Event event, const char[] name, bool dontBroadcast)
{
    if (!g_bEnabled)
        return;

    int userid = event.GetInt("userid");
    int client = GetClientOfUserId(userid);
    if (!IsValidSmoker(client))
        return;

    if (g_bEndOnGrab)
    {
        // 抓住就结束覆盖：马上摘钩并允许引擎选“拉人/拖拽”等序列
        ResetSmokerState(client, true);
    }
    else
    {
        // 维持短窗口（极端条件下的兜底），防止某些边界态视觉抖动
        g_bTongueAttacking[client] = true;
        float now = GetEngineTime();
        if (g_fTongueWindow[client] <= now)
            g_fTongueWindow[client] = now + 0.3;

        EnsureSmokerAnimHook(client);

        delete g_hSafetyTimer[client];
        g_hSafetyTimer[client] = CreateTimer(g_fSafetyTimer, Timer_ResetTongueFlag, userid, TIMER_FLAG_NO_MAPCHANGE);
    }
}

void Event_TongueRelease(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    ResetSmokerState(client, true);
}

// 复位相关事件
void Event_PlayerDeath(Event e, const char[] n, bool db)
{
    ResetSmokerState(GetClientOfUserId(e.GetInt("userid")), true);
}

void Event_PlayerSpawn(Event e, const char[] n, bool db)
{
    ResetSmokerState(GetClientOfUserId(e.GetInt("userid")), true);
}

void Event_PlayerTeam(Event e, const char[] n, bool db)
{
    ResetSmokerState(GetClientOfUserId(e.GetInt("userid")), true);
}

void Event_PlayerSwap(Event e, const char[] n, bool db)
{
    // bot_player_replace / player_bot_replace 都清一次
    ResetSmokerState(GetClientOfUserId(e.GetInt("player")), true);
    ResetSmokerState(GetClientOfUserId(e.GetInt("bot")), true);
}

void Event_RoundEnd(Event e, const char[] n, bool db)
{
    ResetAllSmokers(true);
}

void Event_MapTransition(Event e, const char[] n, bool db)
{
    ResetAllSmokers(true);
}

void Event_MissionLost(Event e, const char[] n, bool db)
{
    ResetAllSmokers(true);
}

// ====================================================================================================
// >> TIMERS & ANIM HOOK CALLBACKS
// ====================================================================================================

Action Timer_ResetTongueFlag(Handle timer, int userid)
{
    int client = GetClientOfUserId(userid);
    if (client <= 0 || client > MaxClients)
        return Plugin_Stop;

    if (g_hSafetyTimer[client] == timer)
        g_hSafetyTimer[client] = null;

    // 兜底：到时清理强制标志并摘除钩子
    if (GetEngineTime() >= g_fTongueWindow[client])
        ResetSmokerState(client, true);

    return Plugin_Stop;
}

Action OnSmokerAnimPre(int client, int &activity)
{
    if (client <= 0 || client > MaxClients || !g_bTongueAttacking[client])
    {
        if (client > 0 && client <= MaxClients && g_bAnimHooked[client])
            RequestFrame(Frame_DisableSmokerAnimHook, GetClientUserId(client));
        return Plugin_Continue;
    }

    if (!g_bEnabled || !IsValidSmoker(client) || GetEngineTime() > g_fTongueWindow[client])
    {
        // 超时或状态失效：不直接在 AnimHook 回调内摘钩，交由下一帧安全摘除
        g_bTongueAttacking[client] = false;
        g_fTongueWindow[client]    = 0.0;
        delete g_hSafetyTimer[client];
        RequestFrame(Frame_DisableSmokerAnimHook, GetClientUserId(client));
        return Plugin_Continue;
    }

    if (activity != L4D2_ACT_TERROR_SMOKER_SENDING_OUT_TONGUE)
    {
        activity = L4D2_ACT_TERROR_SMOKER_SENDING_OUT_TONGUE;
        return Plugin_Changed;
    }

    return Plugin_Continue;
}

void Frame_DisableSmokerAnimHook(any userid)
{
    int client = GetClientOfUserId(userid);
    if (client <= 0 || client > MaxClients)
        return;

    // 若下一帧内重新进入吐舌窗口期，则保持挂载
    if (g_bTongueAttacking[client])
        return;

    DisableSmokerAnimHook(client);
}

// ====================================================================================================
// >> HELPER FUNCTIONS
// ====================================================================================================

bool IsValidSmoker(int client)
{
    return client > 0
        && client <= MaxClients
        && IsClientInGame(client)
        && IsPlayerAlive(client)
        && IsFakeClient(client)
        && GetClientTeam(client) == 3
        && GetEntProp(client, Prop_Send, "m_zombieClass") == 1;
}

void EnsureSmokerAnimHook(int client)
{
    if (client <= 0 || client > MaxClients || g_bAnimHooked[client])
        return;

    g_bAnimHooked[client] = AnimHookEnable(client, OnSmokerAnimPre, INVALID_FUNCTION);
}

void DisableSmokerAnimHook(int client)
{
    if (client <= 0 || client > MaxClients || !g_bAnimHooked[client])
        return;

    g_bAnimHooked[client] = false;
    AnimHookDisable(client, OnSmokerAnimPre, INVALID_FUNCTION);
}

void ResetSmokerState(int client, bool unhookAndKillTimer)
{
    if (client <= 0 || client > MaxClients)
        return;

    g_bTongueAttacking[client] = false;
    g_fTongueWindow[client]    = 0.0;

    if (unhookAndKillTimer)
    {
        delete g_hSafetyTimer[client];
        DisableSmokerAnimHook(client);
    }
    else
    {
        g_hSafetyTimer[client] = null;
        g_bAnimHooked[client]  = false;
    }
}

void ResetAllSmokers(bool unhookAndKillTimer)
{
    for (int i = 1; i <= MaxClients; i++)
        ResetSmokerState(i, unhookAndKillTimer);
}
