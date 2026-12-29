/**
 * ============================================================================
 *  [L4D2] Equipment Save Manager
 * ============================================================================
 *
 * Author: sorallll (originally transition_restore_fix) | DeepSeek (split and reorganized)
 *
 * Problem: on a wipe restart, the engine restores player/Bot saves by "character index",
 *          which mismatches them on a multiplayer server (players sharing a character share one save, equipment ends up on the wrong person).
 *
 * Approach: detour CDirector::Restart / CTerrorPlayer::TransitionRestore /
 *       PlayerSaveData::Restore etc., and match saves by UserId instead;
 *       for newly added Bots with no save, refill equipment from the idle save pool.
 * ============================================================================
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <dhooks>
#include <sourcescramble>

#define PLUGIN_VERSION "1.0.1"
#define TRF_MAX_PTR    64

// ---- Engine addresses / SDK ----
Address       g_pSavedPlayersCount;
Handle        g_hSDK_KeyValues_GetInt;
Handle        g_hSDK_KeyValues_SetInt;

// ---- Forwards ----
GlobalForward g_hTRF_PlayerSaveDataRestorePre;
GlobalForward g_hTRF_PlayerSaveDataRestorePost;

// ---- KeyValues ----
Handle        g_hTRF_KeyValues_GetString;
Handle        g_hTRF_KeyValues_SetString;

// ---- State ----
Address       g_pTRF_SavedLevelRestartSurvivorBotsCount;
Address       g_pTRF_This;
Address       g_pTRF_Data;

MemoryPatch   g_mpTRF_RestoreByUserId;
MemoryPatch   g_mpTRF_MaxRestoreBots;
DynamicDetour g_ddTRF_Restart;
DynamicDetour g_ddTRF_TransitionRestore;
DynamicDetour g_ddTRF_SaveDataRestore;
int           g_iTRF_MaxRestoreOriginal = -1;
ArrayList     g_aTRF_BotData;

Address       g_pConsumedSaves[64];
int           g_iConsumedCount;

Address       g_pPtr[TRF_MAX_PTR];
int           g_iPtrChar[TRF_MAX_PTR];
int           g_iPtrUid[TRF_MAX_PTR];
int           g_iPtrSrc[TRF_MAX_PTR];
int           g_iPtrCount;

int           g_iAssignEntity[TRF_MAX_PTR];
int           g_iReservedUid[TRF_MAX_PTR];

int           g_iEntChar[MAXPLAYERS + 1];
int           g_iEntKind[MAXPLAYERS + 1];
bool          g_bEntAssigned[MAXPLAYERS + 1];

bool          g_bTRF_OnRestart;
bool          g_bTRF_ChooseBotData;
bool          g_bDebugLog;

bool          g_bTRF_Enabled;

enum struct TRF_PlayerSaveData
{
    char ModelName[128];
    char character[4];
}
TRF_PlayerSaveData g_eTRF_SavedData;

ConVar             g_cvEnabled;
ConVar             g_cvChooseBotData;
ConVar             g_cvDebug;

public Plugin myinfo =
{
    name        = "[L4D2] Equipment Save Manager (for multiplayer, clone, and mid-game character change scenarios)",
    author      = "sorallll | DeepSeek | Easy",
    description = "Equipment save management for multiplayer, clone, and mid-game character change scenarios",
    version     = PLUGIN_VERSION,
    url         = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax)
{
    g_hTRF_PlayerSaveDataRestorePre  = new GlobalForward("OnPlayerSaveDataRestoreFix_Pre", ET_Event, Param_Cell, Param_Cell);
    g_hTRF_PlayerSaveDataRestorePost = new GlobalForward("OnPlayerSaveDataRestoreFix_Post", ET_Event, Param_Cell, Param_Cell);
    return APLRes_Success;
}

public void OnPluginStart()
{
    g_cvEnabled       = CreateConVar("l4d2_restart_equipment_manager_enabled", "1",
                                     "=== Enable wipe-restart equipment takeover (0: No | 1: Yes) === ", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cvChooseBotData = CreateConVar("l4d2_restart_equipment_manager_choose_bot_data", "1",
                                     "=== How bot data is chosen after restart (0: Model name | 1: Survivor character) === ", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cvDebug         = CreateConVar("l4d2_restart_equipment_manager_debug", "0",
                                     "=== Debug logging (0: No | 1: Yes) === ", FCVAR_NONE, true, 0.0, true, 1.0);

    g_cvEnabled.AddChangeHook(OnCvarChanged);
    g_cvChooseBotData.AddChangeHook(OnCvarChanged);
    g_cvDebug.AddChangeHook(OnCvarChanged);

    InitGameDataTransitionFix();
    g_aTRF_BotData = new ArrayList();

    GetCvars();
}

public void OnPluginEnd()
{
    if (g_pTRF_This)
        StoreToAddress(g_pTRF_This, g_pTRF_Data, NumberType_Int32);

    if (g_mpTRF_RestoreByUserId != null)
    {
        g_mpTRF_RestoreByUserId.Disable();
        delete g_mpTRF_RestoreByUserId;
    }

    // Restore the original MaxRestore immediate so the plugin can be reloaded.
    if (g_mpTRF_MaxRestoreBots != null && g_iTRF_MaxRestoreOriginal >= 0)
    {
        StoreToAddress(
            g_mpTRF_MaxRestoreBots.Address + view_as<Address>(2),
            g_iTRF_MaxRestoreOriginal,
            NumberType_Int8);
        g_mpTRF_MaxRestoreBots.Disable();
        delete g_mpTRF_MaxRestoreBots;
    }

    if (g_ddTRF_Restart != null)
    {
        g_ddTRF_Restart.Disable(Hook_Pre, TRF_CDirector_Restart_Pre);
        g_ddTRF_Restart.Disable(Hook_Post, TRF_CDirector_Restart_Post);
        delete g_ddTRF_Restart;
    }

    if (g_ddTRF_TransitionRestore != null)
    {
        g_ddTRF_TransitionRestore.Disable(Hook_Pre, TRF_CTerrorPlayer_TransitionRestore_Pre);
        g_ddTRF_TransitionRestore.Disable(Hook_Post, TRF_CTerrorPlayer_TransitionRestore_Post);
        delete g_ddTRF_TransitionRestore;
    }

    if (g_ddTRF_SaveDataRestore != null)
    {
        g_ddTRF_SaveDataRestore.Disable(Hook_Pre, TRF_PlayerSaveData_Restore_Pre);
        g_ddTRF_SaveDataRestore.Disable(Hook_Post, TRF_PlayerSaveData_Restore_Post);
        delete g_ddTRF_SaveDataRestore;
    }

    delete g_aTRF_BotData;
}

public void OnMapEnd()
{
    TRF_ResetMapState();
}

void OnCvarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    GetCvars();
    if (!g_bTRF_Enabled && !g_bTRF_OnRestart && g_mpTRF_RestoreByUserId != null)
        g_mpTRF_RestoreByUserId.Disable();
}

void GetCvars()
{
    g_bTRF_Enabled       = g_cvEnabled.BoolValue;
    g_bTRF_ChooseBotData = g_cvChooseBotData.BoolValue;
    g_bDebugLog          = g_cvDebug.BoolValue;
}

bool TRF_GetSurvivorModel(int client, int character, char[] model, int size)
{
    if (GetClientTeam(client) != 2 || character < 0 || character >= 8)
        return false;

    GetClientModel(client, model, size);
    if (model[0] == '\0' || StrContains(model, "models/infected/", false) != -1)
    {
        LogError("[TRF] Unexpected survivor model during restart save rewrite: ent=%d fake=%d char=%d model=\"%s\"",
                 client, IsFakeClient(client) ? 1 : 0, character, model);
        return false;
    }
    return true;
}

// ====================================================================================================
// Restart Equipment Manager module (integrated from transition_restore_fix by sorallll v1.2.5)
// Purpose: on a wipe restart, take over survivor equipment and character data restoration by UserId / character
// Toggle: l4d2_restart_equipment_manager_enabled (0=off, 1=on)
// ====================================================================================================

// ====================================================================================================
// Initialize the addresses, SDKCall, memory patches and Detours this plugin needs
// ====================================================================================================

// ====================================================================================================
// Initialize memory patches
// ====================================================================================================
void TRF_InitPatchs(GameData hGameData = null)
{
    g_mpTRF_RestoreByUserId = MemoryPatch.CreateFromConf(hGameData, "CTerrorPlayer::TransitionRestore::RestoreByUserId");
    if (!g_mpTRF_RestoreByUserId.Validate())
        SetFailState("Failed to verify patch: \"CTerrorPlayer::TransitionRestore::RestoreByUserId\"");

    g_mpTRF_MaxRestoreBots = MemoryPatch.CreateFromConf(hGameData, "RestoreTransitionedSurvivorBots::MaxRestoreSurvivorBots");
    if (!g_mpTRF_MaxRestoreBots.Validate())
        SetFailState("Failed to verify patch: \"RestoreTransitionedSurvivorBots::MaxRestoreSurvivorBots\"");
    else if (g_mpTRF_MaxRestoreBots.Enable())
    {
        g_iTRF_MaxRestoreOriginal = LoadFromAddress(
            g_mpTRF_MaxRestoreBots.Address + view_as<Address>(2), NumberType_Int8);
        StoreToAddress(
            g_mpTRF_MaxRestoreBots.Address + view_as<Address>(2),
            !hGameData.GetOffset("OS") ? MaxClients : MaxClients - 1,
            NumberType_Int8);
    }
}

// ====================================================================================================
// Create and enable all DynamicDetours
// ====================================================================================================

// ====================================================================================================
// Detour: CDirector::Restart Pre — mark the start of a round restart and clear the Bot data cache
// ====================================================================================================
MRESReturn TRF_CDirector_Restart_Pre(Address pThis, DHookReturn hReturn)
{
    if (!g_bTRF_Enabled)
        return MRES_Ignored;
    g_aTRF_BotData.Clear();
    g_iConsumedCount = 0;    // ★ Plan C: new restart round, clear the exclusive-claim records

    // ★ Before Restart actually executes (= respawns all survivors), first write the idle save's 4 last* fields
    //   into bots that are "new to this map and have no save" — the engine then builds weapons from them at Spawn.
    //   This must be done before g_bTRF_OnRestart is set, so our own writes are not reprocessed by the Restore hooks below.
    TRF_FillMissingBotEquipment();

    g_bTRF_OnRestart = true;
    return MRES_Ignored;
}

// ====================================================================================================
// Detour: CDirector::Restart Post — mark the end of a round restart
// ====================================================================================================
MRESReturn TRF_CDirector_Restart_Post(Address pThis, DHookReturn hReturn)
{
    if (!g_bTRF_OnRestart)
        return MRES_Ignored;

    // ★ The engine has already matched and restored equipment by the rewritten character inside Restart,
    //   so restore the original save values here to avoid affecting later restarts on the same map.
    TRF_RestoreRewrittenSaves();

    if (!g_bTRF_Enabled)
    {
        if (g_mpTRF_RestoreByUserId != null)
            g_mpTRF_RestoreByUserId.Disable();
        g_bTRF_OnRestart = false;
        return MRES_Ignored;
    }

    // ★ Diagnostics: after Restart completes, print an equipment summary for everyone
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || GetClientTeam(i) != 2)
            continue;

        char wname[64];
        int  primary = GetPlayerWeaponSlot(i, 0);
        if (primary != -1) GetEntityClassname(primary, wname, sizeof wname);
        else strcopy(wname, sizeof wname, "(no primary weapon)");

        int items = 0;
        for (int s = 0; s <= 5; s++)
            if (GetPlayerWeaponSlot(i, s) != -1) items++;

        TRFLog("[TRF] Post-restart summary: %s[%d] char=%d slots=%d primary=%s",
               IsFakeClient(i) ? "bot" : "player", i,
               GetEntProp(i, Prop_Send, "m_survivorCharacter"), items, wname);
    }

    g_bTRF_OnRestart = false;
    return MRES_Ignored;
}

// ====================================================================================================
// Detour: CTerrorPlayer::TransitionRestore Pre — enable the restore-by-UserId memory patch
// ====================================================================================================
MRESReturn TRF_CTerrorPlayer_TransitionRestore_Pre(int pThis, DHookReturn hReturn)
{
    if (!g_bTRF_Enabled || !g_bTRF_OnRestart)
        return MRES_Ignored;
    if (pThis < 1 || pThis > MaxClients || !IsClientInGame(pThis) || IsFakeClient(pThis) || GetClientTeam(pThis) > 2)
        return MRES_Ignored;

    Address pData = TRF_FindPlayerDataByUserId(GetClientUserId(pThis));
    if (!pData)
        return MRES_Ignored;

    char value[4];
    SDKCall(g_hTRF_KeyValues_GetString, pData, value, sizeof value, "teamNumber", "0");
    if (StringToInt(value) != 2)
        return MRES_Ignored;

    g_mpTRF_RestoreByUserId.Enable();
    return MRES_Ignored;
}

// ====================================================================================================
// Detour: CTerrorPlayer::TransitionRestore Post — disable the restore-by-UserId memory patch
// ====================================================================================================
MRESReturn TRF_CTerrorPlayer_TransitionRestore_Post(int pThis, DHookReturn hReturn)
{
    if (!g_bTRF_Enabled || !g_bTRF_OnRestart)
        return MRES_Ignored;
    g_mpTRF_RestoreByUserId.Disable();
    return MRES_Ignored;
}

// ====================================================================================================
// Detour: PlayerSaveData::Restore Pre — rewrite the model and character in the save data
// ====================================================================================================
MRESReturn TRF_PlayerSaveData_Restore_Pre(Address pThis, DHookParam hParams)
{
    if (!g_bTRF_Enabled)
        return MRES_Ignored;
    if (!g_bTRF_OnRestart || pThis == Address_Null)
        return MRES_Ignored;

    int player = hParams.Get(1);
    if (player < 1 || player > MaxClients || !IsClientInGame(player) || GetClientTeam(player) > 2)
        return MRES_Ignored;

    Address pData;
    char    ModelName[128];
    int     m_survivorCharacter = GetEntProp(player, Prop_Send, "m_survivorCharacter");

    // ★ First look at the save the engine has already matched.
    //
    //   If its character equals the entity's current character, the engine's match is [CORRECT],
    //   and it must never be overwritten by borrowing another save — otherwise a save needed by another
    //   entity gets stolen; in testing this once made "two Bots share one save" (Francis and Louis both used Louis's save).
    Address pMatched            = view_as<Address>(LoadFromAddress(pThis, NumberType_Int32));
    int     matchedChar         = -1;
    if (pMatched != Address_Null)
        matchedChar = SDKCall(g_hSDK_KeyValues_GetInt, pMatched, "character", -1);

    bool engineMatchedCorrectly = (matchedChar == m_survivorCharacter);
    bool saveOverridden         = false;

    // ★ Diagnostics: record the equipment before restore, to confirm whether Restore really rebuilds weapons
    char preWeapon[64];
    int  prePrimary = GetPlayerWeaponSlot(player, 0);
    if (prePrimary != -1) GetEntityClassname(prePrimary, preWeapon, sizeof preWeapon);
    else strcopy(preWeapon, sizeof preWeapon, "(no primary weapon)");
    int preItems = 0;
    for (int s = 0; s <= 5; s++)
        if (GetPlayerWeaponSlot(player, s) != -1) preItems++;

    TRFLog("[TRF] Restore-Pre target=%d char=%d matched ptr=%d matched char=%d before: slots=%d primary=%s",
           player, m_survivorCharacter, view_as<int>(pMatched), matchedChar, preItems, preWeapon);

    if (engineMatchedCorrectly)
    {
        TRFLog("[TRF] Restore target=%d(%s) char=%d | engine matched correctly (ptr=%d save char=%d), not borrowing",
               player, IsFakeClient(player) ? "bot" : "player", m_survivorCharacter,
               view_as<int>(pMatched), matchedChar);
    }

    // ★ Plan C: exclusive save claiming.
    //   The engine matches by (team, character) and uses "the first hit", so two Bots with the same
    //   character both hit the first save in scan order → they share one set of equipment.
    //   Here we check "has this save already been consumed by another entity", and if so swap in an unconsumed one.
    // ★ Reservation guard: if the matched save is "reserved for some online player" and the current entity
    //   is not that player, move the current entity away (a same-character Bot must not steal a player's dedicated save).
    bool needSwap   = false;
    int  matchedIdx = -1;
    for (int k = 0; k < g_iPtrCount; k++)
    {
        if (g_pPtr[k] == pMatched)
        {
            matchedIdx = k;
            break;
        }
    }

    if (pMatched != Address_Null && TRF_IsConsumed(pMatched))
    {
        needSwap = true;
    }

    if (pMatched != Address_Null && matchedIdx >= 0 && g_iReservedUid[matchedIdx] != 0
        && g_iReservedUid[matchedIdx] != GetClientUserId(player))
    {
        needSwap = true;
        TRFLog("[TRF] Reservation guard: target=%d tried to use the save reserved for uid=%d ptr=%d",
               player, g_iReservedUid[matchedIdx], view_as<int>(pMatched));
    }

    if (needSwap)
    {
        Address alt = TRF_FindUnconsumedSave(m_survivorCharacter);
        if (alt != Address_Null)
        {
            g_pTRF_This = pThis;
            g_pTRF_Data = LoadFromAddress(pThis, NumberType_Int32);
            StoreToAddress(pThis, alt, NumberType_Int32);

            pData                  = alt;
            saveOverridden         = true;
            engineMatchedCorrectly = false;

            TRF_MarkConsumed(alt);

            TRFLog("[TRF] Exclusive save: target=%d originally matched ptr=%d was taken → switching to ptr=%d",
                   player, view_as<int>(pMatched), view_as<int>(alt));
        }
        else
        {
            TRFLog("[TRF] Exclusive save: target=%d originally matched ptr=%d was taken and no other save is available",
                   player, view_as<int>(pMatched));
        }
    }
    else if (pMatched != Address_Null)
    {
        TRF_MarkConsumed(pMatched);
    }

    // Bot or player with no matching UserId data: match from the Bot saves
    Address pOwnData = TRF_FindPlayerDataByUserId(GetClientUserId(player));
    if (!saveOverridden && !engineMatchedCorrectly && (IsFakeClient(player) || !pOwnData))
    {
        bool validModel = TRF_GetSurvivorModel(player, m_survivorCharacter, ModelName, sizeof ModelName);
        pData = (!g_bTRF_ChooseBotData && validModel) ? TRF_FindBotDataByModelName(ModelName) : TRF_FindBotDataByCharacter(m_survivorCharacter);
        if (pData)
        {
            g_pTRF_This = pThis;
            g_pTRF_Data = LoadFromAddress(pThis, NumberType_Int32);
            StoreToAddress(pThis, pData, NumberType_Int32);
            TRF_MarkConsumed(pData);    // ★ Plan C: a borrowed save is marked as consumed too
        }

        // ★ Diagnostic log: see which path the player/Bot actually takes during the engine restore
        //   NOTE: when pData is null we must NEVER pass it to KeyValues::GetString — it would dereference a null pointer.
        int dbgSrcChar = -1;
        if (pData != Address_Null)
        {
            char dbgChar[8];
            SDKCall(g_hTRF_KeyValues_GetString, pData, dbgChar, sizeof dbgChar, "character", "8");
            dbgSrcChar = StringToInt(dbgChar);
        }
        TRFLog("[TRF] Restore target=%d(%s) char=%d | own save=%s | borrowed save=%s(orig char=%d)",
               player, IsFakeClient(player) ? "bot" : "player", m_survivorCharacter,
               pOwnData ? "yes" : "no",
               pData ? "yes" : "no",
               dbgSrcChar);
    }

    if (!pData)
    {
        pData = view_as<Address>(LoadFromAddress(pThis, NumberType_Int32));
        if (pData == Address_Null)
            return MRES_Ignored;
        char value[4];
        SDKCall(g_hTRF_KeyValues_GetString, pData, value, sizeof value, "teamNumber", "0");
        if (StringToInt(value) != 2)
            return MRES_Ignored;
    }

    // Back up the original save data
    char character[4];
    SDKCall(g_hTRF_KeyValues_GetString, pData, ModelName, sizeof ModelName, "ModelName", "");
    SDKCall(g_hTRF_KeyValues_GetString, pData, character, sizeof character, "character", "0");
    strcopy(g_eTRF_SavedData.ModelName, sizeof TRF_PlayerSaveData::ModelName, ModelName);
    strcopy(g_eTRF_SavedData.character, sizeof TRF_PlayerSaveData::character, character);

    // Replace with the current survivor's model and character only when valid;
    // spectators/non-survivors often carry the engine fallback models/infected/hunter.mdl.
    char liveModel[128];
    if (TRF_GetSurvivorModel(player, m_survivorCharacter, liveModel, sizeof liveModel))
    {
        SDKCall(g_hTRF_KeyValues_SetString, pData, "ModelName", liveModel);
        SDKCall(g_hSDK_KeyValues_SetInt, pData, "character", m_survivorCharacter);
    }

    // Fire the global forward
    Call_StartForward(g_hTRF_PlayerSaveDataRestorePre);
    Call_PushCell(g_pTRF_This);
    Call_PushCell(player);
    Call_Finish();
    return MRES_Ignored;
}

// ====================================================================================================
// Detour: PlayerSaveData::Restore Post — restore the original save data
// ====================================================================================================
MRESReturn TRF_PlayerSaveData_Restore_Post(Address pThis, DHookParam hParams)
{
    if (!g_bTRF_Enabled)
        return MRES_Ignored;
    if (!g_bTRF_OnRestart)
        return MRES_Ignored;

    // ★ Diagnostics: record the equipment after restore
    {
        int player = hParams.Get(1);
        if (player >= 1 && player <= MaxClients && IsClientInGame(player))
        {
            char postWeapon[64];
            int  postPrimary = GetPlayerWeaponSlot(player, 0);
            if (postPrimary != -1) GetEntityClassname(postPrimary, postWeapon, sizeof postWeapon);
            else strcopy(postWeapon, sizeof postWeapon, "(no primary weapon)");
            int postItems = 0;
            for (int s = 0; s <= 5; s++)
                if (GetPlayerWeaponSlot(player, s) != -1) postItems++;

            TRFLog("[TRF] Restore-Post target=%d char=%d after: slots=%d primary=%s",
                   player, GetEntProp(player, Prop_Send, "m_survivorCharacter"),
                   postItems, postWeapon);

            // ★ Entities that got no save: clear their weapons and keep only a pistol.
            //   These are the surplus survivors when "there are not enough saves"; by design they must not take others' equipment.
            bool assigned = false;
            for (int k = 0; k < g_iPtrCount; k++)
            {
                if (g_iAssignEntity[k] == player)
                {
                    assigned = true;
                    break;
                }
            }

            if (!assigned && g_iEntKind[player] != 3)
            {
                for (int s = 0; s <= 5; s++)
                {
                    int w = GetPlayerWeaponSlot(player, s);
                    if (w != -1)
                        RemovePlayerItem(player, w);
                }
                GivePlayerItem(player, "weapon_pistol");

                TRFLog("[TRF] No save assigned: target=%d was reset to pistol only", player);
            }
        }
    }

    if (g_eTRF_SavedData.character[0])
    {
        Address pData = (pThis != Address_Null) ? view_as<Address>(LoadFromAddress(pThis, NumberType_Int32)) : Address_Null;
        if (pData != Address_Null)
        {
            SDKCall(g_hTRF_KeyValues_SetString, pData, "ModelName", g_eTRF_SavedData.ModelName);
            SDKCall(g_hSDK_KeyValues_SetInt, pData, "character", StringToInt(g_eTRF_SavedData.character));
        }
        g_eTRF_SavedData.ModelName[0] = '\0';
        g_eTRF_SavedData.character[0] = '\0';
    }

    if (g_pTRF_This)
        StoreToAddress(g_pTRF_This, g_pTRF_Data, NumberType_Int32);

    int player = hParams.Get(1);
    Call_StartForward(g_hTRF_PlayerSaveDataRestorePost);
    Call_PushCell(g_pTRF_This);
    Call_PushCell(player);
    Call_Finish();

    g_pTRF_This = Address_Null;
    g_pTRF_Data = Address_Null;
    return MRES_Ignored;
}

// ====================================================================================================
// Helper: find a player's level-completion save data by UserId
// ====================================================================================================
Address TRF_FindPlayerDataByUserId(int userid)
{
    int count = LoadFromAddress(g_pSavedPlayersCount, NumberType_Int32);
    if (!count)
        return Address_Null;

    Address kv = view_as<Address>(LoadFromAddress(g_pSavedPlayersCount + view_as<Address>(4), NumberType_Int32));
    if (!kv)
        return Address_Null;

    Address ptr;
    char    value[12];
    for (int i; i < count; i++)
    {
        ptr = view_as<Address>(LoadFromAddress(kv + view_as<Address>(4 * i), NumberType_Int32));
        if (!ptr)
            continue;
        SDKCall(g_hTRF_KeyValues_GetString, ptr, value, sizeof value, "userID", "0");
        if (StringToInt(value) == userid)
            return ptr;
    }
    return Address_Null;
}

// ====================================================================================================
// Helper: find Bot save data by model name (priority: unused and same model > unused and different model > used and same model > used and different model)
// ====================================================================================================
Address TRF_FindBotDataByModelName(const char[] model)
{
    int count = LoadFromAddress(g_pTRF_SavedLevelRestartSurvivorBotsCount, NumberType_Int32);
    if (!count)
        return Address_Null;

    Address kv = view_as<Address>(LoadFromAddress(g_pTRF_SavedLevelRestartSurvivorBotsCount + view_as<Address>(4), NumberType_Int32));
    if (!kv)
        return Address_Null;

    Address   ptr;
    char      value[128];
    ArrayList al_Kv = new ArrayList(2);
    for (int i; i < count; i++)
    {
        ptr = view_as<Address>(LoadFromAddress(kv + view_as<Address>(4 * i), NumberType_Int32));
        if (!ptr)
            continue;
        SDKCall(g_hTRF_KeyValues_GetString, ptr, value, sizeof value, "teamNumber", "0");
        if (StringToInt(value) != 2)
            continue;
        SDKCall(g_hTRF_KeyValues_GetString, ptr, value, sizeof value, "ModelName", "");
        al_Kv.Set(al_Kv.Push(g_aTRF_BotData.FindValue(ptr) == -1 ? (strcmp(value, model, false) == 0 ? 0 : 1) : strcmp(value, model, false) == 0 ? 2
                                                                                                                                                 : 3),
                  ptr, 1);
    }

    if (!al_Kv.Length)
        ptr = Address_Null;
    else
    {
        al_Kv.Sort(Sort_Ascending, Sort_Integer);
        ptr = al_Kv.Get(0, 1);
        if (al_Kv.Get(0, 0) < 2)
            g_aTRF_BotData.Push(ptr);
    }
    delete al_Kv;
    return ptr;
}

// ====================================================================================================
// Debug log helper
// ====================================================================================================

/**
 * Emit a log line only while the debug switch is on.
 * Usage: TRFLog("[TRF] ...", args...);
 */
void TRFLog(const char[] fmt, any...)
{
    if (!g_bDebugLog)
        return;

    char buf[512];
    VFormat(buf, sizeof buf, fmt, 2);
    PrintToServer("%s", buf);
}

// ====================================================================================================
// Plan C helper: save exclusivity
// ====================================================================================================

/** Whether this save has already been consumed by another entity in this restart */
bool TRF_IsConsumed(Address ptr)
{
    for (int i = 0; i < g_iConsumedCount; i++)
        if (g_pConsumedSaves[i] == ptr)
            return true;
    return false;
}

/** Mark a save as consumed */
void TRF_MarkConsumed(Address ptr)
{
    if (ptr == Address_Null)
        return;
    if (TRF_IsConsumed(ptr))
        return;
    if (g_iConsumedCount < 64)
        g_pConsumedSaves[g_iConsumedCount++] = ptr;
}

/**
 * Whether this save is reserved by "an online player on the survivor team"
 *
 * A reservation only applies to a player who is present; once the player leaves the survivor team (idle / switches to spectator / disconnects),
 * their save becomes a public save for this restart and can be assigned to other entities.
 */
bool TRF_IsReservedByOnlineSurvivor(Address ptr)
{
    for (int k = 0; k < g_iPtrCount; k++)
    {
        if (g_pPtr[k] != ptr)
            continue;

        int uid = g_iReservedUid[k];
        if (uid <= 0)
            return false;

        int cl = GetClientOfUserId(uid);
        if (!cl || !IsClientInGame(cl) || GetClientTeam(cl) != 2)
            return false;    // player is not on the survivor team → reservation void, treated as a public save

        return true;
    }

    return false;
}

/**
 * Find a save that has not been consumed yet (same character preferred, otherwise any).
 * Returns Address_Null when none is found.
 *
 * ★ Both sources must be scanned:
 *     · SavedLevelRestartSurvivorBots (engine restart Bot saves)
 *     · SavedPlayers (player saves)
 *   Otherwise, when "a player with a save is not present", their save already entered the public pool at the allocation stage,
 *   but it cannot be found here → the 4th entity can only fall back to the engine's duplicate matching (the same save used twice).
 */
Address TRF_FindUnconsumedSave(int character)
{
    Address sameChar = Address_Null;
    Address anyChar  = Address_Null;

    // ---- unified scan of sources 0 / 1 ----
    int     sources[2];
    sources[0] = (g_pTRF_SavedLevelRestartSurvivorBotsCount != Address_Null)
                   ? LoadFromAddress(g_pTRF_SavedLevelRestartSurvivorBotsCount, NumberType_Int32)
                   : 0;
    sources[1] = (g_pSavedPlayersCount != Address_Null)
                   ? LoadFromAddress(g_pSavedPlayersCount, NumberType_Int32)
                   : 0;

    Address heads[2];
    heads[0] = (sources[0] > 0 && g_pTRF_SavedLevelRestartSurvivorBotsCount != Address_Null)
                 ? view_as<Address>(LoadFromAddress(
                     g_pTRF_SavedLevelRestartSurvivorBotsCount + view_as<Address>(4), NumberType_Int32))
                 : Address_Null;
    heads[1] = (sources[1] > 0 && g_pSavedPlayersCount != Address_Null)
                 ? view_as<Address>(LoadFromAddress(
                     g_pSavedPlayersCount + view_as<Address>(4), NumberType_Int32))
                 : Address_Null;

    for (int s = 0; s < 2 && sameChar == Address_Null; s++)
    {
        if (heads[s] == Address_Null)
            continue;

        for (int i = 0; i < sources[s]; i++)
        {
            Address ptr = view_as<Address>(LoadFromAddress(heads[s] + view_as<Address>(4 * i), NumberType_Int32));
            if (ptr == Address_Null) continue;
            if (TRF_IsConsumed(ptr)) continue;
            if (SDKCall(g_hSDK_KeyValues_GetInt, ptr, "teamNumber", 0) != 2) continue;
            if (TRF_IsReservedByOnlineSurvivor(ptr)) continue;    // exclusive save of a player who is present

            int ch = SDKCall(g_hSDK_KeyValues_GetInt, ptr, "character", -1);
            if (ch == character)
            {
                sameChar = ptr;
                break;
            }
            if (anyChar == Address_Null)
                anyChar = ptr;
        }
    }

    return (sameChar != Address_Null) ? sameChar : anyChar;
}

// ====================================================================================================
// Helper: find Bot save data by character index (same priority as above)
// ====================================================================================================
Address TRF_FindBotDataByCharacter(int character)
{
    int count = LoadFromAddress(g_pTRF_SavedLevelRestartSurvivorBotsCount, NumberType_Int32);
    if (!count)
        return Address_Null;

    Address kv = view_as<Address>(LoadFromAddress(g_pTRF_SavedLevelRestartSurvivorBotsCount + view_as<Address>(4), NumberType_Int32));
    if (!kv)
        return Address_Null;

    Address   ptr;
    char      value[128];
    ArrayList al_Kv = new ArrayList(2);
    for (int i; i < count; i++)
    {
        ptr = view_as<Address>(LoadFromAddress(kv + view_as<Address>(4 * i), NumberType_Int32));
        if (!ptr)
            continue;
        SDKCall(g_hTRF_KeyValues_GetString, ptr, value, sizeof value, "teamNumber", "0");
        if (StringToInt(value) != 2)
            continue;
        SDKCall(g_hTRF_KeyValues_GetString, ptr, value, sizeof value, "character", "0");
        al_Kv.Set(al_Kv.Push(g_aTRF_BotData.FindValue(ptr) == -1 ? (StringToInt(value) == character ? 0 : 1) : StringToInt(value) == character ? 2
                                                                                                                                               : 3),
                  ptr, 1);
    }

    if (!al_Kv.Length)
        ptr = Address_Null;
    else
    {
        al_Kv.Sort(Sort_Ascending, Sort_Integer);
        ptr = al_Kv.Get(0, 1);
        if (al_Kv.Get(0, 0) < 2)
            g_aTRF_BotData.Push(ptr);
    }
    delete al_Kv;
    return ptr;
}

// ====================================================================================================
// Wipe restart: give equipment to Bots that are "new on this map and have no matching save from the previous level"
//
//   Background (engine behavior, confirmed by decompilation):
//     On a wipe restart, PlayerSaveData::Restore unconditionally writes four fields —
//         +4068  m_iLastPrimaryWeaponId
//         +4069  m_iLastPrimaryWeaponAmmo
//         +4070  m_iLastSecondaryWeaponId
//         +16284 m_bLastHadElites (byte)
//     Then CTerrorPlayer::Spawn -> RestoreWeapons() uses these four fields to build
//     "previous primary weapon + previous secondary weapon + reserve ammo".
//     (On a wipe restart the engine does 【not】 run the per-weapon rebuild block in PlayerSaveData::Restore,
//       because that block is guarded by !IsTransitionScenarioRestart().)
//
//   Problem:
//     The equipment of the 4 survivors from the previous level (e.g. Nick/Ellis/Rochelle/Coach) lives in g_SavedLevelRestartSurvivorBots,
//     and if someone switches to a character that did not exist in the previous level (e.g. Francis) and then leaves,
//     on the wipe restart that Francis bot has no save at all → the four fields are 0 → only the starting pistol is left.
//
//   This function:
//     1. Collect the characters of save entries (teamNumber==2)
//     2. Collect the characters of all survivors present
//     3. uncovered = Bots whose present character has no save (new on this map)
//        leftovers = entries whose saved character is not present (unclaimed)
//     4. Only fill min(count) pairs; do nothing when there are no leftovers
//     5. Pair by pair: write the leftover's four last* fields directly onto the Bot (character unchanged)
// ====================================================================================================
// Wipe restart: apply an idle save's equipment to survivors that have "no transition data"
//
//   ★ Engine mechanism (confirmed by decompiling CTerrorPlayer::TransitionRestore):
//       on a wipe restart the engine looks up two save collections by 【(teamNumber, character)】:
//         g_SavedPlayers               (player saves)
//         g_SavedLevelRestartSurvivorBots (previous-level Bot saves)
//       found → PlayerSaveData::Restore(save, entity) → the engine rebuilds all equipment itself;
//       not found → DevMsg("Failed to find transition data") → nothing is done.
//
//   So survivors with "no save for their character" (e.g. Bill last level, Nick this level) never get equipment.
//
//   ★ What this plugin does (no engine logic changes, only data changes):
//       Before CDirector::Restart, temporarily rewrite the character / ModelName of one "idle save"
//       to the survivor's current character and model ——
//       then the engine matches it itself and takes 【exactly the same restore path as a player】.
//       Once restoration completes (Restart_Post) the save's original values are restored.
// ====================================================================================================

#define TRF_MAX_SAVED_ENTRIES 64

int     g_iRewrittenCount;
Address g_pRewrittenSave[TRF_MAX_SAVED_ENTRIES];
char    g_sRewrittenChar[TRF_MAX_SAVED_ENTRIES][8];
char    g_sRewrittenModel[TRF_MAX_SAVED_ENTRIES][128];

/** Find an entity for this character that is not yet assigned: save-less players first, then Bots */
int     TRF_FindEntityForChar(int ch)
{
    for (int i = 1; i <= MaxClients; i++)
        if (g_iEntKind[i] == 1 && !g_bEntAssigned[i] && g_iEntChar[i] == ch)
            return i;

    for (int i = 1; i <= MaxClients; i++)
        if (g_iEntKind[i] == 2 && !g_bEntAssigned[i] && g_iEntChar[i] == ch)
            return i;

    return 0;
}

/** Find any entity that is not yet assigned: save-less players first, then Bots */
int TRF_FindAnyEntity()
{
    for (int i = 1; i <= MaxClients; i++)
        if (g_iEntKind[i] == 1 && !g_bEntAssigned[i])
            return i;

    for (int i = 1; i <= MaxClients; i++)
        if (g_iEntKind[i] == 2 && !g_bEntAssigned[i])
            return i;

    return 0;
}

/**
 * Wipe restart: three-step save allocation.
 *
 * ① Players with their own save → take their own save and register it as "reserved"
 * ② Remaining saves → match entities on the field with the same character (save-less players first, then Bots)
 * ③ Saves still left over → hand them out in order to entities not yet assigned (save-less players first, then Bots)
 * ④ Entities that got no save → nothing assigned (the engine finds no match → default spawn, pistol only)
 *
 * ★ How the allocation is implemented: change the save's character / ModelName to the target entity's values
 *   so the engine's character match hits it; the entity's own identity is completely unchanged.
 */
void TRF_FillMissingBotEquipment()
{
    if (g_pTRF_SavedLevelRestartSurvivorBotsCount == Address_Null || g_pSavedPlayersCount == Address_Null)
        return;

    g_iRewrittenCount = 0;
    g_iPtrCount       = 0;

    // ---------- 1. Collect all saves ----------
    int     cnt       = LoadFromAddress(g_pTRF_SavedLevelRestartSurvivorBotsCount, NumberType_Int32);
    Address arr       = (cnt > 0)
                          ? view_as<Address>(LoadFromAddress(g_pTRF_SavedLevelRestartSurvivorBotsCount + view_as<Address>(4), NumberType_Int32))
                          : Address_Null;
    for (int i = 0; arr != Address_Null && i < cnt && g_iPtrCount < TRF_MAX_PTR; i++)
    {
        Address ptr = view_as<Address>(LoadFromAddress(arr + view_as<Address>(4 * i), NumberType_Int32));
        if (ptr == Address_Null) continue;
        if (SDKCall(g_hSDK_KeyValues_GetInt, ptr, "teamNumber", 0) != 2) continue;

        g_pPtr[g_iPtrCount]     = ptr;
        g_iPtrChar[g_iPtrCount] = SDKCall(g_hSDK_KeyValues_GetInt, ptr, "character", 8);
        g_iPtrUid[g_iPtrCount]  = SDKCall(g_hSDK_KeyValues_GetInt, ptr, "userID", 0);
        g_iPtrSrc[g_iPtrCount]  = 0;
        g_iPtrCount++;
    }

    cnt = LoadFromAddress(g_pSavedPlayersCount, NumberType_Int32);
    arr = (cnt > 0)
            ? view_as<Address>(LoadFromAddress(g_pSavedPlayersCount + view_as<Address>(4), NumberType_Int32))
            : Address_Null;
    for (int i = 0; arr != Address_Null && i < cnt && g_iPtrCount < TRF_MAX_PTR; i++)
    {
        Address ptr = view_as<Address>(LoadFromAddress(arr + view_as<Address>(4 * i), NumberType_Int32));
        if (ptr == Address_Null) continue;
        if (SDKCall(g_hSDK_KeyValues_GetInt, ptr, "teamNumber", 0) != 2) continue;

        g_pPtr[g_iPtrCount]     = ptr;
        g_iPtrChar[g_iPtrCount] = SDKCall(g_hSDK_KeyValues_GetInt, ptr, "character", 8);
        g_iPtrUid[g_iPtrCount]  = SDKCall(g_hSDK_KeyValues_GetInt, ptr, "userID", 0);
        g_iPtrSrc[g_iPtrCount]  = 1;
        g_iPtrCount++;
    }

    // ---------- 2. Classify entities ----------
    for (int i = 1; i <= MaxClients; i++)
    {
        g_iEntChar[i]     = -1;
        g_iEntKind[i]     = 3;
        g_bEntAssigned[i] = false;

        if (!IsClientInGame(i) || GetClientTeam(i) != 2)
            continue;

        int ch = GetEntProp(i, Prop_Send, "m_survivorCharacter");
        if (ch < 0 || ch >= 8)
            continue;

        g_iEntChar[i] = ch;

        bool isBot    = IsFakeClient(i);
        int  uid      = isBot ? 0 : GetClientUserId(i);

        bool hasOwn   = false;
        for (int k = 0; k < g_iPtrCount; k++)
        {
            if (g_iPtrSrc[k] == 1 && uid > 0 && g_iPtrUid[k] == uid)
            {
                hasOwn = true;
                break;
            }
        }

        g_iEntKind[i] = isBot ? 2 : (hasOwn ? 0 : 1);

        TRFLog("[TRF] Assign: on-field[%d] %s char=%d uid=%d type=%s",
               i, isBot ? "bot" : "player", ch, uid,
               isBot ? "Bot" : (hasOwn ? "has own save" : "player without save"));
    }

    for (int k = 0; k < g_iPtrCount; k++)
    {
        g_iAssignEntity[k] = 0;
        g_iReservedUid[k]  = 0;
    }

    // ---------- 3. Three-step assignment ----------
    // ① Players who have their own save
    for (int k = 0; k < g_iPtrCount; k++)
    {
        if (g_iPtrSrc[k] != 1)
            continue;

        int uid = g_iPtrUid[k];
        if (uid <= 0)
            continue;

        int cl = GetClientOfUserId(uid);
        if (!cl || !IsClientInGame(cl) || GetClientTeam(cl) != 2)
        {
            // ★ The player owning this save is not on the survivor team for this restart (idle / switched to spectator / disconnected)
            //   → Do not reserve it; temporarily place it into the public pool, where it can be assigned to other entities.
            g_iAssignEntity[k] = 0;
            g_iReservedUid[k]  = 0;

            TRFLog("[TRF] Public pool: the player of ptr=%d with uid=%d is not on the survivor team; for this restart it becomes a public save",
                   view_as<int>(g_pPtr[k]), uid);
            continue;
        }

        g_iAssignEntity[k] = cl;
        g_iReservedUid[k]  = uid;
        g_bEntAssigned[cl] = true;

        TRFLog("[TRF] Assign①: player[%d](uid=%d) ← own save ptr=%d char=%d",
               cl, uid, view_as<int>(g_pPtr[k]), g_iPtrChar[k]);
    }

    // ② Same character takes priority
    for (int k = 0; k < g_iPtrCount; k++)
    {
        if (g_iAssignEntity[k] != 0)
            continue;

        int pick = TRF_FindEntityForChar(g_iPtrChar[k]);
        if (pick)
        {
            g_iAssignEntity[k]   = pick;
            g_bEntAssigned[pick] = true;
            TRFLog("[TRF] Assign②: %s[%d] char=%d ← same-character save ptr=%d",
                   IsFakeClient(pick) ? "bot" : "player", pick, g_iEntChar[pick], view_as<int>(g_pPtr[k]));
        }
    }

    // ③ Remaining ones in order
    for (int k = 0; k < g_iPtrCount; k++)
    {
        if (g_iAssignEntity[k] != 0)
            continue;

        int pick = TRF_FindAnyEntity();
        if (pick)
        {
            g_iAssignEntity[k]   = pick;
            g_bEntAssigned[pick] = true;
            TRFLog("[TRF] Assign③: %s[%d] char=%d ← remaining save ptr=%d(original char=%d)",
                   IsFakeClient(pick) ? "bot" : "player", pick, g_iEntChar[pick],
                   view_as<int>(g_pPtr[k]), g_iPtrChar[k]);
        }
        else
        {
            TRFLog("[TRF] Assign③: save ptr=%d(original char=%d) has no entity available for assignment, idle",
                   view_as<int>(g_pPtr[k]), g_iPtrChar[k]);
        }
    }

    // ---------- 4. Apply: rewrite character / ModelName ----------
    for (int k = 0; k < g_iPtrCount; k++)
    {
        int cl = g_iAssignEntity[k];
        if (!cl)
            continue;

        if (g_iRewrittenCount >= TRF_MAX_SAVED_ENTRIES)
            break;

        char tmp[128];
        if (!TRF_GetSurvivorModel(cl, g_iEntChar[cl], tmp, sizeof tmp))
            continue;

        SDKCall(g_hTRF_KeyValues_GetString, g_pPtr[k], g_sRewrittenChar[g_iRewrittenCount],
                sizeof g_sRewrittenChar[], "character", "8");
        SDKCall(g_hTRF_KeyValues_GetString, g_pPtr[k], g_sRewrittenModel[g_iRewrittenCount],
                sizeof g_sRewrittenModel[], "ModelName", "");
        g_pRewrittenSave[g_iRewrittenCount] = g_pPtr[k];

        SDKCall(g_hSDK_KeyValues_SetInt, g_pPtr[k], "character", g_iEntChar[cl]);
        SDKCall(g_hTRF_KeyValues_SetString, g_pPtr[k], "ModelName", tmp);

        g_iRewrittenCount++;
    }

    // ---------- 5. Unassigned entities ----------
    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_iEntKind[i] == 3 || g_bEntAssigned[i])
            continue;

        TRFLog("[TRF] Assign: %s[%d] char=%d got no save → spawn with defaults (pistol only)",
               IsFakeClient(i) ? "bot" : "player", i, g_iEntChar[i]);
    }

    TRFLog("[TRF] Assignment complete: saves=%d, assigned=%d, rewritten=%d",
           g_iPtrCount, g_iRewrittenCount, g_iRewrittenCount);
}

void TRF_RestoreRewrittenSaves()
{
    for (int k = 0; k < g_iRewrittenCount; k++)
    {
        if (g_pRewrittenSave[k] == Address_Null) continue;
        SDKCall(g_hSDK_KeyValues_SetInt, g_pRewrittenSave[k], "character", StringToInt(g_sRewrittenChar[k]));
        SDKCall(g_hTRF_KeyValues_SetString, g_pRewrittenSave[k], "ModelName", g_sRewrittenModel[k]);
        g_pRewrittenSave[k] = Address_Null;
    }
    if (g_iRewrittenCount > 0)
        TRFLog("[TRF] Wipe-restart equipment restore: restored character / ModelName for %d saves", g_iRewrittenCount);
    g_iRewrittenCount = 0;
}

void TRF_ResetMapState()
{
    g_bTRF_OnRestart = false;
    if (g_mpTRF_RestoreByUserId != null)
        g_mpTRF_RestoreByUserId.Disable();

    g_pTRF_This = Address_Null;
    g_pTRF_Data = Address_Null;
    g_eTRF_SavedData.ModelName[0] = '\0';
    g_eTRF_SavedData.character[0] = '\0';

    if (g_aTRF_BotData != null)
        g_aTRF_BotData.Clear();

    for (int i = 0; i < g_iConsumedCount && i < sizeof(g_pConsumedSaves); i++)
        g_pConsumedSaves[i] = Address_Null;
    g_iConsumedCount = 0;

    for (int i = 0; i < g_iPtrCount && i < TRF_MAX_PTR; i++)
    {
        g_pPtr[i]          = Address_Null;
        g_iPtrChar[i]      = 0;
        g_iPtrUid[i]       = 0;
        g_iPtrSrc[i]       = 0;
        g_iAssignEntity[i] = 0;
        g_iReservedUid[i]  = 0;
    }
    g_iPtrCount = 0;

    for (int i = 0; i < g_iRewrittenCount && i < TRF_MAX_SAVED_ENTRIES; i++)
    {
        g_pRewrittenSave[i]     = Address_Null;
        g_sRewrittenChar[i][0]  = '\0';
        g_sRewrittenModel[i][0] = '\0';
    }
    g_iRewrittenCount = 0;

    for (int i = 0; i <= MaxClients; i++)
    {
        g_iEntChar[i]     = -1;
        g_iEntKind[i]     = 3;
        g_bEntAssigned[i] = false;
    }
}

void InitGameDataTransitionFix()
{
    GameData hGameData = new GameData("l4d2_restart_equipment_manager");
    if (!hGameData)
    {
        SetFailState("Failed to load gamedata/l4d2_restart_equipment_manager.txt");
        return;
    }

    g_pSavedPlayersCount = hGameData.GetAddress("SavedPlayersCount");
    if (!g_pSavedPlayersCount)
        SetFailState("Failed to find address: \"SavedPlayersCount\"");

    g_pTRF_SavedLevelRestartSurvivorBotsCount = hGameData.GetAddress("SavedLevelRestartSurvivorBotsCount");
    if (!g_pTRF_SavedLevelRestartSurvivorBotsCount)
        SetFailState("Failed to find address: \"SavedLevelRestartSurvivorBotsCount\"");

    StartPrepSDKCall(SDKCall_Raw);
    if (!PrepSDKCall_SetFromConf(hGameData, SDKConf_Signature, "KeyValues::GetInt"))
        SetFailState("Failed to find signature: \"KeyValues::GetInt\"");
    PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
    PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
    PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
    if (!(g_hSDK_KeyValues_GetInt = EndPrepSDKCall()))
        SetFailState("Failed to create SDKCall: \"KeyValues::GetInt\"");

    StartPrepSDKCall(SDKCall_Raw);
    if (!PrepSDKCall_SetFromConf(hGameData, SDKConf_Signature, "KeyValues::GetString"))
        SetFailState("Failed to find signature: \"KeyValues::GetString\"");
    PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
    PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
    PrepSDKCall_SetReturnInfo(SDKType_String, SDKPass_Pointer);
    if (!(g_hTRF_KeyValues_GetString = EndPrepSDKCall()))
        SetFailState("Failed to create SDKCall: \"KeyValues::GetString\"");

    StartPrepSDKCall(SDKCall_Raw);
    if (!PrepSDKCall_SetFromConf(hGameData, SDKConf_Signature, "KeyValues::SetString"))
        SetFailState("Failed to find signature: \"KeyValues::SetString\"");
    PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
    PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
    if (!(g_hTRF_KeyValues_SetString = EndPrepSDKCall()))
        SetFailState("Failed to create SDKCall: \"KeyValues::SetString\"");

    StartPrepSDKCall(SDKCall_Raw);
    if (!PrepSDKCall_SetFromConf(hGameData, SDKConf_Signature, "KeyValues::SetInt"))
        SetFailState("Failed to find signature: \"KeyValues::SetInt\"");
    PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
    PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
    if (!(g_hSDK_KeyValues_SetInt = EndPrepSDKCall()))
        SetFailState("Failed to create SDKCall: \"KeyValues::SetInt\"");

    TRF_InitPatchs(hGameData);
    TRF_SetupDetours(hGameData);

    delete hGameData;
}

void TRF_SetupDetours(GameData hGameData = null)
{
    g_ddTRF_Restart = DynamicDetour.FromConf(hGameData, "DD::CDirector::Restart");
    if (!g_ddTRF_Restart)
        SetFailState("Failed to create DynamicDetour: \"DD::CDirector::Restart\"");
    g_ddTRF_Restart.Enable(Hook_Pre, TRF_CDirector_Restart_Pre);
    g_ddTRF_Restart.Enable(Hook_Post, TRF_CDirector_Restart_Post);

    g_ddTRF_TransitionRestore = DynamicDetour.FromConf(hGameData, "DD::CTerrorPlayer::TransitionRestore");
    if (!g_ddTRF_TransitionRestore)
        SetFailState("Failed to create DynamicDetour: \"DD::CTerrorPlayer::TransitionRestore\"");
    g_ddTRF_TransitionRestore.Enable(Hook_Pre, TRF_CTerrorPlayer_TransitionRestore_Pre);
    g_ddTRF_TransitionRestore.Enable(Hook_Post, TRF_CTerrorPlayer_TransitionRestore_Post);

    g_ddTRF_SaveDataRestore = DynamicDetour.FromConf(hGameData, "DD::PlayerSaveData::Restore");
    if (!g_ddTRF_SaveDataRestore)
        SetFailState("Failed to create DynamicDetour: \"DD::PlayerSaveData::Restore\"");
    g_ddTRF_SaveDataRestore.Enable(Hook_Pre, TRF_PlayerSaveData_Restore_Pre);
    g_ddTRF_SaveDataRestore.Enable(Hook_Post, TRF_PlayerSaveData_Restore_Post);
}
