#define PLUGIN_VERSION		"1.1"

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <dhooks>
#undef REQUIRE_EXTENSIONS
#include <anne_nextbot>
#define REQUIRE_EXTENSIONS

#define DEBUG 0
#define GAMEDATA		"IsReachable_Detour"

public Plugin myinfo =
{
	name = "[L4D2][NIX] IsReachable_Detour",
	author = "Dragokas",
	description = "Fixing the valve crash with null pointer dereference in SurvivorBot::IsReachable(CBaseEntity *)",
	version = PLUGIN_VERSION,
	url = "https://github.com/ValveSoftware/Source-1-Games/issues/3432"
}

Handle hDetour;
bool g_bDetourEnabled;
ConVar g_hCvarAnneFix;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	EngineVersion test = GetEngineVersion();
	if( test != Engine_Left4Dead2 )
	{
		strcopy(error, err_max, "Plugin only supports Left 4 Dead 2.");
		return APLRes_SilentFailure;
	}
	MarkNativeAsOptional("AnneNextBot_IsReachableFixActive");
	return APLRes_Success;
}

public void OnPluginStart()
{
	BindAnneNextBotConVar();
	SyncDetourState();
}

public void OnLibraryAdded(const char[] name)
{
	if( strcmp(name, ANNE_NEXTBOT_LIBRARY) == 0 )
	{
		BindAnneNextBotConVar();
		SyncDetourState();
		// The native fix may only become active a frame after the library registers.
		RequestFrame(Frame_SyncDetourState);
	}
}

public void OnLibraryRemoved(const char[] name)
{
	if( strcmp(name, ANNE_NEXTBOT_LIBRARY) == 0 )
	{
		g_hCvarAnneFix = null;
		SyncDetourState();
	}
}

public void OnPluginEnd()
{
	DisableFallbackDetour();
}

void BindAnneNextBotConVar()
{
	if( g_hCvarAnneFix != null )
		return;

	g_hCvarAnneFix = FindConVar("anne_nextbot_isreachable_fix");
	if( g_hCvarAnneFix != null )
		g_hCvarAnneFix.AddChangeHook(OnAnneFixConVarChanged);
}

bool IsNativeIsReachableFixActive()
{
	if( !LibraryExists(ANNE_NEXTBOT_LIBRARY) )
		return false;
	if( GetFeatureStatus(FeatureType_Native, "AnneNextBot_IsReachableFixActive") != FeatureStatus_Available )
		return false;
	return AnneNextBot_IsReachableFixActive();
}

void OnAnneFixConVarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if( convar.BoolValue )
	{
		// Synchronously remove DHooks detour before anne_nextbot re-enables its C++ detour next frame,
		// then verify next frame and restore the fallback if the native fix did not actually activate.
		DisableFallbackDetour();
		RequestFrame(Frame_SyncDetourState);
	}
	else
	{
		// Defer DHooks fallback activation by one frame so anne_nextbot finishes disabling its C++ detour first.
		RequestFrame(Frame_SyncDetourState);
	}
}

void Frame_SyncDetourState()
{
	SyncDetourState();
}

void SyncDetourState()
{
	if( IsNativeIsReachableFixActive() )
	{
		DisableFallbackDetour();
		return;
	}

	EnableFallbackDetour();
}

void EnableFallbackDetour()
{
	if( g_bDetourEnabled )
		return;

	if( hDetour == null )
	{
		Handle hGameData = LoadGameConfigFile(GAMEDATA);
		if( hGameData == null )
			SetFailState("Failed to load \"%s.txt\" gamedata.", GAMEDATA);

		hDetour = DHookCreateFromConf(hGameData, "SurvivorBot::IsReachable");
		delete hGameData;
		if( !hDetour )
			SetFailState("Failed to find \"SurvivorBot::IsReachable\" signature.");
	}

	if( !DHookEnableDetour(hDetour, false, IsReachable) )
		SetFailState("Failed to start detour \"SurvivorBot::IsReachable\".");

	g_bDetourEnabled = true;
}

void DisableFallbackDetour()
{
	if( !g_bDetourEnabled || hDetour == null )
		return;

	if( !DHookDisableDetour(hDetour, false, IsReachable) )
		SetFailState("Failed to disable detour \"SurvivorBot::IsReachable\".");

	g_bDetourEnabled = false;
}

public MRESReturn IsReachable(Handle hReturn, Handle hParams)
{
	/*
	  v9 = *((_DWORD *)this + 13);
	  v10 = 0;
	  if ( v9 != -1 )
	  {
		v11 = (char *)g_pEntityList + 16 * (*((_DWORD *)this + 13) & 0xFFF);
		if ( *((_DWORD *)v11 + 2) == v9 >> 12 )
		  v10 = (CBaseEntity *)*((_DWORD *)v11 + 1);
	  }
	  v6 = 0;
	  if ( !(unsigned __int8)SurvivorBot::IsReachable(a3, v10) )
	  
	  // Missing if( v10 != NULL ) check; we just intercept it in "IsReachable" func, and check it in pre-hook
	  
	*/
	
	int ptr = DHookGetParam(hParams, 1);
	
	if( ptr == 0 )
	{
		#if DEBUG
			PrintToServer("########### SurvivorBot::IsReachable. Crash is successfully prevented!", ptr);
		#endif
	
		DHookSetReturn(hReturn, 0);
		return MRES_Supercede;
	}
	
	//#if DEBUG
	//	PrintToServer("########### SurvivorBot::IsReachable. CBaseEntity ptr = %i", ptr);
	//#endif
	
	return MRES_Ignored;
}
