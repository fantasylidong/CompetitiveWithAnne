#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <dhooks>
#undef REQUIRE_EXTENSIONS
#include <sourcescramble>
#define REQUIRE_EXTENSIONS
#include <l4d2util_constants>

#define GAMEDATA_FILE				"l4d2_pistol_delay"
#define PATCH_DUALIES_DELAY			"CPistol::GetRateOfFire::DualiesDelay"
#define DUALIES_OPCODE_OFFSET		"CPistol::GetRateOfFire::DualiesDelayOpcodeSize"
#define DETOUR_RATE_OF_FIRE			"CPistol::GetRateOfFire"
#define RATE_OF_FIRE_OFFSET_NAME	"CTerrorGun::GetRateOfFire"

#define MIN_RATE_OF_FIRE			0.001
#define MAX_RATE_OF_FIRE			5.0

#define DEF_RITE_OF_FIRE_SINGLE		0.175	// Stock weapon_pistol CycleTime
#define DEF_RITE_OF_FIRE_DUALIES	0.075	// Look at function 'CPistol::GetRateOfFire'

float
	g_fPistolDelaySingle = DEF_RITE_OF_FIRE_SINGLE,
	g_fPistolDelayDualies = DEF_RITE_OF_FIRE_DUALIES;

ConVar
	g_hPistolDelayDualies = null,
	g_hPistolDelaySingle = null;

// Primary 0-CPU Linux path: MemoryBlock(4) + MemoryPatch redirecting movss 0xc358ec, %xmm0
MemoryPatch
	g_hDualiesPatch = null;

MemoryBlock
	g_hDualiesDelayMem = null;

bool
	g_bDualiesPatchActive = false;

// Sparse/fallback paths (only enabled when custom single delay is configured or patch unavailable)
DynamicDetour
	g_hDetourRateOfFire = null;

bool
	g_bDetourActive = false;

DynamicHook
	g_hRateOfFire = null;

bool
	g_bVTableFallbackActive = false;

public Plugin myinfo =
{
	name = "L4D2 pistol delay",
	author = "A1m`",
	version = "2.0",
	description = "Allows you to adjust the rate of fire of pistols (with a high tickrate, the rate of fire of dual pistols is very high).",
	url = "https://github.com/SirPlease/L4D2-Competitive-Rework"
};

public void OnPluginStart()
{
	LoadTranslations("l4d2_pistol_delay.phrases");

	// Value 'DEF_RITE_OF_FIRE_DUALIES' probably too low for a high tickrate
	g_hPistolDelayDualies = CreateConVar( \
		"l4d_pistol_delay_dualies", \
		"0.1", "Minimum time (in seconds) between dual pistol shots", \
		FCVAR_NONE, \
		true, MIN_RATE_OF_FIRE, true, MAX_RATE_OF_FIRE \
	);

	char sDefValue[64];
	FloatToString(DEF_RITE_OF_FIRE_SINGLE, sDefValue, sizeof(sDefValue));

	g_hPistolDelaySingle = CreateConVar( \
		"l4d_pistol_delay_single", \
		sDefValue, \
		"Minimum time (in seconds) between single pistol shots", \
		FCVAR_NONE, \
		true, MIN_RATE_OF_FIRE, true, MAX_RATE_OF_FIRE \
	);

	g_fPistolDelaySingle = ClampFloat(g_hPistolDelaySingle.FloatValue, MIN_RATE_OF_FIRE, MAX_RATE_OF_FIRE);
	g_fPistolDelayDualies = ClampFloat(g_hPistolDelayDualies.FloatValue, MIN_RATE_OF_FIRE, MAX_RATE_OF_FIRE);

	InitGameData();
	SyncRuntimeMode();

	g_hPistolDelayDualies.AddChangeHook(Cvars_Changed);
	g_hPistolDelaySingle.AddChangeHook(Cvars_Changed);
}

public void OnPluginEnd()
{
	if (g_hDetourRateOfFire != null) {
		if (g_bDetourActive) {
			g_hDetourRateOfFire.Disable(Hook_Pre, CPistol_OnGetRateOfFire);
			g_bDetourActive = false;
		}
		delete g_hDetourRateOfFire;
	}

	if (g_bVTableFallbackActive) {
		DHookRemoveEntityListener(ListenType_Created, OnEntityCreatedFallback);
		g_bVTableFallbackActive = false;
	}
	delete g_hRateOfFire;

	// Restore original instruction bytes BEFORE freeing MemoryBlock
	if (g_hDualiesPatch != null) {
		if (g_bDualiesPatchActive) {
			g_hDualiesPatch.Disable();
			g_bDualiesPatchActive = false;
		}
		delete g_hDualiesPatch;
	}

	delete g_hDualiesDelayMem;
}

public void OnLibraryRemoved(const char[] name)
{
	if (strcmp(name, "sourcescramble") != 0 || !g_bDualiesPatchActive)
		return;

	g_hDualiesPatch = null;
	g_hDualiesDelayMem = null;
	g_bDualiesPatchActive = false;
	SyncRuntimeMode();
}

void InitGameData()
{
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "gamedata/%s.txt", GAMEDATA_FILE);
	if (!FileExists(path)) {
		LogError("[l4d2_pistol_delay] Missing gamedata \"%s.txt\"; plugin idle.", GAMEDATA_FILE);
		return;
	}

	GameData hGamedata = new GameData(GAMEDATA_FILE);
	if (hGamedata == null) {
		LogError("[l4d2_pistol_delay] Failed to load gamedata \"%s\"; plugin idle.", GAMEDATA_FILE);
		return;
	}

	// Primary 0-CPU path: MemoryBlock(4) + MemoryPatch on CPistol::GetRateOfFire+0x46
	bool bHasRateOfFireSig = hGamedata.GetMemSig(DETOUR_RATE_OF_FIRE) != Address_Null;
	int iOpcodeSize = hGamedata.GetOffset(DUALIES_OPCODE_OFFSET);
	if (bHasRateOfFireSig && iOpcodeSize > 0
		&& GetFeatureStatus(FeatureType_Native, "MemoryPatch.CreateFromConf") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "MemoryBlock.StoreToOffset") == FeatureStatus_Available)
	{
		g_hDualiesPatch = MemoryPatch.CreateFromConf(hGamedata, PATCH_DUALIES_DELAY);
		if (g_hDualiesPatch != null && g_hDualiesPatch.Validate()) {
			g_hDualiesDelayMem = new MemoryBlock(4);
			if (g_hDualiesDelayMem != null && g_hDualiesDelayMem.Address != Address_Null) {
				g_hDualiesDelayMem.StoreToOffset(0, view_as<int>(g_fPistolDelayDualies), NumberType_Int32);
				if (g_hDualiesPatch.Enable()) {
					StoreToAddress(g_hDualiesPatch.Address + view_as<Address>(iOpcodeSize), view_as<int>(g_hDualiesDelayMem.Address), NumberType_Int32);
					g_bDualiesPatchActive = true;
				}
			}
		}

		if (!g_bDualiesPatchActive) {
			delete g_hDualiesPatch;
			delete g_hDualiesDelayMem;
			LogError("[l4d2_pistol_delay] MemoryPatch verify/enable failed; enabling DHook fallback.");
		}
	}

	// Prepare optional DynamicDetour (idle when 0-CPU patch active and single delay is default)
	if (bHasRateOfFireSig)
		g_hDetourRateOfFire = DynamicDetour.FromConf(hGamedata, DETOUR_RATE_OF_FIRE);

	// Last-resort vtable fallback for platforms without CPistol::GetRateOfFire signature (e.g. Windows)
	if (g_hDetourRateOfFire == null) {
		int iGetRateOfFireOffset = hGamedata.GetOffset(RATE_OF_FIRE_OFFSET_NAME);
		if (iGetRateOfFireOffset != -1) {
			g_hRateOfFire = new DynamicHook(iGetRateOfFireOffset, HookType_Entity, ReturnType_Float, ThisPointer_CBaseEntity);
		} else {
			LogError("[l4d2_pistol_delay] Failed to get offset \"%s\"; plugin idle.", RATE_OF_FIRE_OFFSET_NAME);
		}
	}

	delete hGamedata;
}

void SyncRuntimeMode()
{
	if (g_bDualiesPatchActive && g_hDualiesDelayMem != null) {
		g_hDualiesDelayMem.StoreToOffset(0, view_as<int>(g_fPistolDelayDualies), NumberType_Int32);
	}

	bool bNeedDetour = (!g_bDualiesPatchActive || !IsDefaultSingleDelay());
	if (g_hDetourRateOfFire != null) {
		if (bNeedDetour && !g_bDetourActive) {
			if (g_hDetourRateOfFire.Enable(Hook_Pre, CPistol_OnGetRateOfFire)) {
				g_bDetourActive = true;
			} else {
				LogError("[l4d2_pistol_delay] Failed to enable detour \"%s\".", DETOUR_RATE_OF_FIRE);
			}
		} else if (!bNeedDetour && g_bDetourActive) {
			g_hDetourRateOfFire.Disable(Hook_Pre, CPistol_OnGetRateOfFire);
			g_bDetourActive = false;
		}
		return;
	}

	if (!g_bDualiesPatchActive && g_hRateOfFire != null && !g_bVTableFallbackActive) {
		DHookAddEntityListener(ListenType_Created, OnEntityCreatedFallback);
		g_bVTableFallbackActive = true;
		HookExistingPistols();
	}
}

void HookExistingPistols()
{
	int iEntity = INVALID_ENT_REFERENCE;
	while ((iEntity = FindEntityByClassname(iEntity, "weapon_pistol")) != INVALID_ENT_REFERENCE) {
		if (IsValidEntity(iEntity)) {
			g_hRateOfFire.HookEntity(Hook_Pre, iEntity, CPistol_OnGetRateOfFire);
		}
	}
}

void OnEntityCreatedFallback(int iEntity, const char[] sEntityName)
{
	if (!g_bVTableFallbackActive || g_hRateOfFire == null) {
		return;
	}

	if (sEntityName[0] != 'w' || strcmp("weapon_pistol", sEntityName) != 0) {
		return;
	}

	g_hRateOfFire.HookEntity(Hook_Pre, iEntity, CPistol_OnGetRateOfFire);
}

void Cvars_Changed(ConVar hConVar, const char[] sOldValue, const char[] sNewValue)
{
	g_fPistolDelaySingle = ClampFloat(g_hPistolDelaySingle.FloatValue, MIN_RATE_OF_FIRE, MAX_RATE_OF_FIRE);
	g_fPistolDelayDualies = ClampFloat(g_hPistolDelayDualies.FloatValue, MIN_RATE_OF_FIRE, MAX_RATE_OF_FIRE);
	SyncRuntimeMode();
}

MRESReturn CPistol_OnGetRateOfFire(int iWeapon, DHookReturn hReturn)
{
	int iOwner = GetEntPropEnt(iWeapon, Prop_Send, "m_hOwner");

	if (iOwner > 0 && iOwner <= MaxClients && IsClientInGame(iOwner) && IsIncapacitated(iOwner)) {
		return MRES_Ignored;
	}

	if (GetEntProp(iWeapon, Prop_Send, "m_isDualWielding", 1) < 1) {
		hReturn.Value = (GetEntProp(iWeapon, Prop_Send, "m_iClip1") <= 0) ? 1.5 * g_fPistolDelaySingle : g_fPistolDelaySingle;
		return MRES_Supercede;
	}

	if (g_bDualiesPatchActive) {
		return MRES_Ignored;
	}

	hReturn.Value = (GetEntProp(iWeapon, Prop_Send, "m_iClip1") <= 0) ? 0.2 : g_fPistolDelayDualies;
	return MRES_Supercede;
}

bool IsDefaultSingleDelay()
{
	return FloatAbs(g_fPistolDelaySingle - DEF_RITE_OF_FIRE_SINGLE) < 0.0001;
}

bool IsIncapacitated(int iClient)
{
	if (GetEntProp(iClient, Prop_Send, "m_lifeState") == LIFE_ALIVE) {
		return (GetEntProp(iClient, Prop_Send, "m_isIncapacitated", 1) > 0);
	}

	return false;
}

float ClampFloat(float inc, float low, float high)
{
	return (inc > high) ? high : ((inc < low) ? low : inc);
}
