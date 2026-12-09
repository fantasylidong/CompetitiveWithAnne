#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#define L4D2UTIL_STOCKS_ONLY 1
#include <l4d2util>
#include <left4dhooks>

#define ANIM_ELLIS_HUNTER_GETUP 625

/**
  * Modify m_flPlaybackRate based on the following:
  * 
  * Ellis Hunter Pounce Getup Anim:    79 Frames.
  * Other Survivors Pounce Getup Anim: 64 Frames.
  * 79 / 64 = 1.234375
*/
#define ANIM_PLAYBACK_RATE_MULTIPLIER 1.234375

bool g_bAnimHooked[MAXPLAYERS + 1];
Handle g_hExpireTimer[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name = "L4D2 Ellis Hunter Band aid Fix",
	author = "Sir (with pointers from Rena)",
	description = "Band-aid fix for Ellis' getup not matching the other Survivors",
	version = "1.4",
	url = "https://github.com/SirPlease/L4D2-Competitive-Rework"
};

public void OnPluginStart()
{
	HookEvent("pounce_end", Event_PounceEnd);
	HookEvent("player_bot_replace", Event_Replaced);
	HookEvent("bot_player_replace", Event_Replaced);
	HookEvent("player_incapacitated", Event_ClearByUserId);
	HookEvent("player_ledge_grab", Event_ClearByUserId);
	HookEvent("player_death", Event_ClearByUserId);
	HookEvent("player_team", Event_PlayerTeam);
	HookEvent("lunge_pounce", Event_ClearByVictim);
	HookEvent("jockey_ride", Event_ClearByVictim);
	HookEvent("charger_carry_start", Event_ClearByVictim);
	HookEvent("charger_pummel_start", Event_ClearByVictim);
	HookEvent("tongue_grab", Event_ClearByVictim);
	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++) {
		CleanupClientHooks(i);
	}
}

public void OnMapEnd()
{
	for (int i = 1; i <= MaxClients; i++) {
		g_bAnimHooked[i] = false;
		g_hExpireTimer[i] = null;
	}
}

public void OnClientDisconnect(int client)
{
	CleanupClientHooks(client);
}

void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	for (int i = 1; i <= MaxClients; i++) {
		CleanupClientHooks(i);
	}
}

void Event_ClearByUserId(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	CleanupClientHooks(client);
}

void Event_ClearByVictim(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("victim"));
	CleanupClientHooks(victim);
}

void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (event.GetBool("disconnect") || event.GetInt("team") != L4D2Team_Survivor) {
		CleanupClientHooks(client);
	}
}

public void L4D2_OnStagger_Post(int client, int source)
{
	CleanupClientHooks(client);
}

// A player/bot swap hands the get-up to another client, so keep the speed-up on whoever has it now.
void Event_Replaced(Event event, const char[] name, bool dontBroadcast)
{
	bool bPlayerToBot = (name[0] == 'p');
	int oldClient = GetClientOfUserId(event.GetInt(bPlayerToBot ? "player" : "bot"));
	int newClient = GetClientOfUserId(event.GetInt(bPlayerToBot ? "bot" : "player"));

	bool bWasAnimHooked = (oldClient > 0 && oldClient <= MaxClients && g_bAnimHooked[oldClient]);
	CleanupClientHooks(oldClient);

	if (newClient < 1 || !IsClientInGame(newClient) || GetClientTeam(newClient) != L4D2Team_Survivor || !IsPlayerAlive(newClient)) {
		return;
	}

	if (IdentifySurvivorFast(newClient) != L4D2Util_SurvivorCharacter_Ellis) {
		return;
	}

	if (GetEntProp(newClient, Prop_Send, "m_nSequence") == ANIM_ELLIS_HUNTER_GETUP) {
		DisableEllisAnimHook(newClient);
		SDKUnhook(newClient, SDKHook_PostThinkPost, UpdateThink);
		SDKHook(newClient, SDKHook_PostThinkPost, UpdateThink);
	} else if (bWasAnimHooked && !L4D_IsPlayerIncapacitated(newClient) && !L4D_IsPlayerHangingFromLedge(newClient)) {
		EnableEllisAnimHook(newClient);
	}
}

void Event_PounceEnd(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("victim"));
	if (client < 1 || !IsClientInGame(client) || GetClientTeam(client) != L4D2Team_Survivor || !IsPlayerAlive(client)) {
		return;
	}

	if (L4D_IsPlayerIncapacitated(client) || L4D_IsPlayerHangingFromLedge(client)) {
		CleanupClientHooks(client);
		return;
	}

	int charIndex = IdentifySurvivorFast(client); // Already contains checks inside

	if (charIndex == L4D2Util_SurvivorCharacter_Ellis) {
		EnableEllisAnimHook(client);
	}
}

void EnableEllisAnimHook(int client)
{
	if (client < 1 || client > MaxClients || !IsClientInGame(client)) {
		return;
	}

	if (!g_bAnimHooked[client]) {
		if (!AnimHookEnable(client, INVALID_FUNCTION, EllisPostPounce)) {
			return;
		}
		g_bAnimHooked[client] = true;
	}

	delete g_hExpireTimer[client];
	g_hExpireTimer[client] = CreateTimer(1.0, Timer_ExpireAnimHook, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

void DisableEllisAnimHook(int client)
{
	if (client < 1 || client > MaxClients) {
		return;
	}

	delete g_hExpireTimer[client];
	if (g_bAnimHooked[client]) {
		AnimHookDisable(client, INVALID_FUNCTION, EllisPostPounce);
		g_bAnimHooked[client] = false;
	}
}

void CleanupClientHooks(int client)
{
	if (client < 1 || client > MaxClients) {
		return;
	}

	DisableEllisAnimHook(client);
	if (IsClientInGame(client)) {
		SDKUnhook(client, SDKHook_PostThinkPost, UpdateThink);
	}
}

Action Timer_ExpireAnimHook(Handle timer, any userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && client <= MaxClients) {
		if (g_hExpireTimer[client] == timer) {
			g_hExpireTimer[client] = null;
		}
		if (g_bAnimHooked[client]) {
			AnimHookDisable(client, INVALID_FUNCTION, EllisPostPounce);
			g_bAnimHooked[client] = false;
		}
	}

	return Plugin_Stop;
}

void UpdateThink(int client)
{
	// We can assume client is valid as SDKUnhook is called automatically on disconnect.
	// Check the team and sequence, should suffice.
	int iSequence = GetEntProp(client, Prop_Send, "m_nSequence");

	if (GetClientTeam(client) == L4D2Team_Survivor && IsPlayerAlive(client) && iSequence == ANIM_ELLIS_HUNTER_GETUP) {
		SetEntPropFloat(client, Prop_Send, "m_flPlaybackRate", ANIM_PLAYBACK_RATE_MULTIPLIER);
		return;
	}

	SDKUnhook(client, SDKHook_PostThinkPost, UpdateThink);
}

Action EllisPostPounce(int client, int &sequence)
{
	// Ellis Hunter get up animation?
	if (sequence == ANIM_ELLIS_HUNTER_GETUP) {
		SDKUnhook(client, SDKHook_PostThinkPost, UpdateThink);
		SDKHook(client, SDKHook_PostThinkPost, UpdateThink);
		DisableEllisAnimHook(client);
	} else if (!IsClientInGame(client) || GetClientTeam(client) != L4D2Team_Survivor || !IsPlayerAlive(client) || L4D_IsPlayerIncapacitated(client)) {
		DisableEllisAnimHook(client);
	}

	return Plugin_Continue;
}
