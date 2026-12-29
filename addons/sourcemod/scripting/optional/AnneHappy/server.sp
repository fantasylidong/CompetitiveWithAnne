#pragma semicolon 1
#pragma newdecls required
#pragma tabsize 0

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <colors>
#include <l4d2lib>
#include <left4dhooks>
#undef REQUIRE_PLUGIN
#include <CreateSurvivorBot>
#include <witch_and_tankifier>

// =============================================
// AnneServer Server Function
// 静音/旁观队聊功能统一由 fixes/bequiet.sp 负责，避免重复监听。
// =============================================

#define CVAR_FLAGS                     FCVAR_NONE
#define IsValidClient(%1)              (1 <= %1 && %1 <= MaxClients && IsClientInGame(%1))
#define IsValidAliveClient(%1)         (IsValidClient(%1) && IsPlayerAlive(%1))
#define AUTO_GIVE_ENTITY_RESERVE       64
#define L4D_SLOT_PILLS                 4
#define SURVIVOR_CHAR_COUNT            8

enum ZombieClass
{
    ZC_SMOKER = 1,
    ZC_BOOMER,
    ZC_HUNTER,
    ZC_SPITTER,
    ZC_JOCKEY,
    ZC_CHARGER,
    ZC_WITCH,
    ZC_TANK
};

static const char sFinalMapName[14][] =
{
    "c1m4_atrium",
    "c2m5_concert",
    "c3m4_plantation",
    "c4m5_milltown_escape",
    "c5m5_bridge",
    "c6m3_port",
    "c7m3_port",
    "c8m5_rooftop",
    "c9m2_lots",
    "c10m5_houseboat",
    "c11m5_runway",
    "c12m5_cornfield",
    "c13m4_cutthroatcreek",
    "c14m2_lighthouse"
};

static const char g_sStandardSurvivorModels[SURVIVOR_CHAR_COUNT][] =
{
    "models/survivors/survivor_gambler.mdl",
    "models/survivors/survivor_producer.mdl",
    "models/survivors/survivor_coach.mdl",
    "models/survivors/survivor_mechanic.mdl",
    "models/survivors/survivor_namvet.mdl",
    "models/survivors/survivor_teenangst.mdl",
    "models/survivors/survivor_biker.mdl",
    "models/survivors/survivor_manager.mdl"
};

static const char g_sLightL4D1SurvivorModels[4][] =
{
    "models/survivors/survivor_namvet_light.mdl",
    "models/survivors/survivor_teenangst_light.mdl",
    "models/survivors/survivor_biker_light.mdl",
    "models/survivors/survivor_manager_light.mdl"
};

public Plugin myinfo =
{
    name        = "AnneServer Server Function",
    author      = "def075, Caibiii, 东, simplified by ChatGPT",
    description = "AnneServer helpers (survivor management, transition heal, BW notify, sound filter)",
    version     = "2026.12.29",
    url         = "https://github.com/Caibiii/AnneServer"
};

// ====== 全局 ConVar / 状态（保留原生还管理等） ======
ConVar hMaxSurvivors, hSurvivorsManagerEnable, hCvarAutoKickTank;
ConVar g_cvResetOnTransition;          // 满血+清背包（原逻辑）
ConVar g_cvHeal50OnTransition;         // 新增：通关/切图最低50实血+重置倒地次数
ConVar g_cvHealOnLeaveSafeArea;        // 首次离开安全区时回满血
ConVar g_cvWarpSpawnToStart;           // 生还 player_spawn 后拉回起始点
ConVar g_cvRoundWipeCount;             // 通过 A2S_RULES 发布当前地图团灭次数

int   iMaxSurvivors, iEnable, iAutoKickTankEnable;
int   g_RoundWipeCount = 0;

bool  g_bWitchAndTankSystemAvailable = false;
bool  g_bFirstMapInScenario = false;
ConVar g_cvSurvivorLimit = null;
bool  g_bSavedSurvivorLimitUpper = false;
bool  g_bOrigSurvivorLimitHasUpper = false;
float g_fOrigSurvivorLimitUpper = 4.0;
Handle g_hSDK_GetMissionInfo = null;
Handle g_hSDK_KeyValues_GetInt = null;

// ---- 黑白提醒 ----
ConVar g_cvBWEnable, g_cvBWTeam, g_cvBWSound;
bool   g_bwAnnounced[MAXPLAYERS + 1];
char   g_bwSound[PLATFORM_MAX_PATH];

bool   g_bAutoGiveHandledThisRound;

public void OnPluginStart()
{
	LoadTranslations("server.phrases");
    // ---- 声音屏蔽（烟花/演唱会）----
    AddNormalSoundHook(view_as<NormalSHook>(OnNormalSound));
    AddAmbientSoundHook(view_as<AmbientSHook>(OnAmbientSound));

    // ---- 事件注册（保留原逻辑）----
    HookEvent("witch_killed",            WitchKilled_Event);
    HookEvent("round_start",             RoundStart_Event);
    HookEvent("finale_win",              ResetSurvivors);
    HookEvent("map_transition",          ResetSurvivors);
    HookEvent("player_spawn",            Event_PlayerSpawn);
    HookEvent("player_incapacitated",    OnPlayerIncappedOrDeath);
    HookEvent("player_death",            OnPlayerIncappedOrDeath);

    // ---- 管理命令 ----
    RegConsoleCmd("sm_setbot", SetBot);
    RegAdminCmd("sm_kicktank", KickMoreTankThanOne, ADMFLAG_GENERIC, "有多只Tank时，随机踢至只有一只");
    g_cvSurvivorLimit = FindConVar("survivor_limit");
    if (g_cvSurvivorLimit != null)
    {
        g_bOrigSurvivorLimitHasUpper = g_cvSurvivorLimit.GetBounds(ConVarBound_Upper, g_fOrigSurvivorLimitUpper);
        g_bSavedSurvivorLimitUpper = true;
        SetConVarBounds(g_cvSurvivorLimit, ConVarBound_Upper, true, 31.0);
    }
    RegAdminCmd("sm_addbot",   ADMAddBot, ADMFLAG_ROOT, "添加一个生还者Bot（不会被本插件踢）");
    RegAdminCmd("sm_delbot",   ADMDelBot, ADMFLAG_ROOT, "删除一个未被接管的生还者Bot");
    RegConsoleCmd("sm_zs", ZiSha);
    RegConsoleCmd("sm_kill", ZiSha);

    // ---- 生还管理 ConVar ----
    hSurvivorsManagerEnable = CreateConVar("l4d_multislots_survivors_manager_enable", "0",
        "是否启用生还者数量管理 (0/1)", CVAR_FLAGS, true, 0.0, true, 1.0);
    hMaxSurvivors = CreateConVar("l4d_multislots_max_survivors", "4",
        "生还者最大人数（仅踢Bot，不踢真人，最小4，最大8）", CVAR_FLAGS, true, 4.0, true, 8.0);
    hCvarAutoKickTank = CreateConVar("l4d_multislots_autokicktank", "0",
        "当场上Tank>1时，是否自动踢至只剩1只 (0/1)", CVAR_FLAGS, true, 0.0, true, 1.0);

    // ---- 切图/通关重置开关 ----
    g_cvResetOnTransition = CreateConVar("anne_reset_on_transition", "0",
        "通关/切图时是否执行 RestoreHealth + ResetInventory (0=否,1=是)", CVAR_FLAGS, true, 0.0, true, 1.0);

    // ---- 最低50实血（仅在未启用满血清背包时使用）----
    g_cvHeal50OnTransition = CreateConVar("anne_heal50_on_transition", "0",
        "通关/切图时，仅将存活生还者实血<50补至50，并将所有存活生还者倒地次数重置为0；>=50实血不变。仅在 anne_reset_on_transition=0 时生效",
        CVAR_FLAGS, true, 0.0, true, 1.0);

    g_cvHealOnLeaveSafeArea = CreateConVar("anne_heal_on_leave_safe_area", "1",
        "首次离开安全区时是否回满血并重置倒地次数 (0/1)", CVAR_FLAGS, true, 0.0, true, 1.0);

    g_cvWarpSpawnToStart = CreateConVar("anne_spawn_warp_to_start", "1",
        "生还者 player_spawn 后是否在未离开安全区前传送到起始点 (0/1)", CVAR_FLAGS, true, 0.0, true, 1.0);
    g_cvRoundWipeCount = CreateConVar("anne_round_wipe_count", "0",
        "当前地图已发生的团灭次数（只读状态）",
        FCVAR_NOTIFY | FCVAR_DONTRECORD, true, 0.0);
    PublishRoundWipeCount();

    // ---- 黑白提醒 ----
    HookEvent("revive_success",       Event_ReviveSuccess);
    HookEvent("heal_success",         Event_HealSuccess);
    HookEvent("defibrillator_used",   Event_DefibUsed);

    g_cvBWEnable = CreateConVar("l4d_bw_notify_enable", "1", "启用生还黑白提醒 (0/1)", CVAR_FLAGS, true, 0.0, true, 1.0);
    g_cvBWTeam   = CreateConVar("l4d_bw_notify_team",   "1", "0=只提醒本人, 1=全队广播", CVAR_FLAGS, true, 0.0, true, 1.0);
    g_cvBWSound  = CreateConVar("l4d_bw_notify_sound",  "ui/beep07.wav", "黑白时播放的音效（留空不播）", CVAR_FLAGS);
    g_cvBWSound.GetString(g_bwSound, sizeof(g_bwSound));
    g_cvBWSound.AddChangeHook(CvarChanged_BWSound);

    // ---- 监听变更 & 初始化 ----
    hSurvivorsManagerEnable.AddChangeHook(ConVarChanged_Cvars);
    hMaxSurvivors.AddChangeHook(ConVarChanged_Cvars);
    hCvarAutoKickTank.AddChangeHook(ConVarChanged_Cvars);

    AutoExecConfig(true, "anne_server_helper"); // 统一写入 cfg/sourcemod/anne_server_helper.cfg

    InitMissionSurvivorSetCalls();

    ConVarChanged_Cvars(null, "", ""); // 初始化读取
}

public void OnAllPluginsLoaded()
{
    g_bWitchAndTankSystemAvailable = LibraryExists("witch_and_tankifier");
}

public void OnPluginEnd()
{
    if (g_bSavedSurvivorLimitUpper && g_cvSurvivorLimit != null)
    {
        SetConVarBounds(
            g_cvSurvivorLimit,
            ConVarBound_Upper,
            g_bOrigSurvivorLimitHasUpper,
            g_fOrigSurvivorLimitUpper
        );
        g_bSavedSurvivorLimitUpper = false;
    }
}

public void OnLibraryAdded(const char[] name)
{
    if (StrEqual(name, "witch_and_tankifier")) g_bWitchAndTankSystemAvailable = true;
}

public void OnLibraryRemoved(const char[] name)
{
    if (StrEqual(name, "witch_and_tankifier")) g_bWitchAndTankSystemAvailable = false;
}

public void OnMapStart()
{
    g_bFirstMapInScenario = L4D_IsFirstMapInScenario();

    if (g_bwSound[0] != '\0' && g_bwSound[0] != ' ')
        PrecacheSound(g_bwSound, true);
}

public void ConVarChanged_Cvars(ConVar convar, const char[] oldValue, const char[] newValue)
{
    iEnable             = hSurvivorsManagerEnable.IntValue;
    iMaxSurvivors       = hMaxSurvivors.IntValue;
    iAutoKickTankEnable = hCvarAutoKickTank.IntValue;

    if (!iEnable) return;

    int cur = GetSurvivorCount();
    if (cur < iMaxSurvivors)
    {
        int need = iMaxSurvivors - cur;
        for (int i = 0; i < need; i++)
            SpawnFakeClientNearRandomSurvivor();
    }
    else if (cur > iMaxSurvivors)
    {
        int over = cur - iMaxSurvivors;
        for (int i = 0; i < over; i++)
            if (!KickAnySurvivorBot()) break;
    }
}

// ====== 原有逻辑：对局与管理 ======
public Action L4D2_OnEndVersusModeRound(bool countSurvivors)
{
    if (!countSurvivors && L4D_HasAnySurvivorLeftSafeArea())
    {
        g_RoundWipeCount++;
        PublishRoundWipeCount();
        CPrintToChatAll("%t", "Server_PromptFirstGroupWipeoutContinue", g_RoundWipeCount);
    }
    return Plugin_Continue;
}

public void Event_PlayerSpawn(Event hEvent, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(hEvent.GetInt("userid"));

    if (IsValidClient(client) && IsAiTank(client) && iAutoKickTankEnable)
        KickMoreTank(true);

    if (IsValidClient(client) && GetClientTeam(client) == 2)
    {
        g_bwAnnounced[client] = false;
        QueueSpawnWarpToStart(client);
    }
}

void QueueSpawnWarpToStart(int client)
{
	if (!ShouldAllowSpawnWarpToStart(client))
		return;

	CreateTimer(0.1, Timer_WarpSpawnToStart, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_WarpSpawnToStart(Handle timer, any userid)
{
	int client = GetClientOfUserId(userid);
	if (!ShouldAllowSpawnWarpToStart(client))
		return Plugin_Stop;

	BypassAndExecuteCommandNoArgs(client, "warp_to_start_area");
	return Plugin_Stop;
}

bool ShouldAllowSpawnWarpToStart(int client)
{
	if (!g_cvWarpSpawnToStart.BoolValue || g_bFirstMapInScenario || !IsValidAliveClient(client) || GetClientTeam(client) != 2)
		return false;

	if (L4D_HasAnySurvivorLeftSafeArea())
		return false;

	return true;
}

public void OnPlayerIncappedOrDeath(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (!IsValidClient(client)) return;
    if (GetClientTeam(client) != 2)    return;

    if (IsTeamImmobilised())
        SlaySurvivors();
}

bool IsTeamImmobilised()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsSurvivor(i) && IsPlayerAlive(i))
        {
            if (!L4D_IsPlayerIncapacitated(i))
                return false;
        }
    }
    return true;
}

void SlaySurvivors()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsSurvivor(i) && IsPlayerAlive(i))
            ForcePlayerSuicide(i);
    }
}

// ====== 管理命令：生还者 Bot 增/删 & 对齐 ======
public Action ADMAddBot(int client, int args)
{
    if (client == 0 || !iEnable) return Plugin_Handled;

    AdminId id = GetUserAdmin(client);
    if (id == INVALID_ADMIN_ID || GetAdminImmunityLevel(id) < 90)
        return Plugin_Handled;

    if (IsAnySurvivorBotExists())
    {
        CPrintToChat(client, "%t", "Server_StillUntakenBotsTakeThem");
        return Plugin_Handled;
    }

    ConVar surLimit = FindConVar("survivor_limit");
    if (surLimit.IntValue < 8)
    {
        CPrintToChat(client, "%t", "Server_Not8PlayerSportHasn");
        return Plugin_Handled;
    }

    if (SpawnFakeClientNearRandomSurvivor())
    {
        CPrintToChat(client, "%t", "Server_SurvivorBotGenerated");
        SetConVarInt(surLimit, surLimit.IntValue + 1);
    }
    else
    {
        CPrintToChat(client, "%t", "Server_SurvivorBotCannotGeneratedMoment");
    }
    return Plugin_Handled;
}

public Action ADMDelBot(int client, int args)
{
    if (client == 0 || !iEnable) return Plugin_Handled;

    AdminId id = GetUserAdmin(client);
    if (id == INVALID_ADMIN_ID || GetAdminImmunityLevel(id) < 90)
        return Plugin_Handled;

    if (!KickAnySurvivorBot())
    {
        CPrintToChat(client, "%t", "Server_NoBotNotTaken");
    }
    else
    {
        ConVar surLimit = FindConVar("survivor_limit");
        SetConVarInt(surLimit, surLimit.IntValue - 1);
    }
    return Plugin_Handled;
}

public Action SetBot(int client, int args)
{
    if (!iEnable) return Plugin_Handled;

    int cur = GetSurvivorCount();
    if (cur < iMaxSurvivors)
    {
        int need = iMaxSurvivors - cur;
        for (int i = 0; i < need; i++)
            SpawnFakeClientNearRandomSurvivor();
    }
    else if (cur > iMaxSurvivors)
    {
        int over = cur - iMaxSurvivors;
        for (int i = 0; i < over; i++)
            if (!KickAnySurvivorBot()) break;
    }
    return Plugin_Handled;
}

public Action ZiSha(int client, int args)
{
    if (IsValidAliveClient(client) && GetClientTeam(client) == 2)
        ForcePlayerSuicide(client);
    return Plugin_Handled;
}

// ====== 生还工具 ======
void InitMissionSurvivorSetCalls()
{
    char gdPath[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, gdPath, sizeof(gdPath), "gamedata/l4d2_survivor_set_manager.txt");
    if (!FileExists(gdPath))
        return;

    GameData gd = new GameData("l4d2_survivor_set_manager");
    if (gd == null)
        return;

    StartPrepSDKCall(SDKCall_Static);
    if (PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CTerrorGameRules::GetMissionInfo"))
    {
        PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
        g_hSDK_GetMissionInfo = EndPrepSDKCall();
    }

    StartPrepSDKCall(SDKCall_Raw);
    if (PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "KeyValues::GetInt"))
    {
        PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
        PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
        PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
        g_hSDK_KeyValues_GetInt = EndPrepSDKCall();
    }

    delete gd;
}

int GetMapNativeSurvivorSet()
{
    if (g_hSDK_GetMissionInfo != null && g_hSDK_KeyValues_GetInt != null)
    {
        Address pMission = SDKCall(g_hSDK_GetMissionInfo);
        if (pMission == Address_Null)
            return 2;

        int set = SDKCall(g_hSDK_KeyValues_GetInt, pMission, "survivor_set", 2);
        return (set == 1) ? 1 : 2;
    }

    if (GetFeatureStatus(FeatureType_Native, "L4D2_GetSurvivorSetMod") == FeatureStatus_Available
        && L4D_HasMapStarted())
    {
        return (L4D2_GetSurvivorSetMod() == 1) ? 1 : 2;
    }

    return 2;
}

int GetPreferredSurvivorGeneration()
{
    int mapSet = GetMapNativeSurvivorSet();
    if (mapSet == 1)
    {
        ConVar cvPool = FindConVar("Identity_of_l4d2_in_l4d1_map");
        ConVar cvHome = FindConVar("l4d2_survivor_identity_manager_setleast_l4d1_home");
        if (cvPool != null && cvPool.BoolValue && cvHome != null && !cvHome.BoolValue)
            return 2;
        return 1;
    }
    return 2;
}

int GetSurvivorCharacterIndex(int client)
{
    char model[PLATFORM_MAX_PATH];
    GetClientModel(client, model, sizeof(model));

    for (int i = 0; i < SURVIVOR_CHAR_COUNT; i++)
    {
        if (StrEqual(model, g_sStandardSurvivorModels[i], false))
            return i;
    }

    for (int i = 0; i < sizeof(g_sLightL4D1SurvivorModels); i++)
    {
        if (StrEqual(model, g_sLightL4D1SurvivorModels[i], false))
            return i + 4;
    }

    if (!HasEntProp(client, Prop_Send, "m_survivorCharacter"))
        return -1;

    int rawChar = GetEntProp(client, Prop_Send, "m_survivorCharacter");
    int modSet = (GetFeatureStatus(FeatureType_Native, "L4D2_GetSurvivorSetMod") == FeatureStatus_Available
        && L4D_HasMapStarted())
        ? L4D2_GetSurvivorSetMod()
        : 2;
    if (modSet == 1)
    {
        switch (rawChar)
        {
            case 0: return 4; // Bill
            case 1: return 5; // Zoey
            case 2: return 7; // Louis
            case 3: return 6; // Francis
        }
    }

    return (0 <= rawChar && rawChar < SURVIVOR_CHAR_COUNT) ? rawChar : -1;
}

int GetCharacterKickOrderBias(int charIdx, int preferredGen)
{
    if (preferredGen == 1)
    {
        // L4D1 主角优先顺位：4(Bill), 5(Zoey), 6(Francis), 7(Louis), 0(Nick), 1(Rochelle), 2(Coach), 3(Ellis)
        return (charIdx >= 4) ? (charIdx - 4) : (charIdx + 4);
    }

    // L4D2 主角优先顺位：0(Nick) .. 7(Louis)
    return charIdx;
}

bool HasIdleHumanPlayer(int bot)
{
    if (!HasEntProp(bot, Prop_Send, "m_humanSpectatorUserID"))
        return false;

    int userid = GetEntProp(bot, Prop_Send, "m_humanSpectatorUserID");
    if (userid <= 0)
        return false;

    int owner = GetClientOfUserId(userid);
    return (IsValidClient(owner) && !IsFakeClient(owner) && !IsClientInKickQueue(owner));
}

bool IsUntakenSurvivorBot(int client)
{
    return (IsValidClient(client)
        && !IsClientInKickQueue(client)
        && GetClientTeam(client) == 2
        && IsFakeClient(client)
        && !HasIdleHumanPlayer(client));
}

int GetSurvivorCount()
{
    int count = 0;
    for (int i = 1; i <= MaxClients; i++)
        if (IsSurvivor(i) && !IsClientInKickQueue(i))
            count++;
    return count;
}

bool IsAnySurvivorBotExists()
{
    for (int i = 1; i <= MaxClients; i++)
        if (IsUntakenSurvivorBot(i))
            return true;
    return false;
}

int SelectSurplusSurvivorBotToKick()
{
    int charCounts[SURVIVOR_CHAR_COUNT];
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsSurvivor(i) || IsClientInKickQueue(i))
            continue;

        int idx = GetSurvivorCharacterIndex(i);
        if (0 <= idx && idx < SURVIVOR_CHAR_COUNT)
            charCounts[idx]++;
    }

    int preferredGen = GetPreferredSurvivorGeneration();
    int bestBot = 0;
    int bestScore = -1;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsUntakenSurvivorBot(i))
            continue;

        int idx = GetSurvivorCharacterIndex(i);
        int score = 0;
        if (idx < 0 || idx >= SURVIVOR_CHAR_COUNT)
        {
            score += 1000;
        }
        else
        {
            if (charCounts[idx] > 1)
                score += (charCounts[idx] - 1) * 100;

            bool isL4D1Char = (idx >= 4);
            bool isCrossGen = (preferredGen == 1) ? !isL4D1Char : isL4D1Char;
            if (isCrossGen)
                score += 40;

            score += GetCharacterKickOrderBias(idx, preferredGen);
        }

        if (!IsPlayerAlive(i))
            score += 10;

        if (score > bestScore)
        {
            bestScore = score;
            bestBot = i;
        }
    }

    return bestBot;
}

bool KickAnySurvivorBot()
{
    int bot = SelectSurplusSurvivorBotToKick();
    if (bot <= 0)
        return false;

    KickClient(bot, "AnneServer: remove surplus survivor bot.");
    return true;
}

bool SpawnFakeClientNearRandomSurvivor()
{
    int anchor = PickRandomSurvivor(true);
    if (anchor == 0) return false;

    int fakeclient = CreateSurvivorBot();
    if (fakeclient > 0 && IsClientInGame(fakeclient))
    {
        float pos[3];
        GetClientAbsOrigin(anchor, pos);
        TeleportEntity(fakeclient, pos, NULL_VECTOR, NULL_VECTOR);
        return true;
    }
    return false;
}

int PickRandomSurvivor(bool aliveOnly)
{
    int list[33];
    int n = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsValidClient(i) || IsClientInKickQueue(i) || GetClientTeam(i) != 2)
            continue;
        if (aliveOnly && !IsPlayerAlive(i))
            continue;
        list[n++] = i;
    }
    if (n == 0) return 0;
    return list[GetRandomInt(0, n - 1)];
}

// ====== 多Tank 踢出 ======
public Action KickMoreTankThanOne(int client, int args)
{
    if (client == 0) return Plugin_Continue;
    KickMoreTank(false);
    return Plugin_Handled;
}

void KickMoreTank(bool autoKick)
{
    int tanks[33];
    int tn = 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsValidClient(i)) continue;
        if (IsAiTank(i))
            tanks[tn++] = i;
    }

    if (tn <= 1)
    {
        if (!autoKick)
            CPrintToChatAll("%t", "Server_EverythingNormalStillWantSkip");
        return;
    }

    int keepIndex = GetRandomInt(0, tn - 1);
    int keep = tanks[keepIndex];

    for (int k = 0; k < tn; k++)
    {
        int c = tanks[k];
        if (c == keep) continue;
        KickClient(c, "过分了啊，一个克就够难了, %N 被踢出", c);
    }
    CPrintToChatAll("%t", "Server_ExcessGramsKicked");
}

bool IsAiTank(int client)
{
    return (GetInfectedClass(client) == view_as<int>(ZC_TANK) && IsFakeClient(client));
}

int GetInfectedClass(int client)
{
    if (IsValidInfected(client))
        return GetEntProp(client, Prop_Send, "m_zombieClass");
    return 0;
}

bool IsValidInfected(int client)
{
    return (IsValidClient(client) && GetClientTeam(client) == 3);
}

// ====== 最终章 Tank 限制 ======
public void RoundStart_Event(Event event, const char[] name, bool dontBroadcast)
{
    g_bAutoGiveHandledThisRound = false;
    CreateTimer(1.0, Timer_SetFinaleTankRule, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_SetFinaleTankRule(Handle timer)
{
    if (!g_bWitchAndTankSystemAvailable) return Plugin_Stop;
    if (!L4D_IsMissionFinalMap()) return Plugin_Stop;

    char mapname[64];
    GetCurrentMap(mapname, sizeof(mapname));

    if (!IsOfficialFinal(mapname))
    {
        ServerCommand("static_tank_map %s", mapname);
        ServerCommand("tank_map_only_first_event %s", mapname);
    }
    return Plugin_Stop;
}

bool IsOfficialFinal(const char[] mapname)
{
    for (int i = 0; i < sizeof(sFinalMapName); i++)
    {
        if (StrEqual(sFinalMapName[i], mapname, false))
            return true;
    }
    return false;
}

// ====== 通关/切图重置 ======
public Action ResetSurvivors(Event event, const char[] name, bool dontBroadcast)
{
    g_RoundWipeCount = 0;
    PublishRoundWipeCount();

    if (g_cvResetOnTransition.BoolValue)
    {
        RestoreHealth();
        ResetInventory();
    }
    else if (g_cvHeal50OnTransition.BoolValue)
    {
        ApplyHealFloorTo50();
    }

    for (int i = 1; i <= MaxClients; i++)
        g_bwAnnounced[i] = false;

    return Plugin_Continue;
}

void PublishRoundWipeCount()
{
    if (g_cvRoundWipeCount != null)
    {
        g_cvRoundWipeCount.SetInt(g_RoundWipeCount, false, false);
    }
}

// 首离安全区：补给（含 Bot 复活）
public void L4D_OnFirstSurvivorLeftSafeArea_Post(int client)
{
    if (g_bAutoGiveHandledThisRound)
        return;

    g_bAutoGiveHandledThisRound = true;
    SetBot(0, 0);
    if (!IsRealismORCoop())
        CreateTimer(0.5, Timer_AutoGive, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_AutoGive(Handle timer)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsSurvivor(i)) continue;

        if (!IsPlayerAlive(i))
        {
            if (!HasEntityBudgetForAutoGive(i, "respawn"))
                continue;

            L4D_RespawnPlayer(i);
        }

        GivePainPillsIfNeeded(i);
        if (g_cvHealOnLeaveSafeArea.BoolValue)
        {
            BypassAndExecuteCommand(i, "give", "health");
            SetEntPropFloat(i, Prop_Send, "m_healthBuffer", 0.0);
            SetEntProp(i,   Prop_Send, "m_currentReviveCount", 0);
            SetEntProp(i,   Prop_Send, "m_bIsOnThirdStrike", false);
        }

        if (IsFakeClient(i))
        {
            for (int s = 0; s < 2; s++)
                DeleteInventoryItem(i, s);

            GiveItemIfEntityBudgetAllows(i, "smg_silenced");
            GiveItemIfEntityBudgetAllows(i, "pistol");
        }
    }
    return Plugin_Stop;
}

// ====== 巫婆奖励回血 ======
public void WitchKilled_Event(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (!IsValidClient(client) || GetClientTeam(client) != 2) return;
    if (!IsPlayerAlive(client) || IsPlayerIncap(client))      return;

    int maxhp = GetEntProp(client, Prop_Data, "m_iMaxHealth");
    int target = GetSurvivorPermHealth(client) + 15;
    if (target > maxhp) target = maxhp;

    SetSurvivorPermHealth(client, target);
}

// ====== 背包/血量工具 ======
void ResetInventory()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsSurvivor(i)) continue;

        for (int s = 0; s <= 4; s++)
            DeleteInventoryItem(i, s);

        GiveItemIfEntityBudgetAllows(i, "pistol");
    }
}

void DeleteInventoryItem(int client, int slot)
{
    int item = GetPlayerWeaponSlot(client, slot);
    if (item <= MaxClients || !IsValidEntity(item))
        return;

    if (RemovePlayerItem(client, item) && IsValidEntity(item))
        AcceptEntityInput(item, "Kill");
}

void GivePainPillsIfNeeded(int client)
{
    int item = GetPlayerWeaponSlot(client, L4D_SLOT_PILLS);
    if (item > MaxClients && IsValidEntity(item))
        return;

    GiveItemIfEntityBudgetAllows(client, "pain_pills");
}

bool GiveItemIfEntityBudgetAllows(int client, const char[] item)
{
    if (!HasEntityBudgetForAutoGive(client, item))
        return false;

    BypassAndExecuteCommand(client, "give", item);
    return true;
}

bool HasEntityBudgetForAutoGive(int client, const char[] context)
{
    int entityCount = GetEntityCount();
    int maxEntities = GetMaxEntities();

    if (entityCount + AUTO_GIVE_ENTITY_RESERVE < maxEntities)
        return true;

    LogError("[AutoGive] skipped %s for %N: entity count is too high (%d/%d, reserve %d)",
        context, client, entityCount, maxEntities, AUTO_GIVE_ENTITY_RESERVE);
    return false;
}

void RestoreHealth()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsSurvivor(i)) continue;

        BypassAndExecuteCommand(i, "give", "health");
        SetEntPropFloat(i, Prop_Send, "m_healthBuffer", 0.0);
        SetEntProp(i,   Prop_Send, "m_currentReviveCount", 0);
        SetEntProp(i,   Prop_Send, "m_bIsOnThirdStrike", false);
    }
}

// 存活生还者最低 50 实血（>=50 实血不变），倒地次数全部重置
void ApplyHealFloorTo50()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsSurvivor(i) || !IsPlayerAlive(i)) continue;

        int hp = GetSurvivorPermHealth(i);
        if (hp < 50)
            SetSurvivorPermHealth(i, 50);

        SetEntProp(i, Prop_Send, "m_currentReviveCount", 0);
        SetEntProp(i, Prop_Send, "m_bIsOnThirdStrike", false);
        SetEntProp(i, Prop_Send, "m_isGoingToDie", false);
    }
}

void BypassAndExecuteCommand(int client, const char[] cmd, const char[] arg1)
{
    int flags = GetCommandFlags(cmd);
    SetCommandFlags(cmd, flags & ~FCVAR_CHEAT);
    FakeClientCommand(client, "%s %s", cmd, arg1);
    SetCommandFlags(cmd, flags);
}

void BypassAndExecuteCommandNoArgs(int client, const char[] cmd)
{
    int flags = GetCommandFlags(cmd);
    SetCommandFlags(cmd, flags & ~FCVAR_CHEAT);
    FakeClientCommand(client, "%s", cmd);
    SetCommandFlags(cmd, flags);
}

// ====== 生还/常用判断 ======
stock bool IsSurvivor(int client)
{
    return (IsValidClient(client) && GetClientTeam(client) == 2);
}

stock bool IsValidPlayer(int client, bool AllowBot = true, bool AllowDeath = true)
{
    if (!IsValidClient(client)) return false;
    if (!AllowBot && IsFakeClient(client)) return false;
    if (!AllowDeath && !IsPlayerAlive(client)) return false;
    return true;
}

stock bool IsPlayerIncap(int client)
{
    return view_as<bool>(GetEntProp(client, Prop_Send, "m_isIncapacitated"));
}

stock int  GetSurvivorPermHealth(int client)
{
    return GetEntProp(client, Prop_Send, "m_iHealth");
}

stock void SetSurvivorPermHealth(int client, int health)
{
    SetEntProp(client, Prop_Send, "m_iHealth", health);
}

// ====== 黑白提醒 ======
void AnnounceBW(int client)
{
    if (!IsValidClient(client) || GetClientTeam(client) != 2) return;

    bool teamBroadcast = g_cvBWTeam.BoolValue;

    if (teamBroadcast)
    {
        CPrintToChatAll("%t", "Server_PromptsAlreadyBlackWhiteGive", client);
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsValidClient(i) && GetClientTeam(i) == 2)
            {
                SetGlobalTransTarget(i);
                PrintHintText(i, "%t", "Server_PromptBlackWhiteHintOther", client);
            }
        }
    }
    else
    {
        CPrintToChat(client, "%t", "Server_PromptBlackWhiteTreatSoon");
        SetGlobalTransTarget(client);
        PrintHintText(client, "%t", "Server_PromptBlackWhiteHintSelf");
    }

    if (g_bwSound[0] != '\0' && g_bwSound[0] != ' ')
    {
        for (int i = 1; i <= MaxClients; i++)
            if (IsValidClient(i) && GetClientTeam(i) == 2)
                EmitSoundToClient(i, g_bwSound);
    }
}

public Action Timer_CheckBW(Handle timer, any userid)
{
    int client = GetClientOfUserId(userid);
    if (!IsValidClient(client) || GetClientTeam(client) != 2)
        return Plugin_Stop;

    if (g_cvBWEnable.BoolValue && IsThirdStrike(client) && !g_bwAnnounced[client])
    {
        AnnounceBW(client);
        g_bwAnnounced[client] = true;
    }
    return Plugin_Stop;
}

public void CvarChanged_BWSound(ConVar convar, const char[] oldValue, const char[] newValue)
{
    convar.GetString(g_bwSound, sizeof(g_bwSound));
    if (g_bwSound[0] != '\0' && g_bwSound[0] != ' ')
        PrecacheSound(g_bwSound, true);
}

public void Event_ReviveSuccess(Event event, const char[] name, bool dontBroadcast)
{
    int subject = GetClientOfUserId(event.GetInt("subject"));
    if (!IsValidClient(subject) || GetClientTeam(subject) != 2) return;

    CreateTimer(0.1, Timer_CheckBW, GetClientUserId(subject), TIMER_FLAG_NO_MAPCHANGE);
}

public void Event_HealSuccess(Event event, const char[] name, bool dontBroadcast)
{
    int subject = GetClientOfUserId(event.GetInt("subject"));
    if (IsValidClient(subject) && GetClientTeam(subject) == 2)
        g_bwAnnounced[subject] = false;
}

public void Event_DefibUsed(Event event, const char[] name, bool dontBroadcast)
{
    int subject = GetClientOfUserId(event.GetInt("subject"));
    if (IsValidClient(subject) && GetClientTeam(subject) == 2)
        g_bwAnnounced[subject] = false;
}

bool IsThirdStrike(int client)
{
    return view_as<bool>(GetEntProp(client, Prop_Send, "m_bIsOnThirdStrike"));
}

// ====== 声音屏蔽（烟花/演唱会）======
public Action OnNormalSound(int clients[64], int &numClients, char sample[PLATFORM_MAX_PATH],
                            int &entity, int &channel, float &volume, int &level, int &pitch, int &flags)
{
    return (StrContains(sample, "firewerks", true) > -1 && !IsRealismORCoop()) ? Plugin_Stop : Plugin_Continue;
}

public Action OnAmbientSound(char sample[PLATFORM_MAX_PATH], int &entity, float &volume,
                             int &level, int &pitch, float pos[3], int &flags, float &delay)
{
    return (StrContains(sample, "firewerks", true) > -1 && !IsRealismORCoop()) ? Plugin_Stop : Plugin_Continue;
}

stock bool IsRealismORCoop()
{
    static ConVar h;
    if (h == null)
        h = FindConVar("l4d_ready_cfg_name");
    if (h == null)
        return false;

    char plugin_name[120];
    h.GetString(plugin_name, sizeof(plugin_name));
    return (StrContains(plugin_name, "AnneCoop", false) != -1 || StrContains(plugin_name, "AnneRealism", false) != -1);
}
