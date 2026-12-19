// ====================================================================================================
// Plugin name: All_round_survivor_identity_select (Survivor Identity Select)
// Plugin version: 1.0.0
// Note: follow the original plugin author's license when using or redistributing this plugin.
// Function module overview:
//   1. Character pool expansion — depends on l4d2_survivor_set_manager (the engine index pool is managed centrally by that plugin)
//   2. sm_csm character selection — players choose the survivor character to play via a menu (sm_setleast has been split off into l4d2_survivor_identity_setleast)
//   3. Duplicate character swap — when an already occupied character is selected, swap directly with the Bot or send a swap request to the player
//   (The defibrillator fix, transition Bot early recovery, and wipe-restart equipment takeover have been split into standalone plugins)
//
// Extracted from: l4d2_character_manager (character pool expansion), survivor_chat_select (8-character coexistence)
// Recommended companion: l4d_survivor_identity_fix
// ====================================================================================================
#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <colors>
#include <adminmenu>
#include <dhooks>
#include <left4dhooks>
#include <sdktools>
#include <l4d2_survivor_set>
#undef REQUIRE_PLUGIN
#include <rpg>
#include <l4d_hats>
#define REQUIRE_PLUGIN
#include <anne_survivor_pref>

// ====================================================================================================
// Module table of contents
// ====================================================================================================
// I. Basic plugin info and global variables (macros, ConVars, global state, swap system variables)
// II. Standard callbacks (OnPluginStart/End, AskPluginLoad2, Gamedata initialization)
// III. CVar change callbacks and caching (OnPluginEnableChanged, CvarChanged, GetCvars)
// IV. Admin menu (OnAdminMenuReady, ItemHandler, ShowMenuAdmin)
// V. Player character selection command and menu (cmdCsm, Csm_MenuHandler, cmdCsc, GetModelIndex)
// VI. Character grouping and conflict detection (GetCharacterGroup, IsGroupOccupied, GetGroupConflictMessage)
// VII. Character selection permission check (CanUse — combined judgment of admin/team/state/duplicate/cross-generation/cross-group)
// VIII. Character setting and state helpers (SetCharacter, IsGettingUp, IsPinned, IsClientInSafeArea)
// IX. Map and config callbacks (OnMapStart, OnConfigsExecuted, GetSurvivorSetMap, umSayText2)
// X. Event callbacks (Event_RoundStart, Event_PlayerTeam, Event_PlayerDeath, Event_PlayerLeftStartArea)
// XI. Character swap system (StartSwapFlow, Swap_FindOccupant, Swap_GetEffectiveClient, Swap_Perform,
//     Swap_ShowBotConfirmMenu, Swap_ShowPlayerRequestMenu, Swap_ShowTargetResponseMenu,
//     Swap_BotConfirmHandler, Swap_PlayerRequestHandler, Swap_TargetResponseHandler,
//     Swap_CancelIfParticipantLeft, Swap_IsInCooldown, Swap_SetCooldown)
// XII. (Split out) Defibrillator fix → l4d2_defibrillator_fix
// XIII. (Split out) Transition Bot early recovery → l4d2_transition_wrest_fix
//       (Split out) Wipe-restart equipment takeover → l4d2_restart_equipment_manager
// ====================================================================================================

// ====================================================================================================
// Basic plugin info
// ====================================================================================================
#define PLUGIN_NAME        "All_round_survivor_identity_select"
#define PLUGIN_AUTHOR      "DeatChaos25, Mi123456 & Merudo, Lux, SilverShot, $atanic $pirit, Easy | DeepSeek"
#define PLUGIN_DESCRIPTION "Survivor Identity Select"
#define PLUGIN_VERSION     "1.0.0"
#define PLUGIN_URL         "https://forums.alliedmods.net/showthread.php?p=2399163#post2399163"
#define GAMEDATA_IDENTITY  "All_round_survivor_identity_select"
#define DEBUG              0

// ====================================================================================================
// Global handles - Survivor Chat Select module
// ====================================================================================================
Handle        g_hSDK_CTerrorGameRules_GetMissionInfo;    // Get current mission info
Handle        g_hSDK_KeyValues_GetInt;                   // Read an integer value from KeyValues

StringMap     g_smSurModels;    // Mapping table of survivor model paths to indices
TopMenu       g_TopMenu;        // Admin top menu handle
TopMenuObject g_TopMenuItem = INVALID_TOPMENUOBJECT;

// ====================================================================================================
// ConVar variables
// ====================================================================================================
ConVar        g_cAdminFlags;           // Admin flags allowed to use the csm command
ConVar        g_cCrossGenFlags;        // Admin flags allowed to pick cross-generation characters when mode=2
ConVar        g_cPrecacheAllSur;       // Precache all survivor models (references the original CVar)
ConVar        g_cIdentityRepeat;       // Whether duplicate character selection is forbidden
ConVar        g_cBlockCrossGen;        // Cross-generation restriction (0 = allow all, 1 = block all, 2 = admins only)
ConVar        g_cPluginEnable;         // sm_csm player character selection toggle
ConVar        g_cSafeAreaOnly;         // Whether csm is restricted to safe areas only
ConVar        g_cDebugLog;             // Debug log toggle
ConVar        g_cPrefEnable;           // Admin character preference auto-switch toggle
StringMap     g_smSwapCooldown;    // Swap request cooldown table: key="requesterUserId:targetUserId", value=expiry timestamp

// ====================================================================================================
// Global integer variables
// ====================================================================================================
int           g_iCanUseState;                // Permission check return state (0 = usable, 1 = temporarily unusable, 2 = completely unusable, 3 = character directly duplicated - go through swap flow)
int           g_iSwapMenuTargetUserId[MAXPLAYERS + 1]; // Target in the initiator's confirmation menu
Menu          g_mPendingSwap[MAXPLAYERS + 1];          // Both participants reference the same response menu
int           g_iAdminFlags;                 // Parsed admin flags
int           g_iCrossGenFlags;              // Parsed admin flags for cross-generation selection
int           g_iOrignalSet;                 // Original survivor_set value of the current map (1 = L4D1, 2 = L4D2)
bool          g_bPrefAppliedThisMap[MAXPLAYERS + 1];
bool          g_bManualCharThisMap[MAXPLAYERS + 1];
bool          g_bPrefMenuDirty[MAXPLAYERS + 1];
bool          g_bPrefOpenedFromCsm[MAXPLAYERS + 1];
bool          g_bPendingActiveReEquip[MAXPLAYERS + 1];
int           g_iPrefRetryCount[MAXPLAYERS + 1];
Handle        g_hPrefBatch;
int           g_iPrefEditChar[MAXPLAYERS + 1];

// ====================================================================================================
// Global boolean variables
// ====================================================================================================
bool          g_bBlockUserMsg;             // Whether to intercept user rename messages
bool          g_bIdentityRepeat;           // Flag: whether duplicate characters are forbidden
bool          g_bMapStarted;               // Whether OnMapStart has fired for the active map

// ====================================================================================================
// Survivor name and model path arrays
// ====================================================================================================
static const char  g_sSurNames[][] = {
    "Nick",
    "Rochelle",
    "Coach",
    "Ellis",
    "Bill",
    "Zoey",
    "Francis",
    "Louis",
};

static const char g_sSurModels[][] = {
    "models/survivors/survivor_gambler.mdl",
    "models/survivors/survivor_producer.mdl",
    "models/survivors/survivor_coach.mdl",
    "models/survivors/survivor_mechanic.mdl",
    "models/survivors/survivor_namvet.mdl",
    "models/survivors/survivor_teenangst.mdl",
    "models/survivors/survivor_biker.mdl",
    "models/survivors/survivor_manager.mdl"
};

// ====================================================================================================
// Plugin info structure
// ====================================================================================================
public Plugin myinfo =
{
    name        = PLUGIN_NAME,
    author      = PLUGIN_AUTHOR,
    description = PLUGIN_DESCRIPTION,
    version     = PLUGIN_VERSION,
    url         = PLUGIN_URL
};

// ====================================================================================================
// Pre-load check
// Only the Left 4 Dead 2 engine is supported
// ====================================================================================================
public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    if (GetEngineVersion() != Engine_Left4Dead2)
    {
        strcopy(error, err_max, "Plugin only supports Left 4 Dead 2");
        return APLRes_SilentFailure;
    }
    MarkNativeAsOptional("L4D2_IdentityManager_ReleaseNewChar");
    RegPluginLibrary("All_round_survivor_identity_select");
    return APLRes_Success;
}

// ====================================================================================================
// Plugin startup initialization
// ====================================================================================================
public void OnPluginStart()
{
    LoadTranslations("All_round_survivor_identity_select.phrases");

    // Initialize the GameData and SDKCalls required by Survivor Chat Select
    InitGameDataSCS();
    g_smSurModels    = new StringMap();
    g_smSwapCooldown = new StringMap();
    HookUserMessage(GetUserMessageId("SayText2"), umSayText2, true);

    // Register player chat commands and admin commands
    RegConsoleCmd("sm_csm", cmdCsm, "Change the survivor character you are playing");
    RegAdminCmd("sm_csc", cmdCsc, ADMFLAG_GENERIC, "Change a survivor's character identity");
    RegAdminCmd("sm_cpref", cmdCpref, ADMFLAG_GENERIC, "Configure admin survivor character preferences");

    // Create the custom ConVars of this plugin
    g_cPluginEnable      = CreateConVar("All_round_survivor_identity_select_enable", "1", " === Allow players to use sm_csm to select their own character? (0: forbid player self-selection | 1: allow player self-selection) === ", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cSafeAreaOnly      = CreateConVar("All_round_csm_safearea_only", "1", " === Restrict players to changing characters with csm only inside safe areas? (0: usable across the whole map | 1: safe area only) === ", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cIdentityRepeat    = CreateConVar("All_round_identity_repeat", "1", "=== Forbid survivors from choosing duplicate characters? (0: allow duplicate characters | 1: forbid duplicate characters) === ", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cBlockCrossGen     = CreateConVar("All_round_block_cross_generation", "2", "=== Cross-generation character switching restriction (0: allow all | 1: block all | 2: admins only) === ", FCVAR_NONE, true, 0.0, true, 2.0);
    g_cAdminFlags        = CreateConVar("All_round_csm_admin_flags", "", "=== Admin flags allowed to use the csm command (leave empty: everyone allowed, z: only root can use it) === ", FCVAR_NONE);
    g_cCrossGenFlags     = CreateConVar("All_round_csm_crossgen_flags", "b", "=== Admin flags allowed to select cross-generation characters when All_round_block_cross_generation = 2 === ", FCVAR_NONE);
    g_cPrefEnable        = CreateConVar("All_round_pref_enable", "1", "=== Enable admin multi-priority survivor character preferences? (0: off | 1: on) === ", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cPrecacheAllSur    = FindConVar("precache_all_survivors");
    g_cDebugLog          = CreateConVar("All_round_survivor_identity_debug", "0", "=== Whether to output the debug log of this plugin (0: no | 1: yes) === ", FCVAR_NONE, true, 0.0, true, 1.0);

    // ★ Handling of jointeam 3 has been removed entirely.
    //   The previous approach was to "intercept and block" the native game handling, then manually speed up the stagger animation --
    //   That was only to work around the problem that "native jointeam3 changes the character identity".
    //   Now identity changes are handled by l4d2_survivor_identity_manager during spawn,
    //   so this command is no longer intercepted and is handed back to native game handling.

    // Add change hooks for each CVar
    g_cPluginEnable.AddChangeHook(OnPluginEnableChanged);
    g_cSafeAreaOnly.AddChangeHook(CvarChanged);
    g_cIdentityRepeat.AddChangeHook(CvarChanged);
    g_cBlockCrossGen.AddChangeHook(CvarChanged);
    g_cAdminFlags.AddChangeHook(CvarChanged);
    g_cCrossGenFlags.AddChangeHook(CvarChanged);
    g_cDebugLog.AddChangeHook(CvarChanged);

    // Initialize the admin menu
    TopMenu topmenu;
    if (LibraryExists("adminmenu") && ((topmenu = GetAdminTopMenu())))
        OnAdminMenuReady(topmenu);

    // Build the mapping table from model paths to indices
    for (int i; i < sizeof g_sSurModels; i++)
        g_smSurModels.SetValue(g_sSurModels[i], i);

    // ★ Event hooks are always enabled
    Toggle(true);

    // ★ Initialize cached values; map-dependent queries run after OnMapStart
    GetCvars();
    if (g_bMapStarted)
        GetSurvivorSetMap();
    ResetAllPrefMapState();
    g_hPrefBatch = CreateTimer(0.8, Timer_ApplyAllPrefs, _, TIMER_FLAG_NO_MAPCHANGE);
}

// ====================================================================================================
// Plugin unload cleanup
// ====================================================================================================
public void OnPluginEnd()
{
    // Disable Survivor Chat Select event hooks and Detours
    Toggle(false);

    if (g_TopMenu != null && g_TopMenuItem != INVALID_TOPMENUOBJECT)
    {
        g_TopMenu.Remove(g_TopMenuItem);
        g_TopMenuItem = INVALID_TOPMENUOBJECT;
    }

    delete g_smSwapCooldown;
}

public void OnLibraryRemoved(const char[] name)
{
    if (StrEqual(name, "adminmenu"))
    {
        g_TopMenu     = null;
        g_TopMenuItem = INVALID_TOPMENUOBJECT;
    }
}

public void OnAdminMenuReady(Handle topmenu)
{
    TopMenu tmenu = TopMenu.FromHandle(topmenu);
    if (tmenu == g_TopMenu && g_TopMenuItem != INVALID_TOPMENUOBJECT)
        return;

    g_TopMenu              = tmenu;
    TopMenuObject category = g_TopMenu.FindCategory(ADMINMENU_PLAYERCOMMANDS);
    if (category != INVALID_TOPMENUOBJECT)
        g_TopMenuItem = g_TopMenu.AddItem("sm_csc", ItemHandler, category, "sm_csc", ADMFLAG_GENERIC);
}

void ItemHandler(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id, int param, char[] buffer, int maxlength)
{
    switch (action)
    {
        case TopMenuAction_DisplayOption:
        {
            SetGlobalTransTarget(param);
            Format(buffer, maxlength, "%t", "AdminMenuChangeModel");
        }
        case TopMenuAction_SelectOption:
            cmdCsc(param, 0);
    }
}

// ====================================================================================================
// Admin menu: select a target player
// ====================================================================================================
bool CanUseAdminCsc(int client)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return false;

    if (g_cSafeAreaOnly.BoolValue && L4D_HasAnySurvivorLeftSafeArea())
    {
        TChat(client, "PrefixHint", "LeaveSafeZoneNoChange");
        return false;
    }

    if (!CheckCommandAccess(client, "sm_csc_spectator", ADMFLAG_ROOT))
    {
        int team = GetClientTeam(client);
        if (team == 3)
        {
            TChat(client, "PrefixHint", "InfectedNoCommand");
            return false;
        }
        if (team != 2 && iGetBotOfIdlePlayer(client) == 0)
        {
            TChat(client, "PrefixHint", "SpectatorNoCommand");
            return false;
        }
    }

    return true;
}

bool IsAdminTargetReadyForCsc(int effTarget)
{
    if (!IsAdminEntityReadyForPref(effTarget))
        return false;

    if (g_cSafeAreaOnly.BoolValue && !IsClientInSafeArea(effTarget))
        return false;

    return true;
}

Action cmdCsc(int client, int args)
{
    if (args) {}    // Explicitly used to silence the warning

    if (!CanUseAdminCsc(client))
        return Plugin_Handled;

    char info[32];
    char disp[MAX_NAME_LENGTH];
    Menu menu = new Menu(Csc_MenuHandler);
    TMenuTitle(menu, client, "SelectTarget");

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || GetClientTeam(i) != 2)
            continue;
        if (!IsAdminTargetReadyForCsc(i))
            continue;

        int owner = IsFakeClient(i) ? IsClientIdle(i) : i;
        if (owner && (!IsClientInGame(owner) || !CanAdminTargetSurvivor(client, owner)))
            continue;

        FormatEx(info, sizeof info, "%d", GetClientUserId(i));
        FormatEx(disp, sizeof disp, "%s - %s", GetModelName(i), GetTrueName(i));
        menu.AddItem(info, disp);
    }

    if (menu.ItemCount == 0)
    {
        delete menu;
        TChat(client, "PrefixHint", "NoValidTargetAdmin");
        return Plugin_Handled;
    }

    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

// ====================================================================================================
// Get the real display name of a player (including the idle status marker)
// ====================================================================================================
char[] GetTrueName(int client)
{
    char sName[32];
    int  Bot = IsClientIdle(client);

    if (Bot != 0)
        FormatEx(sName, sizeof(sName), "Idle: %N", Bot);
    else
        GetClientName(client, sName, sizeof(sName));

    return sName;
}

// ====================================================================================================
// Get the character name corresponding to the current model of a player
// ====================================================================================================
char[] GetModelName(int client)
{
    int  idx = GetModelIndex(client);
    char model[31];
    strcopy(model, sizeof model, idx == -1 ? "Unknown" : g_sSurNames[idx]);
    return model;
}

// ====================================================================================================
// Quickly determine the character index from the model path
// Match by the character feature at position 29 of the model path
// ====================================================================================================
int GetModelIndex(int client)
{
    int  idx = -1;
    char model[64];
    GetClientModel(client, model, sizeof model);
    if (strncmp(model, "models/survivors/survivor_", 26, false) != 0 || strlen(model) <= 29)
        return -1;
    switch (model[29])
    {
        case 'b': idx = 0;    // gambler -> Nick
        case 'd': idx = 1;    // producer -> Rochelle
        case 'c': idx = 2;    // coach -> Coach
        case 'h': idx = 3;    // mechanic -> Ellis
        case 'v': idx = 4;    // namvet -> Bill
        case 'n': idx = 5;    // teenangst -> Zoey
        case 'e': idx = 6;    // biker -> Francis
        case 'a': idx = 7;    // manager -> Louis
    }
    return idx;
}

// ====================================================================================================
// Admin menu: callback after target player selection
// ====================================================================================================
int Csc_MenuHandler(Menu menu, MenuAction action, int client, int param2)
{
    switch (action)
    {
        case MenuAction_Select:
        {
            if (!CanUseAdminCsc(client))
                return 0;

            char item[32];
            menu.GetItem(param2, item, sizeof item);
            ShowMenuAdmin(client, item);
        }
        case MenuAction_Cancel:
        {
            if (param2 == MenuCancel_ExitBack && g_TopMenu != null)
                g_TopMenu.Display(client, TopMenuPosition_LastCategory);
        }
        case MenuAction_End:
            delete menu;
    }
    return 0;
}

// ====================================================================================================
// Admin menu: character selection screen
// ====================================================================================================
void ShowMenuAdmin(int client, char[] item)
{
    int target = GetClientOfUserId(StringToInt(item));
    int effTarget = Swap_GetEffectiveClient(target);
    int owner = (effTarget > 0) ? (IsFakeClient(effTarget) ? IsClientIdle(effTarget) : effTarget) : 0;
    bool allowCrossGen = CanUseCrossGen(client) && (owner <= 0 || CanUseCrossGen(owner));

    Menu menu = new Menu(ShowMenuAdmin_MenuHandler);
    TMenuTitle(menu, client, "Character");
    char label[128];
    for (int i = 0; i < sizeof g_sSurNames; i++)
    {
        if (!allowCrossGen && IsCrossGenCharacter(i))
        {
            SetGlobalTransTarget(client);
            FormatEx(label, sizeof label, "%t", "CrossGenerationAdminTag", g_sSurNames[i]);
            menu.AddItem(item, label, ITEMDRAW_DISABLED);
        }
        else
        {
            menu.AddItem(item, g_sSurNames[i]);
        }
    }
    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
}

// ====================================================================================================
// Admin menu: handling after character selection
// ====================================================================================================
int ShowMenuAdmin_MenuHandler(Menu menu, MenuAction action, int client, int param2)
{
    switch (action)
    {
        case MenuAction_Select:
        {
            if (!CanUseAdminCsc(client))
                return 0;

            if (param2 >= 0 && param2 <= 7)
            {
                char item[32];
                menu.GetItem(param2, item, sizeof item);
                int target = GetClientOfUserId(StringToInt(item));

                // ★ The target may have already left the server (GetClientOfUserId returns 0)
                //   or is not in the survivor camp -- skip directly to avoid passing an invalid index further down
                if (target <= 0 || target > MaxClients || !IsClientInGame(target))
                {
                    TChat(client, "PrefixHint", "TargetGoneAdmin");
                    return 0;
                }

                // ★ The criteria are consistent with the rest of this plugin:
                //   "Still in the survivor camp" = survivor team, or spectating while still attached to a survivor Bot.
                //   Spectators with no attached Bot (= already left the survivor camp) and infected are not allowed to be modified.
                int  targetTeam     = GetClientTeam(target);
                bool inSurvivorCamp = (targetTeam == 2 || iGetBotOfIdlePlayer(target) != 0);

                if (!inSurvivorCamp)
                {
                    if (targetTeam == 3)
                        TChat(client, "PrefixHint", "TargetLeftTeamInfected");
                    else
                        TChat(client, "PrefixHint", "TargetLeftTeamSpectator");
                    return 0;
                }

                int effTarget = Swap_GetEffectiveClient(target);
                if (!effTarget || !IsAdminTargetReadyForCsc(effTarget))
                {
                    TChat(client, "PrefixHint", "TargetBusyAdmin");
                    return 0;
                }

                int owner = IsFakeClient(effTarget) ? IsClientIdle(effTarget) : effTarget;
                if (owner && (!IsClientInGame(owner) || !CanAdminTargetSurvivor(client, owner)))
                {
                    TChat(client, "PrefixHint", "TargetNoImmunity");
                    return 0;
                }

                // Admins must also respect cross-generation restrictions (and never hand a forbidden cross-gen character to a non-admin).
                if (IsCrossGenCharacter(param2) && (!CanUseCrossGen(client) || (owner > 0 && !CanUseCrossGen(owner))))
                {
                    TChat(client, "PrefixHint", g_cBlockCrossGen.IntValue == 2 ? "CrossGenerationAdminOnly" : "CrossGenerationDisabled");
                    return 0;
                }

                int curIdx = GetModelIndex(effTarget);
                if (curIdx == param2)
                    return 0;

                char oldName[32];
                strcopy(oldName, sizeof oldName, (curIdx >= 0 && curIdx < sizeof g_sSurNames) ? g_sSurNames[curIdx] : "Unknown");

                // Admins must also obey All_round_identity_repeat: never create duplicate characters; swap cleanly instead.
                if (g_bIdentityRepeat)
                {
                    int occupant = FindPrefOccupant(param2, effTarget);
                    if (occupant != 0)
                    {
                        if (curIdx < 0 || !IsAdminTargetReadyForCsc(occupant))
                        {
                            TChat(client, "PrefixHint", "TargetBusyAdmin");
                            return 0;
                        }

                        int occOwner = IsFakeClient(occupant) ? IsClientIdle(occupant) : occupant;
                        if (occOwner > 0 && (!IsClientInGame(occOwner) || !CanAdminTargetSurvivor(client, occOwner)))
                        {
                            TChat(client, "PrefixHint", "TargetNoImmunity");
                            return 0;
                        }

                        int fallbackChar = curIdx;
                        int botNative    = 0;
                        if (occOwner > 0 && IsCrossGenCharacter(fallbackChar) && !CanUseCrossGen(occOwner))
                        {
                            fallbackChar = FindUnoccupiedNativeChar(param2);
                            if (fallbackChar == -1)
                            {
                                botNative = FindPureBotWithNativeChar(param2, effTarget);
                                if (!botNative)
                                {
                                    TChat(client, "PrefixHint", g_cBlockCrossGen.IntValue == 2 ? "CrossGenerationAdminOnly" : "CrossGenerationDisabled");
                                    return 0;
                                }
                                fallbackChar = GetModelIndex(botNative);
                            }
                        }

                        if (botNative)
                            SetCharacterInfo(botNative, curIdx, curIdx);
                        SetCharacterInfo(effTarget, param2, param2);
                        SetCharacterInfo(occupant, fallbackChar, fallbackChar);

                        if (owner)
                            g_bManualCharThisMap[owner] = true;
                        if (occOwner)
                            g_bManualCharThisMap[occOwner] = true;

                        LogAction(client, effTarget, "\"%L\" swapped survivor character of \"%L\" (%s -> %s) with \"%L\" (-> %s)",
                                  client, effTarget, oldName, g_sSurNames[param2], occupant, g_sSurNames[fallbackChar]);

                        if (owner != client && IsClientInGame(effTarget))
                        {
                            char sAdminName[MAX_NAME_LENGTH];
                            char sTargetName[MAX_NAME_LENGTH];
                            GetClientName(client, sAdminName, sizeof(sAdminName));
                            GetClientName(effTarget, sTargetName, sizeof(sTargetName));
                            TChatAllSS("PrefixWarning", "AdminChanged", sAdminName, sTargetName);
                        }
                        return 0;
                    }
                }

                SetCharacterInfo(effTarget, param2, param2);
                if (owner)
                    g_bManualCharThisMap[owner] = true;

                LogAction(client, effTarget, "\"%L\" changed survivor character of \"%L\" (%s -> %s)",
                          client, effTarget, oldName, g_sSurNames[param2]);

                if (owner != client && IsClientInGame(effTarget))
                {
                    char sAdminName[MAX_NAME_LENGTH];
                    char sTargetName[MAX_NAME_LENGTH];
                    GetClientName(client, sAdminName, sizeof(sAdminName));
                    GetClientName(effTarget, sTargetName, sizeof(sTargetName));

                    TChatAllSS("PrefixWarning", "AdminChanged", sAdminName, sTargetName);
                }
            }
        }
        case MenuAction_Cancel:
        {
            if (param2 == MenuCancel_ExitBack && CanUseAdminCsc(client))
                cmdCsc(client, 0);
        }
        case MenuAction_End:
            delete menu;
    }
    return 0;
}

// ====================================================================================================
// sm_csm character selection toggle change callback
// Only controls whether players can use sm_csm to select a character; other features are unaffected
// ====================================================================================================
void OnPluginEnableChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    GetCvars();    // When transition_restore_fix_enabled=2, update the transition fix toggle in sync
    if (g_cPluginEnable.BoolValue)
        if (g_cDebugLog.BoolValue) PrintToServer("[SurvivorIdentity] Player character self-selection (sm_csm) is enabled.");
    else
        if (g_cDebugLog.BoolValue) PrintToServer("[SurvivorIdentity] Player character self-selection (sm_csm) is disabled; other features run normally.");

}

bool CanAdminTargetSurvivor(int adminClient, int target)
{
    if (adminClient == target)
        return true;

    if (!AnnePref_IsRealAdmin(target))
        return true;

    AdminId admin = GetUserAdmin(adminClient);
    AdminId other = GetUserAdmin(target);
    return admin != INVALID_ADMIN_ID
        && other != INVALID_ADMIN_ID
        && admin.ImmunityLevel > other.ImmunityLevel
        && admin.CanTarget(other);
}

bool IsCrossGenCharacter(int index)
{
    if (index < 0 || index > 7)
        return false;

    if (g_iOrignalSet == 1 && index <= 3)
        return true;    // L4D1 map, L4D2 character (0-3)
    if (g_iOrignalSet == 2 && index >= 4)
        return true;    // L4D2 map, L4D1 character (4-7)

    return false;
}

bool CanUseCrossGen(int client)
{
    int mode = g_cBlockCrossGen.IntValue;
    if (mode == 0)
        return true;
    if (mode == 1)
        return false;

    if (g_iCrossGenFlags == 0)
        return true;

    return CheckCommandAccess(client, "sm_csm_crossgen", g_iCrossGenFlags);
}

// ====================================================================================================
// Player command: sm_csm opens the character selection menu
// ====================================================================================================
Action cmdCsm(int client, int args)
{
    if (!client || !IsClientInGame(client))
        return Plugin_Handled;

    if (args >= 1)
    {
        char sub[16];
        GetCmdArg(1, sub, sizeof sub);
        if (StrEqual(sub, "pref", false))
            return HandlePrefSubcommand(client, args, 2);
    }

    if (!g_cPluginEnable.BoolValue)
    {
        TChat(client, "PrefixHint", "SelfSelectOff");
        return Plugin_Handled;
    }

    if (!CanUse(client))
        return Plugin_Handled;

    bool allowCrossGen = CanUseCrossGen(client);
    Menu menu = new Menu(Csm_MenuHandler);
    TMenuTitle(menu, client, "SelectCharacter");

    char info[8], label[128];
    if (g_cPrefEnable.BoolValue && AnnePref_CanUsePref(client))
    {
        FormatPrefEntryLabel(client, label, sizeof label);
        menu.AddItem("pref", label);
    }

    for (int i = 0; i < sizeof g_sSurNames; i++)
    {
        IntToString(i, info, sizeof info);
        if (!allowCrossGen && IsCrossGenCharacter(i))
        {
            SetGlobalTransTarget(client);
            FormatEx(label, sizeof label, "%t", "CrossGenerationAdminTag", g_sSurNames[i]);
            menu.AddItem(info, label, ITEMDRAW_DISABLED);
        }
        else
        {
            menu.AddItem(info, g_sSurNames[i]);
        }
    }

    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
    return Plugin_Handled;
}

// ====================================================================================================
// Player menu selection callback
// ====================================================================================================
int Csm_MenuHandler(Menu menu, MenuAction action, int client, int param2)
{
    switch (action)
    {
        case MenuAction_Select:
        {
            char info[8];
            if (!menu.GetItem(param2, info, sizeof info))
                return 0;

            if (StrEqual(info, "pref"))
            {
                g_bPrefOpenedFromCsm[client] = true;
                ShowPrefMainMenu(client);
                return 0;
            }

            int effClient = Swap_GetEffectiveClient(client);
            // Safe area restriction: when safe-area-only is enabled, changing character is forbidden after leaving the safe area
            if (g_cSafeAreaOnly.BoolValue && (!effClient || !IsClientInSafeArea(effClient)))
            {
                TChat(client, "PrefixHint", "SafeZoneLock");
                return 0;
            }

            int selected = StringToInt(info);
            if (selected >= 0 && selected <= 7)
            {
                if (CanUse(client, _, selected))
                {
                    SetCharacter(client, client, false, false, selected, selected);
                    g_bManualCharThisMap[client] = true;
                }
                else if (g_iCanUseState == 1)
                    cmdCsm(client, 0);
                else if (g_iCanUseState == 3)
                    StartSwapFlow(client, selected);
            }
        }
        case MenuAction_End:
            delete menu;
    }
    return 0;
}

// ====================================================================================================
// Character group detection (for the L4D1 map cross-group switching restriction)
// In L4D1 maps, L4D2 survivors and L4D1 survivors share the same group index:
//   Group A: Nick(0) / Bill(4)
//   Group B: Rochelle(1) / Zoey(5)
//   Group C: Coach(2) / Louis(7)
//   Group D: Ellis(3) / Francis(6)
// ====================================================================================================

/**
 * Get the group number the character belongs to
 */
int GetCharacterGroup(int index)
{
    switch (index)
    {
        case 0, 4: return 0;
        case 1, 5: return 1;
        case 2, 7: return 2;
        case 3, 6: return 3;
    }
    return -1;
}

/**
 * Check whether the target group is already occupied (occupied if any character in the group is being played)
 */
bool IsGroupOccupied(int group, int excludeClient)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == excludeClient || !IsClientInGame(i)) continue;
        if (GetClientTeam(i) != 2) continue;
        int idx = GetModelIndex(i);
        if (idx == -1) continue;
        if (GetCharacterGroup(idx) == group)
            return true;
    }
    return false;
}

/**
 * Get the hint message for a cross-group switching conflict
 */
void SendGroupConflictMessage(int client, int index)
{
    switch (index)
    {
        case 0, 4: TChatSS(client, "PrefixHint", "GroupConflict", "Nick", "Bill");
        case 1, 5: TChatSS(client, "PrefixHint", "GroupConflict", "Rochelle", "Zoey");
        case 2, 7: TChatSS(client, "PrefixHint", "GroupConflict", "Coach", "Louis");
        case 3, 6: TChatSS(client, "PrefixHint", "GroupConflict", "Ellis", "Francis");
        default:  TChat(client, "PrefixHint", "GroupConflictGeneric");
    }
}

// ====================================================================================================
// Permission and state checks
// Determines whether the player is allowed to use the character switching feature
// ====================================================================================================
bool CanUse(int client, bool checkAdmin = true, int index = -1)
{
    // Admin permission check
    if (checkAdmin && !CheckCommandAccess(client, "", g_iAdminFlags))
    {
        TChat(client, "PrefixHint", "AdminOnlyMenu");
        g_iCanUseState = 2;
        return false;
    }

    // Spectator check (not idle)
    if (GetClientTeam(client) == 1 && iGetBotOfIdlePlayer(client) == 0)
    {
        TChat(client, "PrefixHint", "SpectatorNoCommand");
        g_iCanUseState = 2;
        return false;
    }

    // State checks by team
    switch (GetClientTeam(client))
    {
        case 1:    //  spectator / idle
        {
            int iBot = iGetBotOfIdlePlayer(client);
            if (iBot != 0)
            {
                if (!IsPlayerAlive(iBot))
                {
                    TChat(client, "PrefixHint", "DeadNoCommand");
                    g_iCanUseState = 2;
                    return false;
                }
                if (L4D_IsPlayerStaggering(iBot))
                {
                    TChat(client, "PrefixHint", "StunnedNoCommand");
                    g_iCanUseState = 1;
                    return false;
                }
                if (IsGettingUp(iBot))
                {
                    TChat(client, "PrefixHint", "GettingUpNoCommand");
                    g_iCanUseState = 1;
                    return false;
                }
                if (IsPinned(iBot))
                {
                    TChat(client, "PrefixHint", "PinnedNoCommand");
                    g_iCanUseState = 1;
                    return false;
                }
            }
        }
        case 2:    // Survivor
        {
            if (!IsPlayerAlive(client))
            {
                TChat(client, "PrefixHint", "DeadNoCommand");
                g_iCanUseState = 2;
                return false;
            }
            if (L4D_IsPlayerStaggering(client))
            {
                TChat(client, "PrefixHint", "StunnedNoCommand");
                g_iCanUseState = 1;
                return false;
            }
            if (IsGettingUp(client))
            {
                TChat(client, "PrefixHint", "GettingUpNoCommand");
                g_iCanUseState = 1;
                return false;
            }
            if (IsPinned(client))
            {
                TChat(client, "PrefixHint", "PinnedNoCommand");
                g_iCanUseState = 1;
                return false;
            }
        }
        case 3:    // Infected
        {
            TChat(client, "PrefixHint", "InfectedNoCommand");
            g_iCanUseState = 2;
            return false;
        }
    }

    if (!checkAdmin) return true;

    // Switching is forbidden after leaving the safe area (controlled by cvar)
    if (g_cSafeAreaOnly.BoolValue && L4D_HasAnySurvivorLeftSafeArea())
    {
        TChat(client, "PrefixHint", "LeaveSafeZoneNoChange");
        g_iCanUseState = 2;
        return false;
    }

    // Cross-generation character switching restriction (checked BEFORE duplicate/swap flow and independently of repeat setting)
    if (index >= 0 && index <= 7 && IsCrossGenCharacter(index) && !CanUseCrossGen(client))
    {
        TChat(client, "PrefixHint", g_cBlockCrossGen.IntValue == 2 ? "CrossGenerationAdminOnly" : "CrossGenerationDisabled");
        g_iCanUseState = 1;
        return false;
    }

    // Duplicate character check
    if (index >= 0 && g_bIdentityRepeat)
    {
        // Check whether the target character is already played directly by someone
        for (int target = 1; target <= MaxClients; target++)
        {
            if (target == client || !IsClientInGame(target)) continue;
            if (GetClientTeam(target) != 2) continue;
            if (GetModelIndex(target) != index) continue;
            // If the occupier is a Bot and the idle player attached to it is the client itself, it does not count as a duplicate (direct switch)
            if (IsFakeClient(target))
            {
                int idlePlayer = IsClientIdle(target);
                if (idlePlayer == client)
                    continue;
            }
            // State 3: the character is directly duplicated, the menu callback handles the swap flow (bot swaps directly / player sends a request)
            g_iCanUseState = 3;
            return false;
        }

        // L4D1 map cross-group switching restriction
        // Trigger condition: All_round=0 and repeat=1 and the current map is an L4D1 map
        if (L4D2_SurvivorSet_GetEffective() == 1)
        {
            int targetGroup = GetCharacterGroup(index);
            if (targetGroup != -1)
            {
                int currentIdx = -1;
                if (GetClientTeam(client) == 2)
                    currentIdx = GetModelIndex(client);
                else if (GetClientTeam(client) == 1)
                {
                    int iBot = iGetBotOfIdlePlayer(client);
                    if (iBot != 0)
                        currentIdx = GetModelIndex(iBot);
                }

                int currentGroup = GetCharacterGroup(currentIdx);

                // Cross-group switch and the target group is already occupied
                if (currentGroup != -1 && currentGroup != targetGroup && IsGroupOccupied(targetGroup, client))
                {
                    g_iCanUseState = 1;
                    SendGroupConflictMessage(client, index);
                    return false;
                }
            }
        }
    }

    g_iCanUseState = 0;
    return true;
}

// ====================================================================================================
// Character setting entry point
// Called by menus and commands, performs a second validation before executing
// ====================================================================================================
/**
 * Set the character.
 *
 * @param bypass  true = skip all pre-checks (for the admin menu only,
 *                so even an admin outside the survivor team or already dead can change)
 */
void SetCharacter(int client, int victim, bool back, bool type, int character, int modelIndex, bool bypass = false)
{
    // Invalid target (left the server / bad index) -> return directly, do not pass it on
    if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim))
        return;

    if (!bypass && !CanUse(client, false, modelIndex)) return;
    SetCharacterInfo(victim, character, modelIndex);

    if (back == false) return;
    if (type == false) cmdCsm(client, 0);
    else cmdCsc(client, 0);
}

// ====================================================================================================
// Player state detection functions
// ====================================================================================================

/**
 * Check whether the player is in the getting-up animation
 * Determined by the current model and sequence number
 */
bool IsGettingUp(int client)
{
    char model[64];
    GetClientModel(client, model, sizeof model);
    if (strncmp(model, "models/survivors/survivor_", 26, false) != 0 || strlen(model) <= 29)
        return false;
    switch (model[29])
    {
        case 'b':    // Nick
        {
            switch (GetEntProp(client, Prop_Send, "m_nSequence"))
            {
                case 680, 667, 671, 672, 630, 620, 627: return true;
            }
        }
        case 'd':    // Rochelle
        {
            switch (GetEntProp(client, Prop_Send, "m_nSequence"))
            {
                case 687, 679, 678, 674, 638, 635, 629: return true;
            }
        }
        case 'c':    // Coach
        {
            switch (GetEntProp(client, Prop_Send, "m_nSequence"))
            {
                case 669, 661, 660, 656, 630, 627, 621: return true;
            }
        }
        case 'h':    // Ellis
        {
            switch (GetEntProp(client, Prop_Send, "m_nSequence"))
            {
                case 684, 676, 675, 671, 625, 635, 632: return true;
            }
        }
        case 'v':    // Bill
        {
            switch (GetEntProp(client, Prop_Send, "m_nSequence"))
            {
                case 772, 764, 763, 759, 538, 535, 528: return true;
            }
        }
        case 'n':    // Zoey
        {
            switch (GetEntProp(client, Prop_Send, "m_nSequence"))
            {
                case 824, 823, 819, 809, 547, 544, 537: return true;
            }
        }
        case 'e':    // Francis
        {
            switch (GetEntProp(client, Prop_Send, "m_nSequence"))
            {
                case 775, 767, 766, 762, 541, 539, 531: return true;
            }
        }
        case 'a':    // Louis
        {
            switch (GetEntProp(client, Prop_Send, "m_nSequence"))
            {
                case 772, 764, 763, 759, 538, 535, 528: return true;
            }
        }
        case 'w':    // Fallback/compatibility
        {
            switch (GetEntProp(client, Prop_Send, "m_nSequence"))
            {
                case 687, 679, 678, 674, 638, 635, 629: return true;
            }
        }
    }
    return false;
}

/**
 * Check whether the player is being pinned by a special infected
 */
bool IsPinned(int client)
{
    if (GetEntPropEnt(client, Prop_Send, "m_tongueOwner") > 0) return true;
    if (GetEntPropEnt(client, Prop_Send, "m_pounceAttacker") > 0) return true;
    if (GetEntPropEnt(client, Prop_Send, "m_jockeyAttacker") > 0) return true;
    if (GetEntPropEnt(client, Prop_Send, "m_carryAttacker") > 0) return true;
    if (GetEntPropEnt(client, Prop_Send, "m_pummelAttacker") > 0) return true;
    return false;
}

/**
 * Check whether the player is inside the safe area (start or end)
 */
stock bool IsClientInSafeArea(int client)
{
    int nav = L4D_GetLastKnownArea(client);
    if (!nav) return false;
    int  iAttr         = L4D_GetNavArea_SpawnAttributes(view_as<Address>(nav));
    bool bInStartPoint = !!(iAttr & 0x80);
    bool bInCheckPoint = !!(iAttr & 0x800);
    if (!bInStartPoint && !bInCheckPoint) return false;
    return true;
}

// ====================================================================================================
// User message interception
// Suppresses the name-change notice produced when a Bot takes over
// ====================================================================================================
Action umSayText2(UserMsg msg_id, BfRead msg, const int[] players, int playersNum, bool reliable, bool init)
{
    if (!g_bBlockUserMsg) return Plugin_Continue;

    msg.ReadByte();
    msg.ReadByte();

    char buffer[254];
    msg.ReadString(buffer, sizeof buffer, true);
    if (strcmp(buffer, "#Cstrike_Name_Change") == 0)
        return Plugin_Handled;

    return Plugin_Continue;
}

// ====================================================================================================
// Map and config loading
// ====================================================================================================

/**
 * Triggered when the map starts loading
 * Marks the map as loaded and precaches all survivor models
 */
public void OnMapStart()
{
    g_bMapStarted = true;
    GetSurvivorSetMap();
    ResetAllPrefMapState();
    if (g_cPrecacheAllSur != null)
        g_cPrecacheAllSur.IntValue = 1;
    for (int i; i < sizeof g_sSurModels; i++)
        PrecacheModel(g_sSurModels[i], true);
}

public void OnMapEnd()
{
    g_bMapStarted = false;
    g_hPrefBatch = null;
}

/**
 * Get the original survivor_set value of the current map
 */
int GetSurvivorSetMap()
{
    if (!g_bMapStarted)
        return g_iOrignalSet;

    Address pMissionInfo = SDKCall(g_hSDK_CTerrorGameRules_GetMissionInfo);
    g_iOrignalSet        = pMissionInfo ? SDKCall(g_hSDK_KeyValues_GetInt, pMissionInfo, "survivor_set", 2) : 0;
    return g_iOrignalSet;
}

/**
 * Triggered after configs have been executed
 * Guard map queries and model precaching with g_bMapStarted in case GameInit flushes
 * queued config callbacks before LevelInit/OnMapStart creates modelprecache.
 */
public void OnConfigsExecuted()
{
    GetCvars();
    if (!g_bMapStarted)
        return;

    GetSurvivorSetMap();
    for (int i; i < sizeof g_sSurModels; i++)
        PrecacheModel(g_sSurModels[i], true);
}

/**
 * Generic callback for sub-CVar changes
 */
void CvarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    GetCvars();

}

/**
 * Read all CVar values and update the internal state variables
 */
void GetCvars()
{
    char flags[16];
    g_cAdminFlags.GetString(flags, sizeof flags);
    g_iAdminFlags      = ReadFlagString(flags);
    g_cCrossGenFlags.GetString(flags, sizeof flags);
    g_iCrossGenFlags   = ReadFlagString(flags);
    g_bIdentityRepeat  = g_cIdentityRepeat.BoolValue;
}

public void OnClientDisconnect(int client)
{
    if (1 <= client <= MaxClients)
    {
        g_iSwapMenuTargetUserId[client] = 0;
        g_bPrefAppliedThisMap[client]   = false;
        g_bManualCharThisMap[client]    = false;
        g_bPrefMenuDirty[client]        = false;
        g_bPrefOpenedFromCsm[client]    = false;
        g_bPendingActiveReEquip[client] = false;
        g_iPrefRetryCount[client]       = 0;
        g_iPrefEditChar[client]         = -1;
        Swap_CancelIfParticipantLeft(client);
    }
}

public void L4D_RPG_OnClientDataLoaded(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
        return;

    if (!g_bPrefAppliedThisMap[client] && !g_bManualCharThisMap[client])
        ScheduleClientPrefApply(client, 0.25);
}

// ====================================================================================================
// Automatic model assignment system toggle
// Controls registration/unregistration of all event hooks and Detours
// ====================================================================================================
void Toggle(bool enable)
{
    static bool enabled;
    if (!enabled && enable)
    {
        enabled = true;

        HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
        HookEvent("player_team", Event_PlayerTeam, EventHookMode_Pre);
        HookEvent("bot_player_replace", Event_BotPlayerReplace, EventHookMode_Post);
        HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
        HookEvent("player_left_start_area", Event_PlayerLeftStartArea, EventHookMode_PostNoCopy);

    }
    else if (enabled && !enable)
    {
        enabled = false;

        UnhookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
        UnhookEvent("player_team", Event_PlayerTeam, EventHookMode_Pre);
        UnhookEvent("bot_player_replace", Event_BotPlayerReplace, EventHookMode_Post);
        UnhookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
        UnhookEvent("player_left_start_area", Event_PlayerLeftStartArea, EventHookMode_PostNoCopy);

    }
}

// ====================================================================================================
// Game event callbacks
// ====================================================================================================

/**
 * Reset the Bot/Player swap flags at round start
 */
void Event_RoundStart(Event event, char[] name, bool dontBroadcast)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_mPendingSwap[i] != null)
            g_mPendingSwap[i].Cancel();
        g_iPrefRetryCount[i] = 0;
    }

    g_hPrefBatch = CreateTimer(0.6, Timer_ApplyAllPrefs, _, TIMER_FLAG_NO_MAPCHANGE);
}

void Event_BotPlayerReplace(Event event, const char[] name, bool dontBroadcast)
{
    int player = GetClientOfUserId(event.GetInt("player"));
    if (!player || !IsClientInGame(player) || IsFakeClient(player))
        return;

    if (!g_bPrefAppliedThisMap[player] && !g_bManualCharThisMap[player])
        ScheduleClientPrefApply(player, 0.35);
}

/**
 * Triggered when a player leaves the safe area
 * Closes this plugin's menus for all players (character selection, swap requests, etc.) so they do not stay in a menu after the round starts
 */
void Event_PlayerLeftStartArea(Event event, char[] name, bool dontBroadcast)
{
    // No longer cancels all player menus automatically; the safe area is now checked when the player picks a menu option
}

/**
 * Triggered when a player changes team
 */
void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (!client || !IsClientInGame(client) || IsFakeClient(client)) return;

    // If this player is the target of the current swap request and is leaving the survivor team, close their menu immediately
    if (event.GetInt("oldteam") == 2 && event.GetInt("team") != 2)
    {
        Swap_CancelIfParticipantLeft(client);
    }

    if (event.GetInt("team") != 2) return;

    if (!g_bPrefAppliedThisMap[client] && !g_bManualCharThisMap[client])
        ScheduleClientPrefApply(client, 0.4);
}

/**
 * Player death event
 * If the victim is the target of the current swap request (or the Bot controlled by the target idle player), close their menu immediately
 */
void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
    int victim = GetClientOfUserId(event.GetInt("userid"));
    if (!victim || !IsClientInGame(victim)) return;

    // Case 1: the victim is the swap target themself
    Swap_CancelIfParticipantLeft(victim);

    // Case 2: the victim is a Bot, and the idle player controlling that Bot is the swap target
    if (IsFakeClient(victim) && GetClientTeam(victim) == 2)
    {
        int idlePlayer = IsClientIdle(victim);
        if (idlePlayer != 0 && IsClientInGame(idlePlayer))
        {
            Swap_CancelIfParticipantLeft(idlePlayer);
        }
    }
}

int Swap_GetParticipant(Menu menu, int item)
{
    char userid[12];
    menu.GetItem(item, userid, sizeof userid);
    return GetClientOfUserId(StringToInt(userid));
}

void Swap_CancelIfParticipantLeft(int client)
{
    Menu menu = g_mPendingSwap[client];
    if (menu == null)
        return;

    int requester = Swap_GetParticipant(menu, 0);
    int target = Swap_GetParticipant(menu, 1);
    if (requester)
        g_mPendingSwap[requester] = null; // This path sends its own cancellation message.
    menu.Cancel();

    if (client == target)
    {
        if (target && IsClientInGame(target))
            TChat(target, "PrefixHint", "TargetLeft");
        if (requester && IsClientInGame(requester))
            TChat(requester, "PrefixHint", "TargetLeftNamed", target);
    }
    else if (client == requester)
    {
        if (target && IsClientInGame(target))
            TChat(target, "PrefixHint", "SwapAbort");
    }
}

// ====================================================================================================
// Character info setup core
// ====================================================================================================

/**
 * Set the player's survivor character and model
 * @param client      Target player
 * @param character   Internal character index (used for m_survivorCharacter)
 * @param modelIndex  Model array index (used for setting the entity model)
 */
void SetCharacterInfo(int client, int character, int modelIndex, bool reEquipWeapons = true)
{
    // ★ Fallback: return immediately if any caller passes an invalid index, to avoid GetClientTeam(0) throwing an exception
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return;

    // Changing either offered character invalidates a pending request.
    int owner = IsFakeClient(client) ? IsClientIdle(client) : client;
    if (owner && g_mPendingSwap[owner] != null)
        g_mPendingSwap[owner].Cancel();

    // If the engine currently uses the L4D1 index pool, convert the L4D2 index to the internal L4D1 index
    if (L4D2_SurvivorSet_GetEffective() == 1)
        character = ConvertToInternalCharacter(character);

#if DEBUG
    int         buf = -1;
    static char ModelName[128];
    GetClientModel(client, ModelName, sizeof ModelName);
    g_smSurModels.GetValue(ModelName, buf);
    LogError("Set \"%N\" Character \"%s\" to \"%s\"", client, buf != -1 ? g_sSurNames[buf] : ModelName, g_sSurNames[modelIndex]);
#endif

    if (modelIndex < 0 || modelIndex >= sizeof(g_sSurModels))
        return;

    switch (GetClientTeam(client))
    {
        case 1:    // Idle spectator
        {
            int iBot = iGetBotOfIdlePlayer(client);
            if (iBot != 0)
            {
                ReleaseIdentityManagerNewChar(iBot);
                SetEntProp(iBot, Prop_Send, "m_survivorCharacter", character);
                if (IsPlayerAlive(iBot))
                {
                    if (!IsModelPrecached(g_sSurModels[modelIndex]))
                        PrecacheModel(g_sSurModels[modelIndex], true);
                    SetEntityModel(iBot, g_sSurModels[modelIndex]);
                    ResetSurvivorAnimState(iBot);
                    RefreshClientHat(iBot);
                }
                g_bBlockUserMsg = true;
                SetClientInfo(iBot, "name", g_sSurNames[modelIndex]);
                g_bBlockUserMsg = false;
                if (reEquipWeapons)
                    ReEquipWeapons(iBot);
            }
        }
        case 2:    // Survivor
        {
            ReleaseIdentityManagerNewChar(client);
            SetEntProp(client, Prop_Send, "m_survivorCharacter", character);
            if (IsPlayerAlive(client))
            {
                if (!IsModelPrecached(g_sSurModels[modelIndex]))
                    PrecacheModel(g_sSurModels[modelIndex], true);
                SetEntityModel(client, g_sSurModels[modelIndex]);
                ResetSurvivorAnimState(client);
                RefreshClientHat(client);
            }

            if (IsFakeClient(client))
            {
                g_bBlockUserMsg = true;
                SetClientInfo(client, "name", g_sSurNames[modelIndex]);
                g_bBlockUserMsg = false;
            }
            if (reEquipWeapons)
                ReEquipWeapons(client);
        }
    }
}

void ReleaseIdentityManagerNewChar(int client)
{
    if (client < 1 || client > MaxClients)
        return;
    if (GetFeatureStatus(FeatureType_Native, "L4D2_IdentityManager_ReleaseNewChar") == FeatureStatus_Available)
        L4D2_IdentityManager_ReleaseNewChar(client);
}

void ResetSurvivorAnimState(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client) || GetClientTeam(client) != 2 || !IsPlayerAlive(client))
        return;
    if (GetFeatureStatus(FeatureType_Native, "PlayerAnimState.FromPlayer") != FeatureStatus_Available
        || GetFeatureStatus(FeatureType_Native, "PlayerAnimState.ResetMainActivity") != FeatureStatus_Available)
        return;

    PlayerAnimState anim = PlayerAnimState.FromPlayer(client);
    if (anim != view_as<PlayerAnimState>(Address_Null))
        anim.ResetMainActivity();
}

void RefreshClientHat(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
        return;
    if (!LibraryExists("l4d_hats")
        || GetFeatureStatus(FeatureType_Native, "Hats_GetClientHat") != FeatureStatus_Available
        || GetFeatureStatus(FeatureType_Native, "Hats_SetClientHat") != FeatureStatus_Available)
        return;

    int hat = Hats_GetClientHat(client);
    if (hat >= 0)
        Hats_SetClientHat(client, hat);
}

/**
 * Get the Bot controlled by the given idle player
 */
int iGetBotOfIdlePlayer(int client)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && IsFakeClient(i) && GetClientTeam(i) == 2 && IsClientIdle(i) == client)
            return i;
    }
    return 0;
}

/**
 * Check whether the specified Bot has a corresponding idle player
 */
int IsClientIdle(int client)
{
    if (!HasEntProp(client, Prop_Send, "m_humanSpectatorUserID")) return 0;
    return GetClientOfUserId(GetEntProp(client, Prop_Send, "m_humanSpectatorUserID"));
}

/**
 * Convert an external character index to the index used internally by the game
 * Mainly used to maintain compatibility with the character mapping in L4D1 maps
 */
int ConvertToInternalCharacter(int SurvivorCharacterType)
{
    switch (SurvivorCharacterType)
    {
        case 4: return 0;    // Bill -> Nick slot
        case 5: return 1;    // Zoey -> Rochelle slot
        case 6: return 3;    // Francis -> Ellis slot
        case 7: return 2;    // Louis -> Coach slot
        case 9: return 8;    // Extension
    }
    return SurvivorCharacterType;
}

// ====================================================================================================
// Weapon re-equipping
// Weapons must be re-given after changing the model to correct the view and animations
// ====================================================================================================

/**
 * Re-equip existing weapon entities without deleting/recreating them.
 * Refreshes world attachments immediately and defers active weapon re-deploy
 * to the next frame so l4d2_pickup's same-frame switch lock does not suppress
 * SetViewModel() and leave first-person arms stuck on the old character.
 */
void ReEquipWeapons(int client)
{
    if (!IsPlayerAlive(client)) return;

    int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
    if (active <= MaxClients) return;

    int primary = GetPlayerWeaponSlot(client, L4D_WEAPON_SLOT_PRIMARY);
    int primaryRef = primary > MaxClients ? EntIndexToEntRef(primary) : INVALID_ENT_REFERENCE;
    int primaryAmmoType = primary > MaxClients ? GetEntProp(primary, Prop_Send, "m_iPrimaryAmmoType") : -1;
    bool hasPrimaryReserve = 0 < primaryAmmoType < GetEntPropArraySize(client, Prop_Send, "m_iAmmo");
    int primaryReserve = hasPrimaryReserve ? GetEntProp(client, Prop_Send, "m_iAmmo", _, primaryAmmoType) : 0;
    float nextAttack = GetEntPropFloat(client, Prop_Send, "m_flNextAttack");

    for (int slot = L4D_WEAPON_SLOT_PILLS; slot >= L4D_WEAPON_SLOT_PRIMARY; slot--)
    {
        if (!IsClientInGame(client) || GetClientTeam(client) != 2 || !IsPlayerAlive(client))
            return;

        int weapon = GetPlayerWeaponSlot(client, slot);
        if (weapon > MaxClients && weapon != active)
            ReEquipExistingItem(client, weapon, false);
    }

    if (!IsClientInGame(client) || GetClientTeam(client) != 2 || !IsPlayerAlive(client))
        return;

    if (hasPrimaryReserve && EntRefToEntIndex(primaryRef) == primary
        && GetPlayerWeaponSlot(client, L4D_WEAPON_SLOT_PRIMARY) == primary)
        SetEntProp(client, Prop_Send, "m_iAmmo", primaryReserve, _, primaryAmmoType);

    if (GetEntPropFloat(client, Prop_Send, "m_flNextAttack") < nextAttack)
        SetEntPropFloat(client, Prop_Send, "m_flNextAttack", nextAttack);

    ResetSurvivorAnimState(client);

    int userid = GetClientUserId(client);
    if (userid > 0 && !g_bPendingActiveReEquip[client])
    {
        g_bPendingActiveReEquip[client] = true;
        RequestFrame(Frame_ReEquipActiveWeapon, userid);
    }
}

bool CanReEquipActiveSafely(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client)
        || GetClientTeam(client) != 2 || !IsPlayerAlive(client))
        return false;

    if (L4D_IsPlayerIncapacitated(client) || L4D_IsPlayerHangingFromLedge(client)
        || IsPinned(client) || IsGettingUp(client) || L4D_IsPlayerStaggering(client))
        return false;

    if (IsFakeClient(client))
        return true;

    if (L4D2_GetPlayerUseAction(client) != L4D2UseAction_None
        || L4D2_GetPlayerUseActionOwner(client) > 0
        || L4D_GetPlayerReviveTarget(client) > 0)
        return false;

    if ((GetClientButtons(client) & (IN_ATTACK | IN_ATTACK2)) != 0)
        return false;

    int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
    if (active > MaxClients)
    {
        if (active == GetPlayerWeaponSlot(client, L4D_WEAPON_SLOT_CARRIED))
            return false;
        if (HasEntProp(active, Prop_Data, "m_bInReload") && GetEntProp(active, Prop_Data, "m_bInReload"))
            return false;
    }

    return true;
}

void Frame_ReEquipActiveWeapon(int userid)
{
    int client = GetClientOfUserId(userid);
    if (client < 1 || client > MaxClients)
        return;

    g_bPendingActiveReEquip[client] = false;

    if (!CanReEquipActiveSafely(client))
        return;

    int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
    if (active <= MaxClients || GetEntPropEnt(active, Prop_Send, "m_hOwnerEntity") != client)
        return;

    float nextAttack = GetEntPropFloat(client, Prop_Send, "m_flNextAttack");
    ReEquipExistingItem(client, active, true);

    if (!IsClientInGame(client) || GetClientTeam(client) != 2 || !IsPlayerAlive(client))
        return;

    if (GetEntPropFloat(client, Prop_Send, "m_flNextAttack") < nextAttack)
        SetEntPropFloat(client, Prop_Send, "m_flNextAttack", nextAttack);

    ResetSurvivorAnimState(client);
}

void ReEquipExistingItem(int client, int weapon, bool isActive = false)
{
    int ammoType = GetEntProp(weapon, Prop_Send, "m_iPrimaryAmmoType");
    bool hasReserve = 0 < ammoType < GetEntPropArraySize(client, Prop_Send, "m_iAmmo");
    int reserve = hasReserve ? GetEntProp(client, Prop_Send, "m_iAmmo", _, ammoType) : 0;
    int clip = GetEntProp(weapon, Prop_Send, "m_iClip1");
    float nextPrimary = GetEntPropFloat(weapon, Prop_Send, "m_flNextPrimaryAttack");
    float nextSecondary = GetEntPropFloat(weapon, Prop_Send, "m_flNextSecondaryAttack");
    int weaponRef = EntIndexToEntRef(weapon);

    if (!RemovePlayerItem(client, weapon) || EntRefToEntIndex(weaponRef) != weapon
        || !IsClientInGame(client) || GetClientTeam(client) != 2)
        return;

    // Clear active weapon before re-equipping the active slot so l4d2_pickup does not
    // treat the re-equip as a cross-slot pickup and suppress Weapon_Switch/SetViewModel.
    if (isActive)
        SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", -1);

    EquipPlayerWeapon(client, weapon);
    if (EntRefToEntIndex(weaponRef) != weapon || !IsClientInGame(client) || GetClientTeam(client) != 2)
        return;

    if (isActive && GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon") == -1)
        SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", weapon);

    SetEntProp(weapon, Prop_Send, "m_iClip1", clip);
    if (hasReserve)
        SetEntProp(client, Prop_Send, "m_iAmmo", reserve, _, ammoType);
    if (GetEntPropFloat(weapon, Prop_Send, "m_flNextPrimaryAttack") < nextPrimary)
        SetEntPropFloat(weapon, Prop_Send, "m_flNextPrimaryAttack", nextPrimary);
    if (GetEntPropFloat(weapon, Prop_Send, "m_flNextSecondaryAttack") < nextSecondary)
        SetEntPropFloat(weapon, Prop_Send, "m_flNextSecondaryAttack", nextSecondary);
}

// ====================================================================================================
// Survivor Chat Select - GameData initialization
// Load signatures and addresses, and create SDKCall / DynamicDetour
// ====================================================================================================
void InitGameDataSCS()
{
    char buffer[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, buffer, sizeof buffer, "gamedata/%s.txt", GAMEDATA_IDENTITY);
    if (!FileExists(buffer))
        SetFailState("\n==========\nMissing required file: \"%s\".\n==========", buffer);

    GameData hGameData = new GameData(GAMEDATA_IDENTITY);
    if (!hGameData)
        SetFailState("Failed to load \"%s.txt\" gamedata.", GAMEDATA_IDENTITY);

    StartPrepSDKCall(SDKCall_Static);
    if (!PrepSDKCall_SetFromConf(hGameData, SDKConf_Signature, "CTerrorGameRules::GetMissionInfo"))
        SetFailState("Failed to find signature: \"CTerrorGameRules::GetMissionInfo\"");
    PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
    if (!(g_hSDK_CTerrorGameRules_GetMissionInfo = EndPrepSDKCall()))
        SetFailState("Failed to create SDKCall: \"CTerrorGameRules::GetMissionInfo\"");

    StartPrepSDKCall(SDKCall_Raw);
    if (!PrepSDKCall_SetFromConf(hGameData, SDKConf_Signature, "KeyValues::GetInt"))
        SetFailState("Failed to find signature: \"KeyValues::GetInt\"");
    PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
    PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
    PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
    if (!(g_hSDK_KeyValues_GetInt = EndPrepSDKCall()))
        SetFailState("Failed to create SDKCall: \"KeyValues::GetInt\"");

    delete hGameData;
}

// ====================================================================================================
// Character swap module (when selecting a duplicated character: bot swaps directly / player sends a swap request / idle player sends a swap request)
// Trigger condition: All_round_identity_repeat = 1 and the player selected an already occupied character through sm_csm
// Idle player handling: when the occupant is a Bot with an idle player attached, treat it as a player and send a swap request to the idle player
// ====================================================================================================

// ----------------------------------------------------------------------------------------------------
// Get the client index of the character the player "actually plays"
// For a player idling in the safe area (team 1) and controlling a Bot, return the Bot's index; otherwise return the player themself
// ----------------------------------------------------------------------------------------------------
int Swap_GetEffectiveClient(int client)
{
    if (!client || !IsClientInGame(client))
        return 0;
    if (GetClientTeam(client) == 1)
    {
        int iBot = iGetBotOfIdlePlayer(client);
        if (iBot != 0)
            return iBot;
    }
    return client;
}

// ----------------------------------------------------------------------------------------------------
// Find another survivor on the field playing the specified character index (return their original client, not effective)
// excludeClient: player index to exclude; returns 0 if not found
// ----------------------------------------------------------------------------------------------------
int Swap_FindOccupant(int index, int excludeClient)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == excludeClient || !IsClientInGame(i)) continue;
        if (GetClientTeam(i) != 2) continue;
        if (GetModelIndex(i) != index) continue;
        return i;
    }
    return 0;
}

// ----------------------------------------------------------------------------------------------------
// Swap request cooldown key generation
// ----------------------------------------------------------------------------------------------------
void Swap_CooldownKey(int requesterUserId, int targetUserId, char[] buffer, int maxlength)
{
    FormatEx(buffer, maxlength, "%d:%d", requesterUserId, targetUserId);
}

// ----------------------------------------------------------------------------------------------------
// Check whether a requester is still in the cooldown period for sending a request to the target
// Returns true = still cooling down (further sends forbidden), and outputs the remaining seconds
// ----------------------------------------------------------------------------------------------------
bool Swap_IsInCooldown(int requesterUserId, int targetUserId, int &remainSeconds)
{
    char key[32];
    Swap_CooldownKey(requesterUserId, targetUserId, key, sizeof key);

    int expire;
    if (!g_smSwapCooldown.GetValue(key, expire))
    {
        remainSeconds = 0;
        return false;
    }

    int now = GetTime();
    if (expire <= now)
    {
        g_smSwapCooldown.Remove(key);
        remainSeconds = 0;
        return false;
    }

    remainSeconds = expire - now;
    return true;
}

// ----------------------------------------------------------------------------------------------------
// Set the swap request cooldown (default 1 minute)
// ----------------------------------------------------------------------------------------------------
void Swap_SetCooldown(int requesterUserId, int targetUserId, int seconds = 60)
{
    char key[32];
    Swap_CooldownKey(requesterUserId, targetUserId, key, sizeof key);
    g_smSwapCooldown.SetValue(key, GetTime() + seconds);
}

// ----------------------------------------------------------------------------------------------------
// Perform a character identity swap between two players
// Both sides are resolved to their effective client (idle player -> their Bot) before swapping
// ----------------------------------------------------------------------------------------------------
bool Swap_Perform(int clientA, int clientB)
{
    int effA = Swap_GetEffectiveClient(clientA);
    int effB = Swap_GetEffectiveClient(clientB);
    if (!effA || !effB || effA == effB || GetClientTeam(effA) != 2 || GetClientTeam(effB) != 2
        || !IsPlayerAlive(effA) || !IsPlayerAlive(effB) || (IsFakeClient(clientB) && IsClientIdle(clientB)))
    {
        TChat(clientA, "PrefixHint", "SwapExpired");
        return false;
    }

    int idxA = GetModelIndex(effA);
    int idxB = GetModelIndex(effB);
    if (idxA == -1 || idxB == -1)
    {
        TChat(clientA, "PrefixHint", "SwapExpired");
        return false;
    }

    // Both identities and permissions can change while the response menu is open.
    if ((IsCrossGenCharacter(idxB) && !CanUseCrossGen(clientA))
        || (!IsFakeClient(clientB) && IsCrossGenCharacter(idxA) && !CanUseCrossGen(clientB)))
    {
        TChat(clientA, "PrefixHint", g_cBlockCrossGen.IntValue == 2 ? "CrossGenerationAdminOnly" : "CrossGenerationDisabled");
        if (!IsFakeClient(clientB))
            TChat(clientB, "PrefixHint", g_cBlockCrossGen.IntValue == 2 ? "CrossGenerationAdminOnly" : "CrossGenerationDisabled");
        return false;
    }

    // First set A to B's character, then set B to A's character
    SetCharacterInfo(effA, idxB, idxB);
    SetCharacterInfo(effB, idxA, idxA);
    return true;
}

// ----------------------------------------------------------------------------------------------------
// Swap flow entry: the player selected an already occupied character in the sm_csm menu
// Pop a different submenu depending on whether the occupant is a Bot or a player
// ----------------------------------------------------------------------------------------------------
void StartSwapFlow(int client, int targetIndex)
{
    if (!client || !IsClientInGame(client))
        return;

    int occupant = Swap_FindOccupant(targetIndex, client);
    if (!occupant)
    {
        // The occupant has disappeared (may have just left/changed character), try to set directly
        if (CanUse(client, _, targetIndex))
            SetCharacter(client, client, false, false, targetIndex, targetIndex);
        return;
    }

    if (!IsPlayerAlive(occupant))
    {
        TChat(client, "PrefixHint", "SwapExpired");
        return;
    }

    if (IsFakeClient(occupant))
    {
        // Check whether the Bot has an attached idle player
        int idlePlayer = IsClientIdle(occupant);
        if (idlePlayer != 0 && IsClientInGame(idlePlayer) && !IsFakeClient(idlePlayer))
        {
            // The Bot has an idle player attached: treat it as a player and send a swap request to the idle player
            // Mutual exclusion check: deny if the target or the requester is already swapping
            if (g_mPendingSwap[client] != null || g_mPendingSwap[idlePlayer] != null)
            {
                TChat(client, "PrefixHint", "SwapBusy");
                cmdCsm(client, 0);
                return;
            }
            int remain;
            if (Swap_IsInCooldown(GetClientUserId(client), GetClientUserId(idlePlayer), remain))
            {
                TChat(client, "PrefixHint", "SwapCooldown", remain);
                cmdCsm(client, 0);
                return;
            }
            Swap_ShowPlayerRequestMenu(client, idlePlayer);
        }
        else
        {
            // Pure Bot (no idle player attached): pop the direct swap confirmation menu
            Swap_ShowBotConfirmMenu(client, occupant);
        }
    }
    else
    {
        // Occupier is a player: check the cooldown, then pop up the request confirmation menu
        // Mutual-exclusion check: reject if the target or the initiator is already swapping
        if (g_mPendingSwap[client] != null || g_mPendingSwap[occupant] != null)
        {
            TChat(client, "PrefixHint", "SwapBusy");
            cmdCsm(client, 0);
            return;
        }
        int remain;
        if (Swap_IsInCooldown(GetClientUserId(client), GetClientUserId(occupant), remain))
        {
            TChat(client, "PrefixHint", "SwapCooldown", remain);
            cmdCsm(client, 0);
            return;
        }
        Swap_ShowPlayerRequestMenu(client, occupant);
    }
}

// ----------------------------------------------------------------------------------------------------
// Bot swap confirmation menu
// ----------------------------------------------------------------------------------------------------
void Swap_ShowBotConfirmMenu(int client, int bot)
{
    Menu menu = new Menu(Swap_BotConfirmHandler);
    TMenuTitle(menu, client, "SwapBotConfirm");
    TMenuAddItem(menu, client, "1", "Swap");
    TMenuAddItem(menu, client, "2", "Cancel");
    menu.ExitBackButton     = true;

    // Store the bot's userid per client and fetch it back in the callback
    g_iSwapMenuTargetUserId[client] = GetClientUserId(bot);
    menu.Display(client, MENU_TIME_FOREVER);
}

// ----------------------------------------------------------------------------------------------------
// Bot swap confirmation menu callback
// ----------------------------------------------------------------------------------------------------
int Swap_BotConfirmHandler(Menu menu, MenuAction action, int client, int param2)
{
    switch (action)
    {
        case MenuAction_Select:
        {
            // Check that both parties are still survivors
            int  bot         = GetClientOfUserId(g_iSwapMenuTargetUserId[client]);
            bool clientValid = (GetClientTeam(client) == 2 || iGetBotOfIdlePlayer(client) != 0);
            bool botValid    = (bot && IsClientInGame(bot) && IsFakeClient(bot) && GetClientTeam(bot) == 2);
            if (!clientValid || !botValid)
            {
                TChat(client, "PrefixHint", "SwapAbort");
                return 0;
            }

            if (param2 == 0)    // Swap
            {
                int effClient = Swap_GetEffectiveClient(client);
                if (g_cSafeAreaOnly.BoolValue && (L4D_HasAnySurvivorLeftSafeArea() || !effClient || !IsClientInSafeArea(effClient)))
                {
                    TChat(client, "PrefixHint", "SafeZoneLock");
                    return 0;
                }
                if (!CanUse(client, false))
                    return 0;
                if (!Swap_Perform(client, bot))
                    return 0;
                g_bManualCharThisMap[client] = true;
                TChat(client, "PrefixSwapSuccess", "SwapBotSuccess");
            }
            else if (param2 == 1)    // Cancel: return to the parent menu
            {
                cmdCsm(client, 0);
            }
        }
        case MenuAction_End:
            delete menu;
    }
    return 0;
}

// ----------------------------------------------------------------------------------------------------
// Player swap request confirmation menu (sent to the initiator)
// ----------------------------------------------------------------------------------------------------
void Swap_ShowPlayerRequestMenu(int client, int target)
{
    Menu menu = new Menu(Swap_PlayerRequestHandler);
    TMenuTitle(menu, client, "SwapPlayerTitle", target);
    TMenuAddItem(menu, client, "1", "Swap");
    TMenuAddItem(menu, client, "2", "Cancel");
    menu.ExitBackButton     = true;

    // Store the target player's userid per client and fetch it back in the callback
    g_iSwapMenuTargetUserId[client] = GetClientUserId(target);
    menu.Display(client, MENU_TIME_FOREVER);
}

// ----------------------------------------------------------------------------------------------------
// Player swap request confirmation menu callback (the initiator's choice)
// ----------------------------------------------------------------------------------------------------
int Swap_PlayerRequestHandler(Menu menu, MenuAction action, int client, int param2)
{
    switch (action)
    {
        case MenuAction_Select:
        {
            // Check that both parties are still survivors
            int  targetUserId = g_iSwapMenuTargetUserId[client];
            int  target       = GetClientOfUserId(targetUserId);
            bool clientValid  = (GetClientTeam(client) == 2 || iGetBotOfIdlePlayer(client) != 0);
            bool targetValid  = (target && IsClientInGame(target) && !IsFakeClient(target) && (GetClientTeam(target) == 2 || iGetBotOfIdlePlayer(target) != 0));
            if (!clientValid || !targetValid)
            {
                TChat(client, "PrefixHint", "SwapAbort");
                return 0;
            }

            if (param2 == 0)    // Swap: send the request menu to the target player
            {
                int effClient = Swap_GetEffectiveClient(client);
                if (g_cSafeAreaOnly.BoolValue && (L4D_HasAnySurvivorLeftSafeArea() || !effClient || !IsClientInSafeArea(effClient)))
                {
                    TChat(client, "PrefixHint", "SafeZoneLock");
                    return 0;
                }
                if (!CanUse(client, false))
                    return 0;
                int effTarget = Swap_GetEffectiveClient(target);
                if (!effTarget || !IsPlayerAlive(effTarget))
                {
                    TChat(client, "PrefixHint", "SwapExpired");
                    return 0;
                }
                int targetChar = GetModelIndex(effTarget);
                if ((IsCrossGenCharacter(targetChar) && !CanUseCrossGen(client))
                    || (IsCrossGenCharacter(GetModelIndex(effClient)) && !CanUseCrossGen(target)))
                {
                    TChat(client, "PrefixHint", g_cBlockCrossGen.IntValue == 2 ? "CrossGenerationAdminOnly" : "CrossGenerationDisabled");
                    return 0;
                }
                // Other requests may have been accepted since the confirmation menu opened.
                if (g_mPendingSwap[client] != null || g_mPendingSwap[target] != null)
                {
                    TChat(client, "PrefixHint", "SwapBusy");
                    return 0;
                }

                if (Swap_ShowTargetResponseMenu(target, client))
                    TChat(client, "PrefixHint", "SwapSent", target);
                else
                    TChat(client, "PrefixHint", "SwapExpired");
            }
            else if (param2 == 1)    // Cancel: return to the parent menu
            {
                cmdCsm(client, 0);
            }
        }
        case MenuAction_End:
            delete menu;
    }
    return 0;
}

// ----------------------------------------------------------------------------------------------------
// The "Agree/Reject" menu that the target player receives
// ----------------------------------------------------------------------------------------------------
bool Swap_ShowTargetResponseMenu(int target, int requester)
{
    Menu menu = new Menu(Swap_TargetResponseHandler);
    TMenuTitle(menu, target, "SwapRequestTitle", requester);
    char userid[12];
    IntToString(GetClientUserId(requester), userid, sizeof userid);
    TMenuAddItem(menu, target, userid, "Agree");
    IntToString(GetClientUserId(target), userid, sizeof userid);
    TMenuAddItem(menu, target, userid, "Reject");
    menu.ExitBackButton = false;
    if (!menu.Display(target, 15))
        return false;

    g_mPendingSwap[requester] = menu;
    g_mPendingSwap[target] = menu;
    return true;
}

// ----------------------------------------------------------------------------------------------------
// Target player's "Agree/Reject" menu callback
// ----------------------------------------------------------------------------------------------------
int Swap_TargetResponseHandler(Menu menu, MenuAction action, int client, int param2)
{
    switch (action)
    {
        case MenuAction_Select:
        {
            int requester = Swap_GetParticipant(menu, 0);
            int target = Swap_GetParticipant(menu, 1);
            if (client != target || !requester || g_mPendingSwap[target] != menu || g_mPendingSwap[requester] != menu)
            {
                TChat(client, "PrefixHint", "SwapExpired");
                return 0;
            }
            g_mPendingSwap[requester] = null;
            g_mPendingSwap[target] = null;

            // Check that both parties are still survivors
            bool reqValid = (requester && IsClientInGame(requester) && (GetClientTeam(requester) == 2 || iGetBotOfIdlePlayer(requester) != 0));
            bool tgtValid = (GetClientTeam(target) == 2 || iGetBotOfIdlePlayer(target) != 0);
            if (!reqValid || !tgtValid)
            {
                TChat(client, "PrefixHint", "SwapAbort");
                return 0;
            }

            if (param2 == 0)    // Agree
            {
                if (g_cSafeAreaOnly.BoolValue && L4D_HasAnySurvivorLeftSafeArea())
                {
                    TChat(target, "PrefixHint", "SafeZoneLock");
                    if (requester && IsClientInGame(requester))
                        TChat(requester, "PrefixHint", "SafeZoneLock");
                    return 0;
                }
                if (!CanUse(requester, false) || !CanUse(target, false))
                    return 0;

                if (!Swap_Perform(requester, target))
                    return 0;
                g_bManualCharThisMap[requester] = true;
                g_bManualCharThisMap[target]    = true;
                TChat(target, "PrefixSwapSuccess", "SwapAgreed");
                TChat(requester, "PrefixSwapSuccess", "SwapAgreedBy", target);
            }
            else if (param2 == 1)    // Reject
            {
                TChat(target, "PrefixSwapReject", "SwapRejected");
                if (requester && IsClientInGame(requester))
                {
                    TChat(requester, "PrefixSwapReject", "SwapRejectedBy", target);
                    // After a rejection, the initiator cannot send another request to this target for 1 minute
                    Swap_SetCooldown(GetClientUserId(requester), GetClientUserId(target), 60);
                }
            }
        }
        case MenuAction_Cancel:
        {
            int requester = Swap_GetParticipant(menu, 0);
            if (!requester || !IsClientInGame(requester) || g_mPendingSwap[requester] != menu)
                return 0;
            if (param2 == MenuCancel_Timeout)
            {
                if (client > 0 && IsClientInGame(client))
                {
                    TChat(client, "PrefixHint", "SwapTimeout");
                    TChat(requester, "PrefixHint", "SwapNoReply", client);
                }
            }
            else
                TChat(requester, "PrefixHint", "SwapExpired");
        }
        case MenuAction_End:
        {
            // End runs on selection, timeout, interruption and explicit cancellation.
            for (int i = 1; i <= MaxClients; i++)
                if (g_mPendingSwap[i] == menu)
                    g_mPendingSwap[i] = null;
            delete menu;
        }
    }
    return 0;
}

void BuildPrefix(const char[] prefix, char[] out, int maxlen)
{
    if (StrEqual(prefix, "PrefixHint"))
        Format(out, maxlen, "\x04%t\x05", "PrefixHint");
    else if (StrEqual(prefix, "PrefixWarning"))
        Format(out, maxlen, "\x04%t\x05", "PrefixWarning");
    else if (StrEqual(prefix, "PrefixSwapSuccess"))
        Format(out, maxlen, "\x04%t\x05", "PrefixSwapSuccess");
    else if (StrEqual(prefix, "PrefixSwapReject"))
        Format(out, maxlen, "\x04%t\x05", "PrefixSwapReject");
    else
        Format(out, maxlen, "%s", prefix);
}

// ============================================================================
// Translation output helpers
// ============================================================================
void TChat(int client, const char[] prefix, const char[] phrase, any a1 = 0, any a2 = 0)
{
    char body[254];
    char line[300];
    char pfx[64];
    SetGlobalTransTarget(client);
    BuildPrefix(prefix, pfx, sizeof(pfx));
    Format(body, sizeof(body), "%t", phrase, a1, a2);
    Format(line, sizeof(line), "%s%s", pfx, body);
    CPrintToChat(client, "%s", line);
}

void TChatSS(int client, const char[] prefix, const char[] phrase, const char[] s1, const char[] s2)
{
    char body[300];
    char line[340];
    char pfx[64];
    SetGlobalTransTarget(client);
    BuildPrefix(prefix, pfx, sizeof(pfx));
    Format(body, sizeof(body), "%t", phrase, s1, s2);
    Format(line, sizeof(line), "%s%s", pfx, body);
    CPrintToChat(client, "%s", line);
}

void TChatAllSS(const char[] prefix, const char[] phrase, const char[] s1, const char[] s2)
{
    char body[300];
    char line[340];
    char pfx[64];
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i))
            continue;

        SetGlobalTransTarget(i);
        BuildPrefix(prefix, pfx, sizeof(pfx));
        Format(body, sizeof(body), "%t", phrase, s1, s2);
        Format(line, sizeof(line), "%s%s", pfx, body);
        CPrintToChat(i, "%s", line);
    }
}

void TMenuTitle(Menu menu, int client, const char[] phrase, any a1 = 0)
{
    char buffer[256];
    SetGlobalTransTarget(client);
    Format(buffer, sizeof(buffer), "%t", phrase, a1);
    menu.SetTitle("%s", buffer);
}

void TMenuAddItem(Menu menu, int client, const char[] info, const char[] phrase, any a1 = 0)
{
    char buffer[128];
    SetGlobalTransTarget(client);
    Format(buffer, sizeof(buffer), "%t", phrase, a1);
    menu.AddItem(info, buffer);
}

void TChatS(int client, const char[] prefix, const char[] phrase, const char[] s1)
{
    char body[300];
    char line[340];
    char pfx[64];
    SetGlobalTransTarget(client);
    BuildPrefix(prefix, pfx, sizeof(pfx));
    Format(body, sizeof(body), "%t", phrase, s1);
    Format(line, sizeof(line), "%s%s", pfx, body);
    CPrintToChat(client, "%s", line);
}

void TChatSN(int client, const char[] prefix, const char[] phrase, const char[] s1, int target)
{
    char body[300];
    char line[340];
    char pfx[64];
    SetGlobalTransTarget(client);
    BuildPrefix(prefix, pfx, sizeof(pfx));
    Format(body, sizeof(body), "%t", phrase, s1, target);
    Format(line, sizeof(line), "%s%s", pfx, body);
    CPrintToChat(client, "%s", line);
}

void TChatNSS(int client, const char[] prefix, const char[] phrase, int actor, const char[] s2, const char[] s3)
{
    char body[300];
    char line[340];
    char pfx[64];
    SetGlobalTransTarget(client);
    BuildPrefix(prefix, pfx, sizeof(pfx));
    Format(body, sizeof(body), "%t", phrase, actor, s2, s3);
    Format(line, sizeof(line), "%s%s", pfx, body);
    CPrintToChat(client, "%s", line);
}

// ====================================================================================================
// Admin Multi-Priority Survivor Character Preferences (Plan 4A: Seamless Mid-Game Displacement)
// ====================================================================================================

void ResetAllPrefMapState()
{
    for (int i = 0; i <= MaxClients; i++)
    {
        g_bPrefAppliedThisMap[i] = false;
        g_bManualCharThisMap[i]  = false;
        g_bPrefMenuDirty[i]        = false;
        g_bPrefOpenedFromCsm[i]    = false;
        g_bPendingActiveReEquip[i] = false;
        g_iPrefRetryCount[i]       = 0;
        g_iPrefEditChar[i]       = -1;
    }
}

void ScheduleClientPrefApply(int client, float delay)
{
    if (!g_cPrefEnable.BoolValue || client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
        return;
    if (!AnnePref_CanUsePref(client))
        return;

    CreateTimer(delay, Timer_ApplyClientPref, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_ApplyAllPrefs(Handle timer)
{
    if (timer != g_hPrefBatch)
        return Plugin_Stop;
    g_hPrefBatch = null;

    if (!g_cPrefEnable.BoolValue || !AnnePref_RpgReady())
        return Plugin_Stop;

    int admins[MAXPLAYERS + 1];
    int count = AnnePref_CollectAdminsByImmunity(admins);
    for (int i = 0; i < count; i++)
    {
        int client = admins[i];
        if (!g_bManualCharThisMap[client])
            TryApplyAdminPref(client, false);
    }
    return Plugin_Stop;
}

public Action Timer_ApplyClientPref(Handle timer, any userid)
{
    // Let the sorted round-start pass handle everyone who is already ready.
    if (g_hPrefBatch != null)
        return Plugin_Stop;
    int client = GetClientOfUserId(userid);
    if (client <= 0 || !IsClientInGame(client) || IsFakeClient(client))
        return Plugin_Stop;
    if (!g_cPrefEnable.BoolValue || g_bManualCharThisMap[client] || g_bPrefAppliedThisMap[client])
        return Plugin_Stop;

    TryApplyAdminPref(client, false);
    return Plugin_Stop;
}

bool CanRefreshWeaponsSafely(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client)
        || GetClientTeam(client) != 2 || !IsPlayerAlive(client))
        return false;

    if (L4D_IsPlayerIncapacitated(client) || L4D_IsPlayerHangingFromLedge(client)
        || IsPinned(client) || IsGettingUp(client) || L4D_IsPlayerStaggering(client))
        return false;

    if (L4D2_GetPlayerUseAction(client) != L4D2UseAction_None
        || L4D2_GetPlayerUseActionOwner(client) > 0
        || L4D_GetPlayerReviveTarget(client) > 0)
        return false;

    if ((GetClientButtons(client) & (IN_ATTACK | IN_ATTACK2)) != 0)
        return false;

    int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
    if (active > MaxClients)
    {
        if (active == GetPlayerWeaponSlot(client, L4D_WEAPON_SLOT_GRENADE)
            || active == GetPlayerWeaponSlot(client, L4D_WEAPON_SLOT_CARRIED))
            return false;
        if (HasEntProp(active, Prop_Data, "m_bInReload") && GetEntProp(active, Prop_Data, "m_bInReload"))
            return false;
    }

    return true;
}

bool IsAdminEntityReadyForPref(int effClient)
{
    if (effClient < 1 || effClient > MaxClients || !IsClientInGame(effClient)
        || GetClientTeam(effClient) != 2 || !IsPlayerAlive(effClient))
        return false;

    return !L4D_IsPlayerStaggering(effClient)
        && !IsGettingUp(effClient)
        && !IsPinned(effClient)
        && !L4D_IsPlayerIncapacitated(effClient)
        && !L4D_IsPlayerHangingFromLedge(effClient);
}

int FindPrefOccupant(int desired, int excludeEffClient)
{
    int exact = Swap_FindOccupant(desired, excludeEffClient);
    if (exact != 0)
        return exact;

    if (L4D2_SurvivorSet_GetEffective() == 1 && g_bIdentityRepeat)
    {
        int targetGroup = GetCharacterGroup(desired);
        if (targetGroup != -1)
        {
            for (int i = 1; i <= MaxClients; i++)
            {
                if (i == excludeEffClient || !IsClientInGame(i) || GetClientTeam(i) != 2)
                    continue;
                int idx = GetModelIndex(i);
                if (idx != -1 && GetCharacterGroup(idx) == targetGroup)
                    return i;
            }
        }
    }

    return 0;
}

int FindUnoccupiedNativeChar(int excludeChar)
{
    for (int c = 0; c < ANNE_PREF_CHAR_COUNT; c++)
    {
        if (c == excludeChar || IsCrossGenCharacter(c))
            continue;
        if (FindPrefOccupant(c, 0) == 0)
            return c;
    }
    return -1;
}

int FindPureBotWithNativeChar(int excludeChar, int excludeClient)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == excludeClient || !IsClientInGame(i) || !IsFakeClient(i) || GetClientTeam(i) != 2)
            continue;
        if (!IsPlayerAlive(i) || IsClientIdle(i) != 0)
            continue;
        int idx = GetModelIndex(i);
        if (idx >= 0 && idx != excludeChar && !IsCrossGenCharacter(idx))
            return i;
    }
    return 0;
}

/**
 * Return codes:
 *   0 = not ready / retryable or unavailable
 *   1 = already holding best obtainable preference
 *   2 = switched successfully
 *   3 = no preference in list could be obtained
 */
int ApplyPrefRecursive(int client, int depth, int lockedCharMask, bool visited[MAXPLAYERS + 1], bool manualTrigger, int &outChar, int &outDisplaced)
{
    outChar      = -1;
    outDisplaced = 0;

    if (depth >= ANNE_PREF_CHAR_COUNT || client < 1 || client > MaxClients || visited[client])
        return 3;
    if (!g_cPrefEnable.BoolValue || !AnnePref_CanUsePref(client))
        return 0;

    int effClient = Swap_GetEffectiveClient(client);
    if (effClient <= 0 || GetClientTeam(effClient) != 2)
        return 0;

    if (depth == 0 && !IsAdminEntityReadyForPref(effClient))
        return 0;

    int prefs[ANNE_PREF_CHAR_COUNT];
    int prefCount, forceSwap;
    if (!AnnePref_ReadClient(client, prefs, prefCount, forceSwap))
        return 0;

    if (prefCount == 0)
        return 3;

    visited[client] = true;
    int  curIdx       = GetModelIndex(effClient);
    bool leftSafeArea = L4D_HasAnySurvivorLeftSafeArea();
    bool refreshAdmin = IsPlayerAlive(effClient) && CanRefreshWeaponsSafely(effClient);
    bool refreshBot   = !leftSafeArea;

    for (int p = 0; p < prefCount; p++)
    {
        int desired = prefs[p];
        if (desired < 0 || desired >= ANNE_PREF_CHAR_COUNT)
            continue;
        if ((lockedCharMask & (1 << desired)) != 0)
            continue;
        if (IsCrossGenCharacter(desired) && !CanUseCrossGen(client))
            continue;

        if (curIdx == desired)
        {
            outChar = desired;
            g_bPrefAppliedThisMap[client] = true;
            return 1;
        }

        if (!g_bIdentityRepeat)
        {
            SetCharacterInfo(effClient, desired, desired, refreshAdmin);
            outChar = desired;
            g_bPrefAppliedThisMap[client] = true;
            if (depth == 0)
                TChatS(client, "PrefixSwapSuccess", "PrefAppliedSelf", g_sSurNames[desired]);
            return 2;
        }

        int occupant = FindPrefOccupant(desired, effClient);
        if (occupant == 0)
        {
            SetCharacterInfo(effClient, desired, desired, refreshAdmin);
            outChar = desired;
            g_bPrefAppliedThisMap[client] = true;
            if (depth == 0)
                TChatS(client, "PrefixSwapSuccess", "PrefAppliedSelf", g_sSurNames[desired]);
            return 2;
        }

        // Dead survivors keep their identity for revival. Never exchange half an identity.
        if (!IsPlayerAlive(occupant) || curIdx < 0)
            continue;

        int occHuman = IsFakeClient(occupant) ? IsClientIdle(occupant) : occupant;
        if (occHuman == client)
        {
            outChar = desired;
            g_bPrefAppliedThisMap[client] = true;
            return 1;
        }

        // Pure Bot (no attached idle human): swap directly even when forceSwap == 0.
        if (occHuman <= 0)
        {
            SetCharacterInfo(effClient, desired, desired, refreshAdmin);
            SetCharacterInfo(occupant, curIdx, curIdx, refreshBot);
            outChar = desired;
            g_bPrefAppliedThisMap[client] = true;
            if (depth == 0)
                TChatS(client, "PrefixSwapSuccess", "PrefAppliedSelf", g_sSurNames[desired]);
            return 2;
        }

        // Occupied by another human (or their idle Bot).
        if (forceSwap == 0 || !IsClientInGame(occHuman) || IsFakeClient(occHuman)
            || !AnnePref_CanDisplaceHuman(client, occHuman))
            continue;

        // Plan 4A: outside safe area never re-equips the displaced player's weapons so reload/heal/fire/aim stay uninterrupted.
        bool refreshVictim = !leftSafeArea && CanRefreshWeaponsSafely(occupant);
        int  fallbackChar  = curIdx;

        // Prevent handing a forbidden cross-gen character to a non-admin.
        int botNative = 0;
        if (IsCrossGenCharacter(fallbackChar) && !CanUseCrossGen(occHuman))
        {
            fallbackChar = FindUnoccupiedNativeChar(desired);
            if (fallbackChar == -1)
            {
                botNative = FindPureBotWithNativeChar(desired, effClient);
                if (!botNative)
                    continue;
                fallbackChar = GetModelIndex(botNative);
            }
        }

        if (botNative)
            SetCharacterInfo(botNative, curIdx, curIdx, refreshBot);
        SetCharacterInfo(effClient, desired, desired, refreshAdmin);
        SetCharacterInfo(occupant, fallbackChar, fallbackChar, refreshVictim);

        // If the displaced player is a lower-immunity admin with preferences, cascade to their next available priority.
        if (AnnePref_CanUsePref(occHuman) && !visited[occHuman])
        {
            int dummyChar, dummyDisp;
            ApplyPrefRecursive(occHuman, depth + 1, lockedCharMask | (1 << desired), visited, false, dummyChar, dummyDisp);
        }

        int finalVictimChar = GetModelIndex(occupant);
        if (finalVictimChar < 0 || finalVictimChar >= ANNE_PREF_CHAR_COUNT)
            finalVictimChar = fallbackChar;

        outChar      = desired;
        outDisplaced = occHuman;
        g_bPrefAppliedThisMap[client] = true;

        if (depth == 0)
            TChatSN(client, "PrefixSwapSuccess", "PrefAppliedSwap", g_sSurNames[desired], occHuman);
        if (IsClientInGame(occHuman) && !IsFakeClient(occHuman))
            TChatNSS(occHuman, "PrefixHint", "PrefDisplacedByAdmin", client, g_sSurNames[desired], g_sSurNames[finalVictimChar]);

        return 2;
    }

    if (depth == 0 && manualTrigger)
        TChat(client, "PrefixHint", "PrefNoMatch");
    return 3;
}

void TryApplyAdminPref(int client, bool manualTrigger)
{
    if (!g_cPrefEnable.BoolValue || !AnnePref_CanUsePref(client))
        return;

    int effClient = Swap_GetEffectiveClient(client);
    if (effClient <= 0 || GetClientTeam(effClient) != 2 || !IsPlayerAlive(effClient))
    {
        if (manualTrigger)
            TChat(client, "PrefixHint", "PrefNeedSurvivor");
        return;
    }

    if (!IsAdminEntityReadyForPref(effClient))
    {
        if (!manualTrigger && g_iPrefRetryCount[client] < 6)
        {
            g_iPrefRetryCount[client]++;
            ScheduleClientPrefApply(client, 1.0);
        }
        else if (manualTrigger)
        {
            TChat(client, "PrefixHint", "PrefNeedSurvivor");
        }
        return;
    }

    bool visited[MAXPLAYERS + 1];
    int  appliedChar, displaced;
    int  res = ApplyPrefRecursive(client, 0, 0, visited, manualTrigger, appliedChar, displaced);
    if (res == 1 && manualTrigger && appliedChar >= 0 && appliedChar < ANNE_PREF_CHAR_COUNT)
        TChatS(client, "PrefixHint", "PrefAlreadyBest", g_sSurNames[appliedChar]);
}

Action cmdCpref(int client, int args)
{
    if (!client || !IsClientInGame(client))
        return Plugin_Handled;

    return HandlePrefSubcommand(client, args, 1);
}

Action HandlePrefSubcommand(int client, int args, int firstArg)
{
    if (!g_cPrefEnable.BoolValue)
    {
        TChat(client, "PrefixHint", "PrefDisabled");
        return Plugin_Handled;
    }
    if (!AnnePref_CanUsePref(client))
    {
        TChat(client, "PrefixHint", "AdminOnlyMenu");
        return Plugin_Handled;
    }

    int prefs[ANNE_PREF_CHAR_COUNT];
    int count, forceSwap;
    if (!AnnePref_ReadClient(client, prefs, count, forceSwap))
    {
        TChat(client, "PrefixHint", "PrefDbUnavailable");
        return Plugin_Handled;
    }

    if (args < firstArg)
    {
        g_bPrefOpenedFromCsm[client] = false;
        ShowPrefMainMenu(client);
        return Plugin_Handled;
    }

    char arg1[64];
    GetCmdArg(firstArg, arg1, sizeof arg1);
    TrimString(arg1);

    if (StrEqual(arg1, "off", false) || StrEqual(arg1, "clear", false) || StrEqual(arg1, "none", false) || StrEqual(arg1, "reset", false))
    {
        int empty[ANNE_PREF_CHAR_COUNT];
        if (!AnnePref_SaveClient(client, empty, 0, forceSwap))
        {
            TChat(client, "PrefixHint", "PrefDbUnavailable");
            return Plugin_Handled;
        }
        TChat(client, "PrefixSwapSuccess", "PrefCleared");
        return Plugin_Handled;
    }

    if (StrEqual(arg1, "apply", false) || StrEqual(arg1, "now", false))
    {
        g_bManualCharThisMap[client]  = false;
        g_bPrefAppliedThisMap[client] = false;
        TryApplyAdminPref(client, true);
        return Plugin_Handled;
    }

    if (StrEqual(arg1, "force", false))
    {
        int nextForce = forceSwap ? 0 : 1;
        if (args >= firstArg + 1)
        {
            char arg2[16];
            GetCmdArg(firstArg + 1, arg2, sizeof arg2);
            if (StrEqual(arg2, "on", false) || StrEqual(arg2, "1", false) || StrEqual(arg2, "true", false))
                nextForce = 1;
            else if (StrEqual(arg2, "off", false) || StrEqual(arg2, "0", false) || StrEqual(arg2, "false", false))
                nextForce = 0;
        }
        if (!AnnePref_SaveClient(client, prefs, count, nextForce))
        {
            TChat(client, "PrefixHint", "PrefDbUnavailable");
            return Plugin_Handled;
        }
        char stateText[32];
        SetGlobalTransTarget(client);
        FormatEx(stateText, sizeof stateText, "%t", nextForce ? "PrefStateOn" : "PrefStateOff");
        TChatS(client, "PrefixSwapSuccess", "PrefForceUpdated", stateText);
        if (nextForce && count > 0)
        {
            g_bManualCharThisMap[client]  = false;
            g_bPrefAppliedThisMap[client] = false;
            TryApplyAdminPref(client, false);
        }
        return Plugin_Handled;
    }

    // Parse character list from remaining arguments (supports spaces and commas).
    int newPrefs[ANNE_PREF_CHAR_COUNT];
    int newCount = 0;
    char token[64], parts[8][32];
    for (int a = firstArg; a <= args; a++)
    {
        GetCmdArg(a, token, sizeof token);
        int pieceCount = ExplodeString(token, ",", parts, sizeof parts, sizeof parts[]);
        for (int k = 0; k < pieceCount; k++)
        {
            TrimString(parts[k]);
            if (parts[k][0] == '\0')
                continue;
            int idx = AnnePref_FindCharByToken(parts[k]);
            if (idx == -1)
            {
                TChat(client, "PrefixHint", "PrefUsage");
                return Plugin_Handled;
            }
            AnnePref_ListAppend(newPrefs, newCount, idx);
        }
    }

    if (newCount == 0)
    {
        TChat(client, "PrefixHint", "PrefUsage");
        return Plugin_Handled;
    }

    if (!AnnePref_SaveClient(client, newPrefs, newCount, forceSwap))
    {
        TChat(client, "PrefixHint", "PrefDbUnavailable");
        return Plugin_Handled;
    }

    char summary[96], stateText[32];
    AnnePref_FormatSummary(newPrefs, newCount, summary, sizeof summary);
    SetGlobalTransTarget(client);
    FormatEx(stateText, sizeof stateText, "%t", forceSwap ? "PrefStateOn" : "PrefStateOff");
    TChatSS(client, "PrefixHint", "PrefSaved", summary, stateText);

    g_bManualCharThisMap[client]  = false;
    g_bPrefAppliedThisMap[client] = false;
    TryApplyAdminPref(client, true);
    return Plugin_Handled;
}

void FormatPrefEntryLabel(int client, char[] buffer, int maxlen)
{
    int prefs[ANNE_PREF_CHAR_COUNT];
    int count, forceSwap;
    SetGlobalTransTarget(client);
    if (!AnnePref_ReadClient(client, prefs, count, forceSwap) || count == 0)
    {
        FormatEx(buffer, maxlen, "%t", "PrefMenuEntryEmpty");
        return;
    }

    char summary[64], stateText[16];
    AnnePref_FormatSummary(prefs, count, summary, sizeof summary);
    if (strlen(summary) > 26)
    {
        summary[23] = '.';
        summary[24] = '.';
        summary[25] = '.';
        summary[26] = '\0';
    }
    FormatEx(stateText, sizeof stateText, "%t", forceSwap ? "PrefStateOn" : "PrefStateOff");
    FormatEx(buffer, maxlen, "%t", "PrefMenuEntry", summary, stateText);
}

void ShowPrefMainMenu(int client)
{
    if (!g_cPrefEnable.BoolValue)
    {
        TChat(client, "PrefixHint", "PrefDisabled");
        return;
    }
    if (!AnnePref_CanUsePref(client))
    {
        TChat(client, "PrefixHint", "AdminOnlyMenu");
        return;
    }

    int prefs[ANNE_PREF_CHAR_COUNT];
    int count, forceSwap;
    if (!AnnePref_ReadClient(client, prefs, count, forceSwap))
    {
        TChat(client, "PrefixHint", "PrefDbUnavailable");
        return;
    }

    char summary[96], stateText[32], title[256], label[128], info[8];
    SetGlobalTransTarget(client);
    if (count > 0)
        AnnePref_FormatSummary(prefs, count, summary, sizeof summary);
    else
        FormatEx(summary, sizeof summary, "%t", "PrefNone");
    FormatEx(stateText, sizeof stateText, "%t", forceSwap ? "PrefStateOn" : "PrefStateOff");
    FormatEx(title, sizeof title, "%t", "PrefMenuTitle", summary, stateText);

    Menu menu = new Menu(PrefMainMenuHandler);
    menu.SetTitle("%s", title);

    FormatEx(label, sizeof label, "%t", "PrefMenuToggleForce", stateText);
    menu.AddItem("force", label);

    FormatEx(label, sizeof label, "%t", "PrefMenuApplyNow");
    menu.AddItem("apply", label, count > 0 ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

    FormatEx(label, sizeof label, "%t", "PrefMenuClear");
    menu.AddItem("clear", label, count > 0 ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

    for (int i = 0; i < ANNE_PREF_CHAR_COUNT; i++)
    {
        FormatEx(info, sizeof info, "c%d", i);
        int rank = AnnePref_ListIndexOf(prefs, count, i);
        if (rank != -1)
            FormatEx(label, sizeof label, "%t", "PrefMenuCharRanked", rank + 1, g_sSurNames[i]);
        else
            FormatEx(label, sizeof label, "%t", "PrefMenuCharAdd", g_sSurNames[i]);
        menu.AddItem(info, label);
    }

    menu.ExitBackButton = g_bPrefOpenedFromCsm[client];
    menu.Display(client, MENU_TIME_FOREVER);
}

int PrefMainMenuHandler(Menu menu, MenuAction action, int client, int item)
{
    switch (action)
    {
        case MenuAction_Select:
        {
            if (!g_cPrefEnable.BoolValue || !AnnePref_CanUsePref(client))
                return 0;

            int prefs[ANNE_PREF_CHAR_COUNT];
            int count, forceSwap;
            if (!AnnePref_ReadClient(client, prefs, count, forceSwap))
            {
                TChat(client, "PrefixHint", "PrefDbUnavailable");
                return 0;
            }

            char info[8];
            if (!menu.GetItem(item, info, sizeof info))
                return 0;

            if (StrEqual(info, "force"))
            {
                forceSwap = forceSwap ? 0 : 1;
                if (!AnnePref_SaveClient(client, prefs, count, forceSwap))
                {
                    TChat(client, "PrefixHint", "PrefDbUnavailable");
                    return 0;
                }
                g_bPrefMenuDirty[client] = true;
                ShowPrefMainMenu(client);
            }
            else if (StrEqual(info, "apply"))
            {
                g_bPrefMenuDirty[client]      = false;
                g_bManualCharThisMap[client]  = false;
                g_bPrefAppliedThisMap[client] = false;
                TryApplyAdminPref(client, true);
            }
            else if (StrEqual(info, "clear"))
            {
                int empty[ANNE_PREF_CHAR_COUNT];
                if (!AnnePref_SaveClient(client, empty, 0, forceSwap))
                {
                    TChat(client, "PrefixHint", "PrefDbUnavailable");
                    return 0;
                }
                g_bPrefMenuDirty[client] = false;
                TChat(client, "PrefixSwapSuccess", "PrefCleared");
                ShowPrefMainMenu(client);
            }
            else if (info[0] == 'c')
            {
                int charIdx = StringToInt(info[1]);
                if (charIdx < 0 || charIdx >= ANNE_PREF_CHAR_COUNT)
                    return 0;

                int rank = AnnePref_ListIndexOf(prefs, count, charIdx);
                if (rank == -1)
                {
                    AnnePref_ListAppend(prefs, count, charIdx);
                    if (!AnnePref_SaveClient(client, prefs, count, forceSwap))
                    {
                        TChat(client, "PrefixHint", "PrefDbUnavailable");
                        return 0;
                    }
                    g_bPrefMenuDirty[client] = true;
                    ShowPrefMainMenu(client);
                }
                else
                {
                    ShowPrefItemActionMenu(client, charIdx, rank);
                }
            }
        }
        case MenuAction_Cancel:
        {
            if ((item == MenuCancel_Exit || item == MenuCancel_ExitBack)
                && client > 0 && client <= MaxClients && IsClientInGame(client))
            {
                if (g_bPrefMenuDirty[client])
                {
                    g_bPrefMenuDirty[client]      = false;
                    g_bManualCharThisMap[client]  = false;
                    g_bPrefAppliedThisMap[client] = false;
                    TryApplyAdminPref(client, false);
                }
                if (item == MenuCancel_ExitBack && g_bPrefOpenedFromCsm[client])
                {
                    g_bPrefOpenedFromCsm[client] = false;
                    cmdCsm(client, 0);
                }
                else
                {
                    g_bPrefOpenedFromCsm[client] = false;
                }
            }
        }
        case MenuAction_End:
            delete menu;
    }
    return 0;
}

void ShowPrefItemActionMenu(int client, int charIdx, int rank)
{
    g_iPrefEditChar[client] = charIdx;
    Menu menu = new Menu(PrefItemActionMenuHandler);
    SetGlobalTransTarget(client);
    char title[128], label[64];
    FormatEx(title, sizeof title, "%t", "PrefItemTitle", g_sSurNames[charIdx], rank + 1);
    menu.SetTitle("%s", title);

    if (rank > 0)
    {
        FormatEx(label, sizeof label, "%t", "PrefItemTop");
        menu.AddItem("top", label);
    }
    if (rank > 1)
    {
        FormatEx(label, sizeof label, "%t", "PrefItemUp");
        menu.AddItem("up", label);
    }
    FormatEx(label, sizeof label, "%t", "PrefItemRemove");
    menu.AddItem("remove", label);

    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
}

int PrefItemActionMenuHandler(Menu menu, MenuAction action, int client, int item)
{
    switch (action)
    {
        case MenuAction_Select:
        {
            if (!g_cPrefEnable.BoolValue || !AnnePref_CanUsePref(client))
                return 0;

            int charIdx = g_iPrefEditChar[client];
            int prefs[ANNE_PREF_CHAR_COUNT];
            int count, forceSwap;
            if (!AnnePref_ReadClient(client, prefs, count, forceSwap))
            {
                TChat(client, "PrefixHint", "PrefDbUnavailable");
                return 0;
            }

            int rank = AnnePref_ListIndexOf(prefs, count, charIdx);
            if (rank == -1)
            {
                ShowPrefMainMenu(client);
                return 0;
            }

            char info[12];
            if (!menu.GetItem(item, info, sizeof info))
                return 0;

            if (StrEqual(info, "top"))
                AnnePref_ListMoveToFront(prefs, count, rank);
            else if (StrEqual(info, "up"))
                AnnePref_ListMoveUp(prefs, count, rank);
            else if (StrEqual(info, "remove"))
                AnnePref_ListRemoveAt(prefs, count, rank);

            if (!AnnePref_SaveClient(client, prefs, count, forceSwap))
            {
                TChat(client, "PrefixHint", "PrefDbUnavailable");
                return 0;
            }

            g_bPrefMenuDirty[client] = true;
            ShowPrefMainMenu(client);
        }
        case MenuAction_Cancel:
        {
            if (item == MenuCancel_ExitBack && client > 0 && client <= MaxClients && IsClientInGame(client))
                ShowPrefMainMenu(client);
        }
        case MenuAction_End:
            delete menu;
    }
    return 0;
}
