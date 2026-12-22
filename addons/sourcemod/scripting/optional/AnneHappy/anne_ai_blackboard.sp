/*
 * AnneHappy Shared AI Blackboard
 *
 * Centralizes O(S) 20Hz survivor motion & look-direction EMA sampling,
 * cross-SI cooperative attack signals, and optional engine ability/godframe primitives
 * so per-class SI AI plugins avoid duplicated 100Hz scanning and O(A*S) matrices.
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>

#undef REQUIRE_PLUGIN
#include <left4dhooks>

#define PLUGIN_VERSION			"1.0.2"
#define GAMEDATA_NAME			"anne_ai_blackboard"
#define LIBRARY_NAME			"anne_ai_blackboard"

#define TEAM_SURVIVOR			2
#define TEAM_INFECTED			3

#define SAMPLE_INTERVAL			0.05		// 20Hz centralized survivor sampling
#define VEL_EMA_TAU				0.12		// Smooth velocity time constant (seconds)
#define VEL_TELEPORT_MAX		1200.0		// Reject displacement spikes above this speed (u/s)
#define VEL_PREDICT_MAX_HORIZ	600.0		// Clamp horizontal prediction velocity (u/s)
#define VEL_PREDICT_MAX_Z_DELTA	80.0		// Clamp grounded vertical prediction delta (u)
#define VEL_PREDICT_MAX_LEAD	1.5			// Clamp prediction lead horizon (seconds)

#define EYE_EMA_TAU				0.08		// Smooth look direction time constant (seconds)
#define WATCH_HISTORY_LEN		16			// 16 * 0.05s = 0.80s ring buffer per survivor
#define WATCH_MAX_DEBOUNCE		0.70		// Max supported continuous watch debounce (seconds)

#define TEAM_ATTACK_MAX_AGE		15.0		// Expire old team attack signals after 15s

ConVar g_hCvarCoopSignal;
bool g_bCoopSignal = true;

Handle g_hSDK_StartActivationTimer;
Handle g_hSDK_EndCharge;
Handle g_hSDK_IsInvulnerable;

// Centralized O(S) survivor motion & look state
float g_fLastSampleTime;
int   g_iSampleUserId[MAXPLAYERS + 1];
float g_fSampleTime[MAXPLAYERS + 1];
float g_fLastPos[MAXPLAYERS + 1][3];
float g_fVelEMA[MAXPLAYERS + 1][3];
bool  g_bVelValid[MAXPLAYERS + 1];

float g_fEyeDirEMA[MAXPLAYERS + 1][3];
float g_fEyePosLatest[MAXPLAYERS + 1][3];
bool  g_bEyeValid[MAXPLAYERS + 1];

float g_fHistTime[MAXPLAYERS + 1][WATCH_HISTORY_LEN];
float g_fHistEyePos[MAXPLAYERS + 1][WATCH_HISTORY_LEN][3];
float g_fHistEyeDir[MAXPLAYERS + 1][WATCH_HISTORY_LEN][3];
int   g_iHistHead[MAXPLAYERS + 1];
int   g_iHistCount[MAXPLAYERS + 1];

// Cross-SI cooperative attack signal
float g_fTeamAttackTime;
float g_fTeamAttackPos[3];
int   g_iTeamAttackVictimUserId;

// Anti-bait perimeter lure probe state (userid-guarded with failsafe expiry)
int   g_iLureUserId[MAXPLAYERS + 1];
float g_fLureExpireTime[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name = "[L4D2] AnneHappy AI Blackboard",
	author = "AnneHappy",
	description = "Shared O(S) survivor velocity/gaze sampling, cross-SI coop attack signal, and engine primitives for SI AI.",
	version = PLUGIN_VERSION,
	url = "https://github.com/fantasylidong/CompetitiveWithAnne"
};

// ====================================================================================================
//					LOAD / START
// ====================================================================================================
public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "Plugin only supports Left 4 Dead 2.");
		return APLRes_SilentFailure;
	}

	CreateNative("AnneAI_GetTargetVelocity",		Native_GetTargetVelocity);
	CreateNative("AnneAI_PredictTargetPos",			Native_PredictTargetPos);
	CreateNative("AnneAI_IsSurvivorWatchingPoint",	Native_IsSurvivorWatchingPoint);
	CreateNative("AnneAI_IsSurvivorWatchingClient",	Native_IsSurvivorWatchingClient);
	CreateNative("AnneAI_GetRecentTeamAttack",		Native_GetRecentTeamAttack);
	CreateNative("AnneAI_StartAbilityTimer",		Native_StartAbilityTimer);
	CreateNative("AnneAI_EndCharge",				Native_EndCharge);
	CreateNative("AnneAI_IsSurvivorInvulnerable",	Native_IsSurvivorInvulnerable);
	CreateNative("AnneAI_SetLureState",				Native_SetLureState);
	CreateNative("AnneAI_ClearAllLure",				Native_ClearAllLure);
	CreateNative("AnneAI_IsLureActive",				Native_IsLureActive);

	RegPluginLibrary(LIBRARY_NAME);
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("anne_ai_blackboard_version", PLUGIN_VERSION, "AnneHappy AI Blackboard plugin version.", FCVAR_DONTRECORD);
	g_hCvarCoopSignal = CreateConVar("anne_ai_coop_signal", "1", "Enable cross-SI cooperative attack signal tracking (0=off, 1=on).", 0, true, 0.0, true, 1.0);
	g_hCvarCoopSignal.AddChangeHook(OnCvarChanged);
	g_bCoopSignal = g_hCvarCoopSignal.BoolValue;

	InitSDKCalls();

	HookEvent("round_start",			Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_spawn",			Event_PlayerStateReset);
	HookEvent("player_death",			Event_PlayerStateReset);
	HookEvent("player_team",			Event_PlayerStateReset);

	HookEvent("lunge_pounce",			Event_TeamAttackVictim);
	HookEvent("jockey_ride",			Event_TeamAttackVictim);
	HookEvent("tongue_grab",			Event_TeamAttackVictim);
	HookEvent("charger_carry_start",	Event_TeamAttackVictim);
	HookEvent("charger_pummel_start",	Event_TeamAttackVictim);
	HookEvent("player_now_it",			Event_TeamAttackUserId);
	HookEvent("player_incapacitated",	Event_TeamAttackUserId);

	RegAdminCmd("sm_anne_blackboard_status", Cmd_Status, ADMFLAG_GENERIC, "Shows AnneHappy AI Blackboard state and SDKCall readiness.");

	ResetAllState();
}

void InitSDKCalls()
{
	GameData gd = new GameData(GAMEDATA_NAME);
	if (gd == null)
	{
		LogMessage("[anne_ai_blackboard] Gamedata \"%s.txt\" not found; engine SDKCalls disabled (safe fallbacks active).", GAMEDATA_NAME);
		return;
	}

	StartPrepSDKCall(SDKCall_Entity);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CBaseAbility::StartActivationTimer"))
	{
		PrepSDKCall_AddParameter(SDKType_Float, SDKPass_Plain);
		PrepSDKCall_AddParameter(SDKType_Float, SDKPass_Plain);
		g_hSDK_StartActivationTimer = EndPrepSDKCall();
	}
	if (g_hSDK_StartActivationTimer == null)
	{
		LogMessage("[anne_ai_blackboard] Signature \"CBaseAbility::StartActivationTimer\" unavailable; falling back to netprop writes.");
	}

	StartPrepSDKCall(SDKCall_Entity);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CCharge::EndCharge"))
	{
		g_hSDK_EndCharge = EndPrepSDKCall();
	}
	if (g_hSDK_EndCharge == null)
	{
		LogMessage("[anne_ai_blackboard] Signature \"CCharge::EndCharge\" unavailable; AnneAI_EndCharge will return false.");
	}

	StartPrepSDKCall(SDKCall_Player);
	if (PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CTerrorPlayer::IsInvulnerable"))
	{
		PrepSDKCall_SetReturnInfo(SDKType_Bool, SDKPass_Plain);
		g_hSDK_IsInvulnerable = EndPrepSDKCall();
	}
	if (g_hSDK_IsInvulnerable == null)
	{
		LogMessage("[anne_ai_blackboard] Signature \"CTerrorPlayer::IsInvulnerable\" unavailable; falling back to InvulnerabilityTimer.");
	}

	delete gd;
}

void OnCvarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	g_bCoopSignal = g_hCvarCoopSignal.BoolValue;
	if (!g_bCoopSignal)
		ResetTeamAttack();
}

// ====================================================================================================
//					LIFECYCLE / RESET
// ====================================================================================================
public void OnMapStart()
{
	ResetAllState();
}

public void OnMapEnd()
{
	ResetAllState();
}

public void OnClientDisconnect(int client)
{
	if (client < 1 || client > MaxClients)
		return;

	ResetClientSample(client);
	ClearClientLure(client);
	if (g_iTeamAttackVictimUserId != 0 && GetClientOfUserId(g_iTeamAttackVictimUserId) == client)
	{
		g_iTeamAttackVictimUserId = 0;
	}
}

void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ResetAllState();
}

void Event_PlayerStateReset(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client >= 1 && client <= MaxClients)
	{
		ResetClientSample(client);
		ClearClientLure(client);
	}
}

void ClearClientLure(int client)
{
	if (client < 1 || client > MaxClients)
		return;
	g_iLureUserId[client] = 0;
	g_fLureExpireTime[client] = 0.0;
}

void ClearAllLureInternal()
{
	for (int i = 1; i <= MaxClients; i++)
		ClearClientLure(i);
}

void ResetClientSample(int client)
{
	g_iSampleUserId[client] = 0;
	g_fSampleTime[client] = 0.0;
	g_fLastPos[client][0] = 0.0;
	g_fLastPos[client][1] = 0.0;
	g_fLastPos[client][2] = 0.0;
	g_fVelEMA[client][0] = 0.0;
	g_fVelEMA[client][1] = 0.0;
	g_fVelEMA[client][2] = 0.0;
	g_bVelValid[client] = false;

	g_fEyeDirEMA[client][0] = 0.0;
	g_fEyeDirEMA[client][1] = 0.0;
	g_fEyeDirEMA[client][2] = 0.0;
	g_fEyePosLatest[client][0] = 0.0;
	g_fEyePosLatest[client][1] = 0.0;
	g_fEyePosLatest[client][2] = 0.0;
	g_bEyeValid[client] = false;

	g_iHistHead[client] = 0;
	g_iHistCount[client] = 0;
	for (int k = 0; k < WATCH_HISTORY_LEN; k++)
	{
		g_fHistTime[client][k] = 0.0;
	}
}

void ResetTeamAttack()
{
	g_fTeamAttackTime = 0.0;
	g_fTeamAttackPos[0] = 0.0;
	g_fTeamAttackPos[1] = 0.0;
	g_fTeamAttackPos[2] = 0.0;
	g_iTeamAttackVictimUserId = 0;
}

void ResetAllState()
{
	g_fLastSampleTime = 0.0;
	for (int i = 1; i <= MaxClients; i++)
		ResetClientSample(i);
	ClearAllLureInternal();
	ResetTeamAttack();
}

// ====================================================================================================
//					COOP ATTACK SIGNAL EVENTS
// ====================================================================================================
void Event_TeamAttackVictim(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_bCoopSignal)
		return;
	int victim = GetClientOfUserId(event.GetInt("victim"));
	RecordTeamAttack(victim);
}

void Event_TeamAttackUserId(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_bCoopSignal)
		return;

	// A dead Boomer can still cover Survivors in bile or cause an incap.
	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	bool infected = attacker > 0 && IsClientInGame(attacker) && L4D_GetClientTeam(attacker) == L4DTeam_Infected;
	if (StrEqual(name, "player_now_it"))
	{
		if (!event.GetBool("by_boomer") || !infected || L4D2_GetPlayerZombieClass(attacker) != L4D2ZombieClass_Boomer)
			return;
	}
	else if (!infected)
	{
		// The engine can credit a Boomer explosion to the Survivor who triggered it.
		char weapon[32];
		event.GetString("weapon", weapon, sizeof(weapon));
		if (!StrEqual(weapon, "boomer"))
			return;
	}
	RecordTeamAttack(GetClientOfUserId(event.GetInt("userid")));
}

void RecordTeamAttack(int victim)
{
	if (!IsAliveSurvivor(victim))
		return;

	g_fTeamAttackTime = GetGameTime();
	GetClientAbsOrigin(victim, g_fTeamAttackPos);
	g_iTeamAttackVictimUserId = GetClientUserId(victim);
}

// ====================================================================================================
//					20Hz CENTRALIZED O(S) SAMPLING
// ====================================================================================================
public void OnGameFrame()
{
	float now = GetGameTime();
	if (g_fLastSampleTime > 0.0 && now >= g_fLastSampleTime && (now - g_fLastSampleTime) < SAMPLE_INTERVAL)
		return;

	if (now < g_fLastSampleTime)
		ResetAllState();

	g_fLastSampleTime = now;

	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsAliveSurvivor(client))
		{
			SampleSurvivor(client, now);
		}
		else if (g_iSampleUserId[client] != 0)
		{
			ResetClientSample(client);
		}
	}
}

void SampleSurvivor(int client, float now)
{
	float pos[3], eyePos[3], eyeAngles[3], eyeDir[3];
	GetClientAbsOrigin(client, pos);
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAngles);
	GetAngleVectors(eyeAngles, eyeDir, NULL_VECTOR, NULL_VECTOR);
	if (NormalizeVector(eyeDir, eyeDir) <= 0.0)
	{
		eyeDir[0] = 1.0;
		eyeDir[1] = 0.0;
		eyeDir[2] = 0.0;
	}

	int userId = GetClientUserId(client);
	float lastTime = g_fSampleTime[client];
	float dt = now - lastTime;

	if (userId != g_iSampleUserId[client] || lastTime <= 0.0 || dt < 0.0 || dt > 1.0)
	{
		ResetClientSample(client);
		g_iSampleUserId[client] = userId;
		g_fSampleTime[client] = now;
		g_fLastPos[client] = pos;
		g_fEyePosLatest[client] = eyePos;
		g_fEyeDirEMA[client] = eyeDir;
		g_bEyeValid[client] = true;

		float initVel[3];
		GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", initVel);
		ClampVectorSpeed(initVel, VEL_TELEPORT_MAX);
		g_fVelEMA[client] = initVel;
		g_bVelValid[client] = false;

		PushWatchSample(client, now, eyePos, eyeDir);
		return;
	}

	if (dt < 0.001)
		return;

	// Displacement-based EMA velocity with teleport/warp rejection
	float instVel[3];
	instVel[0] = (pos[0] - g_fLastPos[client][0]) / dt;
	instVel[1] = (pos[1] - g_fLastPos[client][1]) / dt;
	instVel[2] = (pos[2] - g_fLastPos[client][2]) / dt;

	if (GetVectorLength(instVel) > VEL_TELEPORT_MAX)
	{
		g_fVelEMA[client][0] = 0.0;
		g_fVelEMA[client][1] = 0.0;
		g_fVelEMA[client][2] = 0.0;
		g_bVelValid[client] = false;
	}
	else if (!g_bVelValid[client])
	{
		g_fVelEMA[client] = instVel;
		g_bVelValid[client] = true;
	}
	else
	{
		float alpha = 1.0 - Exponential(-dt / VEL_EMA_TAU);
		for (int axis = 0; axis < 3; axis++)
			g_fVelEMA[client][axis] += (instVel[axis] - g_fVelEMA[client][axis]) * alpha;
	}
	g_fLastPos[client] = pos;

	// Exponentially smoothed 3D unit look direction
	float eyeAlpha = 1.0 - Exponential(-dt / EYE_EMA_TAU);
	float smoothed[3];
	for (int axis = 0; axis < 3; axis++)
		smoothed[axis] = g_fEyeDirEMA[client][axis] + (eyeDir[axis] - g_fEyeDirEMA[client][axis]) * eyeAlpha;
	if (NormalizeVector(smoothed, smoothed) <= 0.0)
		smoothed = eyeDir;

	g_fEyeDirEMA[client] = smoothed;
	g_fEyePosLatest[client] = eyePos;
	g_bEyeValid[client] = true;
	g_fSampleTime[client] = now;

	PushWatchSample(client, now, eyePos, smoothed);
}

void PushWatchSample(int client, float sampleTime, const float eyePos[3], const float eyeDir[3])
{
	int slot = g_iHistHead[client];
	g_fHistTime[client][slot] = sampleTime;
	g_fHistEyePos[client][slot] = eyePos;
	g_fHistEyeDir[client][slot] = eyeDir;

	g_iHistHead[client] = (slot + 1) % WATCH_HISTORY_LEN;
	if (g_iHistCount[client] < WATCH_HISTORY_LEN)
		g_iHistCount[client]++;
}

bool EnsureSurvivorSampleFresh(int survivor, float now)
{
	if (!IsAliveSurvivor(survivor))
		return false;

	int userId = GetClientUserId(survivor);
	if (!g_bEyeValid[survivor] || g_iSampleUserId[survivor] != userId
		|| g_fSampleTime[survivor] <= 0.0 || now < g_fSampleTime[survivor]
		|| (now - g_fSampleTime[survivor]) > 0.5)
	{
		SampleSurvivor(survivor, now);
	}
	return g_bEyeValid[survivor];
}

// ====================================================================================================
//					INTERNAL HELPERS
// ====================================================================================================
bool GetTargetVelocityInternal(int target, float vel[3])
{
	vel[0] = 0.0;
	vel[1] = 0.0;
	vel[2] = 0.0;

	if (!IsAlivePlayer(target))
		return false;

	float now = GetGameTime();
	if (GetClientTeam(target) == TEAM_SURVIVOR)
	{
		EnsureSurvivorSampleFresh(target, now);
		if (g_bVelValid[target] && g_iSampleUserId[target] == GetClientUserId(target))
		{
			vel = g_fVelEMA[target];
			return true;
		}
	}

	GetEntPropVector(target, Prop_Data, "m_vecAbsVelocity", vel);
	ClampVectorSpeed(vel, VEL_TELEPORT_MAX);
	return true;
}

bool IsSurvivorWatchingPointInternal(int survivor, const float pos[3], float maxAngleDeg, float debounceSec)
{
	if (!IsAliveSurvivor(survivor) || maxAngleDeg <= 0.0)
		return false;
	if (maxAngleDeg >= 180.0)
		return true;

	float now = GetGameTime();
	if (!EnsureSurvivorSampleFresh(survivor, now))
		return false;

	float cosLimit = Cosine(DegToRad(maxAngleDeg));

	float curEyePos[3], toPoint[3];
	GetClientEyePosition(survivor, curEyePos);
	MakeVectorFromPoints(curEyePos, pos, toPoint);
	if (NormalizeVector(toPoint, toPoint) > 0.0)
	{
		if (GetVectorDotProduct(g_fEyeDirEMA[survivor], toPoint) < cosLimit)
			return false;
	}

	if (debounceSec <= 0.0)
		return true;

	float debounce = debounceSec;
	if (debounce > WATCH_MAX_DEBOUNCE)
		debounce = WATCH_MAX_DEBOUNCE;

	float cutoff = now - debounce;
	int count = g_iHistCount[survivor];
	int head = g_iHistHead[survivor];

	for (int k = 0; k < count; k++)
	{
		int idx = head - 1 - k;
		if (idx < 0)
			idx += WATCH_HISTORY_LEN;

		float sampleTime = g_fHistTime[survivor][idx];
		if (sampleTime <= 0.0 || sampleTime > now)
			return false;

		MakeVectorFromPoints(g_fHistEyePos[survivor][idx], pos, toPoint);
		if (NormalizeVector(toPoint, toPoint) > 0.0)
		{
			if (GetVectorDotProduct(g_fHistEyeDir[survivor][idx], toPoint) < cosLimit)
				return false;
		}

		if (sampleTime <= cutoff)
		{
			return (now - sampleTime) <= (debounce + 0.25);
		}
	}

	return false;
}

void ClampVectorSpeed(float vec[3], float maxSpeed)
{
	float speed = GetVectorLength(vec);
	if (speed > maxSpeed && speed > 0.0)
	{
		float scale = maxSpeed / speed;
		vec[0] *= scale;
		vec[1] *= scale;
		vec[2] *= scale;
	}
}

bool IsAlivePlayer(int client)
{
	return client >= 1 && client <= MaxClients && IsClientInGame(client) && IsPlayerAlive(client);
}

bool IsAliveSurvivor(int client)
{
	return IsAlivePlayer(client) && GetClientTeam(client) == TEAM_SURVIVOR;
}

// ====================================================================================================
//					NATIVES
// ====================================================================================================
int Native_GetTargetVelocity(Handle plugin, int numParams)
{
	int target = GetNativeCell(1);
	float vel[3];
	bool ok = GetTargetVelocityInternal(target, vel);
	SetNativeArray(2, vel, 3);
	return ok;
}

int Native_PredictTargetPos(Handle plugin, int numParams)
{
	int target = GetNativeCell(1);
	float leadSec = GetNativeCell(2);
	float outPos[3];

	if (!IsAlivePlayer(target))
	{
		SetNativeArray(3, outPos, 3);
		return false;
	}

	float lead = leadSec;
	if (lead < 0.0)
		lead = 0.0;
	else if (lead > VEL_PREDICT_MAX_LEAD)
		lead = VEL_PREDICT_MAX_LEAD;

	float vel[3];
	GetClientAbsOrigin(target, outPos);
	GetTargetVelocityInternal(target, vel);

	float hSpeed = SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]);
	if (hSpeed > VEL_PREDICT_MAX_HORIZ && hSpeed > 0.0)
	{
		float scale = VEL_PREDICT_MAX_HORIZ / hSpeed;
		vel[0] *= scale;
		vel[1] *= scale;
	}

	outPos[0] += vel[0] * lead;
	outPos[1] += vel[1] * lead;

	if ((GetEntityFlags(target) & FL_ONGROUND) != 0)
	{
		float dz = vel[2] * lead;
		if (dz > VEL_PREDICT_MAX_Z_DELTA)
			dz = VEL_PREDICT_MAX_Z_DELTA;
		else if (dz < -VEL_PREDICT_MAX_Z_DELTA)
			dz = -VEL_PREDICT_MAX_Z_DELTA;
		outPos[2] += dz;
	}

	SetNativeArray(3, outPos, 3);
	return true;
}

int Native_IsSurvivorWatchingPoint(Handle plugin, int numParams)
{
	int survivor = GetNativeCell(1);
	float pos[3];
	GetNativeArray(2, pos, 3);
	float maxAngleDeg = GetNativeCell(3);
	float debounceSec = GetNativeCell(4);

	return IsSurvivorWatchingPointInternal(survivor, pos, maxAngleDeg, debounceSec);
}

int Native_IsSurvivorWatchingClient(Handle plugin, int numParams)
{
	int survivor = GetNativeCell(1);
	int attacker = GetNativeCell(2);
	float maxAngleDeg = GetNativeCell(3);
	float debounceSec = GetNativeCell(4);

	if (!IsAliveSurvivor(survivor) || !IsAlivePlayer(attacker) || survivor == attacker)
		return false;

	float attackerEye[3];
	GetClientEyePosition(attacker, attackerEye);
	return IsSurvivorWatchingPointInternal(survivor, attackerEye, maxAngleDeg, debounceSec);
}

int Native_GetRecentTeamAttack(Handle plugin, int numParams)
{
	float zeroPos[3];
	if (!g_bCoopSignal || g_fTeamAttackTime <= 0.0)
	{
		SetNativeCellRef(1, 0.0);
		SetNativeArray(2, zeroPos, 3);
		SetNativeCellRef(3, 0);
		return false;
	}

	float now = GetGameTime();
	float age = now - g_fTeamAttackTime;
	if (age < 0.0 || age > TEAM_ATTACK_MAX_AGE)
	{
		if (age < 0.0)
			ResetTeamAttack();
		SetNativeCellRef(1, 0.0);
		SetNativeArray(2, zeroPos, 3);
		SetNativeCellRef(3, 0);
		return false;
	}

	int victim = 0;
	float pos[3];
	pos = g_fTeamAttackPos;

	if (g_iTeamAttackVictimUserId > 0)
	{
		int client = GetClientOfUserId(g_iTeamAttackVictimUserId);
		if (IsAliveSurvivor(client))
		{
			victim = client;
			GetClientAbsOrigin(client, pos);
		}
	}

	SetNativeCellRef(1, age);
	SetNativeArray(2, pos, 3);
	SetNativeCellRef(3, victim);
	return true;
}

int Native_StartAbilityTimer(Handle plugin, int numParams)
{
	int ability = GetNativeCell(1);
	float duration = GetNativeCell(2);
	float timestamp = GetNativeCell(3);

	if (ability <= MaxClients || !IsValidEntity(ability)
		|| !HasEntProp(ability, Prop_Send, "m_timestamp")
		|| !HasEntProp(ability, Prop_Send, "m_owner"))
	{
		return false;
	}

	// Keep the SDKCall and fallback paths consistent: a timestamp of 0 means "use duration"
	// for the HUD/m_duration value, so normalize it before handing it to the engine as well.
	if (timestamp == 0.0)
		timestamp = duration;

	if (g_hSDK_StartActivationTimer != null)
	{
		SDKCall(g_hSDK_StartActivationTimer, ability, duration, timestamp);
		return true;
	}

	SetEntPropFloat(ability, Prop_Send, "m_timestamp", GetGameTime() + duration);
	if (HasEntProp(ability, Prop_Send, "m_duration"))
		SetEntPropFloat(ability, Prop_Send, "m_duration", timestamp);
	return true;
}

int Native_EndCharge(Handle plugin, int numParams)
{
	int ability = GetNativeCell(1);
	if (g_hSDK_EndCharge == null || ability <= MaxClients || !IsValidEntity(ability))
		return false;

	char classname[32];
	GetEntityClassname(ability, classname, sizeof(classname));
	if (!StrEqual(classname, "ability_charge"))
		return false;

	if (!HasEntProp(ability, Prop_Send, "m_isCharging")
		|| GetEntProp(ability, Prop_Send, "m_isCharging") == 0)
	{
		return false;
	}

	SDKCall(g_hSDK_EndCharge, ability);
	return true;
}

int Native_IsSurvivorInvulnerable(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	return IsSurvivorInvulnerableInternal(client);
}

int Native_SetLureState(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	bool active = view_as<bool>(GetNativeCell(2));
	float maxDuration = view_as<float>(GetNativeCell(3));

	if (client < 1 || client > MaxClients)
		return 0;

	if (!active || !IsClientInGame(client) || !IsPlayerAlive(client) || GetClientTeam(client) != TEAM_INFECTED)
	{
		ClearClientLure(client);
		return 0;
	}

	if (maxDuration < 1.0) maxDuration = 1.0;
	else if (maxDuration > 30.0) maxDuration = 30.0;

	g_iLureUserId[client] = GetClientUserId(client);
	g_fLureExpireTime[client] = GetGameTime() + maxDuration;
	return 1;
}

int Native_ClearAllLure(Handle plugin, int numParams)
{
	ClearAllLureInternal();
	return 0;
}

int Native_IsLureActive(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	return IsLureActiveInternal(client);
}

bool IsLureActiveInternal(int client)
{
	if (client < 1 || client > MaxClients)
		return false;

	int storedUid = g_iLureUserId[client];
	if (storedUid == 0)
		return false;

	if (!IsClientInGame(client) || !IsPlayerAlive(client) || GetClientTeam(client) != TEAM_INFECTED)
	{
		ClearClientLure(client);
		return false;
	}

	if (GetClientUserId(client) != storedUid)
	{
		ClearClientLure(client);
		return false;
	}

	float now = GetGameTime();
	if (g_fLureExpireTime[client] <= 0.0 || now >= g_fLureExpireTime[client])
	{
		ClearClientLure(client);
		return false;
	}

	return true;
}

bool IsSurvivorInvulnerableInternal(int client)
{
	if (!IsAliveSurvivor(client))
		return false;

	if (g_hSDK_IsInvulnerable != null)
	{
		return view_as<bool>(SDKCall(g_hSDK_IsInvulnerable, client));
	}

	if (GetFeatureStatus(FeatureType_Native, "L4D2Direct_GetInvulnerabilityTimer") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "CTimer_HasStarted") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "CTimer_IsElapsed") == FeatureStatus_Available)
	{
		CountdownTimer timer = L4D2Direct_GetInvulnerabilityTimer(client);
		if (timer != CTimer_Null && CTimer_HasStarted(timer) && !CTimer_IsElapsed(timer))
			return true;
	}

	return false;
}

// ====================================================================================================
//					DIAGNOSTIC COMMAND
// ====================================================================================================
Action Cmd_Status(int client, int args)
{
	int lureCount = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsLureActiveInternal(i))
			lureCount++;
	}
	PrintStatusLine(client, "[anne_ai_blackboard] v%s coop_signal=%d active_lures=%d sdk(StartTimer=%d EndCharge=%d IsInvuln=%d)",
		PLUGIN_VERSION,
		g_bCoopSignal ? 1 : 0,
		lureCount,
		g_hSDK_StartActivationTimer != null ? 1 : 0,
		g_hSDK_EndCharge != null ? 1 : 0,
		g_hSDK_IsInvulnerable != null ? 1 : 0);

	float now = GetGameTime();
	if (g_bCoopSignal && g_fTeamAttackTime > 0.0 && now >= g_fTeamAttackTime && (now - g_fTeamAttackTime) <= TEAM_ATTACK_MAX_AGE)
	{
		int v = g_iTeamAttackVictimUserId > 0 ? GetClientOfUserId(g_iTeamAttackVictimUserId) : 0;
		PrintStatusLine(client, "  coopAttack: age=%.2fs victim=%d pos=(%.0f,%.0f,%.0f)",
			now - g_fTeamAttackTime, v, g_fTeamAttackPos[0], g_fTeamAttackPos[1], g_fTeamAttackPos[2]);
	}
	else
	{
		PrintStatusLine(client, "  coopAttack: none");
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsAliveSurvivor(i))
			continue;
		float hSpeed = SquareRoot(g_fVelEMA[i][0] * g_fVelEMA[i][0] + g_fVelEMA[i][1] * g_fVelEMA[i][1]);
		PrintStatusLine(client, "  survivor %N: velValid=%d hSpeed=%.1f hist=%d invuln=%d",
			i, g_bVelValid[i] ? 1 : 0, hSpeed, g_iHistCount[i],
			IsSurvivorInvulnerableInternal(i) ? 1 : 0);
	}
	return Plugin_Handled;
}

void PrintStatusLine(int client, const char[] format, any ...)
{
	char buffer[256];
	VFormat(buffer, sizeof(buffer), format, 3);
	if (client > 0 && IsClientInGame(client))
		PrintToConsole(client, "%s", buffer);
	else
		PrintToServer("%s", buffer);
}
