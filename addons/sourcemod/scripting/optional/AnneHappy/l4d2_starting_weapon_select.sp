#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <clientprefs>
#include <colors>
#include <left4dhooks>
#define L4D2UTIL_STOCKS_ONLY 1
#include <l4d2util>

#define PLUGIN_VERSION "1.0.0"
#define TRANSLATION_FILE "l4d2_starting_weapon_select.phrases"
#define SOUND_DENY "player/suit_denydevice.wav"
#define ENTITY_BUDGET_RESERVE 64
#define GIVE_COOLDOWN_SECONDS 1.0

enum StartingWeaponChoice
{
	SW_None = 0,
	SW_SmgSilenced,
	SW_Smg,
	SW_SmgMp5,
	SW_PumpShotgun,
	SW_ShotgunChrome,
	SW_Count
};

enum WeaponGroup
{
	WG_None = 0,
	WG_Smg,
	WG_Shotgun
};

static const char g_sChoiceKey[view_as<int>(SW_Count)][] =
{
	"none",
	"smg_silenced",
	"smg",
	"smg_mp5",
	"pumpshotgun",
	"shotgun_chrome"
};

static const char g_sChoiceEntity[view_as<int>(SW_Count)][] =
{
	"",
	"weapon_smg_silenced",
	"weapon_smg",
	"weapon_smg_mp5",
	"weapon_pumpshotgun",
	"weapon_shotgun_chrome"
};

static const char g_sChoicePhrase[view_as<int>(SW_Count)][] =
{
	"SW_Choice_None",
	"SW_Choice_SmgSilenced",
	"SW_Choice_Smg",
	"SW_Choice_SmgMp5",
	"SW_Choice_PumpShotgun",
	"SW_Choice_ShotgunChrome"
};

static const WeaponGroup g_eChoiceGroup[view_as<int>(SW_Count)] =
{
	WG_None,
	WG_Smg,
	WG_Smg,
	WG_Smg,
	WG_Shotgun,
	WG_Shotgun
};

static const int g_iChoiceWepId[view_as<int>(SW_Count)] =
{
	WEPID_NONE,
	WEPID_SMG_SILENCED,
	WEPID_SMG,
	WEPID_SMG_MP5,
	WEPID_PUMPSHOTGUN,
	WEPID_SHOTGUN_CHROME
};

ConVar g_cvEnable = null;
ConVar g_cvSmgLimit = null;
ConVar g_cvShotgunLimit = null;
ConVar g_cvAutoDelay = null;

Cookie g_hCookiePref = null;

StartingWeaponChoice g_ePref[MAXPLAYERS + 1];
bool g_bCookieLoaded[MAXPLAYERS + 1];
bool g_bManualPrefSet[MAXPLAYERS + 1];
bool g_bAutoGivenThisRound[MAXPLAYERS + 1];
bool g_bHintedThisRound[MAXPLAYERS + 1];
float g_fLastGiveTime[MAXPLAYERS + 1];

bool g_bRoundLocked = false;
bool g_bRoundAutoGiveRan = false;
int g_iRoundGen = 0;

public Plugin myinfo =
{
	name = "[L4D2] AnneHappy Starting Weapon Selector",
	author = "AnneHappy",
	description = "Allows survivors to choose and remember a T1 starting primary weapon before leaving saferoom while respecting team limits.",
	version = PLUGIN_VERSION,
	url = "https://github.com/fantasylidong/CompetitiveWithAnne"
};

public void OnPluginStart()
{
	LoadTranslations(TRANSLATION_FILE);
	L4D2Weapons_Init();

	g_cvEnable = CreateConVar(
		"l4d2_starting_weapon_enable",
		"1",
		"Enable starting T1 primary weapon selection before leaving saferoom (0: off, 1: on).",
		FCVAR_NONE, true, 0.0, true, 1.0
	);
	g_cvSmgLimit = CreateConVar(
		"l4d2_starting_weapon_smg_limit",
		"3",
		"Maximum alive survivors allowed to hold SMG weapons (Silenced/Uzi/MP5) when selecting starting weapons (0: unlimited).",
		FCVAR_NONE, true, 0.0, true, 32.0
	);
	g_cvShotgunLimit = CreateConVar(
		"l4d2_starting_weapon_shotgun_limit",
		"3",
		"Maximum alive survivors allowed to hold T1 shotguns (Pump/Chrome) when selecting starting weapons (0: unlimited).",
		FCVAR_NONE, true, 0.0, true, 32.0
	);
	g_cvAutoDelay = CreateConVar(
		"l4d2_starting_weapon_auto_delay",
		"1.5",
		"Delay in seconds after round_start before automatically giving saved starting weapons.",
		FCVAR_NONE, true, 0.2, true, 10.0
	);

	g_hCookiePref = RegClientCookie(
		"anne_hc_starting_weapon",
		"Preferred starting T1 primary weapon in AnneHappy HardCore",
		CookieAccess_Protected
	);

	RegConsoleCmd("sm_gun", Cmd_WeaponMenu, "Open the starting T1 weapon selection menu.");
	RegConsoleCmd("sm_guns", Cmd_WeaponMenu, "Open the starting T1 weapon selection menu.");
	RegConsoleCmd("sm_xq", Cmd_WeaponMenu, "Open the starting T1 weapon selection menu.");

	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("round_end", Event_RoundEnded, EventHookMode_PostNoCopy);
	HookEvent("mission_lost", Event_RoundEnded, EventHookMode_PostNoCopy);
	HookEvent("map_transition", Event_RoundEnded, EventHookMode_PostNoCopy);
	HookEvent("finale_win", Event_RoundEnded, EventHookMode_PostNoCopy);
	HookEvent("player_left_start_area", Event_PlayerLeftStartArea, EventHookMode_PostNoCopy);
	HookEvent("player_team", Event_PlayerTeam, EventHookMode_Post);
	HookEvent("bot_player_replace", Event_BotPlayerReplace, EventHookMode_Post);

	g_bRoundLocked = L4D_HasAnySurvivorLeftSafeArea();

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetClientState(i);
		if (IsClientInGame(i) && !IsFakeClient(i) && AreClientCookiesCached(i))
		{
			LoadClientCookie(i);
		}
	}
}

public void OnMapStart()
{
	PrecacheSound(SOUND_DENY, true);
	PrecacheStartingWeapons();

	g_bRoundLocked = false;
	g_bRoundAutoGiveRan = false;
	g_iRoundGen++;
}

public void OnClientConnected(int client)
{
	ResetClientState(client);
}

public void OnClientDisconnect(int client)
{
	ResetClientState(client);
}

public void OnClientCookiesCached(int client)
{
	if (client < 1 || client > MaxClients || IsFakeClient(client))
	{
		return;
	}

	if (g_bManualPrefSet[client])
	{
		g_bCookieLoaded[client] = true;
		SaveClientCookie(client, g_ePref[client]);
	}
	else
	{
		LoadClientCookie(client);
	}

	if (g_bRoundAutoGiveRan && IsClientInGame(client) && GetClientTeam(client) == L4D2Team_Survivor && !IsRoundLocked())
	{
		ScheduleSingleAutoGive(client, 0.3);
	}
}

public void L4D_OnFirstSurvivorLeftSafeArea_Post(int client)
{
	g_bRoundLocked = true;
}

void Event_PlayerLeftStartArea(Event event, const char[] name, bool dontBroadcast)
{
	g_bRoundLocked = true;
}

void Event_RoundEnded(Event event, const char[] name, bool dontBroadcast)
{
	g_bRoundLocked = true;
	g_bRoundAutoGiveRan = false;
	g_iRoundGen++;
}

void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_bRoundLocked = false;
	g_bRoundAutoGiveRan = false;
	g_iRoundGen++;

	for (int i = 1; i <= MaxClients; i++)
	{
		g_bAutoGivenThisRound[i] = false;
		g_bHintedThisRound[i] = false;
		g_fLastGiveTime[i] = 0.0;
	}

	if (!g_cvEnable.BoolValue)
	{
		return;
	}

	CreateTimer(g_cvAutoDelay.FloatValue, Timer_RoundStartAutoGive, g_iRoundGen, TIMER_FLAG_NO_MAPCHANGE);
}

void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_cvEnable.BoolValue || !g_bRoundAutoGiveRan || IsRoundLocked())
	{
		return;
	}

	int team = event.GetInt("team");
	if (team != L4D2Team_Survivor)
	{
		return;
	}

	int client = GetClientOfUserId(event.GetInt("userid"));
	if (!IsHumanClient(client))
	{
		return;
	}

	ScheduleSingleAutoGive(client, 0.3);
}

void Event_BotPlayerReplace(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_cvEnable.BoolValue || !g_bRoundAutoGiveRan || IsRoundLocked())
	{
		return;
	}

	int client = GetClientOfUserId(event.GetInt("player"));
	if (!IsHumanClient(client))
	{
		return;
	}

	ScheduleSingleAutoGive(client, 0.3);
}

Action Timer_RoundStartAutoGive(Handle timer, int roundGen)
{
	if (roundGen != g_iRoundGen || !g_cvEnable.BoolValue || IsRoundLocked())
	{
		return Plugin_Stop;
	}

	g_bRoundAutoGiveRan = true;

	int candidates[MAXPLAYERS + 1];
	int candidateCount = 0;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsAliveHumanSurvivor(i) || g_bAutoGivenThisRound[i])
		{
			continue;
		}

		if (g_ePref[i] != SW_None)
		{
			candidates[candidateCount++] = i;
		}
		else if (g_bCookieLoaded[i] && !g_bHintedThisRound[i])
		{
			g_bHintedThisRound[i] = true;
			CPrintToChat(i, "%t", "SW_RoundHint");
		}
	}

	// Shuffle order so no fixed client slot is always denied first when >limit players share a preference.
	for (int i = candidateCount - 1; i > 0; i--)
	{
		int j = GetRandomInt(0, i);
		int tmp = candidates[i];
		candidates[i] = candidates[j];
		candidates[j] = tmp;
	}

	for (int i = 0; i < candidateCount; i++)
	{
		TryAutoGiveToClient(candidates[i]);
	}

	return Plugin_Stop;
}

void ScheduleSingleAutoGive(int client, float delay)
{
	if (!IsHumanClient(client) || g_bAutoGivenThisRound[client] || !g_cvEnable.BoolValue || IsRoundLocked())
	{
		return;
	}

	DataPack pack = new DataPack();
	pack.WriteCell(GetClientUserId(client));
	pack.WriteCell(g_iRoundGen);
	CreateTimer(delay, Timer_SingleAutoGive, pack, TIMER_FLAG_NO_MAPCHANGE | TIMER_DATA_HNDL_CLOSE);
}

Action Timer_SingleAutoGive(Handle timer, DataPack pack)
{
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	int roundGen = pack.ReadCell();

	if (roundGen != g_iRoundGen || !g_cvEnable.BoolValue || IsRoundLocked())
	{
		return Plugin_Stop;
	}

	if (!IsAliveHumanSurvivor(client) || g_bAutoGivenThisRound[client])
	{
		return Plugin_Stop;
	}

	if (g_ePref[client] == SW_None)
	{
		if (g_bCookieLoaded[client] && !g_bHintedThisRound[client])
		{
			g_bHintedThisRound[client] = true;
			CPrintToChat(client, "%t", "SW_RoundHint");
		}
		return Plugin_Stop;
	}

	TryAutoGiveToClient(client);
	return Plugin_Stop;
}

void TryAutoGiveToClient(int client)
{
	if (!IsAliveHumanSurvivor(client) || g_bAutoGivenThisRound[client] || IsRoundLocked())
	{
		return;
	}

	StartingWeaponChoice choice = g_ePref[client];
	if (choice <= SW_None || choice >= SW_Count)
	{
		return;
	}

	g_bAutoGivenThisRound[client] = true;

	// Never overwrite a primary weapon the player has already picked up manually.
	if (GetPlayerWeaponSlot(client, L4D2WeaponSlot_Primary) != -1)
	{
		return;
	}

	WeaponGroup group = g_eChoiceGroup[choice];
	int limit = GetGroupLimit(group);
	if (limit > 0 && CountTeamGroupWeapons(group, client) >= limit)
	{
		char weaponName[64], groupName[64];
		FormatChoiceName(client, choice, weaponName, sizeof(weaponName));
		FormatGroupName(client, group, groupName, sizeof(groupName));
		CPrintToChat(client, "%t", "SW_AutoGiveLimitReached", weaponName, groupName, limit);
		return;
	}

	if (GiveStartingWeapon(client, choice))
	{
		char weaponName[64];
		FormatChoiceName(client, choice, weaponName, sizeof(weaponName));
		CPrintToChat(client, "%t", "SW_AutoGiven", weaponName);
	}
}

Action Cmd_WeaponMenu(int client, int args)
{
	if (!IsHumanClient(client))
	{
		return Plugin_Handled;
	}

	if (!g_cvEnable.BoolValue)
	{
		CPrintToChat(client, "%t", "SW_Disabled");
		return Plugin_Handled;
	}

	ShowWeaponMenu(client);
	return Plugin_Handled;
}

void ShowWeaponMenu(int client)
{
	if (!IsHumanClient(client))
	{
		return;
	}

	bool canGiveNow = CanGiveWeaponNow(client);
	int smgLimit = g_cvSmgLimit.IntValue;
	int sgLimit = g_cvShotgunLimit.IntValue;
	int smgCountAll = CountTeamGroupWeapons(WG_Smg, 0);
	int sgCountAll = CountTeamGroupWeapons(WG_Shotgun, 0);

	char prefName[64], smgLimitText[16], sgLimitText[16];
	FormatChoiceName(client, g_ePref[client], prefName, sizeof(prefName));

	if (smgLimit > 0)
	{
		IntToString(smgLimit, smgLimitText, sizeof(smgLimitText));
	}
	else
	{
		strcopy(smgLimitText, sizeof(smgLimitText), "∞");
	}

	if (sgLimit > 0)
	{
		IntToString(sgLimit, sgLimitText, sizeof(sgLimitText));
	}
	else
	{
		strcopy(sgLimitText, sizeof(sgLimitText), "∞");
	}

	char title[256];
	if (canGiveNow)
	{
		FormatEx(
			title, sizeof(title),
			"%T", "SW_MenuTitleActive", client,
			prefName, smgCountAll, smgLimitText, sgCountAll, sgLimitText
		);
	}
	else
	{
		FormatEx(
			title, sizeof(title),
			"%T", "SW_MenuTitlePrefOnly", client,
			prefName
		);
	}

	Menu menu = new Menu(MenuHandler_WeaponSelect);
	menu.SetTitle("%s", title);

	char itemText[128], choiceLabel[64], tagText[32];

	for (int i = 0; i < view_as<int>(SW_Count); i++)
	{
		StartingWeaponChoice choice = view_as<StartingWeaponChoice>(i);
		FormatChoiceName(client, choice, choiceLabel, sizeof(choiceLabel));

		bool isCurrentPref = (g_ePref[client] == choice);
		bool isFullForClient = false;

		if (canGiveNow && choice != SW_None)
		{
			WeaponGroup group = g_eChoiceGroup[choice];
			int limit = GetGroupLimit(group);
			if (limit > 0 && CountTeamGroupWeapons(group, client) >= limit)
			{
				isFullForClient = true;
			}
		}

		if (isFullForClient)
		{
			FormatEx(tagText, sizeof(tagText), "%T", "SW_Tag_Full", client);
			FormatEx(itemText, sizeof(itemText), "%s %s", choiceLabel, tagText);
		}
		else if (isCurrentPref)
		{
			FormatEx(tagText, sizeof(tagText), "%T", "SW_Tag_Selected", client);
			FormatEx(itemText, sizeof(itemText), "%s %s", choiceLabel, tagText);
		}
		else
		{
			strcopy(itemText, sizeof(itemText), choiceLabel);
		}

		menu.AddItem(g_sChoiceKey[i], itemText, isFullForClient ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
	}

	menu.ExitButton = true;
	menu.Display(client, 30);
}

int MenuHandler_WeaponSelect(Menu menu, MenuAction action, int param1, int param2)
{
	switch (action)
	{
		case MenuAction_End:
		{
			delete menu;
		}
		case MenuAction_Select:
		{
			int client = param1;
			if (!IsHumanClient(client) || !g_cvEnable.BoolValue)
			{
				return 0;
			}

			char info[32];
			if (!menu.GetItem(param2, info, sizeof(info)))
			{
				return 0;
			}

			StartingWeaponChoice choice = ParseChoiceKey(info);
			HandleClientSelection(client, choice);
		}
	}

	return 0;
}

void HandleClientSelection(int client, StartingWeaponChoice choice)
{
	if (choice == SW_None)
	{
		SetClientPreference(client, SW_None);
		CPrintToChat(client, "%t", "SW_PrefCleared");
		return;
	}

	char weaponName[64];
	FormatChoiceName(client, choice, weaponName, sizeof(weaponName));

	if (!CanGiveWeaponNow(client))
	{
		SetClientPreference(client, choice);
		if (IsRoundLocked())
		{
			CPrintToChat(client, "%t", "SW_SavedNextRoundLocked", weaponName);
		}
		else
		{
			CPrintToChat(client, "%t", "SW_SavedNextRoundState", weaponName);
		}
		return;
	}

	// If already holding the exact chosen weapon, only save preference without respawning the entity.
	int curPrimary = GetPlayerWeaponSlot(client, L4D2WeaponSlot_Primary);
	if (curPrimary != -1 && IdentifyWeapon(curPrimary) == g_iChoiceWepId[choice])
	{
		SetClientPreference(client, choice);
		g_bAutoGivenThisRound[client] = true;
		CPrintToChat(client, "%t", "SW_AlreadyHolding", weaponName);
		return;
	}

	WeaponGroup group = g_eChoiceGroup[choice];
	int limit = GetGroupLimit(group);
	if (limit > 0 && CountTeamGroupWeapons(group, client) >= limit)
	{
		char groupName[64];
		FormatGroupName(client, group, groupName, sizeof(groupName));
		CPrintToChat(client, "%t", "SW_LimitReached", groupName, limit);
		EmitSoundToClient(client, SOUND_DENY);
		ShowWeaponMenu(client);
		return;
	}

	float now = GetEngineTime();
	if (now - g_fLastGiveTime[client] < GIVE_COOLDOWN_SECONDS)
	{
		CPrintToChat(client, "%t", "SW_Cooldown");
		return;
	}

	if (!GiveStartingWeapon(client, choice))
	{
		CPrintToChat(client, "%t", "SW_GiveFailed");
		return;
	}

	g_fLastGiveTime[client] = now;
	g_bAutoGivenThisRound[client] = true;
	SetClientPreference(client, choice);
	CPrintToChat(client, "%t", "SW_SelectedAndGiven", weaponName);
}

bool GiveStartingWeapon(int client, StartingWeaponChoice choice)
{
	if (!CanGiveWeaponNow(client) || choice <= SW_None || choice >= SW_Count)
	{
		return false;
	}

	if (!HasEntityBudget())
	{
		LogError("[StartingWeapon] Skipped giving %s to %N: entity count too high (%d/%d).",
			g_sChoiceKey[choice], client, GetEntityCount(), GetMaxEntities());
		return false;
	}

	int curPrimary = GetPlayerWeaponSlot(client, L4D2WeaponSlot_Primary);
	if (curPrimary > MaxClients && IsValidEntity(curPrimary))
	{
		if (RemovePlayerItem(client, curPrimary) && IsValidEntity(curPrimary))
		{
			RemoveEntity(curPrimary);
		}
	}

	BypassAndExecuteCommand(client, "give", g_sChoiceKey[choice]);

	int newPrimary = GetPlayerWeaponSlot(client, L4D2WeaponSlot_Primary);
	return (newPrimary > MaxClients && IsValidEntity(newPrimary));
}

void PrecacheStartingWeapons()
{
	if (!HasEntityBudget())
	{
		return;
	}

	for (int i = 1; i < view_as<int>(SW_Count); i++)
	{
		int wepid = g_iChoiceWepId[i];
		if (wepid > WEPID_NONE && wepid < WEPID_SIZE && WeaponModels[wepid][0] != '\0')
		{
			PrecacheModel(WeaponModels[wepid], true);
		}
	}

	// Ensure CS weapon_smg_mp5 is precached even on custom maps that never spawn it natively.
	int mp5 = CreateEntityByName(g_sChoiceEntity[SW_SmgMp5]);
	if (mp5 != -1)
	{
		DispatchSpawn(mp5);
		RemoveEntity(mp5);
	}
}

int CountTeamGroupWeapons(WeaponGroup group, int excludeClient)
{
	if (group == WG_None)
	{
		return 0;
	}

	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == excludeClient)
		{
			continue;
		}
		if (!IsClientInGame(i) || GetClientTeam(i) != L4D2Team_Survivor || !IsPlayerAlive(i))
		{
			continue;
		}

		int primary = GetPlayerWeaponSlot(i, L4D2WeaponSlot_Primary);
		if (primary == -1)
		{
			continue;
		}

		if (GetWeaponIdGroup(IdentifyWeapon(primary)) == group)
		{
			count++;
		}
	}

	return count;
}

WeaponGroup GetWeaponIdGroup(int wepid)
{
	switch (wepid)
	{
		case WEPID_SMG, WEPID_SMG_SILENCED, WEPID_SMG_MP5:
		{
			return WG_Smg;
		}
		case WEPID_PUMPSHOTGUN, WEPID_SHOTGUN_CHROME:
		{
			return WG_Shotgun;
		}
	}
	return WG_None;
}

int GetGroupLimit(WeaponGroup group)
{
	switch (group)
	{
		case WG_Smg:
		{
			return g_cvSmgLimit.IntValue;
		}
		case WG_Shotgun:
		{
			return g_cvShotgunLimit.IntValue;
		}
	}
	return 0;
}

void FormatChoiceName(int client, StartingWeaponChoice choice, char[] buffer, int maxlen)
{
	if (choice < SW_None || choice >= SW_Count)
	{
		choice = SW_None;
	}
	FormatEx(buffer, maxlen, "%T", g_sChoicePhrase[choice], client);
}

void FormatGroupName(int client, WeaponGroup group, char[] buffer, int maxlen)
{
	switch (group)
	{
		case WG_Smg:
		{
			FormatEx(buffer, maxlen, "%T", "SW_Group_Smg", client);
		}
		case WG_Shotgun:
		{
			FormatEx(buffer, maxlen, "%T", "SW_Group_Shotgun", client);
		}
		default:
		{
			buffer[0] = '\0';
		}
	}
}

void SetClientPreference(int client, StartingWeaponChoice choice)
{
	g_ePref[client] = choice;
	g_bManualPrefSet[client] = true;
	SaveClientCookie(client, choice);
}

void LoadClientCookie(int client)
{
	g_bCookieLoaded[client] = true;
	g_ePref[client] = SW_None;

	if (g_hCookiePref == null || !AreClientCookiesCached(client))
	{
		return;
	}

	char raw[32];
	GetClientCookie(client, g_hCookiePref, raw, sizeof(raw));
	g_ePref[client] = ParseChoiceKey(raw);
}

void SaveClientCookie(int client, StartingWeaponChoice choice)
{
	if (g_hCookiePref == null || !IsClientConnected(client) || IsFakeClient(client) || !AreClientCookiesCached(client))
	{
		return;
	}

	if (choice < SW_None || choice >= SW_Count)
	{
		choice = SW_None;
	}
	SetClientCookie(client, g_hCookiePref, g_sChoiceKey[choice]);
}

StartingWeaponChoice ParseChoiceKey(const char[] key)
{
	if (key[0] == '\0')
	{
		return SW_None;
	}

	for (int i = 0; i < view_as<int>(SW_Count); i++)
	{
		if (StrEqual(key, g_sChoiceKey[i], false))
		{
			return view_as<StartingWeaponChoice>(i);
		}
	}

	return SW_None;
}

void ResetClientState(int client)
{
	g_ePref[client] = SW_None;
	g_bCookieLoaded[client] = false;
	g_bManualPrefSet[client] = false;
	g_bAutoGivenThisRound[client] = false;
	g_bHintedThisRound[client] = false;
	g_fLastGiveTime[client] = 0.0;
}

bool IsRoundLocked()
{
	return g_bRoundLocked || L4D_HasAnySurvivorLeftSafeArea();
}

bool IsHumanClient(int client)
{
	return (client >= 1 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client));
}

bool IsAliveHumanSurvivor(int client)
{
	return (IsHumanClient(client)
		&& GetClientTeam(client) == L4D2Team_Survivor
		&& IsPlayerAlive(client)
		&& !L4D_IsPlayerIncapacitated(client));
}

bool CanGiveWeaponNow(int client)
{
	return (g_cvEnable.BoolValue && !IsRoundLocked() && IsAliveHumanSurvivor(client));
}

bool HasEntityBudget()
{
	return (GetEntityCount() + ENTITY_BUDGET_RESERVE < GetMaxEntities());
}

void BypassAndExecuteCommand(int client, const char[] cmd, const char[] arg1)
{
	int flags = GetCommandFlags(cmd);
	SetCommandFlags(cmd, flags & ~FCVAR_CHEAT);
	FakeClientCommand(client, "%s %s", cmd, arg1);
	SetCommandFlags(cmd, flags);
}
