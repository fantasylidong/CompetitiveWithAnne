#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <dhooks>
#include <left4dhooks>
#include <l4d2_survivor_set>

// ============================================================================
//  Survivor identity preservation (spawn-time injection)
//
//  [Semantics]
//    1. Player idles (leaves the survivor team) → the newly created bot inherits [that player]'s identity
//    2. Player takes over a bot → that player inherits [the taken-over bot]'s identity
//    3. When the engine already set the character correctly, do not change the
//       character/model, but still sync the Bot name
//
//  [Why it must be handled "at spawn time"]
//    A survivor's animation state CTerrorPlayerAnimState is created in the entity constructor from
//    "the model present at spawn" and is never rebuilt
//    (the only caller of CreateTerrorPlayerAnimState is the constructor).
//    Therefore every past approach of "correcting identity after the entity is alive via SetProp+SetEntityModel"
//    decouples the animation state from the model, showing up as [all animations disappearing] on that entity.
//
//    This plugin instead fixes both the character and the model [inside the spawn flow]:
//        ReplaceWithBot / TakeOverBot (Pre) → record the target identity
//        SetCharacter                 (Pre) → inject the character
//        SetCharacter                 (Post)→ fill the standard model and sync the Bot name
//    This way the animation state matches the model from the moment it is created, so the identity is kept and animations work normally.
//
//  [Model record semantics (one-shot)]
//    ① Player takes over a Bot      → record the taken-over Bot's model → inject it to that player → delete when the handoff ends
//    ② Player leaves survivor team  → record the player's model        → inject it to the taking-over Bot → delete when the handoff ends
//    The record is valid for 1 tick: if the server does not create a taking-over Bot (behavior of some multiplayer servers),
//    the record expires after 1 tick and will not pollute survivors created later.
//
//  [Scope binding]
//    No "validity period/time window" is used. ReplaceWithBot / TakeOverBot internally
//    complete the bot creation and spawn synchronously (measured call order:
//        ReplaceWithBot -> SurvivorReplacement::Restore
//          -> HandleCommand_JoinTeam -> ChangeTeam(2) -> SurvivorBot::Spawn
//          -> CTerrorPlayer::Spawn -> CCSPlayer::Spawn -> SetCharacter)
//    so pushing on Pre and popping on Post precisely matches "this one replacement",
//    and simultaneous idle/takeover by multiple players will not pollute each other.
//
//  [Key constraints]
//    PrecacheModel must be called before SetEntityModel, otherwise UTIL_SetModel will
//    Error() -> Sys_Error -> crash the server.
// ============================================================================

#define CHAR_COUNT         8
#define CTX_MAX            16

// Safety window (in ticks) for the pending model: only a leak fallback for "a record not consumed by any spawn".
// The normal path is cleaned up by PopCtx (end of handoff), so allow plenty of time here to accommodate multiple SetCharacter calls.
#define PENDING_SAFE_TICKS 132    // ≈2 seconds

// jointeam3 record lifetime (in ticks): the engine completes the whole handling within 1 tick
#define SAVED_VALID_TICKS  1

// Scope types
enum
{
    CTX_BOT_ONLY    = 0,    // inject only into the newly created bot (idle replacement)
    CTX_SOURCE_ONLY = 1,    // inject only into the initiator (player takeover)
    CTX_NONE        = 2     // no injection
};

static const char g_sCharModels[CHAR_COUNT][] = {
    "models/survivors/survivor_gambler.mdl",
    "models/survivors/survivor_producer.mdl",
    "models/survivors/survivor_coach.mdl",
    "models/survivors/survivor_mechanic.mdl",
    "models/survivors/survivor_namvet.mdl",
    "models/survivors/survivor_teenangst.mdl",
    "models/survivors/survivor_biker.mdl",
    "models/survivors/survivor_manager.mdl"
};

// Detour handles
Handle            g_hDH_SetCharacterPre      = null;
Handle            g_hDH_SetCharacterPost     = null;
Handle            g_hDH_ReplaceWithBot       = null;
Handle            g_hDH_ChangeTeam            = null;    // Windows inlines ReplaceWithBot
Handle            g_hDH_CCSChangeTeam         = null;    // CCSPlayer::ChangeTeam, common entry for all team changes
Handle            g_hDH_TakeOverBot          = null;
Handle            g_hDH_HandleJoinTeam       = null;    // the function where the engine actually handles jointeam (record on Pre only)
Handle            g_hDH_TransitionStart      = null;    // CreateInfoTransitioningPlayers
Handle            g_hDH_TransitionEnd        = null;    // FillRemainingSurvivorTeamSlotsWithBots
Handle            g_hDH_TransitionRestore    = null;    // RestoreTransitionedSurvivorBots
Handle            g_hDH_ChangeLevelNow       = null;    // InfoChangelevel::ChangeLevelNow
Handle            g_hDH_InputRescue          = null;    // CSurvivorRescue::InputRescue
Handle            g_hDH_RoundRespawn         = null;    // CTerrorPlayer::RoundRespawn
Handle            g_hDH_SaveDataRestore      = null;    // PlayerSaveData::Restore
Handle            g_hSDK_KeyValues_GetInt    = null;
Handle            g_hSDK_KeyValues_GetString = null;
bool              g_bSaveDataRestore[MAXPLAYERS + 1];
bool              g_bPtrHandoff[MAXPLAYERS + 1];
int               g_iPtrHandoffChar[MAXPLAYERS + 1] = { -1, ... };
char              g_sPtrHandoffModel[MAXPLAYERS + 1][128];
Handle            g_hSDK_GetRescueSurvivor      = null;    // CSurvivorRescue::GetSurvivor
int               g_iRescueTarget               = 0;
int               g_iRescueChar[MAXPLAYERS + 1] = { -1, ... };
char              g_sRescueModel[MAXPLAYERS + 1][128];
int               g_iRoundRespawnChar[MAXPLAYERS + 1] = { -1, ... };
char              g_sRoundRespawnModel[MAXPLAYERS + 1][128];
bool              g_bInputRescue         = false;
bool              g_bInRoundRespawn      = false;
Handle            g_hDH_OnRevived        = null;    // CTerrorPlayer::OnRevived
Handle            g_hDH_OnRevivedByDefib = null;    // OnRevivedByDefibrillator

// ConVars
ConVar            g_cvEnabled;
ConVar            g_cvDebug;

// ---- Character index pool: bound directly to the toggle cvar of l4d2_survivor_set_manager ----
//   Identity_of_l4d2_in_l4d1_map = 1 → the engine uses the L4D2 index pool (0-7)
//                                               = 0 → use the map mission's survivor_set
Handle            g_hSDK_GetMissionInfo = null;

bool              g_bInTransition       = false;
bool              g_bPendingTransition  = false;
bool              g_bTransitionCompleted = false;
bool              g_bReviveSkip[MAXPLAYERS + 1];
Address           g_pDirector           = Address_Null;
Handle            g_hSDK_IsInTransition = null;

// "pending model unavailable" log throttling
float             g_fPendingWarnAt[MAXPLAYERS + 1];

// Scope stack
int               g_iCtxChar[CTX_MAX];
int               g_iCtxSource[CTX_MAX];
int               g_iCtxKind[CTX_MAX];
int               g_iCtxDepth = 0;

// Whether each entity needs a one-time model fill at spawn time
bool              g_bNeedModel[MAXPLAYERS + 1];
bool              g_bInModelSet                = false;

int               g_iInjectTotal               = 0;

// Identity recorded when the player uses jointeam 3 (-1 means no record).
// The next time this player spawns as a survivor, reuse this character instead of the one the engine gives.
int               g_iSavedChar[MAXPLAYERS + 1] = { -1, ... };

// Same as above, records the actual model at that time (empty string = no record)
char              g_sSavedModel[MAXPLAYERS + 1][128];

// Time of recording (server tick): valid for only 1 tick
int               g_iSavedTick[MAXPLAYERS + 1];

// Log throttling: a spectator holding the left mouse button repeatedly triggers TakeOverBot; avoid log spam
float             g_fTakeOverLogAt[MAXPLAYERS + 1];
float             g_fNoChangeLogAt[MAXPLAYERS + 1];

// Windows CCSPlayer::ChangeTeam fallback.
// CTerrorPlayer::ChangeTeam only records identities when a player leaves the survivor team;
// joining survivors is queued from CCSPlayer::ChangeTeam instead.
bool              g_bIdentityAssignQueued[MAXPLAYERS + 1];
bool              g_bDirectJoinPending[MAXPLAYERS + 1];    // joining survivors from a non-survivor team
bool              g_bSkipCTChangeTeamCtx[MAXPLAYERS + 1];  // direct join: do not PushCtx

// Whether the engine has entered the SetCharacter spawn path for this client.
// Player takeover / replacement Bot / normal Linux spawn set this to true.
// Windows fake-client creation can bypass the usable SetCharacter new-survivor path.
bool              g_bEngineIdentitySet[MAXPLAYERS + 1];

// ★ Pending model (**one-shot**).
//
//   Semantics:
//     · Player takes over a Bot      → record the [taken-over Bot]'s model, inject it to that player, delete it when the handoff ends
//     · Player leaves the survivor team → record the [player]'s model, inject it to the taking-over Bot, delete it when the handoff ends
//
//   · The record is **not deleted on first use**: the engine calls SetCharacter multiple times within one spawn,
//     so deletion must wait until the whole spawn sequence ends (PopCtx), otherwise later calls fall back to the default model.
//   · g_iPendingOwner records "the entity that has consumed this record", ensuring one record is injected only to the target survivor.
//   · PENDING_SAFE_TICKS is only a leak fallback: if the handoff never reaches PopCtx, the record survives at most about 2 seconds.
char              g_sPendingModel[CHAR_COUNT][128];
int               g_iPendingTick[CHAR_COUNT];
int               g_iPendingOwner[CHAR_COUNT];

// Character captured in this handoff (written by CaptureLiveModel, taken by PushCtx and recorded into the scope)
int               g_iCapturedChar = -1;

// The "pending character" for each scope level (-1 = none)
int               g_iCtxPendingChar[CTX_MAX];

// "already correct, not modified" log dedup (printed once per spawn)
int               g_iLoggedNoChange[MAXPLAYERS + 1] = { -1, ... };

// Bot renaming uses standard English names (same order as g_sCharModels)
static const char g_sCharNames[CHAR_COUNT][]        = {
    "Nick", "Rochelle", "Coach", "Ellis", "Bill", "Zoey", "Francis", "Louis"
};

// Characters already renamed (renamed once per spawn)
int    g_iRenamedChar[MAXPLAYERS + 1] = { -1, ... };
bool   g_bBlockUserMsg                = false;

// ---- setleast: new survivor identity decision ----
ConVar g_cvSetLeast;                                // l4d2_survivor_identity_manager_setleast
ConVar g_cvSetLeastHome;                            // ..._setleast_l4d1_home
int    g_iNewChar[MAXPLAYERS + 1] = { -1, ... };    // character decided for this spawn
float  g_fNewCharAt[MAXPLAYERS + 1];                // time of decision (seconds)

// Bind timeout: release the reservation when spawning fails, to avoid a permanent lock
#define NEWCHAR_BIND_SECONDS 8.0

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax)
{
    MarkNativeAsOptional("L4D_GetServerOS");
    CreateNative("L4D2_IdentityManager_ReleaseNewChar", Native_ReleaseNewChar);
    RegPluginLibrary("l4d2_survivor_identity_manager");
    return APLRes_Success;
}

public int Native_ReleaseNewChar(Handle plugin, int numParams)
{
    int client = GetNativeCell(1);
    if (client >= 1 && client <= MaxClients)
        ReleaseNewChar(client);
    return 0;
}

public Plugin myinfo =
{
    name        = "[L4D2] Survivor Identity Manager",
    author      = "DeepSeek | Easy",
    description = "Survivor identity manager: injects the target identity during spawn, preserving character and model without breaking animations",
    version     = "1.0.0",
    url         = ""
};

// ============================================================================
//  Lifecycle
// ============================================================================
public void OnPluginStart()
{
    LoadTranslations("l4d2_survivor_identity_manager.phrases");
    g_cvEnabled      = CreateConVar("l4d2_survivor_identity_manager_enabled", "1",
                                    "=== Enable survivor identity preservation? (0: No | 1: Yes) === ", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cvEnabled.AddChangeHook(OnEnabledChanged);

    g_cvDebug        = CreateConVar("l4d2_survivor_identity_manager_debug", "0",
                                    "=== Enable debug log output? (0: No | 1: Yes) === ", FCVAR_NONE, true, 0.0, true, 1.0);

    g_cvSetLeast     = CreateConVar("l4d2_survivor_identity_manager_setleast", "1",
                                    "=== When new survivors spawn, prefer the character with the fewest duplicates? (0: No | 1: Yes) === \n=== Requires l4d2_survivor_set_manager === ",
                                    FCVAR_NONE, true, 0.0, true, 1.0);

    g_cvSetLeastHome = CreateConVar("l4d2_survivor_identity_manager_setleast_l4d1_home", "1",
                                    "=== When an L4D1 map's character pool is changed to L4D2, still let L4D1 characters appear first? (0: No | 1: Yes) === \n=== Requires l4d2_survivor_identity_manager_setleast to be 1. Set this carefully; see the cvar registration in the source! === ",
                                    FCVAR_NONE, true, 0.0, true, 1.0);
    // The client's map is still L4D1, which means L4D1 characters whose index becomes 4-7 will not show in the client's Tab bar (because indexes 4-7 were originally for the DLC1 Guardian team, which is prevented from occupying the client's Tab display).
    // Also, on L4D1 maps the client's arm model can only be an L4D1 character's model, because only the server has changed the character reading and the client knows nothing about it; these are client-side limitations that a server plugin cannot solve.
    // Meanwhile, some third-party map scripts use the character index as a criterion; for example Contra assigns skills to players with indexes 0-3, so if the server changes the character reading, skills meant for L4D1 characters would go to L4D2 characters;
    // So be careful with the l4d2_survivor_identity_manager_setleast_l4d1_home cvar! If you care about the presentation experience and do not want L4D2 characters to take over the home ground of L4D1 characters on L4D1 maps, you can set l4d2_survivor_identity_manager_setleast_l4d1_home to 1 on official maps; in all other cases it is not recommended to set it to 0!

    RegAdminCmd("sm_survivor_identity_status", Cmd_Status, ADMFLAG_ROOT,
                "View the current status of the survivor identity keeper plugin");

    // ★ jointeam identity recording is now done in the Pre of CTerrorPlayer::HandleCommand_JoinTeam:
    //   the command may be rate-limited/dropped outright, so only the moment the engine really handles it is worth recording.

    SetupDetours();

    // The "least-repeated character" binding of new survivors is released on death / leaving the survivor team
    HookUserMessage(GetUserMessageId("SayText2"), umSayText2, true);

    HookEvent("player_death", Event_PlayerDeath, EventHookMode_PostNoCopy);
    HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
    HookEvent("player_team", Event_PlayerTeam, EventHookMode_PostNoCopy);

    DebugPrint("[IdentityFix] Loaded (spawn-time identity injection v2)");
}

public void OnEnabledChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    // Some detours still run while the plugin is disabled but do not record
    // identity. Before re-enabling, clear the context depth, queue flags, and
    // engine flags left behind while disabled. Otherwise g_iCtxDepth keeps
    // growing and later ReplaceWithBot calls are treated as nested and skipped.
    ResetIdentityRuntimeState();

    DebugPrint("[IdentityManager] master switch=%d, runtime identity state reset", g_cvEnabled.IntValue);
}

void ResetIdentityRuntimeState()
{
    g_iCtxDepth = 0;
    g_iCapturedChar = -1;

    for (int i = 0; i < CTX_MAX; i++)
    {
        g_iCtxSource[i]      = 0;
        g_iCtxChar[i]        = -1;
        g_iCtxKind[i]        = CTX_NONE;
        g_iCtxPendingChar[i] = -1;
    }

    for (int i = 0; i <= MaxClients; i++)
    {
        g_bEngineIdentitySet[i]     = false;
        g_bIdentityAssignQueued[i]  = false;
        g_bDirectJoinPending[i]     = false;
        g_bSkipCTChangeTeamCtx[i]   = false;
        g_iNewChar[i]               = -1;
        g_fNewCharAt[i]             = 0.0;
    }

    for (int i = 0; i < CHAR_COUNT; i++)
    {
        g_sPendingModel[i][0] = '\0';
        g_iPendingTick[i]     = -1;
        g_iPendingOwner[i]    = 0;
    }
}

public void OnMapStart()
{
    // Print the character index pool once (each later use re-queries the engine)
    LogMapSetOnce();

    // ★ Must precache: UTIL_SetModel on an uncached model will Error() -> Sys_Error -> crash
    char model[128];
    for (int i = 0; i < CHAR_COUNT; i++)
    {
        DefaultModelForIndex(i, model, sizeof(model));
        PrecacheModel(model, true);
    }

    // ★ Map change: release all new-survivor bindings to avoid leftovers across maps
    ReleaseAllNewChar();

    // Map change: clear Windows CCS fallback state
    for (int i = 0; i <= MaxClients; i++)
    {
        g_bIdentityAssignQueued[i] = false;
        g_bDirectJoinPending[i]    = false;
        g_bSkipCTChangeTeamCtx[i]  = false;
        g_bEngineIdentitySet[i]    = false;
    }

    // ★ Map change: clear all jointeam3 records to avoid leftovers across maps
    for (int i = 0; i <= MaxClients; i++)
    {
        g_iSavedChar[i]     = -1;
        g_sSavedModel[i][0] = '\0';
        g_iSavedTick[i]     = 0;
    }

    // After a map change the character-to-model mapping may differ, so clear all pending injection records
    for (int i = 0; i < CHAR_COUNT; i++)
    {
        g_sPendingModel[i][0] = '\0';
        g_iPendingTick[i]     = -1;
        g_iPendingOwner[i]    = 0;
    }

    g_iCapturedChar      = -1;

    // Map-change pre-mark: already set by ChangeLevelNow Post, so it takes effect before the first spawn on the new map.
    g_bInTransition      = g_bPendingTransition;
    g_bPendingTransition = false;
    g_bTransitionCompleted = false;
    for (int i = 0; i <= MaxClients; i++)
        g_bSaveDataRestore[i] = false;

    if (g_bInTransition)
        DebugPrint("[IdentityManager] Transition entered: InfoChangelevel::ChangeLevelNow (cross-map pre-mark)");

    if (DebugOn())
        DebugPrint("[IdentityFix] Precached %d survivor models (current index pool=%s)",
                      CHAR_COUNT, (GetSurvivorSetNow() == 1) ? "L4D1" : "L4D2");
}

/**
 * Print the current index pool once more after configs have been executed
 *
 * At this point all plugins are initialized, so the observed engine return value is the most accurate.
 */
public void OnConfigsExecuted()
{
    DebugPrint("[IdentityManager] l4d2_survivor_set_manager current index pool=%d", L4D2_SurvivorSet_GetEffective());
}

public void OnPluginEnd()
{
    if (g_hDH_SetCharacterPre != null)
        DHookDisableDetour(g_hDH_SetCharacterPre, false, Hook_SetCharacter_Pre);
    if (g_hDH_SetCharacterPost != null)
        DHookDisableDetour(g_hDH_SetCharacterPost, true, Hook_SetCharacter_Post);
    if (g_hDH_ReplaceWithBot != null)
    {
        DHookDisableDetour(g_hDH_ReplaceWithBot, false, Hook_ReplaceWithBot_Pre);
        DHookDisableDetour(g_hDH_ReplaceWithBot, true, Hook_ReplaceWithBot_Post);
    }
    if (g_hDH_ChangeTeam != null)
    {
        DHookDisableDetour(g_hDH_ChangeTeam, false, Hook_ChangeTeam_Pre);
        DHookDisableDetour(g_hDH_ChangeTeam, true, Hook_ChangeTeam_Post);
    }
    if (g_hDH_CCSChangeTeam != null)
    {
        DHookDisableDetour(g_hDH_CCSChangeTeam, false, Hook_CCSChangeTeam_Pre);
    }
    if (g_hDH_TakeOverBot != null)
    {
        DHookDisableDetour(g_hDH_TakeOverBot, false, Hook_TakeOverBot_Pre);
        DHookDisableDetour(g_hDH_TakeOverBot, true, Hook_TakeOverBot_Post);
    }
    if (g_hDH_HandleJoinTeam != null)
        DHookDisableDetour(g_hDH_HandleJoinTeam, false, Hook_HandleJoinTeam_Pre);
    if (g_hDH_ChangeLevelNow != null)
        DHookDisableDetour(g_hDH_ChangeLevelNow, true, Hook_ChangeLevelNow_Post);
    if (g_hDH_InputRescue != null)
    {
        DHookDisableDetour(g_hDH_InputRescue, false, Hook_InputRescue_Pre);
        DHookDisableDetour(g_hDH_InputRescue, true, Hook_InputRescue_Post);
    }
    if (g_hDH_RoundRespawn != null)
    {
        DHookDisableDetour(g_hDH_RoundRespawn, false, Hook_RoundRespawn_Pre);
        DHookDisableDetour(g_hDH_RoundRespawn, true, Hook_RoundRespawn_Post);
    }
    if (g_hDH_SaveDataRestore != null)
    {
        DHookDisableDetour(g_hDH_SaveDataRestore, false, Hook_SaveDataRestore_Pre);
        DHookDisableDetour(g_hDH_SaveDataRestore, true, Hook_SaveDataRestore_Post);
    }
    if (g_hDH_TransitionStart != null)
        DHookDisableDetour(g_hDH_TransitionStart, true, Hook_TransitionStart_Post);
    if (g_hDH_TransitionEnd != null)
        DHookDisableDetour(g_hDH_TransitionEnd, true, Hook_TransitionEnd_Post);
    if (g_hDH_TransitionRestore != null)
    {
        DHookDisableDetour(g_hDH_TransitionRestore, false, Hook_TransitionRestore_Pre);
        DHookDisableDetour(g_hDH_TransitionRestore, true, Hook_TransitionRestore_Post);
    }
    if (g_hDH_OnRevived != null)
        DHookDisableDetour(g_hDH_OnRevived, false, Hook_OnRevived_Pre);
    if (g_hDH_OnRevivedByDefib != null)
        DHookDisableDetour(g_hDH_OnRevivedByDefib, false, Hook_OnRevivedByDefib_Pre);
}

/**
 * Debug output wrapper: emits nothing at all when the debug cvar is off, avoiding pollution of other plugins' debug logs.
 */
void DebugPrint(const char[] fmt, any ...)
{
    if (!DebugOn())
        return;

    char buffer[1024];
    VFormat(buffer, sizeof(buffer), fmt, 2);
    PrintToServer("%s", buffer);
}

bool DebugOn()
{
    return (g_cvDebug != null && g_cvDebug.BoolValue);
}

bool Enabled()
{
    return (g_cvEnabled != null && g_cvEnabled.BoolValue);
}

bool ServerIsWindows()
{
    if (GetFeatureStatus(FeatureType_Native, "L4D_GetServerOS") != FeatureStatus_Available)
        return false;
    return L4D_GetServerOS() == 0;
}

bool IsInTransition()
{
    if (g_hSDK_IsInTransition == null || g_pDirector == Address_Null)
        return false;
    return SDKCall(g_hSDK_IsInTransition, g_pDirector);
}

// ============================================================================
//  Detour creation
// ============================================================================
void SetupDetours()
{
    Handle hConf = LoadGameConfigFile("l4d2_survivor_identity_manager");
    if (hConf == null)
    {
        LogError("Cannot find gamedata/l4d2_survivor_identity_manager.txt");
        return;
    }

    InitSetDetection(hConf);

    // Enable "transition skip" only when CDirector is really in a transition.
    // A newly created map/first load also calls CreateInfo/Restore, so this cannot be decided by the function name alone.
    GameData gd = view_as<GameData>(hConf);
    g_pDirector = gd.GetAddress("CDirector");
    StartPrepSDKCall(SDKCall_Raw);
    if (PrepSDKCall_SetFromConf(hConf, SDKConf_Signature, "CDirector::IsInTransition"))
    {
        PrepSDKCall_SetReturnInfo(SDKType_Bool, SDKPass_Plain);
        g_hSDK_IsInTransition = EndPrepSDKCall();
    }
    if (g_hSDK_IsInTransition == null)
        LogError("Failed to create CDirector::IsInTransition SDKCall");

    g_hDH_SetCharacterPre = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_SetCharacterPre != null
        && DHookSetFromConf(g_hDH_SetCharacterPre, hConf, SDKConf_Signature, "CTerrorPlayer::SetCharacter"))
    {
        DHookAddParam(g_hDH_SetCharacterPre, HookParamType_Int);
        if (!DHookEnableDetour(g_hDH_SetCharacterPre, false, Hook_SetCharacter_Pre))
            LogError("DHookEnableDetour(SetCharacter, Pre) failed");
    }
    else
    {
        LogError("Failed to create SetCharacter Pre detour");
        g_hDH_SetCharacterPre = null;
    }

    g_hDH_SetCharacterPost = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_SetCharacterPost != null
        && DHookSetFromConf(g_hDH_SetCharacterPost, hConf, SDKConf_Signature, "CTerrorPlayer::SetCharacter"))
    {
        DHookAddParam(g_hDH_SetCharacterPost, HookParamType_Int);
        if (!DHookEnableDetour(g_hDH_SetCharacterPost, true, Hook_SetCharacter_Post))
            LogError("DHookEnableDetour(SetCharacter, Post) failed");
    }
    else
    {
        LogError("Failed to create SetCharacter Post detour");
        g_hDH_SetCharacterPost = null;
    }

    g_hDH_ReplaceWithBot = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Int, ThisPointer_CBaseEntity);
    if (g_hDH_ReplaceWithBot != null
        && DHookSetFromConf(g_hDH_ReplaceWithBot, hConf, SDKConf_Signature, "CTerrorPlayer::ReplaceWithBot"))
    {
        DHookAddParam(g_hDH_ReplaceWithBot, HookParamType_Bool);
        if (!DHookEnableDetour(g_hDH_ReplaceWithBot, false, Hook_ReplaceWithBot_Pre))
            LogError("DHookEnableDetour(ReplaceWithBot, Pre) failed");
        if (!DHookEnableDetour(g_hDH_ReplaceWithBot, true, Hook_ReplaceWithBot_Post))
            LogError("DHookEnableDetour(ReplaceWithBot, Post) failed");
    }
    else
    {
        LogError("Failed to create ReplaceWithBot detour");
        g_hDH_ReplaceWithBot = null;
    }

    // Windows inlines ReplaceWithBot into ChangeTeam:
    //   Linux: ChangeTeam -> ReplaceWithBot
    //   Windows: ChangeTeam directly contains a copy of ReplaceWithBot's code
    // So an extra ChangeTeam hook is mandatory on Windows, otherwise the identity cannot be recorded when a player idles.
    if (ServerIsWindows())
    {
        g_hDH_ChangeTeam = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Int, ThisPointer_CBaseEntity);
        if (g_hDH_ChangeTeam != null
            && DHookSetFromConf(g_hDH_ChangeTeam, hConf, SDKConf_Signature, "CTerrorPlayer::ChangeTeam"))
        {
            DHookAddParam(g_hDH_ChangeTeam, HookParamType_Int);
            if (!DHookEnableDetour(g_hDH_ChangeTeam, false, Hook_ChangeTeam_Pre))
                LogError("DHookEnableDetour(ChangeTeam, Pre) failed");
            if (!DHookEnableDetour(g_hDH_ChangeTeam, true, Hook_ChangeTeam_Post))
                LogError("DHookEnableDetour(ChangeTeam, Post) failed");
        }
        else
        {
            // Some older Linux environments have no ChangeTeam signature: the inlined ChangeTeam path does not exist,
            // so just skip it; this should not be treated as a plugin load error.
            if (DebugOn())
                DebugPrint("[IdentityManager] CTerrorPlayer::ChangeTeam signature unavailable, skipping Windows inline hook");
            g_hDH_ChangeTeam = null;
        }
    }

    // All team changes eventually enter CCSPlayer::ChangeTeam.
    // NextBotCreatePlayerBot fake clients go directly through this function and may not
    // enter the new-survivor path that the identity manager can handle.
    if (ServerIsWindows())
    {
        g_hDH_CCSChangeTeam = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_CBaseEntity);
        if (g_hDH_CCSChangeTeam != null
            && DHookSetFromConf(g_hDH_CCSChangeTeam, hConf, SDKConf_Signature, "CCSPlayer::ChangeTeam"))
        {
            DHookAddParam(g_hDH_CCSChangeTeam, HookParamType_Int);
            if (!DHookEnableDetour(g_hDH_CCSChangeTeam, false, Hook_CCSChangeTeam_Pre))
                LogError("DHookEnableDetour(CCSPlayer::ChangeTeam, Pre) failed");
        }
        else
        {
            LogError("Failed to create CCSPlayer::ChangeTeam detour");
            g_hDH_CCSChangeTeam = null;
        }
    }

    g_hDH_TakeOverBot = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Int, ThisPointer_CBaseEntity);
    if (g_hDH_TakeOverBot != null
        && DHookSetFromConf(g_hDH_TakeOverBot, hConf, SDKConf_Signature, "CTerrorPlayer::TakeOverBot"))
    {
        DHookAddParam(g_hDH_TakeOverBot, HookParamType_Bool);
        if (!DHookEnableDetour(g_hDH_TakeOverBot, false, Hook_TakeOverBot_Pre))
            LogError("DHookEnableDetour(TakeOverBot, Pre) failed");
        if (!DHookEnableDetour(g_hDH_TakeOverBot, true, Hook_TakeOverBot_Post))
            LogError("DHookEnableDetour(TakeOverBot, Post) failed");
    }
    else
    {
        LogError("Failed to create TakeOverBot detour");
        g_hDH_TakeOverBot = null;
    }

    g_hDH_HandleJoinTeam = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Int, ThisPointer_CBaseEntity);
    if (g_hDH_HandleJoinTeam != null
        && DHookSetFromConf(g_hDH_HandleJoinTeam, hConf, SDKConf_Signature, "CTerrorPlayer::HandleCommand_JoinTeam"))
    {
        DHookAddParam(g_hDH_HandleJoinTeam, HookParamType_Int);
        DHookAddParam(g_hDH_HandleJoinTeam, HookParamType_Int);
        DHookAddParam(g_hDH_HandleJoinTeam, HookParamType_Bool);
        if (!DHookEnableDetour(g_hDH_HandleJoinTeam, false, Hook_HandleJoinTeam_Pre))
            LogError("DHookEnableDetour(HandleCommand_JoinTeam, Pre) failed");
    }
    else
    {
        LogError("Failed to create HandleCommand_JoinTeam detour");
        g_hDH_HandleJoinTeam = null;
    }

    // ---- Map change entry: set the "next map is a transition" pre-marker before the old map ends ----
    g_hDH_ChangeLevelNow = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_Address);
    if (g_hDH_ChangeLevelNow != null
        && DHookSetFromConf(g_hDH_ChangeLevelNow, hConf, SDKConf_Signature, "InfoChangelevel::ChangeLevelNow"))
    {
        DHookEnableDetour(g_hDH_ChangeLevelNow, true, Hook_ChangeLevelNow_Post);
    }
    else
    {
        LogError("Failed to create InfoChangelevel::ChangeLevelNow detour");
        g_hDH_ChangeLevelNow = null;
    }

    // ---- Closet rescue cabinet: exact Pre point for InputRescue ----
    StartPrepSDKCall(SDKCall_Entity);
    if (PrepSDKCall_SetFromConf(hConf, SDKConf_Signature, "CSurvivorRescue::GetSurvivor"))
    {
        PrepSDKCall_SetReturnInfo(SDKType_CBaseEntity, SDKPass_Pointer);
        g_hSDK_GetRescueSurvivor = EndPrepSDKCall();
    }
    if (g_hSDK_GetRescueSurvivor == null)
        LogError("Failed to create CSurvivorRescue::GetSurvivor SDKCall");

    g_hDH_InputRescue = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Int, ThisPointer_CBaseEntity);
    if (g_hDH_InputRescue != null
        && DHookSetFromConf(g_hDH_InputRescue, hConf, SDKConf_Signature, "CSurvivorRescue::InputRescue"))
    {
        DHookAddParam(g_hDH_InputRescue, HookParamType_Int);
        if (!DHookEnableDetour(g_hDH_InputRescue, false, Hook_InputRescue_Pre))
            LogError("DHookEnableDetour(InputRescue, Pre) failed");
        if (!DHookEnableDetour(g_hDH_InputRescue, true, Hook_InputRescue_Post))
            LogError("DHookEnableDetour(InputRescue, Post) failed");
    }
    else
    {
        LogError("Failed to create CSurvivorRescue::InputRescue detour");
        g_hDH_InputRescue = null;
    }

    // ---- KeyValues read: diagnose the character/model stored in ptr ----
    StartPrepSDKCall(SDKCall_Raw);
    if (PrepSDKCall_SetFromConf(hConf, SDKConf_Signature, "KeyValues::GetString"))
    {
        PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
        PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
        PrepSDKCall_SetReturnInfo(SDKType_String, SDKPass_Pointer);
        g_hSDK_KeyValues_GetString = EndPrepSDKCall();
    }

    // ---- Previous level save restore: PlayerSaveData::Restore ----
    g_hDH_SaveDataRestore = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_Address);
    if (g_hDH_SaveDataRestore != null
        && DHookSetFromConf(g_hDH_SaveDataRestore, hConf, SDKConf_Signature, "PlayerSaveData::Restore"))
    {
        DHookAddParam(g_hDH_SaveDataRestore, HookParamType_CBaseEntity);
        if (!DHookEnableDetour(g_hDH_SaveDataRestore, false, Hook_SaveDataRestore_Pre))
            LogError("DHookEnableDetour(PlayerSaveData::Restore, Pre) failed");
        if (!DHookEnableDetour(g_hDH_SaveDataRestore, true, Hook_SaveDataRestore_Post))
            LogError("DHookEnableDetour(PlayerSaveData::Restore, Post) failed");
    }
    else
    {
        LogError("Failed to create PlayerSaveData::Restore detour");
        g_hDH_SaveDataRestore = null;
    }

    // ---- Admin revive / RoundRespawn diagnostics ----
    g_hDH_RoundRespawn = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_RoundRespawn != null
        && DHookSetFromConf(g_hDH_RoundRespawn, hConf, SDKConf_Signature, "CTerrorPlayer::RoundRespawn"))
    {
        DHookEnableDetour(g_hDH_RoundRespawn, false, Hook_RoundRespawn_Pre);
        DHookEnableDetour(g_hDH_RoundRespawn, true, Hook_RoundRespawn_Post);
    }
    else
    {
        LogError("Failed to create CTerrorPlayer::RoundRespawn detour");
        g_hDH_RoundRespawn = null;
    }

    // ---- Transition: placeholder Bot created → enter transition; idle Bot created → leave transition ----
    g_hDH_TransitionStart = DHookCreateDetour(Address_Null, CallConv_CDECL, ReturnType_Void, ThisPointer_Ignore);
    if (g_hDH_TransitionStart != null
        && DHookSetFromConf(g_hDH_TransitionStart, hConf, SDKConf_Signature, "CreateInfoTransitioningPlayers"))
    {
        DHookEnableDetour(g_hDH_TransitionStart, true, Hook_TransitionStart_Post);
    }
    else
    {
        LogError("Failed to create CreateInfoTransitioningPlayers detour");
        g_hDH_TransitionStart = null;
    }

    g_hDH_TransitionEnd = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_Ignore);
    if (g_hDH_TransitionEnd != null
        && DHookSetFromConf(g_hDH_TransitionEnd, hConf, SDKConf_Signature, "CDirectorSessionManager::FillRemainingSurvivorTeamSlotsWithBots"))
    {
        DHookEnableDetour(g_hDH_TransitionEnd, true, Hook_TransitionEnd_Post);
    }
    else
    {
        LogError("Failed to create FillRemainingSurvivorTeamSlotsWithBots detour");
        g_hDH_TransitionEnd = null;
    }

    g_hDH_TransitionRestore = DHookCreateDetour(Address_Null, CallConv_CDECL, ReturnType_Void, ThisPointer_Ignore);
    if (g_hDH_TransitionRestore != null
        && DHookSetFromConf(g_hDH_TransitionRestore, hConf, SDKConf_Signature, "RestoreTransitionedSurvivorBots"))
    {
        DHookEnableDetour(g_hDH_TransitionRestore, false, Hook_TransitionRestore_Pre);
        DHookEnableDetour(g_hDH_TransitionRestore, true, Hook_TransitionRestore_Post);
    }
    else
    {
        LogError("Failed to create RestoreTransitionedSurvivorBots detour");
        g_hDH_TransitionRestore = null;
    }

    // ---- Revive: normal get-up / defibrillator ----
    g_hDH_OnRevived = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_OnRevived != null
        && DHookSetFromConf(g_hDH_OnRevived, hConf, SDKConf_Signature, "CTerrorPlayer::OnRevived"))
    {
        DHookEnableDetour(g_hDH_OnRevived, false, Hook_OnRevived_Pre);
    }
    else
    {
        LogError("Failed to create CTerrorPlayer::OnRevived detour");
        g_hDH_OnRevived = null;
    }

    g_hDH_OnRevivedByDefib = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_OnRevivedByDefib != null
        && DHookSetFromConf(g_hDH_OnRevivedByDefib, hConf, SDKConf_Signature, "CTerrorPlayer::OnRevivedByDefibrillator"))
    {
        DHookAddParam(g_hDH_OnRevivedByDefib, HookParamType_CBaseEntity);
        DHookAddParam(g_hDH_OnRevivedByDefib, HookParamType_CBaseEntity);
        DHookEnableDetour(g_hDH_OnRevivedByDefib, false, Hook_OnRevivedByDefib_Pre);
    }
    else
    {
        LogError("Failed to create OnRevivedByDefibrillator detour");
        g_hDH_OnRevivedByDefib = null;
    }

    DebugPrint("[IdentityManager] base detours ready: SetCharacter / ReplaceWithBot / TakeOverBot / JoinTeam / Transition / Revive");
    delete hConf;
}

// ============================================================================
//  Map character index pool detection (kept consistent with what the engine actually reads)
// ============================================================================
/**
 * Initialize the two SDKCalls needed to read the mission (survivor_set)
 */
void InitSetDetection(Handle hConf)
{
    StartPrepSDKCall(SDKCall_Static);
    if (PrepSDKCall_SetFromConf(hConf, SDKConf_Signature, "CTerrorGameRules::GetMissionInfo"))
    {
        PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
        g_hSDK_GetMissionInfo = EndPrepSDKCall();
    }
    else
    {
        LogError("Signature not found: CTerrorGameRules::GetMissionInfo");
    }

    StartPrepSDKCall(SDKCall_Raw);
    if (PrepSDKCall_SetFromConf(hConf, SDKConf_Signature, "KeyValues::GetInt"))
    {
        PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
        PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
        PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
        g_hSDK_KeyValues_GetInt = EndPrepSDKCall();
    }
    else
    {
        LogError("Signature not found: KeyValues::GetInt");
    }
}

/**
 * Read the survivor_set the engine is "currently actually using"
 *
 * ★ Each call re-reads the value; no cross-time cache:
 *   · Engine return value already observed → use the observed value (any plugin that rewrites it will be observed by us)
 *   · Not observed yet                    → fall back to the survivor_set in the map mission
 *
 * Returns: 1 = L4D1 (0-3 = Bill/Zoey/Louis/Francis)
 *          2 = L4D2 (0-7 = Nick...Louis)
 */
int GetSurvivorSetNow()
{
    // ★ Directly bound to the toggle cvar of l4d2_survivor_set_manager:
    //   On = the engine is forced to use the L4D2 index pool (0-7)
    ConVar cvar = FindConVar("Identity_of_l4d2_in_l4d1_map");
    if (cvar != null && cvar.BoolValue)
        return 2;

    // When off, follow the map mission's original survivor_set
    int mapSet = ReadMissionSurvivorSet();
    return (mapSet == 1) ? 1 : 2;
}

/**
 * Print the current index pool once (only when debug is enabled)
 */
void LogMapSetOnce()
{
    if (!DebugOn())
        return;

    int    set  = GetSurvivorSetNow();

    ConVar cvar = FindConVar("Identity_of_l4d2_in_l4d1_map");
    char   source[48];
    if (cvar != null && cvar.BoolValue)
        strcopy(source, sizeof(source), "cvar=1 (forced L4D2)");
    else
        FormatEx(source, sizeof(source), "mission survivor_set=%d", ReadMissionSurvivorSet());

    if (set == 1)
        DebugPrint("[IdentityFix] character index pool=L4D1 (0=Bill 1=Zoey 2=Louis 3=Francis) source=%s", source);
    else
        DebugPrint("[IdentityFix] character index pool=L4D2 (0=Nick 1=Rochelle 2=Coach 3=Ellis 4=Bill 5=Zoey 6=Francis 7=Louis) source=%s", source);
}

/**
 * Read the original survivor_set in the map mission (L4D1=1, L4D2=2)
 */
int ReadMissionSurvivorSet()
{
    if (g_hSDK_GetMissionInfo == null || g_hSDK_KeyValues_GetInt == null)
        return 2;

    Address pMissionInfo = SDKCall(g_hSDK_GetMissionInfo);
    if (pMissionInfo == Address_Null)
        return 2;

    return SDKCall(g_hSDK_KeyValues_GetInt, pMissionInfo, "survivor_set", 2);
}

/**
 * Register a model as a "pending injection model"
 *
 * Purpose: models recorded by jointeam3, plus other cases that need a one-shot injection.
 * Clear by PopCtx (or the safe window) after the handover/spawn ends.
 */
void ClearContextPendingModel(int character, int owner)
{
    if (character < 0 || character >= CHAR_COUNT)
        return;
    if (g_iPendingTick[character] < 0)
        return;
    if (owner > 0 && g_iPendingOwner[character] != 0 && g_iPendingOwner[character] != owner)
        return;

    if (DebugOn())
    {
        char name[32];
        CharNameForIndex(character, name, sizeof(name));
        DebugPrint("[IdentityManager] context end cleanup pending: character=%d(%s) owner=%d",
                      character, name, g_iPendingOwner[character]);
    }
    g_sPendingModel[character][0] = '\0';
    g_iPendingTick[character]     = -1;
    g_iPendingOwner[character]    = 0;
}

void ClearPendingModelsForOwner(int owner)
{
    if (owner <= 0)
        return;
    for (int c = 0; c < CHAR_COUNT; c++)
    {
        if (g_iPendingTick[c] < 0)
            continue;
        if (g_iPendingOwner[c] != owner && g_iPendingOwner[c] != 0)
            continue;

        if (DebugOn())
        {
            char name[32];
            CharNameForIndex(c, name, sizeof(name));
            DebugPrint("[IdentityManager] ptr restore cleanup pending: character=%d(%s) owner=%d",
                          c, name, g_iPendingOwner[c]);
        }
        g_sPendingModel[c][0] = '\0';
        g_iPendingTick[c]     = -1;
        g_iPendingOwner[c]    = 0;
    }
}

void CleanupExpiredPendingModels()
{
    int tick = GetGameTickCount();
    for (int c = 0; c < CHAR_COUNT; c++)
    {
        if (g_iPendingTick[c] < 0)
            continue;
        int age = tick - g_iPendingTick[c];
        if (age <= PENDING_SAFE_TICKS)
            continue;

        if (DebugOn())
        {
            char name[32];
            CharNameForIndex(c, name, sizeof(name));
            DebugPrint("[IdentityManager] cleanup expired pending injection model: character=%d(%s) tick age=%d owner=%d",
                          c, name, age, g_iPendingOwner[c]);
        }
        g_sPendingModel[c][0] = '\0';
        g_iPendingTick[c]     = -1;
        g_iPendingOwner[c]    = 0;
    }
}

void SeedPendingModel(int character, const char[] model)
{
    if (character < 0 || character >= CHAR_COUNT)
        return;

    if (model[0] == '\0')
        return;

    if (StrContains(model, "models/infected/", false) != -1)
        return;

    strcopy(g_sPendingModel[character], sizeof(g_sPendingModel[]), model);
    g_iPendingTick[character]  = GetGameTickCount();
    g_iPendingOwner[character] = 0;
}

/**
 * Get the character name by the "current index pool"
 */
void CharNameForIndex(int index, char[] buf, int maxlen)
{
    static const char set1[CHAR_COUNT][] = {
        "Bill", "Zoey", "Louis", "Francis", "Bill", "Zoey", "Francis", "Louis"
    };
    static const char set2[CHAR_COUNT][] = {
        "Nick", "Rochelle", "Coach", "Ellis", "Bill", "Zoey", "Francis", "Louis"
    };

    if (index < 0 || index >= CHAR_COUNT)
    {
        strcopy(buf, maxlen, "?");
        return;
    }

    strcopy(buf, maxlen, (GetSurvivorSetNow() == 1) ? set1[index] : set2[index]);
}

/**
 * Get the default character model by the "current index pool"
 */
void DefaultModelForIndex(int index, char[] buf, int maxlen)
{
    static const char set1[CHAR_COUNT][] = {
        "models/survivors/survivor_namvet.mdl",
        "models/survivors/survivor_teenangst.mdl",
        "models/survivors/survivor_manager.mdl",
        "models/survivors/survivor_biker.mdl",
        "models/survivors/survivor_namvet.mdl",
        "models/survivors/survivor_teenangst.mdl",
        "models/survivors/survivor_biker.mdl",
        "models/survivors/survivor_manager.mdl"
    };

    if (index < 0 || index >= CHAR_COUNT)
    {
        buf[0] = '\0';
        return;
    }

    if (GetSurvivorSetNow() == 1)
        strcopy(buf, maxlen, set1[index]);
    else
        strcopy(buf, maxlen, g_sCharModels[index]);
}

// ============================================================================
//  Scope stack
// ============================================================================
// Injection log dedup: records the "injection target character" already printed last time.
// Within the same spawn flow the engine calls SetCharacter several times in a row (each time resetting the character to its default),
// so the injection itself must run every time; the log only needs to print once, otherwise the console gets spammed.
int  g_iLoggedInject[MAXPLAYERS + 1] = { -1, ... };

void PushCtx(int source, int character, int kind)
{
    if (g_iCtxDepth >= CTX_MAX)
    {
        // In extreme cases the stack overflows; reset it entirely to avoid leftovers
        LogError("Scope stack overflow, already reset (this is abnormal, please report)");
        g_iCtxDepth = 0;
    }

    g_iCtxSource[g_iCtxDepth]      = source;
    g_iCtxChar[g_iCtxDepth]        = character;
    g_iCtxKind[g_iCtxDepth]        = kind;
    g_iCtxPendingChar[g_iCtxDepth] = g_iCapturedChar;
    g_iCtxDepth++;

    g_iCapturedChar = -1;
}

void PopCtx()
{
    if (g_iCtxDepth > 0)
    {
        g_iCtxDepth--;

        // ★ Handover over: drop this pending injection record (one-shot semantics)
        int pending = g_iCtxPendingChar[g_iCtxDepth];
        if (pending >= 0 && pending < CHAR_COUNT)
        {
            g_sPendingModel[pending][0] = '\0';
            g_iPendingTick[pending]     = -1;
            g_iPendingOwner[pending]    = 0;
        }

        g_iCtxPendingChar[g_iCtxDepth] = -1;
        g_iCtxSource[g_iCtxDepth]      = 0;
        g_iCtxChar[g_iCtxDepth]        = -1;
        g_iCtxKind[g_iCtxDepth]        = CTX_NONE;
    }

    // Whole spawn flow over (stack empty): clear the log dedup table so the next spawn prints again
    if (g_iCtxDepth == 0)
    {
        for (int i = 0; i <= MaxClients; i++)
        {
            g_iLoggedInject[i]   = -1;
            g_iLoggedNoChange[i] = -1;
        }
    }
}

/**
 * Record the real model currently used by an entity's character (reused later during handover)
 *
 * Only recorded when the character is valid, the entity is present, and the model is non-empty;
 * this way custom model plugins, L4D1 sets and similar setups keep their original appearance.
 */
void CaptureLiveModel(int ent)
{
    if (ent < 1 || ent > MaxClients || !IsClientInGame(ent))
        return;

    // ★ Must be on the survivor team.
    //   After a player joins the infected, m_survivorCharacter still holds the old character index (e.g. 4 = Bill),
    //   but the model has already been swapped to an infected model (models/infected/hunter.mdl).
    //   Without this guard, the infected model would be recorded onto the survivor character, causing the next survivor
    //   with that character to end up with the Hunter appearance.
    if (GetClientTeam(ent) != 2)
        return;

    int character = GetEntProp(ent, Prop_Send, "m_survivorCharacter");
    if (character < 0 || character >= CHAR_COUNT)
        return;

    char model[128];
    GetClientModel(ent, model, sizeof(model));
    if (model[0] == '\0')
        return;

    // ★ Second line of defense: never accept models from the infected model directory
    if (StrContains(model, "models/infected/", false) != -1)
    {
        if (DebugOn())
            DebugPrint("[IdentityFix] Ignoring infected model (not cached per character): character=%d model=%s",
                          character, model);
        return;
    }

    strcopy(g_sPendingModel[character], sizeof(g_sPendingModel[]), model);
    g_iPendingTick[character]  = GetGameTickCount();
    g_iPendingOwner[character] = 0;    // ★ A new record must reset the owner
    g_iCapturedChar            = character;

    if (DebugOn())
    {
        char name[32];
        CharNameForIndex(character, name, sizeof(name));
        DebugPrint("[IdentityFix] Recorded pending model: character=%d(%s) model=%s (valid until handoff ends)",
                      character, name, model);
    }
}

// ============================================================================
//  Transition / respawn boundaries
// ============================================================================
public MRESReturn Hook_InputRescue_Pre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    g_bInputRescue  = true;
    g_iRescueTarget = 0;

    if (pThis > 0 && pThis <= 2048)
    {
        int target = -1;

        // Linux: prefer the CSurvivorRescue::GetSurvivor SDKCall.
        // Windows: when that function has no symbol/signature, fall back to the network property m_survivor.
        if (g_hSDK_GetRescueSurvivor != null)
            target = SDKCall(g_hSDK_GetRescueSurvivor, pThis);

        if (target < 1 || target > MaxClients)
            target = GetEntPropEnt(pThis, Prop_Send, "m_survivor");

        if (target >= 1 && target <= MaxClients && IsClientInGame(target))
        {
            g_iRescueTarget = target;
            int c           = GetEntProp(target, Prop_Send, "m_survivorCharacter");
            if (c >= 0 && c < CHAR_COUNT)
            {
                g_iRescueChar[target]     = c;
                g_sRescueModel[target][0] = '\0';
                char model[128];
                GetClientModel(target, model, sizeof(model));
                if (model[0] != '\0' && StrContains(model, "models/infected/", false) == -1)
                    strcopy(g_sRescueModel[target], sizeof(g_sRescueModel[]), model);
            }

            DebugPrint("[IdentityManager] InputRescue Pre: rescueEnt=%d target=%d alive=%d char=%d model=%s",
                          pThis, target, IsPlayerAlive(target), g_iRescueChar[target], g_sRescueModel[target]);
        }
    }
    return MRES_Ignored;
}

public MRESReturn Hook_InputRescue_Post(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    DebugPrint("[IdentityManager] InputRescue Post: rescueEnt=%d target=%d", pThis, g_iRescueTarget);
    if (g_iRescueTarget > 0 && g_iRescueTarget <= MaxClients)
        ClearContextPendingModel(g_iRescueChar[g_iRescueTarget], g_iRescueTarget);
    RequestFrame(Frame_ClearInputRescue, g_iRescueTarget);
    g_bInputRescue = false;
    return MRES_Ignored;
}

public void Frame_ClearInputRescue(int target)
{
    if (target > 0 && target <= MaxClients)
    {
        ClearContextPendingModel(g_iRescueChar[target], target);
        g_iRescueTarget           = 0;
        g_iRescueChar[target]     = -1;
        g_sRescueModel[target][0] = '\0';
    }
}

public MRESReturn Hook_SaveDataRestore_Pre(Address pThis, DHookParam hParams)
{
    int player = hParams.Get(1);
    if (player < 1 || player > MaxClients || !IsClientInGame(player))
        return MRES_Ignored;

    Address save                  = LoadFromAddress(pThis, NumberType_Int32);
    g_bSaveDataRestore[player]    = true;
    g_bPtrHandoff[player]         = false;
    g_iPtrHandoffChar[player]     = -1;
    g_sPtrHandoffModel[player][0] = '\0';

    // ptr is the authoritative identity source: cancel any new-spawn decision/handoff record already made earlier.
    ReleaseNewChar(player);
    g_bNeedModel[player] = false;
    ClearPendingModelsForOwner(player);
    g_iSavedChar[player]     = -1;
    g_sSavedModel[player][0] = '\0';
    g_iSavedTick[player]     = 0;

    char savedModel[128];
    savedModel[0] = '\0';
    int savedChar = -1;
    if (save != Address_Null)
    {
        if (g_hSDK_KeyValues_GetInt != null)
            savedChar = SDKCall(g_hSDK_KeyValues_GetInt, save, "character", -1);
        if (g_hSDK_KeyValues_GetString != null)
            SDKCall(g_hSDK_KeyValues_GetString, save, savedModel, sizeof(savedModel), "ModelName", "");
    }

    DebugPrint("[IdentityManager] PlayerSaveData::Restore Pre: player=%d ptr=%d current char=%d ptr.char=%d ptr.model=%s",
                  player, view_as<int>(save),
                  GetEntProp(player, Prop_Send, "m_survivorCharacter"),
                  savedChar, savedModel);
    return MRES_Ignored;
}

public MRESReturn Hook_SaveDataRestore_Post(Address pThis, DHookParam hParams)
{
    int player = hParams.Get(1);
    if (player >= 1 && player <= MaxClients)
    {
        char postModel[128];
        GetClientModel(player, postModel, sizeof(postModel));
        DebugPrint("[IdentityManager] PlayerSaveData::Restore Post: player=%d current char=%d current model=%s",
                      player, GetEntProp(player, Prop_Send, "m_survivorCharacter"), postModel);

        // GetClientUserId can be 0 for fake clients / Bots. Scheduling by userid
        // would then never find the client, leaving g_bSaveDataRestore true forever.
        RequestFrame(Frame_ClearSaveDataRestore, player);
    }
    return MRES_Ignored;
}

public void Frame_ClearSaveDataRestore(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client))
        return;

    g_bSaveDataRestore[client]    = false;
    g_bPtrHandoff[client]         = false;
    g_iPtrHandoffChar[client]     = -1;
    g_sPtrHandoffModel[client][0] = '\0';

    if (DebugOn())
        DebugPrint("[IdentityManager] ptr clear: ent=%d", client);
}

public MRESReturn Hook_RoundRespawn_Pre(int pThis, DHookParam hParams)
{
    g_bInRoundRespawn = true;

    if (pThis >= 1 && pThis <= MaxClients && IsClientInGame(pThis)
        && GetClientTeam(pThis) == 2)
    {
        int c = GetEntProp(pThis, Prop_Send, "m_survivorCharacter");
        if (c >= 0 && c < CHAR_COUNT)
        {
            g_iRoundRespawnChar[pThis]     = c;
            g_sRoundRespawnModel[pThis][0] = '\0';
            char model[128];
            GetClientModel(pThis, model, sizeof(model));
            if (model[0] != '\0' && StrContains(model, "models/infected/", false) == -1)
                strcopy(g_sRoundRespawnModel[pThis], sizeof(g_sRoundRespawnModel[]), model);

            DebugPrint("[IdentityManager] RoundRespawn Pre: ent=%d saved identity=%d(%s) model=%s",
                          pThis, c, g_sCharNames[c], g_sRoundRespawnModel[pThis]);
        }
    }
    return MRES_Ignored;
}

public MRESReturn Hook_RoundRespawn_Post(int pThis, DHookParam hParams)
{
    DebugPrint("[IdentityManager] RoundRespawn Post: ent=%d", pThis);
    ClearContextPendingModel(g_iRoundRespawnChar[pThis], pThis);
    g_bInRoundRespawn = false;
    RequestFrame(Frame_ClearRoundRespawn, pThis);
    return MRES_Ignored;
}

public void Frame_ClearRoundRespawn(int target)
{
    if (target > 0 && target <= MaxClients)
    {
        ClearContextPendingModel(g_iRoundRespawnChar[target], target);
        g_iRoundRespawnChar[target]     = -1;
        g_sRoundRespawnModel[target][0] = '\0';
    }
}

public MRESReturn Hook_ChangeLevelNow_Post()
{
    g_bPendingTransition = true;
    DebugPrint("[IdentityManager] Transition pre-mark: InfoChangelevel::ChangeLevelNow");
    return MRES_Ignored;
}

public MRESReturn Hook_TransitionStart_Post()
{
    // Without l4d2_transition_wrest_fix, the engine may call
    // CreateInfoTransitioningPlayers only after Restore completes; IsInTransition is still 1 then,
    // so it must not be treated as a new transition, or we get stuck in transition forever.
    if (g_bTransitionCompleted)
    {
        if (DebugOn())
            DebugPrint("[IdentityManager] Transition already completed, ignoring late CreateInfoTransitioningPlayers");
        return MRES_Ignored;
    }

    if (DebugOn())
        DebugPrint("[IdentityManager] Transition check: CreateInfo IsInTransition=%d", IsInTransition());

    if (!IsInTransition())
        return MRES_Ignored;
    if (!g_bInTransition)
    {
        g_bInTransition = true;
        DebugPrint("[IdentityManager] Transition entered: CreateInfoTransitioningPlayers");
    }
    return MRES_Ignored;
}

public MRESReturn Hook_TransitionEnd_Post()
{
    if (g_bInTransition)
    {
        g_bInTransition = false;
        g_bTransitionCompleted = true;
        DebugPrint("[IdentityManager] Transition exited: FillRemainingSurvivorTeamSlotsWithBots");
    }
    return MRES_Ignored;
}

public MRESReturn Hook_TransitionRestore_Pre()
{
    if (g_bTransitionCompleted)
        return MRES_Ignored;

    if (DebugOn())
        DebugPrint("[IdentityManager] Transition check: Restore IsInTransition=%d", IsInTransition());

    if (!IsInTransition())
        return MRES_Ignored;
    if (!g_bInTransition)
    {
        g_bInTransition = true;
        DebugPrint("[IdentityManager] Transition entered: RestoreTransitionedSurvivorBots");
    }
    else
    {
        DebugPrint("[IdentityManager] Transition restore stage: RestoreTransitionedSurvivorBots");
    }
    return MRES_Ignored;
}

public MRESReturn Hook_TransitionRestore_Post()
{
    if (g_bInTransition)
    {
        g_bInTransition = false;
        g_bTransitionCompleted = true;
        DebugPrint("[IdentityManager] Transition exited: RestoreTransitionedSurvivorBots");
    }
    return MRES_Ignored;
}

public MRESReturn Hook_OnRevived_Pre(int pThis, DHookParam hParams)
{
    if (!Enabled() || pThis < 1 || pThis > MaxClients)
        return MRES_Ignored;

    CleanupExpiredPendingModels();

    // A normal incapped-standup is only a state change; no player/spawn is recreated.
    // g_bReviveSkip must never be set here, or it will pollute the next real spawn.
    DebugPrint("[IdentityManager] Normal revive: ent=%d no player spawn, identity skip not set", pThis);
    return MRES_Ignored;
}

public MRESReturn Hook_OnRevivedByDefib_Pre(int pThis, DHookParam hParams)
{
    if (!Enabled() || pThis < 1 || pThis > MaxClients)
        return MRES_Ignored;

    CleanupExpiredPendingModels();
    g_bReviveSkip[pThis] = true;
    DebugPrint("[IdentityManager] Defib revive: ent=%d, skip the next identity change", pThis);
    return MRES_Ignored;
}

// ============================================================================
//  ReplaceWithBot: player idles → bot inherits the player's identity
// ============================================================================
public MRESReturn Hook_ReplaceWithBot_Pre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (!Enabled() || pThis < 1 || pThis > MaxClients || !IsClientInGame(pThis))
    {
        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    // ★ Only handle real human players.
    //   ReplaceWithBot is also triggered on the bot itself (a side effect of the engine's internal flow);
    //   at that point the bot's m_survivorCharacter is often a valid value, and if it were recorded as
    //   "the identity the next newly spawned survivor should use", it would make unrelated survivors
    //   created later turn into the same character (duplicate characters).
    if (IsFakeClient(pThis))
    {
        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    // ★ This plugin only manages survivor identity and models: never interfere with the infected.
    //   After a player joins the infected, m_survivorCharacter still holds the old value; recording it here
    //   would treat "the character index carried by the infected" as the identity the next survivor should reuse.
    if (GetClientTeam(pThis) != 2)
    {
        if (DebugOn())
            DebugPrint("[IdentityFix] ReplaceWithBot: client=%d not on the survivor team (team=%d), ignoring",
                          pThis, GetClientTeam(pThis));

        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    // ★ Only record on a top-level call.
    //
    //   TakeOverBot's own flow triggers ReplaceWithBot again internally (a nested call).
    //   At that moment the player's m_survivorCharacter is still the "previous identity" (e.g. Nick before idling),
    //   not the identity of this takeover target (e.g. Rochelle). Recording it as
    //   "the identity the next newly spawned survivor should use" would pollute unrelated survivors created later.
    if (g_iCtxDepth > 0)
    {
        if (DebugOn())
            DebugPrint("[IdentityFix] ReplaceWithBot: client=%d nested call (stack depth=%d), not recording",
                          pThis, g_iCtxDepth);

        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    int character = GetEntProp(pThis, Prop_Send, "m_survivorCharacter");

    // Invalid character (8 = unspecified) or the initiator is a bot (bots take this path too, a side effect), do not record
    if (character < 0 || character >= CHAR_COUNT)
    {
        if (DebugOn())
            DebugPrint("[IdentityFix] ReplaceWithBot: client=%d invalid character (%d), not recording", pThis, character);

        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    // ★ Record the player's real model before handoff so the taking-over bot reuses it
    CaptureLiveModel(pThis);

    PushCtx(pThis, character, CTX_BOT_ONLY);

    if (DebugOn())
    {
        char name[32];
        CharNameForIndex(character, name, sizeof(name));
        DebugPrint("[IdentityFix] ReplaceWithBot: client=%d identity=%d(%s) → the new bot will use this identity",
                      pThis, character, name);
    }

    return MRES_Ignored;
}

public MRESReturn Hook_ReplaceWithBot_Post(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    PopCtx();
    return MRES_Ignored;
}

// ============================================================================
//  ChangeTeam: the inline ReplaceWithBot entry point on Windows
// ============================================================================
public MRESReturn Hook_ChangeTeam_Pre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (!Enabled())
        return MRES_Ignored;

    if (pThis < 1 || pThis > MaxClients || !IsClientInGame(pThis))
    {
        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    int targetTeam = hParams.Get(1);
    int oldTeam    = GetClientTeam(pThis);

    g_bSkipCTChangeTeamCtx[pThis] = false;

    // Direct survivor join: mark it and do not PushCtx. Otherwise SetCharacter
    // runs inside CTX_NONE and is silently skipped.
    if (!IsFakeClient(pThis) && targetTeam == 2 && oldTeam != 2)
    {
        g_bDirectJoinPending[pThis]   = true;
        g_bSkipCTChangeTeamCtx[pThis] = true;
        return MRES_Ignored;
    }

    // Fake clients do not record identity here and must not PushCtx.
    // Windows NextBotCreatePlayerBot enters TakeOverBot / ChangeTeam as a fake client;
    // an unpaired PushCtx would permanently raise g_iCtxDepth and make later
    // SetCharacter calls silently return at CTX_NONE.
    if (IsFakeClient(pThis))
        return MRES_Ignored;

    if (oldTeam != 2 || g_iCtxDepth > 0)
    {
        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    if (targetTeam == 2)
    {
        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    // jointeam3 is already recorded by HandleCommand_JoinTeam, so avoid duplicates.
    if (g_iSavedChar[pThis] >= 0)
    {
        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    int character = GetEntProp(pThis, Prop_Send, "m_survivorCharacter");
    if (character < 0 || character >= CHAR_COUNT)
    {
        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    CaptureLiveModel(pThis);
    PushCtx(pThis, character, CTX_BOT_ONLY);

    if (DebugOn())
    {
        char name[32];
        CharNameForIndex(character, name, sizeof(name));
        DebugPrint("[IdentityManager] ChangeTeam(Windows): client=%d team=%d identity=%d(%s) → the new bot will use this identity",
                      pThis, targetTeam, character, name);
    }
    return MRES_Ignored;
}

public MRESReturn Hook_ChangeTeam_Post(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    // Matches the direct-join Pre branch: no PushCtx was performed.
    if (pThis >= 1 && pThis <= MaxClients && g_bSkipCTChangeTeamCtx[pThis])
    {
        g_bSkipCTChangeTeamCtx[pThis] = false;
        return MRES_Ignored;
    }

    // Matches the fake-client branch in Pre: no PushCtx was performed.
    if (pThis >= 1 && pThis <= MaxClients && IsFakeClient(pThis))
        return MRES_Ignored;

    PopCtx();
    return MRES_Ignored;
}

/**
 * Queue a next-frame identity check after a Windows CCSPlayer::ChangeTeam.
 * The actual decision is made in Frame_ApplyIdentityAssignment.
 */
void QueueIdentityAssignment(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client))
        return;

    if (g_bIdentityAssignQueued[client])
        return;

    g_bIdentityAssignQueued[client] = true;
    RequestFrame(Frame_ApplyIdentityAssignment, GetClientUserId(client));
}

/**
 * All team changes eventually enter CCSPlayer::ChangeTeam.
 * All_round's DynamicDetour may prevent this plugin's Post from running,
 * so queue directly from Pre instead.
 */
public MRESReturn Hook_CCSChangeTeam_Pre(int pThis, DHookParam hParams)
{
    if (!Enabled() || pThis < 1 || pThis > MaxClients || !IsClientInGame(pThis))
        return MRES_Ignored;

    int targetTeam = hParams.Get(1);
    int oldTeam    = GetClientTeam(pThis);

    if (targetTeam == 2 && (oldTeam != 2 || IsFakeClient(pThis)))
    {
        if (oldTeam != 2)
            g_bDirectJoinPending[pThis] = true;

        if (DebugOn())
            DebugPrint("[IdentityFix] CCSChangeTeam: client=%d old=%d target=%d fake=%d",
                          pThis, oldTeam, targetTeam, IsFakeClient(pThis) ? 1 : 0);

        QueueIdentityAssignment(pThis);
    }

    return MRES_Ignored;
}

public void Frame_ApplyIdentityAssignment(int userid)
{
    int client = GetClientOfUserId(userid);
    if (client < 1 || client > MaxClients)
        return;

    g_bIdentityAssignQueued[client] = false;
    g_bDirectJoinPending[client]    = false;
    g_bSkipCTChangeTeamCtx[client]  = false;

    if (DebugOn())
        DebugPrint("[IdentityFix] Frame_ApplyIdentityAssignment: ent=%d team=%d newChar=%d engine=%d fake=%d",
                      client, GetClientTeam(client), g_iNewChar[client],
                      g_bEngineIdentitySet[client] ? 1 : 0, IsFakeClient(client) ? 1 : 0);

    if (!Enabled() || !IsClientInGame(client) || GetClientTeam(client) != 2)
        return;

    // The engine already entered the SetCharacter spawn path: do not overwrite.
    if (g_iNewChar[client] >= 0 || g_bEngineIdentitySet[client])
        return;

    // Transition / restore / revive own their identity handling.
    if (g_bSaveDataRestore[client] || g_bPtrHandoff[client])
        return;
    if (g_bInRoundRespawn || g_bReviveSkip[client] || g_bInputRescue)
        return;

    int chosen = LeastCharFor(client);
    if (chosen < 0 || chosen >= CHAR_COUNT)
        return;

    g_iNewChar[client]   = chosen;
    g_fNewCharAt[client] = GetGameTime();

    int engineChar = ToEngineChar(chosen);
    SetEntProp(client, Prop_Send, "m_survivorCharacter", engineChar, 2);

    char model[128];
    DefaultModelForIndex(chosen, model, sizeof(model));

    if (model[0] != '\0')
    {
        g_bInModelSet = true;
        if (!IsModelPrecached(model))
            PrecacheModel(model, true);
        SetEntityModel(client, model);
        g_bInModelSet = false;
    }

    RenameBotToCharacter(client, chosen);

    if (DebugOn())
    {
        char name[32];
        CharNameForIndex(chosen, name, sizeof(name));
        DebugPrint("[IdentityFix] ChangeTeamPost assigned a new survivor: ent=%d fake=%d least-duplicated character %d(%s)",
                      client, IsFakeClient(client) ? 1 : 0, chosen, name);
    }
}

// ============================================================================
//  TakeOverBot: player takes over a bot → player inherits the taken-over bot's identity
// ============================================================================
/**
 * Find the survivor bot "that is about to be taken over by this player".
 *
 * ★ Do not use m_hObserverTarget:
 *   While spectating, the player may be watching A, but the takeover actually gets B, chosen by the engine/plugin.
 *   Judging by the observer target would change the player to A's identity.
 *
 * ★ Reliable basis: SetHumanSpec(bot, client) runs before the takeover,
 *   which sets that bot's m_humanSpectatorUserID to this player's userid.
 *   So scan the survivor bots: whichever bot's m_humanSpectatorUserID equals this player
 *   is the target to be taken over this time.
 *
 * @return client index of the target bot; 0 if not found
 */
int FindTakeOverTargetBot(int client)
{
    int userid = GetClientUserId(client);
    if (userid <= 0)
        return 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == client)
            continue;

        if (!IsClientInGame(i) || !IsFakeClient(i) || GetClientTeam(i) != 2)
            continue;

        // Whether this bot has already been attached to this player
        if (GetEntProp(i, Prop_Send, "m_humanSpectatorUserID") == userid)
            return i;
    }

    return 0;
}

public MRESReturn Hook_TakeOverBot_Pre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (!Enabled())
        return MRES_Ignored;

    if (pThis < 1 || pThis > MaxClients || !IsClientInGame(pThis))
    {
        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    // Windows NextBotCreatePlayerBot makes fake clients enter TakeOverBot.
    // This is not a real player takeover; do not PushCtx here, otherwise an
    // unpaired Post would permanently raise the context stack and cause later
    // SetCharacter calls to be silently skipped at CTX_NONE.
    if (IsFakeClient(pThis))
        return MRES_Ignored;

    // Use the identity of "the bot about to be taken over" as the authority
    int target = FindTakeOverTargetBot(pThis);

    // ★ Record the bot's real model before takeover so the taking-over player reuses it
    if (target > 0)
        CaptureLiveModel(target);
    int character = -1;

    if (target > 0)
    {
        int tc = GetEntProp(target, Prop_Send, "m_survivorCharacter");
        if (tc >= 0 && tc < CHAR_COUNT)
            character = tc;
    }

    // If no target is found, don't interfere; leave it to the engine to avoid overwriting with the wrong identity
    if (character < 0)
    {
        // Spectators holding the left mouse button repeatedly trigger TakeOverBot, so throttle the log to every 3 seconds
        if (DebugOn() && GetGameTime() - g_fTakeOverLogAt[pThis] >= 3.0)
        {
            g_fTakeOverLogAt[pThis] = GetGameTime();
            DebugPrint("[IdentityFix] TakeOverBot: client=%d no taken-over Bot found, not injecting", pThis);
        }

        PushCtx(0, -1, CTX_NONE);
        return MRES_Ignored;
    }

    PushCtx(pThis, character, CTX_SOURCE_ONLY);

    // A takeover happened during ptr restore: this takeover identity must not be dropped, otherwise it falls back to the engine's default character.
    if (g_bSaveDataRestore[pThis])
    {
        g_bPtrHandoff[pThis]         = true;
        g_iPtrHandoffChar[pThis]     = character;
        g_sPtrHandoffModel[pThis][0] = '\0';
        if (target > 0)
        {
            char model[128];
            GetClientModel(target, model, sizeof(model));
            if (model[0] != '\0' && StrContains(model, "models/infected/", false) == -1)
                strcopy(g_sPtrHandoffModel[pThis], sizeof(g_sPtrHandoffModel[]), model);
        }
        DebugPrint("[IdentityManager] Bot taken over during ptr restore: ent=%d keeping takeover identity=%d(%s)",
                      pThis, character, g_sCharNames[character]);
    }

    if (DebugOn())
    {
        char name[32];
        CharNameForIndex(character, name, sizeof(name));
        DebugPrint("[IdentityFix] TakeOverBot: client=%d taking over target Bot=%d → player will use identity %d(%s)",
                      pThis, target, character, name);
    }

    return MRES_Ignored;
}

public MRESReturn Hook_TakeOverBot_Post(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    // Matches the fake-client branch in Pre: no PushCtx was performed.
    if (pThis >= 1 && pThis <= MaxClients && IsFakeClient(pThis))
        return MRES_Ignored;

    PopCtx();
    RepairInfectedModelOnSurvivor(pThis, "TakeOverBot_Post");
    return MRES_Ignored;
}

void RepairInfectedModelOnSurvivor(int client, const char[] reason)
{
    if (!Enabled() || g_bInModelSet || client < 1 || client > MaxClients || !IsClientInGame(client))
        return;
    if (GetClientTeam(client) != 2 || !IsPlayerAlive(client))
        return;

    char current[128];
    GetClientModel(client, current, sizeof(current));
    if (current[0] != '\0' && StrContains(current, "models/infected/", false) == -1)
        return;

    int character = GetEntProp(client, Prop_Send, "m_survivorCharacter");
    if (character < 0 || character >= CHAR_COUNT)
        character = 0;

    char wantModel[128];
    DefaultModelForIndex(character, wantModel, sizeof(wantModel));
    if (wantModel[0] == '\0')
        return;

    g_bInModelSet = true;
    PrecacheModel(wantModel, true);
    SetEntityModel(client, wantModel);
    g_bInModelSet = false;
    ResetRepairedModelActivity(client);

    if (DebugOn())
        DebugPrint("[IdentityFix] Repaired infected/empty model (%s): ent=%d char=%d %s -> %s",
                      reason, client, character, current, wantModel);
}

void ResetRepairedModelActivity(int client)
{
    if (GetFeatureStatus(FeatureType_Native, "PlayerAnimState.FromPlayer") == FeatureStatus_Available
        && GetFeatureStatus(FeatureType_Native, "PlayerAnimState.ResetMainActivity") == FeatureStatus_Available)
    {
        PlayerAnimState anim = PlayerAnimState.FromPlayer(client);
        if (anim != view_as<PlayerAnimState>(Address_Null))
            anim.ResetMainActivity();
    }
}

// ============================================================================
//  New survivor: least-duplicated character decision
// ============================================================================
/**
 * When a brand-new survivor spawns, decide the character by "fewest duplicates" and inject it.
 *
 * Trigger scope (★ brand-new spawns only):
 *   · Not within the scope of ReplaceWithBot / TakeOverBot / jointeam3 (ctx==0)
 *   · No pending jointeam3 record (handled earlier)
 *   · The player is currently on the survivor team
 *
 * Uses the same rules as l4d2_survivor_identity_setleast:
 *   Env 1  L4D2 map                              -> 0,1,2,3,4,5,6,7
 *   Env 2  L4D1 map (character pool unmodified)  -> 7,6,5,4,3,2,1,0
 *   Env 3  L4D1 map (character pool set to L4D2) -> 0,1,2,3,4,5,6,7
 *   l4d1_home=1 and the map is originally L4D1   -> 4,5,6,7,0,1,2,3
 */
bool DecideNewSurvivor(int client, DHookParam hParams)
{
    if (g_cvSetLeast == null || !g_cvSetLeast.BoolValue)
        return false;

    // First clean up timed-out/stale bindings so a failed spawn doesn't permanently occupy a character
    CleanupNewCharBindings();

    if (g_iNewChar[client] < 0)
    {
        int chosen           = LeastCharFor(client);

        g_iNewChar[client]   = chosen;
        g_fNewCharAt[client] = GetGameTime();

        if (DebugOn())
        {
            char name[32];
            CharNameForIndex(chosen, name, sizeof(name));
            DebugPrint("[IdentityFix] New survivor: ent=%d decided least-duplicated character %d(%s)", client, chosen, name);
        }
    }

    int displayChar = g_iNewChar[client];
    if (displayChar < 0 || displayChar >= CHAR_COUNT)
        return false;

    int  engineChar = ToEngineChar(displayChar);
    int  current    = hParams.Get(1);
    bool changed    = false;

    // ★ The engine calls SetCharacter several times during one spawn (each call resets the character),
    //   so as long as it hasn't been released, set it back to our decided identity every time.
    if (current != engineChar)
    {
        DHookSetParam(hParams, 1, engineChar);
        g_iInjectTotal++;
        changed = true;

        if (DebugOn())
        {
            char name[32];
            CharNameForIndex(displayChar, name, sizeof(name));
            DebugPrint("[IdentityFix] New survivor: ent=%d injecting least-duplicated character %d(%s) (engine index=%d, current=%d)",
                          client, displayChar, name, engineChar, current);
        }
    }

    // No longer pre-seed the default model: SetCharacter Post completes it via DefaultModelForIndex.
    // Pre-seeding would leave an unconsumed pending entry on the newborn path.
    g_bNeedModel[client] = true;
    return changed;
}

/**
 * Rename the Bot so its name matches the character (same approach as setleast)
 */
void RenameBotToCharacter(int client, int displayChar)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client))
        return;

    if (!IsFakeClient(client))
        return;

    if (displayChar < 0 || displayChar >= CHAR_COUNT)
        return;

    g_bBlockUserMsg = true;
    SetClientInfo(client, "name", g_sCharNames[displayChar]);
    g_bBlockUserMsg        = false;

    g_iRenamedChar[client] = displayChar;
}

/**
 * Sync a Bot's name after its final character is known.
 * Do not gate this on g_iNewChar: idle replacement and ptr restore can
 * produce a correct character while g_iNewChar is still -1.
 */
void SyncBotNameToCharacter(int client, int engineChar)
{
    if (!IsFakeClient(client))
        return;

    int displayChar = ToDisplayChar(engineChar);
    if (displayChar < 0 || displayChar >= CHAR_COUNT)
        return;

    if (g_iRenamedChar[client] != displayChar)
        RenameBotToCharacter(client, displayChar);
}

/**
 * Suppress the #Cstrike_Name_Change notice produced by Bot renaming
 */
public Action umSayText2(UserMsg msg_id, BfRead msg, const int[] players, int playersNum, bool reliable, bool init)
{
    if (!g_bBlockUserMsg)
        return Plugin_Continue;

    msg.ReadByte();
    msg.ReadByte();

    char buffer[254];
    msg.ReadString(buffer, sizeof(buffer), true);

    if (strcmp(buffer, "#Cstrike_Name_Change") == 0)
        return Plugin_Handled;

    return Plugin_Continue;
}

/**
 * Release a client's new-survivor binding
 */
void ReleaseNewChar(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    g_iNewChar[client]     = -1;
    g_fNewCharAt[client]   = 0.0;
    g_iRenamedChar[client] = -1;
}

void ReleaseAllNewChar()
{
    for (int i = 1; i <= MaxClients; i++)
        ReleaseNewChar(i);
}

/**
 * Binding maintenance: timed out / left the survivor team / disconnected -> release
 */
void CleanupNewCharBindings()
{
    float now  = GetGameTime();

    // Also clean up expired pending models to avoid noise like "tick age=2445" at spawn
    int   tick = GetGameTickCount();
    for (int c = 0; c < CHAR_COUNT; c++)
    {
        if (g_iPendingTick[c] >= 0 && (tick - g_iPendingTick[c]) > PENDING_SAFE_TICKS)
        {
            g_sPendingModel[c][0] = '\0';
            g_iPendingTick[c]     = -1;
            g_iPendingOwner[c]    = 0;
        }
    }

    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_iNewChar[i] < 0)
            continue;

        if (!IsClientInGame(i)
            || GetClientTeam(i) != 2
            || (now - g_fNewCharAt[i]) > NEWCHAR_BIND_SECONDS)
        {
            ReleaseNewChar(i);
        }
    }
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0)
        return;

    RepairInfectedModelOnSurvivor(client, "Event_PlayerSpawn");

    if (!g_bReviveSkip[client])
        return;

    // Clear on the next frame after the revive spawn event completes; no timer window is used.
    RequestFrame(Frame_ClearReviveSkip, GetClientUserId(client));
}

public void Frame_ClearReviveSkip(int userid)
{
    int client = GetClientOfUserId(userid);
    if (client > 0)
        g_bReviveSkip[client] = false;
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client > 0)
    {
        g_bEngineIdentitySet[client] = false;
        ReleaseNewChar(client);
    }
}

public void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0)
        return;

    if (event.GetInt("team") != 2)
    {
        g_bDirectJoinPending[client] = false;
        g_bEngineIdentitySet[client] = false;
        ReleaseNewChar(client);
    }
}

/**
 * Compute the character (display/model index) assigned to client
 */
int LeastCharFor(int client)
{
    int  least[CHAR_COUNT];
    char model[128];

    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == client || !IsClientInGame(i) || IsClientInKickQueue(i) || GetClientTeam(i) != 2)
            continue;

        GetClientModel(i, model, sizeof(model));

        int idx = -1;
        for (int m = 0; m < CHAR_COUNT; m++)
        {
            if (strcmp(model, g_sCharModels[m], false) == 0)
            {
                idx = m;
                break;
            }
        }

        if (idx < 0)
        {
            idx = GetEntProp(i, Prop_Send, "m_survivorCharacter");
            if (idx < 0 || idx >= CHAR_COUNT)
                continue;
        }

        least[idx]++;
    }

    // ★ Characters currently being injected for other clients also count as "1 already occupied"
    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == client || g_iNewChar[i] < 0)
            continue;

        int reserved = g_iNewChar[i];
        if (reserved < 0 || reserved >= CHAR_COUNT)
            continue;

        // If this client's actual model is already this character, it was counted above, so don't add it twice
        char m[128];
        GetClientModel(i, m, sizeof(m));
        if (strcmp(m, g_sCharModels[reserved], false) != 0)
            least[reserved]++;
    }

    int order[CHAR_COUNT];
    BuildLeastOrder(order);

    int best     = order[0];
    int bestUses = least[best];

    for (int i = 1; i < CHAR_COUNT; i++)
    {
        int idx = order[i];
        if (least[idx] < bestUses)
        {
            bestUses = least[idx];
            best     = idx;
        }
    }

    return best;
}

/**
 * Build the index priority order from "map original generation + manager switch + l4d1_home"
 */
void BuildLeastOrder(int[] order)
{
    int  effective = L4D2_SurvivorSet_GetEffective();    // 1=L4D1 / 2=L4D2
    bool home      = (g_cvSetLeastHome != null && g_cvSetLeastHome.BoolValue)
             && (effective == 2)
             && (ReadMissionSurvivorSet() == 1);

    if (home)
    {
        // L4D1 characters (4-7) come first
        static const int homeOrder[CHAR_COUNT] = { 4, 5, 6, 7, 0, 1, 2, 3 };
        for (int i = 0; i < CHAR_COUNT; i++)
            order[i] = homeOrder[i];

        return;
    }

    if (effective == 1)
    {
        // L4D1 map (character pool unmodified): the engine only recognizes 0-3 (Bill/Zoey/Louis/Francis)
        // Order by engine 0->3: 4(Bill),5(Zoey),7(Louis),6(Francis)
        static const int l4d1Order[CHAR_COUNT] = { 4, 5, 7, 6, 4, 5, 7, 6 };
        for (int i = 0; i < CHAR_COUNT; i++)
            order[i] = l4d1Order[i];

        return;
    }

    // L4D2 map / L4D1 map switched to the L4D2 pool
    for (int i = 0; i < CHAR_COUNT; i++)
        order[i] = i;
}

/**
 * Display/model index -> engine-internal character index
 *
 * Under the L4D1 index pool, the engine only recognizes 0-3 (Bill/Zoey/Louis/Francis),
 * so 4-7 must be mapped back; the L4D2 pool is used as-is.
 */
int ToEngineChar(int ch)
{
    if (L4D2_SurvivorSet_GetEffective() != 1)
        return ch;

    switch (ch)
    {
        case 4: return 0;    // Bill    -> Nick slot
        case 5: return 1;    // Zoey    -> Rochelle slot
        case 6: return 3;    // Francis -> Ellis slot
        case 7: return 2;    // Louis   -> Coach slot
    }

    return ch;
}

/**
 * Engine-internal character index -> display/model index.
 * Under the L4D1 pool the engine only writes 0-3; map them back to 4-7.
 */
int ToDisplayChar(int ch)
{
    if (L4D2_SurvivorSet_GetEffective() != 1)
        return ch;

    switch (ch)
    {
        case 0: return 4;    // Nick slot -> Bill
        case 1: return 5;    // Rochelle slot -> Zoey
        case 2: return 7;    // Coach slot -> Louis
        case 3: return 6;    // Ellis slot -> Francis
    }

    return ch;
}

// ============================================================================
//  SetCharacter : Pre -- inject the target character by scope
// ============================================================================
public MRESReturn Hook_SetCharacter_Pre(int pThis, DHookParam hParams)
{
    if (!Enabled())
        return MRES_Ignored;

    if (pThis < 1 || pThis > MaxClients || !IsClientInGame(pThis))
        return MRES_Ignored;

    // ★★ Bottom line: any character/model injection only applies to the survivor team.
    //    Infected (3) / spectators (1) etc. are never handled, preventing injection when jointeam3 successfully joins the infected.
    //    Exception: Windows ChangeTeam(2) can call SetCharacter before the team actually becomes 2;
    //    CCSChangeTeam_Pre marked this direct join, so allow this spawn flow to continue.
    if (GetClientTeam(pThis) != 2 && !g_bDirectJoinPending[pThis])
        return MRES_Ignored;

    // The previous chapter's PlayerSaveData is being restored: by default the engine writes back character/model.
    // ★ This must be handled before the transition skip. Without l4d2_transition_wrest_fix, the engine lets
    //   the first connecting player take over a placeholder Bot inside RestoreTransitionedSurvivorBots,
    //   while g_bInTransition is still true. Returning early for "during transition" would discard the
    //   takeover identity stored in g_bPtrHandoff, and the player would fall back to the engine default character.
    //   If a "player takes over a placeholder Bot" happens during ptr restore, the takeover identity has priority over ptr.
    if (g_bSaveDataRestore[pThis])
    {
        if (g_bPtrHandoff[pThis] && g_iPtrHandoffChar[pThis] >= 0)
        {
            int handoffChar = g_iPtrHandoffChar[pThis];
            int current     = hParams.Get(1);
            if (current != handoffChar)
                DHookSetParam(hParams, 1, handoffChar);
            if (g_sPtrHandoffModel[pThis][0] != '\0')
                SeedPendingModel(handoffChar, g_sPtrHandoffModel[pThis]);
            g_bNeedModel[pThis] = true;
            DebugPrint("[IdentityManager] Takeover during ptr restore: ent=%d using takeover identity=%d(%s) model=%s",
                          pThis, handoffChar, g_sCharNames[handoffChar], g_sPtrHandoffModel[pThis]);
            return (current != handoffChar) ? MRES_ChangedOverride : MRES_Ignored;
        }

        DebugPrint("[IdentityManager] During ptr restore: ent=%d skipping new-survivor identity change", pThis);
        return MRES_Ignored;
    }

    if (g_bInTransition)
    {
        if (DebugOn())
            DebugPrint("[IdentityManager] Survivor appeared during transition: ent=%d, skipping identity change", pThis);
        return MRES_Ignored;
    }

    if (g_bInRoundRespawn)
    {
        DebugPrint("[IdentityManager] SetCharacter inside RoundRespawn: ent=%d character=%d", pThis, hParams.Get(1));
    }

    // Admin/round respawn: RoundRespawn Pre already saved the target identity.
    if (g_bInRoundRespawn && g_iRoundRespawnChar[pThis] >= 0)
    {
        int roundChar = g_iRoundRespawnChar[pThis];
        int current   = hParams.Get(1);
        if (current != roundChar)
            DHookSetParam(hParams, 1, roundChar);
        if (g_sRoundRespawnModel[pThis][0] != '\0')
            SeedPendingModel(roundChar, g_sRoundRespawnModel[pThis]);
        g_bNeedModel[pThis] = true;

        DebugPrint("[IdentityManager] RoundRespawn keeping identity: ent=%d identity=%d(%s) model=%s",
                      pThis, roundChar, g_sCharNames[roundChar], g_sRoundRespawnModel[pThis]);
        return (current != roundChar) ? MRES_ChangedOverride : MRES_Ignored;
    }

    // Small-room rescue closet: InputRescue Pre already saved the target identity; this is the exact moment before SetCharacter.
    if (g_bInputRescue && pThis == g_iRescueTarget && g_iRescueChar[pThis] >= 0)
    {
        int rescueChar = g_iRescueChar[pThis];
        int current    = hParams.Get(1);
        if (current != rescueChar)
            DHookSetParam(hParams, 1, rescueChar);
        if (g_sRescueModel[pThis][0] != '\0')
            SeedPendingModel(rescueChar, g_sRescueModel[pThis]);
        g_bNeedModel[pThis] = true;

        DebugPrint("[IdentityManager] Small-room rescue closet: ent=%d keeping identity=%d(%s) model=%s",
                      pThis, rescueChar, g_sCharNames[rescueChar], g_sRescueModel[pThis]);
        return (current != rescueChar) ? MRES_ChangedOverride : MRES_Ignored;
    }

    if (g_bReviveSkip[pThis])
    {
        if (DebugOn())
            DebugPrint("[IdentityManager] During revive: ent=%d, skipping this identity change", pThis);
        return MRES_Ignored;
    }

    // ★ Prioritize the identity recorded for jointeam 3:
    //   recorded when the engine actually handles jointeam 3 (HandleCommand_JoinTeam), valid for only 1 frame.
    if (g_iSavedChar[pThis] >= 0)
    {
        int savedAge = GetGameTickCount() - g_iSavedTick[pThis];

        if (savedAge > SAVED_VALID_TICKS)
        {
            // Expired: hand it back to the engine, don't inject
            g_iSavedChar[pThis]     = -1;
            g_sSavedModel[pThis][0] = '\0';
            g_iSavedTick[pThis]     = 0;

            if (DebugOn())
                DebugPrint("[IdentityFix] jointeam3 record expired (tick age=%d), not injecting: ent=%d",
                              savedAge, pThis);
        }
        else
        {
            int scur = hParams.Get(1);

            // Whether or not injection is needed, consume this record on the next spawn
            RequestFrame(Frame_ClearSavedChar, GetClientUserId(pThis));

            // ★ Register the model recorded by jointeam3 as this character's "pending model"
            if (g_sSavedModel[pThis][0] != '\0')
                SeedPendingModel(g_iSavedChar[pThis], g_sSavedModel[pThis]);

            if (scur != g_iSavedChar[pThis])
            {
                DHookSetParam(hParams, 1, g_iSavedChar[pThis]);
                g_bNeedModel[pThis] = true;
                g_iInjectTotal++;

                if (DebugOn())
                {
                    char nameOld[32];
                    char nameNew[32];
                    CharNameForIndex(scur, nameOld, sizeof(nameOld));
                    CharNameForIndex(g_iSavedChar[pThis], nameNew, sizeof(nameNew));

                    DebugPrint("[IdentityFix] reusing jointeam3 identity: ent=%d  %d(%s) -> %d(%s)",
                                  pThis, scur, nameOld, g_iSavedChar[pThis], nameNew);
                }

                return MRES_ChangedOverride;
            }

            return MRES_Ignored;
        }
    }

    if (g_iCtxDepth <= 0)
    {
        // Not in any "handoff/jointeam3" scope → this is a brand-new survivor spawn
        return DecideNewSurvivor(pThis, hParams) ? MRES_ChangedOverride : MRES_Ignored;
    }

    // ★ Entity already determined to be a "new survivor": even if other handoff contexts
    //   exist at this moment, keep reasserting the identity until spawning completes (otherwise the engine's later calls will set it back).
    if (g_iNewChar[pThis] >= 0)
    {
        return DecideNewSurvivor(pThis, hParams) ? MRES_ChangedOverride : MRES_Ignored;
    }

    if (pThis < 1 || pThis > MaxClients || !IsClientInGame(pThis))
        return MRES_Ignored;

    int top  = g_iCtxDepth - 1;
    int kind = g_iCtxKind[top];
    int want = g_iCtxChar[top];

    if (kind == CTX_NONE || want < 0 || want >= CHAR_COUNT)
        return MRES_Ignored;

    // The scope determines which entity gets injected:
    //   CTX_BOT_ONLY     → only handle the bot that is currently spawning
    //   CTX_SOURCE_ONLY  → only handle the player who initiated the takeover
    if (kind == CTX_BOT_ONLY && !IsFakeClient(pThis))
        return MRES_Ignored;

    if (kind == CTX_SOURCE_ONLY && pThis != g_iCtxSource[top])
        return MRES_Ignored;

    int current = hParams.Get(1);

    // Already the target identity — the engine set it correctly, do not interfere (no writes at all)
    // ★ A log line is emitted even without modification, to confirm the engine itself chose correctly
    if (current == want)
    {
        if (DebugOn() && GetGameTime() - g_fNoChangeLogAt[pThis] >= 1.0)
        {
            g_fNoChangeLogAt[pThis] = GetGameTime();

            char name[32];
            CharNameForIndex(want, name, sizeof(name));

            DebugPrint("[IdentityFix] character already correct, not modifying: ent=%d bot=%d character=%d(%s)",
                          pThis, IsFakeClient(pThis), want, name);
        }

        return MRES_Ignored;
    }

    DHookSetParam(hParams, 1, want);
    g_bNeedModel[pThis] = true;
    g_iInjectTotal++;

    // Print only once per spawn sequence (the engine calls SetCharacter several times in a row,
    // resetting the character to the default each time, so the injection must repeat but the logs need not)
    if (DebugOn() && g_iLoggedInject[pThis] != want)
    {
        g_iLoggedInject[pThis] = want;

        char nameOld[32];
        char nameNew[32];
        CharNameForIndex(current, nameOld, sizeof(nameOld));
        CharNameForIndex(want, nameNew, sizeof(nameNew));

        DebugPrint("[IdentityFix] injecting character: ent=%d bot=%d  %d(%s) -> %d(%s)",
                      pThis, IsFakeClient(pThis), current, nameOld, want, nameNew);
    }

    return MRES_ChangedOverride;
}

// ============================================================================
//  SetCharacter : Post — fill in the model and sync the Bot name
// ============================================================================
public MRESReturn Hook_SetCharacter_Post(int pThis, DHookParam hParams)
{
    if (!Enabled())
        return MRES_Ignored;

    if (pThis < 1 || pThis > MaxClients)
        return MRES_Ignored;

    // ★★ Bottom line: any model injection only applies to the survivor team
    //    Infected (3) / spectators (1) never get a model written
    if (!IsClientInGame(pThis) || GetClientTeam(pThis) != 2)
        return MRES_Ignored;

    // The engine entered SetCharacter: this survivor already went through the
    // normal identity spawn path. The CCS collision fallback must not overwrite it.
    g_bEngineIdentitySet[pThis] = true;
    g_bDirectJoinPending[pThis] = false;

    // During ptr restore: the engine writes character/model from the save data, so Post cannot fall back to g_iNewChar either.
    if (g_bSaveDataRestore[pThis] && !g_bPtrHandoff[pThis])
    {
        DebugPrint("[IdentityManager] ptr restore in progress: ent=%d skipping SetCharacter Post identity/model handling", pThis);
        SyncBotNameToCharacter(pThis, GetEntProp(pThis, Prop_Send, "m_survivorCharacter"));
        return MRES_Ignored;
    }

    // Takeover during ptr restore: Post fallback.
    // Without l4d2_transition_wrest_fix, the takeover can happen after the last SetCharacter call.
    // Enforce the takeover identity again here so the final engine write cannot fall back to the default character.
    if (g_bSaveDataRestore[pThis] && g_bPtrHandoff[pThis]
        && g_iPtrHandoffChar[pThis] >= 0)
    {
        int handoffChar = g_iPtrHandoffChar[pThis];
        int currentChar = GetEntProp(pThis, Prop_Send, "m_survivorCharacter");

        if (currentChar != handoffChar)
        {
            SetEntProp(pThis, Prop_Send, "m_survivorCharacter", handoffChar, 1);
            if (DebugOn())
                DebugPrint("[IdentityManager] Takeover during ptr restore Post fallback: ent=%d %d -> %d(%s)",
                              pThis, currentChar, handoffChar, g_sCharNames[handoffChar]);
        }

        if (g_sPtrHandoffModel[pThis][0] != '\0')
            SeedPendingModel(handoffChar, g_sPtrHandoffModel[pThis]);
        g_bNeedModel[pThis] = true;
    }

    // Whether the character was actually rewritten/confirmed in the Pre stage
    bool injected       = g_bNeedModel[pThis];
    g_bNeedModel[pThis] = false;

    if (g_bInModelSet || !IsClientInGame(pThis))
        return MRES_Ignored;

    int character = GetEntProp(pThis, Prop_Send, "m_survivorCharacter");
    if (character < 0 || character >= CHAR_COUNT)
        return MRES_Ignored;

    // ★ Final check: the character stored by the engine must be the identity we decided for the "new survivor".
    //   The engine may call SetCharacter several times within this frame, and the last one need not honor the Pre rewrite,
    //   so force one more write-back in Post (this is the safety net; a normal Pre already covers it).
    //   Never override transition/revive/respawn/rescue flows that deliberately skipped newborn injection in Pre.
    if (g_iNewChar[pThis] >= 0
        && !g_bInTransition
        && !g_bReviveSkip[pThis]
        && !g_bInRoundRespawn
        && !(g_bInputRescue && pThis == g_iRescueTarget))
    {
        int wantEngine = ToEngineChar(g_iNewChar[pThis]);

        if (character != wantEngine)
        {
            SetEntProp(pThis, Prop_Send, "m_survivorCharacter", wantEngine, 1);
            injected = true;

            if (DebugOn())
            {
                char name[32];
                CharNameForIndex(g_iNewChar[pThis], name, sizeof(name));
                DebugPrint("[IdentityFix] new survivor: ent=%d Post safety-net rewrite %d -> %d(%s)",
                              pThis, character, wantEngine, name);
            }

            character = wantEngine;
        }
    }

    // ★ Target model priority:
    //   ① The model captured by this handoff (only allowed to be injected into the "target survivor"; removed only when the handoff ends)
    //   ② Otherwise, only when the character really was injected this time, complete the appearance with **the default model for this map's index pool**
    char wantModel[128];
    bool fromPending = false;

    if (g_iPendingTick[character] >= 0)
    {
        int age = GetGameTickCount() - g_iPendingTick[character];

        // Only the same entity may consume it (prevents another survivor from taking it during the same spawn)
        if (g_iPendingOwner[character] == 0)
            g_iPendingOwner[character] = pThis;

        bool valid = (age <= PENDING_SAFE_TICKS)
                  && (g_iPendingOwner[character] == pThis)
                  && (g_sPendingModel[character][0] != '\0')
                  && (StrContains(g_sPendingModel[character], "models/infected/", false) == -1);

        if (valid)
        {
            strcopy(wantModel, sizeof(wantModel), g_sPendingModel[character]);
            fromPending = true;
        }
        else if (DebugOn() && GetGameTime() - g_fPendingWarnAt[pThis] >= 1.0)
        {
            g_fPendingWarnAt[pThis] = GetGameTime();

            char name[32];
            CharNameForIndex(character, name, sizeof(name));
            DebugPrint("[IdentityFix] pending model unusable (expired or not this entity): character=%d(%s) age_ticks=%d owner=%d",
                          character, name, age, g_iPendingOwner[character]);
        }

        // ★ Do not delete here: wait until the whole spawn ends (PopCtx), so that all the SetCharacter calls reuse it
        if (age > PENDING_SAFE_TICKS)
        {
            g_sPendingModel[character][0] = '\0';
            g_iPendingTick[character]     = -1;
            g_iPendingOwner[character]    = 0;
        }
    }

    char current[128];
    GetClientModel(pThis, current, sizeof(current));
    bool hasInvalidModel = (current[0] == '\0' || StrContains(current, "models/infected/", false) != -1);

    if (!fromPending)
    {
        if (!injected && !hasInvalidModel)
        {
            SyncBotNameToCharacter(pThis, character);
            return MRES_Ignored;
        }

        DefaultModelForIndex(character, wantModel, sizeof(wantModel));
    }

    // When the model already is the target model, write nothing (but still log, to help diagnose)
    if (strcmp(current, wantModel, false) == 0)
    {
        if (DebugOn() && g_iLoggedNoChange[pThis] != 100 + character)
        {
            g_iLoggedNoChange[pThis] = 100 + character;

            char name[32];
            CharNameForIndex(character, name, sizeof(name));

            DebugPrint("[IdentityFix] model already correct, not modifying: ent=%d char=%d(%s) model=%s (%s)",
                          pThis, character, name, current,
                          fromPending ? "from handoff record" : "default model");
        }

        SyncBotNameToCharacter(pThis, character);
        return MRES_Ignored;
    }

    g_bInModelSet = true;

    // Fallback precache, to avoid UTIL_SetModel calling Error() because the model is not cached
    PrecacheModel(wantModel, true);
    SetEntityModel(pThis, wantModel);

    g_bInModelSet = false;
    if (hasInvalidModel && IsPlayerAlive(pThis))
        ResetRepairedModelActivity(pThis);

    if (DebugOn())
    {
        char after[128];
        char name[32];
        GetClientModel(pThis, after, sizeof(after));
        CharNameForIndex(character, name, sizeof(name));
        DebugPrint("[IdentityFix] filling in model: ent=%d char=%d(%s) model=%s (%s)",
                      pThis, character, name, after,
                      fromPending ? "from handoff record" : "default model");
    }

    SyncBotNameToCharacter(pThis, character);

    return MRES_Ignored;
}

// ============================================================================
//  jointeam 3: record the player's current identity for the next spawn to reuse
// ============================================================================

/**
 * The place where the engine actually handles jointeam (CTerrorPlayer::HandleCommand_JoinTeam).
 *
 * Why we no longer listen for the jointeam command:
 *   In ClientCommand the command first goes through ShouldRunRateLimitedCommand, and is dropped on failure;
 *   when a player mashes the key, many commands are never processed by the engine at all, yet the command listener records them,
 *   and they linger until a later spawn (e.g. a wipe restart) to be consumed, causing the identity/model to be restored wrongly.
 *
 * This function only fires when "the engine really is going to process this join", so the record is trustworthy.
 *
 * Recording rules (★ bottom line):
 *   · Record only when team == 3 is requested, the player currently belongs to the survivor team (team==2), and is a real player
 *   · Infected / spectators never produce a record, and never get a character or model injected
 *   · The record is kept for only 1 frame: the engine completes ChangeTeam / character reselect / SetCharacter within that same frame;
 *     if not consumed within 1 frame it becomes invalid, never waiting for a later spawn
 *
 * Also enabled in versus: even if the player really joins the infected, the 1-frame record expires naturally,
 * and will not affect the character generated when he later rejoins the survivors.
 */
public MRESReturn Hook_HandleJoinTeam_Pre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    // ★ Bottom line: only handle the survivor team; infected/spectators are never recorded
    if (!Enabled())
        return MRES_Ignored;

    if (hParams == null)
        return MRES_Ignored;

    int team = hParams.Get(1);

    // On Windows ChangeTeam/SetCharacter can run before CCSPlayer::ChangeTeam Pre.
    // Mark a direct survivor join when the engine actually handles jointeam 2.
    if (team == 2)
    {
        if (pThis >= 1 && pThis <= MaxClients && IsClientInGame(pThis)
            && !IsFakeClient(pThis) && GetClientTeam(pThis) != 2)
        {
            g_bDirectJoinPending[pThis] = true;
            if (!ServerIsWindows())
                RequestFrame(Frame_ClearDirectJoinPending, GetClientUserId(pThis));
            if (DebugOn())
                DebugPrint("[IdentityFix] direct survivor join: ent=%d (pre-SetCharacter registration)", pThis);
        }
        return MRES_Ignored;
    }

    // Only care about "attempting to join the infected"
    if (team != 3)
        return MRES_Ignored;

    if (pThis < 1 || pThis > MaxClients || !IsClientInGame(pThis))
        return MRES_Ignored;

    if (IsFakeClient(pThis))
        return MRES_Ignored;

    if (GetClientTeam(pThis) != 2)
        return MRES_Ignored;

    int character = GetEntProp(pThis, Prop_Send, "m_survivorCharacter");
    if (character < 0 || character >= CHAR_COUNT)
        return MRES_Ignored;

    g_iSavedChar[pThis]     = character;
    g_iSavedTick[pThis]     = GetGameTickCount();

    // Also record the real model (filtering out infected models)
    g_sSavedModel[pThis][0] = '\0';
    char model[128];
    GetClientModel(pThis, model, sizeof(model));
    if (model[0] != '\0'
        && StrContains(model, "models/infected/", false) == -1)
    {
        strcopy(g_sSavedModel[pThis], sizeof(g_sSavedModel[]), model);
    }

    if (DebugOn())
    {
        char name[32];
        CharNameForIndex(character, name, sizeof(name));
        DebugPrint("[IdentityFix] HandleCommand_JoinTeam(3): recording identity %d(%s) model=%s (valid for 1 frame)",
                      character, name,
                      (g_sSavedModel[pThis][0] != '\0') ? g_sSavedModel[pThis] : "(none)");
    }

    return MRES_Ignored;
}

public void Frame_ClearDirectJoinPending(int userid)
{
    int client = GetClientOfUserId(userid);
    if (client >= 1 && client <= MaxClients)
        g_bDirectJoinPending[client] = false;
}

// Clear the record after the spawn sequence finishes (one spawn calls SetCharacter several times in a row)
public void Frame_ClearSavedChar(int userid)
{
    int client = GetClientOfUserId(userid);
    if (client <= 0 || client > MaxClients)
        return;

    int character            = g_iSavedChar[client];

    g_iSavedChar[client]     = -1;
    g_sSavedModel[client][0] = '\0';
    g_iSavedTick[client]     = 0;

    // The spawn sequence is over: clear the pending model seeded by this jointeam3 round
    // ★ Clear it no matter who the owner is (it only serves this spawn)
    if (character >= 0 && character < CHAR_COUNT)
    {
        g_sPendingModel[character][0] = '\0';
        g_iPendingTick[character]     = -1;
        g_iPendingOwner[character]    = 0;
    }
}

/**
 * Clear the record when a player disconnects, so a reused client index does not carry state over to someone else.
 */
public void OnClientDisconnect(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    g_iSavedChar[client]     = -1;
    g_sSavedModel[client][0] = '\0';
    g_iSavedTick[client]     = 0;

    g_bIdentityAssignQueued[client] = false;
    g_bDirectJoinPending[client]    = false;
    g_bSkipCTChangeTeamCtx[client]  = false;
    g_bEngineIdentitySet[client]    = false;

    // Clear this client's new-survivor binding, so a reused client slot does not carry an identity over.
    ReleaseNewChar(client);
}

// ============================================================================
//  Diagnostic commands
// ============================================================================
public Action Cmd_Status(int client, int args)
{
    TChat(client, "StatusLine",
          (g_cvEnabled != null) ? g_cvEnabled.IntValue : -1,
          (g_cvDebug != null) ? g_cvDebug.IntValue : -1,
          g_iCtxDepth,
          g_iInjectTotal);

    TChatSSSS(client, "DetourLine",
              (g_hDH_SetCharacterPre != null) ? "ok" : "null",
              (g_hDH_SetCharacterPost != null) ? "ok" : "null",
              (g_hDH_ReplaceWithBot != null) ? "ok" : "null",
              (g_hDH_TakeOverBot != null) ? "ok" : "null");
    return Plugin_Handled;
}

void TChat(int client, const char[] phrase, any a1 = 0, any a2 = 0, any a3 = 0, any a4 = 0)
{
    char buffer[512];
    SetGlobalTransTarget(client);
    Format(buffer, sizeof(buffer), "%t", phrase, a1, a2, a3, a4);
    PrintToChat(client, "%s", buffer);
}

void TChatSSSS(int client, const char[] phrase, const char[] s1, const char[] s2, const char[] s3, const char[] s4)
{
    char buffer[512];
    SetGlobalTransTarget(client);
    Format(buffer, sizeof(buffer), "%t", phrase, s1, s2, s3, s4);
    PrintToChat(client, "%s", buffer);
}
