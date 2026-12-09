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
#include <dhooks>

#pragma newdecls required

#define GAMEDATA "defib_fix"

#define PLUGIN_VERSION	"2.1.0"

GlobalForward g_hForward_SurvivorDeathModelCreated;

Handle hOnActionComplete;
Handle hOnStartAction;
DynamicDetour g_hDetourGetPlayerByChar;

bool g_bFixChar;
bool g_bGetPlayerByCharEnabled;
int g_iDefibActionDepth;
int g_iCurrentDeathModel;
int g_iDeathModelOwner[2048 + 1];


public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	if(GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "Plugin only supports Left 4 Dead 2");
		return APLRes_SilentFailure;
	}

	g_hForward_SurvivorDeathModelCreated = new GlobalForward("L4D2_OnSurvivorDeathModelCreated", ET_Event, Param_Cell, Param_Cell);
	RegPluginLibrary("Defib_Fix");
	return APLRes_Success;
}

public Plugin myinfo =
{
	name = "[L4D2]Defib_Fix",
	author = "Lux",
	description = "Fixes defibbing from failing when defibbing an alive character index",
	version = PLUGIN_VERSION,
	url = "forums.alliedmods.net/showthread.php?p=2647018"
};

public void OnPluginStart()
{
	GameData hGamedata = new GameData(GAMEDATA);
	if(hGamedata == null)
		SetFailState("Failed to load \"%s.txt\" gamedata.", GAMEDATA);

	hOnActionComplete = DHookCreateFromConf(hGamedata, "CItemDefibrillator::OnActionComplete");
	if(hOnActionComplete == null)
		SetFailState("Failed to make hook for 'CItemDefibrillator::OnActionComplete'");

	hOnStartAction = DHookCreateFromConf(hGamedata, "CItemDefibrillator::OnStartAction");
	if(hOnStartAction == null)
		SetFailState("Failed to make hook for 'CItemDefibrillator::OnStartAction'");

	// Persisted detour handle: toggled only across CItemDefibrillator::OnActionComplete Pre..Post.
	g_hDetourGetPlayerByChar = DynamicDetour.FromConf(hGamedata, "CTerrorPlayer::GetPlayerByCharacter");
	if(g_hDetourGetPlayerByChar == null)
		SetFailState("Failed to find 'CTerrorPlayer::GetPlayerByCharacter' signature");

	DynamicDetour hDeathModelDetour = DynamicDetour.FromConf(hGamedata, "CSurvivorDeathModel::Create");
	if(hDeathModelDetour == null)
		SetFailState("Failed to find 'CSurvivorDeathModel::Create' signature");

	if(!hDeathModelDetour.Enable(Hook_Pre, DeathModelCreatePre))
		SetFailState("Failed to detour 'CSurvivorDeathModel::Create'");

	if(!hDeathModelDetour.Enable(Hook_Post, DeathModelCreatePost))
		SetFailState("Failed to detour 'CSurvivorDeathModel::Create'");

	delete hDeathModelDetour;
	delete hGamedata;

	CreateConVar("defib_fix_version", PLUGIN_VERSION, "", FCVAR_NONE|FCVAR_DONTRECORD);
}

public void OnPluginEnd()
{
	DisableGetPlayerByCharDetour();
}

public void OnMapEnd()
{
	DisableGetPlayerByCharDetour();
	g_bFixChar = false;
	g_iDefibActionDepth = 0;
	g_iCurrentDeathModel = 0;
	for(int i = 0; i < sizeof(g_iDeathModelOwner); i++)
		g_iDeathModelOwner[i] = 0;
}

void EnableGetPlayerByCharDetour()
{
	if(g_bGetPlayerByCharEnabled || g_hDetourGetPlayerByChar == null)
		return;

	if(g_hDetourGetPlayerByChar.Enable(Hook_Pre, GetPlayerByCharacter))
		g_bGetPlayerByCharEnabled = true;
	else
		LogError("Failed to enable detour 'CTerrorPlayer::GetPlayerByCharacter'");
}

void DisableGetPlayerByCharDetour()
{
	if(!g_bGetPlayerByCharEnabled || g_hDetourGetPlayerByChar == null)
		return;

	g_hDetourGetPlayerByChar.Disable(Hook_Pre, GetPlayerByCharacter);
	g_bGetPlayerByCharEnabled = false;
}

public void OnEntityCreated(int iEntity, const char[] sClassname)
{
	if(sClassname[0] != 'w' || !StrEqual(sClassname, "weapon_defibrillator", false))
		return;

	DHookEntity(hOnActionComplete, false, iEntity, _, OnActionCompletePre);
	DHookEntity(hOnActionComplete, true, iEntity, _, OnActionCompletePost);
	DHookEntity(hOnStartAction, false, iEntity, _, OnStartActionPre);
}

public MRESReturn OnActionCompletePre(Handle hReturn, Handle hParams)
{
	int iDeathModel = DHookGetParam(hParams, 2);
	if(iDeathModel <= 0 || iDeathModel >= sizeof(g_iDeathModelOwner))
		return MRES_Ignored;

	if(IsAllSurvivorsAlive())//rare case
	{
		KillAllDeathModels();
		DHookSetReturn(hReturn, 0);
		return MRES_Supercede;
	}

	g_iCurrentDeathModel = iDeathModel;
	g_bFixChar = true;
	g_iDefibActionDepth++;
	EnableGetPlayerByCharDetour();
	// Safety net: if the Post callback never runs (entity removed mid-call), release the detour next frame.
	RequestFrame(Frame_ReleaseDefibWindow);
	return MRES_Ignored;
}

void Frame_ReleaseDefibWindow()
{
	if(g_iDefibActionDepth <= 0)
		return;

	g_iDefibActionDepth = 0;
	g_bFixChar = false;
	DisableGetPlayerByCharDetour();
}

public MRESReturn OnActionCompletePost(Handle hReturn, Handle hParams)
{
	g_bFixChar = false;//just incase
	if(g_iDefibActionDepth > 0)
	{
		g_iDefibActionDepth--;
		if(g_iDefibActionDepth == 0)
			DisableGetPlayerByCharDetour();
	}

	if(IsAllSurvivorsAlive())
		KillAllDeathModels();

	return MRES_Ignored;
}

public MRESReturn GetPlayerByCharacter(Handle hReturn, Handle hParams)
{
	if(!g_bFixChar)
		return MRES_Ignored;
	g_bFixChar = false;

	static int iChar[MAXPLAYERS+1];

	int iCurrentChar = GetClientOfUserId(g_iDeathModelOwner[g_iCurrentDeathModel]);
	if(iCurrentChar > 0 && IsClientInGame(iCurrentChar) && !IsPlayerAlive(iCurrentChar) && GetClientTeam(iCurrentChar) == 2)//check if owner of model death model is dead
	{
		DHookSetReturn(hReturn, iCurrentChar);
		return MRES_Supercede;
	}

	iCurrentChar = DHookGetParam(hParams, 1);

	for(int i = 1; i <= MaxClients; i++)
	{
		if(IsClientInGame(i) && !IsPlayerAlive(i) && GetClientTeam(i) == 2)
		{
			iChar[i] = GetEntProp(i, Prop_Send, "m_survivorCharacter", 1);
			if(iCurrentChar == iChar[i])//if found player same char type
			{
				DHookSetReturn(hReturn, i);
				return MRES_Supercede;
			}
		}
		else
		{
			iChar[i] = -1;
		}
	}

	int iFoundPlayer;
	iCurrentChar = ConvertToInternalCharacter(iCurrentChar);
	for(int i = 1; i <= MaxClients; i++)
	{
		if(iChar[i] != -1)
			iFoundPlayer = i;//fallback incase noone matches

		if(iCurrentChar == iChar[i])
		{
			iFoundPlayer = i;
			break;
		}
	}
	if(!iFoundPlayer)
		return MRES_Ignored;//better safe than sorry

	DHookSetReturn(hReturn, iFoundPlayer);
	return MRES_Supercede;
}

public MRESReturn OnStartActionPre(Handle hReturn, Handle hParams)
{
	if(IsAllSurvivorsAlive())
	{
		KillAllDeathModels();
		DHookSetReturn(hReturn, 0);
		return MRES_Supercede;
	}
	return MRES_Ignored;
}

int g_iTempClient;
public MRESReturn DeathModelCreatePost(int pThis, Handle hReturn)
{
	int iDeathModel = DHookGetReturn(hReturn);
	if(iDeathModel <= 0 || iDeathModel >= sizeof(g_iDeathModelOwner))
		return MRES_Ignored;

	float vPos[3];
	GetClientAbsOrigin(g_iTempClient, vPos);

	TeleportEntity(iDeathModel, vPos, NULL_VECTOR, NULL_VECTOR);

	g_iDeathModelOwner[iDeathModel] = GetClientUserId(g_iTempClient);

	Call_StartForward(g_hForward_SurvivorDeathModelCreated);
	Call_PushCell(g_iTempClient);
	Call_PushCell(iDeathModel);
	Call_Finish();

	return MRES_Ignored;
}

public MRESReturn DeathModelCreatePre(int pThis)
{
	g_iTempClient = pThis;
	return MRES_Ignored;
}

public void OnEntityDestroyed(int iEntity)
{
	if(iEntity < 1 || iEntity >= sizeof(g_iDeathModelOwner))
		return;

	g_iDeathModelOwner[iEntity] = 0;
}

int ConvertToInternalCharacter(int iChar)
{
	switch(iChar)
	{
		case 4:
		{
			return 0;
		}
		case 5:
		{
			return 1;
		}
		case 6:
		{
			return 3;
		}
		case 7:
		{
			return 2;
		}
		case 9:
		{
			return 8;
		}
	}
	return iChar;// some people set survivors to 8 or 9 index so revive them too
}

bool IsAllSurvivorsAlive()
{
	for(int i = 1; i <= MaxClients; i++)// rare case it could happen
	{
		if(IsClientInGame(i) && !IsPlayerAlive(i) && GetClientTeam(i) == 2)
		{
			return false;
		}
	}
	return true;
}

void KillAllDeathModels()
{
	int i = INVALID_ENT_REFERENCE;
	while((i = FindEntityByClassname(i, "survivor_death_model")) != INVALID_ENT_REFERENCE)
	{
		AcceptEntityInput(i, "Kill");
	}
}
