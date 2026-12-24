#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>

// Threshold/batch diagnostics inspired by Ahri's 4.3.0 SMX (static analysis).
// Deliberately no general prop/effect/projectile removal or forced map cleanup.
#define PLUGIN_VERSION "1.2.0"
#define MAX_EDICTS 2048
#define MAX_BATCH 128

enum CleanupKind
{
    Cleanup_None,
    Cleanup_ItemBeam,
    Cleanup_DroppedWeapon,
    Cleanup_DeadCommon
};

public Plugin myinfo =
{
    name = "Anne Entity Cleaner",
    author = "Anne",
    description = "Pressure cleanup of tracked leftovers with entity diagnostics.",
    version = PLUGIN_VERSION,
    url = ""
};

ConVar g_Enable, g_Threshold, g_Target, g_Batch, g_Age, g_DropAge, g_Distance;
int g_Refs[MAX_EDICTS];
CleanupKind g_Kinds[MAX_EDICTS];
float g_Since[MAX_EDICTS];

// Compact tracked entity list for O(tracked) scans instead of O(MAX_EDICTS).
int g_TrackedList[MAX_EDICTS];
int g_TrackedPos[MAX_EDICTS];
int g_TrackedCount;

int g_QueuedRefs[MAX_BATCH], g_QueuedCount, g_BeforeUsed;
float g_NextReport, g_NextCleanup;
bool g_LateLoad, g_MapRunning, g_Baseline, g_Cleaning;
bool g_bWeaponHooked[MAXPLAYERS + 1];
char g_LogPath[PLATFORM_MAX_PATH];

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax)
{
    if (GetEngineVersion() != Engine_Left4Dead2)
    {
        strcopy(error, errMax, "Anne Entity Cleaner requires L4D2.");
        return APLRes_SilentFailure;
    }
    g_LateLoad = late;
    return APLRes_Success;
}

public void OnPluginStart()
{
    if (GetMaxEntities() > MAX_EDICTS)
        SetFailState("Unsupported edict capacity: %d", GetMaxEntities());

    g_Enable = CreateConVar("anne_entity_cleaner_enable", "1", "Enable pressure cleanup (statistics remain available).", FCVAR_NONE, true, 0.0, true, 1.0);
    g_Threshold = CreateConVar("anne_entity_cleaner_threshold", "1800", "Start cleanup at this edict pressure.", FCVAR_NONE, true, 128.0, true, 2047.0);
    g_Target = CreateConVar("anne_entity_cleaner_target", "1700", "Desired pressure after cleanup; never bypasses safety checks.", FCVAR_NONE, true, 64.0, true, 2046.0);
    g_Batch = CreateConVar("anne_entity_cleaner_batch", "32", "Maximum deletion requests per two-second pass.", FCVAR_NONE, true, 1.0, true, 128.0);
    g_Age = CreateConVar("anne_entity_cleaner_min_age", "30", "Minimum observed age of Anne item beams and confirmed common corpses.", FCVAR_NONE, true, 10.0);
    g_DropAge = CreateConVar("anne_entity_cleaner_drop_age", "120", "Minimum age after a witnessed survivor weapon drop.", FCVAR_NONE, true, 30.0);
    g_Distance = CreateConVar("anne_entity_cleaner_distance", "1500", "Protect entities within this distance of survivors or human infected.", FCVAR_NONE, true, 500.0);
    AutoExecConfig(true, "anne_entity_cleaner");

    BuildPath(Path_SM, g_LogPath, sizeof(g_LogPath), "logs/anne_entity_cleaner.log");
    RegAdminCmd("sm_anne_entities", Command_Stats, ADMFLAG_ROOT, "Print edict counts, safe candidates and largest classes to console.");
    RegAdminCmd("sm_anne_entityclean", Command_Clean, ADMFLAG_ROOT, "Run one bounded pass with the same safety checks; console output only.");
    HookEvent("player_death", Event_Death, EventHookMode_Post);
    HookEvent("weapon_drop", Event_Drop);
    HookEvent("player_team", Event_PlayerTeam);
    HookEvent("round_end", Event_RoundEnd);

    ResetTracking();
    for (int client = 1; client <= MaxClients; client++)
        g_bWeaponHooked[client] = false;

    // Persistent timer: OnMapEnd blocks it, and OnMapStart resets all references.
    CreateTimer(2.0, Timer_Check, _, TIMER_REPEAT);
}

public void OnPluginEnd()
{
    for (int client = 1; client <= MaxClients; client++)
        UnhookClientWeapon(client);
}

public void OnMapStart()
{
    ResetTracking();
    g_MapRunning = true;
    g_Baseline = true;
    g_NextReport = 0.0;

    if (g_LateLoad)
    {
        ScanExistingItemBeams();
        g_LateLoad = false;
    }

    for (int client = 1; client <= MaxClients; client++)
        if (IsClientInGame(client))
            SyncClientWeaponHooks(client, GetClientTeam(client));
}

public void OnMapEnd()
{
    g_MapRunning = false;
    ResetTracking();
    for (int client = 1; client <= MaxClients; client++)
        g_bWeaponHooked[client] = false;
}

void ResetTracking()
{
    for (int entity = 0; entity < MAX_EDICTS; entity++)
    {
        g_Refs[entity] = INVALID_ENT_REFERENCE;
        g_Kinds[entity] = Cleanup_None;
        g_Since[entity] = 0.0;
        g_TrackedPos[entity] = -1;
    }
    g_TrackedCount = 0;
    g_QueuedCount = 0;
    g_NextCleanup = 0.0;
    g_Cleaning = false;
}

void TrackEntity(int entity, CleanupKind kind)
{
    if (entity <= MaxClients || entity >= MAX_EDICTS)
        return;

    g_Refs[entity] = EntIndexToEntRef(entity);
    g_Kinds[entity] = kind;
    g_Since[entity] = GetGameTime();

    if (g_TrackedPos[entity] == -1)
    {
        g_TrackedPos[entity] = g_TrackedCount;
        g_TrackedList[g_TrackedCount++] = entity;
    }
}

void ForgetEntity(int entity)
{
    if (entity <= MaxClients || entity >= MAX_EDICTS)
        return;

    int pos = g_TrackedPos[entity];
    if (pos != -1)
    {
        int lastEntity = g_TrackedList[--g_TrackedCount];
        if (pos < g_TrackedCount)
        {
            g_TrackedList[pos] = lastEntity;
            g_TrackedPos[lastEntity] = pos;
        }
        g_TrackedPos[entity] = -1;
    }

    g_Refs[entity] = INVALID_ENT_REFERENCE;
    g_Kinds[entity] = Cleanup_None;
    g_Since[entity] = 0.0;
}

public void OnEntityCreated(int entity, const char[] classname)
{
    if (entity <= MaxClients || entity >= MAX_EDICTS)
        return;

    if (g_TrackedPos[entity] != -1 || g_Kinds[entity] != Cleanup_None)
        ForgetEntity(entity);

    if (classname[0] == 'b' && StrEqual(classname, "beam_spotlight"))
        SDKHook(entity, SDKHook_SpawnPost, BeamSpotlightSpawnPost);
}

public void OnEntityDestroyed(int entity)
{
    if (entity > MaxClients && entity < MAX_EDICTS && g_TrackedPos[entity] != -1)
        ForgetEntity(entity);
}

void BeamSpotlightSpawnPost(int entity)
{
    SDKUnhook(entity, SDKHook_SpawnPost, BeamSpotlightSpawnPost);

    if (!g_MapRunning || !IsNetworkEntity(entity))
        return;

    if (g_Kinds[entity] == Cleanup_None && HasEntProp(entity, Prop_Data, "m_iName"))
    {
        char name[128];
        GetEntPropString(entity, Prop_Data, "m_iName", name, sizeof(name));
        // Its owning plugin clears its own references in OnEntityDestroyed.
        if (StrEqual(name, "l4d_random_beam_item"))
            TrackEntity(entity, Cleanup_ItemBeam);
    }
}

void ScanExistingItemBeams()
{
    char classname[64], name[128];
    int maxEnts = GetMaxEntities();
    if (maxEnts > MAX_EDICTS)
        maxEnts = MAX_EDICTS;

    for (int entity = MaxClients + 1; entity < maxEnts; entity++)
    {
        if (!IsNetworkEntity(entity) || g_Kinds[entity] != Cleanup_None)
            continue;
        GetEntityClassname(entity, classname, sizeof(classname));
        if (classname[0] == 'b' && StrEqual(classname, "beam_spotlight")
            && HasEntProp(entity, Prop_Data, "m_iName"))
        {
            GetEntPropString(entity, Prop_Data, "m_iName", name, sizeof(name));
            if (StrEqual(name, "l4d_random_beam_item"))
                TrackEntity(entity, Cleanup_ItemBeam);
        }
    }
}

public void OnClientPutInServer(int client)
{
    g_bWeaponHooked[client] = false;
    SyncClientWeaponHooks(client, GetClientTeam(client));
}

public void OnClientDisconnect(int client)
{
    UnhookClientWeapon(client);
}

void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return;

    SyncClientWeaponHooks(client, event.GetInt("team"));
}

void SyncClientWeaponHooks(int client, int team)
{
    if (client <= 0 || client > MaxClients)
        return;

    if (team == 2 && IsClientInGame(client))
    {
        if (!g_bWeaponHooked[client])
        {
            SDKHook(client, SDKHook_WeaponDropPost, WeaponDropPost);
            SDKHook(client, SDKHook_WeaponEquipPost, WeaponEquipPost);
            g_bWeaponHooked[client] = true;
        }
    }
    else
    {
        UnhookClientWeapon(client);
    }
}

void UnhookClientWeapon(int client)
{
    if (client <= 0 || client > MaxClients || !g_bWeaponHooked[client])
        return;

    if (IsClientInGame(client))
    {
        SDKUnhook(client, SDKHook_WeaponDropPost, WeaponDropPost);
        SDKUnhook(client, SDKHook_WeaponEquipPost, WeaponEquipPost);
    }
    g_bWeaponHooked[client] = false;
}

void WeaponDropPost(int client, int weapon)
{
    if (!g_MapRunning || GetClientTeam(client) != 2 || !IsNetworkEntity(weapon))
        return;
    char classname[64];
    GetEntityClassname(weapon, classname, sizeof(classname));
    if (IsOrdinaryWeapon(classname))
        TrackEntity(weapon, Cleanup_DroppedWeapon);
}

void WeaponEquipPost(int client, int weapon)
{
    if (weapon > MaxClients && weapon < MAX_EDICTS && g_TrackedPos[weapon] != -1)
        ForgetEntity(weapon);
}

void Event_Drop(Event event, const char[] name, bool dontBroadcast)
{
    // Also observe plugin-driven drops that bypass SDKHooks' drop forward.
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client > 0 && IsClientInGame(client))
        WeaponDropPost(client, event.GetInt("propid"));
}

void Event_Death(Event event, const char[] name, bool dontBroadcast)
{
    if (!g_MapRunning || event.GetInt("userid") > 0)
        return;
    int entity = event.GetInt("entityid");
    if (!IsNetworkEntity(entity))
        return;
    char classname[64];
    GetEntityClassname(entity, classname, sizeof(classname));
    if (StrEqual(classname, "infected"))
        TrackEntity(entity, Cleanup_DeadCommon);
}

bool IsNetworkEntity(int entity)
{
    return entity > MaxClients && entity < MAX_EDICTS && entity < GetMaxEntities()
        && IsValidEdict(entity) && IsValidEntity(entity);
}

bool IsOrdinaryWeapon(const char[] classname)
{
    // Exact classes: no *_spawn, carryables, melee/chainsaw, custom weapons or projectiles.
    static const char weapons[][] =
    {
        "weapon_pistol", "weapon_pistol_magnum", "weapon_smg", "weapon_smg_silenced", "weapon_smg_mp5",
        "weapon_pumpshotgun", "weapon_shotgun_chrome", "weapon_autoshotgun", "weapon_shotgun_spas",
        "weapon_rifle", "weapon_rifle_ak47", "weapon_rifle_desert", "weapon_rifle_sg552", "weapon_rifle_m60",
        "weapon_hunting_rifle", "weapon_sniper_military", "weapon_sniper_awp", "weapon_sniper_scout",
        "weapon_grenade_launcher", "weapon_pain_pills", "weapon_adrenaline", "weapon_first_aid_kit",
        "weapon_defibrillator", "weapon_molotov", "weapon_pipe_bomb", "weapon_vomitjar"
    };
    for (int i = 0; i < sizeof(weapons); i++)
        if (StrEqual(classname, weapons[i]))
            return true;
    return false;
}

void PruneTrackedCandidates()
{
    for (int i = g_TrackedCount - 1; i >= 0; i--)
    {
        int entity = g_TrackedList[i];
        if (!IsNetworkEntity(entity) || EntRefToEntIndex(g_Refs[entity]) != entity)
        {
            ForgetEntity(entity);
            continue;
        }

        if (g_Kinds[entity] == Cleanup_DroppedWeapon
            && ((HasEntProp(entity, Prop_Data, "m_hOwnerEntity")
                && GetEntPropEnt(entity, Prop_Data, "m_hOwnerEntity") != -1)
                || (HasEntProp(entity, Prop_Send, "m_hOwner")
                && GetEntPropEnt(entity, Prop_Send, "m_hOwner") != -1)))
        {
            ForgetEntity(entity);
        }
    }
}

bool HasProtectedIdentity(int entity, CleanupKind kind)
{
    // Fail closed if the identity fields cannot be inspected.
    if (!HasEntProp(entity, Prop_Data, "m_iHammerID") || !HasEntProp(entity, Prop_Data, "m_iName"))
        return true;
    if (GetEntProp(entity, Prop_Data, "m_iHammerID") > 0)
        return true;
    char name[128];
    GetEntPropString(entity, Prop_Data, "m_iName", name, sizeof(name));
    if (kind == Cleanup_ItemBeam)
    {
        if (!StrEqual(name, "l4d_random_beam_item"))
            return true;
    }
    else if (name[0] != '\0')
        return true;
    if (HasEntProp(entity, Prop_Data, "m_iGlobalname"))
    {
        GetEntPropString(entity, Prop_Data, "m_iGlobalname", name, sizeof(name));
        if (name[0] != '\0')
            return true;
    }
    return false;
}

bool IsAttachedOrOwned(int entity)
{
    if (!HasEntProp(entity, Prop_Data, "m_hOwnerEntity")
        || GetEntPropEnt(entity, Prop_Data, "m_hOwnerEntity") != -1)
        return true;
    if (HasEntProp(entity, Prop_Send, "m_hOwner")
        && GetEntPropEnt(entity, Prop_Send, "m_hOwner") != -1)
        return true;
    // m_pParent is used by Anne's item hint; other aliases cover engine datamaps.
    static const char parents[][] = {"m_pParent", "m_hMoveParent", "m_hParent"};
    bool inspectedParent = false;
    for (int i = 0; i < sizeof(parents); i++)
    {
        if (HasEntProp(entity, Prop_Data, parents[i]))
        {
            inspectedParent = true;
            if (GetEntPropEnt(entity, Prop_Data, parents[i]) != -1)
                return true;
        }
    }
    if (!inspectedParent)
        return true;
    static const char children[][] = {"m_pChild", "m_hMoveChild"};
    for (int i = 0; i < sizeof(children); i++)
        if (HasEntProp(entity, Prop_Data, children[i])
            && GetEntPropEnt(entity, Prop_Data, children[i]) != -1)
            return true;
    return false;
}

int CollectProtectedPlayerPositions(float positions[MAXPLAYERS + 1][3])
{
    int count = 0;
    for (int client = 1; client <= MaxClients; client++)
    {
        if (!IsClientInGame(client))
            continue;
        int team = GetClientTeam(client);
        if (team != 2 && (team != 3 || IsFakeClient(client)))
            continue;
        // Include dead/incapacitated survivors; their equipment may still be recovered.
        GetClientAbsOrigin(client, positions[count]);
        count++;
    }
    return count;
}

bool IsFarFromPlayerPositions(int entity, const float positions[MAXPLAYERS + 1][3], int playerCount, float distSq)
{
    if (playerCount <= 0 || !HasEntProp(entity, Prop_Data, "m_vecAbsOrigin"))
        return false;
    float origin[3];
    GetEntPropVector(entity, Prop_Data, "m_vecAbsOrigin", origin);
    for (int i = 0; i < playerCount; i++)
        if (GetVectorDistance(origin, positions[i], true) <= distSq)
            return false;
    return true;
}

bool IsEligible(int entity, float now, const float playerPos[MAXPLAYERS + 1][3], int playerCount, float distSq)
{
    if (!IsNetworkEntity(entity) || EntRefToEntIndex(g_Refs[entity]) != entity)
        return false;
    CleanupKind kind = g_Kinds[entity];
    if (kind == Cleanup_None)
        return false;
    float minAge = kind == Cleanup_DroppedWeapon ? g_DropAge.FloatValue : g_Age.FloatValue;
    if (now - g_Since[entity] < minAge || HasProtectedIdentity(entity, kind) || IsAttachedOrOwned(entity))
        return false;
    char classname[64];
    GetEntityClassname(entity, classname, sizeof(classname));
    if (kind == Cleanup_ItemBeam && !StrEqual(classname, "beam_spotlight"))
        return false;
    if (kind == Cleanup_DroppedWeapon && !IsOrdinaryWeapon(classname))
        return false;
    if (kind == Cleanup_DeadCommon)
    {
        if (!StrEqual(classname, "infected") || !HasEntProp(entity, Prop_Data, "m_lifeState")
            || !HasEntProp(entity, Prop_Data, "m_iHealth")
            || GetEntProp(entity, Prop_Data, "m_lifeState") < 2
            || GetEntProp(entity, Prop_Data, "m_iHealth") > 0)
            return false;
    }
    return IsFarFromPlayerPositions(entity, playerPos, playerCount, distSq);
}

bool IsRoundEndFlushable(int entity)
{
    if (!IsNetworkEntity(entity) || EntRefToEntIndex(g_Refs[entity]) != entity)
        return false;
    CleanupKind kind = g_Kinds[entity];
    if (kind == Cleanup_None || HasProtectedIdentity(entity, kind) || IsAttachedOrOwned(entity))
        return false;
    char classname[64];
    GetEntityClassname(entity, classname, sizeof(classname));
    if (kind == Cleanup_ItemBeam)
        return StrEqual(classname, "beam_spotlight");
    if (kind == Cleanup_DroppedWeapon)
        return IsOrdinaryWeapon(classname);
    if (kind == Cleanup_DeadCommon)
    {
        return StrEqual(classname, "infected") && HasEntProp(entity, Prop_Data, "m_lifeState")
            && HasEntProp(entity, Prop_Data, "m_iHealth")
            && GetEntProp(entity, Prop_Data, "m_lifeState") >= 2
            && GetEntProp(entity, Prop_Data, "m_iHealth") <= 0;
    }
    return false;
}

int FlushTrackedForRoundEnd()
{
    if (!g_MapRunning || !g_Enable.BoolValue || g_TrackedCount <= 0)
        return 0;

    int refs[MAX_EDICTS], count = 0;
    for (int pass = 0; pass < 3; pass++)
    {
        CleanupKind kind = pass == 0 ? Cleanup_ItemBeam : (pass == 1 ? Cleanup_DeadCommon : Cleanup_DroppedWeapon);
        for (int i = 0; i < g_TrackedCount; i++)
        {
            int entity = g_TrackedList[i];
            if (g_Kinds[entity] == kind && IsRoundEndFlushable(entity))
                refs[count++] = g_Refs[entity];
        }
    }

    if (count == 0)
        return 0;

    float now = GetGameTime();
    char timestamp[32];
    FormatTime(timestamp, sizeof(timestamp), "%m/%d/%Y - %H:%M:%S");
    File logFile = OpenFile(g_LogPath, "a");
    int flushed = 0;

    for (int i = 0; i < count; i++)
    {
        int entity = EntRefToEntIndex(refs[i]);
        if (!IsNetworkEntity(entity) || !IsRoundEndFlushable(entity))
            continue;
        char classname[64];
        GetEntityClassname(entity, classname, sizeof(classname));
        if (logFile != null)
        {
            WriteFileLine(logFile, "L %s: round_end flush ref=%d class=%s kind=%d age=%.1f",
                timestamp, refs[i], classname, g_Kinds[entity], now - g_Since[entity]);
        }
        ForgetEntity(entity);
        RemoveEntity(entity);
        flushed++;
    }

    delete logFile;
    g_QueuedCount = 0;
    g_Cleaning = false;
    return flushed;
}

void Event_RoundEnd(Event event, const char[] name, bool dontBroadcast)
{
    FlushTrackedForRoundEnd();
}

int CountUsedEdicts()
{
    int count = 0;
    int maxEnts = GetMaxEntities();
    for (int entity = 0; entity < maxEnts; entity++)
        if (IsValidEdict(entity))
            count++;
    return count;
}

int CleanupBatch(int budget)
{
    int refs[MAX_BATCH], count = 0;
    float now = GetGameTime();
    if (budget <= 0 || g_QueuedCount > 0 || now < g_NextCleanup || g_TrackedCount == 0)
        return 0;
    if (budget > MAX_BATCH)
        budget = MAX_BATCH;

    float playerPos[MAXPLAYERS + 1][3];
    int playerCount = CollectProtectedPlayerPositions(playerPos);
    if (playerCount <= 0)
        return 0;
    float dist = g_Distance.FloatValue;
    float distSq = dist * dist;

    // Reclaim decorative beams before equipment; never expand the allowlist under pressure.
    for (int pass = 0; pass < 3 && count < budget; pass++)
    {
        CleanupKind kind = pass == 0 ? Cleanup_ItemBeam : (pass == 1 ? Cleanup_DeadCommon : Cleanup_DroppedWeapon);
        for (int i = 0; i < g_TrackedCount && count < budget; i++)
        {
            int entity = g_TrackedList[i];
            if (g_Kinds[entity] == kind && IsEligible(entity, now, playerPos, playerCount, distSq))
                refs[count++] = g_Refs[entity];
        }
    }

    if (count == 0)
        return 0;

    char timestamp[32];
    FormatTime(timestamp, sizeof(timestamp), "%m/%d/%Y - %H:%M:%S");
    File logFile = OpenFile(g_LogPath, "a");

    for (int i = 0; i < count; i++)
    {
        int entity = EntRefToEntIndex(refs[i]);
        // Other plugins' destruction callbacks may have invalidated a later candidate.
        if (!IsNetworkEntity(entity) || !IsEligible(entity, now, playerPos, playerCount, distSq))
            continue;
        char classname[64];
        GetEntityClassname(entity, classname, sizeof(classname));
        if (logFile != null)
        {
            WriteFileLine(logFile, "L %s: queue ref=%d class=%s kind=%d age=%.1f",
                timestamp, refs[i], classname, g_Kinds[entity], now - g_Since[entity]);
        }
        g_QueuedRefs[g_QueuedCount++] = refs[i];
        ForgetEntity(entity);
        RemoveEntity(entity);
    }

    delete logFile;

    if (g_QueuedCount > 0)
        g_NextCleanup = now + 2.0;
    return g_QueuedCount;
}

void VerifyPreviousBatch(int used)
{
    if (g_QueuedCount == 0)
        return;
    int gone = 0;
    for (int i = 0; i < g_QueuedCount; i++)
        if (EntRefToEntIndex(g_QueuedRefs[i]) == INVALID_ENT_REFERENCE)
            gone++;
    LogToFileEx(g_LogPath, "verify requested=%d refs_gone=%d used_before=%d used_now=%d engine_now=%d (counts may include new entities)",
        g_QueuedCount, gone, g_BeforeUsed, used, GetEntityCount());
    g_QueuedCount = 0;
}

Action Timer_Check(Handle timer)
{
    if (!g_MapRunning)
        return Plugin_Continue;

    int threshold = g_Threshold.IntValue;

    // Idle fast-path: when no baseline report, no pending batch, not actively cleaning,
    // and engine entity count (always >= occupied edicts) is below threshold, skip full edict count.
    if (!g_Baseline && g_QueuedCount == 0 && !g_Cleaning && GetEntityCount() < threshold)
        return Plugin_Continue;

    PruneTrackedCandidates();
    int used = CountUsedEdicts();
    VerifyPreviousBatch(used);

    // Count occupied edict slots explicitly. Keep the engine-reported value in
    // diagnostics only; it must not cause deletion if it acts as a high-water mark.
    int pressure = used;
    float now = GetGameTime();
    int target = g_Target.IntValue;
    if (target >= threshold)
        target = threshold - 1;
    if (!g_Enable.BoolValue || pressure <= target)
        g_Cleaning = false;
    else if (pressure >= threshold)
        g_Cleaning = true;

    if (g_Baseline || ((g_Cleaning || pressure >= threshold) && now >= g_NextReport))
    {
        WriteSnapshot(-1);
        g_Baseline = false;
        g_NextReport = now + 60.0;
    }

    if (g_Cleaning)
    {
        int budget = pressure - target;
        if (budget > g_Batch.IntValue)
            budget = g_Batch.IntValue;
        g_BeforeUsed = used;
        CleanupBatch(budget);
    }
    return Plugin_Continue;
}

public Action Command_Stats(int client, int args)
{
    if (g_MapRunning)
    {
        PruneTrackedCandidates();
        WriteSnapshot(client);
    }
    return Plugin_Handled;
}

public Action Command_Clean(int client, int args)
{
    if (!g_MapRunning || !g_Enable.BoolValue)
    {
        ConsoleLine(client, "[AnneCleaner] Disabled or no active map.");
        return Plugin_Handled;
    }
    // Do not let repeated console calls exceed the two-second deletion budget.
    if (g_QueuedCount > 0 || GetGameTime() < g_NextCleanup)
    {
        ConsoleLine(client, "[AnneCleaner] Waiting for batch verification and the two-second cleanup window.");
        return Plugin_Handled;
    }
    PruneTrackedCandidates();
    g_BeforeUsed = CountUsedEdicts();
    int queued = CleanupBatch(g_Batch.IntValue);
    ConsoleLine(client, "[AnneCleaner] Queued %d safe candidates; release is checked on the next scan.", queued);
    WriteSnapshot(client);
    return Plugin_Handled;
}

void WriteSnapshot(int client)
{
    StringMap counts = new StringMap();
    char classname[64], map[128];
    int eligible = 0, tracked = 0;
    float now = GetGameTime();
    float playerPos[MAXPLAYERS + 1][3];
    int playerCount = CollectProtectedPlayerPositions(playerPos);
    float dist = g_Distance.FloatValue;
    float distSq = dist * dist;

    int maxEnts = GetMaxEntities();
    for (int entity = MaxClients + 1; entity < maxEnts; entity++)
    {
        if (!IsNetworkEntity(entity))
            continue;
        GetEntityClassname(entity, classname, sizeof(classname));
        int count = 0;
        counts.GetValue(classname, count);
        counts.SetValue(classname, count + 1);
        if (g_Kinds[entity] != Cleanup_None)
        {
            tracked++;
            if (IsEligible(entity, now, playerPos, playerCount, distSq))
                eligible++;
        }
    }

    GetCurrentMap(map, sizeof(map));
    int used = CountUsedEdicts();
    char line[256];
    char timestamp[32];
    FormatTime(timestamp, sizeof(timestamp), "%m/%d/%Y - %H:%M:%S");
    File logFile = OpenFile(g_LogPath, "a");

    FormatEx(line, sizeof(line), "[AnneCleaner] map=%s used=%d/%d engine=%d tracked=%d eligible=%d enabled=%d",
        map, used, maxEnts, GetEntityCount(), tracked, eligible, g_Enable.BoolValue);
    SnapshotLine(client, logFile, timestamp, line);

    StringMapSnapshot snapshot = counts.Snapshot();
    for (int rank = 0; rank < 20; rank++)
    {
        int largest = 0;
        char largestClass[64];
        for (int i = 0; i < snapshot.Length; i++)
        {
            snapshot.GetKey(i, classname, sizeof(classname));
            int count;
            counts.GetValue(classname, count);
            if (count > largest)
            {
                largest = count;
                strcopy(largestClass, sizeof(largestClass), classname);
            }
        }
        if (largest == 0)
            break;
        FormatEx(line, sizeof(line), "  class=%s edicts=%d", largestClass, largest);
        SnapshotLine(client, logFile, timestamp, line);
        counts.SetValue(largestClass, 0);
    }
    delete logFile;
    delete snapshot;
    delete counts;
}

void SnapshotLine(int client, File logFile, const char[] timestamp, const char[] line)
{
    if (logFile != null)
        WriteFileLine(logFile, "L %s: %s", timestamp, line);
    if (client >= 0)
        ConsoleLine(client, "%s", line);
}

// Administrator diagnostics stay in the console, never player chat.
void ConsoleLine(int client, const char[] format, any ...)
{
    char buffer[512];
    VFormat(buffer, sizeof(buffer), format, 3);
    if (client > 0 && IsClientInGame(client))
        PrintToConsole(client, "%s", buffer);
    else
        PrintToServer("%s", buffer);
}
