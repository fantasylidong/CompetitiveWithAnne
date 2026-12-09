#if defined _anne_checkpoint_door_included
	#endinput
#endif
#define _anne_checkpoint_door_included

#include <sdktools>
#include <left4dhooks>

#define ANNE_START_DOOR_FLOW_TOLERANCE 2000.0

static stock void Anne_GetCheckpointDoorProbePoints(int entity, float points[6][3])
{
	float vOrigin[3], vAng[3], vMins[3], vMaxs[3], vForward[3], vRight[3], vUp[3], vCenter[3];

	if( HasEntProp(entity, Prop_Data, "m_vecAbsOrigin") )
		GetEntPropVector(entity, Prop_Data, "m_vecAbsOrigin", vOrigin);
	else
		GetEntPropVector(entity, Prop_Send, "m_vecOrigin", vOrigin);

	if( HasEntProp(entity, Prop_Send, "m_angRotation") )
		GetEntPropVector(entity, Prop_Send, "m_angRotation", vAng);
	else if( HasEntProp(entity, Prop_Data, "m_angRotation") )
		GetEntPropVector(entity, Prop_Data, "m_angRotation", vAng);

	GetAngleVectors(vAng, vForward, vRight, vUp);

	if( HasEntProp(entity, Prop_Send, "m_vecMins") && HasEntProp(entity, Prop_Send, "m_vecMaxs") )
	{
		GetEntPropVector(entity, Prop_Send, "m_vecMins", vMins);
		GetEntPropVector(entity, Prop_Send, "m_vecMaxs", vMaxs);
	}
	else if( HasEntProp(entity, Prop_Data, "m_vecMins") && HasEntProp(entity, Prop_Data, "m_vecMaxs") )
	{
		GetEntPropVector(entity, Prop_Data, "m_vecMins", vMins);
		GetEntPropVector(entity, Prop_Data, "m_vecMaxs", vMaxs);
	}

	float vLocalCenter[3];
	vLocalCenter[0] = (vMins[0] + vMaxs[0]) * 0.5;
	vLocalCenter[1] = (vMins[1] + vMaxs[1]) * 0.5;
	vLocalCenter[2] = (vMins[2] + vMaxs[2]) * 0.5;

	for( int i = 0; i < 3; i++ )
	{
		// Source Engine AngleVectors: +X = Forward, +Y = -Right, +Z = Up
		vCenter[i] = vOrigin[i] + vForward[i] * vLocalCenter[0] - vRight[i] * vLocalCenter[1] + vUp[i] * vLocalCenter[2];
		points[0][i] = vCenter[i] + vForward[i] * 48.0;
		points[1][i] = vCenter[i] - vForward[i] * 48.0;
		points[2][i] = vCenter[i] + vRight[i] * 32.0;
		points[3][i] = vCenter[i] - vRight[i] * 32.0;
		points[4][i] = vCenter[i];
		points[5][i] = vOrigin[i];
	}
}

static stock bool Anne_IsDoorNearChangelevelProbes(int entity, const float points[6][3])
{
	static const char sClasses[2][] = { "info_changelevel", "trigger_changelevel" };
	bool hasTouchingNative = CanTestFeatures() && GetFeatureStatus(FeatureType_Native, "L4D_IsTouchingTrigger") == FeatureStatus_Available;
	float marginSqr = 32.0 * 32.0;
	float vOrigin[3], vMins[3], vMaxs[3], vMin[3], vMax[3];

	for( int c = 0; c < sizeof(sClasses); c++ )
	{
		int cl = -1;
		while( (cl = FindEntityByClassname(cl, sClasses[c])) != -1 )
		{
			if( hasTouchingNative && L4D_IsTouchingTrigger(cl, entity) )
				return true;

			if( !HasEntProp(cl, Prop_Data, "m_vecMins") || !HasEntProp(cl, Prop_Data, "m_vecMaxs") )
				continue;

			if( HasEntProp(cl, Prop_Data, "m_vecAbsOrigin") )
				GetEntPropVector(cl, Prop_Data, "m_vecAbsOrigin", vOrigin);
			else if( HasEntProp(cl, Prop_Data, "m_vecOrigin") )
				GetEntPropVector(cl, Prop_Data, "m_vecOrigin", vOrigin);
			else
				vOrigin[0] = vOrigin[1] = vOrigin[2] = 0.0;

			GetEntPropVector(cl, Prop_Data, "m_vecMins", vMins);
			GetEntPropVector(cl, Prop_Data, "m_vecMaxs", vMaxs);

			vMin[0] = vOrigin[0] + vMins[0];
			vMin[1] = vOrigin[1] + vMins[1];
			vMin[2] = vOrigin[2] + vMins[2];
			vMax[0] = vOrigin[0] + vMaxs[0];
			vMax[1] = vOrigin[1] + vMaxs[1];
			vMax[2] = vOrigin[2] + vMaxs[2];

			if( vMax[0] <= vMin[0] && vMax[1] <= vMin[1] && vMax[2] <= vMin[2] )
				continue;

			for( int p = 0; p < 6; p++ )
			{
				float distSqr = 0.0;
				for( int i = 0; i < 3; i++ )
				{
					if( points[p][i] < vMin[i] )
					{
						float d = vMin[i] - points[p][i];
						distSqr += d * d;
					}
					else if( points[p][i] > vMax[i] )
					{
						float d = points[p][i] - vMax[i];
						distSqr += d * d;
					}
				}

				if( distSqr <= marginSqr )
					return true;
			}
		}
	}

	return false;
}

stock bool Anne_IsCheckpointDoorAtChangelevel(int entity)
{
	if( entity <= MaxClients || !IsValidEntity(entity) )
		return false;

	float points[6][3];
	Anne_GetCheckpointDoorProbePoints(entity, points);
	return Anne_IsDoorNearChangelevelProbes(entity, points);
}

static stock void Anne_InspectCheckpointDoorNav(const float points[6][3], bool &hasPlayerStart, bool &hasValidFlow, float &minFlow)
{
	hasPlayerStart = false;
	hasValidFlow = false;
	minFlow = 999999.9;

	bool hasGetNavArea = CanTestFeatures() && GetFeatureStatus(FeatureType_Native, "L4D2Direct_GetTerrorNavArea") == FeatureStatus_Available;
	bool hasSpawnAttrs = CanTestFeatures() && GetFeatureStatus(FeatureType_Native, "L4D_GetNavArea_SpawnAttributes") == FeatureStatus_Available;
	bool foundAnyArea = false;

	for( int p = 0; p < 6; p++ )
	{
		float vProbe[3];
		vProbe[0] = points[p][0];
		vProbe[1] = points[p][1];
		vProbe[2] = points[p][2];

		Address area = Address_Null;
		if( hasGetNavArea )
			area = L4D2Direct_GetTerrorNavArea(vProbe, 120.0);

		if( area == Address_Null )
			area = view_as<Address>(L4D_GetNearestNavArea(vProbe, 160.0, true, true, false, 2));

		if( area == Address_Null )
			continue;

		foundAnyArea = true;

		if( hasSpawnAttrs )
		{
			int spawnAttrs = L4D_GetNavArea_SpawnAttributes(area);
			if( !(spawnAttrs & NAV_SPAWN_FINALE) && (spawnAttrs & NAV_SPAWN_PLAYER_START) != 0 )
				hasPlayerStart = true;
		}

		float flow = L4D2Direct_GetTerrorNavAreaFlow(area);
		if( flow >= 0.0 && flow < 999999.0 )
		{
			hasValidFlow = true;
			if( flow < minFlow )
				minFlow = flow;
		}
	}

	if( !foundAnyArea )
	{
		float vCenter[3];
		vCenter[0] = points[4][0];
		vCenter[1] = points[4][1];
		vCenter[2] = points[4][2];

		Address area = view_as<Address>(L4D_GetNearestNavArea(vCenter, 500.0, false, false, false, 0));
		if( area != Address_Null )
		{
			if( hasSpawnAttrs )
			{
				int spawnAttrs = L4D_GetNavArea_SpawnAttributes(area);
				if( !(spawnAttrs & NAV_SPAWN_FINALE) && (spawnAttrs & NAV_SPAWN_PLAYER_START) != 0 )
					hasPlayerStart = true;
			}

			float flow = L4D2Direct_GetTerrorNavAreaFlow(area);
			if( flow >= 0.0 && flow < 999999.0 )
			{
				hasValidFlow = true;
				minFlow = flow;
			}
		}
	}
}

/**
 * Verifies that a checkpoint door entity genuinely belongs to the starting
 * saferoom and is not an ending saferoom door (e.g. on custom maps that have
 * no starting saferoom door, broken/blocked nav flow, or short loop layouts).
 */
stock bool Anne_IsStartCheckpointDoor(int door, int lastDoor = -1)
{
	if( door <= MaxClients || !IsValidEntity(door) )
		return false;

	float points[6][3];
	Anne_GetCheckpointDoorProbePoints(door, points);

	if( Anne_IsDoorNearChangelevelProbes(door, points) )
		return false;

	bool hasPlayerStart = false;
	bool hasValidFlow = false;
	float minFlow = 999999.9;
	Anne_InspectCheckpointDoorNav(points, hasPlayerStart, hasValidFlow, minFlow);

	float maxFlow = L4D2Direct_GetMapMaxFlowDistance();
	bool hasValidMapFlow = (maxFlow > 0.0 && maxFlow < 999999.0);

	if( hasValidFlow && hasValidMapFlow && minFlow >= maxFlow * 0.5 )
		return false;

	if( lastDoor > MaxClients && door == lastDoor )
	{
		if( !hasPlayerStart && !(hasValidFlow && hasValidMapFlow && minFlow < ANNE_START_DOOR_FLOW_TOLERANCE && minFlow < maxFlow * 0.5) )
			return false;
	}

	if( hasPlayerStart )
		return true;

	if( hasValidFlow && hasValidMapFlow )
		return (minFlow < ANNE_START_DOOR_FLOW_TOLERANCE && minFlow < maxFlow * 0.5);

	return false;
}

stock int Anne_GetVerifiedFirstCheckpointDoor()
{
	int firstDoor = L4D_GetCheckpointFirst();
	if( firstDoor <= MaxClients || !IsValidEntity(firstDoor) )
		return -1;

	int lastDoor = L4D_GetCheckpointLast();
	if( !Anne_IsStartCheckpointDoor(firstDoor, lastDoor) )
		return -1;

	return firstDoor;
}
