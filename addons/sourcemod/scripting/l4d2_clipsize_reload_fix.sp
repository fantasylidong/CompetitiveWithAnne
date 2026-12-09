#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <dhooks>
#include <left4dhooks>
#include <l4d2util_constants>

// Has to cover every command the client re-predicts after a correction, i.e. a full round trip
#define BLOCK_WINDOW		1.0
#define BLOCK_REFRESH_LEAD	0.5
#define MAX_TRACKED_WEAPONS	19

#define GAMEDATA_FILE		"l4d2_clipsize_reload_fix"
#define DETOUR_GUN_RELOAD	"CTerrorGun::Reload"
#define DETOUR_SG_RELOAD	"CBaseShotgun::Reload"

enum
{
	Weapon_Gun,
	Weapon_Pistol,
	Weapon_Shotgun
};

enum struct TrackedWeaponInfo
{
	char classname[32];
	int stockClip;
	int weaponType;
	int currentClip;
}

TrackedWeaponInfo g_Weapons[MAX_TRACKED_WEAPONS];
int g_iWeaponCount;
StringMap g_hWeaponIndex;

bool g_bHasAnyModifiedClip;
int g_iCacheGen = 1;
ConVar g_hCvarZonemodWeapon;

DynamicDetour g_hDetourGunReload;
DynamicDetour g_hDetourShotgunReload;
bool g_bGunDetourActive;
bool g_bShotgunDetourActive;

int
	g_iBlockedWeapon[MAXPLAYERS + 1] = {INVALID_ENT_REFERENCE, ...},
	g_iBlockedClip[MAXPLAYERS + 1],
	g_iCachedWeaponRef[MAXPLAYERS + 1] = {INVALID_ENT_REFERENCE, ...},
	g_iCachedWeaponIdx[MAXPLAYERS + 1] = {-1, ...},
	g_iCachedGen[MAXPLAYERS + 1];

bool
	g_bPreThinkHooked[MAXPLAYERS + 1];

float
	g_fSavedNext[MAXPLAYERS + 1],
	g_fBlockedNext[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name        = "[L4D2] Clip Size Reload Fix",
	author      = "Sir",
	description = "Stops the reload animation glitch when reloading a full clip of a weapon with a changed clip size",
	version     = "2.0",
	url         = "https://github.com/SirPlease/L4D2-Competitive-Rework"
};

public void OnPluginStart()
{
	g_hWeaponIndex = new StringMap();
	g_iWeaponCount = 0;

	// Stock clip sizes, client predicted values for weapons
	AddWeapon("weapon_pistol",            15,  Weapon_Pistol);
	AddWeapon("weapon_pistol_magnum",     8,   Weapon_Pistol);
	AddWeapon("weapon_smg",               50,  Weapon_Gun);
	AddWeapon("weapon_smg_silenced",      50,  Weapon_Gun);
	AddWeapon("weapon_smg_mp5",           50,  Weapon_Gun);
	AddWeapon("weapon_rifle",             50,  Weapon_Gun);
	AddWeapon("weapon_rifle_ak47",        40,  Weapon_Gun);
	AddWeapon("weapon_rifle_desert",      60,  Weapon_Gun);
	AddWeapon("weapon_rifle_sg552",       50,  Weapon_Gun);
	AddWeapon("weapon_rifle_m60",         150, Weapon_Gun);
	AddWeapon("weapon_hunting_rifle",     15,  Weapon_Gun);
	AddWeapon("weapon_sniper_military",   30,  Weapon_Gun);
	AddWeapon("weapon_sniper_scout",      15,  Weapon_Gun);
	AddWeapon("weapon_sniper_awp",        20,  Weapon_Gun);
	AddWeapon("weapon_grenade_launcher",  1,   Weapon_Gun);
	AddWeapon("weapon_pumpshotgun",       8,   Weapon_Shotgun);
	AddWeapon("weapon_shotgun_chrome",    8,   Weapon_Shotgun);
	AddWeapon("weapon_autoshotgun",       10,  Weapon_Shotgun);
	AddWeapon("weapon_shotgun_spas",      10,  Weapon_Shotgun);

	InitReloadDetours();

	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_death", Event_PlayerReset, EventHookMode_Post);
	HookEvent("player_team", Event_PlayerReset, EventHookMode_Post);
	AddCommandListener(Cmd_OnWeaponAttrChanged, "sm_weapon");
	AddCommandListener(Cmd_OnWeaponAttrChanged, "sm_weapon_attributes_reset");
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		ReleaseBlock(i);
	}

	if (g_hDetourGunReload != null)
	{
		if (g_bGunDetourActive)
		{
			g_hDetourGunReload.Disable(Hook_Post, Detour_OnReloadPost);
			g_bGunDetourActive = false;
		}
		delete g_hDetourGunReload;
	}

	if (g_hDetourShotgunReload != null)
	{
		if (g_bShotgunDetourActive)
		{
			g_hDetourShotgunReload.Disable(Hook_Post, Detour_OnReloadPost);
			g_bShotgunDetourActive = false;
		}
		delete g_hDetourShotgunReload;
	}
}

public void OnAllPluginsLoaded()
{
	BindZonemodWeaponHook();
	RefreshModifiedClipCache();
}

public void OnConfigsExecuted()
{
	BindZonemodWeaponHook();
	RefreshModifiedClipCache();
	RequestFrame(Frame_RefreshModifiedClipCache);
}

public void OnMapStart()
{
	RefreshModifiedClipCache();
	// Low-frequency safety net for clip-size changes that bypass sm_weapon / ZonemodWeapon
	// (e.g. another plugin calling L4D2_SetIntWeaponAttribute), so the sparse detours still
	// switch on when the first weapon becomes modified.
	CreateTimer(5.0, Timer_RefreshModifiedClipCache, _, TIMER_REPEAT|TIMER_FLAG_NO_MAPCHANGE);
}

Action Timer_RefreshModifiedClipCache(Handle timer)
{
	RefreshModifiedClipCache();
	return Plugin_Continue;
}

public void OnMapEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		g_bPreThinkHooked[i] = false;
		g_iBlockedWeapon[i] = INVALID_ENT_REFERENCE;
		g_iCachedWeaponRef[i] = INVALID_ENT_REFERENCE;
		g_iCachedWeaponIdx[i] = -1;
		g_iCachedGen[i] = 0;
	}
}

void InitReloadDetours()
{
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "gamedata/%s.txt", GAMEDATA_FILE);
	if (!FileExists(path))
	{
		LogError("[l4d2_clipsize_reload_fix] Missing gamedata \"%s.txt\"; using reload command fallback.", GAMEDATA_FILE);
		return;
	}

	GameData gd = new GameData(GAMEDATA_FILE);
	if (gd == null)
	{
		LogError("[l4d2_clipsize_reload_fix] Failed to load gamedata \"%s\"; using reload command fallback.", GAMEDATA_FILE);
		return;
	}

	if (gd.GetMemSig(DETOUR_GUN_RELOAD) != Address_Null)
		g_hDetourGunReload = DynamicDetour.FromConf(gd, DETOUR_GUN_RELOAD);
	if (gd.GetMemSig(DETOUR_SG_RELOAD) != Address_Null)
		g_hDetourShotgunReload = DynamicDetour.FromConf(gd, DETOUR_SG_RELOAD);

	delete gd;
}

void SyncReloadDetours()
{
	if (g_hDetourGunReload != null)
	{
		if (g_bHasAnyModifiedClip && !g_bGunDetourActive)
		{
			if (g_hDetourGunReload.Enable(Hook_Post, Detour_OnReloadPost))
				g_bGunDetourActive = true;
			else
				LogError("[l4d2_clipsize_reload_fix] Failed to enable detour \"%s\".", DETOUR_GUN_RELOAD);
		}
		else if (!g_bHasAnyModifiedClip && g_bGunDetourActive)
		{
			g_hDetourGunReload.Disable(Hook_Post, Detour_OnReloadPost);
			g_bGunDetourActive = false;
		}
	}

	if (g_hDetourShotgunReload != null)
	{
		if (g_bHasAnyModifiedClip && !g_bShotgunDetourActive)
		{
			if (g_hDetourShotgunReload.Enable(Hook_Post, Detour_OnReloadPost))
				g_bShotgunDetourActive = true;
			else
				LogError("[l4d2_clipsize_reload_fix] Failed to enable detour \"%s\".", DETOUR_SG_RELOAD);
		}
		else if (!g_bHasAnyModifiedClip && g_bShotgunDetourActive)
		{
			g_hDetourShotgunReload.Disable(Hook_Post, Detour_OnReloadPost);
			g_bShotgunDetourActive = false;
		}
	}

	if (!g_bHasAnyModifiedClip)
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			if (g_iBlockedWeapon[i] != INVALID_ENT_REFERENCE || g_bPreThinkHooked[i])
				ReleaseBlock(i);
		}
	}
}

void BindZonemodWeaponHook()
{
	if (g_hCvarZonemodWeapon != null)
		return;

	g_hCvarZonemodWeapon = FindConVar("ZonemodWeapon");
	if (g_hCvarZonemodWeapon != null)
		g_hCvarZonemodWeapon.AddChangeHook(OnZonemodWeaponChanged);
}

void OnZonemodWeaponChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	RefreshModifiedClipCache();
	RequestFrame(Frame_RefreshModifiedClipCache);
}

void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	RefreshModifiedClipCache();
}

void Event_PlayerReset(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
		ReleaseBlock(client);
}

Action Cmd_OnWeaponAttrChanged(int client, const char[] command, int argc)
{
	RequestFrame(Frame_RefreshModifiedClipCache);
	return Plugin_Continue;
}

void Frame_RefreshModifiedClipCache()
{
	RefreshModifiedClipCache();
}

void RefreshModifiedClipCache()
{
	if (GetFeatureStatus(FeatureType_Native, "L4D2_GetIntWeaponAttribute") != FeatureStatus_Available)
		return;

	bool anyModified = false;
	for (int i = 0; i < g_iWeaponCount; i++)
	{
		int clipSize = L4D2_GetIntWeaponAttribute(g_Weapons[i].classname, L4D2IWA_ClipSize);
		g_Weapons[i].currentClip = clipSize;
		if (clipSize > 0 && clipSize != g_Weapons[i].stockClip)
			anyModified = true;
	}

	g_bHasAnyModifiedClip = anyModified;
	g_iCacheGen++;
	SyncReloadDetours();
}

void AddWeapon(const char[] sClassname, int iStockClip, int iType)
{
	int idx = g_iWeaponCount++;
	strcopy(g_Weapons[idx].classname, sizeof(g_Weapons[].classname), sClassname);
	g_Weapons[idx].stockClip = iStockClip;
	g_Weapons[idx].weaponType = iType;
	g_Weapons[idx].currentClip = iStockClip;
	g_hWeaponIndex.SetValue(sClassname, idx);
}

public void OnClientDisconnect(int client)
{
	ReleaseBlock(client);
	g_iCachedWeaponRef[client] = INVALID_ENT_REFERENCE;
	g_iCachedWeaponIdx[client] = -1;
	g_iCachedGen[client] = 0;
}

public void OnPlayerRunCmdPost(int client, int buttons, int impulse, const float vel[3], const float angles[3], int weapon, int subtype, int cmdnum, int tickcount, int seed, const int mouse[2])
{
	if ((g_bGunDetourActive && g_bShotgunDetourActive) || !(buttons & IN_RELOAD))
		return;
	if (!IsClientInGame(client) || IsFakeClient(client) || GetClientTeam(client) != L4D2Team_Survivor || !IsPlayerAlive(client))
		return;

	int iWeapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (iWeapon > MaxClients && IsValidEntity(iWeapon) && ClientWouldMispredictReload(client, iWeapon, buttons, true))
		ApplyBlock(client, iWeapon);
}

MRESReturn Detour_OnReloadPost(int iWeapon, DHookReturn hReturn)
{
	// Only care when the engine refused the reload while modified clip sizes exist
	if (!g_bHasAnyModifiedClip || hReturn.Value != 0)
		return MRES_Ignored;

	if (iWeapon <= MaxClients || !IsValidEntity(iWeapon))
		return MRES_Ignored;

	int client = GetEntPropEnt(iWeapon, Prop_Send, "m_hOwner");
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client) || GetClientTeam(client) != L4D2Team_Survivor || !IsPlayerAlive(client))
		return MRES_Ignored;

	int buttons = GetClientButtons(client);
	if (!(buttons & IN_RELOAD))
		return MRES_Ignored;

	if (GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon") != iWeapon)
		return MRES_Ignored;

	if (!ClientWouldMispredictReload(client, iWeapon, buttons))
		return MRES_Ignored;

	ApplyBlock(client, iWeapon);
	return MRES_Ignored;
}

void ApplyBlock(int client, int iWeapon)
{
	int iWeaponRef = EntIndexToEntRef(iWeapon);
	g_iBlockedClip[client] = GetEntProp(iWeapon, Prop_Send, "m_iClip1");

	// Keep the time from before the block, unless something else changed the timer since
	float fNext = GetEntPropFloat(iWeapon, Prop_Send, "m_flNextPrimaryAttack");
	if (iWeaponRef != g_iBlockedWeapon[client] || fNext != g_fBlockedNext[client])
		g_fSavedNext[client] = fNext;

	g_iBlockedWeapon[client] = iWeaponRef;
	g_fBlockedNext[client] = GetGameTime() + BLOCK_WINDOW;
	if (g_fBlockedNext[client] < fNext)
		g_fBlockedNext[client] = fNext;

	SetEntPropFloat(iWeapon, Prop_Send, "m_flNextPrimaryAttack", g_fBlockedNext[client]);

	if (!g_bPreThinkHooked[client])
	{
		SDKHook(client, SDKHook_PreThink, OnBlockedClientPreThink);
		g_bPreThinkHooked[client] = true;
	}
}

void OnBlockedClientPreThink(int client)
{
	if (g_iBlockedWeapon[client] == INVALID_ENT_REFERENCE || !IsClientInGame(client) || !IsPlayerAlive(client) || GetClientTeam(client) != L4D2Team_Survivor)
	{
		ReleaseBlock(client);
		return;
	}

	int buttons = GetClientButtons(client);
	int iActive = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");

	// Release the block before ItemPostFrame runs on this tick, so a shot or a switched weapon isn't held up by it
	if (!(buttons & IN_RELOAD) || (buttons & IN_ATTACK) || iActive == -1 || EntIndexToEntRef(iActive) != g_iBlockedWeapon[client])
	{
		ReleaseBlock(client);
		return;
	}

	// Keep block alive across sustained R hold only while the client would still mispredict
	if (!ClientWouldMispredictReload(client, iActive, buttons))
	{
		ReleaseBlock(client);
		return;
	}

	if (GetGameTime() + BLOCK_REFRESH_LEAD >= g_fBlockedNext[client])
	{
		ApplyBlock(client, iActive);
	}
}

/*
	Whether this reload was refused by the server because of the changed clip size (while the client predicts a reload)
	Basically mirrors the checks in CTerrorGun::Reload, CBaseShotgun::Reload and CBaseCombatWeapon::DefaultReload.
*/
bool ClientWouldMispredictReload(int client, int iWeapon, int buttons, bool fallbackOnly = false)
{
	int iWeaponRef = EntIndexToEntRef(iWeapon);
	int idx = -1;

	if (g_iCachedWeaponRef[client] == iWeaponRef && g_iCachedGen[client] == g_iCacheGen)
	{
		idx = g_iCachedWeaponIdx[client];
	}
	else
	{
		char sClassname[64];
		GetEntityClassname(iWeapon, sClassname, sizeof(sClassname));

		int foundIdx;
		if (g_hWeaponIndex.GetValue(sClassname, foundIdx))
			idx = foundIdx;

		g_iCachedWeaponRef[client] = iWeaponRef;
		g_iCachedWeaponIdx[client] = idx;
		g_iCachedGen[client] = g_iCacheGen;
	}

	if (idx == -1)
		return false;

	int iStockClip = g_Weapons[idx].stockClip;
	int iType = g_Weapons[idx].weaponType;
	bool detourActive = iType == Weapon_Shotgun ? g_bShotgunDetourActive : g_bGunDetourActive;
	if (fallbackOnly && detourActive)
		return false;

	// Always read the live attribute: other plugins (or left4dhooks reloading weapon scripts)
	// can change clip sizes without going through sm_weapon, so the cached value may be stale.
	// This path only runs on a reload press / inside a block window, so the native cost is small.
	int iClipSize = L4D2_GetIntWeaponAttribute(g_Weapons[idx].classname, L4D2IWA_ClipSize);
	if (detourActive && iClipSize != g_Weapons[idx].currentClip)
	{
		g_Weapons[idx].currentClip = iClipSize;
		RequestFrame(Frame_RefreshModifiedClipCache);
	}
	if (iClipSize <= 0 || iClipSize == iStockClip)
		return false;

	if (GetEntProp(iWeapon, Prop_Send, "m_bInReload"))
		return false;

	// Both sides refuse while this timer runs, and it's the one we're using (if we already are, it's in the future too)
	if (GetGameTime() < GetEntPropFloat(iWeapon, Prop_Send, "m_flNextPrimaryAttack") && iWeaponRef != g_iBlockedWeapon[client])
		return false;

	// Dual pistols double the clip on both sides
	if (GetEntProp(iWeapon, Prop_Send, "m_isDualWielding"))
	{
		iClipSize *= 2;
		iStockClip *= 2;
	}

	// The server only refuses a full clip
	int iClip = GetEntProp(iWeapon, Prop_Send, "m_iClip1");
	if (iClip != iClipSize)
		return false;

	// Pistol ammo is infinite, the rest needs reserve ammo to reload from
	if (iType != Weapon_Pistol && GetReserveAmmo(client, iWeapon) < 1)
		return false;

	// Shotguns don't reload with attack or shove held, and only to fill a clip that's short (a negative count counts as nothing)
	if (iType == Weapon_Shotgun)
		return !(buttons & (IN_ATTACK | IN_ATTACK2)) && !GetEntProp(iWeapon, Prop_Send, "m_reloadState") && iStockClip > iClip;

	// Other guns reload whenever the count to fill isn't 0, a negative one included
	return true;
}

void ReleaseBlock(int client)
{
	UnhookClientPreThink(client);

	int iWeapon = EntRefToEntIndex(g_iBlockedWeapon[client]);
	g_iBlockedWeapon[client] = INVALID_ENT_REFERENCE;

	if (iWeapon == INVALID_ENT_REFERENCE)
		return;

	// Ignore if something else (a shove, a deploy) modified the timer since the block
	if (GetEntPropFloat(iWeapon, Prop_Send, "m_flNextPrimaryAttack") == g_fBlockedNext[client])
		SetEntPropFloat(iWeapon, Prop_Send, "m_flNextPrimaryAttack", g_fSavedNext[client]);

	// A queued reload can only be refused while the clip is still full
	if (GetEntProp(iWeapon, Prop_Send, "m_iClip1") == g_iBlockedClip[client])
		SetEntPropFloat(iWeapon, Prop_Send, "m_reloadQueuedStartTime", 0.0);
}

void UnhookClientPreThink(int client)
{
	if (client <= 0 || client > MaxClients || !g_bPreThinkHooked[client])
		return;

	if (IsClientInGame(client))
		SDKUnhook(client, SDKHook_PreThink, OnBlockedClientPreThink);

	g_bPreThinkHooked[client] = false;
}

int GetReserveAmmo(int client, int iWeapon)
{
	int iAmmoType = GetEntProp(iWeapon, Prop_Send, "m_iPrimaryAmmoType");
	if (iAmmoType < 0)
		return 0;

	return GetEntProp(client, Prop_Send, "m_iAmmo", _, iAmmoType);
}
