#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <dhooks>

#define GAMEDATA_FILE "l4d2_fullupdate_fix"
#define KEY_CREATENOISE "CTerrorPlayer::CreateNoise"

/*
	Client can be behind the server's current status by up to one snapshot,
	so we need to give a little grace time before fading the noise level to 0.
*/
#define NOISE_GRACE_TIME 0.1

#define PARTICLE_DISPATCH_FROM_ENTITY (1 << 0)

ConVar
	g_hCvarHoldTime,
	g_hCvarFadeRate;

DynamicHook g_hDHook_CreateNoise;

Handle g_hClearTimer[MAXPLAYERS + 1];

bool g_bHooked[MAXPLAYERS + 1];

int
	g_iHookIdPre[MAXPLAYERS + 1],
	g_iHookIdPost[MAXPLAYERS + 1],
	g_iNoiseLevelOffset,
	g_iNoiseLatchOffset,
	g_iPreLatch,
	g_iParticleEffect = INVALID_STRING_INDEX,
	g_iSmokeCloud = INVALID_STRING_INDEX;

float g_fNoiseTime[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name = "[L4D2] Full Update Exploit Fixes",
	author = "Sir",
	description = "Stops full updates (demo recording) from revealing silent survivors or clearing smoker clouds.",
	version = "1.1",
	url = "https://github.com/SirPlease/L4D2-Competitive-Rework"
};

public void OnPluginStart()
{
	g_iNoiseLevelOffset = FindSendPropInfo("CTerrorPlayer", "m_noiseLevel");
	g_iNoiseLatchOffset = FindSendPropInfo("CTerrorPlayer", "m_noiseLevelLatch");
	if (g_iNoiseLevelOffset <= 0 || g_iNoiseLatchOffset <= 0) {
		SetFailState("Missing CTerrorPlayer::m_noiseLevel / m_noiseLevelLatch.");
	}

	GameData conf = new GameData(GAMEDATA_FILE);
	if (!conf) {
		SetFailState("Missing gamedata \""...GAMEDATA_FILE..."\"");
	}

	g_hDHook_CreateNoise = DynamicHook.FromConf(conf, KEY_CREATENOISE);
	if (!g_hDHook_CreateNoise) {
		SetFailState("Missing dhook setup for \""...KEY_CREATENOISE..."\"");
	}

	delete conf;

	g_hCvarHoldTime = FindConVar("z_noise_level_hold_time");
	g_hCvarFadeRate = FindConVar("z_noise_level_fade_rate");

	HookEvent("player_team", Event_PlayerTeam, EventHookMode_Post);
	AddTempEntHook("EffectDispatch", Hook_EffectDispatch);

	// Late load: hook survivors only; we don't know when their last noise was, so count it as made just now.
	for (int client = 1; client <= MaxClients; client++) {
		g_bHooked[client] = false;
		g_iHookIdPre[client] = INVALID_HOOK_ID;
		g_iHookIdPost[client] = INVALID_HOOK_ID;
		if (!IsClientInGame(client)) {
			continue;
		}

		if (GetClientTeam(client) == 2) {
			HookSurvivorNoise(client);
			if (GetEntDataFloat(client, g_iNoiseLevelOffset) > 0.0) {
				OnNoiseMade(client);
			}
		}
	}
}

public void OnPluginEnd()
{
	for (int client = 1; client <= MaxClients; client++) {
		UnhookSurvivorNoise(client, true);
	}
}

public void OnMapStart()
{
	g_iParticleEffect = FindStringIndex(FindStringTable("EffectDispatch"), "ParticleEffect");
	g_iSmokeCloud = FindStringIndex(FindStringTable("ParticleEffectNames"), "smoker_smokecloud");
}

public void OnMapEnd()
{
	for (int client = 1; client <= MaxClients; client++) {
		// Timers use TIMER_FLAG_NO_MAPCHANGE; entities and hooks are destroyed on map change.
		g_hClearTimer[client] = null;
		g_bHooked[client] = false;
		g_iHookIdPre[client] = INVALID_HOOK_ID;
		g_iHookIdPost[client] = INVALID_HOOK_ID;
		g_fNoiseTime[client] = 0.0;
	}
}

public void OnClientPutInServer(int client)
{
	g_bHooked[client] = false;
	g_iHookIdPre[client] = INVALID_HOOK_ID;
	g_iHookIdPost[client] = INVALID_HOOK_ID;
	g_fNoiseTime[client] = 0.0;

	if (GetClientTeam(client) == 2) {
		HookSurvivorNoise(client);
	}
}

public void OnClientDisconnect(int client)
{
	UnhookSurvivorNoise(client, true);
}

void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client)) {
		return;
	}

	if (event.GetInt("team") == 2) {
		HookSurvivorNoise(client);
		if (GetEntDataFloat(client, g_iNoiseLevelOffset) > 0.0) {
			OnNoiseMade(client);
		}
	} else {
		UnhookSurvivorNoise(client, true);
	}
}

void HookSurvivorNoise(int client)
{
	if (g_bHooked[client] || !IsClientInGame(client)) {
		return;
	}

	g_iHookIdPre[client] = g_hDHook_CreateNoise.HookEntity(Hook_Pre, client, DHook_OnCreateNoise_Pre);
	g_iHookIdPost[client] = g_hDHook_CreateNoise.HookEntity(Hook_Post, client, DHook_OnCreateNoise_Post);
	if (g_iHookIdPre[client] != INVALID_HOOK_ID && g_iHookIdPost[client] != INVALID_HOOK_ID) {
		g_bHooked[client] = true;
	} else {
		if (g_iHookIdPre[client] != INVALID_HOOK_ID) {
			DynamicHook.RemoveHook(g_iHookIdPre[client]);
			g_iHookIdPre[client] = INVALID_HOOK_ID;
		}
		if (g_iHookIdPost[client] != INVALID_HOOK_ID) {
			DynamicHook.RemoveHook(g_iHookIdPost[client]);
			g_iHookIdPost[client] = INVALID_HOOK_ID;
		}
	}
}

void UnhookSurvivorNoise(int client, bool killTimer)
{
	if (client <= 0 || client > MaxClients) {
		return;
	}

	if (g_iHookIdPre[client] != INVALID_HOOK_ID) {
		DynamicHook.RemoveHook(g_iHookIdPre[client]);
		g_iHookIdPre[client] = INVALID_HOOK_ID;
	}
	if (g_iHookIdPost[client] != INVALID_HOOK_ID) {
		DynamicHook.RemoveHook(g_iHookIdPost[client]);
		g_iHookIdPost[client] = INVALID_HOOK_ID;
	}
	g_bHooked[client] = false;
	g_fNoiseTime[client] = 0.0;

	if (killTimer) {
		delete g_hClearTimer[client];
	} else {
		g_hClearTimer[client] = null;
	}
}

MRESReturn DHook_OnCreateNoise_Pre(int client, DHookParam hParams)
{
	g_iPreLatch = GetEntData(client, g_iNoiseLatchOffset);
	return MRES_Ignored;
}

// The game only bumps the latch when it accepts the noise, which is also what restarts the fade on clients.
MRESReturn DHook_OnCreateNoise_Post(int client, DHookParam hParams)
{
	if (GetEntData(client, g_iNoiseLatchOffset) != g_iPreLatch) {
		OnNoiseMade(client);
	}

	return MRES_Ignored;
}

void OnNoiseMade(int client)
{
	g_fNoiseTime[client] = GetGameTime();

	// Only need to do this if the fade timer isn't already running
	if (g_hClearTimer[client] == null) {
		ScheduleClear(client);
	}
}

void ScheduleClear(int client)
{
	float fadeRate = g_hCvarFadeRate.FloatValue;
	if (fadeRate <= 0.0) {
		return;
	}

	// Basically CTerrorPlayer::GetNoiseLevel().
	float level = GetEntDataFloat(client, g_iNoiseLevelOffset);
	float delay = g_fNoiseTime[client] + g_hCvarHoldTime.FloatValue + level / fadeRate + NOISE_GRACE_TIME - GetGameTime();

	g_hClearTimer[client] = CreateTimer(delay > 0.0 ? delay : 0.0, Timer_ClearNoise, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

Action Timer_ClearNoise(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || client > MaxClients) {
		return Plugin_Stop;
	}

	if (g_hClearTimer[client] == timer) {
		g_hClearTimer[client] = null;
	}

	if (!IsClientInGame(client) || GetClientTeam(client) != 2) {
		return Plugin_Stop;
	}

	float fadeRate = g_hCvarFadeRate.FloatValue;
	float level = GetEntDataFloat(client, g_iNoiseLevelOffset);
	if (level <= 0.0 || fadeRate <= 0.0) {
		return Plugin_Stop;
	}

	if (GetGameTime() < g_fNoiseTime[client] + g_hCvarHoldTime.FloatValue + level / fadeRate + NOISE_GRACE_TIME) {
		ScheduleClear(client);
	}
	else {
		SetEntDataFloat(client, g_iNoiseLevelOffset, 0.0, true);
	}

	return Plugin_Stop;
}

Action Hook_EffectDispatch(const char[] te_name, const int[] players, int numClients, float delay)
{
	if (g_iSmokeCloud == INVALID_STRING_INDEX || TE_ReadNum("m_iEffectName") != g_iParticleEffect || TE_ReadNum("m_nHitBox") != g_iSmokeCloud) {
		return Plugin_Continue;
	}

	int flags = TE_ReadNum("m_fFlags");
	if (flags & PARTICLE_DISPATCH_FROM_ENTITY) {
		TE_WriteNum("m_fFlags", flags & ~PARTICLE_DISPATCH_FROM_ENTITY);
	}

	return Plugin_Continue;
}
