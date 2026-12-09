#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <left4dhooks>

#define PLUGIN_VERSION "2.2"
#define OVERHAND_START_Z 60.0
#define OVERHAND_CLEAR_Z 124.0
#define OVERHAND_FORWARD_Z 112.0
#define OVERHAND_FORWARD_DIST 64.0

public Plugin myinfo = 
{
	name = "[L4D & 2] Smart AI Rock",
	author = "Forgetest, CanadaRox (Original author)",
	description = "Prevent underhand rocks and fix sticking aim after throws for AI Tanks.",
	version = PLUGIN_VERSION,
	url = "https://github.com/Target5150/MoYu_Server_Stupid_Plugins"
};

methodmap PlayerBody
{
	property CountdownTimer m_lookAtExpireTimer {
		public get() {
			return view_as<CountdownTimer>(
				view_as<Address>(this) + view_as<Address>(100)
			);
		}
	}
}

public void L4D_TankRock_OnRelease_Post(int tank, int rock, const float vecPos[3], const float vecAng[3], const float vecVel[3], const float vecRot[3])
{
	if (!IsFakeClient(tank))
		return;
	
	int ability = GetEntPropEnt(tank, Prop_Send, "m_customAbility");
	if (ability == -1)
		return;
	
	CountdownTimer throwTimer = CThrow__GetThrowTimer(ability);
	float flThrowEndTime = CTimer_GetTimestamp(throwTimer);
	
	CreateTimer(flThrowEndTime - GetGameTime() + 0.01, Timer_ExpireLookAt, GetClientUserId(tank), TIMER_FLAG_NO_MAPCHANGE);
}

Action Timer_ExpireLookAt(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (!client || !IsClientInGame(client)) // gone
		return Plugin_Stop;
	
	if (GetClientTeam(client) != 3) // taken over
		return Plugin_Stop;
	
	if (L4D_IsPlayerIncapacitated(client) || !IsPlayerAlive(client)) // dead
		return Plugin_Stop;
	
	PlayerBody pBody = Tank__GetBodyInterface(client);
	CTimer_SetTimestamp(pBody.m_lookAtExpireTimer, GetGameTime());
	
	return Plugin_Stop;
}

PlayerBody Tank__GetBodyInterface(int tank)
{
	static int s_iOffs_m_playerBody = -1;
	if (s_iOffs_m_playerBody == -1)
		s_iOffs_m_playerBody = FindSendPropInfo("SurvivorBot"/* lol */, "m_humanSpectatorEntIndex") + 12 - 4 * view_as<int>(L4D_IsEngineLeft4Dead2());
	
	return view_as<PlayerBody>(
		LoadFromAddress(GetEntityAddress(tank) + view_as<Address>(s_iOffs_m_playerBody), NumberType_Int32)
	);
}

CountdownTimer CThrow__GetThrowTimer(int ability)
{
	static int s_iOffs_m_throwTimer = -1;
	if (s_iOffs_m_throwTimer == -1)
		s_iOffs_m_throwTimer = FindSendPropInfo("CThrow", "m_hasBeenUsed") + 4;
	
	return view_as<CountdownTimer>(
		GetEntityAddress(ability) + view_as<Address>(s_iOffs_m_throwTimer)
	);
}

bool RockClearanceTraceFilter(int entity, int contentsMask, any tank)
{
	if (entity == 0)
		return true;
	if (entity == tank || (entity >= 1 && entity <= MaxClients) || !IsValidEntity(entity))
		return false;

	char className[32];
	GetEntityClassname(entity, className, sizeof(className));
	if (strcmp(className, "infected", false) == 0 || strcmp(className, "witch", false) == 0 ||
		strcmp(className, "tank_rock", false) == 0 || StrContains(className, "trigger_", false) == 0 ||
		strcmp(className, "func_illusionary", false) == 0)
		return false;
	return true;
}

bool HasOverhandRockClearance(int client)
{
	if (client < 1 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return true;

	float pos[3], upStart[3], upEnd[3];
	GetClientAbsOrigin(client, pos);

	// 1. 头顶净空检测：高抛 sequence 49/51 举石高度约 120~140u，低顶走廊内保持低抛 50 防砸顶自毁
	upStart[0] = upEnd[0] = pos[0];
	upStart[1] = upEnd[1] = pos[1];
	upStart[2] = pos[2] + OVERHAND_START_Z;
	upEnd[2] = pos[2] + OVERHAND_CLEAR_Z;

	Handle tr = TR_TraceHullFilterEx(upStart, upEnd,
		view_as<float>({-12.0, -12.0, 0.0}),
		view_as<float>({ 12.0,  12.0, 16.0}),
		MASK_PLAYERSOLID, RockClearanceTraceFilter, client);
	bool blocked = TR_StartSolid(tr) || TR_DidHit(tr);
	delete tr;
	if (blocked)
		return false;

	// 2. 前上方门框/顶梁检测：防止紧贴门洞释放高抛石头瞬间撞框碎裂
	float eyeAngles[3], fwd[3], fwdStart[3], fwdEnd[3];
	GetClientEyeAngles(client, eyeAngles);
	eyeAngles[0] = 0.0;
	eyeAngles[2] = 0.0;
	GetAngleVectors(eyeAngles, fwd, NULL_VECTOR, NULL_VECTOR);

	fwdStart[0] = pos[0];
	fwdStart[1] = pos[1];
	fwdStart[2] = pos[2] + OVERHAND_FORWARD_Z;
	fwdEnd[0] = pos[0] + fwd[0] * OVERHAND_FORWARD_DIST;
	fwdEnd[1] = pos[1] + fwd[1] * OVERHAND_FORWARD_DIST;
	fwdEnd[2] = pos[2] + OVERHAND_FORWARD_Z + 6.0;

	tr = TR_TraceHullFilterEx(fwdStart, fwdEnd,
		view_as<float>({-12.0, -12.0, -12.0}),
		view_as<float>({ 12.0,  12.0,  12.0}),
		MASK_PLAYERSOLID, RockClearanceTraceFilter, client);
	blocked = TR_StartSolid(tr) || TR_DidHit(tr);
	delete tr;
	return !blocked;
}

/**
 * Smart AI Rock
 *  by CanadaRox
 */
public Action L4D2_OnSelectTankAttack(int client, int &sequence)
{
	if (L4D_IsEngineLeft4Dead2() && IsFakeClient(client) && sequence == 50)
	{
		if (!HasOverhandRockClearance(client))
			return Plugin_Continue;
		sequence = GetRandomInt(0, 1) ? 49 : 51;
		return Plugin_Handled;
	}
	return Plugin_Continue;
}
