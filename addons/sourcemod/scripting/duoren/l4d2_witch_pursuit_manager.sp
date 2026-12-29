/**
 * l4d2_witch_pursuit_manager
 *
 * Keeps the Witch pursuing her target when a survivor handover happens.
 *
 * ---------------------------------------------------------------------------
 * Background
 *   The WitchAttack object records its victim in a CBaseHandle:
 *     +0x34  victim handle (low 12 bits = entity index)
 *     +0x38  victim character (only WitchAttack has this field)
 *   The stock GetVictim() calls GetPlayerByCharacter() while the character is valid,
 *   i.e. "pick the survivor with the lowest index among that character", so it pursues the wrong one when several players share a character.
 *
 *   When a player idles / switches to spectator / disconnects / has a Bot taken over, the victim entity is replaced,
 *   the old handle goes stale and the Witch loses her target (it looks like re-acquiring or fleeing).
 *
 * ---------------------------------------------------------------------------
 * Approach
 *   ① Machine-code patch: make the WitchAttack::GetVictim conditional jump always take the entity handle
 *      · Linux uses jz → jmp
 *      · Windows compilers invert it to jnz, which must become EB 00 (jump to the next instruction)
 *      → Fixes "pursuing the wrong player of the same character".
 *
 *   ② On handover, repoint the victim at "the replacement the engine just created"
 *      · ReplaceWithBot  Pre/Post: the path where the engine explicitly creates the replacement Bot
 *      · TakeOverBot     Pre/Post: a player takes over a Bot
 *      · CTerrorPlayer::ChangeTeam Pre/Post: Windows inlines ReplaceWithBot here,
 *        so a direct switch to spectator / leaving the survivor team can only obtain the replacement Bot through this entry
 *      The handle used for the rewrite comes from CBaseEntity::GetRefEHandle (with the correct serial number)
 *      and is stored in a map-wide reusable alias table for WitchKillIncapVictim instances created later.
 *
 *   Targets are never inferred from the character index; every entity comes from the handover signals emitted by the engine itself.
 *   Whether a target is still valid is up to the plugin: an old player handle must first go through the handover alias;
 *   a handle that already points at a valid survivor Bot must not be overwritten by a stale alias.
 *   Handover entry points verify the engine return values first (ReplaceWithBot returns the inheriting Bot,
 *   TakeOverBot reports whether the takeover succeeded); target handles are also checked for index, serial and team.
 *   Also synchronizes the Witch's Infected::m_clientLookatTarget so the head animation turns toward the new inheritor (visual only).
 *
 * ---------------------------------------------------------------------------
 * Trigger points
 *   · OnActionCreated of WitchAttack / WitchKillIncapVictim → register object
 *   · OnActionDestroyed of WitchAttack / WitchKillIncapVictim → unregister object
 *   · detours of ReplaceWithBot / TakeOverBot / CTerrorPlayer::ChangeTeam
 *
 * ---------------------------------------------------------------------------
 * Why the actions extension instead of DHooks
 *   WitchAttack::OnStart / Update / OnContact return ActionResult<T> (a struct),
 *   GCC returns it through a hidden sret first parameter, and DHooks does not model that implicit parameter, which leads to a call 0x0 crash.
 *   The actions extension hooks them at the C++ level with the correct ABI and exposes the OnActionCreated / OnActionDestroyed callbacks.
 *
 * Dependencies: actions extension (3.9.2+; verified with 3.9.2 and 4.0.1, versions older than 3.9.2 are untested), dhooks extension;
 *       the safe-zone feature additionally needs left4dhooks to forward L4D2_OnGetScriptValueInt
 */

#pragma newdecls required
#pragma semicolon 1

#include <sourcemod>
#include <sdktools>
#include <actions>
#include <dhooks>

#define PLUGIN_VERSION       "1.1.1"

#define OFF_VICTIM_ENTINDEX  52    // 0x34 victim CBaseHandle
#define OFF_VICTIM_CHARACTER 56    // 0x38 victim character (8 = take the entity handle branch)
// The GetVictim conditional-jump offset varies with engine/compiler build, so scan for the byte pattern at runtime
#define GETVICTIM_SCAN_MAX   64

#define MAX_EDICTS           2048
#define MAX_ALIAS            32
#define MAX_TAKEOVER         4

ConVar    g_cEnable;
ConVar    g_cDebug;
ConVar    g_cSafeZone;
ConVar    g_cSwitchSurvivor;    // Whether the Witch may switch her target to a survivor
ConVar    g_cSwitchInfected;    // Whether the Witch may switch her target to an infected

Handle    g_hSDK_GetRefEHandle;

Handle    g_hDH_ReplaceWithBot;
Handle    g_hDH_TakeOverBot;
Handle    g_hDH_ChangeTeam;
Handle    g_hDH_SetVictim;

Address   g_pGetVictim      = Address_Null;
int       g_iGetVictimOrig  = -1;    // original conditional-jump opcode
int       g_iGetVictimOrig2 = -1;    // second byte (displacement) of the Windows jnz; -1 on Linux
int       g_iGetVictimOff   = -1;    // conditional-jump offset found by the scan (-1 = not found)
bool      g_bGetVictimPatched;       // whether the GetVictim patch is actually applied
int       g_iLookatPropOffset = -2;  // Witch m_clientLookatTarget netprop offset (-2 = not checked yet)

// Known Witch action objects (object addresses of WitchAttack / WitchKillIncapVictim)
ArrayList g_aObj;
StringMap g_hObjActor;       // addr → Witch entity index
StringMap g_hObjIsAttack;    // addr → whether this is a WitchAttack

// Handover alias table: old entity index → replacement entity index currently in effect
// The incap attack action is repeatedly destroyed/recreated by the engine, so the aliases stay reusable for the whole map.
int       g_iAliasOld[MAX_ALIAS];
int       g_iAliasNew[MAX_ALIAS];
int       g_iAliasCount;

// Pre/Post snapshot of ReplaceWithBot (isolated per caller so nested handovers do not overwrite each other)
int       g_iSnapBot[MAXPLAYERS + 1][MAXPLAYERS + 1];
int       g_iSnapCount[MAXPLAYERS + 1];
int       g_iReplaceOldTeam[MAXPLAYERS + 1];

// Bots bound to this player recorded before TakeOverBot (there may be several)
int       g_iTakeOverList[MAXPLAYERS + 1][MAX_TAKEOVER];
int       g_iTakeOverCount[MAXPLAYERS + 1];

// ChangeTeam pre/post snapshot: on Windows ReplaceWithBot is inlined into ChangeTeam
// Isolated per caller; a nested ChangeTeam for a newly joining Bot cannot overwrite the survivor handover snapshot
int       g_iChangeSnapBot[MAXPLAYERS + 1][MAXPLAYERS + 1];
int       g_iChangeSnapCount[MAXPLAYERS + 1];
int       g_iChangeOldTeam[MAXPLAYERS + 1];

/**
 * Debug output: controlled centrally by l4d2_witch_pursuit_manager_debug (0/1)
 */
void      WLog(const char[] fmt, any...)
{
    if (g_cDebug.IntValue <= 0)
        return;

    char buf[256];
    VFormat(buf, sizeof(buf), fmt, 2);
    PrintToServer("[WitchTarget] %s", buf);
}

public Plugin myinfo =
{
    name        = "l4d2_witch_pursuit_manager",
    author      = "DeepSeek | Easy | 小燐RM",
    description = "Fix Witch targeting when multiple survivors share a character",
    version     = PLUGIN_VERSION,
    url         = ""
};

// ============================================================================
// Lifecycle
// ============================================================================
public void OnPluginStart()
{
    g_cEnable   = CreateConVar("l4d2_witch_pursuit_manager_enable", "1",
                               "=== Plugin master switch (0: off | 1: on) === ", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cDebug    = CreateConVar("l4d2_witch_pursuit_manager_debug", "0",
                               "=== Debug output (0: off | 1: on) === ",
                               FCVAR_NONE, true, 0.0, true, 1.0);
    g_cSafeZone = CreateConVar("l4d2_witch_pursuit_manager_safezone", "0",
                               "=== Allow the Witch to pursue into safe areas (0: no | 1: yes) === ",
                               FCVAR_NONE, true, 0.0, true, 1.0);

    g_cEnable.AddChangeHook(OnEnableChanged);

    g_cSwitchSurvivor = CreateConVar("l4d2_witch_pursuit_manager_switch_survivor", "1",
                                     "=== Whether the Witch may transfer her target to another survivor (0: no | 1: yes) === ", FCVAR_NONE, true, 0.0, true, 1.0);
    g_cSwitchInfected = CreateConVar("l4d2_witch_pursuit_manager_switch_infected", "0",
                                     "=== Whether the Witch may transfer her target to an infected (0: no | 1: yes) === ", FCVAR_NONE, true, 0.0, true, 1.0);


    g_aObj         = new ArrayList();
    g_hObjActor    = new StringMap();
    g_hObjIsAttack = new StringMap();

    GameData hGd   = new GameData("l4d2_witch_pursuit_manager");
    if (hGd == null)
        SetFailState("gamedata/l4d2_witch_pursuit_manager.txt failed to load");

    SetupGetVictimPatch(hGd);
    SetupSDKCall(hGd);
    SetupHandoverDetours(hGd);
    SetupVictimSwitchDetour(hGd);
    delete hGd;
}

public void OnPluginEnd()
{
    if (g_hDH_ReplaceWithBot != null)
    {
        DHookDisableDetour(g_hDH_ReplaceWithBot, false, Hook_ReplaceWithBot_Pre);
        DHookDisableDetour(g_hDH_ReplaceWithBot, true, Hook_ReplaceWithBot_Post);
    }
    if (g_hDH_TakeOverBot != null)
    {
        DHookDisableDetour(g_hDH_TakeOverBot, false, Hook_TakeOverBot_Pre);
        DHookDisableDetour(g_hDH_TakeOverBot, true, Hook_TakeOverBot_Post);
    }
    if (g_hDH_ChangeTeam != null)
    {
        DHookDisableDetour(g_hDH_ChangeTeam, false, Hook_ChangeTeam_Pre);
        DHookDisableDetour(g_hDH_ChangeTeam, true, Hook_ChangeTeam_Post);
    }
    if (g_hDH_SetVictim != null)
    {
        DHookDisableDetour(g_hDH_SetVictim, false, Hook_SetVictim_Pre);
        DHookDisableDetour(g_hDH_SetVictim, true, Hook_SetVictim_Post);
    }

    delete g_aObj;
    delete g_hObjActor;
    delete g_hObjIsAttack;

    if (g_bGetVictimPatched
        && g_pGetVictim != Address_Null
        && g_iGetVictimOff >= 0
        && g_iGetVictimOrig != -1)
    {
        StoreToAddress(g_pGetVictim + view_as<Address>(g_iGetVictimOff),
                       g_iGetVictimOrig, NumberType_Int8);
        if (g_iGetVictimOrig2 != -1)
            StoreToAddress(g_pGetVictim + view_as<Address>(g_iGetVictimOff + 1),
                           g_iGetVictimOrig2, NumberType_Int8);

        g_bGetVictimPatched = false;
    }
}

public void OnAllPluginsLoaded()
{
    // This plugin only uses the actions forwards and never references ActionsManager.Create directly.
    // SourceMod's GetFeatureStatus(FeatureType_Native) looks in the current plugin's binding table first:
    //   · extension loaded but the plugin does not reference that native → Unavailable (easy to misread as missing)
    //   · extension really missing                                     → Unknown
    // So check the library registered by the extension first, then use Unavailable as a compatibility fallback.
    if (LibraryExists("actionslib"))
        return;

    if (GetFeatureStatus(FeatureType_Native, "ActionsManager.Create") == FeatureStatus_Unavailable)
        return;

    char err[160];
    int  status = GetExtensionFileStatus("actions.ext", err, sizeof(err));
    LogError("[WitchTarget] actions extension not detected (actions.ext status=%d, error=%s). Install actions.ext.2.l4d2.so and actions.games.txt from 4_Actions-Extension; without it the WitchAttack / WitchKillIncapVictim callbacks cannot take over.",
             status, err);
}

/**
 * Clears all state built from old entity indexes on map change, preventing cross-map retargeting.
 * Even if an action's destroy event arrives after this callback, it safely skips because the object is no longer found.
 */
public void OnMapStart()
{
    g_aObj.Clear();
    g_hObjActor.Clear();
    g_hObjIsAttack.Clear();

    g_iAliasCount = 0;

    for (int i = 0; i <= MaxClients; i++)
    {
        g_iSnapCount[i]        = 0;
        g_iReplaceOldTeam[i]   = 0;
        g_iChangeSnapCount[i]  = 0;
        g_iChangeOldTeam[i]    = 0;
        g_iTakeOverCount[i]    = 0;
    }
}

public void OnClientDisconnect(int client)
{
    if (client <= 0 || client > MaxClients)
        return;

    g_iSnapCount[client]       = 0;
    g_iReplaceOldTeam[client]  = 0;
    g_iChangeSnapCount[client] = 0;
    g_iChangeOldTeam[client]   = 0;
    g_iTakeOverCount[client]   = 0;
}

/**
 * Master switch toggled: enable/restore the GetVictim patch at runtime
 */
public void OnEnableChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    if (g_pGetVictim == Address_Null || g_iGetVictimOff < 0)
        return;

    Address p = g_pGetVictim + view_as<Address>(g_iGetVictimOff);

    if (g_cEnable.BoolValue)
    {
        if (!g_bGetVictimPatched)
        {
            StoreToAddress(p, 0xEB, NumberType_Int8);
            if (g_iGetVictimOrig2 != -1)
                StoreToAddress(p + view_as<Address>(1), 0x00, NumberType_Int8);

            g_bGetVictimPatched = true;
            WLog("Enabled");
        }
    }
    else
    {
        if (g_bGetVictimPatched)
        {
            StoreToAddress(p, g_iGetVictimOrig, NumberType_Int8);
            if (g_iGetVictimOrig2 != -1)
                StoreToAddress(p + view_as<Address>(1), g_iGetVictimOrig2, NumberType_Int8);

            g_bGetVictimPatched = false;
        }

        g_iAliasCount = 0;

        // Clear any leftover handover snapshots/counters so stale state cannot survive while disabled
        for (int i = 0; i <= MaxClients; i++)
        {
            g_iSnapCount[i]       = 0;
            g_iReplaceOldTeam[i]  = 0;
            g_iChangeSnapCount[i] = 0;
            g_iChangeOldTeam[i]   = 0;
            g_iTakeOverCount[i]   = 0;
        }

        WLog("Disabled (GetVictim patch restored)");
    }
}

// ============================================================================
// ① GetVictim patch: always resolve the target by entindex
// ============================================================================
/**
 * Scans the conditional jump that follows `cmp eax, 8` at the start of GetVictim
 *
 * Byte pattern: 83 F8 08 {74|75}
 *   Linux usually uses jz; the Windows compiler may invert it to jnz.
 *   So neither the offset nor the jump direction is hardcoded: locate it by pattern and let the caller decide the patch bytes.
 *
 * @return offset of the conditional-jump opcode; -1 if not found
 */
int FindGetVictimBranch(Address func, int maxScan)
{
    for (int i = 0; i + 3 < maxScan; i++)
    {
        int b0 = LoadFromAddress(func + view_as<Address>(i), NumberType_Int8);
        if (b0 != 0x83) continue;
        int b1 = LoadFromAddress(func + view_as<Address>(i + 1), NumberType_Int8);
        if (b1 != 0xF8) continue;
        int b2 = LoadFromAddress(func + view_as<Address>(i + 2), NumberType_Int8);
        if (b2 != 0x08) continue;
        int b3 = LoadFromAddress(func + view_as<Address>(i + 3), NumberType_Int8);
        if (b3 == 0x74 || b3 == 0x75)
            return i + 3;
    }

    return -1;
}

void SetupGetVictimPatch(GameData hGd)
{
    g_pGetVictim = hGd.GetAddress("WitchAttack::GetVictim");
    if (g_pGetVictim == Address_Null)
    {
        LogError("[WitchTarget] WitchAttack::GetVictim not found, patch not applied");
        return;
    }

    g_iGetVictimOff = FindGetVictimBranch(g_pGetVictim, GETVICTIM_SCAN_MAX);
    if (g_iGetVictimOff < 0)
    {
        LogError("[WitchTarget] could not find a conditional jump within the first %d bytes of GetVictim, patch not applied", GETVICTIM_SCAN_MAX);
        g_pGetVictim = Address_Null;
        return;
    }

    Address p        = g_pGetVictim + view_as<Address>(g_iGetVictimOff);
    int     b        = LoadFromAddress(p, NumberType_Int8);

    g_iGetVictimOrig = b;
    if (b == 0x75)
        g_iGetVictimOrig2 = LoadFromAddress(p + view_as<Address>(1), NumberType_Int8);

    // When the master switch is off, only record the original bytes and do
    // not modify engine code. A later runtime change to 1 applies it through
    // OnEnableChanged.
    if (!g_cEnable.BoolValue)
    {
        WLog("Master switch off: GetVictim patch not applied yet");
        return;
    }

    // Linux 2243: jz → jmp, skip the character-index lookup and take the entity handle branch directly.
    // Windows 2243: the compiler inverts the same condition into jnz (it jumps to the character-index branch when the condition fails),
    //   so turning 0x75 into 0xEB alone is wrong -- that would instead force a jump into the character-index branch.
    //   The correct fix is to turn the jnz into "jump to the next instruction" (EB 00) so every character takes the handle branch.
    if (b == 0x75)
    {
        StoreToAddress(p, 0xEB, NumberType_Int8);
        StoreToAddress(p + view_as<Address>(1), 0x00, NumberType_Int8);
    }
    else
    {
        StoreToAddress(p, 0xEB, NumberType_Int8);
    }

    g_bGetVictimPatched = true;

    WLog("GetVictim patch applied (offset %d: 0x%X → 0xEB%s)",
         g_iGetVictimOff, b, b == 0x75 ? ", jnz changed to jump to the next instruction" : "");
}

// ============================================================================
// ② SDKCall: get the engine CBaseHandle
// ============================================================================
void SetupSDKCall(GameData hGd)
{
    StartPrepSDKCall(SDKCall_Entity);
    if (!PrepSDKCall_SetFromConf(hGd, SDKConf_Signature, "CBaseEntity::GetRefEHandle"))
    {
        LogError("[WitchTarget] CBaseEntity::GetRefEHandle not found");
        return;
    }

    PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
    g_hSDK_GetRefEHandle = EndPrepSDKCall();

    if (g_hSDK_GetRefEHandle == null)
        LogError("[WitchTarget] failed to create the GetRefEHandle SDKCall");
    else
        WLog("GetRefEHandle SDKCall ready");
}

/**
 * Gets the CBaseHandle of an entity (including the engine serial number)
 *
 * EntIndexToEntRef cannot be used: its encoding differs from CBaseHandle,
 * and the engine compares serial numbers in WitchKillIncapVictim::Update, treating a mismatch as an invalid target.
 */
int GetHandle(int ent)
{
    if (g_hSDK_GetRefEHandle == null || ent <= 0 || ent > MAX_EDICTS)
        return 0;

    int r = SDKCall(g_hSDK_GetRefEHandle, ent);
    if (r == 0)
        return 0;

    if ((r & 0xFFF) == ent)    // return the handle directly
        return r;

    int v = LoadFromAddress(view_as<Address>(r), NumberType_Int32);    // returns a reference
    return ((v & 0xFFF) == ent) ? v : 0;
}

// ============================================================================
// Object registration
// ============================================================================
public void OnActionCreated(BehaviorAction action, int actor, const char[] name)
{
    bool isAttack = StrEqual(name, "WitchAttack");
    bool isKill   = StrEqual(name, "WitchKillIncapVictim");

    if (!isAttack && !isKill)
        return;

    if (!g_cEnable.BoolValue)
        return;

    Address addr = view_as<Address>(action);
    if (view_as<int>(addr) < 0x10000)    // not an object address
        return;

    char key[16];
    IntToString(view_as<int>(addr), key, sizeof(key));

    if (g_aObj.FindValue(addr) == -1)
    {
        g_aObj.Push(addr);
        WLog("Object registered: %s actor=%d addr=%d", name, actor, view_as<int>(addr));
    }

    g_hObjActor.SetValue(key, actor);
    g_hObjIsAttack.SetValue(key, isAttack);

    // On Windows, WitchAttack calls GetPlayerByCharacter directly from Update using the +0x38 character index
    // without going through GetVictim. Pinning the character field to 8 makes the engine take
    // the +0x34 entity handle branch, so it pursues by entity rather than by character index.
    //
    // Only do this for WitchAttack: the +0x38 of WitchKillIncapVictim is an embedded
    // CountdownTimer object (not a character field); writing 8 makes the engine call it as a pointer,
    // which raises EXCEPTION_ACCESS_VIOLATION_READ 0x8 during the incap-kill stage.
    if (isAttack)
    {
        int oldChar = LoadFromAddress(addr + view_as<Address>(OFF_VICTIM_CHARACTER), NumberType_Int32);
        if (oldChar != 8)
        {
            StoreToAddress(addr + view_as<Address>(OFF_VICTIM_CHARACTER), 8, NumberType_Int32);
            WLog("Target character field: %d → 8 (forcing the entity handle path)", oldChar);
        }
    }

    if (isKill)
    {
        // The actions extension only exposes OnActionCreated / OnActionDestroyed and has no action Update callback;
        // so at creation time sync straight to the entity handle currently locked by WitchAttack, avoiding the stale pre-handover handle.
        int current = GetWitchAttackTarget(actor);
        if (IsValidTargetHandle(current))
        {
            StoreToAddress(addr + view_as<Address>(OFF_VICTIM_ENTINDEX), current, NumberType_Int32);
            WLog("Incap target synced: actor=%d handle=0x%X", actor, current);
        }
        else
        {
            // When there is no live WitchAttack, or its target handle is stale (old player left / index reused),
            // fall back to the handover alias table to fix the target by old index.
            if (current != 0)
                WLog("WitchAttack target handle is stale (0x%X), falling back to the handover alias", current);
            ApplyAlias(addr);
        }
    }

    // Visual only: make the client's head look-at track the final target immediately instead of waiting for the next action Update.
    int finalHandle = LoadFromAddress(addr + view_as<Address>(OFF_VICTIM_ENTINDEX), NumberType_Int32);
    if (IsValidTargetHandle(finalHandle))
        SyncLookatTarget(actor, finalHandle & 0xFFF);
}

/**
 * Visual only: synchronizes Infected::m_clientLookatTarget so the client-side head animation turns toward the new target.
 *
 * Only changes the networked head look-at variable used by client animation; it does not affect AI or damage.
 * If the netprop is unavailable it degrades silently and no gameplay logic is affected.
 */
void SyncLookatTarget(int actor, int target)
{
    if (actor <= 0 || actor > MAX_EDICTS || !IsValidEntity(actor))
        return;
    if (target <= 0 || target > MaxClients || !IsClientInGame(target))
        return;

    if (g_iLookatPropOffset == -2)
    {
        g_iLookatPropOffset = FindSendPropInfo("Witch", "m_clientLookatTarget");
        if (g_iLookatPropOffset <= 0)
            WLog("Witch netprop m_clientLookatTarget not found (%d), head lookat sync unavailable", g_iLookatPropOffset);
    }
    if (g_iLookatPropOffset <= 0)
        return;

    if (GetEntPropEnt(actor, Prop_Send, "m_clientLookatTarget") == target)
        return;

    SetEntPropEnt(actor, Prop_Send, "m_clientLookatTarget", target);
    WLog("Head lookat sync: actor=%d → %d", actor, target);
}

/**
 * Checks whether a target handle still points to a client entity in game that the Witch can pursue.
 * A stale handle whose serial number does not match after index reuse is treated as invalid.
 */
bool IsValidTargetHandle(int handle)
{
    int idx = handle & 0xFFF;
    if (idx <= 0 || idx > MaxClients || !IsClientInGame(idx))
        return false;

    int team = GetClientTeam(idx);
    if (team != 2 && team != 3)
        return false;

    int live = GetHandle(idx);
    if (live != 0 && live != handle)
        return false;

    return true;
}

int GetWitchAttackTarget(int actor)
{
    char key[16];
    int  objActor;
    int  isAttack;

    // Last in, first out: if the same Witch has multiple WitchAttack objects at once,
    // the most recently created one is the currently effective pursuit target.
    for (int i = g_aObj.Length - 1; i >= 0; i--)
    {
        Address addr = g_aObj.Get(i);
        if (addr == Address_Null)
            continue;

        IntToString(view_as<int>(addr), key, sizeof(key));

        if (!g_hObjActor.GetValue(key, objActor) || objActor != actor)
            continue;
        if (!g_hObjIsAttack.GetValue(key, isAttack) || !isAttack)
            continue;

        return LoadFromAddress(addr + view_as<Address>(OFF_VICTIM_ENTINDEX), NumberType_Int32);
    }

    return 0;
}

public void OnActionDestroyed(BehaviorAction action, int actor, const char[] name)
{
    if (!StrEqual(name, "WitchAttack") && !StrEqual(name, "WitchKillIncapVictim"))
        return;

    Address addr = view_as<Address>(action);
    int     pos  = g_aObj.FindValue(addr);
    if (pos == -1)
        return;

    g_aObj.Erase(pos);

    char key[16];
    IntToString(view_as<int>(addr), key, sizeof(key));
    g_hObjActor.Remove(key);
    g_hObjIsAttack.Remove(key);

    WLog("Object unregistered: %s addr=%d", name, view_as<int>(addr));
}

// ============================================================================
// Handover: ReplaceWithBot / TakeOverBot / CTerrorPlayer::ChangeTeam
// ============================================================================
void SetupHandoverDetours(GameData hGd)
{
    g_hDH_ReplaceWithBot = DHookCreateDetour(Address_Null, CallConv_THISCALL,
                                             ReturnType_CBaseEntity, ThisPointer_CBaseEntity);
    if (g_hDH_ReplaceWithBot != null
        && DHookSetFromConf(g_hDH_ReplaceWithBot, hGd, SDKConf_Signature, "CTerrorPlayer::ReplaceWithBot"))
    {
        DHookAddParam(g_hDH_ReplaceWithBot, HookParamType_Bool);
        DHookEnableDetour(g_hDH_ReplaceWithBot, false, Hook_ReplaceWithBot_Pre);
        DHookEnableDetour(g_hDH_ReplaceWithBot, true, Hook_ReplaceWithBot_Post);
        WLog("Handover detour ready: CTerrorPlayer::ReplaceWithBot");
    }
    else
    {
        LogError("[WitchTarget] detour failed: ReplaceWithBot");
        g_hDH_ReplaceWithBot = null;
    }

    g_hDH_TakeOverBot = DHookCreateDetour(Address_Null, CallConv_THISCALL,
                                          ReturnType_Bool, ThisPointer_CBaseEntity);
    if (g_hDH_TakeOverBot != null
        && DHookSetFromConf(g_hDH_TakeOverBot, hGd, SDKConf_Signature, "CTerrorPlayer::TakeOverBot"))
    {
        DHookAddParam(g_hDH_TakeOverBot, HookParamType_Bool);
        DHookEnableDetour(g_hDH_TakeOverBot, false, Hook_TakeOverBot_Pre);
        DHookEnableDetour(g_hDH_TakeOverBot, true, Hook_TakeOverBot_Post);
        WLog("Handover detour ready: CTerrorPlayer::TakeOverBot");
    }
    else
    {
        LogError("[WitchTarget] detour failed: TakeOverBot");
        g_hDH_TakeOverBot = null;
    }

    // CTerrorPlayer::ChangeTeam returns void in the engine (terrorplayer.h: virtual void ChangeTeam(int))
    g_hDH_ChangeTeam = DHookCreateDetour(Address_Null, CallConv_THISCALL,
                                         ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_ChangeTeam != null
        && DHookSetFromConf(g_hDH_ChangeTeam, hGd, SDKConf_Signature, "CTerrorPlayer::ChangeTeam"))
    {
        DHookAddParam(g_hDH_ChangeTeam, HookParamType_Int);
        DHookEnableDetour(g_hDH_ChangeTeam, false, Hook_ChangeTeam_Pre);
        DHookEnableDetour(g_hDH_ChangeTeam, true, Hook_ChangeTeam_Post);
        WLog("Handover detour ready: CTerrorPlayer::ChangeTeam");
    }
    else
    {
        // Some older Linux builds may not have this symbol; ChangeTeam is only a supplementary entry for the
        // inlined Windows handover, so when it is missing keep the two main ReplaceWithBot / TakeOverBot paths and do not spam the error log.
        WLog("Handover detour not enabled: CTerrorPlayer::ChangeTeam (no such signature in the current gamedata)");
        g_hDH_ChangeTeam = null;
    }
}

/**
 * Finds the survivor Bot bound to a given player
 *
 * Basis: the engine calls SetHumanSpec(bot, client) before a handover,
 *        setting the m_humanSpectatorUserID of that Bot to the userid of this player.
 */
int FindBotsBoundTo(int client, int[] list, int maxCount)
{
    int count = 0;
    if (client <= 0 || client > MaxClients)
        return 0;

    int userid = GetClientUserId(client);
    if (userid <= 0)
        return 0;

    for (int i = 1; i <= MaxClients && count < maxCount; i++)
    {
        if (i == client || !IsClientInGame(i) || !IsFakeClient(i) || GetClientTeam(i) != 2)
            continue;
        if (!HasEntProp(i, Prop_Send, "m_humanSpectatorUserID"))
            continue;
        if (GetEntProp(i, Prop_Send, "m_humanSpectatorUserID") != userid)
            continue;

        list[count++] = i;
    }

    return count;
}

public MRESReturn Hook_ChangeTeam_Pre(int pThis, DHookParam hParams)
{
    if (pThis <= 0 || pThis > MaxClients)
        return MRES_Ignored;

    g_iChangeOldTeam[pThis]   = 0;
    g_iChangeSnapCount[pThis] = 0;

    if (!g_cEnable.BoolValue)
        return MRES_Ignored;

    int oldTeam = GetClientTeam(pThis);
    g_iChangeOldTeam[pThis] = oldTeam;

    // Only prepare a snapshot when a survivor leaves the survivor team;
    // non-survivor calls (especially the nested ChangeTeam of a newly joining Bot inside ReplaceWithBot)
    // do not touch the snapshot, so they cannot overwrite an outer survivor handover.
    if (oldTeam != 2)
        return MRES_Ignored;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || !IsFakeClient(i) || GetClientTeam(i) != 2)
            continue;
        if (g_iChangeSnapCount[pThis] < MAXPLAYERS)
            g_iChangeSnapBot[pThis][g_iChangeSnapCount[pThis]++] = i;
    }

    return MRES_Ignored;
}

public MRESReturn Hook_ChangeTeam_Post(int pThis, DHookParam hParams)
{
    if (pThis <= 0 || pThis > MaxClients)
        return MRES_Ignored;

    int oldTeam = g_iChangeOldTeam[pThis];
    g_iChangeOldTeam[pThis] = 0;

    if (!g_cEnable.BoolValue || hParams == null)
    {
        g_iChangeSnapCount[pThis] = 0;
        return MRES_Ignored;
    }

    int newTeam = hParams.Get(1);

    // Only handle “survivor leaves the survivor team”: Windows creates the inheriting bot inside that ChangeTeam inline block
    if (oldTeam != 2 || newTeam == 2)
    {
        g_iChangeSnapCount[pThis] = 0;
        return MRES_Ignored;
    }

    int list[MAX_TAKEOVER];
    int n = FindBotsBoundTo(pThis, list, MAX_TAKEOVER);

    if (n == 0)
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (!IsClientInGame(i) || !IsFakeClient(i) || GetClientTeam(i) != 2)
                continue;

            bool existed = false;
            for (int k = 0; k < g_iChangeSnapCount[pThis]; k++)
                if (g_iChangeSnapBot[pThis][k] == i)
                {
                    existed = true;
                    break;
                }

            if (!existed)
            {
                list[0] = i;
                n       = 1;
                break;
            }
        }
    }

    g_iChangeSnapCount[pThis] = 0;

    for (int i = 0; i < n; i++)
        RetargetObjects(pThis, list[i]);

    WLog("ChangeTeam: player=%d team %d→%d, inheriting bot=%d", pThis, oldTeam, newTeam, n > 0 ? list[0] : 0);
    return MRES_Ignored;
}

public MRESReturn Hook_ReplaceWithBot_Pre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (pThis <= 0 || pThis > MaxClients)
        return MRES_Ignored;

    g_iReplaceOldTeam[pThis] = 0;
    g_iSnapCount[pThis]      = 0;

    if (!g_cEnable.BoolValue)
        return MRES_Ignored;

    int oldTeam = GetClientTeam(pThis);
    g_iReplaceOldTeam[pThis] = oldTeam;

    // Only survivor handovers need a snapshot of the inheriting bot; zombie/tank paths are skipped directly.
    // This also prevents a nested ReplaceWithBot for a newly joining Bot from overwriting the outer snapshot.
    if (oldTeam != 2)
        return MRES_Ignored;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || GetClientTeam(i) != 2 || !IsFakeClient(i))
            continue;
        if (g_iSnapCount[pThis] < MAXPLAYERS)
            g_iSnapBot[pThis][g_iSnapCount[pThis]++] = i;
    }

    return MRES_Ignored;
}

public MRESReturn Hook_ReplaceWithBot_Post(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (pThis <= 0 || pThis > MaxClients)
        return MRES_Ignored;

    int oldTeam = g_iReplaceOldTeam[pThis];
    g_iReplaceOldTeam[pThis] = 0;

    if (!g_cEnable.BoolValue)
    {
        g_iSnapCount[pThis] = 0;
        return MRES_Ignored;
    }

    if (oldTeam != 2)
    {
        g_iSnapCount[pThis] = 0;
        WLog("ReplaceWithBot: player=%d oldTeam=%d, not a survivor handover, skipped", pThis, oldTeam);
        return MRES_Ignored;
    }

    int newBot = 0;

    // Prefer the engine return value: avoid the snapshot difference mistaking another concurrently created bot for the inheriting one,
    // and avoid retargeting an unrelated bot when ReplaceWithBot fails (returns NULL).
    if (hReturn != null)
    {
        int ret = hReturn.Value;
        if (ret > 0 && ret <= MaxClients)
        {
            if (IsClientInGame(ret) && IsFakeClient(ret) && GetClientTeam(ret) == 2)
            {
                newBot = ret;
            }
            else
            {
                WLog("ReplaceWithBot: player=%d returned entity=%d, not a survivor bot, skipped", pThis, ret);
                g_iSnapCount[pThis] = 0;
                return MRES_Ignored;
            }
        }
        else if (ret <= 0)
        {
            WLog("ReplaceWithBot: player=%d did not create an inheriting bot (ret=%d)", pThis, ret);
            g_iSnapCount[pThis] = 0;
            return MRES_Ignored;
        }
    }

    // Compatibility fallback: when the return value is unavailable (e.g. old DHooks or a non-networked entity reference),
    // still find the inheriting bot by userid reverse lookup + snapshot difference.
    if (newBot <= 0)
    {
        int list[1];
        newBot = (FindBotsBoundTo(pThis, list, 1) > 0) ? list[0] : 0;

        if (newBot <= 0)
        {
            for (int i = 1; i <= MaxClients; i++)
            {
                if (!IsClientInGame(i) || GetClientTeam(i) != 2 || !IsFakeClient(i))
                    continue;

                bool existed = false;
                for (int k = 0; k < g_iSnapCount[pThis]; k++)
                    if (g_iSnapBot[pThis][k] == i)
                    {
                        existed = true;
                        break;
                    }

                if (!existed)
                {
                    newBot = i;
                    break;
                }
            }
        }
    }

    WLog("ReplaceWithBot: player=%d → inheriting bot=%d (snapshot %d)", pThis, newBot, g_iSnapCount[pThis]);

    g_iSnapCount[pThis] = 0;

    if (newBot > 0)
        RetargetObjects(pThis, newBot);

    return MRES_Ignored;
}

public MRESReturn Hook_TakeOverBot_Pre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (pThis <= 0 || pThis > MaxClients)
        return MRES_Ignored;

    g_iTakeOverCount[pThis] = 0;

    if (!g_cEnable.BoolValue)
        return MRES_Ignored;

    g_iTakeOverCount[pThis] = FindBotsBoundTo(pThis, g_iTakeOverList[pThis], MAX_TAKEOVER);

    if (g_cDebug.BoolValue)
    {
        char buf[96];
        buf[0]  = 0;
        int len = 0;
        for (int k = 0; k < g_iTakeOverCount[pThis]; k++)
            len += Format(buf[len], sizeof(buf) - len, " %d", g_iTakeOverList[pThis][k]);
        WLog("TakeOverBot: player=%d → candidate bots=[%s]", pThis, buf);
    }

    return MRES_Ignored;
}

public MRESReturn Hook_TakeOverBot_Post(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (pThis <= 0 || pThis > MaxClients)
        return MRES_Ignored;

    int n = g_iTakeOverCount[pThis];
    g_iTakeOverCount[pThis] = 0;

    if (!g_cEnable.BoolValue)
        return MRES_Ignored;

    // TakeOverBot failed: the player did not take over any bot.
    // Retargeting the Witch to the player here would point at a spectator / un-taken-over player.
    if (hReturn == null || hReturn.Value == 0)
    {
        WLog("TakeOverBot failed: player=%d, skipping retarget", pThis);
        return MRES_Ignored;
    }

    if (GetClientTeam(pThis) != 2)
    {
        WLog("TakeOverBot: player=%d is not on the survivor team after takeover, skipping retarget", pThis);
        return MRES_Ignored;
    }

    // After takeover: both the target bot and the bot this player was previously bound to while idle become invalid; retarget them all to the player
    for (int k = 0; k < n; k++)
        RetargetObjects(g_iTakeOverList[pThis][k], pThis);

    WLog("TakeOverBot: player=%d takeover succeeded, retargeting %d candidate bot(s)", pThis, n);
    return MRES_Ignored;
}

// ============================================================================
// Retargeting and aliases
// ============================================================================
void RememberAlias(int oldEnt, int newEnt)
{
    if (oldEnt <= 0 || newEnt <= 0 || oldEnt == newEnt)
        return;

    for (int i = 0; i < g_iAliasCount; i++)
    {
        if (g_iAliasOld[i] == oldEnt)
        {
            g_iAliasNew[i] = newEnt;
            return;
        }
    }

    if (g_iAliasCount >= MAX_ALIAS)
    {
        for (int i = 1; i < MAX_ALIAS; i++)
        {
            g_iAliasOld[i - 1] = g_iAliasOld[i];
            g_iAliasNew[i - 1] = g_iAliasNew[i];
        }
        g_iAliasCount = MAX_ALIAS - 1;
    }

    g_iAliasOld[g_iAliasCount] = oldEnt;
    g_iAliasNew[g_iAliasCount] = newEnt;
    g_iAliasCount++;
}

/**
 * Find an alias, but do NOT delete it
 *
 * Incap targets may be repeatedly destroyed/recreated by the engine within a short time;
 * every WitchKillIncapVictim creation may get the old player entity handle,
 * so the alias must stay reusable for the whole map.
 *
 * When applying an alias (ApplyAlias), it first checks whether the current target is already a valid survivor Bot;
 * if so, it keeps it. An old player handle is redirected to the inheriting entity through the alias even if it is still valid.
 */
int FindAlias(int oldEnt)
{
    for (int i = 0; i < g_iAliasCount; i++)
    {
        if (g_iAliasOld[i] == oldEnt)
            return g_iAliasNew[i];
    }

    return 0;
}

/**
 * Retarget every object whose "victim == oldEnt" to newEnt
 */
void RetargetObjects(int oldEnt, int newEnt)
{
    if (!g_cEnable.BoolValue || oldEnt <= 0 || newEnt <= 0 || oldEnt == newEnt)
        return;

    // Only allow retargeting to a client that is currently on the survivor team;
    // this prevents failed handovers / zombie Bot replacements from pointing the Witch at a spectator or infected.
    if (!IsClientInGame(newEnt) || GetClientTeam(newEnt) != 2)
    {
        WLog("Invalid retarget target: %d → %d (target is not a survivor / not in game)", oldEnt, newEnt);
        return;
    }

    int newHandle = GetHandle(newEnt);
    if (newHandle == 0)
    {
        WLog("Cannot get the handle of entity %d, skipping retarget", newEnt);
        return;
    }

    int moved = 0;

    for (int i = 0; i < g_aObj.Length; i++)
    {
        Address addr = g_aObj.Get(i);
        if (addr == Address_Null)
            continue;

        int handle = LoadFromAddress(addr + view_as<Address>(OFF_VICTIM_ENTINDEX), NumberType_Int32);
        if ((handle & 0xFFF) != oldEnt)
            continue;

        StoreToAddress(addr + view_as<Address>(OFF_VICTIM_ENTINDEX), newHandle, NumberType_Int32);
        moved++;

        // Sync the owning Witch's client head look-at target.
        char key[16];
        IntToString(view_as<int>(addr), key, sizeof(key));
        int actor;
        if (g_hObjActor.GetValue(key, actor))
            SyncLookatTarget(actor, newEnt);
    }

    if (moved > 0)
    {
        // Only record the alias when retargeting actually succeeded; an alias stored with moved=0 pollutes later Incap targets.
        RememberAlias(oldEnt, newEnt);
        WLog("Retarget: %d → %d (%d objects)", oldEnt, newEnt, moved);
    }
    else
    {
        WLog("Retarget missed: %d → %d (no object holds the old entity)", oldEnt, newEnt);
    }
}

/**
 * Apply the alias when an object is created (WitchKillIncapVictim only)
 */
void ApplyAlias(Address addr)
{
    if (!g_cEnable.BoolValue || addr == Address_Null)
        return;

    int handle = LoadFromAddress(addr + view_as<Address>(OFF_VICTIM_ENTINDEX), NumberType_Int32);
    int idx    = handle & 0xFFF;
    if (idx <= 0 || idx > MaxClients)
        return;

    // The current handle already points to a valid survivor bot: do not change it back to the player.
    // Otherwise, after the player takes over another bot, the Bot 4 → player 1 alias would
    // overwrite an already-correct bot target.
    // Also confirm the serial number still matches: when an index is reused by a new Bot, the old handle is stale
    // and must not be treated as a "valid Bot target" that skips alias repair.
    if (IsClientInGame(idx) && IsFakeClient(idx) && GetClientTeam(idx) == 2)
    {
        int live = GetHandle(idx);
        if (live == 0 || live == handle)
            return;
    }

    // An old player handle should go through the handover alias first so the incap-kill target lands on the inheriting entity,
    // rather than continuing to attack the old player entity (which may still be valid).
    int newEnt = FindAlias(idx);
    if (newEnt <= 0 || newEnt == idx)
        return;
    if (!IsClientInGame(newEnt) || GetClientTeam(newEnt) != 2)
        return;

    int newHandle = GetHandle(newEnt);
    if (newHandle == 0)
        return;

    StoreToAddress(addr + view_as<Address>(OFF_VICTIM_ENTINDEX), newHandle, NumberType_Int32);

    WLog("Alias retarget: %d → %d", idx, newEnt);
}

// ============================================================================
// Target switching
// ============================================================================
/**
 * Target switch control
 *
 * The engine's only target write point is WitchAttack::SetVictim:
 *   · WitchAttack constructor (first target lock)      → not a "switch", must be allowed
 *   · runtime calls such as WitchAttack::OnContact     → this is the "target switch"
 *
 * So the criterion uses "whether a target already exists" to distinguish:
 *   +0x34 == -1  → first lock → allow
 *   +0x34 != -1  → switch     → decide whether to block based on the target's team
 */
void SetupVictimSwitchDetour(GameData hGd)
{
    g_hDH_SetVictim = DHookCreateDetour(Address_Null, CallConv_THISCALL,
                                        ReturnType_Void, ThisPointer_Address);
    if (g_hDH_SetVictim != null
        && DHookSetFromConf(g_hDH_SetVictim, hGd, SDKConf_Signature, "WitchAttack::SetVictim"))
    {
        DHookAddParam(g_hDH_SetVictim, HookParamType_CBaseEntity);
        if (DHookEnableDetour(g_hDH_SetVictim, false, Hook_SetVictim_Pre))
        {
            DHookEnableDetour(g_hDH_SetVictim, true, Hook_SetVictim_Post);
            WLog("Target switch detour ready: WitchAttack::SetVictim");
        }
        else
            LogError("[WitchTarget] failed to enable detour: SetVictim");
    }
    else
    {
        LogError("[WitchTarget] detour failed: WitchAttack::SetVictim");
        g_hDH_SetVictim = null;
    }
}

public MRESReturn Hook_SetVictim_Post(Address pThis, DHookParam hParams)
{
    if (!g_cEnable.BoolValue || pThis == Address_Null)
        return MRES_Ignored;

    // SetVictim may rewrite the character field; pin it back to 8 after the write
    StoreToAddress(pThis + view_as<Address>(OFF_VICTIM_CHARACTER), 8, NumberType_Int32);
    return MRES_Ignored;
}

public MRESReturn Hook_SetVictim_Pre(Address pThis, DHookParam hParams)
{
    if (!g_cEnable.BoolValue || pThis == Address_Null || hParams == null)
        return MRES_Ignored;

    // Only treat it as a "switch" if a target was already locked
    int oldHandle = LoadFromAddress(pThis + view_as<Address>(OFF_VICTIM_ENTINDEX), NumberType_Int32);
    if (oldHandle == -1)
        return MRES_Ignored;

    int newEnt = hParams.Get(1);
    if (newEnt <= 0 || newEnt > MaxClients || !IsClientInGame(newEnt))
        return MRES_Ignored;

    int team = GetClientTeam(newEnt);
    if (team != 2 && team != 3)
        return MRES_Ignored;

    bool allow = (team == 2) ? g_cSwitchSurvivor.BoolValue : g_cSwitchInfected.BoolValue;
    if (allow)
        return MRES_Ignored;

    WLog("Blocking switch: target %d (%s), keeping the original victim",
         newEnt, (team == 2) ? "survivor" : "infected");

    return MRES_Supercede;    // Skip the engine's write for this call entirely
}
// ============================================================================
// Safe zones: directly override the director script value AllowWitchesInCheckpoints
// ============================================================================
/**
 * The director script value AllowWitchesInCheckpoints decides "whether witches can enter checkpoints/safe zones".
 * Vanilla is false (not allowed), so no machine-code patch or detour is needed --
 * just override the return value in this forward, which is far cleaner than hooking the engine function.
 *
 * ★ Use the L4D2_ variant: the Left4DHooks docs note that L4D_OnGetScriptValueInt
 *   may not fire because of C inlining, whereas L4D2_OnGetScriptValueInt is the reliable entry.
 */
#define SZ_KEY "AllowWitchesInCheckpoints"

/**
 * Implement both versions: different Left4DHooks versions / different call sites may fire only one of them.
 * (The reference plugin xiaolinRM_directoroption uses the two-parameter L4D_ version; verified working.)
 */
public Action L4D_OnGetScriptValueInt(const char[] key, int &retVal)
{
    if (!g_cEnable.BoolValue || !StrEqual(key, SZ_KEY, false))
        return Plugin_Continue;

    if (g_cSafeZone.IntValue == 0)
        return Plugin_Continue;    // Do not interfere: keep vanilla false (the witch gives up by itself)

    WLog("Script value override (L4D_): %s → 1", key);
    retVal = 1;
    return Plugin_Handled;
}

public Action L4D2_OnGetScriptValueInt(const char[] key, int &retVal, int hScope)
{
    if (!g_cEnable.BoolValue || !StrEqual(key, SZ_KEY, false))
        return Plugin_Continue;

    if (g_cSafeZone.IntValue == 0)
        return Plugin_Continue;

    WLog("Script value override (L4D2_): %s → 1 (scope=%d)", key, hScope);
    retVal = 1;
    return Plugin_Handled;
}
