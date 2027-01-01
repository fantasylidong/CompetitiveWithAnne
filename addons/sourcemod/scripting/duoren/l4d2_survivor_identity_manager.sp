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
//    3. When the engine already set the character correctly, do not change the character/model, but still sync the Bot name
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
//    The record is cleaned up by PopCtx at the end of the handoff/spawn; paths that do not reach PopCtx (such as the defibrillator)
//    are cleaned up by the PENDING_SAFE_TICKS (ticks) safety window, and never pollute survivors created later.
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
#define PENDING_SAFE_TICKS 132    // safety window (ticks, ≈2-4 seconds depending on tickrate)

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

// L4D1 lightweight character models (survivor_*_light.mdl); not custom models: recognized/kept, but not learned as custom.
static const char g_sLightModels[CHAR_COUNT][] = {
    "",
    "",
    "",
    "",
    "models/survivors/survivor_namvet_light.mdl",
    "models/survivors/survivor_teenangst_light.mdl",
    "models/survivors/survivor_biker_light.mdl",
    "models/survivors/survivor_manager_light.mdl"
};

// Detour handles
Handle            g_hDH_SetCharacterPre      = null;
Handle            g_hDH_SetCharacterPost     = null;
Handle            g_hDH_ReplaceWithBot       = null;
Handle            g_hDH_ChangeTeam            = null;    // Windows inlines ReplaceWithBot
Handle            g_hDH_CCSChangeTeam         = null;    // CCSPlayer::ChangeTeam, common entry for all team changes
Handle            g_hDH_TakeOverBot          = null;
Handle            g_hDH_HandleJoinTeam       = null;    // the function where the engine actually handles jointeam (Pre records/injects, Post finalizes)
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
char              g_sRestoreModel[MAXPLAYERS + 1][128];   // ModelName from the PlayerSaveData save
int               g_iRestoreDisplay[MAXPLAYERS + 1] = { -1, ... };
Handle            g_hSDK_GetRescueSurvivor      = null;    // CSurvivorRescue::GetSurvivor
int               g_iRescueTarget               = 0;
int               g_iRescueChar[MAXPLAYERS + 1] = { -1, ... };
char              g_sRescueModel[MAXPLAYERS + 1][128];
int               g_iRoundRespawnChar[MAXPLAYERS + 1] = { -1, ... };
char              g_sRoundRespawnModel[MAXPLAYERS + 1][128];
bool              g_bInputRescue         = false;
bool              g_bInRoundRespawn      = false;
Handle            g_hDH_OnRevivedByDefib = null;    // OnRevivedByDefibrillator

// ConVars
ConVar            g_cvEnabled;
ConVar            g_cvDebug;

// ---- Character index pool ----
//   The effective index pool is provided uniformly by the l4d2_survivor_set_manager native;
//   the mission's raw survivor_set is only used for the l4d1_home rule and logging, and is cached locally per map.
//   Note: this plugin does not depend on l4d2_survivor_identity_setleast.
Handle            g_hSDK_GetMissionInfo = null;
int               g_iMissionSetCache   = 0;    // 0=not read; 1=L4D1; 2=L4D2. Cleared on map change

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
// Only used for the character creation inside this HandleCommand_JoinTeam call; cleared immediately in Post
// so a later takeover/survivor join in the same frame cannot reuse the stale identity.
int               g_iSavedChar[MAXPLAYERS + 1] = { -1, ... };
bool              g_bBotNameSyncQueued[MAXPLAYERS + 1];   // Bot name sync deferred (merges multiple SetCharacter calls per frame)

// Same as above, records the actual model at that time (empty string = no record)
char              g_sSavedModel[MAXPLAYERS + 1][128];

// Time of recording (server tick): valid for only 1 tick
int               g_iSavedTick[MAXPLAYERS + 1];

// Current requested team of HandleCommand_JoinTeam; lets Post detect "jointeam3 rejected/rolled back".
int               g_iJoinTeamReqTeam[MAXPLAYERS + 1] = { -1, ... };

// Log throttling: a spectator holding the left mouse button repeatedly triggers TakeOverBot; avoid log spam
float             g_fTakeOverLogAt[MAXPLAYERS + 1];
float             g_fNoChangeLogAt[MAXPLAYERS + 1];

// Windows CCSPlayer::ChangeTeam identity fallback.
// CTerrorPlayer::ChangeTeam only records identities when a player leaves the survivor team;
// joining survivors is queued from CCSPlayer::ChangeTeam instead.
bool              g_bIdentityAssignQueued[MAXPLAYERS + 1];
bool              g_bDirectJoinPending[MAXPLAYERS + 1];    // player/Bot is joining survivors from a non-survivor team
bool              g_bSkipCTChangeTeamCtx[MAXPLAYERS + 1];  // direct join: do not PushCtx

// Whether the engine has entered the SetCharacter spawn path for this client.
// Player takeover / replacement Bot / normal Linux spawn set this to true.
// Windows fake-client creation path may skip SetCharacter completely.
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
//   · PENDING_SAFE_TICKS is only a leak fallback: if the handoff never reaches PopCtx, the record survives at most about 2-4 seconds (depending on tickrate).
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

bool   g_bBlockUserMsg                = false;

// ---- setleast: new survivor identity decision ----
ConVar g_cvSetLeast;                                // l4d2_survivor_identity_manager_setleast
ConVar g_cvSetLeastHome;                            // ..._setleast_l4d1_home

// ---- Custom survivor models ----
// g_cvCustomModel[i] is explicit configuration; g_sKnownModels[i] is learned automatically at runtime from actual survivor models.
// Indices match the display characters: 0=Nick 1=Rochelle 2=Coach 3=Ellis 4=Bill 5=Zoey 6=Francis 7=Louis.
ConVar g_cvCustomModel[CHAR_COUNT];
char   g_sConfiguredModels[CHAR_COUNT][128];
char   g_sKnownModels[CHAR_COUNT][128];
int    g_iNewChar[MAXPLAYERS + 1] = { -1, ... };    // character already decided for this spawn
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
    version     = "1.1.4",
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

    // Custom model cvars for the 8 characters (empty = auto/default; takes effect after a map change)
    char cvarName[64];
    char cvarDesc[256];
    for (int i = 0; i < CHAR_COUNT; i++)
    {
        FormatEx(cvarName, sizeof(cvarName), "l4d2_survivor_identity_manager_model_%d", i);
        FormatEx(cvarDesc, sizeof(cvarDesc),
                 "=== Custom survivor model path for character %d(%s) (empty=auto/default, takes effect after a map change) === ",
                 i, g_sCharNames[i]);
        g_cvCustomModel[i] = CreateConVar(cvarName, "", cvarDesc, FCVAR_NONE);
    }

    RegAdminCmd("sm_survivor_identity_status", Cmd_Status, ADMFLAG_ROOT,
                "View the current status of the survivor identity manager plugin");

    // ★ jointeam identity recording is now done in the Pre of CTerrorPlayer::HandleCommand_JoinTeam:
    //   the command may be rate-limited/dropped outright, so only the moment the engine really handles it is worth recording.

    SetupDetours();

    // The "least-duplicated character" binding of new survivors is released on death / leaving the survivor team
    HookUserMessage(GetUserMessageId("SayText2"), umSayText2, true);

    HookEvent("round_start_pre_entity", Event_RoundStartPre, EventHookMode_PostNoCopy);
    HookEvent("player_death", Event_PlayerDeath, EventHookMode_PostNoCopy);
    HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
    HookEvent("player_team", Event_PlayerTeam, EventHookMode_PostNoCopy);

    DebugPrint("[IdentityFix] Loaded (spawn-time identity injection v2)");
}

public void OnEnabledChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    // Some detours still run while the plugin is disabled but do not record identity;
    // before re-enabling, clear the context depth, queue flags, and engine flags left behind while disabled,
    // otherwise g_iCtxDepth keeps growing and later ReplaceWithBot calls are treated as nested and skipped.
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

    g_bInRoundRespawn = false;
    g_bInputRescue    = false;
    g_bInModelSet     = false;
    g_bBlockUserMsg   = false;
    g_iRescueTarget   = 0;

    for (int i = 0; i <= MaxClients; i++)
    {
        g_bEngineIdentitySet[i]     = false;
        g_bIdentityAssignQueued[i]  = false;
        g_bDirectJoinPending[i]     = false;
        g_bSkipCTChangeTeamCtx[i]   = false;
        g_iNewChar[i]               = -1;
        g_fNewCharAt[i]             = 0.0;
        g_bNeedModel[i]             = false;
        g_bBotNameSyncQueued[i]     = false;
        g_bReviveSkip[i]            = false;
        g_bSaveDataRestore[i]       = false;
        g_bPtrHandoff[i]            = false;
        g_iPtrHandoffChar[i]        = -1;
        g_sPtrHandoffModel[i][0]    = '\0';
        g_iRescueChar[i]            = -1;
        g_sRescueModel[i][0]        = '\0';
        g_iRoundRespawnChar[i]      = -1;
        g_sRoundRespawnModel[i][0]  = '\0';
        g_iSavedChar[i]             = -1;
        g_sSavedModel[i][0]         = '\0';
        g_iSavedTick[i]             = 0;
        g_iJoinTeamReqTeam[i]       = -1;
        g_sRestoreModel[i][0]       = '\0';
        g_iRestoreDisplay[i]        = -1;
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
    // Re-read the mission's survivor_set after a map change (cached per map)
    g_iMissionSetCache = 0;

    // Map change: reset the scope stack that may have unpaired entries, so old contexts do not swallow spawns on the new map
    g_iCtxDepth = 0;
    g_iCapturedChar = -1;
    for (int i = 0; i < CTX_MAX; i++)
    {
        g_iCtxSource[i]      = 0;
        g_iCtxChar[i]        = -1;
        g_iCtxKind[i]        = CTX_NONE;
        g_iCtxPendingChar[i] = -1;
    }

    // After a map change, clear auto-learned custom models and observe/configure them again
    for (int i = 0; i < CHAR_COUNT; i++)
        g_sKnownModels[i][0] = '\0';

    // Print the character index pool once
    LogMapSetOnce();

    // ★ Must precache: UTIL_SetModel on an uncached model will Error() -> Sys_Error -> crash
    for (int i = 0; i < CHAR_COUNT; i++)
        PrecacheModel(g_sCharModels[i], true);

    // Read the 8 custom model cvars and precache them (on first start the cfg may not have run yet; OnConfigsExecuted reads them again)
    RefreshConfiguredModels(true);

    // ★ Map change: release all new-survivor bindings to avoid leftovers across maps
    ReleaseAllNewChar();

    // Map change: clear cross-map temporary state (ptr/rescue/round respawn/revive skip etc.)
    g_bInRoundRespawn = false;
    g_bInputRescue    = false;
    g_bInModelSet     = false;
    g_bBlockUserMsg   = false;
    g_iRescueTarget   = 0;

    for (int i = 0; i <= MaxClients; i++)
    {
        g_bIdentityAssignQueued[i]  = false;
        g_bDirectJoinPending[i]     = false;
        g_bSkipCTChangeTeamCtx[i]   = false;
        g_bEngineIdentitySet[i]     = false;
        g_bNeedModel[i]             = false;
        g_bBotNameSyncQueued[i]     = false;
        g_bReviveSkip[i]            = false;
        g_bSaveDataRestore[i]       = false;
        g_bPtrHandoff[i]            = false;
        g_iPtrHandoffChar[i]        = -1;
        g_sPtrHandoffModel[i][0]    = '\0';
        g_iRescueChar[i]            = -1;
        g_sRescueModel[i][0]        = '\0';
        g_iRoundRespawnChar[i]      = -1;
        g_sRoundRespawnModel[i][0]  = '\0';
    }

    // ★ Map change: clear all jointeam3 records to avoid leftovers across maps
    for (int i = 0; i <= MaxClients; i++)
    {
        g_iSavedChar[i]     = -1;
        g_sSavedModel[i][0] = '\0';
        g_iSavedTick[i]     = 0;
        g_iJoinTeamReqTeam[i] = -1;
        g_sRestoreModel[i][0] = '\0';
        g_iRestoreDisplay[i]  = -1;
    }

    // After a map change the character-to-model mapping may differ, so clear all pending injection records
    for (int i = 0; i < CHAR_COUNT; i++)
    {
        g_sPendingModel[i][0] = '\0';
        g_iPendingTick[i]     = -1;
        g_iPendingOwner[i]    = 0;
    }

    g_iCapturedChar      = -1;

    // Map-change pre-mark: set by ChangeLevelNow Post only when CDirector actually entered a transition,
    // and re-verified here against CDirector::IsInTransition() so non-transition map loads never skip spawn injection.
    g_bInTransition      = g_bPendingTransition && IsInTransition();
    g_bPendingTransition = false;
    g_bTransitionCompleted = false;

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
    // Read the custom model configuration once more after the cfg has run (on first start OnMapStart may precede the cfg)
    RefreshConfiguredModels(true);

    DebugPrint("[IdentityManager] l4d2_survivor_set_manager current index pool=%d", GetSurvivorSetNow());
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
    {
        DHookDisableDetour(g_hDH_HandleJoinTeam, false, Hook_HandleJoinTeam_Pre);
        DHookDisableDetour(g_hDH_HandleJoinTeam, true, Hook_HandleJoinTeam_Post);
    }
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
        DHookDisableDetour(g_hDH_TransitionEnd, false, Hook_TransitionEnd_Pre);
    if (g_hDH_TransitionRestore != null)
    {
        DHookDisableDetour(g_hDH_TransitionRestore, false, Hook_TransitionRestore_Pre);
        DHookDisableDetour(g_hDH_TransitionRestore, true, Hook_TransitionRestore_Post);
    }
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

    // ★ Windows thiscall detours must register every parameter precisely with DHookAddParam.
    //   DHooks uses the parameter count/size to compute how many bytes the callee pops (GetPopSize); when the function returns it
    //   restores ESP by that size to find the original return address (CHook::GetReturnAddress).
    //   If one 4-byte parameter is missing, ESP will be off by 4 bytes and the log shows:
    //     [DHOOKS] FATAL: Failed to find return address of original function...
    //   then DHooks jumps to NULL (EIP=0) and crashes the server.
    //   Linux x86 uses caller cleanup (GetPopSize=0), so the same omission only shows up on Windows;
    //   when modifying/adding hooks, always check the parameter count against the L4D2 source signature; do not delete AddParam as "dead code".
    InitSetDetection(hConf);

    // Enable "transition skip" only when CDirector is really in a transition.
    // A newly created map/first load also calls CreateInfo/Restore, so this cannot be decided by the function name alone.
    GameData gd = view_as<GameData>(hConf);
    g_pDirector = gd.GetAddress("CDirector");

    // Platform detection prefers the OS offset from the gamedata (linux=1 / windows=0).
    // The L4D_GetServerOS return value is wrong on Linux in some Left4DHooks versions,
    // which would wrongly take the Windows-only signatures; fall back to native detection only when the OS offset is missing.
    int  osOffset         = gd.GetOffset("OS");
    bool isWindowsServer  = (osOffset == 0 || osOffset == 1) ? (osOffset == 0) : ServerIsWindows();
    if (DebugOn())
        DebugPrint("[IdentityManager] platform detection: %s (OS offset=%d)",
                      isWindowsServer ? "Windows" : "Linux", osOffset);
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

    g_hDH_ReplaceWithBot = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_CBaseEntity, ThisPointer_CBaseEntity);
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
    if (isWindowsServer)
    {
        g_hDH_ChangeTeam = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_CBaseEntity);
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
            // Some older environments (or mismatched signatures) have no ChangeTeam signature: the inlined ChangeTeam path is unavailable,
            // so just skip it; this should not be treated as a plugin load error.
            if (DebugOn())
                DebugPrint("[IdentityManager] CTerrorPlayer::ChangeTeam signature unavailable, skipping Windows inline hook");
            g_hDH_ChangeTeam = null;
        }
    }

    // All team changes eventually enter CCSPlayer::ChangeTeam.
    // Windows NextBotCreatePlayerBot fake clients may go directly through here without entering SetCharacter;
    // on Linux it is also the unified entry for direct joins / queued fallback, so both platforms keep this hook.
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

    g_hDH_TakeOverBot = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Bool, ThisPointer_CBaseEntity);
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

    g_hDH_HandleJoinTeam = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Bool, ThisPointer_CBaseEntity);
    if (g_hDH_HandleJoinTeam != null
        && DHookSetFromConf(g_hDH_HandleJoinTeam, hConf, SDKConf_Signature, "CTerrorPlayer::HandleCommand_JoinTeam"))
    {
        DHookAddParam(g_hDH_HandleJoinTeam, HookParamType_Int);
        DHookAddParam(g_hDH_HandleJoinTeam, HookParamType_Int);
        DHookAddParam(g_hDH_HandleJoinTeam, HookParamType_Bool);
        if (!DHookEnableDetour(g_hDH_HandleJoinTeam, false, Hook_HandleJoinTeam_Pre))
            LogError("DHookEnableDetour(HandleCommand_JoinTeam, Pre) failed");
        if (!DHookEnableDetour(g_hDH_HandleJoinTeam, true, Hook_HandleJoinTeam_Post))
            LogError("DHookEnableDetour(HandleCommand_JoinTeam, Post) failed");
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

    // ---- Small-room rescue closet: exact Pre point for InputRescue ----
    StartPrepSDKCall(SDKCall_Entity);
    if (PrepSDKCall_SetFromConf(hConf, SDKConf_Signature, "CSurvivorRescue::GetSurvivor"))
    {
        PrepSDKCall_SetReturnInfo(SDKType_CBaseEntity, SDKPass_Pointer);
        g_hSDK_GetRescueSurvivor = EndPrepSDKCall();
    }
    if (g_hSDK_GetRescueSurvivor == null)
        LogError("Failed to create CSurvivorRescue::GetSurvivor SDKCall");

    g_hDH_InputRescue = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_InputRescue != null
        && DHookSetFromConf(g_hDH_InputRescue, hConf, SDKConf_Signature, "CSurvivorRescue::InputRescue"))
    {
        // InputRescue(inputdata_t &inputdata): one 4-byte reference parameter.
        // Windows thiscall pops 4 bytes in the callee (ret 4); it must be registered, otherwise the stack is misaligned on return and crashes.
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
        DHookEnableDetour(g_hDH_TransitionEnd, false, Hook_TransitionEnd_Pre);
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

    // ---- Revive: only the defibrillator needs to skip spawn-time identity changes ----
    g_hDH_OnRevivedByDefib = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_OnRevivedByDefib != null
        && DHookSetFromConf(g_hDH_OnRevivedByDefib, hConf, SDKConf_Signature, "CTerrorPlayer::OnRevivedByDefibrillator"))
    {
        // OnRevivedByDefibrillator(CTerrorPlayer *pSavior, CSurvivorDeathModel *pDeathModel):
        // two 4-byte pointer parameters. Windows thiscall pops 8 bytes in the callee (ret 8); they must be registered;
        // omitting them makes DHooks fail to restore ESP on defibrillator revive and jump to NULL, crashing.
        DHookAddParam(g_hDH_OnRevivedByDefib, HookParamType_CBaseEntity);
        DHookAddParam(g_hDH_OnRevivedByDefib, HookParamType_CBaseEntity);
        DHookEnableDetour(g_hDH_OnRevivedByDefib, false, Hook_OnRevivedByDefib_Pre);
    }
    else
    {
        LogError("Failed to create OnRevivedByDefibrillator detour");
        g_hDH_OnRevivedByDefib = null;
    }

    DebugPrint("[IdentityManager] base detours ready: SetCharacter / ReplaceWithBot / ChangeTeam / TakeOverBot / JoinTeam / InputRescue / RoundRespawn / Restore / Transition / Defib");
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
 * ★ Always read from l4d2_survivor_set_manager's L4D2_SurvivorSet_GetEffective();
 *   only if that native returns an abnormal value, fall back to the survivor_set in the map mission.
 *
 * Returns: 1 = L4D1 (0-3 = Bill/Zoey/Louis/Francis)
 *          2 = L4D2 (0-7 = Nick...Louis)
 */
int GetSurvivorSetNow()
{
    // ★ Unified source of truth: directly read the current effective index pool of l4d2_survivor_set_manager.
    //   Do not duplicate cvar + mission checks in this plugin; avoid two diverging rule sets.
    int effective = L4D2_SurvivorSet_GetEffective();
    if (effective == 1 || effective == 2)
        return effective;

    // Defensive fallback (normally the native only returns 1 or 2)
    return (ReadMissionSurvivorSet() == 1) ? 1 : 2;
}

/**
 * Print the current index pool once (only when debug is enabled)
 */
void LogMapSetOnce()
{
    if (!DebugOn())
        return;

    int    set  = GetSurvivorSetNow();
    int    missionSet = ReadMissionSurvivorSet();

    char   source[64];
    FormatEx(source, sizeof(source), "manager_v=%d mission=%d", set, missionSet);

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
    // The map mission's survivor_set does not change within the same map, so cache it per map;
    // avoid calling GetMissionInfo + KeyValues::GetInt on every log/character conversion.
    if (g_iMissionSetCache == 1 || g_iMissionSetCache == 2)
        return g_iMissionSetCache;

    if (g_hSDK_GetMissionInfo == null || g_hSDK_KeyValues_GetInt == null)
        return 2;

    Address pMissionInfo = SDKCall(g_hSDK_GetMissionInfo);
    if (pMissionInfo == Address_Null)
        return 2;

    int set = SDKCall(g_hSDK_KeyValues_GetInt, pMissionInfo, "survivor_set", 2);
    if (set != 1 && set != 2)
        set = 2;

    g_iMissionSetCache = set;
    return set;
}

/**
 * Clear the pending model registered for a character in this context (only the record consumed by this entity).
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

/**
 * Clear all pending model records consumed by an entity (called on ptr restore).
 */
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

/**
 * Clean pending models older than PENDING_SAFE_TICKS (leak fallback).
 */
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

/**
 * Register a model as a "pending injection model" (one-shot).
 *
 * Used by: jointeam3 records, handoff capture, defibrillator, rescue closet, RoundRespawn, ptr takeover, etc.
 * Only the latest entry per character is kept; cleaned up by PopCtx, Frame, or the safety window after handoff/spawn ends.
 */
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
//  Custom survivor models
// ============================================================================
/**
 * Ensure the model is precached; if not cached, try PrecacheModel.
 * Returns false on failure; callers must fall back, never call SetEntityModel directly.
 */
bool EnsureModelPrecached(const char[] model)
{
    if (model[0] == '\0')
        return false;

    if (IsModelPrecached(model))
        return true;

    int index = PrecacheModel(model, true);
    return (index > 0) || IsModelPrecached(model);
}

/**
 * Read and cache the 8 custom model cvars; optionally precache immediately.
 */
void RefreshConfiguredModels(bool doPrecache)
{
    for (int i = 0; i < CHAR_COUNT; i++)
    {
        g_sConfiguredModels[i][0] = '\0';

        if (g_cvCustomModel[i] == null)
            continue;

        char model[128];
        g_cvCustomModel[i].GetString(model, sizeof(model));
        TrimString(model);

        if (model[0] == '\0')
            continue;

        // Only accept .mdl under models/, reject infected models
        if (StrContains(model, "models/", false) != 0
            || StrContains(model, ".mdl", false) == -1
            || StrContains(model, "models/infected/", false) != -1)
        {
            LogError("Character %d(%s) custom model path invalid (must be models/...mdl and not an infected model): \"%s\"",
                     i, g_sCharNames[i], model);
            continue;
        }

        // Reject conflicts with other characters' standard/configured models, avoiding character detection and duplicate-count ambiguity
        bool conflict = false;
        for (int j = 0; j < CHAR_COUNT; j++)
        {
            if (j == i)
                continue;

            if (strcmp(model, g_sCharModels[j], false) == 0
                || (g_sLightModels[j][0] != '\0' && strcmp(model, g_sLightModels[j], false) == 0)
                || (g_sConfiguredModels[j][0] != '\0'
                    && strcmp(model, g_sConfiguredModels[j], false) == 0))
            {
                conflict = true;
                break;
            }
        }
        if (conflict)
        {
            LogError("Character %d(%s) custom model conflicts with another character's model, ignored: \"%s\"",
                     i, g_sCharNames[i], model);
            continue;
        }

        if (doPrecache && !EnsureModelPrecached(model))
        {
            LogError("Character %d(%s) custom model precache failed, ignored: \"%s\"",
                     i, g_sCharNames[i], model);
            continue;
        }

        strcopy(g_sConfiguredModels[i], sizeof(g_sConfiguredModels[]), model);
    }
}

/**
 * Look up the display character index from a model path.
 * Matches in order: standard models, explicitly configured models, runtime-learned custom models.
 */
int CharacterForModel(const char[] model)
{
    if (model[0] == '\0')
        return -1;

    for (int i = 0; i < CHAR_COUNT; i++)
    {
        if (strcmp(model, g_sCharModels[i], false) == 0)
            return i;
    }

    for (int i = 0; i < CHAR_COUNT; i++)
    {
        if (g_sLightModels[i][0] != '\0'
            && strcmp(model, g_sLightModels[i], false) == 0)
            return i;
    }

    for (int i = 0; i < CHAR_COUNT; i++)
    {
        if (g_sConfiguredModels[i][0] != '\0'
            && strcmp(model, g_sConfiguredModels[i], false) == 0)
            return i;
    }

    for (int i = 0; i < CHAR_COUNT; i++)
    {
        if (g_sKnownModels[i][0] != '\0'
            && strcmp(model, g_sKnownModels[i], false) == 0)
            return i;
    }

    return -1;
}

/**
 * Whether this is a custom survivor model that may be preserved (non-empty, not infected).
 */
bool IsCustomModelCandidate(const char[] model)
{
    return (model[0] != '\0' && StrContains(model, "models/infected/", false) == -1);
}

/**
 * Learn the "character -> custom model" mapping from actual survivor models.
 * Explicit cvar configuration takes priority and is never overwritten by auto-learning; standard models are not written to the custom table.
 */
void LearnKnownModel(int displayChar, const char[] model)
{
    if (displayChar < 0 || displayChar >= CHAR_COUNT || model[0] == '\0')
        return;

    if (StrContains(model, "models/infected/", false) != -1)
        return;

    if (g_sConfiguredModels[displayChar][0] != '\0')
        return;

    // Standard/light models are engine built-in appearances: do not write them to the custom table, and do not clear previously learned custom mappings
    // (otherwise showing the default model once would forget the custom model).
    for (int i = 0; i < CHAR_COUNT; i++)
    {
        if (strcmp(model, g_sCharModels[i], false) == 0)
            return;
        if (g_sLightModels[i][0] != '\0' && strcmp(model, g_sLightModels[i], false) == 0)
            return;

        if (g_sConfiguredModels[i][0] != '\0'
            && strcmp(model, g_sConfiguredModels[i], false) == 0)
            return;

        if (g_sKnownModels[i][0] != '\0'
            && strcmp(model, g_sKnownModels[i], false) == 0)
            return;
    }

    strcopy(g_sKnownModels[displayChar], sizeof(g_sKnownModels[]), model);

    if (DebugOn())
        DebugPrint("[IdentityFix] learned custom character model: character=%d(%s) model=%s",
                      displayChar, g_sCharNames[displayChar], model);
}
/**
 * Resolve the model a display character should use: explicit config > learned custom > map default model.
 */
void ResolveModelForIndex(int displayChar, char[] buf, int maxlen)
{
    if (displayChar < 0 || displayChar >= CHAR_COUNT)
    {
        buf[0] = '\0';
        return;
    }

    if (g_sConfiguredModels[displayChar][0] != '\0')
    {
        strcopy(buf, maxlen, g_sConfiguredModels[displayChar]);
        return;
    }

    if (g_sKnownModels[displayChar][0] != '\0')
    {
        strcopy(buf, maxlen, g_sKnownModels[displayChar]);
        return;
    }

    DefaultModelForIndex(displayChar, buf, maxlen);
}

// ============================================================================
//  Scope stack
// ============================================================================
// Injection log dedup: records the "injection target character" already printed last time.
// The engine calls SetCharacter several times in a row within the same spawn flow (each time resetting the character to its default),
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

        // ★ Handoff finished: drop this pending injection record (one-shot semantics)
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
 * Record the real model currently used by an entity's character (reused later during the handoff)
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

    // Record the real model and learn the character's custom model mapping
    int displayChar = ToDisplayChar(character);
    if (displayChar >= 0 && displayChar < CHAR_COUNT)
        LearnKnownModel(displayChar, model);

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
public MRESReturn Hook_InputRescue_Pre(int pThis, DHookParam hParams)
{
    if (!Enabled())
        return MRES_Ignored;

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

            // Rescue closet spawns keep the current identity; first clear any stale new-survivor binding.
            ReleaseNewChar(target);
            g_bNeedModel[target] = false;

            int c           = GetEntProp(target, Prop_Send, "m_survivorCharacter");
            if (c >= 0 && c < CHAR_COUNT)
            {
                g_iRescueChar[target]     = c;
                g_sRescueModel[target][0] = '\0';
                char model[128];
                GetClientModel(target, model, sizeof(model));
                if (model[0] != '\0' && StrContains(model, "models/infected/", false) == -1)
                {
                    strcopy(g_sRescueModel[target], sizeof(g_sRescueModel[]), model);
                    LearnKnownModel(ToDisplayChar(c), model);
                }
            }

            DebugPrint("[IdentityManager] InputRescue Pre: rescueEnt=%d target=%d alive=%d char=%d model=%s",
                          pThis, target, IsPlayerAlive(target), g_iRescueChar[target], g_sRescueModel[target]);
        }
    }
    return MRES_Ignored;
}

public MRESReturn Hook_InputRescue_Post(int pThis, DHookParam hParams)
{
    if (!Enabled())
        return MRES_Ignored;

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

    // Record the saved model: RestoreModelData in PlayerSaveData::Restore only restores models in the native
    // SurvivorModels list; custom paths need us to restore them after the restore completes.
    g_sRestoreModel[player][0] = '\0';
    g_iRestoreDisplay[player]  = -1;
    if (savedChar >= 0 && savedChar < CHAR_COUNT)
    {
        g_iRestoreDisplay[player] = ToDisplayChar(savedChar);
        if (savedModel[0] != '\0' && StrContains(savedModel, "models/infected/", false) == -1)
        {
            strcopy(g_sRestoreModel[player], sizeof(g_sRestoreModel[]), savedModel);
            LearnKnownModel(g_iRestoreDisplay[player], savedModel);
        }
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

    bool wasHandoff = g_bPtrHandoff[client];

    g_bSaveDataRestore[client]    = false;
    g_bPtrHandoff[client]         = false;
    g_iPtrHandoffChar[client]     = -1;
    g_sPtrHandoffModel[client][0] = '\0';

    // Takeover during transition: Post's handoff logic already applied the model for the takeover target, so do not override it with the saved model.
    // Normal save restore / non-first-map wipe restore: restore the configured/saved/learned custom model.
    if (!wasHandoff)
        ApplyRestoredModel(client);

    g_sRestoreModel[client][0] = '\0';
    g_iRestoreDisplay[client]  = -1;

    if (DebugOn())
        DebugPrint("[IdentityManager] ptr clear: ent=%d", client);
}

/**
 * Restore the model after the save restore completes (without changing the character).
 * Priority: explicit configured model > saved ModelName (when the character matches) > learned custom model.
 */
void ApplyRestoredModel(int client)
{
    if (!Enabled() || client < 1 || client > MaxClients || !IsClientInGame(client))
        return;

    if (GetClientTeam(client) != 2)
        return;

    int character = GetEntProp(client, Prop_Send, "m_survivorCharacter");
    if (character < 0 || character >= CHAR_COUNT)
        return;

    int displayChar = ToDisplayChar(character);
    if (displayChar < 0 || displayChar >= CHAR_COUNT)
        displayChar = character;

    char wantModel[128];
    wantModel[0] = '\0';

    if (g_sConfiguredModels[displayChar][0] != '\0')
    {
        strcopy(wantModel, sizeof(wantModel), g_sConfiguredModels[displayChar]);
    }
    else if (g_iRestoreDisplay[client] == displayChar && g_sRestoreModel[client][0] != '\0')
    {
        strcopy(wantModel, sizeof(wantModel), g_sRestoreModel[client]);
    }
    else if (g_sKnownModels[displayChar][0] != '\0')
    {
        strcopy(wantModel, sizeof(wantModel), g_sKnownModels[displayChar]);
    }

    if (wantModel[0] == '\0')
        return;

    char current[128];
    GetClientModel(client, current, sizeof(current));
    if (strcmp(current, wantModel, false) == 0)
        return;

    if (!EnsureModelPrecached(wantModel))
        return;

    g_bInModelSet = true;
    SetEntityModel(client, wantModel);
    g_bInModelSet = false;

    if (DebugOn())
        DebugPrint("[IdentityManager] model restored after save restore: ent=%d char=%d model=%s", client, character, wantModel);
}

public MRESReturn Hook_RoundRespawn_Pre(int pThis)
{
    g_bInRoundRespawn = true;

    if (pThis >= 1 && pThis <= MaxClients)
    {
        g_iRoundRespawnChar[pThis]     = -1;
        g_sRoundRespawnModel[pThis][0] = '\0';
    }

    if (pThis >= 1 && pThis <= MaxClients && IsClientInGame(pThis)
        && GetClientTeam(pThis) == 2)
    {
        // ★ Wipe restart keeps the current identity: clear the new-survivor binding left by the previous round,
        //   otherwise Post would change the character back to the previous round's least-duplicated pick using the stale g_iNewChar.
        ReleaseNewChar(pThis);
        g_bNeedModel[pThis] = false;

        int c = GetEntProp(pThis, Prop_Send, "m_survivorCharacter");
        if (c >= 0 && c < CHAR_COUNT)
        {
            g_iRoundRespawnChar[pThis]     = c;
            g_sRoundRespawnModel[pThis][0] = '\0';
            char model[128];
            GetClientModel(pThis, model, sizeof(model));
            if (model[0] != '\0' && StrContains(model, "models/infected/", false) == -1)
            {
                strcopy(g_sRoundRespawnModel[pThis], sizeof(g_sRoundRespawnModel[]), model);
                LearnKnownModel(ToDisplayChar(c), model);
            }

            DebugPrint("[IdentityManager] RoundRespawn Pre: ent=%d saved identity=%d(%s) model=%s",
                          pThis, c, g_sCharNames[c], g_sRoundRespawnModel[pThis]);
        }
    }
    return MRES_Ignored;
}

public MRESReturn Hook_RoundRespawn_Post(int pThis)
{
    DebugPrint("[IdentityManager] RoundRespawn Post: ent=%d", pThis);

    if (pThis >= 1 && pThis <= MaxClients)
    {
        ClearContextPendingModel(g_iRoundRespawnChar[pThis], pThis);
        RequestFrame(Frame_ClearRoundRespawn, pThis);
    }

    g_bInRoundRespawn = false;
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

public MRESReturn Hook_ChangeLevelNow_Post(Address pThis)
{
    if (!IsInTransition())
        return MRES_Ignored;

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

public MRESReturn Hook_TransitionEnd_Pre()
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

public MRESReturn Hook_OnRevivedByDefib_Pre(int pThis, DHookParam hParams)
{
    if (!Enabled() || pThis < 1 || pThis > MaxClients)
        return MRES_Ignored;

    CleanupExpiredPendingModels();
    // Defibrillator Spawn must keep the current identity; first clear any stale new-survivor binding.
    ReleaseNewChar(pThis);
    g_bNeedModel[pThis] = false;

    // Record the current model: Spawn may reset a custom/light model to the default model; Post restores it via pending.
    int c = GetEntProp(pThis, Prop_Send, "m_survivorCharacter");
    if (c >= 0 && c < CHAR_COUNT)
    {
        char model[128];
        GetClientModel(pThis, model, sizeof(model));
        if (model[0] != '\0' && StrContains(model, "models/infected/", false) == -1)
        {
            LearnKnownModel(ToDisplayChar(c), model);
            SeedPendingModel(c, model);
            g_bNeedModel[pThis] = true;
        }
    }

    g_bReviveSkip[pThis] = true;

    // OnRevivedByDefibrillator spawns synchronously to complete the spawn; clear the skip flag on the next frame as a fallback,
    // so g_bReviveSkip does not linger forever if the player_spawn event has an invalid userid.
    RequestFrame(Frame_ClearReviveSkip, pThis);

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
    //   ReplaceWithBot is also triggered on the bot itself (a side effect of the engine's internal flow),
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
        int top = g_iCtxDepth - 1;

        // Windows ChangeTeam Pre may push CTX_BOT_ONLY for the same player first;
        // if ReplaceWithBot is not inlined in this build, we enter nested here.
        // In that case copy the top-level context to pair with Post; do not push CTX_NONE, or the handoff identity/model would be swallowed.
        if (g_iCtxKind[top] == CTX_BOT_ONLY && g_iCtxSource[top] == pThis
            && g_iCtxChar[top] >= 0 && g_iCtxChar[top] < CHAR_COUNT)
        {
            PushCtx(g_iCtxSource[top], g_iCtxChar[top], CTX_BOT_ONLY);

            if (DebugOn())
                DebugPrint("[IdentityFix] ReplaceWithBot: client=%d matched ChangeTeam handoff context, copying context (stack depth=%d)",
                              pThis, g_iCtxDepth);
            return MRES_Ignored;
        }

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
//  ChangeTeam: Windows inline ReplaceWithBot entry
// ============================================================================
public MRESReturn Hook_ChangeTeam_Pre(int pThis, DHookParam hParams)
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

    // Direct survivor join: mark it and do not PushCtx.
    // Otherwise SetCharacter runs inside CTX_NONE and is silently skipped.
    if (!IsFakeClient(pThis) && targetTeam == 2 && oldTeam != 2)
    {
        g_bDirectJoinPending[pThis]   = true;
        g_bSkipCTChangeTeamCtx[pThis] = true;
        return MRES_Ignored;
    }

    // Fake clients do not record identity here and must not PushCtx.
    // Windows NextBotCreatePlayerBot enters TakeOverBot / ChangeTeam as a fake client;
    // if these paths PushCtx without a matching Post,
    // g_iCtxDepth would be permanently raised, and later SetCharacter calls would be silently swallowed by CTX_NONE.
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

    // Note: the jointeam3 return identity record (g_iSavedChar) and the "leave and replace with Bot" here are two different things.
    // Even with a return record, we must still build the handoff context for the replaced-out Bot, otherwise the custom model would be lost.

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

public MRESReturn Hook_ChangeTeam_Post(int pThis, DHookParam hParams)
{
    if (!Enabled())
        return MRES_Ignored;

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
 * When the Windows inline ChangeTeam / fake client initialization did not go through SetCharacter,
 * assign identity and model once on the next frame after the team change completes.
 */
void QueueIdentityAssignment(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client))
        return;

    if (g_bIdentityAssignQueued[client])
        return;

    g_bIdentityAssignQueued[client] = true;

    if (DebugOn())
        DebugPrint("[IdentityFix] QueueIdentityAssignment: client=%d", client);

    // Pass the entity index directly: GetClientUserId can be 0 for some fake clients.
    RequestFrame(Frame_ApplyIdentityAssignment, client);
}

/**
 * All team changes eventually enter CCSPlayer::ChangeTeam.
 * Windows NextBotCreatePlayerBot fake clients only take this path,
 * never entering CTerrorPlayer::ChangeTeam, and not necessarily entering SetCharacter.
 *
 * Queue the next-frame check directly from Pre; do not rely on Post, because other plugins may also
 * intercept the same function with DynamicDetour.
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

public void Frame_ApplyIdentityAssignment(int client)
{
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

    // Transition / handoff scope / jointeam3 record/restore contexts: handled by their own dedicated logic; the fallback must not overwrite.
    if (g_bInTransition || IsInTransition() || g_iCtxDepth > 0 || g_iSavedChar[client] >= 0)
        return;

    // The engine has already entered the SetCharacter spawn path: do not overwrite with the fallback.
    // Includes: normal Linux spawn, player taking over a Bot, Bot taking over after a player leaves.
    if (g_bEngineIdentitySet[client])
        return;

    // Identity in these contexts is owned by transition/restore/revive logic and must not be rewritten here.
    if (g_bSaveDataRestore[client] || g_bPtrHandoff[client])
        return;
    if (g_bInRoundRespawn || g_bReviveSkip[client] || g_bInputRescue)
        return;

    // Early injection already decided the character, but the engine did not enter SetCharacter:
    // sync m_survivorCharacter, model, and bot name to the decided character.
    if (g_iNewChar[client] >= 0)
    {
        int displayChar  = g_iNewChar[client];
        int engineChar   = ToEngineChar(displayChar);
        g_bNeedModel[client] = false;

        if (GetEntProp(client, Prop_Send, "m_survivorCharacter") != engineChar)
            SetEntProp(client, Prop_Send, "m_survivorCharacter", engineChar);

        char model[128];
        ResolveModelForIndex(displayChar, model, sizeof(model));

        if (!EnsureModelPrecached(model))
        {
            DefaultModelForIndex(displayChar, model, sizeof(model));
            if (!EnsureModelPrecached(model))
            {
                SyncBotNameToCharacter(client, engineChar);
                return;
            }
        }

        char current[128];
        GetClientModel(client, current, sizeof(current));
        if (strcmp(current, model, false) != 0)
        {
            g_bInModelSet = true;
            SetEntityModel(client, model);
            g_bInModelSet = false;
        }

        SyncBotNameToCharacter(client, engineChar);
        return;
    }

    int chosen = LeastCharFor(client);
    if (chosen < 0 || chosen >= CHAR_COUNT)
        return;

    char model[128];
    ResolveModelForIndex(chosen, model, sizeof(model));
    if (!EnsureModelPrecached(model))
    {
        DefaultModelForIndex(chosen, model, sizeof(model));
        if (!EnsureModelPrecached(model))
            return;
    }

    g_iNewChar[client]   = chosen;
    g_fNewCharAt[client] = GetGameTime();

    int engineChar = ToEngineChar(chosen);
    SetEntProp(client, Prop_Send, "m_survivorCharacter", engineChar);

    g_bInModelSet = true;
    SetEntityModel(client, model);
    g_bInModelSet = false;

    // Decide whether renaming is needed by the actual name, avoiding userinfo updates even when the name is already correct.
    SyncBotNameToCharacter(client, engineChar);

    if (DebugOn())
    {
        char name[32];
        CharNameForIndex(chosen, name, sizeof(name));
        DebugPrint("[IdentityFix] Frame_Apply assigned a new survivor: ent=%d fake=%d least-duplicated character %d(%s)",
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

/**
 * Find the target Bot for "a spectating player takes over after the Bot dies".
 *
 * In the source, SurvivorBot::Event_Killed: if the Bot has a spectator, it first switches the Bot to spectator,
 * then directly calls humanSpectator->HandleCommand_JoinTeam(TEAM_SURVIVOR, deadCharacter),
 * bypassing CTerrorPlayer::TakeOverBot. At that point the dead Bot's m_humanSpectatorUserID
 * still points to that player, and the Bot is no longer on the survivor team / is dead.
 *
 * @return client index of the dead reserved Bot; 0 if none
 */
int FindDeadTakeoverBot(int client)
{
    int userid = GetClientUserId(client);
    if (userid <= 0)
        return 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == client || !IsClientInGame(i) || !IsFakeClient(i))
            continue;

        if (GetEntProp(i, Prop_Send, "m_humanSpectatorUserID") != userid)
            continue;

        // Takeover of a normal living Bot is handled by the TakeOverBot context; only match dead/left-team Bots here
        if (GetClientTeam(i) == 2 && IsPlayerAlive(i))
            continue;

        int c = GetEntProp(i, Prop_Send, "m_survivorCharacter");
        if (c >= 0 && c < CHAR_COUNT)
            return i;
    }

    return 0;
}

/**
 * Spectating player takes over a dead Bot: inherit the dead Bot's character and model, avoiding being treated as a "brand-new spawn" and changed to the least-duplicated character.
 */
void PreserveDeadBotTakeover(int client)
{
    if (!Enabled() || client < 1 || client > MaxClients || !IsClientInGame(client))
        return;

    if (IsFakeClient(client) || GetClientTeam(client) == 2)
        return;

    if (g_iCtxDepth > 0 || g_iSavedChar[client] >= 0)
        return;

    if (g_bInTransition || IsInTransition() || g_bSaveDataRestore[client]
        || g_bInRoundRespawn || g_bInputRescue || g_bReviveSkip[client])
        return;

    int target = FindDeadTakeoverBot(client);
    if (target <= 0)
        return;

    int character = GetEntProp(target, Prop_Send, "m_survivorCharacter");
    if (character < 0 || character >= CHAR_COUNT)
        return;

    int displayChar = ToDisplayChar(character);
    if (displayChar < 0 || displayChar >= CHAR_COUNT)
        return;

    char model[128];
    GetClientModel(target, model, sizeof(model));

    // Clear the old binding and enter the following SetCharacter flow with the target Bot's identity
    ReleaseNewChar(client);
    g_iNewChar[client]   = displayChar;
    g_fNewCharAt[client] = GetGameTime();
    g_bNeedModel[client] = true;

    if (model[0] != '\0' && StrContains(model, "models/infected/", false) == -1)
    {
        LearnKnownModel(displayChar, model);
        SeedPendingModel(character, model);
    }

    if (DebugOn())
    {
        char name[32];
        CharNameForIndex(displayChar, name, sizeof(name));
        DebugPrint("[IdentityFix] Spectating player takes over dead Bot: ent=%d inheriting Bot=%d identity=%d(%s) model=%s",
                      client, target, displayChar, name,
                      (model[0] != '\0') ? model : "(none)");
    }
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
    // This is not a real player takeover; do not PushCtx here, otherwise an unpaired Post would
    // permanently raise the context stack and cause later SetCharacter calls to be silently skipped at CTX_NONE.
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

    // ★ A new takeover must use the taken-over Bot's identity:
    //   the player may have just triggered jointeam3 (especially when rejected) in the same frame;
    //   discard that stale record, otherwise SetCharacter Pre would apply the old identity to the new Bot.
    if (g_iSavedChar[pThis] >= 0)
    {
        if (DebugOn())
            DebugPrint("[IdentityFix] TakeOverBot: clearing stale jointeam3 record ent=%d saved=%d (new takeover wins)",
                          pThis, g_iSavedChar[pThis]);
        ClearJoinTeam3Record(pThis);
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
    if (!Enabled())
        return MRES_Ignored;

    // Matches the fake-client branch in Pre: no PushCtx was performed.
    if (pThis >= 1 && pThis <= MaxClients && IsFakeClient(pThis))
        return MRES_Ignored;

    PopCtx();
    LogUnexpectedSurvivorModel(pThis, "TakeOverBot_Post");
    return MRES_Ignored;
}

void LogUnexpectedSurvivorModel(int client, const char[] reason)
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
    LogError("[IdentityManager] Unexpected survivor model (%s): ent=%d fake=%d char=%d model=\"%s\" (not overwritten)",
             reason, client, IsFakeClient(client) ? 1 : 0, character, current);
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
 * This plugin decides the character during spawn using similar rules; l4d2_survivor_identity_setleast still independently handles
 * the runtime sm_setleast; the two take effect on their own and do not call each other:
 *   Env 1  L4D2 map                              -> 0,1,2,3,4,5,6,7
 *   Env 2  L4D1 map (character pool unmodified)  -> 7,6,5,4,3,2,1,0
 *   Env 3  L4D1 map (character pool set to L4D2) -> 0,1,2,3,4,5,6,7
 *   l4d1_home=1 and the map is originally L4D1   -> 4,5,6,7,0,1,2,3
 *
 * @return  true = the SetCharacter character parameter was modified via DHookSetParam;
 *          the caller must return MRES_ChangedOverride for the parameter change to take effect.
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

    int engineChar = ToEngineChar(displayChar);
    int current    = hParams.Get(1);
    bool changed   = false;

    // ★ The engine calls SetCharacter several times during one spawn (each call resets the character),
    //   so as long as it hasn't been released, set it back to our decided identity every time.
    if (current != engineChar)
    {
        DHookSetParam(hParams, 1, engineChar);
        changed = true;
        g_iInjectTotal++;

        if (DebugOn())
        {
            char name[32];
            CharNameForIndex(displayChar, name, sizeof(name));
            DebugPrint("[IdentityFix] New survivor: ent=%d injecting least-duplicated character %d(%s) (engine index=%d, current=%d)",
                          client, displayChar, name, engineChar, current);
        }
    }

    // No longer pre-seed the default model: SetCharacter Post completes it via DefaultModelForIndex.
    // Pre-seeding would leave an unconsumed pending entry on the new-survivor path.
    g_bNeedModel[client] = true;
    return changed;
}

/**
 * Rename the Bot so its name matches the character.
 */
void RenameBotToCharacter(int client, int displayChar)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client))
        return;

    if (!IsFakeClient(client))
        return;

    if (displayChar < 0 || displayChar >= CHAR_COUNT)
        return;

    char wantName[32];
    strcopy(wantName, sizeof(wantName), g_sCharNames[displayChar]);

    if (DebugOn())
    {
        char oldName[64];
        GetClientName(client, oldName, sizeof(oldName));
        DebugPrint("[IdentityFix] Bot rename: ent=%d \"%s\" -> \"%s\"",
                      client, oldName, wantName);
    }

    g_bBlockUserMsg = true;
    SetClientInfo(client, "name", wantName);
    g_bBlockUserMsg        = false;
}

/**
 * Queue a "next-frame name check" for a Bot.
 * The engine calls SetCharacter several times in the same spawn and may temporarily set the name back to the old character;
 * one per-client flag merges all requests in this frame, and the name is corrected once on the next frame for the final character.
 */
void RequestBotNameSync(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    if (g_bBotNameSyncQueued[client])
        return;

    g_bBotNameSyncQueued[client] = true;
    RequestFrame(Frame_SyncBotName, client);
}

/**
 * Check the Bot's actual name once on the next frame; rename only if it does not match.
 * The two SetCharacter calls in the same spawn and player_spawn merge into this one check.
 */
public void Frame_SyncBotName(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    g_bBotNameSyncQueued[client] = false;

    if (!Enabled() || !IsClientInGame(client) || !IsFakeClient(client) || GetClientTeam(client) != 2)
        return;

    int engineChar = GetEntProp(client, Prop_Send, "m_survivorCharacter");
    if (engineChar < 0 || engineChar >= CHAR_COUNT)
        return;

    char currentModel[128];
    GetClientModel(client, currentModel, sizeof(currentModel));
    int displayChar = CharacterForModel(currentModel);
    if (displayChar < 0 || displayChar >= CHAR_COUNT)
        displayChar = ToDisplayChar(engineChar);
    if (displayChar < 0 || displayChar >= CHAR_COUNT)
        return;

    char wantName[32];
    strcopy(wantName, sizeof(wantName), g_sCharNames[displayChar]);

    char currentName[64];
    if (GetClientName(client, currentName, sizeof(currentName))
        && strcmp(currentName, wantName, false) == 0)
        return;

    RenameBotToCharacter(client, displayChar);
}

/**
 * Bot name sync entry: only queue the next-frame check, do not rename immediately here.
 * This way multiple SetCharacter calls in one spawn trigger only one actual rename.
 */
void SyncBotNameToCharacter(int client, int engineChar)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client) || !IsFakeClient(client))
        return;

    int displayChar = ToDisplayChar(engineChar);
    if (displayChar < 0 || displayChar >= CHAR_COUNT)
        return;

    RequestBotNameSync(client);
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

    g_iNewChar[client]   = -1;
    g_fNewCharAt[client] = 0.0;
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
    if (client <= 0 || client > MaxClients)
        return;

    // After the spawn completes, queue one next-frame Bot name check: multiple SetCharacter calls
    // and the player_spawn event in the same spawn merge into one rename.
    if (IsFakeClient(client))
        RequestBotNameSync(client);

    if (!g_bReviveSkip[client])
        return;

    // Clear on the next frame after the revive spawn event completes; pass the entity index directly, avoiding
    // Frame failing to find the client when GetClientUserId is 0 for some fake clients, leaving the skip flag forever.
    RequestFrame(Frame_ClearReviveSkip, client);
}

public void Frame_ClearReviveSkip(int client)
{
    if (client > 0 && client <= MaxClients)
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
        g_bEngineIdentitySet[client] = false;
        ReleaseNewChar(client);
    }
}

/**
 * Clear the previous round's new-survivor bindings before a round restart (including wipe restart).
 * A wipe restart keeps the current identity via RoundRespawn; a stale g_iNewChar would overwrite it in Post,
 * showing up as Bots changing from Bill/Zoey/Francis/Louis to Rochelle/Coach/Ellis.
 */
public void Event_RoundStartPre(Event event, const char[] name, bool dontBroadcast)
{
    // A round restart must not carry the previous round's scope stack / jointeam3 records into the new spawn
    g_iCtxDepth = 0;
    g_iCapturedChar = -1;
    for (int i = 0; i < CTX_MAX; i++)
    {
        g_iCtxSource[i]      = 0;
        g_iCtxChar[i]        = -1;
        g_iCtxKind[i]        = CTX_NONE;
        g_iCtxPendingChar[i] = -1;
    }

    for (int i = 1; i <= MaxClients; i++)
    {
        ReleaseNewChar(i);
        g_bNeedModel[i] = false;
        g_bBotNameSyncQueued[i] = false;
        g_iSavedChar[i]     = -1;
        g_sSavedModel[i][0] = '\0';
        g_iSavedTick[i]     = 0;
        g_iJoinTeamReqTeam[i] = -1;
    }

    if (DebugOn())
        DebugPrint("[IdentityManager] round_start_pre_entity: cleared the previous round's new-survivor bindings");
}

/**
 * Compute the character (display/model index) assigned to client
 */
int LeastCharFor(int client)
{
    int  least[CHAR_COUNT];
    int  counted[MAXPLAYERS + 1];
    char model[128];

    for (int c = 0; c <= MaxClients; c++)
        counted[c] = -1;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == client || !IsClientInGame(i) || IsClientInKickQueue(i) || GetClientTeam(i) != 2)
            continue;

        GetClientModel(i, model, sizeof(model));

        // Standard/light models, explicitly configured models, and runtime-learned models are all recognized
        int idx = CharacterForModel(model);

        if (idx < 0)
        {
            // Currently injecting and the model has not yet changed to the target model: leave it to the reservation count below, so one player does not occupy two characters.
            if (g_iNewChar[i] >= 0)
                continue;

            // For an unknown model, fall back to the engine character index; under the L4D1 index pool the engine only writes 0-3,
            // so it must be mapped to the display index (4-7) first, otherwise least[] would count the wrong character slot.
            idx = GetEntProp(i, Prop_Send, "m_survivorCharacter");
            if (idx < 0 || idx >= CHAR_COUNT)
                continue;
            idx = ToDisplayChar(idx);
        }

        counted[i] = idx;
        least[idx]++;
    }

    // ★ Characters currently being injected for other clients also count as "1 already occupied"; each client is counted only once
    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == client || g_iNewChar[i] < 0)
            continue;

        int reserved = g_iNewChar[i];
        if (reserved < 0 || reserved >= CHAR_COUNT)
            continue;

        if (counted[i] == reserved)
            continue;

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
    int  effective = GetSurvivorSetNow();    // 1=L4D1 / 2=L4D2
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
    if (GetSurvivorSetNow() != 1)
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
 * Engine-internal character index -> display/model index
 *
 * Under the L4D1 index pool the engine only writes 0-3, which must be mapped back to 4-7 for display;
 * the L4D2 pool is used as-is.
 */
int ToDisplayChar(int ch)
{
    if (GetSurvivorSetNow() != 1)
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

/**
 * Discard a pending jointeam3 identity record.
 *
 * Apart from the same jointeam3 rollback/replacement spawn, this record must not affect later operations:
 * notably in "dead survivor jointeam 3; say /join", jointeam3 is rejected and still triggers a character
 * creation first; the following sm_join TakeOverBot must only use the taken-over Bot's identity.
 * If the pending model is owned by this player, clear it too to avoid polluting later spawns.
 */
void ClearJoinTeam3Record(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    int saved = g_iSavedChar[client];

    g_iSavedChar[client] = -1;
    g_sSavedModel[client][0] = '\0';
    g_iSavedTick[client] = 0;

    if (saved >= 0 && saved < CHAR_COUNT && g_iPendingOwner[saved] == client)
    {
        g_sPendingModel[saved][0] = '\0';
        g_iPendingTick[saved] = -1;
        g_iPendingOwner[saved] = 0;
    }
}

/**
 * Whether this entity has a handoff context that explicitly applies to it
 * (TakeOverBot / ReplaceWithBot / ChangeTeam).
 *
 * A handoff context means "this spawn must use that Bot/player's identity", which has priority
 * over the temporary jointeam3 record. Scan the whole stack so an outer TakeOverBot context is
 * not hidden by an inner CTX_NONE frame.
 */
bool HasHandoffContextForClient(int client)
{
    for (int i = g_iCtxDepth - 1; i >= 0; i--)
    {
        if (g_iCtxKind[i] == CTX_NONE)
            continue;

        if (g_iCtxKind[i] == CTX_BOT_ONLY && IsFakeClient(client))
            return true;

        if (g_iCtxKind[i] == CTX_SOURCE_ONLY && g_iCtxSource[i] == client)
            return true;
    }

    return false;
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
    //    Hook_CCSChangeTeam_Pre marked this direct join, so allow this spawn flow to continue.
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
    //   ★ But handoff contexts (TakeOverBot / ReplaceWithBot / ChangeTeam) take priority:
    //     after a rejected jointeam3 triggers character creation, another Bot may be taken over
    //     in the same frame; that takeover identity must not be overridden by the stale record.
    bool hasHandoff = HasHandoffContextForClient(pThis);
    if (g_iSavedChar[pThis] >= 0 && hasHandoff && DebugOn())
        DebugPrint("[IdentityFix] handoff context takes priority, ignoring stale jointeam3 record: ent=%d saved=%d",
                      pThis, g_iSavedChar[pThis]);

    if (g_iSavedChar[pThis] >= 0 && !hasHandoff)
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

    // The engine has entered SetCharacter: this survivor's identity flow has been handled by the engine/handoff.
    // Later ChangeTeam/Frame fallbacks must not treat it as a "new survivor without an identity" again.
    g_bEngineIdentitySet[pThis] = true;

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
            SetEntProp(pThis, Prop_Send, "m_survivorCharacter", handoffChar);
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
    //   ★ However, the following contexts are already handled by dedicated identity logic and must not be overwritten by a stale g_iNewChar:
    //     wipe/round restart (RoundRespawn), rescue closet, defibrillator, ptr restore, transition, jointeam3, handoff scope.
    if (g_iNewChar[pThis] >= 0
        && !g_bInRoundRespawn
        && !g_bInputRescue
        && !g_bSaveDataRestore[pThis]
        && !g_bReviveSkip[pThis]
        && !g_bInTransition
        && g_iCtxDepth <= 0
        && g_iSavedChar[pThis] < 0)
    {
        int wantEngine = ToEngineChar(g_iNewChar[pThis]);

        if (character != wantEngine)
        {
            SetEntProp(pThis, Prop_Send, "m_survivorCharacter", wantEngine);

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
    //   ① Explicitly configured custom model cvar
    //   ② Model captured by this handoff (only allowed to be injected into the "target survivor"; removed only when the handoff ends)
    //   ③ The current model already belongs to the target character (standard/custom/learned) → keep it and learn it
    //   ④ Learned custom model / default model for this map
    char wantModel[128];
    bool fromPending = false;
    char modelSource[48];
    modelSource[0] = '\0';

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
            DebugPrint("[IdentityFix] pending model unusable (expired or not this entity): character=%d(%s) tick age=%d owner=%d",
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

    int displayChar = ToDisplayChar(character);
    if (displayChar < 0 || displayChar >= CHAR_COUNT)
        displayChar = character;

    if (g_sConfiguredModels[displayChar][0] != '\0')
    {
        // Explicit configuration has the highest priority: the player explicitly specified this character's model
        strcopy(wantModel, sizeof(wantModel), g_sConfiguredModels[displayChar]);
        strcopy(modelSource, sizeof(modelSource), "from custom model config");
    }
    else if (fromPending)
    {
        LearnKnownModel(displayChar, wantModel);
        strcopy(modelSource, sizeof(modelSource), "from handoff record");
    }
    else
    {
        char currentNow[128];
        GetClientModel(pThis, currentNow, sizeof(currentNow));

        int currentDisplay = CharacterForModel(currentNow);
        bool currentIsTarget = (currentDisplay == displayChar)
                            || (currentDisplay < 0 && IsCustomModelCandidate(currentNow));
        bool currentIsDefaultTarget = (strcmp(currentNow, g_sCharModels[displayChar], false) == 0);

        // Case 1: the current model already is the target character's model (custom/light/standard).
        // But if a custom model was already learned for this character and the engine only gave the default model this time, prefer the learned custom model.
        if (currentIsTarget && !(currentIsDefaultTarget && g_sKnownModels[displayChar][0] != '\0'))
        {
            strcopy(wantModel, sizeof(wantModel), currentNow);
            LearnKnownModel(displayChar, currentNow);
            strcopy(modelSource, sizeof(modelSource),
                    (currentDisplay == displayChar) ? "model already belongs to target character" : "keeping custom model");
        }
        // Case 2: a custom model was learned for this character, and this is an injected spawn (or the current model is already the target default) -> apply it.
        else if (g_sKnownModels[displayChar][0] != '\0' && (injected || currentIsTarget))
        {
            strcopy(wantModel, sizeof(wantModel), g_sKnownModels[displayChar]);
            strcopy(modelSource, sizeof(modelSource), "from learned custom model");
        }
        // Case 3: not injected and the current model has nothing worth keeping -> leave it as-is, only sync the name.
        else if (!injected)
        {
            if (IsPlayerAlive(pThis) && (currentNow[0] == '\0' || StrContains(currentNow, "models/infected/", false) != -1))
                LogError("[IdentityManager] Unexpected survivor model (SetCharacter_Post): ent=%d fake=%d char=%d model=\"%s\" (not overwritten)",
                         pThis, IsFakeClient(pThis) ? 1 : 0, character, currentNow);
            SyncBotNameToCharacter(pThis, character);
            return MRES_Ignored;
        }
        // Case 4: default model
        else
        {
            ResolveModelForIndex(displayChar, wantModel, sizeof(wantModel));
            strcopy(modelSource, sizeof(modelSource), "default model");
        }
    }

    // When the model already is the target model, write nothing (but still log, to help diagnose)
    char current[128];
    GetClientModel(pThis, current, sizeof(current));
    if (strcmp(current, wantModel, false) == 0)
    {
        if (DebugOn() && g_iLoggedNoChange[pThis] != 100 + displayChar)
        {
            g_iLoggedNoChange[pThis] = 100 + displayChar;

            char name[32];
            CharNameForIndex(character, name, sizeof(name));

            DebugPrint("[IdentityFix] model already correct, not modifying: ent=%d char=%d(%s) model=%s (%s)",
                          pThis, character, name, current, modelSource);
        }

        SyncBotNameToCharacter(pThis, character);
        return MRES_Ignored;
    }

    // Fall back to the default model when the custom/learned model is unusable; never call SetEntityModel directly with an uncached model
    if (!EnsureModelPrecached(wantModel))
    {
        DefaultModelForIndex(displayChar, wantModel, sizeof(wantModel));
        if (!EnsureModelPrecached(wantModel))
        {
            SyncBotNameToCharacter(pThis, character);
            return MRES_Ignored;
        }

        strcopy(modelSource, sizeof(modelSource), "default model (fallback)");
        if (strcmp(current, wantModel, false) == 0)
        {
            SyncBotNameToCharacter(pThis, character);
            return MRES_Ignored;
        }
    }

    g_bInModelSet = true;
    SetEntityModel(pThis, wantModel);
    g_bInModelSet = false;

    if (DebugOn())
    {
        char after[128];
        char name[32];
        GetClientModel(pThis, after, sizeof(after));
        CharNameForIndex(character, name, sizeof(name));
        DebugPrint("[IdentityFix] filling in model: ent=%d char=%d(%s) model=%s (%s)",
                      pThis, character, name, after, modelSource);
    }

    SyncBotNameToCharacter(pThis, character);

    return MRES_Ignored;
}

/**
 * Decide the character early in HandleCommand_JoinTeam Pre and write it into the character parameter.
 * On most paths the engine's ChooseSurvivorCharacter -> SetModel -> SetCharacter picks the correct character/default model/name
 * on the first try, reducing later SetCharacter Post fallback corrections.
 * Exception: in L4D1 home mode (effective=2 and mission=1), the engine candidate table for team 2
 * only enumerates 0-3, so characters 4-7 cannot take effect at the parameter layer; keep g_iNewChar and let SetCharacter Pre inject.
 *
 * Covers: new Bot, ReplaceWithBot, TakeOverBot, ptr takeover.
 * Real-player direct join (ignoreTeamLimit=false, including jointeam3 rejoin), transition/rescue closet/
 * round respawn/defibrillator still use their own dedicated hooks, to avoid changing the engine's full-team fallback behavior.
 *
 * @return true = parameters were modified; the caller should return MRES_ChangedHandled,
 *          to apply the parameter change while keeping HandleCommand_JoinTeam's original bool return value.
 */
bool TryEarlyInjectJoinTeam(int pThis, DHookParam hParams)
{
    if (!Enabled() || hParams == null)
        return false;

    if (pThis < 1 || pThis > MaxClients || !IsClientInGame(pThis))
        return false;

    // When already on the survivor team, HandleCommand_JoinTeam returns immediately; do not interfere.
    if (GetClientTeam(pThis) == 2)
        return false;

    int current = hParams.Get(2);

    // ★ Real-player direct join (ignoreTeamLimit=false) does not change the character early at the parameter layer:
    //   modifying the character parameter makes the engine enter the "explicit character choice" branch, which may change the full-team fallback behavior,
    //   and may even leave an invalid g_iNewChar binding when the team is full and JoinTeam finally returns false.
    //   Real-player direct join is still handled by SetCharacter Pre; the early injection below only covers:
    //     · Bot spawn/replacement (fake client)
    //     · player takeover / transition-restore takeover (SurvivorReplacement::Restore passes ignoreTeamLimit=true)
    bool isFakeClient  = IsFakeClient(pThis);
    bool ignoreLimit   = (hParams.Get(3) != 0);
    if (!isFakeClient && !ignoreLimit)
        return false;

    // ① Takeover during ptr restore: the takeover identity takes priority and must be handled before the transition skip.
    if (g_bSaveDataRestore[pThis] && g_bPtrHandoff[pThis] && g_iPtrHandoffChar[pThis] >= 0)
    {
        int want = g_iPtrHandoffChar[pThis];
        if (want < 0 || want >= CHAR_COUNT || current == want)
            return false;

        ReleaseNewChar(pThis);
        g_bNeedModel[pThis] = false;
        DHookSetParam(hParams, 2, want);

        if (DebugOn())
        {
            char name[32];
            CharNameForIndex(want, name, sizeof(name));
            DebugPrint("[IdentityFix] early injection (ptr takeover): ent=%d identity=%d(%s) (original param=%d)",
                          pThis, want, name, current);
        }
        return true;
    }

    // ② Transition, save restore, round respawn, rescue closet, defibrillator: use their own dedicated paths; do not change early.
    if (g_bInTransition || IsInTransition() || g_bSaveDataRestore[pThis]
        || g_bInRoundRespawn || g_bInputRescue || g_bReviveSkip[pThis])
        return false;

    // ③ Handoff scope: inject into the target entity matching the taken-over Bot / initiator.
    if (g_iCtxDepth > 0)
    {
        int top  = g_iCtxDepth - 1;
        int kind = g_iCtxKind[top];
        int want = g_iCtxChar[top];

        if (kind == CTX_NONE || want < 0 || want >= CHAR_COUNT)
            return false;

        if (kind == CTX_BOT_ONLY && !IsFakeClient(pThis))
            return false;
        if (kind == CTX_SOURCE_ONLY && pThis != g_iCtxSource[top])
            return false;

        // The target entity enters a handoff spawn: clear any new-survivor binding it may have left over from the previous round.
        ReleaseNewChar(pThis);
        g_bNeedModel[pThis] = false;

        if (current == want)
            return false;

        DHookSetParam(hParams, 2, want);

        if (DebugOn())
        {
            char name[32];
            CharNameForIndex(want, name, sizeof(name));
            DebugPrint("[IdentityFix] early injection (handoff): ent=%d identity=%d(%s) (original param=%d)",
                          pThis, want, name, current);
        }
        return true;
    }

    // ④ Brand-new spawn: decide the least-duplicated character right here.
    //     Clear any stale old binding so the old g_iNewChar is not carried into this spawn.
    ReleaseNewChar(pThis);
    g_bNeedModel[pThis] = false;

    if (g_cvSetLeast == null || !g_cvSetLeast.BoolValue)
        return false;

    CleanupNewCharBindings();

    int chosen = LeastCharFor(pThis);
    if (chosen < 0 || chosen >= CHAR_COUNT)
        return false;

    g_iNewChar[pThis]   = chosen;
    g_fNewCharAt[pThis] = GetGameTime();
    g_bNeedModel[pThis] = true;

    if (DebugOn())
    {
        char name[32];
        CharNameForIndex(chosen, name, sizeof(name));
        DebugPrint("[IdentityFix] early least-duplicated character decision: ent=%d %d(%s)", pThis, chosen, name);
    }

    int want = ToEngineChar(chosen);

    // L4D1 home mode: the engine's UnusedSurvivorCharacter still only enumerates 0-3 for team 2,
    // so 4-7 as a character parameter will not be accepted by ChooseSurvivorCharacter;
    // keep the g_iNewChar decision and let SetCharacter Pre rewrite it directly.
    if (want >= 4 && want <= 7 && GetSurvivorSetNow() == 2 && ReadMissionSurvivorSet() == 1)
    {
        if (DebugOn())
        {
            char name[32];
            CharNameForIndex(chosen, name, sizeof(name));
            DebugPrint("[IdentityFix] L4D1 home character %d(%s) deferred to SetCharacter Pre injection", chosen, name);
        }
        return false;
    }

    if (current == want)
        return false;

    DHookSetParam(hParams, 2, want);

    if (DebugOn())
    {
        char name[32];
        CharNameForIndex(chosen, name, sizeof(name));
        DebugPrint("[IdentityFix] early injection (HandleCommand_JoinTeam): ent=%d character=%d(%s) (original param=%d)",
                      pThis, chosen, name, current);
    }
    return true;
}

// ============================================================================
//  jointeam 3: record the player's current identity for the character creation in this call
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
 *   · The record only serves this HandleCommand_JoinTeam call: the engine completes ChangeTeam / character reselect /
 *     SetCharacter in the same frame; Post discards it immediately (1 frame is only the fallback expiry)
 *   · When jointeam3 is rejected/rolled back (campaign request to infected), the engine still runs SetCharacter on the
 *     current survivor inside this call; the record preserves that creation, and Post clears it so a later
 *     sm_join/TakeOverBot in the same frame cannot carry the old identity onto the newly taken-over Bot
 *
 * Also enabled in versus: even if the player really joins the infected, Post cleans the record / the replacement Bot
 * is handled by the handoff context, and it will not affect the character generated when he later rejoins the survivors.
 */
public MRESReturn Hook_HandleJoinTeam_Pre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    // ★ Bottom line: only handle the survivor team; infected/spectators are never recorded
    if (!Enabled())
        return MRES_Ignored;

    if (hParams == null)
        return MRES_Ignored;

    int team = hParams.Get(1);

    if (pThis >= 1 && pThis <= MaxClients && IsClientInGame(pThis))
        g_iJoinTeamReqTeam[pThis] = team;

    // On Windows, ChangeTeam/SetCharacter may run before CCSPlayer::ChangeTeam
    // Pre; register a direct survivor join when the engine actually handles jointeam.
    if (team == 2)
    {
        // A new jointeam2/takeover is starting: an old jointeam3 record must not affect it.
        // Typical case: a dead survivor runs "jointeam 3; say /join"; jointeam3 is rejected
        // and triggers a character creation first, then sm_join takes over another Bot;
        // only the taken-over Bot's identity may be used.
        if (pThis >= 1 && pThis <= MaxClients && IsClientInGame(pThis)
            && g_iSavedChar[pThis] >= 0)
        {
            if (DebugOn())
                DebugPrint("[IdentityFix] new jointeam2/takeover starting, discarding jointeam3 record ent=%d saved=%d",
                              pThis, g_iSavedChar[pThis]);
            ClearJoinTeam3Record(pThis);
        }

        if (pThis >= 1 && pThis <= MaxClients && IsClientInGame(pThis)
            && !IsFakeClient(pThis) && GetClientTeam(pThis) != 2)
        {
            g_bDirectJoinPending[pThis] = true;
            // Cross-platform next-frame fallback: if the engine rejects/rolls back early it may not
            // enter ChangeTeam or queue Frame_Apply; even if the Post callback does not run on
            // an early return, this still clears the flag next frame.
            // On Windows, successful joins already clear the flag next frame in
            // Frame_ApplyIdentityAssignment; this is never earlier and does not affect same-frame SetCharacter.
            RequestFrame(Frame_ClearDirectJoinPending, GetClientUserId(pThis));
            if (DebugOn())
                DebugPrint("[IdentityFix] direct survivor join: ent=%d (pre-SetCharacter registration)", pThis);

            // Spectating player takes over directly after the Bot dies: this does not go through TakeOverBot, so lock the dead Bot's identity/model in advance.
            PreserveDeadBotTakeover(pThis);
        }

        // Even earlier injection: before the engine's ChooseSurvivorCharacter / SetModel / SetCharacter,
        // write the target character into HandleCommand_JoinTeam's character parameter.
        // HandleCommand_JoinTeam returns bool: use ChangedHandled to apply the parameter change,
        // while keeping the engine's original return value (do not use ChangedOverride, or the return value would be overwritten).
        return TryEarlyInjectJoinTeam(pThis, hParams) ? MRES_ChangedHandled : MRES_Ignored;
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

/**
 * Finalize after HandleCommand_JoinTeam returns: identify and end jointeam3 records.
 *
 * Key point: the engine's jointeam3 rejection/rollback happens inside HandleCommand_JoinTeam:
 *   1. Target team unavailable (campaign request to infected) -> engine falls back to the survivor team;
 *   2. After ChangeTeam(2), IsASurvivorTeam(2) is true -> Choose/SetModel/SetCharacter;
 *   3. After the function returns, the command handler finds final team(2) != requested(3)
 *      and only then opens the team selection panel.
 * So the "rejection" appears at the UI level after character creation already happened synchronously.
 *
 * The jointeam3 record only serves the character creation inside this call; discard it as soon as
 * the call returns, so the next command in the same frame (say /join -> sm_join -> TakeOverBot)
 * can no longer see the old identity.
 *
 * Also finalizes failed/rolled-back jointeam2 requests:
 *   On early returns from the engine (team full/rollback), ChangeTeam/CCSChangeTeam is not entered
 *   and Frame_ApplyIdentityAssignment is not queued; the leftover g_bDirectJoinPending would
 *   relax the team guard in SetCharacter_Pre. Clear it immediately here; the next-frame
 *   Frame_ClearDirectJoinPending remains a fallback that does not depend on Post running on early returns.
 */
public MRESReturn Hook_HandleJoinTeam_Post(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (pThis < 1 || pThis > MaxClients)
        return MRES_Ignored;

    int requested = g_iJoinTeamReqTeam[pThis];
    g_iJoinTeamReqTeam[pThis] = -1;

    // A jointeam2 request that did not actually enter the survivor team: clear the direct-join flag immediately.
    // Successful team2 joins still clear it next frame in Frame_ApplyIdentityAssignment / Frame_ClearDirectJoinPending,
    // preserving the original same-frame SetCharacter timing.
    if (requested == 2 && g_bDirectJoinPending[pThis])
    {
        bool inGame = IsClientInGame(pThis);
        int finalTeam = inGame ? GetClientTeam(pThis) : 0;

        if (!inGame || finalTeam != 2)
        {
            g_bDirectJoinPending[pThis] = false;
            g_bSkipCTChangeTeamCtx[pThis] = false;

            if (DebugOn())
                DebugPrint("[IdentityFix] jointeam2 did not enter the survivor team, clearing direct-join flag: ent=%d team=%d",
                              pThis, finalTeam);
        }
    }

    if (g_iSavedChar[pThis] < 0)
        return MRES_Ignored;

    if (requested == 3 && DebugOn())
    {
        if (IsClientInGame(pThis) && GetClientTeam(pThis) == 2)
            DebugPrint("[IdentityFix] jointeam3 rejected/rolled back: ent=%d is still a survivor (character creation already completed), clearing pending identity record", pThis);
        else
            DebugPrint("[IdentityFix] jointeam3 finished: ent=%d left the survivor team, clearing pending identity record", pThis);
    }

    ClearJoinTeam3Record(pThis);
    return MRES_Ignored;
}

// If HandleCommand_JoinTeam fails/rolls back without entering CCSChangeTeam, clear the stale direct-join flag next frame
// (Linux/Windows common fallback; does not depend on Post running on early returns)
public void Frame_ClearDirectJoinPending(int userid)
{
    int client = GetClientOfUserId(userid);
    if (client < 1 || client > MaxClients)
        return;

    if (!g_bDirectJoinPending[client])
        return;

    g_bDirectJoinPending[client] = false;

    // On a normal successful join the team is already 2 next frame, so do not print; only log failed/rolled-back cleanup.
    if (DebugOn())
    {
        int team = IsClientInGame(client) ? GetClientTeam(client) : 0;
        if (team != 2)
            DebugPrint("[IdentityFix] next-frame cleanup of failed/rolled-back direct-join flag: ent=%d team=%d", client, team);
    }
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
    g_iJoinTeamReqTeam[client] = -1;
    g_sRestoreModel[client][0] = '\0';
    g_iRestoreDisplay[client]  = -1;

    g_bIdentityAssignQueued[client]  = false;
    g_bDirectJoinPending[client]     = false;
    g_bSkipCTChangeTeamCtx[client]   = false;
    g_bEngineIdentitySet[client]     = false;
    g_bNeedModel[client]             = false;
    g_bBotNameSyncQueued[client]     = false;
    g_bReviveSkip[client]            = false;
    g_bSaveDataRestore[client]       = false;
    g_bPtrHandoff[client]            = false;
    g_iPtrHandoffChar[client]        = -1;
    g_sPtrHandoffModel[client][0]    = '\0';
    g_iRescueChar[client]            = -1;
    g_sRescueModel[client][0]        = '\0';
    g_iRoundRespawnChar[client]      = -1;
    g_sRoundRespawnModel[client][0]  = '\0';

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
