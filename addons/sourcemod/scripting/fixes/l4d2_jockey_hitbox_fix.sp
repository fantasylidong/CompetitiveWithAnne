#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <left4dhooks>

#define PLUGIN_VERSION "2.2"

public Plugin myinfo = 
{
	name = "[L4D2] Fix Jockey Hitbox",
	author = "Forgetest",
	description = "Fix jockey hitbox issues when riding survivors.",
	version = PLUGIN_VERSION,
	url = "https://github.com/Target5150/MoYu_Server_Stupid_Plugins"
};

// source-sdk: src/game/server/nav.h
#define HumanHeight 71

int g_iOffs_m_flEstIkOffset;
bool g_bHooked[MAXPLAYERS + 1];

public void OnPluginStart()
{
	g_iOffs_m_flEstIkOffset = FindSendPropInfo("CBaseAnimating", "m_flModelScale") + 24;
	
	HookEvent("jockey_ride", Event_JockeyRide);
	HookEvent("player_bot_replace", Event_player_bot_replace);
	HookEvent("bot_player_replace", Event_bot_player_replace);
	HookEvent("jockey_ride_end", Event_JockeyRideEnd);
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		UnhookPostThink(i);
	}
}

public void OnMapEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		g_bHooked[i] = false;
	}
}

public void OnClientPutInServer(int client)
{
	g_bHooked[client] = false;
}

public void OnClientDisconnect(int client)
{
	UnhookPostThink(client);
}

void Event_JockeyRide(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("victim"));
	if (!victim || !IsClientInGame(victim))
		return;
	
	FixHitbox(victim);
}

void Event_player_bot_replace(Event event, const char[] name, bool dontBroadcast)
{
	HandlePlayerReplace(event.GetInt("player"), event.GetInt("bot"));
}

void Event_bot_player_replace(Event event, const char[] name, bool dontBroadcast)
{
	HandlePlayerReplace(event.GetInt("bot"), event.GetInt("player"));
}

void HandlePlayerReplace(int replacedUserId, int replacerUserId)
{
	int replaced = GetClientOfUserId(replacedUserId);
	UnhookPostThink(replaced);

	int replacer = GetClientOfUserId(replacerUserId);
	if (!replacer || !IsClientInGame(replacer))
		return;
	
	if (!IsPlayerAlive(replacer))
		return;
	
	FixHitbox(replacer);
}

void FixHitbox(int client)
{
	if (!FixHitboxInternal(client))
		return;
	
	if (!g_bHooked[client])
	{
		SDKHook(client, SDKHook_PostThink, SDK_OnPostThink);
		g_bHooked[client] = true;
	}
}

void UnhookPostThink(int client)
{
	if (client < 1 || client > MaxClients)
		return;

	if (g_bHooked[client])
	{
		if (IsClientInGame(client))
			SDKUnhook(client, SDKHook_PostThink, SDK_OnPostThink);
		g_bHooked[client] = false;
	}
}

Action SDK_OnPostThink(int client)
{
	if (!IsClientInGame(client) || !FixHitboxInternal(client))
	{
		UnhookPostThink(client);
	}
	return Plugin_Continue;
}

bool FixHitboxInternal(int client)
{
	if (GetClientTeam(client) != 2)
		return false;
	
	// in all circumstances this should make sure the client is being jockeyed
	int attacker = GetEntPropEnt(client, Prop_Send, "m_jockeyAttacker");
	if (attacker == -1)
		return false;
	
	// Fix bounding box
	int flags = GetEntityFlags(client);
	if (flags & FL_DUCKING)
	{
		SetEntityFlags(client, flags & ~FL_DUCKING);
	}
	
	// https://github.com/ValveSoftware/source-sdk-2013/blob/master/sp/src/game/server/baseanimating.cpp#L1800
	/**
	 *   // adjust hit boxes based on IK driven offset
	 *   Vector adjOrigin = GetAbsOrigin() + Vector( 0, 0, m_flEstIkOffset );
	 */
	int character = GetEntProp(client, Prop_Send, "m_survivorCharacter");
	
	float flOffset = HumanHeight * (GetCharacterScale(character) - 1.0);
	if (flOffset != GetEntDataFloat(attacker, g_iOffs_m_flEstIkOffset))
	{
		SetEntDataFloat(attacker, g_iOffs_m_flEstIkOffset, flOffset);
	}
	
	return true;
}

void Event_JockeyRideEnd(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("victim"));
	UnhookPostThink(victim);

	int attacker = GetClientOfUserId(event.GetInt("userid"));
	if (!attacker || !IsClientInGame(attacker))
		return;
	
	SetEntDataFloat(attacker, g_iOffs_m_flEstIkOffset, 0.0);
}

float GetCharacterScale(int survivorCharacter)
{
	static const float k_flScales[] = {
		1.0,	// Nick
		0.888,	// Rochelle
		1.05,	// Coach
		0.955,	// Ellis
		1.0,	// Bill
		0.888,	// Zoey
		1.0,	// Francis
		1.0,	// Louis

		1.0,	// Unknown
	};
	
	int idx = ConvertToExternalCharacter(survivorCharacter);
	if (idx < 0 || idx >= sizeof(k_flScales))
		return k_flScales[sizeof(k_flScales) - 1];

	return k_flScales[idx];
}

int ConvertToExternalCharacter(int survivorCharacter)
{
	if (survivorCharacter < 0 || survivorCharacter > 7)
		return 8;

	if (survivorCharacter <= 3 && L4D2_GetSurvivorSetMod() == 1)
		return survivorCharacter + 4;
	
	return survivorCharacter;
}