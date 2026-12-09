#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#undef REQUIRE_EXTENSIONS
#include <sourcescramble>
#define REQUIRE_EXTENSIONS

#define TEAM_SURVIVOR           2
#define TEAM_INFECTED           3

#define ZC_SMOKER               1
#define ZC_BOOMER               2
#define ZC_HUNTER               3
#define ZC_SPITTER              4
#define ZC_JOCKEY               5
#define ZC_CHARGER              6

// Bit flags to enable individual features of the plugin
#define SKEET_POUNCING_AI       (0x01)
#define DEBUFF_CHARGING_AI      (0x02)
#define ALL_FEATURES            (SKEET_POUNCING_AI | DEBUFF_CHARGING_AI)

#define GAMEDATA_FILE           "l4d2_ai_damagefix"
#define PATCH_HUNTER_SKEET      "AIHunter::PounceInterrupt"
#define PATCH_CHARGER_DEBUFF    "AICharger::SkipChargeDamageReduction"

// Globals
bool bLateLoad = false;

// MemoryPatch state (0-CPU primary path on verified Linux server_srv.so)
MemoryPatch g_hPatchHunterSkeet = null;
MemoryPatch g_hPatchChargerDebuff = null;
bool g_bHunterPatchAvailable = false;
bool g_bChargerPatchAvailable = false;
bool g_bHunterPatchActive = false;
bool g_bChargerPatchActive = false;

// Fallback state (only registered when a MemoryPatch is unavailable)
bool g_bFallbackHooksRegistered = false;

// CVars & fallback tracking
int fEnabled                                                = ALL_FEATURES;         // Enables individual features of the plugin
int iPounceInterrupt                                        = 150;                  // Caches pounce interrupt cvar's value
int iHunterSkeetDamage[MAXPLAYERS+1]                        = { 0, ... };           // How much damage done in a single hunter leap so far
bool g_bHooked[MAXPLAYERS+1]                                = { false, ... };       // Tracks active SDKHook_OnTakeDamage per client

public Plugin myinfo =
{
    name = "Bot SI skeet/level damage fix",
    author = "Tabun, dcx2",
    description = "Makes AI SI take (and do) damage like human SI.",
    version = "2.0.0",
    url = "https://github.com/Tabbernaut/L4D2-Plugins/tree/master/ai_damagefix"
}

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    bLateLoad = late;
    return APLRes_Success;
}

public void OnPluginStart()
{
    ConVar hCvarEnabled = CreateConVar("sm_aidmgfix_enable", "3", "Bit flag: Enables plugin features (add together): 1=Skeet pouncing AI, 2=Debuff charging AI, 3=all, 0=off", FCVAR_NONE);
    hCvarEnabled.AddChangeHook(OnAIDamageFixEnableChanged);
    fEnabled = hCvarEnabled.IntValue;

    InitMemoryPatches();
    SyncMemoryPatches();

    if (!g_bHunterPatchAvailable || !g_bChargerPatchAvailable) {
        EnsureFallbackHooks();
        if (bLateLoad) {
            SyncAllClientHooks();
        }
    }
}

public void OnPluginEnd()
{
    if (g_hPatchHunterSkeet != null) {
        if (g_bHunterPatchActive) {
            g_hPatchHunterSkeet.Disable();
            g_bHunterPatchActive = false;
        }
        delete g_hPatchHunterSkeet;
    }

    if (g_hPatchChargerDebuff != null) {
        if (g_bChargerPatchActive) {
            g_hPatchChargerDebuff.Disable();
            g_bChargerPatchActive = false;
        }
        delete g_hPatchChargerDebuff;
    }

    g_bHunterPatchAvailable = false;
    g_bChargerPatchAvailable = false;

    for (int i = 1; i <= MaxClients; i++) {
        UnhookClientDamage(i);
    }
}

public void OnMapEnd()
{
    for (int i = 1; i <= MaxClients; i++) {
        g_bHooked[i] = false;
        iHunterSkeetDamage[i] = 0;
    }
}

public void OnLibraryRemoved(const char[] name)
{
    if (strcmp(name, "sourcescramble") != 0 || (g_hPatchHunterSkeet == null && g_hPatchChargerDebuff == null)) {
        return;
    }

    g_hPatchHunterSkeet = null;
    g_hPatchChargerDebuff = null;
    g_bHunterPatchAvailable = false;
    g_bChargerPatchAvailable = false;
    g_bHunterPatchActive = false;
    g_bChargerPatchActive = false;
    EnsureFallbackHooks();
    SyncAllClientHooks();
}

public void OnClientDisconnect(int client)
{
    UnhookClientDamage(client);
    iHunterSkeetDamage[client] = 0;
}

void InitMemoryPatches()
{
    g_bHunterPatchAvailable = false;
    g_bChargerPatchAvailable = false;
    g_bHunterPatchActive = false;
    g_bChargerPatchActive = false;

    if (GetFeatureStatus(FeatureType_Native, "MemoryPatch.CreateFromConf") != FeatureStatus_Available) {
        LogError("[l4d2_ai_damagefix] SourceScramble unavailable; falling back to on-demand SDKHook_OnTakeDamage.");
        return;
    }

    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "gamedata/%s.txt", GAMEDATA_FILE);
    if (!FileExists(path)) {
        LogError("[l4d2_ai_damagefix] Missing gamedata \"%s.txt\"; falling back to on-demand SDKHook_OnTakeDamage.", GAMEDATA_FILE);
        return;
    }

    GameData gd = new GameData(GAMEDATA_FILE);
    if (gd == null) {
        LogError("[l4d2_ai_damagefix] Failed to load gamedata \"%s\"; falling back to on-demand SDKHook_OnTakeDamage.", GAMEDATA_FILE);
        return;
    }

    if (gd.GetMemSig("CTerrorPlayer::OnTakeDamageInternal") != Address_Null) {
        g_hPatchHunterSkeet = MemoryPatch.CreateFromConf(gd, PATCH_HUNTER_SKEET);
    }
    if (g_hPatchHunterSkeet != null && g_hPatchHunterSkeet.Validate()) {
        g_bHunterPatchAvailable = true;
    } else {
        delete g_hPatchHunterSkeet;
    }

    if (gd.GetMemSig("Charger::OnTakeDamage") != Address_Null) {
        g_hPatchChargerDebuff = MemoryPatch.CreateFromConf(gd, PATCH_CHARGER_DEBUFF);
    }
    if (g_hPatchChargerDebuff != null && g_hPatchChargerDebuff.Validate()) {
        g_bChargerPatchAvailable = true;
    } else {
        delete g_hPatchChargerDebuff;
    }

    delete gd;

    if (!g_bHunterPatchAvailable || !g_bChargerPatchAvailable) {
        LogError("[l4d2_ai_damagefix] MemoryPatch verify incomplete (hunter=%d, charger=%d); enabling fallback SDKHook_OnTakeDamage for unpatched feature(s).", g_bHunterPatchAvailable, g_bChargerPatchAvailable);
    }
}

void SyncMemoryPatches()
{
    bool wantHunter = ((fEnabled & SKEET_POUNCING_AI) != 0);
    if (g_bHunterPatchAvailable && g_hPatchHunterSkeet != null) {
        if (wantHunter && !g_bHunterPatchActive) {
            if (g_hPatchHunterSkeet.Enable()) {
                g_bHunterPatchActive = true;
            } else {
                LogError("[l4d2_ai_damagefix] Failed to enable %s; falling back to SDKHook_OnTakeDamage.", PATCH_HUNTER_SKEET);
                delete g_hPatchHunterSkeet;
                g_bHunterPatchAvailable = false;
                EnsureFallbackHooks();
            }
        } else if (!wantHunter && g_bHunterPatchActive) {
            g_hPatchHunterSkeet.Disable();
            g_bHunterPatchActive = false;
        }
    }

    bool wantCharger = ((fEnabled & DEBUFF_CHARGING_AI) != 0);
    if (g_bChargerPatchAvailable && g_hPatchChargerDebuff != null) {
        if (wantCharger && !g_bChargerPatchActive) {
            if (g_hPatchChargerDebuff.Enable()) {
                g_bChargerPatchActive = true;
            } else {
                LogError("[l4d2_ai_damagefix] Failed to enable %s; falling back to SDKHook_OnTakeDamage.", PATCH_CHARGER_DEBUFF);
                delete g_hPatchChargerDebuff;
                g_bChargerPatchAvailable = false;
                EnsureFallbackHooks();
            }
        } else if (!wantCharger && g_bChargerPatchActive) {
            g_hPatchChargerDebuff.Disable();
            g_bChargerPatchActive = false;
        }
    }
}

void EnsureFallbackHooks()
{
    if (g_bFallbackHooksRegistered) {
        return;
    }

    ConVar hCvarPounceInterrupt = FindConVar("z_pounce_damage_interrupt");
    if (hCvarPounceInterrupt != null) {
        hCvarPounceInterrupt.AddChangeHook(OnPounceInterruptChanged);
        iPounceInterrupt = hCvarPounceInterrupt.IntValue;
    }

    HookEvent("ability_use", Event_AbilityUse, EventHookMode_Post);
    HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
    HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
    HookEvent("player_team", Event_PlayerTeam, EventHookMode_Post);
    HookEvent("bot_player_replace", Event_PlayerSwap, EventHookMode_Post);
    HookEvent("player_bot_replace", Event_PlayerSwap, EventHookMode_Post);

    g_bFallbackHooksRegistered = true;
}

void OnAIDamageFixEnableChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    fEnabled = StringToInt(newValue);
    SyncMemoryPatches();

    if (g_bFallbackHooksRegistered) {
        SyncAllClientHooks();
    }
}

void OnPounceInterruptChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    iPounceInterrupt = StringToInt(newValue);
}

void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    SyncClientHook(client);
}

void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client > 0 && client <= MaxClients) {
        UnhookClientDamage(client);
        iHunterSkeetDamage[client] = 0;
    }
}

void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || client > MaxClients) {
        return;
    }

    if (event.GetInt("team") != TEAM_INFECTED) {
        UnhookClientDamage(client);
        iHunterSkeetDamage[client] = 0;
    } else {
        SyncClientHook(client);
    }
}

void Event_PlayerSwap(Event event, const char[] name, bool dontBroadcast)
{
    SyncClientHook(GetClientOfUserId(event.GetInt("player")));
    SyncClientHook(GetClientOfUserId(event.GetInt("bot")));
}

void SyncAllClientHooks()
{
    for (int i = 1; i <= MaxClients; i++) {
        SyncClientHook(i);
    }
}

void SyncClientHook(int client)
{
    if (client <= 0 || client > MaxClients) {
        return;
    }

    if (IsTargetAiInfected(client)) {
        if (!g_bHooked[client]) {
            SDKHook(client, SDKHook_OnTakeDamage, OnTakeDamage);
            g_bHooked[client] = true;
        }
        iHunterSkeetDamage[client] = 0;
    } else {
        UnhookClientDamage(client);
        iHunterSkeetDamage[client] = 0;
    }
}

void UnhookClientDamage(int client)
{
    if (client <= 0 || client > MaxClients || !g_bHooked[client]) {
        return;
    }

    if (IsClientInGame(client)) {
        SDKUnhook(client, SDKHook_OnTakeDamage, OnTakeDamage);
    }
    g_bHooked[client] = false;
}

bool IsTargetAiInfected(int client)
{
    if (!IsClientAndInGame(client) || !IsPlayerAlive(client) || !IsFakeClient(client) || GetClientTeam(client) != TEAM_INFECTED) {
        return false;
    }

    int zombieClass = GetEntProp(client, Prop_Send, "m_zombieClass");
    if (zombieClass == ZC_HUNTER) {
        return (!g_bHunterPatchAvailable && (fEnabled & SKEET_POUNCING_AI) != 0);
    }
    if (zombieClass == ZC_CHARGER) {
        return (!g_bChargerPatchAvailable && (fEnabled & DEBUFF_CHARGING_AI) != 0);
    }
    return false;
}

Action OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
    // Fallback path only: runs when MemoryPatch for the corresponding class is unavailable
    if (fEnabled && IsClientAndInGame(victim) && IsClientAndInGame(attacker) && damage > 0.0 && GetClientTeam(victim) == TEAM_INFECTED && IsFakeClient(victim))
    {
        int zombieClass = GetEntProp(victim, Prop_Send, "m_zombieClass");

        // Is this AI hunter attempting to pounce?
        if (!g_bHunterPatchAvailable && zombieClass == ZC_HUNTER && (fEnabled & SKEET_POUNCING_AI) && GetEntProp(victim, Prop_Send, "m_isAttemptingToPounce"))
        {
            iHunterSkeetDamage[victim] += RoundToFloor(damage);

            // have we skeeted it?
            if (iHunterSkeetDamage[victim] >= iPounceInterrupt)
            {
                // Skeet the hunter
                iHunterSkeetDamage[victim] = 0;
                damage = float(GetClientHealth(victim));
                return Plugin_Changed;
            }
        }
        else if (!g_bChargerPatchAvailable && zombieClass == ZC_CHARGER && (fEnabled & DEBUFF_CHARGING_AI))
        {
            // Is this AI charger charging?
            int abilityEnt = GetEntPropEnt(victim, Prop_Send, "m_customAbility");
            if (IsValidEntity(abilityEnt) && GetEntProp(abilityEnt, Prop_Send, "m_isCharging") > 0)
            {
                // Game does Floor(Floor(damage) / 3 - 1) to charging AI chargers, so multiply Floor(damage)+1 by 3
                damage = (damage - FloatFraction(damage) + 1.0) * 3.0;
                return Plugin_Changed;
            }
        }
    }

    return Plugin_Continue;
}

// hunters pouncing / tracking (fallback only)
void Event_AbilityUse(Event event, const char[] name, bool dontBroadcast)
{
    if (g_bHunterPatchAvailable) {
        return;
    }

    int client = GetClientOfUserId(event.GetInt("userid"));
    char abilityName[64];

    if (!IsClientAndInGame(client) || GetClientTeam(client) != TEAM_INFECTED) { return; }

    event.GetString("ability", abilityName, sizeof(abilityName));

    if (strcmp(abilityName, "ability_lunge", false) == 0)
    {
        iHunterSkeetDamage[client] = 0;
    }
}

bool IsClientAndInGame(int index)
{
    return (index > 0 && index <= MaxClients && IsClientInGame(index));
}
