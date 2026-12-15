#pragma semicolon 1
#pragma newdecls required

// 头文件
#include <sourcemod>
#include <sdktools>
#include <left4dhooks>
#include <treeutil>
#include "ai_path_movement.inc"
#undef REQUIRE_PLUGIN
#include <l4d_target_override>
#define REQUIRE_PLUGIN

#define CVAR_FLAG FCVAR_NONE
#define PUSH_LAUNCH_Z 300.0
#define PUSH_DEFAULT_GRAVITY 800.0
#define PUSH_MAX_BELOW_REF_Z 320.0

public Plugin myinfo = 
{
	name 			= "L4d2-Si-Push-When-Spawn",
	author 			= "夜羽真白",
	description 	= "感染者生成时进行推动",
	version 		= "1.1.0.1",
	url 			= "https://steamcommunity.com/id/saku_ra/"
}

ConVar
	g_hAllowPushWhenSpawn,
	g_hAllowPushInfected,
	g_hAllowPlayer,
	g_hPushForce,
	g_hOnlyHighPush,
	g_hPosHeight,
	g_hGravity;
bool
	g_bAllowInfected[9] = { false },
	g_bHasBeenPushed[MAXPLAYERS + 1] = { false },
	g_bPushHurtTriggerFound = false;
	
public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	CreateNative("SIPush_ApplyOnTeleport", Native_ApplyOnTeleport);
	RegPluginLibrary("si_push_when_spawn");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_hAllowPushWhenSpawn = CreateConVar("l4d2_si_push_enable", "1", "是否开启特感刷出时向着生还方向推动效果", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hAllowPushInfected = CreateConVar("l4d2_si_push_infected", "2,4,5,6", "哪些种类的特感允许刷出时推动", CVAR_FLAG);
	g_hAllowPlayer = CreateConVar("l4d2_si_push_allow_player", "0", "是否允许玩家特感刷出时进行推动", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hPushForce = CreateConVar("l4d2_si_push_force", "600", "特感刷出时的推动力度", CVAR_FLAG, true, 0.0);
	g_hOnlyHighPush = CreateConVar("l4d2_si_push_only_high", "0", "是否开启只有在高处刷出的特感才允许推动", CVAR_FLAG, true, 0.0, true, 1.0);
	g_hPosHeight = CreateConVar("l4d2_si_push_height", "200", "特感在高于目标生还者这么高的地方刷出被认为是高处", CVAR_FLAG, true, 0.0);
	g_hGravity = FindConVar("sv_gravity");
	// HookEvent
	HookEvent("player_spawn", playerSpawnHandler);
	HookEvent("round_start", roundStartHandler, EventHookMode_PostNoCopy);
	// HookConVarChange
	g_hAllowPushInfected.AddChangeHook(allowPushInfectedChanged);
	// GetAllowedInfected
	GetAllowedInfected();
}

public void OnMapEnd()
{
	resetAllPushStates();
}

public void OnClientDisconnect(int client)
{
	if (client >= 1 && client <= MaxClients)
		g_bHasBeenPushed[client] = false;
}

void roundStartHandler(Event event, const char[] name, bool dontBroadcast)
{
	resetAllPushStates();
}

void resetAllPushStates()
{
	for (int i = 1; i <= MaxClients; i++)
		g_bHasBeenPushed[i] = false;
}

public void allowPushInfectedChanged(Handle convar, const char[] oldValue, const char[] newValue)
{
	GetAllowedInfected();
}

public int Native_ApplyOnTeleport(Handle plugin, int numParams)
{
	if (numParams < 1)
		return 0;

	int client = GetNativeCell(1);
	if (client < 1 || client > MaxClients)
		return 0;

	if (numParams >= 2)
	{
		float pos[3];
		GetNativeArray(2, pos, sizeof(pos));
		return schedulePushForClient(client, true, pos) ? 1 : 0;
	}
	return schedulePushForClient(client) ? 1 : 0;
}

bool schedulePushForClient(int client, bool useOverridePos = false, const float overridePos[3] = {0.0, 0.0, 0.0})
{
	if (!g_hAllowPushWhenSpawn.BoolValue) { return false; }
	if (!IsValidInfected(client) || !IsPlayerAlive(client) || GetEntProp(client, Prop_Send, "m_isGhost") == 1) { return false; }
	if (!g_hAllowPlayer.BoolValue && !IsFakeClient(client)) { return false; }
	g_bHasBeenPushed[client] = false;
	int infectedType = GetEntProp(client, Prop_Send, "m_zombieClass");
	if (infectedType < 1 || infectedType >= sizeof(g_bAllowInfected) || !g_bAllowInfected[infectedType]) { return false; }

	float selfPos[3], targetPos[3];
	int target = resolvePushTarget(client);
	if (!IsValidSurvivor(target) || !IsPlayerAlive(target)) { return false; }
	if (useOverridePos)
	{
		selfPos[0] = overridePos[0];
		selfPos[1] = overridePos[1];
		selfPos[2] = overridePos[2];
	}
	else
	{
		GetClientAbsOrigin(client, selfPos);
	}
	GetClientAbsOrigin(target, targetPos);
	if (g_hOnlyHighPush.BoolValue && (selfPos[2] - targetPos[2] <= g_hPosHeight.FloatValue)) { return false; }
	// 未开启高处推动或开启了高处推动 z 高度大于限制高度，下一帧进行推动
	if (!g_bHasBeenPushed[client])
	{
		DataPack pack = new DataPack();
		pack.WriteCell(GetClientUserId(client));
		pack.WriteCell(GetClientUserId(target));
		RequestFrame(nextFramePushToSurvivorHandler, pack);
		g_bHasBeenPushed[client] = true;
		return true;
	}
	return false;
}

public void playerSpawnHandler(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_hAllowPushWhenSpawn.BoolValue) { return; }
	int client = GetClientOfUserId(event.GetInt("userid"));
	schedulePushForClient(client);
}

public void nextFramePushToSurvivorHandler(DataPack pack)
{
	if (pack == null) { return; }
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	int target = GetClientOfUserId(pack.ReadCell());
	delete pack;
	if (!g_hAllowPushWhenSpawn.BoolValue) { return; }
	if (!IsValidInfected(client) || !IsPlayerAlive(client) || GetEntProp(client, Prop_Send, "m_isGhost") == 1) { return; }
	if (!g_hAllowPlayer.BoolValue && !IsFakeClient(client)) { return; }
	int zc = GetInfectedClass(client);
	if (zc < 1 || zc >= sizeof(g_bAllowInfected) || !g_bAllowInfected[zc]) { return; }

	// 下一帧优先复查账本目标，确保与 l4d_target_override 分配一致，失效时回退最近生还者
	int ledgerTarget = AnneTarget_GetVictimOrDefault(client, 0);
	if (IsValidSurvivor(ledgerTarget) && IsPlayerAlive(ledgerTarget))
		target = ledgerTarget;
	else if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
		target = getClosestSurvivor(client);

	if (!IsValidSurvivor(target) || !IsPlayerAlive(target)) { return; }

	float selfPos[3], targetPos[3], eyeAngle[3], resultPos[3];
	GetClientAbsOrigin(client, selfPos);
	GetClientAbsOrigin(target, targetPos);
	// 下一帧目标可能已换层，出生或传送后的地面标志也可能还没同步。以脚下实际支撑为准。
	if (g_hOnlyHighPush.BoolValue && selfPos[2] - targetPos[2] <= g_hPosHeight.FloatValue) { return; }
	if (GetEntityMoveType(client) != MOVETYPE_WALK) { return; }
	float top[3], bottom[3], normal[3];
	top = selfPos;
	bottom = selfPos;
	top[2] += 2.0;
	bottom[2] -= 18.0;
	TR_TraceRayFilter(top, bottom, MASK_SOLID, RayType_EndPoint, AIPathMovement_TraceFilter, client);
	if (!TR_DidHit() || TR_StartSolid() || TR_AllSolid()) { return; }
	TR_GetPlaneNormal(INVALID_HANDLE, normal);
	if (normal[2] < 0.7) { return; }
	SubtractVectors(targetPos, selfPos, resultPos);
	// 获取 eyeAngle（保留 3D 朝向视角）
	GetVectorAngles(resultPos, eyeAngle);
	// 2D 水平归一化，防止高台刷特因 Z 轴高度差压扁水平推力
	if (!AIPathMovement_NormalizeHorizontal(resultPos)) { return; }
	ScaleVector(resultPos, g_hPushForce.FloatValue);
	resultPos[2] = PUSH_LAUNCH_Z;

	// 前方防坠落虚空/深渊/trigger_hurt 安全检查
	if (!isSpawnPushDestinationSafe(client, selfPos, targetPos, resultPos)) { return; }

	TeleportEntity(client, NULL_VECTOR, eyeAngle, resultPos);
}

int resolvePushTarget(int client)
{
	int target = AnneTarget_GetVictimOrDefault(client, 0);
	if (IsValidSurvivor(target) && IsPlayerAlive(target))
		return target;
	return getClosestSurvivor(client);
}

bool enumPushHurtTrigger(int entity, any data)
{
	if (entity <= MaxClients || !IsValidEntity(entity))
		return true;

	char clsName[32];
	GetEntityClassname(entity, clsName, sizeof(clsName));
	if (strcmp(clsName, "trigger_hurt", false) != 0)
		return true;
	if (HasEntProp(entity, Prop_Data, "m_bDisabled") && GetEntProp(entity, Prop_Data, "m_bDisabled") != 0)
		return true;
	if (HasEntProp(entity, Prop_Data, "m_flDamage") && GetEntPropFloat(entity, Prop_Data, "m_flDamage") <= 0.0)
		return true;

	TR_ClipCurrentRayToEntity(MASK_ALL, entity);
	if (!TR_DidHit())
		return true;

	g_bPushHurtTriggerFound = true;
	return false;
}

bool isSpawnPushDestinationSafe(int client, const float selfPos[3], const float targetPos[3], const float launchVel[3])
{
	float horizDir[3];
	horizDir[0] = launchVel[0];
	horizDir[1] = launchVel[1];
	horizDir[2] = 0.0;
	float horizSpeed = AIPathMovement_GetHorizontalSpeed(horizDir);
	if (horizSpeed <= 1.0 || !AIPathMovement_NormalizeHorizontal(horizDir))
		return false;

	float gravity = (g_hGravity != null && g_hGravity.FloatValue > 0.0) ? g_hGravity.FloatValue : PUSH_DEFAULT_GRAVITY;
	float airTime = (2.0 * launchVel[2]) / gravity;
	if (airTime < 0.35)
		airTime = 0.35;
	else if (airTime > 0.90)
		airTime = 0.90;

	float targetHorizDist = AIPathMovement_GetDistance2D(selfPos, targetPos);
	float reachDist = horizSpeed * airTime;
	if (targetHorizDist > 64.0 && reachDist > targetHorizDist)
		reachDist = targetHorizDist;

	// 先沿前向扫一次 Hull，若中途撞墙则将落点检测截断至撞墙位置，避免穿墙误判墙后虚空
	float hullStart[3], hullEnd[3];
	hullStart[0] = selfPos[0];
	hullStart[1] = selfPos[1];
	hullStart[2] = selfPos[2] + 36.0;
	hullEnd[0] = selfPos[0] + horizDir[0] * reachDist;
	hullEnd[1] = selfPos[1] + horizDir[1] * reachDist;
	hullEnd[2] = selfPos[2] + 36.0;

	Handle fwdTrace = TR_TraceHullFilterEx(hullStart, hullEnd,
		view_as<float>({-16.0, -16.0, -16.0}),
		view_as<float>({ 16.0,  16.0,  16.0}),
		MASK_PLAYERSOLID, AIPathMovement_TraceFilter, client);
	if (TR_DidHit(fwdTrace))
	{
		float hitPos[3];
		TR_GetEndPosition(hitPos, fwdTrace);
		float hitDist = AIPathMovement_GetDistance2D(selfPos, hitPos);
		if (hitDist < reachDist)
			reachDist = hitDist;
	}
	delete fwdTrace;

	if (reachDist < 24.0)
		return true;

	float refMinZ = (targetPos[2] < selfPos[2]) ? targetPos[2] : selfPos[2];
	float probeTopZ = ((selfPos[2] > targetPos[2]) ? selfPos[2] : targetPos[2]) + 48.0;
	float minAllowedZ = refMinZ - PUSH_MAX_BELOW_REF_Z;

	// 检查前向中段与终点下方是否存在实体地面且不穿越 trigger_hurt / 虚空
	static const float sampleFractions[2] = { 0.55, 1.0 };
	for (int s = 0; s < sizeof(sampleFractions); s++)
	{
		float d = reachDist * sampleFractions[s];
		float downStart[3], downEnd[3];
		downStart[0] = selfPos[0] + horizDir[0] * d;
		downStart[1] = selfPos[1] + horizDir[1] * d;
		downStart[2] = probeTopZ;
		downEnd[0] = downStart[0];
		downEnd[1] = downStart[1];
		downEnd[2] = minAllowedZ;

		Handle downTrace = TR_TraceRayFilterEx(downStart, downEnd, MASK_PLAYERSOLID, RayType_EndPoint, AIPathMovement_TraceFilter, client);
		if (!TR_DidHit(downTrace) || TR_StartSolid(downTrace))
		{
			delete downTrace;
			return false;
		}

		float groundPos[3], groundNormal[3];
		TR_GetEndPosition(groundPos, downTrace);
		TR_GetPlaneNormal(downTrace, groundNormal);
		delete downTrace;

		if (groundNormal[2] < AI_PATH_MOVEMENT_MIN_GROUND_NORMAL_Z)
			return false;

		g_bPushHurtTriggerFound = false;
		TR_EnumerateEntities(downStart, groundPos, PARTITION_TRIGGER_EDICTS, RayType_EndPoint, enumPushHurtTrigger);
		if (g_bPushHurtTriggerFound)
			return false;
	}
	return true;
}

void GetAllowedInfected()
{
	for (int i = 0; i < sizeof(g_bAllowInfected); i++)
	{
		g_bAllowInfected[i] = false;
	}
	char cvarString[32] = {'\0'}, resultString[6][4];
	g_hAllowPushInfected.GetString(cvarString, sizeof(cvarString));
	int count = ExplodeString(cvarString, ",", resultString, 6, 4);
	for (int i = 0; i < count; i++)
	{
		if (resultString[i][0] == '\0') { continue; }
		int zc = StringToInt(resultString[i]);
		if (zc >= 1 && zc < sizeof(g_bAllowInfected))
		{
			g_bAllowInfected[zc] = true;
		}
	}
}

int getClosestSurvivor(int client)
{
	if (!IsValidClient(client)) { return -1; }
	static float selfPos[3], targetPos[3];
	GetClientAbsOrigin(client, selfPos);
	int best = -1;
	float bestDistSq = 1.0e18;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i) || GetClientTeam(i) != TEAM_SURVIVOR) { continue; }
		GetClientAbsOrigin(i, targetPos);
		float distSq = GetVectorDistance(selfPos, targetPos, true);
		if (distSq < bestDistSq)
		{
			bestDistSq = distSq;
			best = i;
		}
	}
	return best;
}
