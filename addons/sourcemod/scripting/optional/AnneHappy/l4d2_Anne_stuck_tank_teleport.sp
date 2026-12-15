#pragma semicolon 1
#pragma newdecls required

/**
 * Anne Stuck Tank Teleport System (ASTT) — Door-Threshold & No-Checkpoint
 * 规则：
 *  - 若“目标生还者”与最近的 CHECKPOINT Nav 距离 <= door_threshold → 传“门口”（安全门外）
 *  - 否则 → 传“生还者附近”
 * 两者共同条件：不可见 + 非 CHECKPOINT + Hull 不卡 + Nav 可达 + 与最近生还者保持最小分隔
 */

#include <sourcemod>
#include <colors>
#include <sdktools>
#include <sdkhooks>
#include <left4dhooks>
#include <treeutil>
#include <l4d2_saferoom_detect>
#include <anne_spawn_accel>

// ───────────────────────────────────────────────────────────────────────────────
// 常量 / 宏
// ───────────────────────────────────────────────────────────────────────────────
#define PLUGIN_VERSION          "2.4.2-door-threshold-fixed"
#define TEAM_SURVIVOR           2
#define TEAM_INFECTED           3
#define CVAR_FLAGS              FCVAR_NONE
#define NAV_MESH_HEIGHT         20.0

// 搜点参数
#define TP_BOX_RADIUS           1000.0      // 围绕参考点的最大找点半径（传近点）
#define TP_MINDIST_SEP          400.0       // 候选点与最近生还者最小分隔
#define TP_MINDIST_SEP_SQ       160000.0    // TP_MINDIST_SEP^2
#define TP_ATTEMPTS             48          // 近点随机尝试次数上限
#define TP_VISIBLE_NEAR         400.0       // 小于此距离视为“太近/可见”
static float HULL_MIN[3] = {-16.0, -16.0, 0.0};
static float HULL_MAX[3] = { 16.0,  16.0, 72.0};

// “门口”采样参数
#define DOOR_SEARCH_RADIUS      2000.0      // 在生还附近搜索最近 CHECKPOINT 的半径上限
#define DOOR_FIND_RING_COUNT    6
#define DOOR_RING_START         60.0        // 从 CHECKPOINT 中心向外的起始半径（门口“外沿”）
#define DOOR_RING_END           600.0       // 外沿最大半径
#define DOOR_RING_STEP          40.0        // 外沿采样步长
#define DOORSTEP_RING_COUNT     14          // 60..580 step 40 -> 14 圈
#define DOOR_ANG_STEPS          24          // 每一圈的角度采样次数

// 跨帧切片搜索预算：每帧所有活跃搜索共享的候选点评估上限，消除单帧 >15ms 尖峰
#define SEARCH_CANDIDATES_PER_FRAME 10

#define TANK_CLAW_RANGE         100.0       // “附近有倒地人就别传”的保护圈

enum SearchStage
{
    SearchStage_Idle = 0,
    SearchStage_FindDoor,
    SearchStage_Doorstep,
    SearchStage_NearRandom
}

enum SearchReason
{
    SearchReason_None = 0,
    SearchReason_Stuck,
    SearchReason_Rusher
}

// ── 调试打印（函数版，避免宏 ... 不被 Pawn 支持）
bool g_bDebug = false;
stock void DBG(const char[] fmt, any ...)
{
    if (!g_bDebug) return;
    static char buffer[256];
    VFormat(buffer, sizeof(buffer), fmt, 2);
    PrintToServer("%s", buffer);
}

// ───────────────────────────────────────────────────────────────────────────────
// 插件信息
// ───────────────────────────────────────────────────────────────────────────────
public Plugin myinfo =
{
    name        = "Anne Stuck Tank Teleport System (ASTT)",
    author      = "东, re-arch by ChatGPT",
    description = "Tank卡住/跑男：按门口阈值决定传门口或传近点（均排除 CHECKPOINT）",
    version     = PLUGIN_VERSION,
    url         = "https://github.com/fantasylidong/CompetitiveWithAnne"
};

// ───────────────────────────────────────────────────────────────────────────────
// CVar
// ───────────────────────────────────────────────────────────────────────────────
ConVar g_hEnable;
ConVar g_hCheckInterval;
ConVar g_hNonStuckRadius;

ConVar g_hRusherPunish;
ConVar g_hRusherDist;
ConVar g_hRusherCheckTimes;
ConVar g_hRusherCheckInterv;
ConVar g_hRusherMinPlayers;

ConVar g_hBlockCheckpoint;      // 禁止传送到 CHECKPOINT（默认 1）
ConVar g_hDoorThreshold;        // 生还者—安全门距离阈值（默认 1000）
ConVar g_hDebug;                // 调试

// ───────────────────────────────────────────────────────────────────────────────
// 运行时状态
// ───────────────────────────────────────────────────────────────────────────────
Handle g_hTimerRusher = null;
Handle g_hTimerUpdateTankCount = null;
Handle g_hTimerTank[MAXPLAYERS+1] = { null, ... };

float  g_LastPos[MAXPLAYERS+1][3];
int    g_iRushTimes[MAXPLAYERS+1];
int    g_iStuckTimes[MAXPLAYERS+1];
int    g_iTanksCount;

bool   g_bEnabled = true;
bool   g_bBlockCheckpoint = true;
bool   g_bTeleportPending[MAXPLAYERS+1] = { false, ... };

// anne_spawn_accel 可选原生接口可用性标记
bool   g_bAccelHasSnapshot = false;
bool   g_bAccelHasSafety = false;
bool   g_bAccelHasSafetyEx = false;
bool   g_bAccelHasCompleteVis = false;
bool   g_bAccelHasPathExists = false;

// 预计算 24 角度单位方向向量
float  g_fRingDirX[DOOR_ANG_STEPS];
float  g_fRingDirY[DOOR_ANG_STEPS];

// 每 Tank 跨帧切片搜索状态
SearchStage  g_SearchStage[MAXPLAYERS+1] = { SearchStage_Idle, ... };
SearchReason g_SearchReason[MAXPLAYERS+1] = { SearchReason_None, ... };
int          g_SearchTankUserId[MAXPLAYERS+1];
int          g_SearchTargetUserId[MAXPLAYERS+1];
float        g_SearchAnchorPos[MAXPLAYERS+1][3];
float        g_SearchDoorPos[MAXPLAYERS+1][3];
float        g_SearchDoorBestDist[MAXPLAYERS+1];
float        g_SearchDoorThreshold[MAXPLAYERS+1];
int          g_SearchRingIdx[MAXPLAYERS+1];
int          g_SearchAngleIdx[MAXPLAYERS+1];
int          g_SearchAttempt[MAXPLAYERS+1];
int          g_iActiveSearchCount = 0;
bool         g_bSearchFrameScheduled = false;
int          g_iSearchGeneration = 0;
int          g_iSearchRoundRobin = 1;

// 本帧存活生还者快照（每帧最多采集一次，同时同步给 anne_spawn_accel）
int          g_iSnapTick = -1;
int          g_SnapSurCount = 0;
int          g_SnapSurClients[MAXPLAYERS+1];
bool         g_SnapSurIncap[MAXPLAYERS+1];
float        g_SnapSurOrigin[MAXPLAYERS+1][3];
float        g_SnapSurEye[MAXPLAYERS+1][3];
Address      g_SnapSurNavArea[MAXPLAYERS+1];
int          g_SnapSurNavId[MAXPLAYERS+1];
float        g_SnapSurEyesFlat[(MAXPLAYERS+1) * 3];
float        g_SnapSurEyesLFlat[(MAXPLAYERS+1) * 3];
float        g_SnapSurEyesRFlat[(MAXPLAYERS+1) * 3];

// ───────────────────────────────────────────────────────────────────────────────
// 生命周期
// ───────────────────────────────────────────────────────────────────────────────
public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    MarkNativeAsOptional("AnneSpawn_IsActive");
    MarkNativeAsOptional("AnneSpawn_SetSurvivorSnapshot");
    MarkNativeAsOptional("AnneSpawn_TestPointSafety");
    MarkNativeAsOptional("AnneSpawn_TestPointSafetyEx");
    MarkNativeAsOptional("AnneSpawn_IsAreaCompletelyVisible");
    MarkNativeAsOptional("AnneSpawn_PathExists");
    return APLRes_Success;
}

public void OnPluginStart()
{
	LoadTranslations("l4d2_Anne_stuck_tank_teleport.phrases");
    CreateConVar("l4d2_Anne_stuck_tank_teleport", PLUGIN_VERSION, "Plugin version", FCVAR_DONTRECORD);

    g_hEnable          = CreateConVar("l4d2_astt_enable",                   "1",   "Enable plugin (1/0)", CVAR_FLAGS);
    g_hCheckInterval   = CreateConVar("l4d2_astt_stuck_check_interval",     "3",   "Tank stuck check interval (sec)", CVAR_FLAGS);
    g_hNonStuckRadius  = CreateConVar("l4d2_astt_non_stuck_radius",        "20",   "Movement < this within interval counts as stuck", CVAR_FLAGS);

    g_hRusherPunish        = CreateConVar("l4d2_astt_rusher_punish",       "1",   "Punish rusher by teleporting tank (1/0)", CVAR_FLAGS);
    g_hRusherDist          = CreateConVar("l4d2_astt_rusher_dist",      "2800",   "Distance to nearest tank considered as rusher", CVAR_FLAGS);
    g_hRusherCheckTimes    = CreateConVar("l4d2_astt_rusher_checks",       "6",   "Checks before confirming rusher", CVAR_FLAGS);
    g_hRusherCheckInterv   = CreateConVar("l4d2_astt_rusher_interval",     "3",   "Rusher check interval (sec)", CVAR_FLAGS);
    g_hRusherMinPlayers    = CreateConVar("l4d2_astt_rusher_minplayers",   "2",   "Min alive survivors to enable rusher rule", CVAR_FLAGS);

    g_hBlockCheckpoint     = CreateConVar("l4d2_astt_block_checkpoint",     "1",  "Disallow teleporting into CHECKPOINT nav (1/0)", CVAR_FLAGS);
    g_hDoorThreshold       = CreateConVar("l4d2_astt_door_threshold",    "1000",  "If survivor↔saferoom distance <= this, teleport to DOOR; else NEAR (units)", CVAR_FLAGS);
    g_hDebug               = CreateConVar("l4d2_astt_debug",                "0",  "Debug prints (1/0)", CVAR_FLAGS);

    HookConVarChange(g_hEnable,          CvarChanged);
    HookConVarChange(g_hRusherPunish,    CvarChanged);
    HookConVarChange(g_hBlockCheckpoint, CvarChanged);
    HookConVarChange(g_hDoorThreshold,   CvarChanged);
    HookConVarChange(g_hDebug,           CvarChanged);

    g_bEnabled         = g_hEnable.BoolValue;
    g_bBlockCheckpoint = g_hBlockCheckpoint.BoolValue;
    g_bDebug           = g_hDebug.BoolValue;

    InitRingDirections();
    UpdateSpawnAccelAvailability();

    HookEvent("tank_spawn",      Event_TankSpawn,      EventHookMode_Post);
    HookEvent("player_death",    Event_PlayerDeath,    EventHookMode_Pre);
    HookEvent("round_start",     Event_RoundStart,     EventHookMode_PostNoCopy);
    HookEvent("round_end",       Event_RoundEnd,       EventHookMode_PostNoCopy);
    HookEvent("finale_win",      Event_RoundEnd,       EventHookMode_PostNoCopy);
    HookEvent("mission_lost",    Event_RoundEnd,       EventHookMode_PostNoCopy);
    HookEvent("map_transition",  Event_RoundEnd,       EventHookMode_PostNoCopy);
    HookEvent("player_disconnect", Event_PlayerDisconnect, EventHookMode_Pre);

    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsAliveTank(i))
            BeginTankTracing(i);
    }
    UpdateTankCount();
    if (g_iTanksCount > 0)
        BeginRusherTracing(true);
}

public void OnAllPluginsLoaded()
{
    UpdateSpawnAccelAvailability();
}

public void OnLibraryAdded(const char[] name)
{
    if (StrEqual(name, ANNE_SPAWN_ACCEL_LIBRARY))
        UpdateSpawnAccelAvailability();
}

public void OnLibraryRemoved(const char[] name)
{
    if (StrEqual(name, ANNE_SPAWN_ACCEL_LIBRARY))
        UpdateSpawnAccelAvailability();
}

public void OnMapInit(const char[] mapName)
{
    // TIMER_FLAG_NO_MAPCHANGE 定时器切图时由 SourceMod 自动关闭，新图初始化只清空本地句柄引用。
    g_hTimerUpdateTankCount = null;
    for (int i = 1; i <= MaxClients; i++)
    {
        g_hTimerTank[i] = null;
        g_bTeleportPending[i] = false;
    }
    ClearAllSearchStates();
    ResetSurvivorSnapshot();
}

public void OnMapStart()
{
    delete g_hTimerRusher;
    g_hTimerRusher = null;
    g_iTanksCount = 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        g_iRushTimes[i] = 0;
        g_iStuckTimes[i] = 0;
        g_LastPos[i][0] = g_LastPos[i][1] = g_LastPos[i][2] = 0.0;
    }
}

public void OnMapEnd()
{
    delete g_hTimerRusher;
    g_hTimerRusher = null;
    // TIMER_FLAG_NO_MAPCHANGE 定时器切图时由 SourceMod 自动关闭，仅置 null 防切图期 OnClientDisconnect 误 delete。
    g_hTimerUpdateTankCount = null;
    g_iTanksCount = 0;
    ClearAllSearchStates();
    ResetSurvivorSnapshot();

    for (int i = 1; i <= MaxClients; i++)
    {
        g_hTimerTank[i] = null;
        g_bTeleportPending[i] = false;
        g_iRushTimes[i] = 0;
        g_iStuckTimes[i] = 0;
        g_LastPos[i][0] = g_LastPos[i][1] = g_LastPos[i][2] = 0.0;
    }
}

public void OnPluginEnd()
{
    ResetAllTankState();
}

public void CvarChanged(ConVar convar, const char[] ov, const char[] nv)
{
    g_bEnabled         = g_hEnable.BoolValue;
    g_bBlockCheckpoint = g_hBlockCheckpoint.BoolValue;
    g_bDebug           = g_hDebug.BoolValue;

    if (!g_bEnabled)
        ClearAllSearchStates();

    if (g_hTimerRusher != null && (!g_bEnabled || !g_hRusherPunish.BoolValue))
    {
        delete g_hTimerRusher;
        g_hTimerRusher = null;
    }
}

// ───────────────────────────────────────────────────────────────────────────────
// 事件
// ───────────────────────────────────────────────────────────────────────────────
public void Event_TankSpawn(Event e, const char[] name, bool dontBroadcast)
{
    if (!g_bEnabled) return;

    int tank = GetClientOfUserId(e.GetInt("userid"));
    if (tank > 0 && IsTank(tank))
    {
        UpdateTankCount(0, tank);
        BeginTankTracing(tank);
        BeginRusherTracing(true);
    }
}

public void Event_PlayerDeath(Event e, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(e.GetInt("userid"));
    if (client <= 0 || client > MaxClients) return;

    if (IsTank(client))
    {
        CleanupClientTankState(client, true);
        UpdateTankCount(client, 0);
        if (g_bEnabled)
        {
            delete g_hTimerUpdateTankCount;
            g_hTimerUpdateTankCount = CreateTimer(1.0, Timer_UpdateTankCount, _, TIMER_FLAG_NO_MAPCHANGE);
        }
    }
    else if (IsClientInGame(client) && GetClientTeam(client) == TEAM_SURVIVOR)
    {
        ResetSurvivorRuntime(client);
    }
}

public Action Event_RoundStart(Event e, const char[] name, bool dontBroadcast)
{
    ResetAllTankState();
    return Plugin_Continue;
}

public Action Event_RoundEnd(Event e, const char[] name, bool dontBroadcast)
{
    ResetAllTankState();
    return Plugin_Continue;
}

public void Event_PlayerDisconnect(Event e, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(e.GetInt("userid"));
    if (client <= 0 || client > MaxClients) return;

    bool wasTank = IsTank(client);
    CleanupClientTankState(client, true);
    ResetSurvivorRuntime(client);
    if (wasTank)
        UpdateTankCount(client, 0);
}

public void OnClientPutInServer(int client)
{
    if (client <= 0 || client > MaxClients) return;

    CancelTankSearch(client);
    g_bTeleportPending[client] = false;
    g_iStuckTimes[client] = 0;
    ResetSurvivorRuntime(client);
}

public void OnClientDisconnect(int client)
{
    if (client <= 0 || client > MaxClients) return;

    bool wasTank = IsTank(client);
    CleanupClientTankState(client, true);
    ResetSurvivorRuntime(client);
    if (wasTank)
        UpdateTankCount(client, 0);
}

public Action Timer_UpdateTankCount(Handle timer)
{
    if (g_hTimerUpdateTankCount == timer)
        g_hTimerUpdateTankCount = null;
    UpdateTankCount();
    return Plugin_Stop;
}

static void CleanupClientTankState(int client, bool unhookSdk)
{
    if (client <= 0 || client > MaxClients) return;

    CancelTankSearch(client);
    delete g_hTimerTank[client];
    g_hTimerTank[client] = null;
    g_iStuckTimes[client] = 0;
    g_bTeleportPending[client] = false;
    if (unhookSdk && IsClientInGame(client))
        SDKUnhook(client, SDKHook_PostThinkPost, SDK_UpdateThink_Stuck);
}

static void ResetSurvivorSnapshot()
{
    g_iSnapTick = -1;
    g_SnapSurCount = 0;
    for (int i = 0; i <= MAXPLAYERS; i++)
    {
        g_SnapSurClients[i] = 0;
        g_SnapSurIncap[i] = false;
        g_SnapSurNavArea[i] = Address_Null;
        g_SnapSurNavId[i] = -1;
    }
}

static void ResetAllTankState()
{
    delete g_hTimerRusher;
    g_hTimerRusher = null;
    delete g_hTimerUpdateTankCount;
    g_hTimerUpdateTankCount = null;
    g_iTanksCount = 0;
    ClearAllSearchStates();
    ResetSurvivorSnapshot();

    for (int i = 1; i <= MaxClients; i++)
    {
        CleanupClientTankState(i, true);
        ResetSurvivorRuntime(i);
    }
}

static void ClearTankTimerHandle(Handle timer)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_hTimerTank[i] == timer)
        {
            g_hTimerTank[i] = null;
            break;
        }
    }
}

static void UpdateTankCount(int excludeClient = 0, int includeClient = 0)
{
    int cnt = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == excludeClient)
            continue;
        if (i == includeClient || IsAliveTank(i))
            cnt++;
    }

    g_iTanksCount = cnt;

    if (cnt == 0)
    {
        if (g_hTimerRusher != null)
        {
            delete g_hTimerRusher;
            g_hTimerRusher = null;
        }
        if (g_iActiveSearchCount > 0)
            ClearAllSearchStates();
    }
}

// ───────────────────────────────────────────────────────────────────────────────
// 定时器：卡住 / 跑男
// ───────────────────────────────────────────────────────────────────────────────
static void BeginTankTracing(int tank)
{
    CancelTankSearch(tank);
    delete g_hTimerTank[tank];
    g_hTimerTank[tank] = null;
    g_iStuckTimes[tank] = 0;
    g_bTeleportPending[tank] = false;
    GetClientAbsOrigin(tank, g_LastPos[tank]);
    float interval = g_hCheckInterval.FloatValue;
    if (interval < 0.5)
        interval = 0.5;
    g_hTimerTank[tank] = CreateTimer(interval, Timer_CheckPos, GetClientUserId(tank), TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

static void BeginRusherTracing(bool reset = true)
{
    if (!g_hRusherPunish.BoolValue) return;

    if (reset)
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsClientInGame(i) && GetClientTeam(i) == TEAM_SURVIVOR && !IsFakeClient(i))
            {
                GetClientAbsOrigin(i, g_LastPos[i]);
                g_iRushTimes[i] = 0;
            }
        }
    }

    if (g_hTimerRusher == null)
        g_hTimerRusher = CreateTimer(g_hRusherCheckInterv.FloatValue, Timer_CheckRusher, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_CheckPos(Handle timer, int userid)
{
    if (!g_bEnabled)
    {
        ClearTankTimerHandle(timer);
        return Plugin_Stop;
    }

    int tank = GetClientOfUserId(userid);
    if (tank <= 0 || !IsAliveTank(tank))
    {
        if (tank > 0 && tank <= MaxClients)
            CancelTankSearch(tank);
        ClearTankTimerHandle(timer);
        return Plugin_Stop;
    }

    if (g_hTimerTank[tank] != timer)
        return Plugin_Stop;

    float pos[3];
    GetClientAbsOrigin(tank, pos);

    float moved = GetVectorDistance(pos, g_LastPos[tank], false);
    DBG("ASTT: Tank moved = %.1f", moved);

    bool busy = g_bTeleportPending[tank] || IsTankSearchActive(tank);
    if (moved < g_hNonStuckRadius.FloatValue && !IsPointHasIncappedNearby(pos) && !IsTankAttacking(tank))
    {
        if (g_iStuckTimes[tank] > 6 && !busy)
        {
            g_iStuckTimes[tank] = 0;
            g_bTeleportPending[tank] = true;
            SDKHook(tank, SDKHook_PostThinkPost, SDK_UpdateThink_Stuck);
        }
        else if (!busy)
        {
            g_iStuckTimes[tank]++;
        }
    }
    else
    {
        g_iStuckTimes[tank] = 0;
    }

    g_LastPos[tank] = pos;
    return Plugin_Continue;
}

public void SDK_UpdateThink_Stuck(int tank)
{
    SDKUnhook(tank, SDKHook_PostThinkPost, SDK_UpdateThink_Stuck);
    if (tank > 0 && tank <= MaxClients)
        g_bTeleportPending[tank] = false;
    TeleportTankStuck(tank);
}

public Action Timer_CheckRusher(Handle timer)
{
    if (!g_bEnabled || g_iTanksCount == 0)
    {
        g_hTimerRusher = null;
        return Plugin_Stop;
    }

    if (L4D_IsMissionFinalMap())
        return Plugin_Continue; // 救援关不惩罚

    if (GetSurvivorCountAlive() < g_hRusherMinPlayers.IntValue)
        return Plugin_Continue;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i) || IsFakeClient(i))
            continue;

        if (IsPinned(i) || IsIncapped(i))
            continue;

        int tank = GetNearestTankTo(i);
        if (tank == 0) continue;

        float spos[3], tpos[3];
        GetClientAbsOrigin(i,   spos);
        GetClientAbsOrigin(tank, tpos);

        float dist = GetVectorDistance(spos, tpos, false);

        float flowTank = L4D2Direct_GetFlowDistance(tank);
        float flowSur  = L4D2Direct_GetFlowDistance(i);

        if (flowTank == 0.0 || flowSur == 0.0 || flowTank >= flowSur)
        {
            g_iRushTimes[i] = 0;
            continue;
        }

        if (dist > g_hRusherDist.FloatValue)
        {
            g_iRushTimes[i]++;
            if (g_iRushTimes[i] >= g_hRusherCheckTimes.IntValue)
            {
                StartTeleportSearch(tank, i, SearchReason_Rusher);
                g_iRushTimes[i] = 0;
            }
        }
        else
        {
            g_iRushTimes[i] = 0;
        }
    }

    return Plugin_Continue;
}

// ───────────────────────────────────────────────────────────────────────────────
// 扩展探测 / 几何预计算 / 跨帧切片搜索状态机
// ───────────────────────────────────────────────────────────────────────────────
static void InitRingDirections()
{
    for (int k = 0; k < DOOR_ANG_STEPS; k++)
    {
        float rad = float(k) * (2.0 * 3.14159265358979323846 / float(DOOR_ANG_STEPS));
        g_fRingDirX[k] = Cosine(rad);
        g_fRingDirY[k] = Sine(rad);
    }
}

static void UpdateSpawnAccelAvailability()
{
    bool active = LibraryExists(ANNE_SPAWN_ACCEL_LIBRARY)
        && GetFeatureStatus(FeatureType_Native, "AnneSpawn_IsActive") == FeatureStatus_Available
        && AnneSpawn_IsActive();

    g_bAccelHasSnapshot = active
        && GetFeatureStatus(FeatureType_Native, "AnneSpawn_SetSurvivorSnapshot") == FeatureStatus_Available;
    g_bAccelHasSafety = active && g_bAccelHasSnapshot
        && GetFeatureStatus(FeatureType_Native, "AnneSpawn_TestPointSafety") == FeatureStatus_Available;
    g_bAccelHasSafetyEx = active && g_bAccelHasSnapshot
        && GetFeatureStatus(FeatureType_Native, "AnneSpawn_TestPointSafetyEx") == FeatureStatus_Available;
    g_bAccelHasCompleteVis = active && g_bAccelHasSnapshot
        && GetFeatureStatus(FeatureType_Native, "AnneSpawn_IsAreaCompletelyVisible") == FeatureStatus_Available;
    g_bAccelHasPathExists = active
        && GetFeatureStatus(FeatureType_Native, "AnneSpawn_PathExists") == FeatureStatus_Available;
}

static bool IsTankSearchActive(int tank)
{
    return tank > 0 && tank <= MaxClients && g_SearchStage[tank] != SearchStage_Idle;
}

static void CancelTankSearch(int tank)
{
    if (tank <= 0 || tank > MaxClients)
        return;

    if (g_SearchStage[tank] != SearchStage_Idle)
    {
        g_SearchStage[tank] = SearchStage_Idle;
        if (g_iActiveSearchCount > 0)
            g_iActiveSearchCount--;
    }

    g_SearchReason[tank] = SearchReason_None;
    g_SearchTankUserId[tank] = 0;
    g_SearchTargetUserId[tank] = 0;
    g_SearchAnchorPos[tank][0] = g_SearchAnchorPos[tank][1] = g_SearchAnchorPos[tank][2] = 0.0;
    g_SearchDoorPos[tank][0] = g_SearchDoorPos[tank][1] = g_SearchDoorPos[tank][2] = 0.0;
    g_SearchDoorBestDist[tank] = 9999999.0;
    g_SearchDoorThreshold[tank] = 0.0;
    g_SearchRingIdx[tank] = 0;
    g_SearchAngleIdx[tank] = 0;
    g_SearchAttempt[tank] = 0;
}

static void ClearAllSearchStates()
{
    g_iSearchGeneration++;
    g_bSearchFrameScheduled = false;
    g_iActiveSearchCount = 0;
    g_iSearchRoundRobin = 1;

    for (int i = 1; i <= MAXPLAYERS; i++)
    {
        g_SearchStage[i] = SearchStage_Idle;
        g_SearchReason[i] = SearchReason_None;
        g_SearchTankUserId[i] = 0;
        g_SearchTargetUserId[i] = 0;
        g_SearchAnchorPos[i][0] = g_SearchAnchorPos[i][1] = g_SearchAnchorPos[i][2] = 0.0;
        g_SearchDoorPos[i][0] = g_SearchDoorPos[i][1] = g_SearchDoorPos[i][2] = 0.0;
        g_SearchDoorBestDist[i] = 9999999.0;
        g_SearchDoorThreshold[i] = 0.0;
        g_SearchRingIdx[i] = 0;
        g_SearchAngleIdx[i] = 0;
        g_SearchAttempt[i] = 0;
    }
}

static void ScheduleSearchFrame()
{
    if (g_bSearchFrameScheduled || g_iActiveSearchCount <= 0)
        return;

    g_bSearchFrameScheduled = true;
    RequestFrame(Frame_StepTeleportSearches, g_iSearchGeneration);
}

static void TeleportTankStuck(int tank)
{
    if (!IsAliveTank(tank))
        return;

    int target = GetClosestMobileSurvivorTo(tank);
    if (!IsAliveSurvivor(target))
        return;

    StartTeleportSearch(tank, target, SearchReason_Stuck);
}

/**
 * 启动跨帧切片搜点：根据“生还者与安全门距离”决定传“门口”或“近点”（均排除 CHECKPOINT）。
 * 每帧最多评估 SEARCH_CANDIDATES_PER_FRAME 个候选点，消除单帧卡顿尖峰。
 */
static bool StartTeleportSearch(int tank, int survivor, SearchReason reason)
{
    if (!g_bEnabled || !IsAliveTank(tank) || !IsAliveSurvivor(survivor))
        return false;

    if (g_SearchStage[tank] != SearchStage_Idle)
        return false;

    GetClientAbsOrigin(survivor, g_SearchAnchorPos[tank]);
    g_SearchReason[tank] = reason;
    g_SearchTankUserId[tank] = GetClientUserId(tank);
    g_SearchTargetUserId[tank] = GetClientUserId(survivor);
    g_SearchDoorPos[tank][0] = g_SearchDoorPos[tank][1] = g_SearchDoorPos[tank][2] = 0.0;
    g_SearchDoorBestDist[tank] = 9999999.0;
    g_SearchDoorThreshold[tank] = g_hDoorThreshold.FloatValue;
    g_SearchRingIdx[tank] = 0;
    g_SearchAngleIdx[tank] = 0;
    g_SearchAttempt[tank] = 0;

    if (g_SearchDoorThreshold[tank] > 0.0)
        g_SearchStage[tank] = SearchStage_FindDoor;
    else
        g_SearchStage[tank] = SearchStage_NearRandom;

    g_iActiveSearchCount++;
    ScheduleSearchFrame();
    return true;
}

static int NextActiveSearchTank()
{
    if (g_iActiveSearchCount <= 0 || MaxClients <= 0)
        return 0;

    if (g_iSearchRoundRobin < 1 || g_iSearchRoundRobin > MaxClients)
        g_iSearchRoundRobin = 1;

    for (int offset = 0; offset < MaxClients; offset++)
    {
        int idx = ((g_iSearchRoundRobin - 1 + offset) % MaxClients) + 1;
        if (g_SearchStage[idx] != SearchStage_Idle)
        {
            g_iSearchRoundRobin = (idx % MaxClients) + 1;
            return idx;
        }
    }
    return 0;
}

public void Frame_StepTeleportSearches(any generation)
{
    g_bSearchFrameScheduled = false;

    if (generation != g_iSearchGeneration || !g_bEnabled || g_iTanksCount <= 0 || g_iActiveSearchCount <= 0)
    {
        if (g_iActiveSearchCount > 0)
            ClearAllSearchStates();
        return;
    }

    int budget = SEARCH_CANDIDATES_PER_FRAME;
    while (budget > 0 && g_iActiveSearchCount > 0)
    {
        int tank = NextActiveSearchTank();
        if (tank <= 0)
        {
            ClearAllSearchStates();
            break;
        }

        if (!IsAliveTank(tank) || GetClientUserId(tank) != g_SearchTankUserId[tank])
        {
            CancelTankSearch(tank);
            continue;
        }

        int slice = (g_iActiveSearchCount > 1 && budget > 4) ? 4 : budget;
        int sliceBudget = slice;

        switch (g_SearchStage[tank])
        {
            case SearchStage_FindDoor:
            {
                StepSearchFindDoor(tank, sliceBudget);
            }
            case SearchStage_Doorstep:
            {
                if (!EnsureSurvivorSnapshot())
                {
                    CancelTankSearch(tank);
                    continue;
                }
                StepSearchDoorstep(tank, sliceBudget);
            }
            case SearchStage_NearRandom:
            {
                if (!EnsureSurvivorSnapshot())
                {
                    CancelTankSearch(tank);
                    continue;
                }
                StepSearchNearRandom(tank, sliceBudget);
            }
            default:
            {
                CancelTankSearch(tank);
            }
        }

        int spent = slice - sliceBudget;
        budget -= (spent > 0) ? spent : 1;
    }

    if (g_iActiveSearchCount > 0)
        ScheduleSearchFrame();
}

static void CompleteTeleportSearch(int tank, const float spawn[3])
{
    SearchReason reason = g_SearchReason[tank];
    int targetUserId = g_SearchTargetUserId[tank];

    CancelTankSearch(tank);

    if (!g_bEnabled || !IsAliveTank(tank))
        return;

    static const float zeroVel[3] = { 0.0, 0.0, 0.0 };
    TeleportEntity(tank, spawn, NULL_VECTOR, zeroVel);

    #if defined COMMANDABOT_RESET
        int newtarget = GetClosestMobileSurvivorTo(tank);
        if (IsAliveSurvivor(newtarget))
        {
            Logic_RunScript(COMMANDABOT_RESET,  GetClientUserId(tank), GetClientUserId(newtarget));
            Logic_RunScript(COMMANDABOT_ATTACK, GetClientUserId(tank), GetClientUserId(newtarget));
        }
    #endif

    if (reason == SearchReason_Stuck)
    {
        PrintHintTextToAll("注意：Tank 卡住，按门口阈值传送（非安全门）。");
    }
    else if (reason == SearchReason_Rusher)
    {
        int rusher = GetClientOfUserId(targetUserId);
        if (rusher > 0 && IsClientInGame(rusher))
            CPrintToChatAll("%t", "L4D2StuckTankTeleport_RunningTooFastTeleportTank", rusher);
    }
}

// ───────────────────────────────────────────────────────────────────────────────
// 阶段 A：在生还者周围分圈搜最近 CHECKPOINT（带数学半径剪枝）
// ───────────────────────────────────────────────────────────────────────────────
static void StepSearchFindDoor(int tank, int &budget)
{
    static const float rings[DOOR_FIND_RING_COUNT] = {200.0, 400.0, 800.0, 1200.0, 1600.0, 2000.0};
    static const float down[3] = {90.0, 0.0, 0.0};

    float maxRadius = (g_SearchDoorThreshold[tank] < DOOR_SEARCH_RADIUS)
        ? g_SearchDoorThreshold[tank]
        : DOOR_SEARCH_RADIUS;

    while (budget > 0)
    {
        int r = g_SearchRingIdx[tank];
        int k = g_SearchAngleIdx[tank];

        if (k == 0 && (r >= DOOR_FIND_RING_COUNT || rings[r] > maxRadius || rings[r] >= g_SearchDoorBestDist[tank]))
        {
            if (g_SearchDoorBestDist[tank] <= g_SearchDoorThreshold[tank])
            {
                g_SearchStage[tank] = SearchStage_Doorstep;
                g_SearchRingIdx[tank] = 0;
                g_SearchAngleIdx[tank] = 0;
            }
            else
            {
                g_SearchStage[tank] = SearchStage_NearRandom;
                g_SearchAttempt[tank] = 0;
            }
            return;
        }

        if (r >= DOOR_FIND_RING_COUNT)
        {
            g_SearchStage[tank] = SearchStage_NearRandom;
            g_SearchAttempt[tank] = 0;
            return;
        }

        g_SearchAngleIdx[tank] = k + 1;
        if (g_SearchAngleIdx[tank] >= DOOR_ANG_STEPS)
        {
            g_SearchAngleIdx[tank] = 0;
            g_SearchRingIdx[tank] = r + 1;
        }
        budget--;

        float probe[3];
        probe[0] = g_SearchAnchorPos[tank][0] + g_fRingDirX[k] * rings[r];
        probe[1] = g_SearchAnchorPos[tank][1] + g_fRingDirY[k] * rings[r];
        probe[2] = g_SearchAnchorPos[tank][2] + 200.0;

        TR_TraceRay(probe, down, MASK_SOLID, RayType_Infinite);
        if (!TR_DidHit())
            continue;

        float hit[3];
        TR_GetEndPosition(hit);

        Address area = L4D2Direct_GetTerrorNavArea(hit);
        if (area == Address_Null)
            continue;

        if (!(L4D_GetNavArea_SpawnAttributes(area) & CHECKPOINT))
            continue;

        float d = GetVectorDistance(g_SearchAnchorPos[tank], hit, false);
        if (d < g_SearchDoorBestDist[tank])
        {
            g_SearchDoorBestDist[tank] = d;
            g_SearchDoorPos[tank][0] = hit[0];
            g_SearchDoorPos[tank][1] = hit[1];
            g_SearchDoorPos[tank][2] = hit[2];
        }
    }
}

// ───────────────────────────────────────────────────────────────────────────────
// 阶段 B：门口（CHECKPOINT 外沿的非 CHECKPOINT 区域）
// ───────────────────────────────────────────────────────────────────────────────
static void StepSearchDoorstep(int tank, int &budget)
{
    static const float down[3] = {90.0, 0.0, 0.0};

    while (budget > 0)
    {
        int r = g_SearchRingIdx[tank];
        int k = g_SearchAngleIdx[tank];

        if (r >= DOORSTEP_RING_COUNT)
        {
            DBG("ASTT: Doorstep search failed, fallback to NEAR.");
            g_SearchStage[tank] = SearchStage_NearRandom;
            g_SearchAttempt[tank] = 0;
            return;
        }

        g_SearchAngleIdx[tank] = k + 1;
        if (g_SearchAngleIdx[tank] >= DOOR_ANG_STEPS)
        {
            g_SearchAngleIdx[tank] = 0;
            g_SearchRingIdx[tank] = r + 1;
        }
        budget--;

        float radius = DOOR_RING_START + float(r) * DOOR_RING_STEP;
        float probe[3];
        probe[0] = g_SearchDoorPos[tank][0] + g_fRingDirX[k] * radius;
        probe[1] = g_SearchDoorPos[tank][1] + g_fRingDirY[k] * radius;
        probe[2] = g_SearchDoorPos[tank][2] + 200.0;

        TR_TraceRay(probe, down, MASK_SOLID, RayType_Infinite);
        if (!TR_DidHit())
            continue;

        float hit[3];
        TR_GetEndPosition(hit);
        hit[2] += NAV_MESH_HEIGHT;

        float finalPos[3];
        if (EvaluateTeleportCandidate(hit, DOOR_RING_END * 2.0, finalPos))
        {
            CompleteTeleportSearch(tank, finalPos);
            return;
        }
    }
}

// ───────────────────────────────────────────────────────────────────────────────
// 阶段 C：近点随机搜索（非 CHECKPOINT）
// ───────────────────────────────────────────────────────────────────────────────
static void StepSearchNearRandom(int tank, int &budget)
{
    static const float down[3] = {90.0, 0.0, 0.0};

    float minX = g_SearchAnchorPos[tank][0] - TP_BOX_RADIUS;
    float maxX = g_SearchAnchorPos[tank][0] + TP_BOX_RADIUS;
    float minY = g_SearchAnchorPos[tank][1] - TP_BOX_RADIUS;
    float maxY = g_SearchAnchorPos[tank][1] + TP_BOX_RADIUS;
    float minZ = g_SearchAnchorPos[tank][2];
    float maxZ = g_SearchAnchorPos[tank][2] + TP_BOX_RADIUS;

    while (budget > 0)
    {
        if (g_SearchAttempt[tank] >= TP_ATTEMPTS)
        {
            CancelTankSearch(tank);
            return;
        }

        g_SearchAttempt[tank]++;
        budget--;

        float tryPos[3], endPos[3];
        tryPos[0] = GetRandomFloat(minX, maxX);
        tryPos[1] = GetRandomFloat(minY, maxY);
        tryPos[2] = GetRandomFloat(minZ, maxZ);

        TR_TraceRay(tryPos, down, MASK_SOLID, RayType_Infinite);
        if (!TR_DidHit() || TR_StartSolid() || TR_AllSolid())
            continue;
        TR_GetEndPosition(endPos);
        tryPos = endPos;
        tryPos[2] += NAV_MESH_HEIGHT;

        float finalPos[3];
        if (EvaluateTeleportCandidate(tryPos, TP_BOX_RADIUS * 1.73, finalPos))
        {
            CompleteTeleportSearch(tank, finalPos);
            return;
        }
    }
}

// ───────────────────────────────────────────────────────────────────────────────
// 生还者快照 & 候选点统一评估（优先 anne_spawn_accel，无扩展无缝回退）
// ───────────────────────────────────────────────────────────────────────────────
static bool EnsureSurvivorSnapshot()
{
    int tick = GetGameTickCount();
    if (g_iSnapTick == tick)
        return g_SnapSurCount > 0;

    g_iSnapTick = tick;
    g_SnapSurCount = 0;

    const float SIDE = 16.0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsAliveSurvivor(i))
            continue;
        if (g_SnapSurCount >= 64)
            break;

        int slot = g_SnapSurCount++;
        g_SnapSurClients[slot] = i;
        g_SnapSurIncap[slot] = IsIncapped(i);
        GetClientAbsOrigin(i, g_SnapSurOrigin[slot]);
        GetClientEyePosition(i, g_SnapSurEye[slot]);

        Address area = L4D2Direct_GetTerrorNavArea(g_SnapSurOrigin[slot]);
        if (area == Address_Null)
            area = L4D_GetNearestNavArea(g_SnapSurOrigin[slot], 120.0, false, false, false, TEAM_INFECTED);
        g_SnapSurNavArea[slot] = area;
        g_SnapSurNavId[slot] = (area != Address_Null) ? L4D_GetNavAreaID(area) : -1;

        if (g_bAccelHasSnapshot)
        {
            float ang[3], fwd[3], right[3], up[3];
            GetClientEyeAngles(i, ang);
            GetAngleVectors(ang, fwd, right, up);

            int base = slot * 3;
            for (int axis = 0; axis < 3; axis++)
            {
                float eyeVal = g_SnapSurEye[slot][axis];
                float off = right[axis] * SIDE;
                g_SnapSurEyesFlat[base + axis] = eyeVal;
                g_SnapSurEyesLFlat[base + axis] = eyeVal - off;
                g_SnapSurEyesRFlat[base + axis] = eyeVal + off;
            }
        }
    }

    if (g_bAccelHasSnapshot && g_SnapSurCount > 0)
    {
        AnneSpawn_SetSurvivorSnapshot(
            g_SnapSurClients,
            g_SnapSurIncap,
            g_SnapSurEyesFlat,
            g_SnapSurEyesLFlat,
            g_SnapSurEyesRFlat,
            g_SnapSurCount
        );
    }

    return g_SnapSurCount > 0;
}

static bool EvaluateTeleportCandidate(const float candidatePos[3], float maxPathDist, float outFinalPos[3])
{
    float queryPos[3];
    queryPos[0] = candidatePos[0];
    queryPos[1] = candidatePos[1];
    queryPos[2] = candidatePos[2];

    Address candArea = L4D2Direct_GetTerrorNavArea(queryPos);
    if (candArea == Address_Null)
        return false;

    if (g_bBlockCheckpoint && (L4D_GetNavArea_SpawnAttributes(candArea) & CHECKPOINT))
        return false;

    // 高台不能凭垂直落差满足最小间距。贴地后还要复核下方候选的实际距离。
    for (int s = 0; s < g_SnapSurCount; s++)
    {
        float dx = candidatePos[0] - g_SnapSurEye[s][0];
        float dy = candidatePos[1] - g_SnapSurEye[s][1];
        float dz = candidatePos[2] - g_SnapSurEye[s][2];
        if (dx * dx + dy * dy + (dz < 0.0 ? dz * dz : 0.0) < TP_MINDIST_SEP_SQ)
            return false;
    }

    // 扩展可用时，O(1) 区域级完全可见预剪枝（雾效安全）
    if (g_bAccelHasCompleteVis && AnneSpawn_IsAreaCompletelyVisible(candArea))
        return false;

    float finalPos[3];
    finalPos[0] = candidatePos[0];
    finalPos[1] = candidatePos[1];
    finalPos[2] = candidatePos[2];

    if (g_bAccelHasSafetyEx)
    {
        if (AnneSpawn_TestPointSafetyEx(candidatePos, candArea, true, false, 0, finalPos) != AnneSpawnSafety_Safe)
            return false;
    }
    else
    {
        if (g_bAccelHasSafety && AnneSpawn_TestPointSafety(candidatePos, true, false, 0) != AnneSpawnSafety_Safe)
            return false;
        if (!ResolveTankLanding(candidatePos, finalPos) || IsPointVisibleToAnySurvivorSnapshot(finalPos))
            return false;
    }

    // Hull 可能只挂住窄檐。脚下中心必须有实体支撑和同层可走的 Nav。
    queryPos = finalPos;
    queryPos[2] += 2.0;
    float down[3], normal[3];
    down = finalPos;
    down[2] -= 18.0;
    TR_TraceRayFilter(queryPos, down, MASK_SOLID, RayType_EndPoint, TR_FilterForHull, 0);
    if (!TR_DidHit() || TR_StartSolid() || TR_AllSolid())
        return false;
    TR_GetPlaneNormal(INVALID_HANDLE, normal);
    if (normal[2] < 0.7)
        return false;

    Address pathCandArea = L4D2Direct_GetTerrorNavArea(queryPos, 48.0);
    if (pathCandArea == Address_Null)
        pathCandArea = L4D_GetNearestNavArea(queryPos, 48.0, false, true, true, TEAM_INFECTED);
    if (pathCandArea == Address_Null
        || FloatAbs(L4D_NavArea_GetZ(pathCandArea, queryPos) - finalPos[2]) > 24.0
        || L4D_NavArea_IsBlocked(pathCandArea, TEAM_INFECTED, false)
        || (g_bBlockCheckpoint && (L4D_GetNavArea_SpawnAttributes(pathCandArea) & CHECKPOINT)))
        return false;

    int nearSlot = -1;
    float nearDistSq = 1.0e20;
    for (int s = 0; s < g_SnapSurCount; s++)
    {
        float dSq = GetVectorDistance(finalPos, g_SnapSurEye[s], true);
        if (dSq < nearDistSq)
        {
            nearDistSq = dSq;
            nearSlot = s;
        }
    }
    if (nearSlot < 0 || nearDistSq < TP_MINDIST_SEP_SQ)
        return false;

    Address surArea = g_SnapSurNavArea[nearSlot];
    if (surArea == Address_Null)
        return false;

    if (pathCandArea != surArea)
    {
        if (g_bAccelHasPathExists)
        {
            int candId = L4D_GetNavAreaID(pathCandArea);
            int surId = g_SnapSurNavId[nearSlot];
            if (!AnneSpawn_PathExists(pathCandArea, candId, surArea, surId,
                                      maxPathDist, 0, TEAM_INFECTED, false, true))
                return false;
        }
        else
        {
            if (!L4D2_NavAreaBuildPath(pathCandArea, surArea, maxPathDist, TEAM_INFECTED, false))
                return false;
        }
    }

    outFinalPos[0] = finalPos[0];
    outFinalPos[1] = finalPos[1];
    outFinalPos[2] = finalPos[2];
    return true;
}

// ───────────────────────────────────────────────────────────────────────────────
// 回退路径：无 anne_spawn_accel 时的同步零 Handle 分配可见性 / Hull 检测
// ───────────────────────────────────────────────────────────────────────────────
static bool IsPointVisibleToAnySurvivorSnapshot(const float pos[3])
{
    float head[3];
    head[0] = pos[0];
    head[1] = pos[1];
    head[2] = pos[2] + 62.0;

    for (int s = 0; s < g_SnapSurCount; s++)
    {
        int client = g_SnapSurClients[s];
        if (RayVisibleToEye(client, g_SnapSurEye[s], pos))
            return true;

        if (RayVisibleToEye(client, g_SnapSurEye[s], head))
            return true;
    }

    return false;
}

static bool RayVisibleToEye(int client, const float eye[3], const float target[3])
{
    float dir[3], ang[3];
    MakeVectorFromPoints(target, eye, dir);
    GetVectorAngles(dir, ang);

    TR_TraceRayFilter(target, ang, MASK_VISIBLE, RayType_Infinite, TR_FilterSkipPlayers, client);
    if (!TR_DidHit())
        return true;

    float hit[3];
    TR_GetEndPosition(hit);
    return (GetVectorDistance(target, hit, false) + 75.0) >= GetVectorDistance(eye, target, false);
}

public bool TR_FilterSkipPlayers(int entity, int contentsMask, any data)
{
    if (entity == data) return false;
    if (entity >= 1 && entity <= MaxClients) return false;
    return true;
}

static bool ResolveTankLanding(const float at[3], float landing[3])
{
    float end[3];
    end = at;
    end[2] -= 36.0;
    TR_TraceHullFilter(at, end, HULL_MIN, HULL_MAX, MASK_PLAYERSOLID, TR_FilterForHull, 0);
    if (TR_StartSolid() || TR_AllSolid() || TR_GetFraction() >= 1.0)
        return false;
    TR_GetEndPosition(landing);
    end = landing;
    end[2] += 62.0;
    return !(TR_GetPointContents(end) & (CONTENTS_WATER | CONTENTS_SLIME));
}

public bool TR_FilterForHull(int entity, int contentsMask, any data)
{
    if (entity <= MaxClients || !IsValidEntity(entity))
        return false;

    static char cls[32];
    GetEntityClassname(entity, cls, sizeof cls);

    // 忽略仅拦 AI 的 blocker（避免把“反AI区块”当实体撞上）
    if (StrEqual(cls, "infected") || StrEqual(cls, "witch"))
        return false;
    if (StrEqual(cls, "env_physics_blocker") || StrEqual(cls, "env_player_blocker"))
    {
        int t = GetEntProp(entity, Prop_Data, "m_nBlockType");
        if (t == 1 || t == 2) // block infected / infected+physics
            return false;
    }
    return true;
}

// ───────────────────────────────────────────────────────────────────────────────
// 便捷 / 状态
// ───────────────────────────────────────────────────────────────────────────────
static bool IsTankAttacking(int tank)
{
    return GetEntProp(tank, Prop_Send, "m_fireLayerSequence") > 0;
}

static bool IsPointHasIncappedNearby(const float origin[3])
{
    float p[3];
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsAliveSurvivor(i) && IsIncapped(i))
        {
            GetClientAbsOrigin(i, p);
            if (GetVectorDistance(p, origin, false) <= TANK_CLAW_RANGE)
                return true;
        }
    }
    return false;
}

static bool IsAliveSurvivor(int client)
{
    return IsValidSurvivor(client) && IsPlayerAlive(client);
}

static bool IsTank(int client)
{
    if (client <= 0 || client > MaxClients) return false;
    if (!IsClientInGame(client)) return false;
    if (GetClientTeam(client) != TEAM_INFECTED) return false;
    return (GetEntProp(client, Prop_Send, "m_zombieClass") == 8);
}

static bool IsAliveTank(int client)
{
    if (!IsTank(client)) return false;
    if (!IsPlayerAlive(client)) return false;
    return GetEntProp(client, Prop_Send, "m_isGhost") == 0;
}

static bool IsIncapped(int client)
{
    return GetEntProp(client, Prop_Send, "m_isIncapacitated", 1) == 1;
}

static bool IsPinned(int client)
{
    return L4D_IsPlayerPinned(client);
}

static int GetSurvivorCountAlive()
{
    int c = 0;
    for (int i = 1; i <= MaxClients; i++)
        if (IsAliveSurvivor(i)) c++;
    return c;
}

static void ResetSurvivorRuntime(int client)
{
    if (client <= 0 || client > MaxClients) return;
    g_LastPos[client][0] = g_LastPos[client][1] = g_LastPos[client][2] = 0.0;
    g_iRushTimes[client] = 0;
}

static int GetNearestTankTo(int client)
{
    if (!IsClientInGame(client)) return 0;

    float me[3], pos[3];
    GetClientAbsOrigin(client, me);

    float mind = 9999999.0;
    int ret = 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsAliveTank(i)) continue;
        GetClientAbsOrigin(i, pos);
        float d = GetVectorDistance(me, pos, false);
        if (d < mind) { mind = d; ret = i; }
    }
    return ret;
}

static int GetClosestMobileSurvivorTo(int tank)
{
    float tpos[3], spos[3];
    GetClientAbsOrigin(tank, tpos);

    float mind = 9999999.0;
    int ret = 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsAliveSurvivor(i)) continue;
        if (IsPinned(i) || IsIncapped(i)) continue;

        GetClientAbsOrigin(i, spos);
        float d = GetVectorDistance(tpos, spos, false);
        if (d < mind) { mind = d; ret = i; }
    }
    return ret;
}
