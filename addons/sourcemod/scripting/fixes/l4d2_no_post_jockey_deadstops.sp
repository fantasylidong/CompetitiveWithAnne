#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <left4dhooks>

#define PLUGIN_VERSION "1.1"
#define BOT_GRACE_MAX_PING 0.10
#define BOT_GRACE_MAX_LERP 0.05

public Plugin myinfo =
{
	name = "L4D2 No Post-Jockeyed Shoves",
	author = "Sir",
	description = "L4D2 has a nasty bug which Survivors would exploit and this fixes that. (Holding out a melee and spamming shove, even if the jockey was behind you, would self-clear yourself after the Jockey actually landed.",
	version = PLUGIN_VERSION,
	url = "nah"
};

ConVar g_hCvarBotGrace;
ConVar g_hCvarBotFov;
ConVar g_hCvarSwingInterval;
ConVar g_hCvarAmtPenalty;
ConVar g_hCvarMinPenaltyVs;
ConVar g_hCvarMaxPenaltyVs;
ConVar g_hCvarMinPenaltyCoop;
ConVar g_hCvarMaxPenaltyCoop;

Handle g_hSDK_OnShovedBySurvivor = null;

float g_fBotGraceMax;
float g_fBotGraceFovCos;

int g_iPrevButtons[MAXPLAYERS + 1];

// Pre-ride facing snapshot taken in L4D2_OnJockeyRide before attachment snaps positions.
int g_iPendingRideTick[MAXPLAYERS + 1];
int g_iPendingAttackerUserId[MAXPLAYERS + 1];
bool g_bPendingFacingFront[MAXPLAYERS + 1];
float g_vecPendingShoveDir[MAXPLAYERS + 1][3];

// Active latency grace window armed only when a human survivor is ridden from the front by an AI Jockey.
int g_iRideAttackerUserId[MAXPLAYERS + 1];
bool g_bRideFacingFront[MAXPLAYERS + 1];
float g_fRideGraceEnd[MAXPLAYERS + 1];
float g_vecRideShoveDir[MAXPLAYERS + 1][3];

public void OnPluginStart()
{
	g_hCvarBotGrace = CreateConVar(
		"l4d2_post_jockey_bot_grace",
		"0.0",
		"Max post-ride shove latency grace (seconds) for human survivors against AI bot Jockeys (0=strict block, capped by min(RTT, 100ms)/2 + min(lerp, 50ms)).",
		FCVAR_NONE,
		true, 0.0,
		true, 0.10
	);
	g_hCvarBotFov = CreateConVar(
		"l4d2_post_jockey_bot_fov",
		"60.0",
		"Max 3D pre-ride viewing half-angle (degrees) to qualify for AI bot post-jockey shove grace.",
		FCVAR_NONE,
		true, 0.0,
		true, 180.0
	);

	g_hCvarBotGrace.AddChangeHook(OnCvarChanged);
	g_hCvarBotFov.AddChangeHook(OnCvarChanged);
	SyncCvars();

	g_hCvarSwingInterval = FindConVar("z_gun_swing_interval");
	g_hCvarAmtPenalty = FindConVar("z_gun_swing_vs_amt_penalty");
	g_hCvarMinPenaltyVs = FindConVar("z_gun_swing_vs_min_penalty");
	g_hCvarMaxPenaltyVs = FindConVar("z_gun_swing_vs_max_penalty");
	g_hCvarMinPenaltyCoop = FindConVar("z_gun_swing_coop_min_penalty");
	g_hCvarMaxPenaltyCoop = FindConVar("z_gun_swing_coop_max_penalty");

	InitShoveSDKCall();

	HookEvent("round_start", Event_Reset, EventHookMode_PostNoCopy);
	HookEvent("jockey_ride", Event_JockeyRide);
	HookEvent("jockey_ride_end", Event_JockeyRideEnd);
	HookEvent("player_death", Event_PlayerDeath);
}

public void OnPluginEnd()
{
	delete g_hSDK_OnShovedBySurvivor;
	g_hSDK_OnShovedBySurvivor = null;
	ResetAllClients();
}

public void OnMapEnd()
{
	ResetAllClients();
}

public void OnClientDisconnect(int client)
{
	if (client > 0 && client <= MaxClients)
		ResetClientState(client);
}

void OnCvarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	SyncCvars();
}

void SyncCvars()
{
	g_fBotGraceMax = g_hCvarBotGrace.FloatValue;
	g_fBotGraceFovCos = Cosine(DegToRad(g_hCvarBotFov.FloatValue));
}

void InitShoveSDKCall()
{
	GameData gd = new GameData("left4dhooks.l4d2");
	if (gd == null)
		return;

	StartPrepSDKCall(SDKCall_Player);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CTerrorPlayer::OnShovedBySurvivor"))
	{
		PrepSDKCall_AddParameter(SDKType_CBasePlayer, SDKPass_Pointer);
		PrepSDKCall_AddParameter(SDKType_Vector, SDKPass_ByRef);
		g_hSDK_OnShovedBySurvivor = EndPrepSDKCall();
	}
	delete gd;
}

void Event_Reset(Event event, const char[] name, bool dontBroadcast)
{
	ResetAllClients();
}

void ResetAllClients()
{
	for (int i = 1; i <= MaxClients; i++)
		ResetClientState(i);
}

void ResetClientState(int client)
{
	g_iPrevButtons[client] = 0;
	ClearPendingRide(client);
	ClearRideGrace(client);
}

void ClearPendingRide(int client)
{
	g_iPendingRideTick[client] = -1;
	g_iPendingAttackerUserId[client] = 0;
	g_bPendingFacingFront[client] = false;
	g_vecPendingShoveDir[client][0] = 0.0;
	g_vecPendingShoveDir[client][1] = 0.0;
	g_vecPendingShoveDir[client][2] = 0.0;
}

void ClearRideGrace(int client)
{
	g_iRideAttackerUserId[client] = 0;
	g_bRideFacingFront[client] = false;
	g_fRideGraceEnd[client] = 0.0;
	g_vecRideShoveDir[client][0] = 0.0;
	g_vecRideShoveDir[client][1] = 0.0;
	g_vecRideShoveDir[client][2] = 0.0;
}

public Action L4D2_OnJockeyRide(int victim, int attacker)
{
	if (g_fBotGraceMax <= 0.0 || !IsSurvivor(victim) || IsFakeClient(victim) || !IsJockey(attacker) || !IsFakeClient(attacker))
		return Plugin_Continue;

	g_iPendingRideTick[victim] = GetGameTickCount();
	g_iPendingAttackerUserId[victim] = GetClientUserId(attacker);
	g_bPendingFacingFront[victim] = EvaluatePreRideFacing(victim, attacker, g_vecPendingShoveDir[victim]);
	return Plugin_Continue;
}

void Event_JockeyRide(Event event, const char[] name, bool dontBroadcast)
{
	if (g_fBotGraceMax <= 0.0)
		return;

	int victim = GetClientOfUserId(event.GetInt("victim"));
	int attackerUserId = event.GetInt("userid");
	int attacker = GetClientOfUserId(attackerUserId);

	if (!IsSurvivor(victim) || IsFakeClient(victim) || !IsJockey(attacker) || !IsFakeClient(attacker))
		return;

	ClearRideGrace(victim);

	if (g_iPendingRideTick[victim] == GetGameTickCount()
		&& g_iPendingAttackerUserId[victim] == attackerUserId
		&& g_bPendingFacingFront[victim])
	{
		float grace = ComputeClientBotGrace(victim);
		if (grace > 0.0)
		{
			g_iRideAttackerUserId[victim] = attackerUserId;
			g_bRideFacingFront[victim] = true;
			g_fRideGraceEnd[victim] = GetGameTime() + grace;
			g_vecRideShoveDir[victim] = g_vecPendingShoveDir[victim];
		}
	}

	ClearPendingRide(victim);
}

void Event_JockeyRideEnd(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("victim"));
	if (victim > 0 && victim <= MaxClients)
		ClearRideGrace(victim);
}

void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
		ResetClientState(client);
}

public Action L4D_OnShovedBySurvivor(int client, int victim, const float vecDir[3])
{
	if (!IsSurvivor(client) || !IsJockey(victim))
		return Plugin_Continue;

	if (IsJockeyed(client))
	{
		if (CanAllowPostJockeyGrace(client, victim))
			return Plugin_Continue;
		return Plugin_Handled;
	}
	return Plugin_Continue;
}

public void L4D_OnShovedBySurvivor_Post(int client, int victim, const float vecDir[3])
{
	if (client > 0 && client <= MaxClients && g_fRideGraceEnd[client] > 0.0
		&& victim > 0 && victim <= MaxClients && g_iRideAttackerUserId[client] == GetClientUserId(victim))
	{
		ClearRideGrace(client);
	}
}

public Action L4D2_OnEntityShoved(int client, int entity, int weapon, float vecDir[3], bool bIsHighPounce)
{
	if (!IsSurvivor(client) || !IsJockey(entity))
		return Plugin_Continue;

	if (IsJockeyed(client))
	{
		if (CanAllowPostJockeyGrace(client, entity))
			return Plugin_Continue;
		return Plugin_Handled;
	}
	return Plugin_Continue;
}

public Action OnPlayerRunCmd(int client, int &buttons)
{
	if (g_fBotGraceMax <= 0.0 || client < 1 || client > MaxClients)
		return Plugin_Continue;

	bool hadAttack2 = (g_iPrevButtons[client] & IN_ATTACK2) != 0;
	g_iPrevButtons[client] = buttons;

	if (g_fRideGraceEnd[client] <= 0.0)
		return Plugin_Continue;

	float now = GetGameTime();
	if (now > g_fRideGraceEnd[client])
	{
		ClearRideGrace(client);
		return Plugin_Continue;
	}

	if (!(buttons & IN_ATTACK2) || hadAttack2)
		return Plugin_Continue;

	if (!IsSurvivor(client) || IsFakeClient(client) || !IsPlayerAlive(client)
		|| GetEntityMoveType(client) == MOVETYPE_LADDER
		|| L4D_IsPlayerIncapacitated(client)
		|| L4D_IsPlayerHangingFromLedge(client)
		|| L4D_IsPlayerStaggering(client))
	{
		ClearRideGrace(client);
		return Plugin_Continue;
	}

	int attacker = GetEntPropEnt(client, Prop_Send, "m_jockeyAttacker");
	if (!IsJockey(attacker) || !IsFakeClient(attacker) || !CanAllowPostJockeyGrace(client, attacker))
	{
		ClearRideGrace(client);
		return Plugin_Continue;
	}

	if (now < GetEntPropFloat(client, Prop_Send, "m_flNextShoveTime"))
		return Plugin_Continue;

	float pushDir[3];
	pushDir = g_vecRideShoveDir[client];
	ClearRideGrace(client);

	L4D2_Jockey_EndRide(client, attacker);
	if (g_hSDK_OnShovedBySurvivor != null)
	{
		SDKCall(g_hSDK_OnShovedBySurvivor, attacker, client, pushDir);
	}
	else
	{
		float survPos[3];
		GetClientAbsOrigin(client, survPos);
		L4D_StaggerPlayer(attacker, client, survPos);
	}
	ApplyShoveCooldown(client);
	return Plugin_Continue;
}

bool EvaluatePreRideFacing(int survivor, int jockey, float outPushDir[3])
{
	float eyePos[3], eyeAng[3], eyeFwd[3];
	GetClientEyePosition(survivor, eyePos);
	GetClientEyeAngles(survivor, eyeAng);
	GetAngleVectors(eyeAng, eyeFwd, NULL_VECTOR, NULL_VECTOR);

	float jockeyOrigin[3], toCenter[3], toHead[3];
	GetClientAbsOrigin(jockey, jockeyOrigin);

	// Check against both Jockey torso center (+24u) and head (+44u) so elevated leaps still match cleanly.
	toCenter[0] = jockeyOrigin[0] - eyePos[0];
	toCenter[1] = jockeyOrigin[1] - eyePos[1];
	toCenter[2] = (jockeyOrigin[2] + 24.0) - eyePos[2];

	toHead[0] = toCenter[0];
	toHead[1] = toCenter[1];
	toHead[2] = (jockeyOrigin[2] + 44.0) - eyePos[2];

	// Prepare horizontal push direction away from survivor for latency-compensated shove-off.
	outPushDir[0] = toCenter[0];
	outPushDir[1] = toCenter[1];
	outPushDir[2] = 0.0;
	if (NormalizeVector(outPushDir, outPushDir) <= 0.0)
	{
		float flatAng[3];
		flatAng[0] = 0.0;
		flatAng[1] = eyeAng[1];
		flatAng[2] = 0.0;
		GetAngleVectors(flatAng, outPushDir, NULL_VECTOR, NULL_VECTOR);
		outPushDir[2] = 0.0;
		NormalizeVector(outPushDir, outPushDir);
	}

	float bestDot = -1.0;
	if (NormalizeVector(toCenter, toCenter) > 0.0)
	{
		float dot = GetVectorDotProduct(eyeFwd, toCenter);
		if (dot > bestDot)
			bestDot = dot;
	}
	if (NormalizeVector(toHead, toHead) > 0.0)
	{
		float dot = GetVectorDotProduct(eyeFwd, toHead);
		if (dot > bestDot)
			bestDot = dot;
	}

	return bestDot >= g_fBotGraceFovCos;
}

float ComputeClientBotGrace(int client)
{
	if (g_fBotGraceMax <= 0.0)
		return 0.0;

	float rtt = GetClientAvgLatency(client, NetFlow_Both);
	if (rtt < 0.0)
		rtt = 0.0;
	else if (rtt > BOT_GRACE_MAX_PING)
		rtt = BOT_GRACE_MAX_PING;

	float lerp = GetEntPropFloat(client, Prop_Data, "m_fLerpTime");
	if (lerp < 0.0)
		lerp = 0.0;
	else if (lerp > BOT_GRACE_MAX_LERP)
		lerp = BOT_GRACE_MAX_LERP;

	float grace = rtt * 0.5 + lerp;
	if (grace > g_fBotGraceMax)
		grace = g_fBotGraceMax;

	return grace;
}

bool CanAllowPostJockeyGrace(int survivor, int jockey)
{
	if (g_fBotGraceMax <= 0.0 || IsFakeClient(survivor) || !IsFakeClient(jockey))
		return false;
	if (!g_bRideFacingFront[survivor] || GetGameTime() > g_fRideGraceEnd[survivor])
		return false;
	if (GetEntPropEnt(survivor, Prop_Send, "m_jockeyAttacker") != jockey)
		return false;
	return g_iRideAttackerUserId[survivor] == GetClientUserId(jockey);
}

void ApplyShoveCooldown(int client)
{
	float interval = g_hCvarSwingInterval != null ? g_hCvarSwingInterval.FloatValue : 0.7;
	int penalty = GetEntProp(client, Prop_Send, "m_iShovePenalty");

	int mode = L4D_GetGameModeType();
	bool isVs = (mode == GAMEMODE_VERSUS || mode == GAMEMODE_SCAVENGE);
	ConVar hMin = isVs ? g_hCvarMinPenaltyVs : g_hCvarMinPenaltyCoop;
	ConVar hMax = isVs ? g_hCvarMaxPenaltyVs : g_hCvarMaxPenaltyCoop;
	int minPenalty = hMin != null ? hMin.IntValue : 1;
	int maxPenalty = hMax != null ? hMax.IntValue : 4;

	if (!GetEntProp(client, Prop_Send, "m_bAdrenalineActive"))
	{
		penalty++;
		if (penalty > maxPenalty)
			penalty = maxPenalty;
		SetEntProp(client, Prop_Send, "m_iShovePenalty", penalty);
	}

	float ratio = 0.0;
	if (penalty >= minPenalty && maxPenalty > minPenalty)
	{
		ratio = float(penalty - minPenalty) / float(maxPenalty - minPenalty);
		if (ratio < 0.0)
			ratio = 0.0;
		else if (ratio > 1.0)
			ratio = 1.0;
	}

	float amtPenalty = g_hCvarAmtPenalty != null ? g_hCvarAmtPenalty.FloatValue : 1.0;
	float nextTime = GetGameTime() + interval + ratio * amtPenalty;
	if (nextTime > GetEntPropFloat(client, Prop_Send, "m_flNextShoveTime"))
		SetEntPropFloat(client, Prop_Send, "m_flNextShoveTime", nextTime);
}

bool IsSurvivor(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client) && GetClientTeam(client) == 2;
}

bool IsInfected(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client) && GetClientTeam(client) == 3;
}

bool IsJockey(int client)
{
	if (!IsInfected(client))
		return false;

	if (!IsPlayerAlive(client))
		return false;

	return GetEntProp(client, Prop_Send, "m_zombieClass") == 5;
}

bool IsJockeyed(int client)
{
	return GetEntPropEnt(client, Prop_Send, "m_jockeyAttacker") > 0;
}
