/**
 * [L4D2] Fix Mixed Characters
 *
 * Based on Forgetest's l4d2_fix_character_mixed 1.7.1.
 * Camera multi-viewer state machine adapted from DeepSeek | Easy's
 * l4d2_survivor_slot_mirror 1.2.18 (camera handling only).
 *
 * Original plugin version 1.7.1 (unchanged); co-developed by
 * Forgetest | DeepSeek | Easy.
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <dhooks>
#include <sdktools>

#define DEBUG 0
#define PLUGIN_VERSION "1.7.1"

public Plugin myinfo = 
{
	name = "[L4D2] Fix Mixed Characters",
	author = "Forgetest | DeepSeek | Easy",
	description = "Prioritize character searching (Team 4 bots) for 8+ survivors and mirror one camera to multiple survivors.",
	version = PLUGIN_VERSION,
	url = "",
}

static const char g_sSurvivorModels[][] = {
	"models/survivors/survivor_gambler.mdl",
	"models/survivors/survivor_producer.mdl",
	"models/survivors/survivor_coach.mdl",
	"models/survivors/survivor_mechanic.mdl",
	"models/survivors/survivor_namvet.mdl",
	"models/survivors/survivor_teenangst.mdl",
	"models/survivors/survivor_biker.mdl",
	"models/survivors/survivor_manager.mdl"
};

#define MAX_CHARACTERS 8
static const char g_sCharacterNames[MAX_CHARACTERS][] = {
	"Nick",
	"Rochelle",
	"Coach",
	"Ellis",
	"Bill",
	"Zoey",
	"Francis",
	"Louis",
};

Handle g_call_GetMissionInfo;
Handle g_call_KeyValues_GetInt;
int g_iOrigSurvivorSet = 0;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "Plugin supports only L4D2");
		return APLRes_SilentFailure;
	}
	return APLRes_Success;
}

static void EnableDetourOrFail(GameData gd, const char[] name, DHookCallback preCb, DHookCallback postCb = INVALID_FUNCTION)
{
	DynamicDetour hDetour = DynamicDetour.FromConf(gd, name);
	if (hDetour == null)
		SetFailState("Failed to setup detour \"%s\"", name);
	if (preCb != INVALID_FUNCTION && !hDetour.Enable(Hook_Pre, preCb))
		SetFailState("Failed to enable pre detour \"%s\"", name);
	if (postCb != INVALID_FUNCTION && !hDetour.Enable(Hook_Post, postCb))
		SetFailState("Failed to enable post detour \"%s\"", name);
	delete hDetour;
}

public void OnPluginStart()
{
	GameData gd = new GameData("l4d2_fix_character_mixed");
	if (gd == null)
		SetFailState("Missing gamedata \"l4d2_fix_character_mixed\"");

	StartPrepSDKCall(SDKCall_Static);
	if (!PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CTerrorGameRules::GetMissionInfo"))
		SetFailState("Failed to find signature \"CTerrorGameRules::GetMissionInfo\"");
	PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
	g_call_GetMissionInfo = EndPrepSDKCall();
	if (g_call_GetMissionInfo == null)
		SetFailState("Failed to create SDKCall \"CTerrorGameRules::GetMissionInfo\"");

	StartPrepSDKCall(SDKCall_Raw);
	if (!PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "KeyValues::GetInt"))
		SetFailState("Failed to find signature \"KeyValues::GetInt\"");
	PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
	PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
	PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
	g_call_KeyValues_GetInt = EndPrepSDKCall();
	if (g_call_KeyValues_GetInt == null)
		SetFailState("Failed to create SDKCall \"KeyValues::GetInt\"");

	EnableDetourOrFail(gd, "l4d2_fix_character_mixed::CL4D1SurvivorSpawn::InputSpawnSurvivor", DTR_InputSpawnSurvivor, DTR_InputSpawnSurvivor_Post);
	EnableDetourOrFail(gd, "l4d2_fix_character_mixed::CTerrorPlayer::GetPlayerByCharacter", DTR_GetPlayerByCharacter);
	EnableDetourOrFail(gd, "l4d2_fix_character_mixed::CTerrorPlayer::GetCharacterDisplayName", DTR_GetCharacterDisplayName);
	EnableDetourOrFail(gd, "l4d2_fix_character_mixed::CGlobalEntityList::FindEntityByName", DTR_FindEntityByName);
	EnableDetourOrFail(gd, "l4d2_fix_character_mixed::CDirector::OnForceSurvivorPositions", DTR_OnForceSurvivorPositions, DTR_OnForceSurvivorPositions_Post);
	delete gd;

	Camera_OnPluginStart();
}

public void OnMapStart()
{
	Camera_ResetState();
}

public void OnMapEnd()
{
	g_iOrigSurvivorSet = 0;
	Camera_ResetState();
}

public void OnPluginEnd()
{
	Camera_OnPluginEnd();
}

int GetMissionSurvivorSet()
{
	if (g_iOrigSurvivorSet == 0)
	{
		Address pKV = SDKCall(g_call_GetMissionInfo);
		if (pKV != Address_Null)
		{
			g_iOrigSurvivorSet = SDKCall(g_call_KeyValues_GetInt, pKV, "survivor_set", 2);
			DebugMsg("> Read mission survivor set (L4D%d)", g_iOrigSurvivorSet);
		}
	}
	return g_iOrigSurvivorSet;
}

int GetPlayerSurvivorCharacter(int client)
{
	return GetEntProp(client, Prop_Send, "m_survivorCharacter");
}

MRESReturn DTR_FindEntityByName(DHookReturn hReturn, DHookParam hParams)
{
	if (hParams.IsNull(2))
		return MRES_Ignored;
	
	char name[16];
	hParams.GetString(2, name, sizeof(name));

	if (name[0] != '!')
		return MRES_Ignored;
	
	int testCharacter = GetCharacterFromName(name[1]);
	if (testCharacter == -1)
		return MRES_Ignored;
	
	int start = 1;
	if (!hParams.IsNull(1))
		start = hParams.Get(1) + 1;
	
	if (testCharacter >= 4 && GetMissionSurvivorSet() == 2)
	{
		// Special care when looking for a L4D1 character on L4D2 maps
		for (int i = start; i <= MaxClients; ++i)
		{
			// Hand in only Team 4 bots
			if (IsClientInGame(i)
			 && GetClientTeam(i) == 4
			 && IsFakeClient(i)
			 && GetPlayerSurvivorCharacter(i) == testCharacter)
			{
				DebugMsg("\x05> (start from #%d) Returning team 4 BOT (#%d [%N]) matching (%s)", start, i, i, g_sCharacterNames[testCharacter]);
				hReturn.Value = i;
				return MRES_Supercede;
			}
		}
	}
	else
	{
		// General lookup for any character
		for (int i = start; i <= MaxClients; ++i)
		{
			if (IsClientInGame(i)
			 && GetClientTeam(i) == 2
			 && (GetPlayerSurvivorCharacter(i) == testCharacter || GetPlayerSurvivorCharacter(i) == ConvertCharacter(testCharacter)))
			{
				DebugMsg("\x05> (start from #%d) Returning team 2 player (#%d [%N]) serial-matching (%s)", start, i, i, g_sCharacterNames[testCharacter]);
				hReturn.Value = i;
				return MRES_Supercede;
			}
		}
	}

	DebugMsg("\x04> (start from #%d) Found nobody matching (%s)", start, g_sCharacterNames[testCharacter]);
	hReturn.Value = -1;
	return MRES_Supercede;
}

bool g_bSpawnSurvivor = false;
MRESReturn DTR_InputSpawnSurvivor(int entity, DHookParam hParams)
{
	DebugMsg("\x04>> InputSpawnSurvivor");
	g_bSpawnSurvivor = true;
	return MRES_Ignored;
}

MRESReturn DTR_InputSpawnSurvivor_Post(int entity, DHookParam hParams)
{
	DebugMsg("\x05<< InputSpawnSurvivor");
	g_bSpawnSurvivor = false;
	return MRES_Ignored;
}

MRESReturn DTR_GetPlayerByCharacter(DHookReturn hReturn, DHookParam hParams)
{
	// Fix "info_l4d1_survivor_spawn" unable to spawn Team 4 bots
	if (g_bSpawnSurvivor && GetMissionSurvivorSet() == 2)
	{
		int character = hParams.Get(1);
		DebugMsg("\x04GetPlayerByCharacter (%d)", character);
		
		if (character < 0 || character >= 8)
			return MRES_Ignored;

		for (int i = 1; i <= MaxClients; ++i)
		{
			if (IsClientInGame(i)
			&& GetClientTeam(i) == 4
			&& IsFakeClient(i)
			&& GetPlayerSurvivorCharacter(i) == character)
			{
				DebugMsg("\x05> Returning team 4 BOT [%N]", i);
				hReturn.Value = i;
				return MRES_Supercede;
			}
		}

		hReturn.Value = -1;
		return MRES_Supercede;
	}

	return MRES_Ignored;
}

bool g_bForceSurvivorPositions = false;
MRESReturn DTR_OnForceSurvivorPositions(int client, DHookParam hParams)
{
	DebugMsg("\x04>> ForceSurvivorPositions");
	g_bForceSurvivorPositions = true;
	Camera_OnForceSurvivorPositionsPre();
	return MRES_Ignored;
}

MRESReturn DTR_OnForceSurvivorPositions_Post(int client, DHookParam hParams)
{
	DebugMsg("\x05<< ForceSurvivorPositions");
	g_bForceSurvivorPositions = false;
	return MRES_Ignored;
}

MRESReturn DTR_GetCharacterDisplayName(int client, DHookReturn hReturn)
{
	// Workaround character's display name so intro cutscenes can work on non-main characters
	if (g_bForceSurvivorPositions && GetClientTeam(client) == 2)
	{
		int character = GetPlayerSurvivorCharacter(client);
		if (character < 0 || character >= MAX_CHARACTERS)
			character = GetCharacterFromModel(client);
		
		if (character < 0 || character >= MAX_CHARACTERS)
			character = 4; // Assume he's bill

		if ((GetMissionSurvivorSet() == 1 && character < 4) || (GetMissionSurvivorSet() == 2 && character >= 4))
			character = ConvertCharacter(character);

		DebugMsg("\x04GetCharacterDisplayName (%N) (%d / %d) [%s]", client, character, GetPlayerSurvivorCharacter(client), g_sCharacterNames[character]);
		hReturn.SetString(g_sCharacterNames[character]);
		return MRES_Supercede;
	}

	return MRES_Ignored;
}

stock int GetCharacterFromModel(int client)
{
	char model[PLATFORM_MAX_PATH];
	GetEntPropString(client, Prop_Data, "m_ModelName", model, sizeof(model));
	
	for (int i = 0; i < sizeof(g_sSurvivorModels); i++)
	{
		if (!strcmp(model, g_sSurvivorModels[i]))
			return i;
	}

	return -1;
}

stock int GetCharacterFromName(const char[] name)
{
	for (int i = 0; i < sizeof(g_sCharacterNames); i++)
	{
		if (!strcmp(name, g_sCharacterNames[i], false))
			return i;
	}

	return -1;
}

int ConvertCharacter(int character)
{
	switch (character)
	{
		case 0: return 4;
		case 1: return 5;
		case 2: return 7;
		case 3: return 6;
		case 4: return 0;
		case 5: return 1;
		case 6: return 3;
		case 7: return 2;
	}
	return character;
}

void DebugMsg(const char[] format, any ...)
{
#if DEBUG
	char buffer[512];
	VFormat(buffer, sizeof(buffer), format, 2);
	PrintToConsoleAll("%s", buffer);
	PrintToServer("%s", buffer);
	LogMessage("%s", buffer);
#else
	#pragma unused format
#endif
}


// ============================================================================
//  Camera multi-viewer extension
//
//  Ported from l4d2_survivor_slot_mirror's camera state machine:
//    · Intro: one point_viewcontrol_survivor shared by multiple survivors on
//      the same info_survivor_position (both L4D1 and L4D2 map generations).
//    · Non-intro: !role camera with owner/guest pair on map-generation roles.
//
//  Base character-search/display-name behavior remains Forgetest's
//  l4d2_fix_character_mixed. The slot mirror's selector/teleport/position
//  mirroring is intentionally NOT ported.
// ============================================================================

#define LOG_TAG                 "[FixMixedCam]"
#define CAMERA_MIRROR_MAX       4096
#define INTRO_CAMERA_SLOTS      16
#define INTRO_CAMERA_MAX_EXTRAS 16
#define INTRO_CAM_DUMMY_TARGET  "__fixmixed_cam_view__"
#define CAMERA_INTRO_WINDOW     5.0

ConVar g_cCameraEnable;
ConVar g_cCameraDebug;

Handle g_hDH_CameraInputEnable;
Handle g_hDH_CameraDisable;
Handle g_hDH_SetViewEntity;

Handle g_hSDK_SetViewEntity;
Handle g_hSDK_EnableControl;
Handle g_hSDK_ShowViewModel;
Address g_addrSetViewEntity;
bool g_bWindowsBuild;

int  g_iCameraForExtra[MAXPLAYERS + 1];

int  g_iCameraPendingRole[CAMERA_MIRROR_MAX];
int  g_iRevCamRole[CAMERA_MIRROR_MAX];
int  g_iRevCamOwner[CAMERA_MIRROR_MAX];
int  g_iRevCamGuest[CAMERA_MIRROR_MAX];
int  g_iRevCamActivator[CAMERA_MIRROR_MAX];
bool g_bRevCamPendingCleanup[CAMERA_MIRROR_MAX];
bool g_bRevCamPromoted[CAMERA_MIRROR_MAX];

int  g_iIntroCamEntity[INTRO_CAMERA_SLOTS];
int  g_iIntroKnownCam[INTRO_CAMERA_SLOTS];
int  g_iIntroKnownCamCount;
int  g_iIntroCamOriginal[INTRO_CAMERA_SLOTS];
int  g_iIntroCamRole[INTRO_CAMERA_SLOTS];
int  g_iIntroCamPosition[INTRO_CAMERA_SLOTS];
int  g_iIntroCamExtras[INTRO_CAMERA_SLOTS][INTRO_CAMERA_MAX_EXTRAS];
int  g_iIntroCamExtraCount[INTRO_CAMERA_SLOTS];
bool g_bIntroCamPending[INTRO_CAMERA_SLOTS];
bool g_bIntroCamPendingCleanup[INTRO_CAMERA_SLOTS];
bool g_bIntroCamScheduled;
bool g_bIntroCamCleanupScheduled;

bool g_bIntroActive;
bool g_bIntroFinishFallbackScheduled;
int  g_iIntroEndSeq;
int  g_iIntroLockCamera[MAXPLAYERS + 1];
float g_fIntroCameraWindow;

bool g_bCameraEnableGuard;
bool g_bCameraCleanup;
bool g_bCameraPendingScheduled;
bool g_bRevCamCleanupScheduled;

static const char g_sCameraCharacterNames[MAX_CHARACTERS][] = {
    "Nick",
    "Rochelle",
    "Coach",
    "Ellis",
    "Bill",
    "Zoey",
    "Francis",
    "Louis",
};

// ============================================================================
//  Setup / lifecycle
// ============================================================================

void Camera_OnPluginStart()
{
    g_cCameraEnable = CreateConVar("l4d2_fix_mixed_camera_enable", "1",
        "=== Multi-survivor camera (0: off | 1: on) === ",
        FCVAR_NONE, true, 0.0, true, 1.0);
    g_cCameraDebug = CreateConVar("l4d2_fix_mixed_camera_debug", "0",
        "=== Camera debug logging (0: off | 1: on) === ",
        FCVAR_NONE, true, 0.0, true, 1.0);

    Camera_ResetState();

    GameData hGd = new GameData("l4d2_fix_character_mixed");
    if (hGd == null)
    {
        LogError("%s failed to load gamedata; camera extension disabled", LOG_TAG);
        return;
    }

    g_addrSetViewEntity = hGd.GetMemSig("CBasePlayer::SetViewEntity");
    if (g_addrSetViewEntity != Address_Null)
    {
        int prologue    = view_as<int>(g_addrSetViewEntity);
        g_bWindowsBuild = (LoadFromAddress(view_as<Address>(prologue), NumberType_Int8) == 0x55
                           && LoadFromAddress(view_as<Address>(prologue + 1), NumberType_Int8) == 0x8B
                           && LoadFromAddress(view_as<Address>(prologue + 2), NumberType_Int8) == 0xEC);
    }

    StartPrepSDKCall(SDKCall_Raw);
    if (PrepSDKCall_SetFromConf(hGd, SDKConf_Signature, "CBasePlayer::SetViewEntity"))
    {
        PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
        g_hSDK_SetViewEntity = EndPrepSDKCall();
    }

    StartPrepSDKCall(SDKCall_Raw);
    if (PrepSDKCall_SetFromConf(hGd, SDKConf_Signature, "CBasePlayer::EnableControl"))
    {
        PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
        g_hSDK_EnableControl = EndPrepSDKCall();
    }

    if (!g_bWindowsBuild)
    {
        StartPrepSDKCall(SDKCall_Raw);
        if (PrepSDKCall_SetFromConf(hGd, SDKConf_Signature, "CBasePlayer::ShowViewModel"))
        {
            PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
            g_hSDK_ShowViewModel = EndPrepSDKCall();
        }
    }

    // CSurvivorCamera::InputEnable(inputdata_t &)
    g_hDH_CameraInputEnable = DHookCreateDetour(Address_Null, CallConv_THISCALL,
                                                ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_CameraInputEnable == null
        || !DHookSetFromConf(g_hDH_CameraInputEnable, hGd, SDKConf_Signature,
                             "CSurvivorCamera::InputEnable"))
    {
        LogError("%s missing signature: CSurvivorCamera::InputEnable", LOG_TAG);
        g_hDH_CameraInputEnable = null;
    }
    else
    {
        DHookAddParam(g_hDH_CameraInputEnable, HookParamType_ObjectPtr);
        if (!DHookEnableDetour(g_hDH_CameraInputEnable, false, Hook_CameraInputEnable_Pre))
        {
            LogError("%s failed to enable CSurvivorCamera::InputEnable pre-hook", LOG_TAG);
            g_hDH_CameraInputEnable = null;
        }
    }

    // CSurvivorCamera::Disable()
    g_hDH_CameraDisable = DHookCreateDetour(Address_Null, CallConv_THISCALL,
                                            ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_CameraDisable == null
        || !DHookSetFromConf(g_hDH_CameraDisable, hGd, SDKConf_Signature,
                             "CSurvivorCamera::Disable"))
    {
        LogError("%s missing signature: CSurvivorCamera::Disable", LOG_TAG);
        g_hDH_CameraDisable = null;
    }
    else if (!DHookEnableDetour(g_hDH_CameraDisable, true, Hook_CameraDisable_Post))
    {
        LogError("%s failed to enable CSurvivorCamera::Disable post-hook", LOG_TAG);
        g_hDH_CameraDisable = null;
    }

    // CBasePlayer::SetViewEntity(CBaseEntity *)
    g_hDH_SetViewEntity = DHookCreateDetour(Address_Null, CallConv_THISCALL,
                                            ReturnType_Void, ThisPointer_CBaseEntity);
    if (g_hDH_SetViewEntity == null
        || !DHookSetFromConf(g_hDH_SetViewEntity, hGd, SDKConf_Signature,
                             "CBasePlayer::SetViewEntity"))
    {
        LogError("%s missing signature: CBasePlayer::SetViewEntity", LOG_TAG);
        g_hDH_SetViewEntity = null;
    }
    else
    {
        DHookAddParam(g_hDH_SetViewEntity, HookParamType_CBaseEntity);
        if (!DHookEnableDetour(g_hDH_SetViewEntity, false, Hook_SetViewEntity_Pre))
        {
            LogError("%s failed to enable CBasePlayer::SetViewEntity pre-hook", LOG_TAG);
            g_hDH_SetViewEntity = null;
        }
    }

    delete hGd;

    if (g_cCameraDebug.BoolValue)
        PrintToServer("%s camera extension loaded (enable=%d)", LOG_TAG, g_cCameraEnable.BoolValue);
}

void Camera_OnPluginEnd()
{
    CleanupAllIntroCamerasAndUnlock();
    for (int camera = 1; camera < CAMERA_MIRROR_MAX; camera++)
    {
        if (g_iRevCamRole[camera] >= 0 || g_bRevCamPendingCleanup[camera])
            CleanupReverseCameraViewers(camera);
    }

    if (g_hDH_CameraInputEnable != null)
        DHookDisableDetour(g_hDH_CameraInputEnable, false, Hook_CameraInputEnable_Pre);
    if (g_hDH_CameraDisable != null)
        DHookDisableDetour(g_hDH_CameraDisable, true, Hook_CameraDisable_Post);
    if (g_hDH_SetViewEntity != null)
        DHookDisableDetour(g_hDH_SetViewEntity, false, Hook_SetViewEntity_Pre);
}

void Camera_ResetState()
{
    for (int i = 0; i < CAMERA_MIRROR_MAX; i++)
    {
        g_iCameraPendingRole[i]    = -1;
        g_iRevCamRole[i]           = -1;
        g_iRevCamOwner[i]          = 0;
        g_iRevCamGuest[i]          = 0;
        g_iRevCamActivator[i]      = 0;
        g_bRevCamPendingCleanup[i] = false;
        g_bRevCamPromoted[i]       = false;
    }
    for (int i = 0; i < INTRO_CAMERA_SLOTS; i++)
    {
        g_iIntroCamEntity[i]         = 0;
        g_iIntroKnownCam[i]          = 0;
        g_iIntroCamOriginal[i]       = 0;
        g_iIntroCamRole[i]           = -1;
        g_iIntroCamPosition[i]       = -1;
        g_iIntroCamExtraCount[i]     = 0;
        g_bIntroCamPending[i]        = false;
        g_bIntroCamPendingCleanup[i] = false;
        for (int j = 0; j < INTRO_CAMERA_MAX_EXTRAS; j++)
            g_iIntroCamExtras[i][j] = 0;
    }
    g_iIntroKnownCamCount = 0;

    for (int i = 0; i <= MaxClients; i++)
    {
        g_iCameraForExtra[i]  = 0;
        g_iIntroLockCamera[i] = 0;
    }

    g_bCameraEnableGuard            = false;
    g_bCameraCleanup                = false;
    g_bCameraPendingScheduled       = false;
    g_bRevCamCleanupScheduled       = false;
    g_bIntroCamScheduled            = false;
    g_bIntroCamCleanupScheduled     = false;
    g_bIntroActive                  = false;
    g_bIntroFinishFallbackScheduled = false;
    g_fIntroCameraWindow            = 0.0;
    g_iIntroEndSeq++;
}

void Camera_OnForceSurvivorPositionsPre()
{
    if (!g_cCameraEnable.BoolValue)
        return;

    g_bIntroActive                  = true;
    g_fIntroCameraWindow            = GetGameTime() + CAMERA_INTRO_WINDOW;
    g_bIntroFinishFallbackScheduled = false;
    g_iIntroEndSeq++;
    g_iIntroKnownCamCount           = 0;

    CreateTimer(30.0, Timer_IntroWatchdog, g_iIntroEndSeq, TIMER_REPEAT);
}

void Camera_OnFinishIntro()
{
    g_bIntroActive       = false;
    g_fIntroCameraWindow = 0.0;

    if (!g_bIntroFinishFallbackScheduled)
    {
        g_bIntroFinishFallbackScheduled = true;
        CreateTimer(0.35, Timer_IntroFinishFallback, g_iIntroEndSeq);
    }

    if (g_cCameraDebug.BoolValue)
        PrintToServer("%s OnFinishIntro received: marking intro end", LOG_TAG);
}

void Camera_OnReleaseSurvivorPositions()
{
    g_bIntroActive       = false;
    g_fIntroCameraWindow = 0.0;

    int cleaned = CleanupAllIntroCamerasAndUnlock();
    if (!g_bIntroFinishFallbackScheduled)
    {
        g_bIntroFinishFallbackScheduled = true;
        CreateTimer(0.35, Timer_IntroFinishFallback, g_iIntroEndSeq);
    }

    if (g_cCameraDebug.BoolValue && cleaned > 0)
        PrintToServer("%s OnReleaseSurvivorPositions received: restored %d viewers", LOG_TAG, cleaned);
}

public Action Timer_IntroFinishFallback(Handle timer, any seq)
{
    g_bIntroFinishFallbackScheduled = false;
    if (seq != g_iIntroEndSeq)
        return Plugin_Stop;

    int cleaned = CleanupAllIntroCamerasAndUnlock();
    if (g_cCameraDebug.BoolValue && cleaned > 0)
        PrintToServer("%s intro-end fallback cleanup: restored %d viewers", LOG_TAG, cleaned);
    return Plugin_Stop;
}

public Action Timer_IntroWatchdog(Handle timer, any seq)
{
    if (seq != g_iIntroEndSeq || !g_bIntroActive)
        return Plugin_Stop;

    bool anyCamera = false;
    for (int slot = 0; slot < INTRO_CAMERA_SLOTS; slot++)
    {
        if (g_iIntroCamEntity[slot] > 0)
        {
            anyCamera = true;
            break;
        }
    }

    if (!anyCamera)
    {
        g_bIntroActive       = false;
        g_fIntroCameraWindow = 0.0;
        return Plugin_Stop;
    }

    bool anyViewing = false;
    for (int i = 1; i <= MaxClients && !anyViewing; i++)
    {
        if (!IsClientInGame(i))
            continue;
        int view = GetPlayerViewEntity(i);
        if (view <= 0)
            continue;
        for (int slot = 0; slot < INTRO_CAMERA_SLOTS; slot++)
        {
            if (g_iIntroCamEntity[slot] == view)
            {
                anyViewing = true;
                break;
            }
        }
    }
    if (!anyViewing)
    {
        CleanupAllIntroCamerasAndUnlock();
        g_bIntroActive       = false;
        g_fIntroCameraWindow = 0.0;
        if (g_cCameraDebug.BoolValue)
            PrintToServer("%s intro camera watchdog: no viewers, cleaned up", LOG_TAG);
        return Plugin_Stop;
    }

    return Plugin_Continue;
}

// ============================================================================
//  Small helpers
// ============================================================================

bool IsSurvivorClient(int client)
{
    return (client >= 1 && client <= MaxClients
            && IsClientInGame(client) && GetClientTeam(client) == 2);
}

bool IsAliveSurvivorClient(int client)
{
    return (IsSurvivorClient(client) && IsPlayerAlive(client));
}

/**
 * Character name resolution: besides the base plugin's standard names, also
 * accepts common map selector / SurvivorName model aliases (gambler / namvet / ...).
 */
int GetCameraCharacterFromName(const char[] name)
{
    int character = GetCharacterFromName(name);
    if (character >= 0)
        return character;

    if (StrEqual(name, "gambler", false))
        return 0;
    if (StrEqual(name, "producer", false))
        return 1;
    if (StrEqual(name, "mechanic", false))
        return 3;
    if (StrEqual(name, "namvet", false))
        return 4;
    if (StrEqual(name, "teengirl", false))
        return 5;
    if (StrEqual(name, "biker", false))
        return 6;
    if (StrEqual(name, "manager", false))
        return 7;

    return -1;
}

int GetEffectiveCharacter(int client)
{
    int character = GetPlayerSurvivorCharacter(client);
    if (character >= 0 && character < MAX_CHARACTERS)
        return character;

    character = GetCharacterFromModel(client);
    if (character >= 0 && character < MAX_CHARACTERS)
        return character;

    return -1;
}

bool IsMapGenerationRole(int role)
{
    if (role < 0 || role >= MAX_CHARACTERS)
        return false;

    int set = GetMissionSurvivorSet();
    if (set == 1)
        return (role >= 4 && role <= 7);
    if (set == 2)
        return (role >= 0 && role <= 3);
    return false;
}

int GetMappedRole(int client)
{
    int character = GetEffectiveCharacter(client);
    if (character < 0)
        return -1;

    int set = GetMissionSurvivorSet();
    if (set == 1 && character < 4)
        return ConvertCharacter(character);
    if (set == 2 && character >= 4)
        return ConvertCharacter(character);
    return character;
}

int FindTeam2ByCharacter(int character, bool aliveOnly, int exclude = 0)
{
    if (character < 0 || character >= MAX_CHARACTERS)
        return 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == exclude || !IsClientInGame(i) || GetClientTeam(i) != 2)
            continue;
        if (aliveOnly && !IsPlayerAlive(i))
            continue;
        if (GetEffectiveCharacter(i) == character)
            return i;
    }
    return 0;
}

int FindTeam2ByMappedRole(int role, int exclude = 0)
{
    if (role < 0 || role >= MAX_CHARACTERS)
        return 0;

    int bot = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == exclude || !IsAliveSurvivorClient(i))
            continue;
        if (GetMappedRole(i) != role)
            continue;
        if (!IsFakeClient(i))
            return i;
        if (bot == 0)
            bot = i;
    }
    return bot;
}

bool IsCameraFeatureEnabled()
{
    return (g_cCameraEnable != null && g_cCameraEnable.BoolValue);
}

int GetPlayerViewEntity(int client)
{
    if (HasEntProp(client, Prop_Send, "m_hViewEntity"))
        return GetEntPropEnt(client, Prop_Send, "m_hViewEntity");
    if (HasEntProp(client, Prop_Data, "m_hViewEntity"))
        return GetEntPropEnt(client, Prop_Data, "m_hViewEntity");
    return -1;
}

/**
 * Returns the info_survivor_position currently locking this player during
 * ForceSurvivorPositions. m_positionEntity is a SendProp on CTerrorPlayer;
 * falls back to a parent entity if unavailable.
 */
int GetPlayerPositionEntity(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client))
        return -1;

    int ent = -1;
    if (HasEntProp(client, Prop_Send, "m_positionEntity"))
        ent = GetEntPropEnt(client, Prop_Send, "m_positionEntity");
    if ((ent <= 0 || ent > 0xFFFF) && HasEntProp(client, Prop_Data, "m_positionEntity"))
        ent = GetEntPropEnt(client, Prop_Data, "m_positionEntity");
    if ((ent <= 0 || ent > 0xFFFF) && HasEntProp(client, Prop_Data, "m_pParent"))
    {
        int parent = GetEntPropEnt(client, Prop_Data, "m_pParent");
        if (parent > 0 && parent <= 0xFFFF)
        {
            char parentClass[64];
            if (GetEntityClassname(parent, parentClass, sizeof(parentClass))
                && strcmp(parentClass, "info_survivor_position") == 0)
            {
                ent = parent;
            }
        }
    }
    if ((ent <= 0 || ent > 0xFFFF) && HasEntProp(client, Prop_Send, "m_pParent"))
    {
        int parent = GetEntPropEnt(client, Prop_Send, "m_pParent");
        if (parent > 0 && parent <= 0xFFFF)
        {
            char parentClass[64];
            if (GetEntityClassname(parent, parentClass, sizeof(parentClass))
                && strcmp(parentClass, "info_survivor_position") == 0)
            {
                ent = parent;
            }
        }
    }

    if (ent <= 0 || ent > 0xFFFF || !IsValidEntity(ent))
        return -1;

    char classname[64];
    if (!GetEntityClassname(ent, classname, sizeof(classname))
        || strcmp(classname, "info_survivor_position") != 0)
    {
        return -1;
    }
    return ent;
}

int GetRoleFromPositionEntity(int pos)
{
    if (pos <= 0 || pos > 0xFFFF || !IsValidEntity(pos))
        return -1;

    char name[64];
    name[0] = '\0';
    if (HasEntProp(pos, Prop_Data, "m_iszSurvivorName"))
        GetEntPropString(pos, Prop_Data, "m_iszSurvivorName", name, sizeof(name));
    else if (HasEntProp(pos, Prop_Data, "m_survivorName"))
        GetEntPropString(pos, Prop_Data, "m_survivorName", name, sizeof(name));
    else if (HasEntProp(pos, Prop_Data, "m_SurvivorName"))
        GetEntPropString(pos, Prop_Data, "m_SurvivorName", name, sizeof(name));

    if (name[0] == '\0')
        return -1;
    return GetCameraCharacterFromName(name);
}

int CollectPositionExtras(int pos, int target, int extras[INTRO_CAMERA_MAX_EXTRAS])
{
    int count = 0;
    if (pos <= 0 || pos > 0xFFFF)
        return 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == target || !IsAliveSurvivorClient(i))
            continue;
        if (GetPlayerPositionEntity(i) != pos)
            continue;
        if (count < INTRO_CAMERA_MAX_EXTRAS)
            extras[count++] = i;
    }
    return count;
}

/**
 * Splits seed's "same-position group" into the camera target and extra viewers:
 *   - prefer the same position (m_positionEntity);
 *   - fall back to mapped-role grouping when no position exists;
 *   - prefer a human player as the camera target so the player gets the view.
 */
void SelectIntroGroup(int seed, int pos, int role, int &original, int extras[INTRO_CAMERA_MAX_EXTRAS], int &extraCount)
{
    int members[INTRO_CAMERA_MAX_EXTRAS + 1];
    int memberCount = 0;

    if (seed > 0)
        members[memberCount++] = seed;

    if (pos > 0)
    {
        for (int i = 1; i <= MaxClients && memberCount < sizeof(members); i++)
        {
            if (i == seed || !IsAliveSurvivorClient(i))
                continue;
            if (GetPlayerPositionEntity(i) == pos)
                members[memberCount++] = i;
        }
    }
    else if (role >= 0)
    {
        for (int i = 1; i <= MaxClients && memberCount < sizeof(members); i++)
        {
            if (i == seed || !IsAliveSurvivorClient(i))
                continue;
            if (GetMappedRole(i) == role)
                members[memberCount++] = i;
        }
    }

    original  = 0;
    extraCount = 0;
    if (memberCount <= 0)
        return;

    original = members[0];
    if (IsFakeClient(original))
    {
        for (int i = 1; i < memberCount; i++)
        {
            if (!IsFakeClient(members[i]))
            {
                original = members[i];
                break;
            }
        }
    }

    for (int i = 0; i < memberCount; i++)
    {
        if (members[i] == original)
            continue;
        if (extraCount < INTRO_CAMERA_MAX_EXTRAS)
            extras[extraCount++] = members[i];
    }
}

// ============================================================================
//  Intro camera helpers
// ============================================================================

int FindIntroCamSlot(int camera)
{
    if (camera <= 0)
        return -1;
    for (int i = 0; i < INTRO_CAMERA_SLOTS; i++)
    {
        if (g_iIntroCamEntity[i] == camera)
            return i;
    }
    return -1;
}

int FindFreeIntroCamSlot()
{
    for (int i = 0; i < INTRO_CAMERA_SLOTS; i++)
    {
        if (g_iIntroCamEntity[i] == 0)
            return i;
    }
    return -1;
}

void ClearIntroCamSlot(int slot)
{
    if (slot < 0 || slot >= INTRO_CAMERA_SLOTS)
        return;

    g_iIntroCamEntity[slot]         = 0;
    g_iIntroCamOriginal[slot]       = 0;
    g_iIntroCamRole[slot]           = -1;
    g_iIntroCamPosition[slot]       = -1;
    g_iIntroCamExtraCount[slot]     = 0;
    g_bIntroCamPending[slot]        = false;
    g_bIntroCamPendingCleanup[slot] = false;
    for (int i = 0; i < INTRO_CAMERA_MAX_EXTRAS; i++)
        g_iIntroCamExtras[slot][i] = 0;
}

/**
 * When the camera switch is turned off, removes only plugin-added extra viewers
 * and unlocks them, preserving the map's current camera target (same semantics
 * as slot mirror's Relinquish* helpers).
 */
void RelinquishIntroCameraSlot(int slot)
{
    if (slot < 0 || slot >= INTRO_CAMERA_SLOTS)
        return;

    int camera = g_iIntroCamEntity[slot];
    if (camera > 0)
    {
        int original = g_iIntroCamOriginal[slot];
        for (int i = 1; i <= MaxClients; i++)
        {
            if (!IsClientInGame(i))
            {
                if (g_iCameraForExtra[i] == camera)
                    g_iCameraForExtra[i] = 0;
                continue;
            }
            if (i == original)
                continue;

            bool viewing = (GetPlayerViewEntity(i) == camera);
            bool paired  = (g_iCameraForExtra[i] == camera);
            if (!viewing && !paired)
                continue;

            if (paired)
                g_iCameraForExtra[i] = 0;
            if (viewing)
            {
                g_bCameraCleanup = true;
                ForceResetPlayerCameraView(i);
                g_bCameraCleanup = false;
            }
        }
        for (int i = 1; i <= MaxClients; i++)
        {
            if (g_iCameraForExtra[i] == camera)
                g_iCameraForExtra[i] = 0;
        }
        UnlockIntroLocksForCamera(camera);
    }
    ClearIntroCamSlot(slot);
}

void AddIntroKnownCamera(int camera)
{
    for (int i = 0; i < g_iIntroKnownCamCount; i++)
    {
        if (g_iIntroKnownCam[i] == camera)
            return;
    }
    if (g_iIntroKnownCamCount < INTRO_CAMERA_SLOTS)
        g_iIntroKnownCam[g_iIntroKnownCamCount++] = camera;
}

void RemoveIntroKnownCamera(int camera)
{
    for (int i = 0; i < g_iIntroKnownCamCount; i++)
    {
        if (g_iIntroKnownCam[i] == camera)
            g_iIntroKnownCam[i] = 0;
    }
}

void SetClientIntroLock(int client, bool locked, int camera)
{
    if (client < 1 || client > MaxClients)
        return;

    if (!locked)
    {
        if (g_iIntroLockCamera[client] == 0)
            return;
        g_iIntroLockCamera[client] = 0;
        if (IsClientInGame(client) && IsPlayerAlive(client) && GetClientTeam(client) == 2
            && g_hSDK_EnableControl != null)
        {
            Address addr = GetEntityAddress(client);
            if (addr != Address_Null)
                SDKCall(g_hSDK_EnableControl, addr, 1);
        }
        return;
    }

    if (g_hSDK_EnableControl == null || !IsAliveSurvivorClient(client))
        return;

    Address addr = GetEntityAddress(client);
    if (addr == Address_Null)
        return;
    SDKCall(g_hSDK_EnableControl, addr, 0);
    g_iIntroLockCamera[client] = camera;
}

void UnlockIntroLocksForCamera(int camera)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_iIntroLockCamera[i] == camera)
            SetClientIntroLock(i, false, camera);
    }
}

void UnlockAllIntroLocks()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_iIntroLockCamera[i] != 0)
            SetClientIntroLock(i, false, g_iIntroLockCamera[i]);
    }
}

int CleanupIntroCameraViewers(int camera, bool unlockLocks)
{
    if (camera <= 0 || camera >= CAMERA_MIRROR_MAX)
        return 0;

    int resolved = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i))
        {
            if (g_iCameraForExtra[i] == camera)
                g_iCameraForExtra[i] = 0;
            g_iIntroLockCamera[i] = 0;
            continue;
        }

        bool viewing = (GetPlayerViewEntity(i) == camera);
        bool paired  = (g_iCameraForExtra[i] == camera);
        if (!viewing && !paired)
            continue;

        resolved++;
        if (paired)
            g_iCameraForExtra[i] = 0;
        if (viewing)
        {
            g_bCameraCleanup = true;
            ForceResetPlayerCameraView(i);
            g_bCameraCleanup = false;
        }
    }

    int slot = FindIntroCamSlot(camera);
    if (slot >= 0)
        ClearIntroCamSlot(slot);
    if (unlockLocks)
        UnlockIntroLocksForCamera(camera);
    if (g_iRevCamRole[camera] >= 0 || g_bRevCamPendingCleanup[camera])
        CleanupReverseCameraViewers(camera);
    return resolved;
}

int CleanupAllIntroCamerasAndUnlock()
{
    int cleaned = 0;
    int handled[INTRO_CAMERA_SLOTS];
    int handledCount = 0;

    for (int slot = 0; slot < INTRO_CAMERA_SLOTS; slot++)
    {
        int camera = g_iIntroCamEntity[slot];
        if (camera <= 0)
            continue;
        cleaned += CleanupIntroCameraViewers(camera, false);
        if (handledCount < INTRO_CAMERA_SLOTS)
            handled[handledCount++] = camera;
    }

    for (int i = 0; i < g_iIntroKnownCamCount; i++)
    {
        int camera = g_iIntroKnownCam[i];
        if (camera <= 0)
            continue;
        bool alreadyHandled = false;
        for (int j = 0; j < handledCount; j++)
        {
            if (handled[j] == camera)
            {
                alreadyHandled = true;
                break;
            }
        }
        if (!alreadyHandled)
            cleaned += CleanupIntroCameraViewers(camera, false);
    }

    UnlockAllIntroLocks();
    MaybeClearIntroActive();
    return cleaned;
}

void MaybeClearIntroActive()
{
    if (!g_bIntroActive)
        return;

    for (int slot = 0; slot < INTRO_CAMERA_SLOTS; slot++)
    {
        if (g_iIntroCamEntity[slot] > 0)
            return;
    }

    g_bIntroActive       = false;
    g_fIntroCameraWindow = 0.0;
}

int FindPromotableIntroExtra(int slot, int excludeClient)
{
    if (slot < 0 || slot >= INTRO_CAMERA_SLOTS)
        return 0;

    int fallback = 0;
    for (int i = 0; i < g_iIntroCamExtraCount[slot]; i++)
    {
        int extra = g_iIntroCamExtras[slot][i];
        if (extra <= 0 || extra == excludeClient || !IsAliveSurvivorClient(extra))
            continue;
        if (!IsFakeClient(extra))
            return extra;
        if (fallback == 0)
            fallback = extra;
    }
    return fallback;
}

void InternalEnableCameraForClient(int camera, int client)
{
    if (!IsValidEntity(camera) || !IsAliveSurvivorClient(client))
        return;
    bool previousGuard   = g_bCameraEnableGuard;
    g_bCameraEnableGuard = true;
    SetVariantString(INTRO_CAM_DUMMY_TARGET);
    AcceptEntityInput(camera, "Enable", client, 0);
    g_bCameraEnableGuard = previousGuard;
}

bool PromoteIntroCameraOwner(int slot, int newOwner)
{
    if (slot < 0 || slot >= INTRO_CAMERA_SLOTS)
        return false;
    int camera = g_iIntroCamEntity[slot];
    if (!IsValidEntity(camera) || !IsAliveSurvivorClient(newOwner))
        return false;

    int oldOwner = g_iIntroCamOriginal[slot];
    if (oldOwner > 0 && oldOwner <= MaxClients)
    {
        g_bCameraCleanup = true;
        ForceResetPlayerCameraView(oldOwner);
        g_bCameraCleanup = false;
    }

    InternalEnableCameraForClient(camera, newOwner);
    g_iIntroCamOriginal[slot] = newOwner;
    if (g_iCameraForExtra[newOwner] == camera)
        g_iCameraForExtra[newOwner] = 0;
    for (int i = 0; i < g_iIntroCamExtraCount[slot]; i++)
    {
        if (g_iIntroCamExtras[slot][i] == newOwner)
            g_iIntroCamExtras[slot][i] = 0;
    }
    g_bIntroCamPendingCleanup[slot] = false;
    g_bIntroCamPending[slot]        = true;
    if (g_bIntroActive)
        SetClientIntroLock(newOwner, true, camera);

    if (!g_bIntroCamScheduled)
    {
        g_bIntroCamScheduled = true;
        RequestFrame(Frame_ApplyIntroCameraMirror);
    }
    return true;
}

void EndIntroCameraSafely(int slot)
{
    if (slot < 0 || slot >= INTRO_CAMERA_SLOTS)
        return;
    int camera = g_iIntroCamEntity[slot];
    if (camera <= 0)
        return;

    CleanupIntroCameraViewers(camera, true);
    if (IsValidEntity(camera))
        AcceptEntityInput(camera, "Disable");
}

// ============================================================================
//  Input string / activator helpers for CSurvivorCamera::InputEnable
// ============================================================================

bool GetCameraInputString(DHookParam hParams, char[] buffer, int maxlen)
{
    if (hParams == null || maxlen < 2)
        return false;

    int type   = DHookGetParamObjectPtrVar(hParams, 1, 24, ObjectValueType_Int);
    int strPtr = DHookGetParamObjectPtrVar(hParams, 1, 8, ObjectValueType_Int);
    if (type != 2 || strPtr == 0)
        return false;

    Address p = view_as<Address>(strPtr);
    for (int i = 0; i < maxlen - 1; i++)
    {
        int c     = LoadFromAddress(p + view_as<Address>(i), NumberType_Int8);
        buffer[i] = c;
        if (c == 0)
            return i > 0;
    }
    buffer[maxlen - 1] = '\0';
    return true;
}

int ResolveInputActivatorClient(DHookParam hParams)
{
    if (hParams == null)
        return 0;

    int rawPtr = DHookGetParamObjectPtrVar(hParams, 1, 0, ObjectValueType_Int);
    if (rawPtr != 0)
    {
        Address addr = view_as<Address>(rawPtr);
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsClientInGame(i) && GetEntityAddress(i) != Address_Null
                && GetEntityAddress(i) == addr)
                return i;
        }
    }

    int client = DHookGetParamObjectPtrVar(hParams, 1, 0, ObjectValueType_CBaseEntityPtr);
    if (client >= 1 && client <= MaxClients && IsClientInGame(client))
        return client;

    return 0;
}

// ============================================================================
//  Intro camera scheduling / handoff / apply
// ============================================================================

bool TryScheduleIntroCameraMirror(int camera, DHookParam hParams)
{
    if (!IsCameraFeatureEnabled() || !g_bIntroActive || hParams == null)
        return false;
    if (g_fIntroCameraWindow <= 0.0 || GetGameTime() > g_fIntroCameraWindow)
        return false;
    if (!IsValidEntity(camera))
        return false;

    char classname[64];
    GetEdictClassname(camera, classname, sizeof(classname));
    if (strcmp(classname, "point_viewcontrol_survivor") != 0)
        return false;

    char target[64];
    bool haveTarget     = GetCameraInputString(hParams, target, sizeof(target));
    bool selectorTarget = (haveTarget && target[0] == '!');
    if (haveTarget && target[0] != '\0' && !selectorTarget)
        return false;

    int activator = ResolveInputActivatorClient(hParams);
    int role      = -1;
    int seed      = 0;

    if (selectorTarget)
    {
        role = GetCameraCharacterFromName(target[1]);
        if (role < 0 || !IsMapGenerationRole(role))
            return false;

        if (IsAliveSurvivorClient(activator) && GetMappedRole(activator) == role)
            seed = activator;
        if (seed == 0)
            seed = FindTeam2ByMappedRole(role);
        if (seed == 0)
            return false;
    }
    else
    {
        if (!IsAliveSurvivorClient(activator))
            return false;

        seed = activator;
        int pos0    = GetPlayerPositionEntity(seed);
        int posRole = (pos0 > 0) ? GetRoleFromPositionEntity(pos0) : -1;
        if (posRole >= 0)
            role = posRole;
        else
            role = GetMappedRole(seed);

        if (role < 0 || !IsMapGenerationRole(role))
            return false;
    }

    int pos = GetPlayerPositionEntity(seed);
    if (pos > 0)
    {
        int posRole = GetRoleFromPositionEntity(pos);
        if (posRole >= 0)
        {
            if (!IsMapGenerationRole(posRole))
                return false;
            role = posRole;
        }
    }

    int original   = 0;
    int extras[INTRO_CAMERA_MAX_EXTRAS];
    int extraCount = 0;
    SelectIntroGroup(seed, pos, role, original, extras, extraCount);
    if (original <= 0 || extraCount <= 0)
    {
        if (g_cCameraDebug.BoolValue)
            PrintToServer("%s Intro camera has no extra viewers on the same position: camera=%d role=%s(%d) pos=%d target=%d",
                          LOG_TAG, camera, (role >= 0) ? g_sCameraCharacterNames[role] : "?", role, pos, original);
        return false;
    }

    int slot = FindIntroCamSlot(camera);
    if (g_iRevCamRole[camera] >= 0 || g_bRevCamPendingCleanup[camera])
        CleanupReverseCameraViewers(camera);
    if (slot >= 0)
        CleanupIntroCameraViewers(camera, true);
    else
        slot = FindFreeIntroCamSlot();
    if (slot < 0)
    {
        if (g_cCameraDebug.BoolValue)
            PrintToServer("%s intro camera slot pool full, skipping camera=%d", LOG_TAG, camera);
        return false;
    }

    g_iIntroCamEntity[slot]     = camera;
    g_iIntroCamOriginal[slot]   = original;
    g_iIntroCamRole[slot]       = role;
    g_iIntroCamPosition[slot]   = pos;
    g_iIntroCamExtraCount[slot] = extraCount;
    for (int i = 0; i < INTRO_CAMERA_MAX_EXTRAS; i++)
        g_iIntroCamExtras[slot][i] = (i < extraCount) ? extras[i] : 0;
    g_bIntroCamPending[slot] = true;
    AddIntroKnownCamera(camera);

    if (!g_bIntroCamScheduled)
    {
        g_bIntroCamScheduled = true;
        RequestFrame(Frame_ApplyIntroCameraMirror);
    }

    if (g_cCameraDebug.BoolValue)
    {
        PrintToServer("%s Intro camera mirror queued: camera=%d role=%s(%d) pos=%d target=%s=%d extras=%d",
                      LOG_TAG, camera,
                      (role >= 0) ? g_sCameraCharacterNames[role] : "?", role, pos,
                      IsFakeClient(original) ? "bot" : "player", original, extraCount);
    }
    return true;
}

bool HandleIntroCameraHandoff(int camera, DHookParam hParams)
{
    if (!IsCameraFeatureEnabled() || hParams == null)
        return false;

    int slot = FindIntroCamSlot(camera);
    if (slot < 0)
        return false;

    if (!g_bIntroActive)
    {
        g_bIntroCamPendingCleanup[slot] = false;
        CleanupIntroCameraViewers(camera, true);
        return true;
    }

    if (!g_bIntroCamPendingCleanup[slot])
        return false;

    g_bIntroCamPendingCleanup[slot] = false;

    int oldTarget = g_iIntroCamOriginal[slot];
    int role      = g_iIntroCamRole[slot];
    int slotPos   = g_iIntroCamPosition[slot];

    bool oldOwnerStays = false;
    if (IsAliveSurvivorClient(oldTarget))
    {
        if (slotPos > 0)
            oldOwnerStays = (GetPlayerPositionEntity(oldTarget) == slotPos);
        else
            oldOwnerStays = true;
    }

    char target[64];
    bool haveTarget     = GetCameraInputString(hParams, target, sizeof(target));
    bool selectorTarget = (haveTarget && target[0] == '!');
    int activator       = ResolveInputActivatorClient(hParams);

    int newTarget = 0;
    if (selectorTarget)
    {
        int selectorRole = GetCameraCharacterFromName(target[1]);
        if (selectorRole >= 0 && IsMapGenerationRole(selectorRole))
            role = selectorRole;

        if (role >= 0 && role < MAX_CHARACTERS)
            newTarget = FindTeam2ByMappedRole(role);
    }
    else if (IsAliveSurvivorClient(activator))
    {
        newTarget = activator;
    }

    if (newTarget == 0 && IsAliveSurvivorClient(oldTarget))
        newTarget = oldTarget;

    if (newTarget == 0 && role >= 0 && role < MAX_CHARACTERS)
        newTarget = FindTeam2ByMappedRole(role);

    if (oldOwnerStays)
        newTarget = oldTarget;

    if (newTarget <= 0)
    {
        CleanupIntroCameraViewers(camera, true);
        if (g_cCameraDebug.BoolValue)
            PrintToServer("%s Intro camera handoff failed; pair cancelled: camera=%d", LOG_TAG, camera);
        return true;
    }

    int newPos = GetPlayerPositionEntity(newTarget);
    if (slotPos <= 0 && newPos > 0)
        slotPos = newPos;
    if (slotPos > 0)
    {
        int posRole = GetRoleFromPositionEntity(slotPos);
        if (posRole >= 0 && IsMapGenerationRole(posRole))
            role = posRole;
    }

    if (g_iCameraForExtra[newTarget] == camera)
        g_iCameraForExtra[newTarget] = 0;

    int extras[INTRO_CAMERA_MAX_EXTRAS];
    int extraCount = 0;
    if (slotPos > 0)
    {
        extraCount = CollectPositionExtras(slotPos, newTarget, extras);
    }
    else if (role >= 0 && role < MAX_CHARACTERS)
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (i == newTarget || !IsAliveSurvivorClient(i))
                continue;
            if (GetMappedRole(i) != role)
                continue;
            if (extraCount < INTRO_CAMERA_MAX_EXTRAS)
                extras[extraCount++] = i;
        }
    }
    else
    {
        int oldCount = g_iIntroCamExtraCount[slot];
        for (int i = 0; i < oldCount; i++)
        {
            int extra = g_iIntroCamExtras[slot][i];
            if (extra <= 0 || extra == newTarget || !IsAliveSurvivorClient(extra))
                continue;
            if (extraCount < INTRO_CAMERA_MAX_EXTRAS)
                extras[extraCount++] = extra;
        }
    }

    if (g_bIntroActive)
    {
        SetClientIntroLock(oldTarget, true, camera);
        SetClientIntroLock(newTarget, true, camera);
        SetClientIntroLock(activator, true, camera);
        for (int i = 0; i < extraCount; i++)
            SetClientIntroLock(extras[i], true, camera);
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsAliveSurvivorClient(i) && GetPlayerViewEntity(i) == camera)
                SetClientIntroLock(i, true, camera);
        }
    }

    g_iIntroCamOriginal[slot]   = newTarget;
    g_iIntroCamRole[slot]       = role;
    g_iIntroCamPosition[slot]   = slotPos;
    g_iIntroCamExtraCount[slot] = extraCount;
    for (int i = 0; i < INTRO_CAMERA_MAX_EXTRAS; i++)
        g_iIntroCamExtras[slot][i] = (i < extraCount) ? extras[i] : 0;
    g_bIntroCamPending[slot] = true;

    if (!g_bIntroCamScheduled)
    {
        g_bIntroCamScheduled = true;
        RequestFrame(Frame_ApplyIntroCameraMirror);
    }

    if (g_cCameraDebug.BoolValue)
    {
        PrintToServer("%s Intro camera handoff: camera=%d new target=%s=%d role=%s(%d) pos=%d extras=%d",
                      LOG_TAG, camera,
                      IsFakeClient(newTarget) ? "bot" : "player", newTarget,
                      (role >= 0) ? g_sCameraCharacterNames[role] : "?", role, slotPos, extraCount);
    }
    return true;
}

public void Frame_ApplyIntroCameraMirror()
{
    g_bIntroCamScheduled = false;
    g_bCameraEnableGuard = true;

    for (int slot = 0; slot < INTRO_CAMERA_SLOTS; slot++)
    {
        if (!g_bIntroCamPending[slot])
            continue;
        g_bIntroCamPending[slot] = false;

        if (g_bIntroCamPendingCleanup[slot])
            continue;

        int camera   = g_iIntroCamEntity[slot];
        int original = g_iIntroCamOriginal[slot];

        if (!IsCameraFeatureEnabled())
        {
            RelinquishIntroCameraSlot(slot);
            continue;
        }

        if (!g_bIntroActive)
        {
            CleanupIntroCameraViewers(camera, true);
            continue;
        }

        if (camera <= 0 || !IsValidEntity(camera)
            || original <= 0 || !IsClientInGame(original) || !IsPlayerAlive(original)
            || GetClientTeam(original) != 2)
        {
            CleanupIntroCameraViewers(camera, true);
            continue;
        }

        bool cameraActive = false;
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsClientInGame(i) && GetPlayerViewEntity(i) == camera)
            {
                cameraActive = true;
                break;
            }
        }
        if (!cameraActive)
        {
            CleanupIntroCameraViewers(camera, true);
            continue;
        }

        int role = g_iIntroCamRole[slot];
        int pos  = GetPlayerPositionEntity(original);
        if (pos <= 0)
            pos = g_iIntroCamPosition[slot];

        int extras[INTRO_CAMERA_MAX_EXTRAS];
        int extraCount = 0;
        if (pos > 0)
        {
            int posRole = GetRoleFromPositionEntity(pos);
            if (posRole >= 0 && IsMapGenerationRole(posRole))
                role = posRole;
            extraCount = CollectPositionExtras(pos, original, extras);
        }
        else
        {
            int oldCount = g_iIntroCamExtraCount[slot];
            for (int i = 0; i < oldCount; i++)
            {
                int extra = g_iIntroCamExtras[slot][i];
                if (extra <= 0 || extra > MaxClients || extra == original)
                    continue;
                if (!IsAliveSurvivorClient(extra))
                    continue;
                if (extraCount < INTRO_CAMERA_MAX_EXTRAS)
                    extras[extraCount++] = extra;
            }
        }

        // Remove viewers that no longer belong to this camera's group.
        for (int i = 1; i <= MaxClients; i++)
        {
            if (!IsClientInGame(i) || i == original)
                continue;
            if (GetPlayerViewEntity(i) != camera)
                continue;

            bool desired = false;
            for (int j = 0; j < extraCount; j++)
            {
                if (extras[j] == i)
                {
                    desired = true;
                    break;
                }
            }
            if (desired)
                continue;

            if (g_iCameraForExtra[i] == camera)
                g_iCameraForExtra[i] = 0;
            g_bCameraCleanup = true;
            ForceResetPlayerCameraView(i);
            g_bCameraCleanup = false;
            if (g_bIntroActive && IsAliveSurvivorClient(i))
                SetClientIntroLock(i, true, camera);
        }

        if (g_iCameraForExtra[original] == camera)
            g_iCameraForExtra[original] = 0;

        if (g_bIntroActive)
        {
            SetClientIntroLock(original, true, camera);
            for (int i = 0; i < extraCount; i++)
                SetClientIntroLock(extras[i], true, camera);
        }

        g_iIntroCamRole[slot]       = role;
        g_iIntroCamPosition[slot]   = pos;
        g_iIntroCamExtraCount[slot] = extraCount;
        for (int i = 0; i < INTRO_CAMERA_MAX_EXTRAS; i++)
            g_iIntroCamExtras[slot][i] = (i < extraCount) ? extras[i] : 0;

        int enabled = 0;
        for (int i = 0; i < extraCount; i++)
        {
            int extra                = extras[i];
            g_iCameraForExtra[extra] = camera;
            InternalEnableCameraForClient(camera, extra);
            enabled++;
        }

        InternalEnableCameraForClient(camera, original);

        if (g_cCameraDebug.BoolValue)
        {
            PrintToServer("%s Intro camera mirror applied: camera=%d target=%s=%d role=%s(%d) pos=%d extra viewers=%d",
                          LOG_TAG, camera,
                          IsFakeClient(original) ? "bot" : "player", original,
                          (role >= 0) ? g_sCameraCharacterNames[role] : "?", role, pos, enabled);
        }
    }

    g_bCameraEnableGuard = false;
}

public void Frame_CheckIntroCameraCleanup()
{
    g_bIntroCamCleanupScheduled = false;

    for (int slot = 0; slot < INTRO_CAMERA_SLOTS; slot++)
    {
        if (!g_bIntroCamPendingCleanup[slot])
            continue;

        int camera                      = g_iIntroCamEntity[slot];
        g_bIntroCamPendingCleanup[slot] = false;

        if (camera > 0 && FindIntroCamSlot(camera) == slot)
        {
            CleanupIntroCameraViewers(camera, true);
            if (g_cCameraDebug.BoolValue)
                PrintToServer("%s Intro camera mirror ended: camera=%d restored all viewers", LOG_TAG, camera);
        }
        else
        {
            ClearIntroCamSlot(slot);
        }
    }

    MaybeClearIntroActive();
}

// ============================================================================
//  Non-intro reverse !role camera (owner + guest)
// ============================================================================

void ResetReverseCameraSession(int camera)
{
    if (camera < 1 || camera >= CAMERA_MIRROR_MAX)
        return;

    int oldGuest = g_iRevCamGuest[camera];
    if (oldGuest > 0 && oldGuest <= MaxClients && g_iCameraForExtra[oldGuest] == camera)
        g_iCameraForExtra[oldGuest] = 0;

    g_iCameraPendingRole[camera]    = -1;
    g_iRevCamRole[camera]           = -1;
    g_iRevCamOwner[camera]          = 0;
    g_iRevCamGuest[camera]          = 0;
    g_iRevCamActivator[camera]      = 0;
    g_bRevCamPendingCleanup[camera] = false;
    g_bRevCamPromoted[camera]       = false;
}

/**
 * When the camera switch is turned off, removes only the plugin-added guest
 * and keeps the map's current camera owner.
 */
void RelinquishReverseCameraSession(int camera)
{
    if (camera < 1 || camera >= CAMERA_MIRROR_MAX)
        return;

    int guest = g_iRevCamGuest[camera];
    if (guest > 0 && guest <= MaxClients && g_iCameraForExtra[guest] == camera)
    {
        g_iCameraForExtra[guest] = 0;
        if (IsClientInGame(guest) && GetPlayerViewEntity(guest) == camera)
        {
            g_bCameraCleanup = true;
            ForceResetPlayerCameraView(guest);
            g_bCameraCleanup = false;
        }
    }
    ResetReverseCameraSession(camera);
}

void SetReverseCameraSession(int camera, int role, int owner, int guest)
{
    if (camera < 1 || camera >= CAMERA_MIRROR_MAX)
        return;

    int oldGuest = g_iRevCamGuest[camera];
    if (oldGuest > 0 && oldGuest != guest && oldGuest <= MaxClients
        && g_iCameraForExtra[oldGuest] == camera)
        g_iCameraForExtra[oldGuest] = 0;

    g_iRevCamRole[camera]  = role;
    g_iRevCamOwner[camera] = owner;
    g_iRevCamGuest[camera] = guest;
    if (guest > 0)
        g_iCameraForExtra[guest] = camera;
    g_bRevCamPromoted[camera] = (GetEffectiveCharacter(owner) != role);
}

void ResolveReverseCameraPair(int camera, int role, int activator, int &owner, int &guest)
{
    owner = 0;
    guest = 0;
    if (camera < 1 || camera >= CAMERA_MIRROR_MAX || role < 0 || role >= MAX_CHARACTERS)
        return;

    int nativeOwner = FindTeam2ByCharacter(role, true);
    int counterpart = ConvertCharacter(role);
    int mirror      = (counterpart >= 0) ? FindTeam2ByCharacter(counterpart, true) : 0;

    if (g_bRevCamPromoted[camera])
    {
        int promoted = g_iRevCamOwner[camera];
        if (IsAliveSurvivorClient(promoted))
            owner = promoted;
        else
            g_bRevCamPromoted[camera] = false;
    }

    if (owner == 0 && IsAliveSurvivorClient(nativeOwner))
        owner = nativeOwner;

    if (owner == 0)
    {
        int previous = g_iRevCamOwner[camera];
        if (IsAliveSurvivorClient(previous))
            owner = previous;
    }

    if (owner == 0 && IsAliveSurvivorClient(activator))
        owner = activator;

    if (owner == 0 && IsAliveSurvivorClient(mirror))
        owner = mirror;

    if (owner == 0)
        return;

    if (owner == mirror)
    {
        if (IsAliveSurvivorClient(nativeOwner) && nativeOwner != owner)
            guest = nativeOwner;
    }
    else
    {
        if (IsAliveSurvivorClient(mirror) && mirror != owner)
            guest = mirror;
        else
        {
            int previousGuest = g_iRevCamGuest[camera];
            if (IsAliveSurvivorClient(previousGuest) && previousGuest != owner)
                guest = previousGuest;
        }
    }

    g_bRevCamPromoted[camera] = (GetEffectiveCharacter(owner) != role);
}

void CleanupReverseCameraViewers(int camera)
{
    if (camera < 1 || camera >= CAMERA_MIRROR_MAX)
        return;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i))
            continue;
        bool viewing = (GetPlayerViewEntity(i) == camera);
        bool paired  = (g_iCameraForExtra[i] == camera);
        if (!viewing && !paired)
            continue;
        if (paired)
            g_iCameraForExtra[i] = 0;
        if (viewing)
        {
            g_bCameraCleanup = true;
            ForceResetPlayerCameraView(i);
            g_bCameraCleanup = false;
        }
    }

    ResetReverseCameraSession(camera);
}

bool PromoteReverseCameraOwner(int camera, int newOwner)
{
    if (!IsValidEntity(camera) || !IsAliveSurvivorClient(newOwner))
        return false;
    int role = g_iRevCamRole[camera];
    if (role < 0 || role >= MAX_CHARACTERS)
        return false;

    int oldOwner = g_iRevCamOwner[camera];
    if (oldOwner > 0 && oldOwner <= MaxClients)
    {
        g_bCameraCleanup = true;
        ForceResetPlayerCameraView(oldOwner);
        g_bCameraCleanup = false;
    }

    InternalEnableCameraForClient(camera, newOwner);
    SetReverseCameraSession(camera, role, newOwner, 0);
    g_bRevCamPendingCleanup[camera] = false;
    g_bRevCamPromoted[camera]       = (GetEffectiveCharacter(newOwner) != role);

    g_iCameraPendingRole[camera] = role;
    if (!g_bCameraPendingScheduled)
    {
        g_bCameraPendingScheduled = true;
        RequestFrame(Frame_ApplyReverseCameraMirror);
    }
    return true;
}

void EndReverseCameraSafely(int camera)
{
    if (camera < 1 || camera >= CAMERA_MIRROR_MAX)
        return;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i))
            continue;
        bool viewing = (GetPlayerViewEntity(i) == camera);
        bool paired  = (g_iCameraForExtra[i] == camera);
        if (!viewing && !paired)
            continue;
        if (paired)
            g_iCameraForExtra[i] = 0;
        if (viewing)
        {
            g_bCameraCleanup = true;
            ForceResetPlayerCameraView(i);
            g_bCameraCleanup = false;
        }
    }

    ResetReverseCameraSession(camera);
    if (IsValidEntity(camera))
        AcceptEntityInput(camera, "Disable");
}

void CleanupDisabledCameraSessions(int camera)
{
    if (camera < 1 || camera >= CAMERA_MIRROR_MAX)
        return;

    int slot = FindIntroCamSlot(camera);
    if (slot >= 0)
    {
        g_bIntroCamPendingCleanup[slot] = false;
        RelinquishIntroCameraSlot(slot);
    }

    if (g_iRevCamRole[camera] >= 0 || g_bRevCamPendingCleanup[camera]
        || g_iCameraPendingRole[camera] >= 0)
    {
        g_bRevCamPendingCleanup[camera] = false;
        RelinquishReverseCameraSession(camera);
    }
}

public void Frame_ApplyReverseCameraMirror()
{
    g_bCameraPendingScheduled = false;
    g_bCameraEnableGuard      = true;

    for (int camera = 1; camera < CAMERA_MIRROR_MAX; camera++)
    {
        int role = g_iCameraPendingRole[camera];
        if (role < 0)
            continue;

        g_iCameraPendingRole[camera] = -1;

        if (g_bRevCamPendingCleanup[camera])
            continue;

        if (!IsCameraFeatureEnabled())
        {
            RelinquishReverseCameraSession(camera);
            continue;
        }

        if (!IsValidEntity(camera) || role < 0 || role >= MAX_CHARACTERS)
        {
            CleanupReverseCameraViewers(camera);
            continue;
        }

        int owner = 0;
        int guest = 0;
        ResolveReverseCameraPair(camera, role, g_iRevCamActivator[camera], owner, guest);
        if (owner <= 0)
        {
            CleanupReverseCameraViewers(camera);
            continue;
        }
        if (guest == owner || !IsAliveSurvivorClient(guest))
            guest = 0;

        for (int i = 1; i <= MaxClients; i++)
        {
            if (!IsClientInGame(i) || i == owner || i == guest)
                continue;
            if (GetPlayerViewEntity(i) != camera)
                continue;
            if (g_iCameraForExtra[i] == camera)
                g_iCameraForExtra[i] = 0;
            g_bCameraCleanup = true;
            ForceResetPlayerCameraView(i);
            g_bCameraCleanup = false;
        }

        SetReverseCameraSession(camera, role, owner, guest);

        if (guest > 0)
            InternalEnableCameraForClient(camera, guest);
        InternalEnableCameraForClient(camera, owner);

        if (g_cCameraDebug.BoolValue)
        {
            PrintToServer("%s Camera mirror applied: camera=%d role=%s(%d) owner=%s=%d guest=%s=%d",
                          LOG_TAG, camera,
                          (role >= 0) ? g_sCameraCharacterNames[role] : "?", role,
                          IsFakeClient(owner) ? "bot" : "player", owner,
                          guest > 0 ? (IsFakeClient(guest) ? "bot" : "player") : "none", guest);
        }
    }

    g_bCameraEnableGuard = false;
}

public void Frame_CheckReverseCameraCleanup()
{
    g_bRevCamCleanupScheduled = false;

    for (int camera = 1; camera < CAMERA_MIRROR_MAX; camera++)
    {
        if (!g_bRevCamPendingCleanup[camera])
            continue;
        g_bRevCamPendingCleanup[camera] = false;

        if (g_iRevCamRole[camera] >= 0)
        {
            CleanupReverseCameraViewers(camera);
            if (g_cCameraDebug.BoolValue)
                PrintToServer("%s Camera mirror ended: camera=%d restored owner/guest", LOG_TAG, camera);
        }
        else
        {
            ResetReverseCameraSession(camera);
        }
    }
}

// ============================================================================
//  Camera hooks
// ============================================================================

public MRESReturn Hook_CameraInputEnable_Pre(int pThis, DHookParam hParams)
{
    if (pThis < 1 || pThis >= CAMERA_MIRROR_MAX)
        return MRES_Ignored;

    if (g_bCameraEnableGuard)
        return MRES_Ignored;

    if (!IsCameraFeatureEnabled())
    {
        CleanupDisabledCameraSessions(pThis);
        return MRES_Ignored;
    }

    if (HandleIntroCameraHandoff(pThis, hParams))
        return MRES_Ignored;

    if (TryScheduleIntroCameraMirror(pThis, hParams))
        return MRES_Ignored;

    char target[64];
    bool haveTarget     = GetCameraInputString(hParams, target, sizeof(target));
    bool selectorTarget = (haveTarget && target[0] == '!');

    // !role cameras inside the intro window belong to the intro state machine; do not fall through to reverse logic when there are no extra viewers.
    if (g_bIntroActive && g_fIntroCameraWindow > 0.0
        && GetGameTime() <= g_fIntroCameraWindow
        && selectorTarget
        && g_iRevCamRole[pThis] < 0 && !g_bRevCamPendingCleanup[pThis])
        return MRES_Ignored;

    // Do not create a reverse camera session for a camera still owned by the intro state machine.
    if (FindIntroCamSlot(pThis) >= 0)
        return MRES_Ignored;

    bool hasSession = (g_iRevCamRole[pThis] >= 0 || g_bRevCamPendingCleanup[pThis]);

    if (hasSession)
    {
        int role = g_iRevCamRole[pThis];
        if (selectorTarget)
        {
            int selectedRole = GetCameraCharacterFromName(target[1]);
            if (selectedRole >= 0 && IsMapGenerationRole(selectedRole))
                role = selectedRole;
        }
        if (role < 0 || role >= MAX_CHARACTERS)
            return MRES_Ignored;

        g_bRevCamPendingCleanup[pThis] = false;
        g_iCameraPendingRole[pThis]    = role;
        g_iRevCamActivator[pThis]      = ResolveInputActivatorClient(hParams);
        if (!g_bCameraPendingScheduled)
        {
            g_bCameraPendingScheduled = true;
            RequestFrame(Frame_ApplyReverseCameraMirror);
        }

        if (g_cCameraDebug.BoolValue)
            PrintToServer("%s Camera mirror handoff queued: camera=%d role=%s(%d)",
                          LOG_TAG, pThis, g_sCameraCharacterNames[role], role);
        return MRES_Ignored;
    }

    if (!selectorTarget)
        return MRES_Ignored;

    int role = GetCameraCharacterFromName(target[1]);
    if (role < 0 || !IsMapGenerationRole(role))
        return MRES_Ignored;

    int nativeOwner = FindTeam2ByCharacter(role, true);
    int counterpart = ConvertCharacter(role);
    int mirrorOwner = (counterpart >= 0) ? FindTeam2ByCharacter(counterpart, true) : 0;
    if (nativeOwner <= 0 || mirrorOwner <= 0 || mirrorOwner == nativeOwner)
        return MRES_Ignored;

    SetReverseCameraSession(pThis, role, nativeOwner, mirrorOwner);
    g_bRevCamPendingCleanup[pThis] = false;
    g_iCameraPendingRole[pThis]    = role;
    g_iRevCamActivator[pThis]      = ResolveInputActivatorClient(hParams);
    if (!g_bCameraPendingScheduled)
    {
        g_bCameraPendingScheduled = true;
        RequestFrame(Frame_ApplyReverseCameraMirror);
    }

    if (g_cCameraDebug.BoolValue)
    {
        PrintToServer("%s Camera mirror viewing queued: %s (role=%d) owner=%s=%d guest=%s=%d",
                      LOG_TAG, target, role,
                      IsFakeClient(nativeOwner) ? "bot" : "player", nativeOwner,
                      IsFakeClient(mirrorOwner) ? "bot" : "player", mirrorOwner);
    }
    return MRES_Ignored;
}

public MRESReturn Hook_CameraDisable_Post(int pThis)
{
    if (pThis < 1 || pThis >= CAMERA_MIRROR_MAX)
        return MRES_Ignored;

    int introSlot = FindIntroCamSlot(pThis);
    if (introSlot >= 0)
    {
        if (!IsCameraFeatureEnabled())
        {
            RelinquishIntroCameraSlot(introSlot);
            if (g_cCameraDebug.BoolValue)
                PrintToServer("%s Camera feature disabled: camera=%d removed extra viewers only", LOG_TAG, pThis);
            return MRES_Ignored;
        }

        if (!g_bIntroActive)
        {
            CleanupIntroCameraViewers(pThis, true);
            if (g_cCameraDebug.BoolValue)
                PrintToServer("%s Intro camera mirror ended: camera=%d restored all viewers", LOG_TAG, pThis);
            return MRES_Ignored;
        }

        int oldTarget = g_iIntroCamOriginal[introSlot];
        SetClientIntroLock(oldTarget, true, pThis);
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsAliveSurvivorClient(i) && GetPlayerViewEntity(i) == pThis)
                SetClientIntroLock(i, true, pThis);
        }

        if (!g_bIntroCamPendingCleanup[introSlot])
        {
            g_bIntroCamPendingCleanup[introSlot] = true;
            if (!g_bIntroCamCleanupScheduled)
            {
                g_bIntroCamCleanupScheduled = true;
                RequestFrame(Frame_CheckIntroCameraCleanup);
            }
        }
        if (g_iRevCamRole[pThis] >= 0 || g_bRevCamPendingCleanup[pThis])
            CleanupReverseCameraViewers(pThis);
        return MRES_Ignored;
    }

    if (!IsCameraFeatureEnabled())
    {
        if (g_iRevCamRole[pThis] >= 0 || g_bRevCamPendingCleanup[pThis])
        {
            g_bRevCamPendingCleanup[pThis] = false;
            RelinquishReverseCameraSession(pThis);
        }
        return MRES_Ignored;
    }

    if (g_iRevCamRole[pThis] >= 0 || g_bRevCamPendingCleanup[pThis])
    {
        if (!g_bRevCamPendingCleanup[pThis])
        {
            g_bRevCamPendingCleanup[pThis] = true;
            if (!g_bRevCamCleanupScheduled)
            {
                g_bRevCamCleanupScheduled = true;
                RequestFrame(Frame_CheckReverseCameraCleanup);
            }
        }
    }

    return MRES_Ignored;
}

public MRESReturn Hook_SetViewEntity_Pre(int pThis, DHookParam hParams)
{
    if (g_bCameraCleanup || hParams == null)
        return MRES_Ignored;

    if (pThis < 1 || pThis > MaxClients)
        return MRES_Ignored;

    if (!IsCameraFeatureEnabled())
    {
        if (g_iCameraForExtra[pThis] > 0)
            g_iCameraForExtra[pThis] = 0;
        return MRES_Ignored;
    }

    if (!IsAliveSurvivorClient(pThis))
    {
        g_iCameraForExtra[pThis] = 0;
        return MRES_Ignored;
    }

    int camera = g_iCameraForExtra[pThis];
    if (camera <= 0 || camera >= CAMERA_MIRROR_MAX || !IsValidEntity(camera))
        return MRES_Ignored;

    if (g_iRevCamRole[camera] >= 0)
    {
        // Reverse camera session still active.
    }
    else if (!g_bIntroActive || FindIntroCamSlot(camera) < 0)
    {
        // Intro ended; stop redirecting this extra viewer.
        g_iCameraForExtra[pThis] = 0;
        return MRES_Ignored;
    }

    if (!IsClientInGame(pThis))
    {
        g_iCameraForExtra[pThis] = 0;
        return MRES_Ignored;
    }

    bool nullView = DHookIsNullParam(hParams, 1);
    if (!nullView)
    {
        int view = DHookGetParam(hParams, 1);
        if (view == camera)
            return MRES_Ignored;
    }

    DHookSetParam(hParams, 1, camera);

    if (g_cCameraDebug.BoolValue)
    {
        PrintToServer("%s Camera view kept%s: view reset for %s=%d redirected back to camera=%d",
                      LOG_TAG, nullView ? " (null-view redirect)" : "",
                      IsFakeClient(pThis) ? "bot" : "player", pThis, camera);
    }
    return MRES_ChangedHandled;
}

// Optional accelerated cleanup: if Left4DHooks is installed, its global forwards
// call the two public callbacks below. The plugin does not include or require it.
public void L4D_OnFinishIntro()
{
    Camera_OnFinishIntro();
}

public void L4D_OnReleaseSurvivorPositions()
{
    Camera_OnReleaseSurvivorPositions();
}

// ============================================================================
//  Camera view / view-model restoration
// ============================================================================

void RestoreViewModelByObject(int client)
{
    if (!g_bWindowsBuild)
        return;

    Address player = GetEntityAddress(client);
    if (player == Address_Null || g_addrSetViewEntity == Address_Null)
        return;

    static const int objOffsets[2]   = { 0x1a44, 0x1a64 };
    static const int flagOffsets[2]  = { 0x1acc, 0x1aec };
    static const int vtableDeltas[2] = { 0x4B2DF4, 0x497708 };
    int refAddr = view_as<int>(g_addrSetViewEntity);

    for (int i = 0; i < 2; i++)
    {
        Address obj  = player + view_as<Address>(objOffsets[i]);
        Address vtbl = view_as<Address>(LoadFromAddress(obj, NumberType_Int32));
        if (vtbl == Address_Null)
            continue;

        if (view_as<int>(vtbl) - refAddr != vtableDeltas[i])
            continue;

        Address flag = player + view_as<Address>(flagOffsets[i]);
        if (LoadFromAddress(flag, NumberType_Int8) == 1)
            return;

        Address fn = view_as<Address>(LoadFromAddress(vtbl, NumberType_Int32));
        if (fn == Address_Null)
            return;

        int fnAddr = view_as<int>(fn);
        if (fnAddr < refAddr - 0x1000000 || fnAddr > refAddr + 0x1000000)
            return;

        StartPrepSDKCall(SDKCall_Raw);
        if (!PrepSDKCall_SetAddress(fn))
            return;
        PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
        Handle call = EndPrepSDKCall();
        if (call == null)
            return;

        SDKCall(call, obj, flag);
        StoreToAddress(flag, 1, NumberType_Int8);
        CloseHandle(call);

        if (g_cCameraDebug.BoolValue)
            PrintToServer("%s Camera restore used viewmodel object fallback (layout=%s)", LOG_TAG, i == 0 ? "2243" : "2155");
        return;
    }

    if (g_cCameraDebug.BoolValue)
        PrintToServer("%s Viewmodel object layout not recognized; skipping fallback restore", LOG_TAG);
}

void ForceResetPlayerCameraView(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client))
        return;

    if (g_hSDK_SetViewEntity != null)
    {
        SDKCall(g_hSDK_SetViewEntity, GetEntityAddress(client), Address_Null);
    }
    else
    {
        if (HasEntProp(client, Prop_Send, "m_hViewEntity"))
            SetEntPropEnt(client, Prop_Send, "m_hViewEntity", -1);
        if (HasEntProp(client, Prop_Data, "m_hViewEntity"))
            SetEntPropEnt(client, Prop_Data, "m_hViewEntity", -1);
        SetClientViewEntity(client, client);
    }

    if (g_hSDK_EnableControl != null)
        SDKCall(g_hSDK_EnableControl, GetEntityAddress(client), 1);

    if (g_hSDK_ShowViewModel != null)
        SDKCall(g_hSDK_ShowViewModel, GetEntityAddress(client), 1);
    else
        RestoreViewModelByObject(client);

    g_iIntroLockCamera[client] = 0;
}

// ============================================================================
//  Disconnect / entity destruction safety
// ============================================================================

void DetachClientForDisconnect(int client)
{
    if (client < 1 || client > MaxClients)
        return;
    if (IsClientInGame(client))
    {
        g_bCameraCleanup = true;
        ForceResetPlayerCameraView(client);
        g_bCameraCleanup = false;
    }
    g_iCameraForExtra[client]  = 0;
    g_iIntroLockCamera[client] = 0;
}

public void OnClientDisconnect(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    bool enabled = IsCameraFeatureEnabled();

    for (int slot = 0; slot < INTRO_CAMERA_SLOTS; slot++)
    {
        int camera = g_iIntroCamEntity[slot];
        if (camera <= 0)
            continue;

        int owner      = g_iIntroCamOriginal[slot];
        bool isExtra   = false;
        int extraCount = g_iIntroCamExtraCount[slot];
        for (int i = 0; i < extraCount; i++)
        {
            if (g_iIntroCamExtras[slot][i] == client)
            {
                isExtra = true;
                break;
            }
        }

        if (owner == client)
        {
            if (!enabled || !g_bIntroActive || g_bIntroCamPendingCleanup[slot])
            {
                EndIntroCameraSafely(slot);
                continue;
            }

            int newOwner = FindPromotableIntroExtra(slot, client);
            if (newOwner > 0 && PromoteIntroCameraOwner(slot, newOwner))
            {
                if (g_cCameraDebug.BoolValue)
                    PrintToServer("%s Intro camera owner disconnected: camera=%d promoting guest %s=%d to owner",
                                  LOG_TAG, camera, IsFakeClient(newOwner) ? "bot" : "player", newOwner);
            }
            else
            {
                EndIntroCameraSafely(slot);
            }
        }
        else if (isExtra)
        {
            DetachClientForDisconnect(client);
            for (int i = 0; i < extraCount; i++)
            {
                if (g_iIntroCamExtras[slot][i] == client)
                    g_iIntroCamExtras[slot][i] = 0;
            }
            if (enabled && g_bIntroActive && !g_bIntroCamPendingCleanup[slot])
            {
                g_bIntroCamPending[slot] = true;
                if (!g_bIntroCamScheduled)
                {
                    g_bIntroCamScheduled = true;
                    RequestFrame(Frame_ApplyIntroCameraMirror);
                }
            }
        }
    }

    for (int camera = 1; camera < CAMERA_MIRROR_MAX; camera++)
    {
        int role = g_iRevCamRole[camera];
        if (role < 0)
            continue;

        int owner = g_iRevCamOwner[camera];
        int guest = g_iRevCamGuest[camera];
        if (owner == client)
        {
            if (enabled && !g_bRevCamPendingCleanup[camera]
                && IsAliveSurvivorClient(guest) && guest != client
                && PromoteReverseCameraOwner(camera, guest))
            {
                if (g_cCameraDebug.BoolValue)
                    PrintToServer("%s Camera owner disconnected: camera=%d role=%d promoting guest %s=%d to owner",
                                  LOG_TAG, camera, role, IsFakeClient(guest) ? "bot" : "player", guest);
            }
            else
            {
                EndReverseCameraSafely(camera);
            }
        }
        else if (guest == client)
        {
            DetachClientForDisconnect(client);
            if (g_iRevCamGuest[camera] == client)
                g_iRevCamGuest[camera] = 0;
            if (g_iCameraForExtra[client] == camera)
                g_iCameraForExtra[client] = 0;

            if (enabled && !g_bRevCamPendingCleanup[camera])
            {
                g_iCameraPendingRole[camera] = role;
                if (!g_bCameraPendingScheduled)
                {
                    g_bCameraPendingScheduled = true;
                    RequestFrame(Frame_ApplyReverseCameraMirror);
                }
            }
        }
    }

    g_iCameraForExtra[client]  = 0;
    g_iIntroLockCamera[client] = 0;
}

public void OnEntityDestroyed(int entity)
{
    if (entity <= 0)
        return;

    RemoveIntroKnownCamera(entity);

    int slot = FindIntroCamSlot(entity);
    if (slot >= 0)
    {
        CleanupIntroCameraViewers(entity, true);
        MaybeClearIntroActive();
        if (g_cCameraDebug.BoolValue)
            PrintToServer("%s Intro camera entity destroyed: camera=%d, restored all viewers", LOG_TAG, entity);
        return;
    }

    if (entity < CAMERA_MIRROR_MAX && g_iRevCamRole[entity] >= 0)
    {
        CleanupReverseCameraViewers(entity);
        if (g_cCameraDebug.BoolValue)
            PrintToServer("%s Camera entity destroyed: camera=%d, restored owner/guest", LOG_TAG, entity);
        return;
    }

    if (entity > MaxClients)
        return;

    int client = entity;

    for (int i = 0; i < INTRO_CAMERA_SLOTS; i++)
    {
        int camera = g_iIntroCamEntity[i];
        if (camera <= 0 || g_iIntroCamOriginal[i] != client)
            continue;
        int newOwner = FindPromotableIntroExtra(i, client);
        if (IsCameraFeatureEnabled() && g_bIntroActive && !g_bIntroCamPendingCleanup[i]
            && newOwner > 0 && PromoteIntroCameraOwner(i, newOwner))
        {
            if (g_cCameraDebug.BoolValue)
                PrintToServer("%s Camera owner entity destroyed: camera=%d promoting guest %s=%d",
                              LOG_TAG, camera, IsFakeClient(newOwner) ? "bot" : "player", newOwner);
        }
        else
        {
            EndIntroCameraSafely(i);
        }
    }

    for (int i = 0; i < INTRO_CAMERA_SLOTS; i++)
    {
        int camera = g_iIntroCamEntity[i];
        if (camera <= 0 || g_iIntroCamOriginal[i] == client)
            continue;

        bool wasExtra = false;
        for (int j = 0; j < g_iIntroCamExtraCount[i]; j++)
        {
            if (g_iIntroCamExtras[i][j] == client)
            {
                g_iIntroCamExtras[i][j] = 0;
                wasExtra = true;
                break;
            }
        }
        if (!wasExtra)
            continue;

        if (g_iCameraForExtra[client] == camera)
            g_iCameraForExtra[client] = 0;
        g_iIntroLockCamera[client] = 0;
        if (IsCameraFeatureEnabled() && g_bIntroActive && !g_bIntroCamPendingCleanup[i])
        {
            g_bIntroCamPending[i] = true;
            if (!g_bIntroCamScheduled)
            {
                g_bIntroCamScheduled = true;
                RequestFrame(Frame_ApplyIntroCameraMirror);
            }
        }
    }

    for (int camera = 1; camera < CAMERA_MIRROR_MAX; camera++)
    {
        if (g_iRevCamRole[camera] < 0 || g_iRevCamOwner[camera] != client)
            continue;
        int guest = g_iRevCamGuest[camera];
        if (IsCameraFeatureEnabled() && !g_bRevCamPendingCleanup[camera]
            && IsAliveSurvivorClient(guest) && guest != client
            && PromoteReverseCameraOwner(camera, guest))
        {
            if (g_cCameraDebug.BoolValue)
                PrintToServer("%s Camera owner entity destroyed: camera=%d role=%d promoting guest %s=%d",
                              LOG_TAG, camera, g_iRevCamRole[camera],
                              IsFakeClient(guest) ? "bot" : "player", guest);
        }
        else
        {
            EndReverseCameraSafely(camera);
        }
    }

    for (int camera = 1; camera < CAMERA_MIRROR_MAX; camera++)
    {
        if (g_iRevCamRole[camera] < 0 || g_iRevCamGuest[camera] != client)
            continue;

        if (g_iCameraForExtra[client] == camera)
            g_iCameraForExtra[client] = 0;
        g_iRevCamGuest[camera] = 0;
        if (g_iRevCamOwner[camera] == client)
            continue;

        if (IsCameraFeatureEnabled() && !g_bRevCamPendingCleanup[camera])
        {
            g_iCameraPendingRole[camera] = g_iRevCamRole[camera];
            if (!g_bCameraPendingScheduled)
            {
                g_bCameraPendingScheduled = true;
                RequestFrame(Frame_ApplyReverseCameraMirror);
            }
        }
    }
}
