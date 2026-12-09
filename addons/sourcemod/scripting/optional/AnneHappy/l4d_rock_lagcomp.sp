/**
 * L4D2 Tank Rock Lag Compensation
 *
 * Keeps a short server-side position history for tank rocks and tests survivor
 * weapon_fire rays against the position the shooter saw. Shotguns retain the
 * whole-shot aim-ray approximation. Hitscan damage/range use the current
 * Left4DHooks weapon attributes.
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <left4dhooks>

#define MAX_WEAPON_NAME 64
#define MAX_HISTORY_FRAMES 100
#define ROCK_HEALTH 100.0
#define MAX_ROCK_EDICTS 2049

#define BLOCK_ENT_REF 0
#define BLOCK_POS_HISTORY 1
#define BLOCK_DMG_DEALT 2
#define BLOCK_SPAWN_TIME 3
#define BLOCK_RELEASE_TIME 4
#define BLOCK_DETONATING 5
#define BLOCK_PROTECTED_UNTIL 6
#define BLOCK_RENDER_STATE 7
#define BLOCK_ENT_INDEX 8
#define BLOCK_COUNT 9

#define RENDER_STATE_UNSET 0
#define RENDER_STATE_PROTECTED 1
#define RENDER_STATE_NORMAL 2

enum struct WeaponAttrCacheEntry
{
	bool valid;
	char normalized[MAX_WEAPON_NAME];
	float damage;
	float range;
	float rangeModifier;
}

ConVar g_cvRockPrint;
ConVar g_cvRockHitbox;
ConVar g_cvRockLagComp;
ConVar g_cvRockGodframes;
ConVar g_cvRockReleaseGodframes;
ConVar g_cvRockGodframesRender;
ConVar g_cvRockHitboxRadius;
ConVar g_cvRangeMinAll;
ConVar g_cvRangeMaxAll;
ConVar g_cvMaxUnlag;
ConVar g_cvZonemodWeapon;

ArrayList g_aRockEntities;
bool g_bTrackedRock[MAX_ROCK_EDICTS];
int g_iTrackedRockCount;

StringMap g_hWeaponAttrIndex;
ArrayList g_aWeaponAttrEntries;

public Plugin myinfo =
{
	name = "L4D(2) Tank Rock Lag Compensation",
	author = "Luckylockm, harry, Silvers, AnneHappy",
	description = "Provides lag compensation and weapon-attribute damage handling for tank rocks",
	version = "2.3.0-anne",
	url = "https://github.com/LuckyServ/"
};

public void OnPluginStart()
{
	LoadTranslations("l4d_rock_lagcomp.phrases");
	g_cvRockPrint = CreateConVar("sm_rock_print", "0", "Toggle printing of rock damage and range values", FCVAR_NONE, true, 0.0, true, 1.0);
	g_cvRockHitbox = CreateConVar("sm_rock_hitbox", "1", "Toggle custom rock hitbox and damage handling", FCVAR_NONE, true, 0.0, true, 1.0);
	g_cvRockLagComp = CreateConVar("sm_rock_lagcomp", "1", "Toggle lag compensation for hitscan rock shots", FCVAR_NONE, true, 0.0, true, 1.0);
	g_cvRockGodframes = CreateConVar("sm_rock_godframes", "1.7", "Fallback protection seconds from rock creation if tank rock release is not seen", FCVAR_NONE, true, 0.0, true, 10.0);
	g_cvRockReleaseGodframes = CreateConVar("sm_rock_release_godframes", "0.15", "Rock protection seconds after actual release; 0 allows immediate damage", FCVAR_NONE, true, 0.0, true, 10.0);
	g_cvRockGodframesRender = CreateConVar("sm_rock_godframes_render", "1", "Toggle visual feedback while a rock is protected", FCVAR_NONE, true, 0.0, true, 1.0);
	g_cvRockHitboxRadius = CreateConVar("sm_rock_hitbox_radius", "30", "Custom rock hitbox radius", FCVAR_NONE, true, 0.0, true, 10000.0);
	g_cvRangeMinAll = CreateConVar("sm_rock_range_min_all", "1", "Global minimum distance for hitscan rock damage", FCVAR_NONE, true, 0.0, true, 10000.0);
	g_cvRangeMaxAll = CreateConVar("sm_rock_range_max_all", "2000", "Global maximum distance for rock damage; 0 disables this cap", FCVAR_NONE, true, 0.0, true, 10000.0);
	g_cvMaxUnlag = FindConVar("sv_maxunlag");

	g_aRockEntities = new ArrayList(BLOCK_COUNT);
	g_hWeaponAttrIndex = new StringMap();
	g_aWeaponAttrEntries = new ArrayList(sizeof(WeaponAttrCacheEntry));

	HookEvent("weapon_fire", Event_WeaponFire, EventHookMode_Post);
	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	AddCommandListener(Cmd_OnWeaponAttrChanged, "sm_weapon");
	AddCommandListener(Cmd_OnWeaponAttrChanged, "sm_weapon_attributes_reset");
}

public void OnAllPluginsLoaded()
{
	BindZonemodWeaponHook();
	ClearWeaponAttrCache();
}

public void OnConfigsExecuted()
{
	BindZonemodWeaponHook();
	ClearWeaponAttrCache();
}

public void OnMapStart()
{
	ClearTrackedRocks();
	ClearWeaponAttrCache();
}

public void OnMapEnd()
{
	ClearTrackedRocks();
}

public void OnPluginEnd()
{
	ClearTrackedRocks();
}

void BindZonemodWeaponHook()
{
	if (g_cvZonemodWeapon != null) {
		return;
	}
	g_cvZonemodWeapon = FindConVar("ZonemodWeapon");
	if (g_cvZonemodWeapon != null) {
		g_cvZonemodWeapon.AddChangeHook(OnZonemodWeaponChanged);
	}
}

void OnZonemodWeaponChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	ClearWeaponAttrCache();
	RequestFrame(Frame_ClearWeaponAttrCache);
}

void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ClearWeaponAttrCache();
}

Action Cmd_OnWeaponAttrChanged(int client, const char[] command, int argc)
{
	ClearWeaponAttrCache();
	RequestFrame(Frame_ClearWeaponAttrCache);
	return Plugin_Continue;
}

void Frame_ClearWeaponAttrCache()
{
	ClearWeaponAttrCache();
}

void ClearWeaponAttrCache()
{
	if (g_hWeaponAttrIndex != null) {
		g_hWeaponAttrIndex.Clear();
	}
	if (g_aWeaponAttrEntries != null) {
		g_aWeaponAttrEntries.Clear();
	}
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (classname[0] != 't' || !StrEqual(classname, "tank_rock")) {
		return;
	}

	int rockRef = EntIndexToEntRef(entity);
	SDKHook(entity, SDKHook_OnTakeDamage, OnRockTakeDamage);
	SDKHook(entity, SDKHook_SpawnPost, OnRockSpawnPost);
	AddTrackedRock(rockRef);

	UpdateRockRenderByRef(rockRef);
}

public void OnRockSpawnPost(int entity)
{
	if (!IsValidEntity(entity)) {
		return;
	}

	if (GetEntProp(entity, Prop_Data, "m_iHammerID") == 92950) {
		RemoveTrackedRock(EntIndexToEntRef(entity));
	}
}

public void OnEntityDestroyed(int entity)
{
	if (entity <= MaxClients || entity >= MAX_ROCK_EDICTS || !g_bTrackedRock[entity]) {
		return;
	}

	g_bTrackedRock[entity] = false;
	RemoveTrackedRock(EntIndexToEntRef(entity));
}

public void L4D_TankRock_OnRelease_Post(int tank, int rock, const float vecPos[3], const float vecAng[3], const float vecVel[3], const float vecRot[3])
{
	if (rock <= MaxClients || !IsValidEntity(rock) || GetEntProp(rock, Prop_Data, "m_iHammerID") == 92950) {
		return;
	}

	int rockRef = EntIndexToEntRef(rock);
	int rockIndex = FindTrackedRock(rockRef);

	if (rockIndex == -1) {
		SDKHook(rock, SDKHook_OnTakeDamage, OnRockTakeDamage);
		AddTrackedRock(rockRef);
		rockIndex = FindTrackedRock(rockRef);
	}

	if (rockIndex == -1) {
		return;
	}

	float protection = g_cvRockReleaseGodframes.FloatValue;
	g_aRockEntities.Set(rockIndex, GetGameTime(), BLOCK_RELEASE_TIME);
	g_aRockEntities.Set(rockIndex, GetGameTime() + protection, BLOCK_PROTECTED_UNTIL);
	SeedRockHistory(rockIndex, vecPos);
	UpdateRockRender(rockIndex);
}

public void OnGameFrame()
{
	if (g_iTrackedRockCount == 0) {
		return;
	}

	float pos[3];
	int tick = GetGameTickCount();
	int historyIndex = GetHistoryIndex(tick);

	for (int i = g_aRockEntities.Length - 1; i >= 0; i--) {
		int rockRef = g_aRockEntities.Get(i, BLOCK_ENT_REF);
		int entity = EntRefToEntIndex(rockRef);

		if (entity == INVALID_ENT_REFERENCE || !IsValidEntity(entity)) {
			RemoveTrackedRockByIndex(i);
			continue;
		}

		GetEntPropVector(entity, Prop_Send, "m_vecOrigin", pos);

		ArrayList posHistory = view_as<ArrayList>(g_aRockEntities.Get(i, BLOCK_POS_HISTORY));
		posHistory.SetArray(historyIndex, pos, sizeof(pos));
		posHistory.Set(historyIndex, tick, 3);

		UpdateRockRender(i);
	}
}

public Action OnRockTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (!g_cvRockHitbox.BoolValue) {
		return Plugin_Continue;
	}

	int rockIndex = FindTrackedRock(EntIndexToEntRef(victim));
	if (rockIndex == -1) {
		return Plugin_Continue;
	}
	float incomingDamage = damage;
	damage = 0.0;

	if (!IsSurvivor(attacker)) {
		return Plugin_Handled;
	}

	char weaponName[MAX_WEAPON_NAME];
	if (!GetNativeDamageWeaponName(attacker, inflictor, weaponName, sizeof(weaponName))) {
		return Plugin_Handled;
	}

	// Hitscan shots, including shotguns, are counted once by weapon_fire.
	if (IsHitscanWeaponName(weaponName) || incomingDamage <= 0.0) {
		return Plugin_Handled;
	}
	if (!IsRockDamageAllowed(rockIndex, GetGameTime())) {
		return Plugin_Handled;
	}
	float eyePos[3];
	float rockPos[3];
	GetClientEyePosition(attacker, eyePos);
	GetEntPropVector(victim, Prop_Send, "m_vecOrigin", rockPos);

	ApplyDamageToRock(rockIndex, EntIndexToEntRef(victim), weaponName, incomingDamage, 0.0, 1.0, GetVectorDistance(eyePos, rockPos), true);
	return Plugin_Handled;
}

public Action Event_WeaponFire(Event event, const char[] name, bool dontBroadcast)
{
	if (g_iTrackedRockCount == 0 || !g_cvRockHitbox.BoolValue) {
		return Plugin_Continue;
	}

	int client = GetClientOfUserId(event.GetInt("userid"));
	if (!IsSurvivor(client)) {
		return Plugin_Continue;
	}

	char rawWeaponName[MAX_WEAPON_NAME];
	char weaponName[MAX_WEAPON_NAME];
	event.GetString("weapon", rawWeaponName, sizeof(rawWeaponName));

	float weaponDamage;
	float weaponRange;
	float weaponRangeModifier;
	if (!GetCachedHitscanWeaponAttributes(rawWeaponName, weaponName, sizeof(weaponName), weaponDamage, weaponRange, weaponRangeModifier)) {
		return Plugin_Continue;
	}

	float eyeAng[3];
	float eyePos[3];
	float direction[3];

	GetClientEyeAngles(client, eyeAng);
	GetClientEyePosition(client, eyePos);
	GetAngleVectors(eyeAng, direction, NULL_VECTOR, NULL_VECTOR);

	int rollbackTicks = GetRollbackTicks(client);
	int rollbackTick = GetGameTickCount() - rollbackTicks;
	float shotTime = GetGameTime() - float(rollbackTicks) * GetTickInterval();
	float end[3];
	float traceRange = weaponRange;
	if (g_cvRangeMaxAll.FloatValue > 0.0 && traceRange > g_cvRangeMaxAll.FloatValue) {
		traceRange = g_cvRangeMaxAll.FloatValue;
	}
	for (int axis = 0; axis < 3; axis++) {
		end[axis] = eyePos[axis] + direction[axis] * traceRange;
	}
	Handle trace = TR_TraceRayFilterEx(eyePos, end, MASK_SHOT, RayType_EndPoint, TraceFilter_RockShot, client);
	float nearestHit = TR_GetFraction(trace) * traceRange;
	bool startSolid = TR_StartSolid(trace);
	delete trace;
	if (startSolid) {
		return Plugin_Continue;
	}
	int nearestRock = -1;

	for (int i = g_aRockEntities.Length - 1; i >= 0; i--) {
		int rockRef = g_aRockEntities.Get(i, BLOCK_ENT_REF);
		int entity = EntRefToEntIndex(rockRef);

		if (entity == INVALID_ENT_REFERENCE || !IsValidEntity(entity)) {
			RemoveTrackedRockByIndex(i);
			continue;
		}

		float center[3];
		if (!GetRockPositionAtTick(i, rollbackTick, center)) {
			continue;
		}
		float hitDistance;
		if (RayIntersectsSphere(eyePos, direction, center, g_cvRockHitboxRadius.FloatValue, hitDistance) && hitDistance < nearestHit) {
			nearestHit = hitDistance;
			nearestRock = rockRef;
		}
	}
	// A protected rock still blocks the ray; never damage a second rock behind it.
	int rockIndex = FindTrackedRock(nearestRock);
	if (rockIndex != -1 && IsRockDamageAllowed(rockIndex, shotTime)) {
		ApplyDamageToRock(rockIndex, nearestRock, weaponName, weaponDamage, weaponRange, weaponRangeModifier, nearestHit, false);
	}

	return Plugin_Continue;
}

bool GetCachedHitscanWeaponAttributes(const char[] rawWeaponName, char[] normalizedOut, int maxlen, float &damage, float &range, float &rangeModifier)
{
	int entryIdx;
	WeaponAttrCacheEntry entry;

	if (g_hWeaponAttrIndex != null && g_hWeaponAttrIndex.GetValue(rawWeaponName, entryIdx)) {
		g_aWeaponAttrEntries.GetArray(entryIdx, entry, sizeof(entry));
		if (!entry.valid) {
			return false;
		}
		strcopy(normalizedOut, maxlen, entry.normalized);
		damage = entry.damage;
		range = entry.range;
		rangeModifier = entry.rangeModifier;
		return true;
	}

	NormalizeWeaponName(rawWeaponName, entry.normalized, sizeof(entry.normalized));
	entry.valid = GetHitscanWeaponAttributes(entry.normalized, entry.damage, entry.range, entry.rangeModifier);

	if (g_hWeaponAttrIndex != null && g_aWeaponAttrEntries != null) {
		entryIdx = g_aWeaponAttrEntries.PushArray(entry, sizeof(entry));
		g_hWeaponAttrIndex.SetValue(rawWeaponName, entryIdx, true);
	}

	if (!entry.valid) {
		return false;
	}

	strcopy(normalizedOut, maxlen, entry.normalized);
	damage = entry.damage;
	range = entry.range;
	rangeModifier = entry.rangeModifier;
	return true;
}

void NormalizeWeaponName(const char[] input, char[] output, int maxlen)
{
	char weaponName[MAX_WEAPON_NAME];
	strcopy(weaponName, sizeof(weaponName), input);
	TrimString(weaponName);
	StripQuotes(weaponName);
	StringToLowerCase(weaponName);

	if (strncmp(weaponName, "weapon_", 7, false) == 0) {
		strcopy(weaponName, sizeof(weaponName), weaponName[7]);
	}

	strcopy(output, maxlen, weaponName);
}

bool GetNativeDamageWeaponName(int attacker, int inflictor, char[] weaponName, int maxlen)
{
	char classname[MAX_WEAPON_NAME];

	if (inflictor > MaxClients && IsValidEntity(inflictor) && GetEntityClassname(inflictor, classname, sizeof(classname))) {
		NormalizeWeaponName(classname, weaponName, maxlen);
		if (IsMountedGunWeaponName(weaponName)) {
			return true;
		}
	}

	int activeWeapon = GetEntPropEnt(attacker, Prop_Send, "m_hActiveWeapon");
	if (activeWeapon > MaxClients && IsValidEntity(activeWeapon) && GetEntityClassname(activeWeapon, classname, sizeof(classname))) {
		NormalizeWeaponName(classname, weaponName, maxlen);
		return weaponName[0] != '\0';
	}

	return false;
}

bool GetHitscanWeaponAttributes(const char[] weaponName, float &damage, float &range, float &rangeModifier)
{
	char normalized[MAX_WEAPON_NAME];
	NormalizeWeaponName(weaponName, normalized, sizeof(normalized));

	if (!IsWeaponAttributeReadable(normalized)) {
		return false;
	}

	int weaponType = L4D2_GetIntWeaponAttribute(normalized, L4D2IWA_WeaponType);
	if (!IsHitscanWeaponType(weaponType)) {
		return false;
	}

	int baseDamage = L4D2_GetIntWeaponAttribute(normalized, L4D2IWA_Damage);
	if (baseDamage <= 0) {
		return false;
	}

	int bullets = L4D2_GetIntWeaponAttribute(normalized, L4D2IWA_Bullets);
	if (bullets < 1) {
		bullets = 1;
	}

	damage = float(baseDamage * bullets);
	range = L4D2_GetFloatWeaponAttribute(normalized, L4D2FWA_Range);
	rangeModifier = L4D2_GetFloatWeaponAttribute(normalized, L4D2FWA_RangeModifier);
	return range > 0.0;
}

bool IsHitscanWeaponName(const char[] weaponName)
{
	char normalized[MAX_WEAPON_NAME];
	NormalizeWeaponName(weaponName, normalized, sizeof(normalized));

	if (!IsWeaponAttributeReadable(normalized)) {
		return false;
	}

	return IsHitscanWeaponType(L4D2_GetIntWeaponAttribute(normalized, L4D2IWA_WeaponType));
}

bool IsWeaponAttributeReadable(const char[] weaponName)
{
	return weaponName[0] != '\0' && L4D_GetWeaponID(weaponName) != -1 && L4D2_IsValidWeapon(weaponName);
}

bool IsHitscanWeaponType(int weaponType)
{
	return weaponType == view_as<int>(WEAPONTYPE_PISTOL)
		|| weaponType == view_as<int>(WEAPONTYPE_SMG)
		|| weaponType == view_as<int>(WEAPONTYPE_RIFLE)
		|| weaponType == view_as<int>(WEAPONTYPE_SHOTGUN)
		|| weaponType == view_as<int>(WEAPONTYPE_SNIPERRIFLE)
		|| weaponType == view_as<int>(WEAPONTYPE_MACHINEGUN);
}

bool IsMountedGunWeaponName(const char[] weaponName)
{
	return StrEqual(weaponName, "prop_minigun")
		|| StrEqual(weaponName, "prop_minigun_l4d1")
		|| StrEqual(weaponName, "prop_mounted_machine_gun");
}

float GetClientInterp(int client)
{
	char buffer[32];
	GetClientInfo(client, "cl_interp", buffer, sizeof(buffer));
	return Clamp(StringToFloat(buffer), 0.0, 0.5);
}

bool RayIntersectsSphere(const float origin[3], const float direction[3], const float center[3], float radius, float &hitDistance)
{
	float originMinusCenter[3];
	SubtractVectors(origin, center, originMinusCenter);

	float dot = GetVectorDotProduct(direction, originMinusCenter);
	float delta = dot * dot - GetVectorLength(originMinusCenter, true) + radius * radius;
	if (delta < 0.0) {
		return false;
	}

	float firstHit = -dot - SquareRoot(delta);
	float secondHit = -dot + SquareRoot(delta);
	if (secondHit < 0.0) {
		return false;
	}
	hitDistance = FloatMax(0.0, firstHit);
	return true;
}

bool TraceFilter_RockShot(int entity, int contentsMask, any client)
{
	if (entity == client) {
		return false;
	}
	// Tracked rocks are tested at their historical position, not their current one.
	if (entity <= MaxClients || entity >= MAX_ROCK_EDICTS || !g_bTrackedRock[entity]) {
		return true;
	}
	return FindTrackedRock(EntIndexToEntRef(entity)) == -1;
}

int GetRollbackTicks(int client)
{
	if (!g_cvRockLagComp.BoolValue || IsFakeClient(client)) {
		return 0;
	}
	float tickInterval = GetTickInterval();
	float maxLag = float(MAX_HISTORY_FRAMES - 1) * tickInterval;
	if (g_cvMaxUnlag != null && g_cvMaxUnlag.FloatValue < maxLag) {
		maxLag = FloatMax(0.0, g_cvMaxUnlag.FloatValue);
	}
	float lagTime = FloatMax(0.0, GetClientLatency(client, NetFlow_Outgoing)) + GetClientInterp(client);
	int ticks = RoundToNearest(Clamp(lagTime, 0.0, maxLag) / tickInterval);
	int maxTicks = RoundToFloor(maxLag / tickInterval);
	return ticks > maxTicks ? maxTicks : ticks;
}

bool GetRockPositionAtTick(int rockIndex, int tick, float pos[3])
{
	if (tick == GetGameTickCount()) {
		int entity = EntRefToEntIndex(g_aRockEntities.Get(rockIndex, BLOCK_ENT_REF));
		GetEntPropVector(entity, Prop_Send, "m_vecOrigin", pos);
		return true;
	}
	ArrayList history = view_as<ArrayList>(g_aRockEntities.Get(rockIndex, BLOCK_POS_HISTORY));
	int index = GetHistoryIndex(tick);
	if (history.Get(index, 3) != tick) {
		return false;
	}
	history.GetArray(index, pos, 3);
	return true;
}

void ApplyDamageToRock(int rockIndex, int rockRef, const char[] weaponName, float weaponDamage, float weaponRange, float weaponRangeModifier, float distance, bool nativeDamage)
{
	if (rockIndex < 0 || rockIndex >= g_aRockEntities.Length || g_aRockEntities.Get(rockIndex, BLOCK_DETONATING)) {
		return;
	}

	if (distance <= 0.0) {
		distance = 1.0;
	}

	if (weaponDamage <= 0.0 || !IsDistanceAllowed(distance, weaponRange, nativeDamage)) {
		return;
	}

	float appliedDamage = weaponDamage;
	if (!nativeDamage && weaponRangeModifier > 0.0 && weaponRangeModifier < 1.0) {
		appliedDamage *= Pow(weaponRangeModifier, distance / 500.0);
	}

	float rockDamage = g_aRockEntities.Get(rockIndex, BLOCK_DMG_DEALT);
	rockDamage += appliedDamage;

	if (g_cvRockPrint.BoolValue) {
		PrintToChatAll("%t", "L4DRockLagcomp_WeaponRangeDamageRockHealth", weaponName, distance, appliedDamage, FloatMax(0.0, ROCK_HEALTH - rockDamage));
	}

	if (rockDamage >= ROCK_HEALTH) {
		g_aRockEntities.Set(rockIndex, 1, BLOCK_DETONATING);
		RequestFrame(Frame_DetonateRock, rockRef);
		return;
	}

	g_aRockEntities.Set(rockIndex, rockDamage, BLOCK_DMG_DEALT);
}

bool IsDistanceAllowed(float distance, float weaponRange, bool nativeDamage)
{
	float maxRange = g_cvRangeMaxAll.FloatValue;
	if (maxRange > 0.0 && distance > maxRange) {
		return false;
	}

	if (!nativeDamage && distance < g_cvRangeMinAll.FloatValue) {
		return false;
	}

	return weaponRange <= 0.0 || distance <= weaponRange;
}

void Frame_DetonateRock(any data)
{
	int entity = EntRefToEntIndex(data);
	if (entity == INVALID_ENT_REFERENCE || !IsValidEntity(entity)) {
		return;
	}

	L4D_DetonateProjectile(entity);
}

void AddTrackedRock(int rockRef)
{
	if (FindTrackedRock(rockRef) != -1) {
		return;
	}

	int entity = EntRefToEntIndex(rockRef);
	int index = g_aRockEntities.Push(rockRef);
	ArrayList posHistory = new ArrayList(4, MAX_HISTORY_FRAMES);
	g_aRockEntities.Set(index, posHistory, BLOCK_POS_HISTORY);
	g_aRockEntities.Set(index, 0.0, BLOCK_DMG_DEALT);
	g_aRockEntities.Set(index, GetGameTime(), BLOCK_SPAWN_TIME);
	g_aRockEntities.Set(index, -1.0, BLOCK_RELEASE_TIME);
	g_aRockEntities.Set(index, 0, BLOCK_DETONATING);
	g_aRockEntities.Set(index, 0.0, BLOCK_PROTECTED_UNTIL);
	g_aRockEntities.Set(index, RENDER_STATE_UNSET, BLOCK_RENDER_STATE);
	g_aRockEntities.Set(index, entity, BLOCK_ENT_INDEX);
	g_iTrackedRockCount = g_aRockEntities.Length;

	float pos[3];
	if (entity != INVALID_ENT_REFERENCE && entity > MaxClients && entity < MAX_ROCK_EDICTS && IsValidEntity(entity)) {
		g_bTrackedRock[entity] = true;
		GetEntPropVector(entity, Prop_Send, "m_vecOrigin", pos);
	}

	SeedRockHistory(index, pos);
}

void RemoveTrackedRock(int rockRef)
{
	int rockIndex = FindTrackedRock(rockRef);
	if (rockIndex != -1) {
		RemoveTrackedRockByIndex(rockIndex);
	}
}

void RemoveTrackedRockByIndex(int index)
{
	int storedEntity = g_aRockEntities.Get(index, BLOCK_ENT_INDEX);
	if (storedEntity > MaxClients && storedEntity < MAX_ROCK_EDICTS) {
		g_bTrackedRock[storedEntity] = false;
	}

	ArrayList posHistory = view_as<ArrayList>(g_aRockEntities.Get(index, BLOCK_POS_HISTORY));
	delete posHistory;
	g_aRockEntities.Erase(index);
	g_iTrackedRockCount = g_aRockEntities.Length;
}

void ClearTrackedRocks()
{
	if (g_aRockEntities != null) {
		for (int i = g_aRockEntities.Length - 1; i >= 0; i--) {
			RemoveTrackedRockByIndex(i);
		}
	}

	for (int i = 0; i < MAX_ROCK_EDICTS; i++) {
		g_bTrackedRock[i] = false;
	}
	g_iTrackedRockCount = 0;
}

int FindTrackedRock(int rockRef)
{
	for (int i = 0; i < g_aRockEntities.Length; i++) {
		if (g_aRockEntities.Get(i, BLOCK_ENT_REF) == rockRef) {
			return i;
		}
	}

	return -1;
}

void SeedRockHistory(int rockIndex, const float pos[3])
{
	ArrayList posHistory = view_as<ArrayList>(g_aRockEntities.Get(rockIndex, BLOCK_POS_HISTORY));
	for (int i = 0; i < MAX_HISTORY_FRAMES; i++) {
		posHistory.Set(i, -1, 3);
	}
	int index = GetHistoryIndex(GetGameTickCount());
	posHistory.SetArray(index, pos, 3);
	posHistory.Set(index, GetGameTickCount(), 3);
}

bool IsRockDamageAllowed(int rockIndex, float shotTime)
{
	float spawnTime = g_aRockEntities.Get(rockIndex, BLOCK_SPAWN_TIME);
	if (shotTime < spawnTime) {
		return false;
	}
	float releaseTime = g_aRockEntities.Get(rockIndex, BLOCK_RELEASE_TIME);
	if (releaseTime >= 0.0) {
		return shotTime >= view_as<float>(g_aRockEntities.Get(rockIndex, BLOCK_PROTECTED_UNTIL));
	}

	float fallbackTime = g_cvRockGodframes.FloatValue;
	if (fallbackTime <= 0.0) {
		return true;
	}

	return shotTime - spawnTime >= fallbackTime;
}

void UpdateRockRenderByRef(int rockRef)
{
	int rockIndex = FindTrackedRock(rockRef);
	if (rockIndex != -1) {
		UpdateRockRender(rockIndex);
	}
}

void UpdateRockRender(int rockIndex)
{
	int rockRef = g_aRockEntities.Get(rockIndex, BLOCK_ENT_REF);
	int entity = EntRefToEntIndex(rockRef);

	if (entity == INVALID_ENT_REFERENCE || !IsValidEntity(entity)) {
		return;
	}

	bool wantProtected = g_cvRockHitbox.BoolValue && g_cvRockGodframesRender.BoolValue && !IsRockDamageAllowed(rockIndex, GetGameTime());
	int desiredState = wantProtected ? RENDER_STATE_PROTECTED : RENDER_STATE_NORMAL;
	if (g_aRockEntities.Get(rockIndex, BLOCK_RENDER_STATE) == desiredState) {
		return;
	}

	g_aRockEntities.Set(rockIndex, desiredState, BLOCK_RENDER_STATE);
	if (wantProtected) {
		SetEntityRenderMode(entity, RENDER_TRANSCOLOR);
		SetEntityRenderColor(entity, 255, 255, 255, 200);
		return;
	}

	SetEntityRenderMode(entity, RENDER_NORMAL);
	SetEntityRenderColor(entity, 255, 255, 255, 255);
}

int GetHistoryIndex(int tick)
{
	int index = tick % MAX_HISTORY_FRAMES;
	return index < 0 ? index + MAX_HISTORY_FRAMES : index;
}

bool IsSurvivor(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client) && GetClientTeam(client) == 2;
}

void StringToLowerCase(char[] text)
{
	int length = strlen(text);
	for (int i = 0; i < length; i++) {
		text[i] = CharToLower(text[i]);
	}
}

float Clamp(float value, float valueMin, float valueMax)
{
	if (value < valueMin) {
		return valueMin;
	}

	if (value > valueMax) {
		return valueMax;
	}

	return value;
}

float FloatMax(float a, float b)
{
	return a > b ? a : b;
}
