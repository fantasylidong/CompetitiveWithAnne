/**
 * ============================================================================
 *  [L4D2] Survivor Index Pool Manager (Survivor Set Manager)
 * ============================================================================
 *
 * Author: DeepSeek | Easy
 *
 * Single responsibility: decide "whether the engine uses the L4D1 or the L4D2 survivor index pool".
 *
 * Background:
 *   L4D1 maps by default only recognize 0-3 (Bill/Zoey/Louis/Francis),
 *   L4D2 maps recognize 0-7 (Nick/Rochelle/Coach/Ellis/Bill/Zoey/Louis/Francis).
 *   Many multiplayer plugins need to "enable L4D2 survivors on L4D1 maps", and the way to do that is to make the engine believe
 *   survivor_set = 2. This plugin pulls that concern out on its own, so any survivor plugin can work with it.
 *
 * Implementation:
 *   · Hook CTerrorGameRules::GetSurvivorSet / FastGetSurvivorSet
 *     in the Post stage, change the return value to 2 (when the switch is on and the map has finished loading)
 *   · Exposes publicly:
 *       native  L4D2_SurvivorSet_GetEffective()   // 1=L4D1 / 2=L4D2
 *       forward L4D2_OnSurvivorSetChanged(int)    // index pool changed
 *
 * Dependencies: dhooks
 * ============================================================================
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <dhooks>
#include <l4d2_survivor_set>

#define PLUGIN_VERSION "1.0.1"
#define LOG_TAG        "[SurvivorSet]"

ConVar g_cvEnable;
ConVar g_cvDebug;

Handle g_hDH_GetSurvivorSet;
Handle g_hDH_FastGetSurvivorSet;

Handle g_hSDK_GetMissionInfo;
Handle g_hSDK_KeyValues_GetInt;


bool   g_bLateLoad;
bool   g_bMapReady;    // Only enforced after OnMapStart, so that resource precaching is correct
bool   g_bEnable = true;
int    g_iMissionSet = 2;
int    g_iLastEffective = -1;

public Plugin myinfo =
{
    name        = "[L4D2] Survivor Set Manager",
    author      = "DeepSeek | Easy",
    description = "Manage the engine survivor set index pool (L4D1/L4D2) and expose lookup natives to other plugins",
    version     = PLUGIN_VERSION,
    url         = ""
};

public void OnPluginStart()
{
    g_cvEnable = CreateConVar("Identity_of_l4d2_in_l4d1_map", "1",
                              "=== Whether to enable the L4D2 survivor set on L4D1 maps (survivor_set = 2) (0: no | 1: yes) === ",
                              FCVAR_NONE, true, 0.0, true, 1.0);

    g_cvDebug  = CreateConVar("l4d2_survivor_set_manager_debug", "0",
                              "=== Debug logging (0: off | 1: on) === ", FCVAR_NONE, true, 0.0, true, 1.0);

    g_bEnable = g_cvEnable.BoolValue;
    g_cvEnable.AddChangeHook(OnEnableChanged);

    LoadEngineCalls();
    g_iMissionSet = ReadMissionSet();
    if (g_bLateLoad)
        g_bMapReady = true;
    LoadHooks();
}

public void OnPluginEnd()
{
    if (g_hDH_GetSurvivorSet != null)
        DHookDisableDetour(g_hDH_GetSurvivorSet, true, Detour_GetSurvivorSet);

    if (g_hDH_FastGetSurvivorSet != null)
        DHookDisableDetour(g_hDH_FastGetSurvivorSet, true, Detour_FastGetSurvivorSet);
}

public void OnMapEnd()
{
    g_bMapReady = false;
}

public void OnMapStart()
{
    // ★ Kept consistent with the behavior of the original All_round_survivor_identity_select:
    //   The old plugin set g_bMapStartDone to true as early as OnMapStart, so it began returning the
    //   index pool according to the switch from the map loading stage on; likewise, this takes effect starting at OnMapStart.
    //
    //   If it only took effect at OnConfigsExecuted, the engine would already have established the
    //   survivor/voice mapping according to the "native index pool" during the loading stage; when it is later forced to the L4D2 pool, the voice side still uses the old mapping,
    //   so switching back to 0 produces the symptom of "the survivor is Bill but the voice is Nick".
    g_iMissionSet = ReadMissionSet();
    g_bMapReady = true;
}

public void OnConfigsExecuted()
{
    g_bEnable = g_cvEnable.BoolValue;
    g_iMissionSet = ReadMissionSet();
    g_bMapReady = true;

    if (GetFeatureStatus(FeatureType_Native, "L4D2_SetLeast_IsAvailable") == FeatureStatus_Available)
        L4D2_SetLeast_IsAvailable();

    NotifyIfChanged();
}

void OnEnableChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    g_bEnable = g_cvEnable.BoolValue;
    NotifyIfChanged();

    // ★ Whenever Identity_of_l4d2_in_l4d1_map changes (any direction, any value),
    //   run a sm_setleast reorganization immediately:
    //     · 1 → 0: reorganize the leftover indices 4-7 from forcing an L4D1 map on the field to the L4D2 pool back to local rules
    //     · 0 → 1: reorganize the survivors assigned on the field under the old pool into the L4D2 pool rules
    if (g_cvDebug.BoolValue)
        PrintToServer("%s Identity_of_l4d2_in_l4d1_map %s → %s: running one sm_setleast reorganization",
                      LOG_TAG, oldValue, newValue);

    if (GetFeatureStatus(FeatureType_Native, "L4D2_SetLeast_Run") == FeatureStatus_Available)
        L4D2_SetLeast_Run();
}

// ============================================================================
//  Engine calls (read the mission's survivor_set as the "original value")
// ============================================================================
void LoadEngineCalls()
{
    GameData gd = new GameData("l4d2_survivor_set_manager");
    if (gd == null)
    {
        LogError("%s failed to load gamedata", LOG_TAG);
        return;
    }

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

int ReadMissionSetOrZero()
{
    if (g_hSDK_GetMissionInfo == null || g_hSDK_KeyValues_GetInt == null)
        return 0;

    Address pMission = SDKCall(g_hSDK_GetMissionInfo);
    if (pMission == Address_Null)
        return 0;

    return SDKCall(g_hSDK_KeyValues_GetInt, pMission, "survivor_set", 2);
}

int ReadMissionSet()
{
    int set = ReadMissionSetOrZero();
    return (set == 1 || set == 2) ? set : 2;
}

// ============================================================================
//  Engine survivor_set hooks
// ============================================================================
void LoadHooks()
{
    GameData gd = new GameData("l4d2_survivor_set_manager");
    if (gd == null)
        return;

    g_hDH_GetSurvivorSet = DHookCreateDetour(Address_Null, CallConv_CDECL,
                                             ReturnType_Int, ThisPointer_Ignore);
    if (g_hDH_GetSurvivorSet != null
        && DHookSetFromConf(g_hDH_GetSurvivorSet, gd, SDKConf_Signature,
                            "CTerrorGameRules::GetSurvivorSet")
        && DHookEnableDetour(g_hDH_GetSurvivorSet, true, Detour_GetSurvivorSet))
    {
        if (g_cvDebug.BoolValue)
            PrintToServer("%s hooked GetSurvivorSet", LOG_TAG);
    }
    else
    {
        LogError("%s hook failed: GetSurvivorSet", LOG_TAG);
        g_hDH_GetSurvivorSet = null;
    }

    g_hDH_FastGetSurvivorSet = DHookCreateDetour(Address_Null, CallConv_CDECL,
                                                 ReturnType_Int, ThisPointer_Ignore);
    if (g_hDH_FastGetSurvivorSet != null
        && DHookSetFromConf(g_hDH_FastGetSurvivorSet, gd, SDKConf_Signature,
                            "CTerrorGameRules::FastGetSurvivorSet")
        && DHookEnableDetour(g_hDH_FastGetSurvivorSet, true, Detour_FastGetSurvivorSet))
    {
        if (g_cvDebug.BoolValue)
            PrintToServer("%s hooked FastGetSurvivorSet", LOG_TAG);
    }
    else
    {
        LogError("%s hook failed: FastGetSurvivorSet", LOG_TAG);
        g_hDH_FastGetSurvivorSet = null;
    }

    delete gd;
}

public MRESReturn Detour_GetSurvivorSet(Handle hReturn)
{
    if (!g_bMapReady)
    {
        int liveSet = DHookGetReturn(hReturn);
        if (liveSet == 1 || liveSet == 2)
            g_iMissionSet = liveSet;
        return MRES_Ignored;
    }

    return HandleSurvivorSet(hReturn);
}

public MRESReturn Detour_FastGetSurvivorSet(Handle hReturn)
{
    if (!g_bMapReady)
    {
        int liveSet = ReadMissionSetOrZero();
        if (liveSet == 1 || liveSet == 2)
        {
            g_iMissionSet = liveSet;
            DHookSetReturn(hReturn, liveSet);
            return MRES_Supercede;
        }
        return MRES_Ignored;
    }

    return HandleSurvivorSet(hReturn);
}

MRESReturn HandleSurvivorSet(Handle hReturn)
{
    // ★ Decompilation finding (2243):
    //   CTerrorGameRules::FastGetSurvivorSet writes the result of the first call into the static variable
    //   s_iSurvivorSet, and from then on **always returns the cached value directly**:
    //
    //       mov eax, ds:s_iSurvivorSet
    //       test eax, eax
    //       jnz  short ret
    //       call GetSurvivorSet
    //       mov  ds:s_iSurvivorSet, eax
    //   ret: retn
    //
    //   So "return MRES_Ignored when disabled" is not viable:
    //   once the cache has been written as 2 while the L4D2 pool is forced, even after GetSurvivorSet has returned to 1,
    //   FastGetSurvivorSet still returns 2 — the survivor indices are 0-3,
    //   yet voice/decisions are all handled as L4D2 survivors (the Bill slot emits Nick's voice).
    //
    //   Fix: the Post hooks of both functions **always** explicitly override the return value:
    //     on → 2
    //     off → the original value from the map's mission (L4D1 map=1)
    //   That way, no matter what is in the engine cache, every caller gets the correct value.
    int set = (g_bEnable && g_bMapReady) ? 2 : g_iMissionSet;

    DHookSetReturn(hReturn, set);
    return MRES_Supercede;
}

// ============================================================================
//  Public interface
// ============================================================================
/**
 * The survivor index set the engine is actually using right now
 *
 * When the switch is off, returns the original value from the map's mission; when on (and the map is ready), forces it to 2.
 */
public int Native_GetEffective(Handle plugin, int numParams)
{
    // ★ Defensive: plugin load order is not fixed, this may be called before this plugin's OnPluginStart
    if (g_cvEnable != null && g_bEnable && g_bMapReady)
        return 2;

    return (g_iMissionSet == 1) ? 1 : 2;
}

void NotifyIfChanged()
{
    int set = (g_bEnable && g_bMapReady) ? 2 : ((g_iMissionSet == 1) ? 1 : 2);

    if (g_cvDebug.BoolValue)
        PrintToServer("%s index pool=%s (switch=%d map ready=%d)",
                      LOG_TAG, (set == 1) ? "L4D1" : "L4D2",
                      g_cvEnable.BoolValue, g_bMapReady);

    if (set == g_iLastEffective)
        return;

    g_iLastEffective = set;

    Call_StartForward(GetForwardHandle());
    Call_PushCell(set);
    Call_Finish();
}

Handle g_hForward = null;

Handle GetForwardHandle()
{
    if (g_hForward == null)
        g_hForward = CreateGlobalForward("L4D2_OnSurvivorSetChanged", ET_Ignore, Param_Cell);

    return g_hForward;
}

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax)
{
    g_bLateLoad = late;
    CreateNative("L4D2_SurvivorSet_GetEffective", Native_GetEffective);
    // Allow sequential `sm plugins load` (Confogl) before l4d2_survivor_identity_setleast loads.
    MarkNativeAsOptional("L4D2_SetLeast_Run");
    MarkNativeAsOptional("L4D2_SetLeast_IsAvailable");
    RegPluginLibrary("l4d2_survivor_set_manager");
    return APLRes_Success;
}
