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
 *      · CTerrorPlayer::ChangeTeam Post: Windows inlines ReplaceWithBot here,
 *        so a direct switch to spectator / leaving the survivor team can only obtain the replacement Bot through this entry
 *      The handle used for the rewrite comes from CBaseEntity::GetRefEHandle (with the correct serial number)
 *      and is stored in a map-wide reusable alias table for WitchKillIncapVictim instances created later.
 *
 *   Targets are never inferred from the character index; every entity comes from the handover signals emitted by the engine itself.
 *   Whether a target is still valid is up to the plugin: an old player handle must first go through the handover alias;
 *   a handle that already points at a valid survivor Bot must not be overwritten by a stale alias.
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
 * Dependencies: actions extension (3.9.2+; the 4.x interface changed considerably, compatibility must be confirmed), dhooks extension
 */

#pragma newdecls required
#pragma semicolon 1

#include <sourcemod>
#include <sdktools>
#include <actions>
#include <dhooks>

#define PLUGIN_VERSION       "1.0.0"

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
Handle    g_hDH_Checkpoint;

Address   g_pGetVictim      = Address_Null;
int       g_iGetVictimOrig  = -1;    // original conditional-jump opcode
int       g_iGetVictimOrig2 = -1;    // second byte (displacement) of the Windows jnz; -1 on Linux
int       g_iGetVictimOff   = -1;    // conditional-jump offset found by the scan (-1 = not found)
bool      g_bGetVictimPatched;       // whether the GetVictim patch is actually applied

// Known Witch action objects (object addresses of WitchAttack / WitchKillIncapVictim)
ArrayList g_aObj;
StringMap g_hObjActor;       // addr → Witch entity index
StringMap g_hObjIsAttack;    // addr → whether this is a WitchAttack

// Handover alias table: old entity index → replacement entity index currently in effect
// The incap attack action is repeatedly destroyed/recreated by the engine, so the aliases stay reusable for the whole map.
int       g_iAliasOld[MAX_ALIAS];
int       g_iAliasNew[MAX_ALIAS];
int       g_iAliasCount;

// Pre/Post snapshot of ReplaceWithBot
int       g_iSnapBot[MAXPLAYERS + 1];
int       g_iSnapCount;

// Bots bound to this player recorded before TakeOverBot (there may be several)
int       g_iTakeOverList[MAXPLAYERS + 1][MAX_TAKEOVER];
int       g_iTakeOverCount[MAXPLAYERS + 1];

// ChangeTeam pre/post snapshot: on Windows ReplaceWithBot is inlined into ChangeTeam
int       g_iChangeSnapBot[MAXPLAYERS + 1];
int       g_iChangeSnapCount;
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
    g_cSafeZone.AddChangeHook(OnEnableChanged);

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

    SetCheckpointHook(g_cEnable.BoolValue && g_cSafeZone.BoolValue);
}

public void OnMapEnd()
{
    g_iAliasCount = 0;
    g_aObj.Clear();
    g_hObjActor.Clear();
    g_hObjIsAttack.Clear();
}

public void OnPluginEnd()
{
    SetCheckpointHook(false);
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

/**
 * Keep the checkpoint hook independent of the GetVictim patch.
 */
public void OnEnableChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    SetCheckpointHook(g_cEnable.BoolValue && g_cSafeZone.BoolValue);
    if (convar == g_cSafeZone || g_pGetVictim == Address_Null || g_iGetVictimOff < 0)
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
    if (name[0] != 'W')
        return;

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

    g_hObjActor.SetValue(key, actor, false);
    g_hObjIsAttack.SetValue(key, isAttack, false);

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
        // WitchKillIncapVictim has no Update callback, so at creation time sync it straight to the
        // entity handle currently locked by WitchAttack, avoiding the stale pre-handover handle.
        int current = GetWitchAttackTarget(actor);
        if (current != 0)
        {
            StoreToAddress(addr + view_as<Address>(OFF_VICTIM_ENTINDEX), current, NumberType_Int32);
            WLog("Incap target synced: actor=%d handle=0x%X", actor, current);
        }
        else
        {
            // Fall back to the alias table only when there is no live WitchAttack
            ApplyAlias(addr);
        }
    }
}

int GetWitchAttackTarget(int actor)
{
    char key[16];
    int  objActor;
    int  isAttack;

    for (int i = 0; i < g_aObj.Length; i++)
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
    if (name[0] != 'W' || (!StrEqual(name, "WitchAttack") && !StrEqual(name, "WitchKillIncapVictim")))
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
                                             ReturnType_Int, ThisPointer_CBaseEntity);
    if (g_hDH_ReplaceWithBot != null
        && DHookSetFromConf(g_hDH_ReplaceWithBot, hGd, SDKConf_Signature, "CTerrorPlayer::ReplaceWithBot"))
    {
        DHookAddParam(g_hDH_ReplaceWithBot, HookParamType_Bool);
        DHookEnableDetour(g_hDH_ReplaceWithBot, false, Hook_ReplaceWithBot_Pre);
        DHookEnableDetour(g_hDH_ReplaceWithBot, true, Hook_ReplaceWithBot_Post);
    }
    else
    {
        LogError("[WitchTarget] detour failed: ReplaceWithBot");
        g_hDH_ReplaceWithBot = null;
    }

    g_hDH_TakeOverBot = DHookCreateDetour(Address_Null, CallConv_THISCALL,
                                          ReturnType_Int, ThisPointer_CBaseEntity);
    if (g_hDH_TakeOverBot != null
        && DHookSetFromConf(g_hDH_TakeOverBot, hGd, SDKConf_Signature, "CTerrorPlayer::TakeOverBot"))
    {
        DHookAddParam(g_hDH_TakeOverBot, HookParamType_Bool);
        DHookEnableDetour(g_hDH_TakeOverBot, false, Hook_TakeOverBot_Pre);
        DHookEnableDetour(g_hDH_TakeOverBot, true, Hook_TakeOverBot_Post);
        WLog("Handover detours ready: ReplaceWithBot / TakeOverBot");
    }
    else
    {
        LogError("[WitchTarget] detour failed: TakeOverBot");
        g_hDH_TakeOverBot = null;
    }

    // CTerrorPlayer::ChangeTeam returns int, so it must not be declared as Void
    g_hDH_ChangeTeam = DHookCreateDetour(Address_Null, CallConv_THISCALL,
                                         ReturnType_Int, ThisPointer_CBaseEntity);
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

public MRESReturn Hook_ChangeTeam_Pre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (pThis <= 0 || pThis > MaxClients)
        return MRES_Ignored;

    // A nested bot join must not overwrite the departing survivor's snapshot.
    g_iChangeOldTeam[pThis] = 0;
    if (!g_cEnable.BoolValue || g_aObj.Length == 0 || hParams == null || !IsClientInGame(pThis)
        || GetClientTeam(pThis) != 2 || IsFakeClient(pThis) || hParams.Get(1) == 2)
        return MRES_Ignored;

    g_iChangeOldTeam[pThis] = 2;
    g_iChangeSnapCount = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || !IsFakeClient(i) || GetClientTeam(i) != 2)
            continue;
        if (g_iChangeSnapCount < MAXPLAYERS)
            g_iChangeSnapBot[g_iChangeSnapCount++] = i;
    }

    return MRES_Ignored;
}

public MRESReturn Hook_ChangeTeam_Post(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (!g_cEnable.BoolValue || pThis <= 0 || pThis > MaxClients || hParams == null)
        return MRES_Ignored;

    if (g_iChangeOldTeam[pThis] != 2)
        return MRES_Ignored;
    g_iChangeOldTeam[pThis] = 0;

    int list[MAX_TAKEOVER];
    int n = FindBotsBoundTo(pThis, list, MAX_TAKEOVER);

    if (n == 0)
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (!IsClientInGame(i) || !IsFakeClient(i) || GetClientTeam(i) != 2)
                continue;

            bool existed = false;
            for (int k = 0; k < g_iChangeSnapCount; k++)
                if (g_iChangeSnapBot[k] == i)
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

    for (int i = 0; i < n; i++)
        RetargetObjects(pThis, list[i]);

    WLog("ChangeTeam: player=%d team 2→%d, inheriting bot=%d", pThis, hParams.Get(1), n > 0 ? list[0] : 0);
    return MRES_Ignored;
}

public MRESReturn Hook_ReplaceWithBot_Pre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    g_iSnapCount = -1;
    if (!g_cEnable.BoolValue || g_aObj.Length == 0)
        return MRES_Ignored;

    // Snapshot: in Post use the set difference to find the newly created inheriting bot
    g_iSnapCount = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || GetClientTeam(i) != 2 || !IsFakeClient(i))
            continue;
        if (g_iSnapCount < MAXPLAYERS)
            g_iSnapBot[g_iSnapCount++] = i;
    }

    return MRES_Ignored;
}

public MRESReturn Hook_ReplaceWithBot_Post(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (g_iSnapCount < 0 || !g_cEnable.BoolValue)
        return MRES_Ignored;

    // Prefer the userid reverse lookup, then fall back to the snapshot difference
    int list[1];
    int newBot = (FindBotsBoundTo(pThis, list, 1) > 0) ? list[0] : 0;

    if (newBot <= 0)
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (!IsClientInGame(i) || GetClientTeam(i) != 2 || !IsFakeClient(i))
                continue;

            bool existed = false;
            for (int k = 0; k < g_iSnapCount; k++)
                if (g_iSnapBot[k] == i)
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

    WLog("ReplaceWithBot: player=%d → inheriting bot=%d (snapshot %d)", pThis, newBot, g_iSnapCount);

    if (newBot > 0)
        RetargetObjects(pThis, newBot);

    return MRES_Ignored;
}

public MRESReturn Hook_TakeOverBot_Pre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
    if (pThis <= 0 || pThis > MaxClients)
        return MRES_Ignored;

    g_iTakeOverCount[pThis] = 0;
    if (!g_cEnable.BoolValue || g_aObj.Length == 0)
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

    int count = g_iTakeOverCount[pThis];
    g_iTakeOverCount[pThis] = 0;
    if (!g_cEnable.BoolValue || !hReturn.Value || !IsClientInGame(pThis) || GetClientTeam(pThis) != 2)
        return MRES_Ignored;

    // After takeover: both the target bot and the bot this player was previously bound to while idle become invalid; retarget them all to the player
    for (int k = 0; k < count; k++)
        RetargetObjects(g_iTakeOverList[pThis][k], pThis);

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
 * ApplyAlias first checks whether the old entity is still a valid survivor,
 * so it will not overwrite an already-correct bot target.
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

    int newHandle = GetHandle(newEnt);
    if (newHandle == 0)
    {
        WLog("Cannot get the handle of entity %d, skipping retarget", newEnt);
        return;
    }

    int moved;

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
    if (IsClientInGame(idx) && IsFakeClient(idx) && GetClientTeam(idx) == 2)
        return;

    // An old player handle must go through the handover alias first, otherwise WitchKillIncapVictim
    // would lock onto the old player first, then immediately deregister because the target does not match.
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
// Safe zones: only hook the director's checkpoint decision when requested.
// ============================================================================
void SetCheckpointHook(bool enabled)
{
    if (enabled == (g_hDH_Checkpoint != null))
        return;

    if (!enabled)
    {
        DHookDisableDetour(g_hDH_Checkpoint, true, AllowWitchesInCheckpoints);
        delete g_hDH_Checkpoint;
        return;
    }

    GameData gd = new GameData("l4d2_witch_pursuit_manager");
    if (gd != null)
    {
        g_hDH_Checkpoint = DHookCreateFromConf(gd, "CDirector::AllowWitchesInCheckpoints");
        delete gd;
    }
    if (g_hDH_Checkpoint == null || !DHookEnableDetour(g_hDH_Checkpoint, true, AllowWitchesInCheckpoints))
    {
        delete g_hDH_Checkpoint;
        LogError("[WitchTarget] Cannot override checkpoint access, keeping the map default");
    }
}

public MRESReturn AllowWitchesInCheckpoints(DHookReturn hReturn)
{
    hReturn.Value = true;
    return MRES_Override;
}
