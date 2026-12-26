#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <dhooks>
#include <left4dhooks>

#include <sourcescramble>

ArrayList gNeriPatches;
DynamicDetour gTongueReadyDetour;

ConVar gCvarNeriPatches;
bool gNeriPatchesEnabled;
int gTongueStateOffset = -1;
int gCachedAbilityRef[MAXPLAYERS + 1] = { INVALID_ENT_REFERENCE, ... };
bool gCachedAbilityHasTongueState[MAXPLAYERS + 1];

public void OnPluginStart()
{
	gNeriPatches = new ArrayList();
	gCvarNeriPatches = CreateConVar("l4d_air_abilities_patch_neri", "0", "Enable Anne-Neri smoker/boomer/charger air ability patches.", FCVAR_NONE, true, 0.0, true, 1.0);
	gCvarNeriPatches.AddChangeHook(OnNeriPatchesChanged);

	gTongueStateOffset = FindSendPropInfo("CTongue", "m_tongueState");
	ResetAllCachedAbilityState();

	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_death", Event_PlayerDeath);
	
	GameData data = new GameData("l4d2_air_data");
	LoadNeriPatches(data);
	gTongueReadyDetour = DynamicDetour.FromConf(data, "CTongue::IsAbilityReadyToFire");
	if ( !gTongueReadyDetour || !gTongueReadyDetour.Enable(Hook_Post, DTR_TongueIsAbilityReadyToFire_Post) )
		LogMessage("Failed to detour \"CTongue::IsAbilityReadyToFire\". Smokers can still fire from ladders.");
	delete data;

	SetNeriPatches(gCvarNeriPatches.BoolValue);
}

public void OnMapEnd()
{
	ResetAllCachedAbilityState();
}

public void OnClientPutInServer(int client)
{
	ResetClientAbilityState(client);
}

public void OnClientDisconnect(int client)
{
	ResetClientAbilityState(client);
}

void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ResetAllCachedAbilityState();
}

void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	ResetClientAbilityState(client);
}

void ResetClientAbilityState(int client)
{
	if (client <= 0 || client > MaxClients)
		return;

	gCachedAbilityRef[client] = INVALID_ENT_REFERENCE;
	gCachedAbilityHasTongueState[client] = false;
}

void ResetAllCachedAbilityState()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		gCachedAbilityRef[i] = INVALID_ENT_REFERENCE;
		gCachedAbilityHasTongueState[i] = false;
	}
}

public void OnPluginEnd()
{
	DisablePatches(gNeriPatches);
	gNeriPatches = null;
	gNeriPatchesEnabled = false;
}

void OnNeriPatchesChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	SetNeriPatches(convar.BoolValue);
}

void LoadNeriPatches(GameData data)
{
	static const char names[][] =
	{
		"vomit",
		"tongue_update_attach_state",
		"tongue_ability",
		"charger"
	};

	for (int i; i < sizeof names; i++)
	{
		CreatePatch(data, names[i], gNeriPatches, false);
	}
}

void CreatePatch(GameData data, const char[] name, ArrayList patches, bool enable)
{
	MemoryPatch patch = MemoryPatch.CreateFromConf(data, name);
	
	if ( !patch )
	{
		LogMessage("Failed to create patch for \"%s\". Skiping...", name);
		return;
	}
	else if ( !patch.Validate() ) 
	{
		LogMessage("Failed to verify patch for \"%s\". Skiping...", name);
		return;
	}
	
	if ( enable && !patch.Enable() )
	{
		LogMessage("Failed to enable patch for \"%s\". Skiping...", name);
		return;
	}

	patches.Push(patch);
}

void SetNeriPatches(bool enable)
{
	if (enable == gNeriPatchesEnabled)
		return;

	for (int i; i < gNeriPatches.Length; i++)
	{
		MemoryPatch patch = view_as<MemoryPatch>(gNeriPatches.Get(i));
		if (enable)
		{
			if (!patch.Enable())
				LogMessage("Failed to enable Anne-Neri air ability patch %d.", i);
		}
		else
		{
			patch.Disable();
		}
	}

	gNeriPatchesEnabled = enable;
}

// Air pulls are air pulls, never ladder pulls, on every tier. The Neri patches drop the FL_ONGROUND check on
// firing, and even vanilla lets a smoker mounted at the foot of a ladder fire, so on a ladder the tongue is
// never ready.
MRESReturn DTR_TongueIsAbilityReadyToFire_Post(int pThis, DHookReturn hReturn)
{
	if (!hReturn.Value)
		return MRES_Ignored;

	int owner = GetEntPropEnt(pThis, Prop_Send, "m_owner");
	if (owner < 1 || owner > MaxClients || GetEntityMoveType(owner) != MOVETYPE_LADDER)
		return MRES_Ignored;

	hReturn.Value = false;
	return MRES_Supercede;
}

// At activation the bot may have left the ledge since RunCmd. Never cancel an
// attack already in progress, or treat an explosion as a new vomit.
Action CheckAirStart(int client, const char[] option)
{
	if (client < 1 || client > MaxClients || !IsClientInGame(client) || !IsFakeClient(client))
		return Plugin_Continue;
	if (GetEntityMoveType(client) == MOVETYPE_LADDER)
		return Plugin_Handled;
	if (GetEntityFlags(client) & FL_ONGROUND)
		return Plugin_Continue;
	if (!gNeriPatchesEnabled)
		return Plugin_Handled;
	ConVar enabled = FindConVar(option);
	return enabled != null && enabled.BoolValue ? Plugin_Continue : Plugin_Handled;
}

public Action L4D_ActivateAbility_Smoker(int client, int ability)
{
	return CheckAirStart(client, "ai_smoker3_jump_pull");
}

public Action L4D_ActivateAbility_Boomer(int client, int ability)
{
	return CheckAirStart(client, "ai_BoomerJumpVomit");
}

public Action L4D2_ActivateAbility_Charger(int client, int ability)
{
	return CheckAirStart(client, "ai_charger3_air_charge");
}

// Solid walls, moving brushes, and unbroken windows; excludes CONTENTS_GRATE
// (chainlink fences/railings/grates), CONTENTS_OPAQUE (non-solid foliage/LOS
// blockers), and CONTENTS_MONSTER (players/NPCs).
#define TONGUE_GRAB_MASK (CONTENTS_SOLID | CONTENTS_MOVEABLE | CONTENTS_WINDOW)

bool TongueObstacle(int entity, int mask)
{
	if (entity == 0)
		return true;
	if (entity <= MaxClients)
		return false;

	// Ignore debris, dropped weapons, projectiles, and passable/non-solid groups.
	if (HasEntProp(entity, Prop_Send, "m_CollisionGroup"))
	{
		switch (GetEntProp(entity, Prop_Send, "m_CollisionGroup"))
		{
			case 1, 2, 11, 13, 15, 16, 17:
				return false;
		}
	}

	char classname[32];
	GetEntityClassname(entity, classname, sizeof(classname));
	if (StrEqual(classname, "infected")
		|| StrEqual(classname, "witch")
		|| StrEqual(classname, "env_physics_blocker")
		|| StrEqual(classname, "env_player_blocker")
		|| StrEqual(classname, "func_playerinfected_clip")
		|| StrEqual(classname, "func_playerghostinfected_clip")
		|| StrEqual(classname, "tank_rock")
		|| StrEqual(classname, "prop_ragdoll")
		|| strncmp(classname, "weapon_", 7) == 0)
	{
		return false;
	}

	return true;
}

bool TongueLineClear(const float start[3], const float end[3])
{
	TR_TraceRayFilter(start, end, TONGUE_GRAB_MASK, RayType_EndPoint, TongueObstacle);
	return !TR_DidHit();
}

// Test multiple points on the actual victim at grab time, independent of cached
// AI sight. Excludes grates and samples shoulders/head sides so thin poles,
// railings, crouching, or peeking corners do not falsely swallow valid grabs.
// Attached tongue bending/breaking is left to the engine and l4d_tongue_bend_fix.
bool TongueBlocked(int smoker, int victim)
{
	float mouth[3], eye[3], origin[3], target[3];
	GetClientEyePosition(smoker, mouth);
	GetClientEyePosition(victim, eye);
	if (TongueLineClear(mouth, eye))
		return false;

	GetClientAbsOrigin(victim, origin);
	float height = eye[2] - origin[2];
	float chestZ = height > 0.0 ? (origin[2] + height * 0.65) : eye[2];

	target[0] = origin[0];
	target[1] = origin[1];
	target[2] = chestZ;
	if (TongueLineClear(mouth, target))
		return false;

	float dx = origin[0] - mouth[0];
	float dy = origin[1] - mouth[1];
	float horizDist = SquareRoot(dx * dx + dy * dy);
	if (horizDist > 1.0)
	{
		float perpX = -dy / horizDist;
		float perpY = dx / horizDist;

		// Lateral shoulder checks (within the 16u player hull) for thin poles / corner peeks.
		target[0] = origin[0] + perpX * 12.0;
		target[1] = origin[1] + perpY * 12.0;
		target[2] = chestZ;
		if (TongueLineClear(mouth, target))
			return false;

		target[0] = origin[0] - perpX * 12.0;
		target[1] = origin[1] - perpY * 12.0;
		target[2] = chestZ;
		if (TongueLineClear(mouth, target))
			return false;

		// Lateral head checks for narrow vertical bars in front of low cover.
		target[0] = eye[0] + perpX * 8.0;
		target[1] = eye[1] + perpY * 8.0;
		target[2] = eye[2];
		if (TongueLineClear(mouth, target))
			return false;

		target[0] = eye[0] - perpX * 8.0;
		target[1] = eye[1] - perpY * 8.0;
		target[2] = eye[2];
		if (TongueLineClear(mouth, target))
			return false;
	}

	return true;
}

public Action L4D_OnGrabWithTongue(int victim, int attacker)
{
	if (attacker < 1 || attacker > MaxClients || !IsClientInGame(attacker)
		|| victim < 1 || victim > MaxClients || !IsClientInGame(victim))
		return Plugin_Continue;
	return TongueBlocked(attacker, victim) ? Plugin_Handled : Plugin_Continue;
}

// Vanilla roots a smoker whose tongue is out only by capping its run speed at 1.0 and stripping jump/duck
// (CTerrorGameMovement::CheckParameters). Move input survives, so a smoker pressed against a ladder still
// mounts it and climbs at the fixed ladder speed while it drags its victim; the Neri patches also drop the
// "left the ground" tongue break. Drop all move input while the tongue is out, and still let go of a victim
// if the smoker ends up on a ladder anyway.
public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3])
{
	if (GetClientTeam(client) != 3 || !IsPlayerAlive(client) || GetEntProp(client, Prop_Send, "m_zombieClass") != 1 || !IsTongueOut(client))
		return Plugin_Continue;

	int victim = GetEntPropEnt(client, Prop_Send, "m_tongueVictim");
	if (victim > 0 && victim <= MaxClients && IsClientInGame(victim) && GetEntityMoveType(client) == MOVETYPE_LADDER)
		L4D_Smoker_ReleaseVictim(victim, client);

	buttons &= ~(IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
	vel[0] = 0.0;
	vel[1] = 0.0;
	vel[2] = 0.0;
	return Plugin_Changed;
}

// Same window as CTongue::IsTongueActive(), the one vanilla uses to root the smoker.
bool IsTongueOut(int client)
{
	int ability = GetEntPropEnt(client, Prop_Send, "m_customAbility");
	if (ability > MaxClients)
	{
		int abilityRef = EntIndexToEntRef(ability);
		if (abilityRef != gCachedAbilityRef[client])
		{
			gCachedAbilityRef[client] = abilityRef;
			if (gTongueStateOffset > 0)
			{
				char netclass[32];
				gCachedAbilityHasTongueState[client] =
					GetEntityNetClass(ability, netclass, sizeof(netclass)) && StrEqual(netclass, "CTongue");
			}
			else
			{
				gCachedAbilityHasTongueState[client] = HasEntProp(ability, Prop_Send, "m_tongueState");
			}
		}

		if (gCachedAbilityHasTongueState[client])
		{
			if (gTongueStateOffset > 0)
				return GetEntData(ability, gTongueStateOffset) != 0;

			return GetEntProp(ability, Prop_Send, "m_tongueState") != 0;
		}
	}
	else if (gCachedAbilityRef[client] != INVALID_ENT_REFERENCE)
	{
		gCachedAbilityRef[client] = INVALID_ENT_REFERENCE;
		gCachedAbilityHasTongueState[client] = false;
	}

	return GetEntPropEnt(client, Prop_Send, "m_tongueVictim") > 0;
}

void DisablePatches(ArrayList patches)
{
	if (patches == null)
		return;

	for (int i; i < patches.Length; i++)
	{
		MemoryPatch patch = view_as<MemoryPatch>(patches.Get(i));
		patch.Disable();
		delete patch;
	}

	delete patches;
}
