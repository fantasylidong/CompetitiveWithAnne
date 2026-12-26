/**
 * ============================================================================
 *  [L4D2] Arrange the Survivor Characters on the Field
 * ============================================================================
 *
 * Author: DeepSeek
 *
 * A single-function plugin extracted from All_round_survivor_identity_select.
 * Provides:
 *   Command sm_setleast (admin) — reassign all survivors to the character with the "fewest current duplicates"
 *
 * Soft dependency on l4d2_survivor_set_manager:
 *   · When Identity_of_l4d2_in_l4d1_map is detected, additionally register
 *       l4d2_survivor_identity_setleast_l4d1_home
 *     used for "when an L4D1 map's character pool has been changed to L4D2, let the L4D1 characters appear first".
 *   · When that cvar is not detected (manager not loaded), keep the original assignment rules.
 *
 * Environment rules (same as the old version):
 *   Environment 1  L4D2 map                    → indices prioritized 0,1,2,3,4,5,6,7 (0-7 cyclic)
 *   Environment 2  L4D1 map (pool unmodified)  → indices prioritized 7,6,5,4,3,2,1,0 (four L4D1 characters cyclic)
 *   Environment 3  L4D1 map (pool changed to L4D2) → indices prioritized 0,1,2,3,4,5,6,7 (0-7 cyclic)
 *
 * When manager exists, switch=1, l4d1_home=1 and the map is originally an L4D1 map:
 *   → index priority order changes to 4,5,6,7,0,1,2,3 (L4D1 characters Bill/Zoey/Francis/Louis appear first)
 * ============================================================================
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <l4d2_survivor_set>

#define PLUGIN_VERSION "1.0.0"
#define CHAR_COUNT     8

#define NICK           0
#define ROCHELLE       1
#define COACH          2
#define ELLIS          3
#define BILL           4
#define ZOEY           5
#define FRANCIS        6
#define LOUIS          7

static const char g_sSurNames[CHAR_COUNT][] = {
    "Nick", "Rochelle", "Coach", "Ellis",
    "Bill", "Zoey", "Francis", "Louis"
};

static const char g_sSurModels[CHAR_COUNT][] = {
    "models/survivors/survivor_gambler.mdl",
    "models/survivors/survivor_producer.mdl",
    "models/survivors/survivor_coach.mdl",
    "models/survivors/survivor_mechanic.mdl",
    "models/survivors/survivor_namvet.mdl",
    "models/survivors/survivor_teenangst.mdl",
    "models/survivors/survivor_biker.mdl",
    "models/survivors/survivor_manager.mdl"
};

// Currently used character index priority order
int    g_iOrder[CHAR_COUNT]    = { 0, 1, 2, 3, 4, 5, 6, 7 };

// Index pool (mission survivor_set)
Handle g_hSDK_GetMissionInfo   = null;
Handle g_hSDK_KeyValues_GetInt = null;
int    g_iMissionSet           = 2;

// manager detection
bool   g_bHasManager           = false;
ConVar g_cvPoolEnable          = null;    // Identity_of_l4d2_in_l4d1_map
ConVar g_cvDebug               = null;    // debug log switch
ConVar g_cvL4D1Home            = null;    // l4d2_survivor_identity_setleast_l4d1_home

// Suppress bot rename notifications
bool   g_bBlockUserMsg         = false;

public Plugin myinfo =
{
    name        = "[L4D2] Survivor Identity Setleast",
    author      = "DeepSeek | Easy",
    description = "Organize survivor characters to minimize duplicate characters",
    version     = PLUGIN_VERSION,
    url         = ""
};

public void OnPluginStart()
{
    g_cvDebug = CreateConVar("l4d2_survivor_identity_setleast_debug", "0",
                             "=== Whether to output debug logs (0: No | 1: Yes) === ", FCVAR_NONE, true, 0.0, true, 1.0);

    RegAdminCmd("sm_setleast", Cmd_SetLeast, ADMFLAG_ROOT, "Reorganize all survivor characters to minimize duplicates");

    LoadGamedata();

    HookUserMessage(GetUserMessageId("SayText2"), umSayText2, true);
}

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax)
{
    CreateNative("L4D2_SetLeast_Run", Native_RunSetLeast);
    CreateNative("L4D2_SetLeast_IsAvailable", Native_IsAvailable);
    return APLRes_Success;
}

public any Native_RunSetLeast(Handle plugin, int numParams)
{
    ExecuteSetLeast();
    return 0;
}

public any Native_IsAvailable(Handle plugin, int numParams)
{
    return 1;
}

public void OnConfigsExecuted()
{
    // ★ Hard dependency on l4d2_survivor_set_manager:
    //   the native is resolved at the load stage; if it is missing, this plugin will not load;
    //   it is used once here, and the current index pool is printed for confirmation.
    if (g_cvDebug.BoolValue)
    {
        PrintToServer("[SetLeast] l4d2_survivor_set_manager is ready (current index pool=%d)",
                      L4D2_SurvivorSet_GetEffective());
    }

    DetectManager();
    RefreshOrder();
}

public void OnMapStart()
{
    for (int i = 0; i < CHAR_COUNT; i++)
        PrecacheModel(g_sSurModels[i], true);

    ReadMissionSet();
    RefreshOrder();
}

// ============================================================================
//  manager detection / index pool
// ============================================================================
void DetectManager()
{
    if (g_bHasManager)
        return;

    g_cvPoolEnable = FindConVar("Identity_of_l4d2_in_l4d1_map");
    g_bHasManager  = (g_cvPoolEnable != null);

    if (!g_bHasManager)
        return;

    g_cvPoolEnable.AddChangeHook(OnOrderCvarChanged);

    if (g_cvL4D1Home == null)
    {
        g_cvL4D1Home = CreateConVar("l4d2_survivor_identity_setleast_l4d1_home", "1",
                                    "=== When an L4D1 map's character pool has been changed to L4D2, should L4D1 characters take priority when arranging characters? (0: No | 1: Yes) === \n=== Requires l4d2_survivor_set_manager. Configure this carefully; see the cvar registration in the source! === ",
                                    FCVAR_NONE, true, 0.0, true, 1.0);
        // On the client the map is still L4D1, so L4D1 characters whose index becomes 4-7 will not be shown in the client's Tab bar (indices 4-7 were originally reserved for the DLC1 defender team, and they are blocked from occupying the client's Tab display).
        // Also, on L4D1 maps the client's arm model can only be an L4D1 character's model, because only the server changed how characters are read and the client is unaware of it. These are client-side limitations that a server plugin cannot solve.
        // Some third-party map scripts also use the character index as a criterion; for example Contra gives skills to players with indices 0-3, so if the server changed how characters are read, skills meant for L4D1 characters would go to L4D2 characters;
        // So be careful with the l4d2_survivor_identity_setleast_l4d1_home cvar! If you care about the presentation experience and do not want L4D2 characters to take over the L4D1 characters' home turf on an L4D1 map, you can set l4d2_survivor_identity_setleast_l4d1_home to 1 on official maps; in all other cases, setting it to 0 is not recommended!
        g_cvL4D1Home.AddChangeHook(OnOrderCvarChanged);
    }
}

void OnOrderCvarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    RefreshOrder();
}

int EffectiveSet()
{
    if (g_bHasManager && g_cvPoolEnable != null && g_cvPoolEnable.BoolValue)
        return 2;

    return (g_iMissionSet == 1) ? 1 : 2;
}

void RefreshOrder()
{
    ReadMissionSet();

    // L4D1 pool changed to L4D2 + l4d1_home enabled + map originally L4D1 → L4D1 characters take priority
    bool home = (g_bHasManager
                 && g_cvPoolEnable != null && g_cvPoolEnable.BoolValue
                 && g_cvL4D1Home != null && g_cvL4D1Home.BoolValue
                 && g_iMissionSet == 1);

    if (home)
    {
        int order[CHAR_COUNT] = { 4, 5, 6, 7, 0, 1, 2, 3 };
        for (int i = 0; i < CHAR_COUNT; i++)
            g_iOrder[i] = order[i];

        return;
    }

    if (EffectiveSet() == 1)
    {
        // L4D1 map (character pool unmodified): the engine only recognizes 0-3 (Bill/Zoey/Louis/Francis)
        // display indices 4=Bill, 5=Zoey, 7=Louis, 6=Francis;
        // order them by the engine's 0→3 sequence: 4,5,7,6 (cycle through these 4 when there are fewer than 8)
        static const int l4d1Order[CHAR_COUNT] = { 4, 5, 7, 6, 4, 5, 7, 6 };
        for (int i = 0; i < CHAR_COUNT; i++)
            g_iOrder[i] = l4d1Order[i];
    }
    else
    {
        // Old-version behavior: L4D2 map / L4D1 map with the pool changed to L4D2, increment from 0
        for (int i = 0; i < CHAR_COUNT; i++)
            g_iOrder[i] = i;
    }
}

void LoadGamedata()
{
    GameData gd = new GameData("l4d2_survivor_identity_setleast");
    if (gd == null)
    {
        LogError("[SetLeast] Failed to load gamedata/l4d2_survivor_identity_setleast.txt");
        return;
    }

    StartPrepSDKCall(SDKCall_Static);
    if (PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CTerrorGameRules::GetMissionInfo"))
    {
        PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
        g_hSDK_GetMissionInfo = EndPrepSDKCall();
    }
    else
    {
        LogError("[SetLeast] Signature not found: CTerrorGameRules::GetMissionInfo");
    }

    StartPrepSDKCall(SDKCall_Raw);
    if (PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "KeyValues::GetInt"))
    {
        PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
        PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
        PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
        g_hSDK_KeyValues_GetInt = EndPrepSDKCall();
    }
    else
    {
        LogError("[SetLeast] Signature not found: KeyValues::GetInt");
    }

    delete gd;
}

int ReadMissionSet()
{
    if (g_hSDK_GetMissionInfo == null || g_hSDK_KeyValues_GetInt == null)
    {
        g_iMissionSet = 2;
        return g_iMissionSet;
    }

    Address pMission = SDKCall(g_hSDK_GetMissionInfo);
    g_iMissionSet    = (pMission != Address_Null)
                         ? SDKCall(g_hSDK_KeyValues_GetInt, pMission, "survivor_set", 2)
                         : 2;

    return g_iMissionSet;
}

// ============================================================================
//  Fewest-duplicate character assignment
// ============================================================================
Action Cmd_SetLeast(int client, int args)
{
    ExecuteSetLeast();
    return Plugin_Handled;
}

void ExecuteSetLeast()
{
    // ★ Recompute the order from the current cvar/map state on every execution,
    //   so that changing a cvar at runtime does not keep using the old cyclic order.
    RefreshOrder();

    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && IsClientInKickQueue(i))
            continue;

        if (IsClientInGame(i) && GetClientTeam(i) == 2)
            SetLeastCharacter(i);
    }
}

void SetLeastCharacter(int client)
{
    switch (GetLeastCharacter(client))
    {
        case 0: SetCharacterInfo(client, NICK, NICK);
        case 1: SetCharacterInfo(client, ROCHELLE, ROCHELLE);
        case 2: SetCharacterInfo(client, COACH, COACH);
        case 3: SetCharacterInfo(client, ELLIS, ELLIS);
        case 4: SetCharacterInfo(client, BILL, BILL);
        case 5: SetCharacterInfo(client, ZOEY, ZOEY);
        case 6: SetCharacterInfo(client, FRANCIS, FRANCIS);
        case 7: SetCharacterInfo(client, LOUIS, LOUIS);
    }
}

/**
 * Compute the index of the character currently used the fewest times
 */
int GetLeastCharacter(int client)
{
    int  least[CHAR_COUNT];
    char model[128];

    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == client || !IsClientInGame(i) || IsClientInKickQueue(i) || GetClientTeam(i) != 2)
            continue;

        GetClientModel(i, model, sizeof(model));

        int idx = ModelToIndex(model);
        if (idx >= 0)
            least[idx]++;
    }

    int buf      = g_iOrder[0];
    int tempChar = least[buf];

    for (int i = 1; i < CHAR_COUNT; i++)
    {
        int idx = g_iOrder[i];
        if (least[idx] < tempChar)
        {
            tempChar = least[idx];
            buf      = idx;
        }
    }

    return buf;
}

int ModelToIndex(const char[] model)
{
    for (int i = 0; i < CHAR_COUNT; i++)
    {
        if (strcmp(model, g_sSurModels[i], false) == 0)
            return i;
    }

    return -1;
}

// ============================================================================
//  The following are helper functions extracted verbatim from All_round_survivor_identity_select
// ============================================================================
void SetCharacterInfo(int client, int character, int modelIndex)
{
    // ★ Fallback: return immediately if any caller passes an invalid index, avoiding an exception from GetClientTeam(0)
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return;

    // If the engine currently uses the L4D1 index pool, the L4D2 index needs to be converted to the L4D1 internal index
    if (EffectiveSet() == 1)
        character = ConvertToInternalCharacter(character);

    if (modelIndex < 0 || modelIndex >= sizeof(g_sSurModels))
        return;

    switch (GetClientTeam(client))
    {
        case 1:    // Idle spectator
        {
            int iBot = iGetBotOfIdlePlayer(client);
            if (iBot != 0)
            {
                SetEntProp(iBot, Prop_Send, "m_survivorCharacter", character, 2);
                if (!IsModelPrecached(g_sSurModels[modelIndex]))
                    PrecacheModel(g_sSurModels[modelIndex], true);
                SetEntityModel(iBot, g_sSurModels[modelIndex]);
                ReEquipWeapons(iBot);
            }
        }
        case 2:    // Survivor
        {
            SetEntProp(client, Prop_Send, "m_survivorCharacter", character, 2);
            if (!IsModelPrecached(g_sSurModels[modelIndex]))
                PrecacheModel(g_sSurModels[modelIndex], true);
            SetEntityModel(client, g_sSurModels[modelIndex]);

            if (IsFakeClient(client))
            {
                g_bBlockUserMsg = true;
                SetClientInfo(client, "name", g_sSurNames[modelIndex]);
                g_bBlockUserMsg = false;
            }
            ReEquipWeapons(client);
        }
    }
}
int iGetBotOfIdlePlayer(int client)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && IsFakeClient(i) && GetClientTeam(i) == 2 && IsClientIdle(i) == client)
            return i;
    }
    return 0;
}
int IsClientIdle(int client)
{
    if (!HasEntProp(client, Prop_Send, "m_humanSpectatorUserID")) return 0;
    return GetClientOfUserId(GetEntProp(client, Prop_Send, "m_humanSpectatorUserID"));
}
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
void ReEquipWeapons(int client)
{
    if (!IsPlayerAlive(client)) return;

    int weapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
    if (weapon <= MaxClients) return;

    char active[32];
    GetEntityClassname(weapon, active, sizeof active);

    char cls[32];
    for (int i; i <= 1; i++)
    {
        weapon = GetPlayerWeaponSlot(client, i);
        if (weapon <= MaxClients) continue;

        switch (i)
        {
            case 0:    // Primary weapon
            {
                GetEntityClassname(weapon, cls, sizeof cls);
                int clip1       = GetEntProp(weapon, Prop_Send, "m_iClip1");
                int ammo        = GetOrSetPlayerAmmo(client, weapon);
                int upgrade     = GetEntProp(weapon, Prop_Send, "m_upgradeBitVec");
                int upgradeAmmo = GetEntProp(weapon, Prop_Send, "m_nUpgradedPrimaryAmmoLoaded");
                int weaponSkin  = GetEntProp(weapon, Prop_Send, "m_nSkin");

                RemovePlayerSlot(client, weapon);
                GivePlayerItem(client, cls);

                weapon = GetPlayerWeaponSlot(client, 0);
                if (weapon > MaxClients)
                {
                    DataPack hPack = new DataPack();
                    RequestFrame(SetWeaponClip1, hPack);
                    hPack.WriteCell(EntIndexToEntRef(weapon));
                    hPack.WriteCell(clip1);
                    GetOrSetPlayerAmmo(client, weapon, ammo);

                    if (upgrade > 0) SetEntProp(weapon, Prop_Send, "m_upgradeBitVec", upgrade);
                    if (upgradeAmmo > 0) SetEntProp(weapon, Prop_Send, "m_nUpgradedPrimaryAmmoLoaded", upgradeAmmo);
                    if (weaponSkin > 0) SetEntProp(weapon, Prop_Send, "m_nSkin", weaponSkin);
                }
            }
            case 1:    // Secondary weapon
            {
                int  clip1 = -1;
                int  weaponSkin;
                bool dualWielding;

                GetEntityClassname(weapon, cls, sizeof cls);
                if (strcmp(cls, "weapon_melee") == 0)
                {
                    GetEntPropString(weapon, Prop_Data, "m_strMapSetScriptName", cls, sizeof cls);
                    if (cls[0] == '\0')
                    {
                        char ModelName[128];
                        GetEntPropString(weapon, Prop_Data, "m_ModelName", ModelName, sizeof ModelName);
                        if (strcmp(ModelName, "models/weapons/melee/v_tonfa.mdl") == 0)
                            strcopy(cls, sizeof cls, "tonfa");
                    }
                }
                else
                {
                    if (strncmp(cls, "weapon_pistol", 13) == 0 || strcmp(cls, "weapon_chainsaw") == 0)
                        clip1 = GetEntProp(weapon, Prop_Send, "m_iClip1");
                    dualWielding = strcmp(cls, "weapon_pistol") == 0 && GetEntProp(weapon, Prop_Send, "m_isDualWielding");
                }

                weaponSkin = GetEntProp(weapon, Prop_Send, "m_nSkin");
                RemovePlayerSlot(client, weapon);

                switch (dualWielding)
                {
                    case true:
                    {
                        GivePlayerItem(client, "weapon_pistol");
                        GivePlayerItem(client, "weapon_pistol");
                    }
                    case false:
                        GivePlayerItem(client, cls);
                }

                weapon = GetPlayerWeaponSlot(client, 1);
                if (weapon > MaxClients)
                {
                    if (clip1 != -1)
                    {
                        DataPack hPack = new DataPack();
                        RequestFrame(SetWeaponClip1, hPack);
                        hPack.WriteCell(EntIndexToEntRef(weapon));
                        hPack.WriteCell(clip1);
                    }
                    if (weaponSkin > 0) SetEntProp(weapon, Prop_Send, "m_nSkin", weaponSkin);
                }
            }
        }
    }

    FakeClientCommand(client, "use %s", active);
}
void SetWeaponClip1(DataPack hPack)
{
    hPack.Reset();
    int weapon = EntRefToEntIndex(hPack.ReadCell());
    int clip1  = hPack.ReadCell();
    if (IsValidEntity(weapon))
        SetEntProp(weapon, Prop_Send, "m_iClip1", clip1);
    delete hPack;
}
int GetOrSetPlayerAmmo(int client, int weapon, int ammo = -1)
{
    int m_iPrimaryAmmoType = GetEntProp(weapon, Prop_Send, "m_iPrimaryAmmoType");
    if (m_iPrimaryAmmoType != -1)
    {
        if (ammo != -1)
            SetEntProp(client, Prop_Send, "m_iAmmo", ammo, _, m_iPrimaryAmmoType);
        else
            return GetEntProp(client, Prop_Send, "m_iAmmo", _, m_iPrimaryAmmoType);
    }
    return 0;
}
void RemovePlayerSlot(int client, int weapon)
{
    RemovePlayerItem(client, weapon);
    RemoveEntity(weapon);
}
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
