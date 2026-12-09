#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>

#define BUFFER_TIME 0.5
#define REARM_THRESHOLD 0.2

bool g_bBlocked[MAXPLAYERS + 1];
bool g_bPreThinkHooked[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name        = "[L4D/2] Incap Fire Fix",
	author      = "Sir",
	description = "Lets incapacitated survivors fire their weapon normally (with sound) while holding shove",
	version     = "1.2.0",
	url         = "https://github.com/SirPlease/L4D2-Competitive-Rework"
};

public void OnPluginStart()
{
	HookEvent("player_incapacitated", Event_PlayerIncapacitated, EventHookMode_Post);
	HookEvent("revive_success", Event_ReviveSuccess, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerStopped, EventHookMode_Post);
	HookEvent("player_team", Event_PlayerTeam, EventHookMode_Post);
	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("bot_player_replace", Event_PlayerReplaced, EventHookMode_Post);
	HookEvent("player_bot_replace", Event_PlayerReplaced, EventHookMode_Post);
	HookEvent("round_start", Event_RoundState, EventHookMode_PostNoCopy);
	HookEvent("round_end", Event_RoundState, EventHookMode_PostNoCopy);

	SyncAllClients();
}

public void OnMapEnd()
{
	StopAllTracking(false);
}

public void OnPluginEnd()
{
	StopAllTracking(true);
}

public void OnClientPutInServer(int client)
{
	g_bBlocked[client] = false;
	g_bPreThinkHooked[client] = false;
	if (GetClientTeam(client) == 2)
		QueueClientSync(GetClientUserId(client));
}

public void OnClientDisconnect(int client)
{
	StopClientTracking(client, false);
}

void Event_PlayerIncapacitated(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if (client >= 1 && client <= MaxClients && IsClientInGame(client) && GetClientTeam(client) == 2)
		QueueClientSync(userid);
}

void Event_ReviveSuccess(Event event, const char[] name, bool dontBroadcast)
{
	StopClientTracking(GetClientOfUserId(event.GetInt("subject")), true);
}

void Event_PlayerStopped(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client >= 1 && client <= MaxClients && (g_bPreThinkHooked[client] || g_bBlocked[client]))
		StopClientTracking(client, true);
}

void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);

	if (event.GetInt("team") == 2)
		QueueClientSync(userid);
	else
		StopClientTracking(client, true);
}

void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if (client < 1 || client > MaxClients || !IsClientInGame(client))
		return;

	if (GetClientTeam(client) == 2)
		QueueClientSync(userid);
	else if (g_bPreThinkHooked[client] || g_bBlocked[client])
		StopClientTracking(client, true);
}

void Event_PlayerReplaced(Event event, const char[] name, bool dontBroadcast)
{
	int playerUserId = event.GetInt("player");
	int player = GetClientOfUserId(playerUserId);
	if (player >= 1 && player <= MaxClients && IsClientInGame(player))
	{
		if (GetClientTeam(player) == 2)
			QueueClientSync(playerUserId);
		else if (g_bPreThinkHooked[player] || g_bBlocked[player])
			StopClientTracking(player, true);
	}

	int botUserId = event.GetInt("bot");
	int bot = GetClientOfUserId(botUserId);
	if (bot >= 1 && bot <= MaxClients && IsClientInGame(bot))
	{
		if (GetClientTeam(bot) == 2)
			QueueClientSync(botUserId);
		else if (g_bPreThinkHooked[bot] || g_bBlocked[bot])
			StopClientTracking(bot, true);
	}
}

void Event_RoundState(Event event, const char[] name, bool dontBroadcast)
{
	StopAllTracking(true);
}

void QueueClientSync(int userid)
{
	if (userid > 0)
		RequestFrame(Frame_SyncClient, userid);
}

void Frame_SyncClient(any userid)
{
	SyncClient(GetClientOfUserId(userid));
}

void SyncAllClients()
{
	for (int client = 1; client <= MaxClients; client++)
		SyncClient(client);
}

void SyncClient(int client)
{
	if (IsIncapacitatedSurvivor(client))
		StartClientTracking(client);
	else
		StopClientTracking(client, true);
}

void StartClientTracking(int client)
{
	if (g_bPreThinkHooked[client])
		return;

	SDKHook(client, SDKHook_PreThink, OnIncapacitatedPreThink);
	g_bPreThinkHooked[client] = true;
}

void StopClientTracking(int client, bool restoreWeapon)
{
	if (client < 1 || client > MaxClients)
		return;

	if (g_bPreThinkHooked[client])
	{
		if (IsClientInGame(client))
			SDKUnhook(client, SDKHook_PreThink, OnIncapacitatedPreThink);

		g_bPreThinkHooked[client] = false;
	}

	if (restoreWeapon)
		RestoreSecondaryAttack(client);
	else
		g_bBlocked[client] = false;
}

void StopAllTracking(bool restoreWeapons)
{
	for (int client = 1; client <= MaxClients; client++)
		StopClientTracking(client, restoreWeapons);
}

void OnIncapacitatedPreThink(int client)
{
	if (!IsIncapacitatedSurvivor(client))
	{
		StopClientTracking(client, true);
		return;
	}

	int weapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (weapon == -1 || GetEntProp(weapon, Prop_Send, "m_iClip1") <= 0)
		return;

	float now = GetGameTime();
	if (GetEntPropFloat(weapon, Prop_Send, "m_flNextSecondaryAttack") < now + REARM_THRESHOLD)
	{
		SetEntPropFloat(weapon, Prop_Send, "m_flNextSecondaryAttack", now + BUFFER_TIME);
		g_bBlocked[client] = true;
	}
}

void RestoreSecondaryAttack(int client)
{
	if (!g_bBlocked[client])
		return;

	if (IsClientInGame(client))
	{
		int weapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
		if (weapon != -1)
			SetEntPropFloat(weapon, Prop_Send, "m_flNextSecondaryAttack", GetGameTime());
	}

	g_bBlocked[client] = false;
}

bool IsIncapacitatedSurvivor(int client)
{
	return client >= 1
		&& client <= MaxClients
		&& IsClientInGame(client)
		&& IsPlayerAlive(client)
		&& GetClientTeam(client) == 2
		&& GetEntProp(client, Prop_Send, "m_isIncapacitated", 1) > 0;
}
