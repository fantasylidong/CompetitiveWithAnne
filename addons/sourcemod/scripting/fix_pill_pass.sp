#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <sourcescramble>
#include <dhooks>

#define GAMEDATA "fix_pill_pass"
#define PASS_INFLIGHT_WINDOW 0.5

int g_iOffs_m_hDroppingPlayer = -1; // CTerrorWeapon: the survivor who threw the item
int g_iOffs_m_hDropTarget     = -1; // CTerrorWeapon: the survivor the item is headed to
MemoryPatch g_hIsInCombatPatch;
ConVar g_hCvarReloadPass;
bool g_bReloadPass = true;

float g_fIncomingPassAt[MAXPLAYERS + 1];
bool g_bHooked[MAXPLAYERS + 1];
bool g_bHoldingBeltItem[MAXPLAYERS + 1];
int g_iBeltWeaponRef[MAXPLAYERS + 1] = {INVALID_ENT_REFERENCE, ...};

public Plugin myinfo =
{
	name = "[L4D/2] Fix Pill Passing",
	author = "Alan, A1m`, Forgetest, Sir",
	description = "Fixes being unable to pass Pills to Survivor considered 'In Combat' + Pills being thrown away.",
	version = "1.2"
};

public void OnPluginStart()
{
	int iBaseOffs = FindSendPropInfo("CTerrorWeapon", "m_nUpgradedPrimaryAmmoLoaded");
	if (iBaseOffs == -1)
		SetFailState("Could not find offset: CTerrorWeapon->m_nUpgradedPrimaryAmmoLoaded");

	g_iOffs_m_hDroppingPlayer = iBaseOffs + 8;
	g_iOffs_m_hDropTarget     = iBaseOffs + 12;

	GameData hGameData = new GameData(GAMEDATA);
	if (hGameData == null)
		SetFailState("Failed to load \"%s.txt\" gamedata.", GAMEDATA);

	g_hIsInCombatPatch = MemoryPatch.CreateFromConf(hGameData, "IsInCombatPillPass");
	if (g_hIsInCombatPatch == null || !g_hIsInCombatPatch.Validate())
		SetFailState("Failed to validate \"IsInCombatPillPass\" target.");
	if (!g_hIsInCombatPatch.Enable())
		SetFailState("Failed to patch \"IsInCombatPillPass\" target.");

	DynamicDetour hDetour = DynamicDetour.FromConf(hGameData, "CBaseBeltItem::SecondaryAttack");
	if (!hDetour)
		SetFailState("Missing signature \""..."CBaseBeltItem::SecondaryAttack"..."\"");
	if (!hDetour.Enable(Hook_Post, BaseBeltItem_SecondaryAttack_Post))
		SetFailState("Failed to detour \""..."CBaseBeltItem::SecondaryAttack"..."\"");

	delete hDetour;
	delete hGameData;

	g_hCvarReloadPass = CreateConVar("fix_pill_pass_reload", "1", "Reload while holding pills or adrenaline makes players use the shove path.", _, true, 0.0, true, 1.0);
	g_hCvarReloadPass.AddChangeHook(OnReloadPassChanged);
	g_bReloadPass = g_hCvarReloadPass.BoolValue;

	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_death", Event_PlayerReset, EventHookMode_Post);
	HookEvent("player_team", Event_PlayerTeam, EventHookMode_Post);
	HookEvent("bot_player_replace", Event_BotPlayerReplace, EventHookMode_Post);

	for (int i = 1; i <= MaxClients; i++)
	{
		g_bHooked[i] = false;
		g_bHoldingBeltItem[i] = false;
		g_iBeltWeaponRef[i] = INVALID_ENT_REFERENCE;
		if (IsClientInGame(i) && !IsFakeClient(i))
		{
			HookHumanClient(i);
			SyncHeldBeltItem(i);
		}
	}
}

public void OnConfigsExecuted()
{
	g_bReloadPass = g_hCvarReloadPass.BoolValue;
}

void OnReloadPassChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	g_bReloadPass = convar.BoolValue;
}

public void OnPluginEnd()
{
	if (g_hIsInCombatPatch != null)
		g_hIsInCombatPatch.Disable();

	for (int i = 1; i <= MaxClients; i++)
		UnhookHumanClient(i);
}

public void OnMapEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		g_fIncomingPassAt[i] = 0.0;
		g_bHooked[i] = false;
		g_bHoldingBeltItem[i] = false;
		g_iBeltWeaponRef[i] = INVALID_ENT_REFERENCE;
	}
}

public void OnClientPutInServer(int client)
{
	g_bHooked[client] = false;
	g_bHoldingBeltItem[client] = false;
	g_iBeltWeaponRef[client] = INVALID_ENT_REFERENCE;
	if (!IsFakeClient(client))
	{
		HookHumanClient(client);
		SyncHeldBeltItem(client);
	}
}

public void OnClientDisconnect(int client)
{
	UnhookHumanClient(client);
	g_fIncomingPassAt[client] = 0.0;
}

void HookHumanClient(int client)
{
	if (g_bHooked[client] || !IsClientInGame(client) || IsFakeClient(client))
		return;

	SDKHook(client, SDKHook_WeaponSwitchPost, OnWeaponSwitchPost);
	g_bHooked[client] = true;
}

void UnhookHumanClient(int client)
{
	if (client < 1 || client > MaxClients)
		return;

	if (g_bHooked[client])
	{
		if (IsClientInGame(client))
			SDKUnhook(client, SDKHook_WeaponSwitchPost, OnWeaponSwitchPost);
		g_bHooked[client] = false;
	}

	g_bHoldingBeltItem[client] = false;
	g_iBeltWeaponRef[client] = INVALID_ENT_REFERENCE;
}

void Event_RoundStart(Event event, const char[] sEventName, bool dontBroadcast)
{
	for (int i = 1; i <= MaxClients; ++i)
	{
		g_fIncomingPassAt[i] = 0.0;
		g_bHoldingBeltItem[i] = false;
		g_iBeltWeaponRef[i] = INVALID_ENT_REFERENCE;
		if (IsClientInGame(i) && !IsFakeClient(i))
			SyncHeldBeltItem(i);
	}
}

void Event_PlayerReset(Event event, const char[] sEventName, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client >= 1 && client <= MaxClients)
	{
		g_bHoldingBeltItem[client] = false;
		g_iBeltWeaponRef[client] = INVALID_ENT_REFERENCE;
	}
}

void Event_PlayerTeam(Event event, const char[] sEventName, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if (client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (event.GetInt("team") == 2)
		RequestFrame(Frame_SyncHeldBeltItem, userid);
	else
	{
		g_bHoldingBeltItem[client] = false;
		g_iBeltWeaponRef[client] = INVALID_ENT_REFERENCE;
	}
}

void Frame_SyncHeldBeltItem(any userid)
{
	int client = GetClientOfUserId(userid);
	if (client >= 1 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client))
		SyncHeldBeltItem(client);
}

void Event_BotPlayerReplace(Event event, const char[] sEventName, bool dontBroadcast)
{
	int player = GetClientOfUserId(event.GetInt("player"));
	if (player >= 1 && player <= MaxClients && IsClientInGame(player) && !IsFakeClient(player))
	{
		HookHumanClient(player);
		SyncHeldBeltItem(player);
	}
}

void OnWeaponSwitchPost(int client, int weapon)
{
	UpdateHeldBeltItem(client, weapon);
}

void SyncHeldBeltItem(int client)
{
	if (!IsClientInGame(client) || GetClientTeam(client) != 2 || !IsPlayerAlive(client))
	{
		g_bHoldingBeltItem[client] = false;
		g_iBeltWeaponRef[client] = INVALID_ENT_REFERENCE;
		return;
	}

	UpdateHeldBeltItem(client, GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon"));
}

void UpdateHeldBeltItem(int client, int weapon)
{
	if (weapon > MaxClients && IsValidEntity(weapon) && IsPillsOrAdrenaline(weapon))
	{
		g_bHoldingBeltItem[client] = true;
		g_iBeltWeaponRef[client] = EntIndexToEntRef(weapon);
		return;
	}

	g_bHoldingBeltItem[client] = false;
	g_iBeltWeaponRef[client] = INVALID_ENT_REFERENCE;
}

bool IsPillsOrAdrenaline(int weapon)
{
	char sClassName[32];
	GetEntityClassname(weapon, sClassName, sizeof(sClassName));
	return StrEqual(sClassName, "weapon_pain_pills") || StrEqual(sClassName, "weapon_adrenaline");
}

public Action OnPlayerRunCmd(int client, int &buttons)
{
	if (!g_bReloadPass || !(buttons & IN_RELOAD) || !g_bHoldingBeltItem[client])
		return Plugin_Continue;

	if (IsFakeClient(client) || GetClientTeam(client) != 2 || !IsPlayerAlive(client))
	{
		g_bHoldingBeltItem[client] = false;
		g_iBeltWeaponRef[client] = INVALID_ENT_REFERENCE;
		return Plugin_Continue;
	}

	int iWeapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (iWeapon <= MaxClients || EntIndexToEntRef(iWeapon) != g_iBeltWeaponRef[client])
	{
		UpdateHeldBeltItem(client, iWeapon);
		if (!g_bHoldingBeltItem[client])
			return Plugin_Continue;
	}

	// Shove.
	buttons |= IN_ATTACK2;
	return Plugin_Changed;
}

MRESReturn BaseBeltItem_SecondaryAttack_Post(int pThis)
{
	/*
		The pills only become an ownerless world entity when the game actually throws them
		to a teammate with a free slot; any other outcome keeps them held, nothing to do.
	*/
	if (GetEntPropEnt(pThis, Prop_Send, "m_hOwner") != -1)
		return MRES_Ignored;

	int iTarget  = GetEntDataEnt2(pThis, g_iOffs_m_hDropTarget);
	int iThrower = GetEntDataEnt2(pThis, g_iOffs_m_hDroppingPlayer);

	if (!IsValidSurvivor(iTarget) || !IsValidSurvivor(iThrower))
		return MRES_Ignored;

	float fNow = GetGameTime();
	float fSince = fNow - g_fIncomingPassAt[iTarget];

	/*
		Someone is already passing pills to this target and they haven't landed yet, so the
		target's slot will be taken - this pass can't be delivered and would drop on the
		floor. Hand it straight back to the thrower instead.
	*/
	if (fSince >= 0.0 && fSince < PASS_INFLIGHT_WINDOW)
	{
		EquipPlayerWeapon(iThrower, pThis);
		return MRES_Ignored;
	}

	/*
		First pass to this target: let it through, remember it so a follow-up before it lands
		gets bounced back above, and drop it at the target's feet so GiveThink hands it over.
	*/
	g_fIncomingPassAt[iTarget] = fNow;
	return MRES_Ignored;
}

bool IsValidSurvivor(int client)
{
	return client >= 1 && client <= MaxClients && IsClientInGame(client) && GetClientTeam(client) == 2;
}
