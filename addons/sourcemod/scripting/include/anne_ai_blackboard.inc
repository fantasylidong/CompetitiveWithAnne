#if defined _anne_ai_blackboard_included
	#endinput
#endif
#define _anne_ai_blackboard_included

#include <sdktools>

#define ANNE_AI_BLACKBOARD_LIBRARY "anne_ai_blackboard"

/**
 * Retrieves the smoothed 3D velocity vector of a target player from the shared AI blackboard.
 * Falls back to clamped engine velocity before the smoothing window warms up.
 *
 * @param target    Client index.
 * @param vel       Output 3D velocity vector (units/sec).
 * @return          True if target is a valid living player and vel was populated, false otherwise.
 */
native bool AnneAI_GetTargetVelocity(int target, float vel[3]);

/**
 * Predicts a target player's future world origin using the blackboard's smoothed velocity.
 * Clamps lead time and speed to prevent teleport/knockback spikes from overshooting.
 *
 * @param target    Client index.
 * @param leadSec   Lead time in seconds (clamped internally to [0.0, 1.5]).
 * @param outPos    Output predicted world origin.
 * @return          True if target is a valid living player and outPos was populated, false otherwise.
 */
native bool AnneAI_PredictTargetPos(int target, float leadSec, float outPos[3]);

/**
 * Checks whether a survivor's EMA-smoothed view direction is within maxAngleDeg of a 3D world point.
 * When debounceSec > 0.0, requires the survivor's view to remain within the cone across the recent
 * O(S) sample history covering debounceSec seconds.
 *
 * @param survivor      Survivor client index.
 * @param pos           Target 3D world position.
 * @param maxAngleDeg   Maximum 3D half-angle in degrees.
 * @param debounceSec   Optional continuous watch duration required (seconds, 0.0 = EMA only).
 * @return              True if watching, false otherwise.
 */
native bool AnneAI_IsSurvivorWatchingPoint(int survivor, const float pos[3], float maxAngleDeg, float debounceSec = 0.0);

/**
 * Checks whether a survivor's EMA-smoothed view direction is within maxAngleDeg of an attacker's eyes.
 *
 * @param survivor      Survivor client index.
 * @param attacker      Attacker client index.
 * @param maxAngleDeg   Maximum 3D half-angle in degrees.
 * @param debounceSec   Optional continuous watch duration required (seconds, 0.0 = EMA only).
 * @return              True if watching, false otherwise.
 */
native bool AnneAI_IsSurvivorWatchingClient(int survivor, int attacker, float maxAngleDeg, float debounceSec = 0.0);

/**
 * Returns the most recent cross-SI team attack signal (pounce/ride/tongue/charge/bile/incap)
 * when anne_ai_coop_signal is enabled.
 *
 * @param ageSec    Output elapsed time in seconds since the attack event.
 * @param pos       Output world position of the attack/victim.
 * @param victim    Output victim survivor client index (0 if no longer valid/alive).
 * @return          True if a recent team attack signal is active, false otherwise.
 */
native bool AnneAI_GetRecentTeamAttack(float &ageSec, float pos[3], int &victim);

/**
 * Calls CBaseAbility::StartActivationTimer(duration, timestamp) on an ability entity,
 * falling back safely to writing m_timestamp / m_duration netprops when SDKCall is unavailable.
 *
 * @param ability   CBaseAbility entity index.
 * @param duration  Cooldown duration in seconds from current game time.
 * @param timestamp Optional display/bar duration override (0.0 = use duration).
 * @return          True if applied, false if ability entity is invalid.
 */
native bool AnneAI_StartAbilityTimer(int ability, float duration, float timestamp);

/**
 * Calls CCharge::EndCharge() on an active ability_charge entity.
 * Safely returns false when the entity is not actively charging or SDKCall is unavailable.
 *
 * @param ability   ability_charge entity index.
 * @return          True if EndCharge was invoked on an active charge, false otherwise.
 */
native bool AnneAI_EndCharge(int ability);

/**
 * Checks whether a survivor is currently invulnerable (engine CTerrorPlayer::IsInvulnerable
 * with safe left4dhooks InvulnerabilityTimer fallback).
 *
 * @param client    Survivor client index.
 * @return          True if invulnerable, false otherwise.
 */
native bool AnneAI_IsSurvivorInvulnerable(int client);

/**
 * Marks or clears an AI special infected as an active anti-bait perimeter lure probe.
 * Automatically expires after maxDuration seconds as a failsafe against plugin reload.
 *
 * @param client       Infected client index.
 * @param active       True to enter lure mode, false to exit lure mode.
 * @param maxDuration  Failsafe maximum lure lifetime in seconds (clamped to [1.0, 30.0]).
 */
native void AnneAI_SetLureState(int client, bool active, float maxDuration = 12.0);

/**
 * Clears lure mode for all infected clients immediately.
 */
native void AnneAI_ClearAllLure();

/**
 * Checks whether an infected client is currently in active anti-bait perimeter lure mode.
 *
 * @param client    Infected client index.
 * @return          True if actively lurking as a lure probe, false otherwise.
 */
native bool AnneAI_IsLureActive(int client);

public SharedPlugin __pl_anne_ai_blackboard =
{
	name = ANNE_AI_BLACKBOARD_LIBRARY,
	file = "anne_ai_blackboard.smx",
#if defined REQUIRE_PLUGIN
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_anne_ai_blackboard_SetNTVOptional()
{
	MarkNativeAsOptional("AnneAI_GetTargetVelocity");
	MarkNativeAsOptional("AnneAI_PredictTargetPos");
	MarkNativeAsOptional("AnneAI_IsSurvivorWatchingPoint");
	MarkNativeAsOptional("AnneAI_IsSurvivorWatchingClient");
	MarkNativeAsOptional("AnneAI_GetRecentTeamAttack");
	MarkNativeAsOptional("AnneAI_StartAbilityTimer");
	MarkNativeAsOptional("AnneAI_EndCharge");
	MarkNativeAsOptional("AnneAI_IsSurvivorInvulnerable");
	MarkNativeAsOptional("AnneAI_SetLureState");
	MarkNativeAsOptional("AnneAI_ClearAllLure");
	MarkNativeAsOptional("AnneAI_IsLureActive");
}
#endif

// ====================================================================================================
//					OPTIONAL FALLBACK WRAPPERS
// ====================================================================================================

stock bool AnneAI_IsBlackboardAvailable()
{
	return LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY);
}

stock bool AnneAI_GetTargetVelocitySafe(int target, float vel[3])
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_GetTargetVelocity") == FeatureStatus_Available)
	{
		return AnneAI_GetTargetVelocity(target, vel);
	}

	vel[0] = vel[1] = vel[2] = 0.0;
	if (target < 1 || target > MaxClients || !IsClientInGame(target) || !IsPlayerAlive(target))
		return false;

	GetEntPropVector(target, Prop_Data, "m_vecAbsVelocity", vel);
	return true;
}

stock bool AnneAI_PredictTargetPosSafe(int target, float leadSec, float outPos[3])
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_PredictTargetPos") == FeatureStatus_Available)
	{
		return AnneAI_PredictTargetPos(target, leadSec, outPos);
	}

	outPos[0] = outPos[1] = outPos[2] = 0.0;
	if (target < 1 || target > MaxClients || !IsClientInGame(target) || !IsPlayerAlive(target))
		return false;

	float vel[3];
	GetClientAbsOrigin(target, outPos);
	GetEntPropVector(target, Prop_Data, "m_vecAbsVelocity", vel);
	float lead = leadSec;
	if (lead < 0.0) lead = 0.0;
	else if (lead > 1.5) lead = 1.5;

	float hSpeed = SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]);
	if (hSpeed > 600.0 && hSpeed > 0.0)
	{
		float scale = 600.0 / hSpeed;
		vel[0] *= scale;
		vel[1] *= scale;
	}
	outPos[0] += vel[0] * lead;
	outPos[1] += vel[1] * lead;
	return true;
}

stock bool AnneAI_IsSurvivorWatchingPointSafe(int survivor, const float pos[3], float maxAngleDeg, float debounceSec = 0.0)
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_IsSurvivorWatchingPoint") == FeatureStatus_Available)
	{
		return AnneAI_IsSurvivorWatchingPoint(survivor, pos, maxAngleDeg, debounceSec);
	}

	if (survivor < 1 || survivor > MaxClients || !IsClientInGame(survivor)
		|| GetClientTeam(survivor) != 2 || !IsPlayerAlive(survivor) || maxAngleDeg <= 0.0)
		return false;
	if (maxAngleDeg >= 180.0)
		return true;

	float eyeAngles[3], lookDir[3], eyePos[3], toPoint[3];
	GetClientEyeAngles(survivor, eyeAngles);
	GetAngleVectors(eyeAngles, lookDir, NULL_VECTOR, NULL_VECTOR);
	GetClientEyePosition(survivor, eyePos);
	MakeVectorFromPoints(eyePos, pos, toPoint);
	if (NormalizeVector(toPoint, toPoint) <= 0.0)
		return true;

	float dot = GetVectorDotProduct(lookDir, toPoint);
	if (dot > 1.0) dot = 1.0;
	else if (dot < -1.0) dot = -1.0;
	return dot >= Cosine(DegToRad(maxAngleDeg));
}

stock bool AnneAI_IsSurvivorWatchingClientSafe(int survivor, int attacker, float maxAngleDeg, float debounceSec = 0.0)
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_IsSurvivorWatchingClient") == FeatureStatus_Available)
	{
		return AnneAI_IsSurvivorWatchingClient(survivor, attacker, maxAngleDeg, debounceSec);
	}

	if (attacker < 1 || attacker > MaxClients || !IsClientInGame(attacker) || !IsPlayerAlive(attacker))
		return false;

	float attackerEye[3];
	GetClientEyePosition(attacker, attackerEye);
	return AnneAI_IsSurvivorWatchingPointSafe(survivor, attackerEye, maxAngleDeg, debounceSec);
}

stock bool AnneAI_GetRecentTeamAttackSafe(float &ageSec, float pos[3], int &victim)
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_GetRecentTeamAttack") == FeatureStatus_Available)
	{
		return AnneAI_GetRecentTeamAttack(ageSec, pos, victim);
	}

	ageSec = 0.0;
	pos[0] = pos[1] = pos[2] = 0.0;
	victim = 0;
	return false;
}

stock bool AnneAI_StartAbilityTimerSafe(int ability, float duration, float timestamp = 0.0)
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_StartAbilityTimer") == FeatureStatus_Available)
	{
		return AnneAI_StartAbilityTimer(ability, duration, timestamp);
	}

	if (ability <= MaxClients || !IsValidEntity(ability) || !HasEntProp(ability, Prop_Send, "m_timestamp"))
		return false;

	SetEntPropFloat(ability, Prop_Send, "m_timestamp", GetGameTime() + duration);
	if (HasEntProp(ability, Prop_Send, "m_duration"))
		SetEntPropFloat(ability, Prop_Send, "m_duration", timestamp != 0.0 ? timestamp : duration);
	return true;
}

stock bool AnneAI_EndChargeSafe(int ability)
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_EndCharge") == FeatureStatus_Available)
	{
		return AnneAI_EndCharge(ability);
	}
	return false;
}

stock bool AnneAI_IsSurvivorInvulnerableSafe(int client)
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_IsSurvivorInvulnerable") == FeatureStatus_Available)
	{
		return AnneAI_IsSurvivorInvulnerable(client);
	}
	return false;
}

stock void AnneAI_SetLureStateSafe(int client, bool active, float maxDuration = 12.0)
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_SetLureState") == FeatureStatus_Available)
	{
		AnneAI_SetLureState(client, active, maxDuration);
	}
}

stock void AnneAI_ClearAllLureSafe()
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_ClearAllLure") == FeatureStatus_Available)
	{
		AnneAI_ClearAllLure();
	}
}

stock bool AnneAI_IsLureActiveSafe(int client)
{
	if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneAI_IsLureActive") == FeatureStatus_Available)
	{
		return AnneAI_IsLureActive(client);
	}
	return false;
}
