/**
 * ============================================================================
 *  [L4D2] Survivor Slot Mirror
 * ============================================================================
 *
 * Author    : DeepSeek | Easy
 * Version   : 1.0.0
 * Requires  : dhooks, sdktools
 *
 * ----------------------------------------------------------------------------
 *  What problem does this solve
 * ----------------------------------------------------------------------------
 *  Many third-party "L4D1 maps" move the whole survivor team via the **character selector**, for example:
 *
 *      point_viewcontrol_multiplayer fallcam1
 *          OnUser1  !bill     | TeleportToSurvivorPosition | billfall
 *          OnUser1  !zoey     | TeleportToSurvivorPosition | zoeyfall
 *          OnUser1  !louis    | TeleportToSurvivorPosition | louisfall
 *          OnUser1  !francis  | TeleportToSurvivorPosition | francisfall
 *
 *  The resolution chain of these `!name` selectors (IDA decompilation) is:
 *      CGlobalEntityList::FindEntityProcedural
 *        → GetCharacterFromName("bill")      = character 4
 *        → CTerrorPlayer::GetPlayerByCharacter(4)
 *
 *  Character enum (GetCharacterFromName, measured):
 *      Nick=0  Rochelle=1  Coach=2  Ellis=3
 *      Bill=4  Zoey=5      Francis=6 Louis=7
 *
 *  ★ So: when a map only writes selectors 4~7, **survivors with characters 0~3 are never teleported**,
 *    they stay where they are and cannot enter the finale area (info_changelevel) → the map stalls.
 *
 * ----------------------------------------------------------------------------
 *  What this plugin does (slot mirroring)
 * ----------------------------------------------------------------------------
 *  Listens for "a survivor was teleported by TeleportToSurvivorPosition" (Post), then:
 *
 *    1) Use the **landing position** to look up the nearest info_survivor_position and get the station name the map originally used;
 *    2) Once the map has moved two distinct survivors, follow the 0↔4 / 1↔5 / 2↔6 / 3↔7 pairing
 *       to take the survivor in the **other slot**
 *       and teleport them the same way with **the same input** (the same station), so pose/locking match native exactly;
 *    3) If the paired slot does not exist (e.g. the team is a Bill+Zoey+Ellis+Coach mix), then
 *       **after this batch of teleports ends** (0.75 s with no new teleport), move every survivor not teleported in this batch
 *       together to the last station.
 *
 *  ★ About station names: in practice the inputdata argument retrieved by DHooks is unusable, so this switches to
 *    "landing position → nearest station lookup". Station spacing is 10~90 units, so a 128 match radius is enough.
 *
 *  ★ Only enabled when the map's original generation is L4D1 (mission survivor_set=1).
 *      No entity detection is used, to avoid misjudging the enabled state when cameo entities are spawned only mid-map.
 *
 * ----------------------------------------------------------------------------
 *  CVar
 * ----------------------------------------------------------------------------
 *  l4d2_slotmirror_enable   0/1  Master switch (default 1)
 *  l4d2_slotmirror_debug    0/1  Debug log (default 0)
 *
 * ----------------------------------------------------------------------------
 *  Compatibility
 * ----------------------------------------------------------------------------
 *  Depends on only one symbol (mangled name), present in 2243.
 * ============================================================================
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <dhooks>
#include <sdktools>
#include <left4dhooks>

#define PLUGIN_VERSION  "1.0.0"

#define LOG_TAG         "[SlotMirror]"
#define TEAM_SURVIVOR   2

#define BATCH_IDLE_TIME 0.75     // Window for judging one teleport batch
#define PENDING_MAX     16       // Maximum number of pending mirrors
#define STATION_RADIUS  128.0    // Match radius for landing position → station

ConVar g_cEnable;
ConVar g_cDebug;

Handle g_hDH_InputTeleport;
Handle g_hDH_GetPlayerByChar;
Handle g_hBatchTimer = null;

bool   g_bActiveMap;    // Whether this plugin is enabled on the current map
bool   g_bGetPlayerHooked;
bool   g_bFiring;       // Currently firing input from this plugin (recursion guard)

bool   g_bBatchActive;
int    g_iFirstBatchUserId;
bool   g_bTeamBatch;
float  g_fBatchEnd;
char   g_sBatchStation[64];
bool   g_bHasBatchStation;
float  g_vBatchOrigin[3];
bool   g_bMoved[MAXPLAYERS + 1];

// Pending mirror teleports: must be deferred to the next frame,
// otherwise the same function is entered again inside the hooked function's Post callback (nested detour → DHooks crash)
int    g_iPendingUserId[PENDING_MAX];
char   g_sPendingStation[PENDING_MAX][64];
int    g_iPendingCount;
bool   g_bPendingScheduled;

public Plugin myinfo =
{
    name        = "[L4D2] Survivor Slot Mirror",
    author      = "DeepSeek | Easy",
    description = "Allow maps that move the whole team with the L4D1 character selector to also teleport L4D2 survivor characters to the finale",
    version     = PLUGIN_VERSION,
    url         = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax)
{
    MarkNativeAsOptional("L4D2_GetSurvivorSetMap");
    return APLRes_Success;
}

/**
 * Map original generation: 1=L4D1, 2=L4D2, 0=cannot read.
 * Not using L4D2_SurvivorSet_GetEffective(), because the server may force an L4D1 map's
 * index pool to the second generation; this only judges which generation the map itself belongs to.
 */
int GetMapSurvivorSet()
{
    if (GetFeatureStatus(FeatureType_Native, "L4D2_GetSurvivorSetMap") != FeatureStatus_Available)
        return 0;

    int set = L4D2_GetSurvivorSetMap();
    return (set == 1 || set == 2) ? set : 0;
}

public void OnPluginStart()
{
    g_cEnable = CreateConVar("l4d2_slotmirror_enable", "1",
                             "=== Master switch (0: off | 1: on) === ", FCVAR_NONE, true, 0.0, true, 1.0);

    g_cDebug  = CreateConVar("l4d2_slotmirror_debug", "0",
                             "=== Debug logging (0: off | 1: on) === ", FCVAR_NONE, true, 0.0, true, 1.0);

    GameData hGd = new GameData("l4d2_survivor_slot_mirror");
    if (hGd == null)
    {
        LogError("%s failed to load gamedata", LOG_TAG);
        return;
    }

    g_hDH_InputTeleport = DHookCreateDetour(Address_Null, CallConv_THISCALL,
                                            ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_InputTeleport == null
        || !DHookSetFromConf(g_hDH_InputTeleport, hGd, SDKConf_Signature,
                             "CTerrorPlayer::InputTeleportToSurvivorPosition"))
    {
        LogError("%s signature not found: CTerrorPlayer::InputTeleportToSurvivorPosition", LOG_TAG);
        delete hGd;
        return;
    }

    // InputTeleportToSurvivorPosition(inputdata_t&) has 1 pointer parameter.
    // Match l4d2_cameo_isolation's HookParamType_ObjectPtr so shared DHooks detour types agree.
    DHookAddParam(g_hDH_InputTeleport, HookParamType_ObjectPtr);

    if (!DHookEnableDetour(g_hDH_InputTeleport, true, Hook_InputTeleportPost))
        LogError("%s failed to enable Post", LOG_TAG);
    else if (g_cDebug.BoolValue)
        PrintToServer("%s hooked TeleportToSurvivorPosition", LOG_TAG);

    // ★ Enabled only on L4D1 maps so L4D2 maps pay zero GetPlayerByCharacter detour overhead.
    g_hDH_GetPlayerByChar = DHookCreateFromConf(hGd, "CTerrorPlayer::GetPlayerByCharacter");
    if (g_hDH_GetPlayerByChar == null)
    {
        LogError("%s signature not found: CTerrorPlayer::GetPlayerByCharacter", LOG_TAG);
    }

    delete hGd;

    // Late-load support: detect current map set immediately.
    RequestFrame(Frame_DetectMap);
}

void ToggleGetPlayerByCharHook(bool enable)
{
    if (g_hDH_GetPlayerByChar == null)
        return;

    if (enable && !g_bGetPlayerHooked)
    {
        if (DHookEnableDetour(g_hDH_GetPlayerByChar, false, Hook_GetPlayerByCharacter_Pre))
            g_bGetPlayerHooked = true;
        else
            LogError("%s failed to enable GetPlayerByCharacter Pre", LOG_TAG);
    }
    else if (!enable && g_bGetPlayerHooked)
    {
        DHookDisableDetour(g_hDH_GetPlayerByChar, false, Hook_GetPlayerByCharacter_Pre);
        g_bGetPlayerHooked = false;
    }
}

public void OnPluginEnd()
{
    ResetBatch();
    ToggleGetPlayerByCharHook(false);

    if (g_hDH_InputTeleport != null)
        DHookDisableDetour(g_hDH_InputTeleport, true, Hook_InputTeleportPost);
}

public void OnMapStart()
{
    ResetBatch();

    g_bActiveMap = false;
    ToggleGetPlayerByCharHook(false);
    RequestFrame(Frame_DetectMap);
}

public void OnMapEnd()
{
    g_hBatchTimer = null; // TIMER_FLAG_NO_MAPCHANGE
    g_iPendingCount = 0;
    g_bPendingScheduled = false;
    g_bActiveMap = false;
    ToggleGetPlayerByCharHook(false);
    ResetBatch();
}

/**
 * Judges whether the current map suits this plugin
 *
 * Contains info_l4d1_survivor_spawn → the map enables the L4D1 cameo system, and teleports
 * of that kind are intercepted by l4d2_cameo_isolation, so this plugin does not intervene.
 */
public void Frame_DetectMap()
{
    int mapSet = GetMapSurvivorSet();
    g_bActiveMap = (mapSet == 1);
    ToggleGetPlayerByCharHook(g_bActiveMap);

    if (g_cDebug.BoolValue)
        PrintToServer("%s map generation=%s: %s", LOG_TAG,
                      mapSet == 1 ? "L4D1" : (mapSet == 2 ? "L4D2" : "unknown"),
                      g_bActiveMap ? "slot mirroring enabled" : "not an L4D1 map, not intervening");
}

// ============================================================================
// Input Post: look up the station → record the batch → mirror the paired survivor
// ============================================================================
public MRESReturn Hook_InputTeleportPost(int pThis, DHookParam hParams)
{
    if (!IsActive() || g_bFiring || !IsSurvivorClient(pThis) || !IsPlayerAlive(pThis))
        return MRES_Ignored;

    float origin[3];
    GetClientAbsOrigin(pThis, origin);

    char station[64];
    bool hasStation = FindStationNear(origin, STATION_RADIUS, station, sizeof(station));

    if (g_cDebug.BoolValue)
        PrintToServer("%s teleport: %s=%d landing station=%s",
                      LOG_TAG, IsFakeClient(pThis) ? "bot" : "player", pThis,
                      hasStation ? station : "(no station matched)");

    TrackBatch(pThis, origin, hasStation, station);
    return MRES_Ignored;
}

void TrackBatch(int client, const float origin[3], bool hasStation, const char[] station)
{
    int userid = GetClientUserId(client);
    // A map input takes precedence over an earlier mirror queued for the same frame.
    for (int i = 0; i < g_iPendingCount; i++)
        if (g_iPendingUserId[i] == userid)
            g_iPendingUserId[i] = 0;

    if (g_bBatchActive && GetGameTime() >= g_fBatchEnd)
        ResetBatch();

    if (!g_bBatchActive)
    {
        g_iFirstBatchUserId = userid;
        g_bBatchActive = true;
        if (g_hBatchTimer == null)
            g_hBatchTimer = CreateTimer(0.25, Timer_BatchCheck, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
    }

    g_bMoved[client]   = true;
    g_fBatchEnd        = GetGameTime() + BATCH_IDLE_TIME;

    // A single scripted teleport (including retries) must never move anyone else.
    if (!g_bTeamBatch && userid != g_iFirstBatchUserId)
    {
        int first = GetClientOfUserId(g_iFirstBatchUserId);
        if (IsSurvivorClient(first) && IsPlayerAlive(first))
        {
            g_bTeamBatch = true;
            int mate = FindSlotMate(first);
            if (mate && !g_bMoved[mate])
                FireTeleport(mate, g_bHasBatchStation, g_sBatchStation, g_vBatchOrigin);
        }
        else
            g_iFirstBatchUserId = userid;
    }

    if (g_bTeamBatch)
    {
        int mate = FindSlotMate(client);
        if (mate && !g_bMoved[mate])
            FireTeleport(mate, hasStation, station, origin);
    }

    g_bHasBatchStation = hasStation;
    if (hasStation)
        strcopy(g_sBatchStation, sizeof(g_sBatchStation), station);

    g_vBatchOrigin[0] = origin[0];
    g_vBatchOrigin[1] = origin[1];
    g_vBatchOrigin[2] = origin[2];
}

/**
 * Finds the other survivor "slot-paired" with the given player
 *
 * Character enum: Nick=0 Rochelle=1 Coach=2 Ellis=3 / Bill=4 Zoey=5 Francis=6 Louis=7
 * Pairing: 0↔4, 1↔5, 2↔6, 3↔7
 */
int FindSlotMate(int client)
{
    int ch = GetEntProp(client, Prop_Send, "m_survivorCharacter");

    int target;
    if (ch >= 4 && ch <= 7)
        target = ch - 4;
    else if (ch >= 0 && ch <= 3)
        target = ch + 4;
    else
        return 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == client || !IsSurvivorClient(i) || !IsPlayerAlive(i))
            continue;

        if (GetEntProp(i, Prop_Send, "m_survivorCharacter") == target)
            return i;
    }

    return 0;
}

/**
 * Teleports the target player with the same input the map uses (pose/locking match native)
 */
void FireTeleport(int client, bool hasStation, const char[] station, const float origin[3])
{
    // ★ Do not mark "handled" unconditionally here: mark only after the teleport **really happened / the entry was really queued**,
    //   otherwise a full queue would wrongly mark the player as handled, so the batch fallback would no longer move them.

    if (!hasStation || station[0] == '\0')
    {
        // With no station name, teleport straight to the landing position (TeleportEntity does not re-enter the hooked function)
        TeleportEntity(client, origin, NULL_VECTOR, NULL_VECTOR);
        g_bMoved[client] = true;

        if (g_cDebug.BoolValue)
            PrintToServer("%s mirror teleport: %s=%d → (same position)",
                          LOG_TAG, IsFakeClient(client) ? "bot" : "player", client);
        return;
    }

    if (g_iPendingCount >= PENDING_MAX)
    {
        // Queue is full: do not enqueue this one and do not mark it handled; let the batch fallback move it once more
        if (g_cDebug.BoolValue)
            PrintToServer("%s mirror queue is full, skipping this one: %s=%d",
                          LOG_TAG, IsFakeClient(client) ? "bot" : "player", client);
        return;
    }

    g_iPendingUserId[g_iPendingCount] = GetClientUserId(client);
    strcopy(g_sPendingStation[g_iPendingCount], 64, station);
    g_iPendingCount++;
    g_bMoved[client] = true;

    if (g_cDebug.BoolValue)
        PrintToServer("%s mirror queued: %s=%d → %s",
                      LOG_TAG, IsFakeClient(client) ? "bot" : "player", client, station);

    if (!g_bPendingScheduled)
    {
        g_bPendingScheduled = true;
        RequestFrame(Frame_FlushMirror);
    }
}

/**
 * Executes all mirror teleports on the next frame
 *
 * ★ Key point: the same input must be invoked again **after the hooked function returns**,
 *   otherwise a nested detour forms (in practice DHooks reports
 *   "Failed to find return address of original function" and crashes).
 */
public void Frame_FlushMirror()
{
    g_bPendingScheduled = false;

    g_bFiring           = true;

    for (int i = 0; i < g_iPendingCount; i++)
    {
        int client = GetClientOfUserId(g_iPendingUserId[i]);

        if (!IsSurvivorClient(client) || !IsPlayerAlive(client))
            continue;

        SetVariantString(g_sPendingStation[i]);
        AcceptEntityInput(client, "TeleportToSurvivorPosition", 0, 0);

        if (g_cDebug.BoolValue)
            PrintToServer("%s mirror executed: %s=%d → %s",
                          LOG_TAG, IsFakeClient(client) ? "bot" : "player", client, g_sPendingStation[i]);
    }

    g_bFiring       = false;
    g_iPendingCount = 0;
}

// ============================================================================
// Batch end: move the survivors this batch did not teleport
// ============================================================================
public Action Timer_BatchCheck(Handle timer)
{
    if (!g_bBatchActive || !IsActive())
    {
        g_hBatchTimer = null;
        ResetBatch();
        return Plugin_Stop;
    }

    if (GetGameTime() < g_fBatchEnd)
        return Plugin_Continue;

    for (int i = 1; g_bTeamBatch && i <= MaxClients; i++)
    {
        if (!IsSurvivorClient(i) || g_bMoved[i] || !IsPlayerAlive(i))
            continue;

        FireTeleport(i, g_bHasBatchStation, g_sBatchStation, g_vBatchOrigin);
    }

    if (g_cDebug.BoolValue)
        PrintToServer("%s batch ended (%s)", LOG_TAG,
                      g_bHasBatchStation ? g_sBatchStation : "same position");

    g_hBatchTimer = null;
    ResetBatch();
    return Plugin_Stop;
}

void ResetBatch()
{
    if (g_hBatchTimer != null)
    {
        delete g_hBatchTimer;
        g_hBatchTimer = null;
    }

    g_bBatchActive     = false;
    g_bTeamBatch       = false;
    g_iFirstBatchUserId = 0;
    g_fBatchEnd        = 0.0;
    g_bHasBatchStation = false;
    g_sBatchStation[0] = '\0';

    for (int i = 0; i <= MaxClients; i++)
        g_bMoved[i] = false;
}

// ============================================================================
// Utilities
// ============================================================================

bool IsActive()
{
    return (g_cEnable.BoolValue && g_bActiveMap);
}

bool IsSurvivorClient(int ent)
{
    return (ent >= 1 && ent <= MaxClients
            && IsClientInGame(ent) && GetClientTeam(ent) == TEAM_SURVIVOR);
}

/**
 * Finds the info_survivor_position nearest to the given coordinates and takes its targetname
 *
 * Used to infer the station name the map originally used from "landing position" (replacing the unusable inputdata parsing).
 */
bool FindStationNear(const float origin[3], float radius, char[] name, int maxlen)
{
    name[0]        = '\0';

    float bestDist = radius * radius;
    int   bestEnt  = -1;

    int   ent      = -1;
    while ((ent = FindEntityByClassname(ent, "info_survivor_position")) != -1)
    {
        float pos[3];
        GetEntPropVector(ent, Prop_Data, "m_vecOrigin", pos);

        float d = GetVectorDistance(origin, pos, true);
        if (d < bestDist)
        {
            bestDist = d;
            bestEnt  = ent;
        }
    }

    if (bestEnt <= 0)
        return false;

    GetEntPropString(bestEnt, Prop_Data, "m_iName", name, maxlen);
    return (name[0] != '\0');
}

// ============================================================================
//  GetPlayerByCharacter: when the L4D1 character is absent, remap !bill etc. to the paired L4D2 character
// ============================================================================
public MRESReturn Hook_GetPlayerByCharacter_Pre(Handle hReturn, Handle hParams)
{
    if (!IsActive())
        return MRES_Ignored;

    int requested = DHookGetParam(hParams, 1);
    if (requested < 4 || requested > 7)
        return MRES_Ignored;

    // The L4D1 character really is present: let the engine handle it
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsSurvivorClient(i)
            && GetEntProp(i, Prop_Send, "m_survivorCharacter") == requested)
            return MRES_Ignored;
    }

    int counterpart = requested - 4;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsSurvivorClient(i)
            && GetEntProp(i, Prop_Send, "m_survivorCharacter") == counterpart)
        {
            DHookSetParam(hParams, 1, counterpart);

            if (g_cDebug.BoolValue)
                PrintToServer("%s Character remapping: !%d → !%d (%s=%d)",
                              LOG_TAG, requested, counterpart,
                              IsFakeClient(i) ? "bot" : "player", i);

            return MRES_ChangedHandled;
        }
    }

    return MRES_Ignored;
}
