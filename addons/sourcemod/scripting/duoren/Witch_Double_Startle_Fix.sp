/*  
*    Fixes for gamebreaking bugs and stupid gameplay aspects
*    Copyright (C) 2019  LuxLuma		acceliacat@gmail.com
*
*    This program is free software: you can redistribute it and/or modify
*    it under the terms of the GNU General Public License as published by
*    the Free Software Foundation, either version 3 of the License, or
*    (at your option) any later version.
*
*    This program is distributed in the hope that it will be useful,
*    but WITHOUT ANY WARRANTY; without even the implied warranty of
*    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
*    GNU General Public License for more details.
*
*    You should have received a copy of the GNU General Public License
*    along with this program.  If not, see <https://www.gnu.org/licenses/>.
*/

#pragma semicolon 1

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>

#pragma newdecls required

#define PLUGIN_VERSION	"1.2"
#define MAX_EDICTS		2049

bool g_bHooked[MAX_EDICTS];

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	if(GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "Plugin only supports Left 4 Dead 2");
		return APLRes_SilentFailure;
	}
	return APLRes_Success;
}

public Plugin myinfo =
{
	name = "[L4D2]Witch_Double_Start_Fix",
	author = "Lux",
	description = "Fixes witch when wandering playing startle twice by forcing the NextThink to end the startle.",
	version = PLUGIN_VERSION,
	url = "forums.alliedmods.net/showthread.php?p=2647014"
};

public void OnPluginStart()
{
	CreateConVar("witch_double_start_fix", PLUGIN_VERSION, "", FCVAR_NONE|FCVAR_DONTRECORD);

	HookEvent("witch_killed", Event_WitchKilled);
	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	// Late-load support: hook every live witch. Wandering witches can replay the startle
	// sequence (30) more than once, so the hook must stay until the witch dies.
	int iWitch = -1;
	while((iWitch = FindEntityByClassname(iWitch, "witch")) != -1)
		HookWitch(iWitch);
}

public void OnEntityCreated(int iEntity, const char[] sClassname)
{
	if(sClassname[0] == 'w' && StrEqual(sClassname, "witch", false))
		SDKHook(iEntity, SDKHook_SpawnPost, OnWitchSpawnPost);
}

void OnWitchSpawnPost(int iEntity)
{
	HookWitch(iEntity);
}

public void OnPluginEnd()
{
	ResetAllWitches();
}

public void OnMapEnd()
{
	for(int i = 0; i < MAX_EDICTS; i++)
		g_bHooked[i] = false;
}

void Event_RoundStart(Event hEvent, const char[] sName, bool bDontBroadcast)
{
	// Entities are recreated on round restart (OnEntityDestroyed clears stale flags);
	// re-scan so a witch that already exists at round_start still gets hooked.
	int iWitch = -1;
	while((iWitch = FindEntityByClassname(iWitch, "witch")) != -1)
		HookWitch(iWitch);
}

void Event_WitchKilled(Event hEvent, const char[] sName, bool bDontBroadcast)
{
	int iWitch = hEvent.GetInt("witchid");
	UnhookWitch(iWitch);
}

public void OnEntityDestroyed(int iEntity)
{
	if(iEntity > MaxClients && iEntity < MAX_EDICTS && g_bHooked[iEntity])
	{
		UnhookWitch(iEntity);
	}
}

void HookWitch(int iWitch)
{
	if(iWitch <= MaxClients || iWitch >= MAX_EDICTS || !IsValidEntity(iWitch))
		return;

	char sClassname[16];
	GetEntityClassname(iWitch, sClassname, sizeof(sClassname));
	if(!StrEqual(sClassname, "witch", false))
		return;

	if(GetEntProp(iWitch, Prop_Data, "m_iHealth") < 1)
		return;

	if(!g_bHooked[iWitch])
	{
		SDKHook(iWitch, SDKHook_Think, OnThink);
		g_bHooked[iWitch] = true;
	}
}

void UnhookWitch(int iWitch)
{
	if(iWitch <= MaxClients || iWitch >= MAX_EDICTS)
		return;

	if(g_bHooked[iWitch])
	{
		if(IsValidEntity(iWitch))
			SDKUnhook(iWitch, SDKHook_Think, OnThink);
		g_bHooked[iWitch] = false;
	}

}

void ResetAllWitches()
{
	for(int i = 0; i < MAX_EDICTS; i++)
	{
		if(g_bHooked[i])
			UnhookWitch(i);
	}
}

public void OnThink(int iWitch)
{
	if(iWitch <= MaxClients || iWitch >= MAX_EDICTS || !IsValidEntity(iWitch))
	{
		UnhookWitch(iWitch);
		return;
	}

	if(GetEntProp(iWitch, Prop_Data, "m_iHealth") < 1)
	{
		UnhookWitch(iWitch);
		return;
	}
	
	if(GetEntProp(iWitch, Prop_Send, "m_nSequence", 2) == 30)
		SetEntPropFloat(iWitch, Prop_Send, "m_flCycle", 1.0);
}


