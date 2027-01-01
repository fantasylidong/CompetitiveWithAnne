// Model selection adapted from Survivor Chat Select by Mi123645, DeathChaos25 and Merudo.
static const char g_ModelNames[][] = { "Nick", "Rochelle", "Coach", "Ellis", "Bill", "Zoey", "Francis", "Louis" };
static const char g_SurvivorModels[][] =
{
	"models/survivors/survivor_gambler.mdl",
	"models/survivors/survivor_producer.mdl",
	"models/survivors/survivor_coach.mdl",
	"models/survivors/survivor_mechanic.mdl",
	"models/survivors/survivor_namvet.mdl",
	"models/survivors/survivor_teenangst.mdl",
	"models/survivors/survivor_biker.mdl",
	"models/survivors/survivor_manager.mdl"
};

ConVar g_ModelSelection, g_ModelBotsChange, g_JoinPrefEnable;
TopMenu g_ModelAdminMenu;
TopMenuObject g_ModelAdminItem = INVALID_TOPMENUOBJECT;
bool g_bMapStarted;
bool g_bJoinPrefApplied[MAXPLAYERS + 1];
bool g_bJoinManualChar[MAXPLAYERS + 1];
bool g_bJoinPrefMenuDirty[MAXPLAYERS + 1];
bool g_bJoinPrefOpenedFromMenu[MAXPLAYERS + 1];
bool g_bJoinPendingActiveReEquip[MAXPLAYERS + 1];
int g_iJoinPrefEditChar[MAXPLAYERS + 1];
int g_iJoinPrefRetryCount[MAXPLAYERS + 1];
Handle g_hJoinPrefBatch;

void InitSurvivorModelSelection()
{
	if(GetEngineVersion() != Engine_Left4Dead2)
		return;

	LoadTranslations("common.phrases");
	g_ModelSelection = CreateConVar("join_survivor_models", "-1", "Admin models and optional bot models (-1 auto bot models outside matches, 0 disabled, 1 also allow auto bot models in matches)", _, true, -1.0, true, 1.0);
	g_ModelBotsChange = CreateConVar("l4d_scs_botschange", "0", "Use the least represented model when a bot replaces another bot", _, true, 0.0, true, 1.0);
	g_JoinPrefEnable = CreateConVar("join_survivor_pref", "1", "Enable admin multi-priority survivor character preferences before leaving the safe area when PVE character selection is not active", _, true, 0.0, true, 1.0);
	CreateConVar("l4d_csm_admins_only", "1", "Legacy l4dscs.cfg option. Model menus always require admin access.");
	CreateConVar("l4d_scs_zoey", "1", "Legacy l4dscs.cfg option. Model changes preserve the survivor identity.");
	CreateConVar("l4d_scs_cookies", "0", "Legacy l4dscs.cfg option. Personal model selection is disabled.");
	// Read the old settings without generating a config containing the rest of join's ConVars.
	AutoExecConfig(false, "l4dscs");
	g_ModelSelection.AddChangeHook(SurvivorModelSelectionChanged);

	RegAdminCmd("sm_csc", Command_AdminSurvivorModelMenu, ADMFLAG_GENERIC, "Select a survivor's model");
	RegAdminCmd("sm_cpref", Command_JoinSurvivorPref, ADMFLAG_GENERIC, "Configure admin survivor character preferences");
	HookEvent("player_bot_replace", Event_SurvivorModelBotReplacement);
	HookEvent("bot_player_replace", Event_JoinPrefBotPlayerReplace);
	HookEvent("round_start", Event_JoinPrefRoundStart, EventHookMode_PostNoCopy);
	ResetAllJoinPrefState();
	g_hJoinPrefBatch = CreateTimer(0.8, Timer_JoinApplyAllPrefs, _, TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapStart()
{
	g_bMapStarted = true;
	PrecacheSurvivorSelectionModels();
	ResetAllJoinPrefState();
}

public void OnConfigsExecuted()
{
	PrecacheSurvivorSelectionModels();
	if(!LibraryExists("adminmenu"))
		return;

	TopMenu menu = GetAdminTopMenu();
	if(menu != null)
		OnAdminMenuReady(menu);
}

public void LGO_OnMatchModeUnloaded()
{
	if(g_ModelSelection != null)
	{
		g_ModelSelection.RestoreDefault();
		UpdateSurvivorModelAdminMenu();
	}
}

bool IsCharacterPluginRunning(const char[] filename)
{
	Handle plugin = FindPluginByFile(filename);
	return plugin != null && GetPluginStatus(plugin) == Plugin_Running;
}

bool IsExternalSurvivorIdentitySelectActive()
{
	return LibraryExists("All_round_survivor_identity_select")
		|| IsCharacterPluginRunning("duoren/All_round_survivor_identity_select.smx");
}

bool IsExternalSurvivorIdentityManagerActive()
{
	return LibraryExists("l4d2_survivor_identity_manager")
		|| IsCharacterPluginRunning("duoren/l4d2_survivor_identity_manager.smx");
}

bool IsJoinSurvivorPrefEnabled()
{
	return g_JoinPrefEnable != null && g_JoinPrefEnable.BoolValue && !IsExternalSurvivorIdentitySelectActive();
}

bool IsSurvivorModelSelectionEnabled()
{
	if(g_ModelSelection == null || g_ModelSelection.IntValue == 0)
		return false;
	if(IsExternalSurvivorIdentitySelectActive())
		return false;
	// A join-only hot update can leave the original plugin running until configs are updated.
	return !IsCharacterPluginRunning("duoren/survivor_chat_select.smx");
}

void PrecacheSurvivorSelectionModels()
{
	if(!g_bMapStarted || !IsSurvivorModelSelectionEnabled())
		return;

	for(int i = 0; i < sizeof(g_SurvivorModels); i++)
	{
		if(!IsModelPrecached(g_SurvivorModels[i]))
			PrecacheModel(g_SurvivorModels[i], false);
	}
}

void SurvivorModelSelectionChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	PrecacheSurvivorSelectionModels();
	UpdateSurvivorModelAdminMenu();
}

bool CanChangeSurvivorModel(int client)
{
	if(!CanChangeSurvivorState(client) || L4D2_GetPlayerUseAction(client) != L4D2UseAction_None
		|| L4D2_GetPlayerUseActionOwner(client) > 0 || L4D_GetPlayerReviveTarget(client) > 0)
		return false;

	int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	return active <= MaxClients || (active != GetPlayerWeaponSlot(client, L4D_WEAPON_SLOT_GRENADE)
		&& active != GetPlayerWeaponSlot(client, L4D_WEAPON_SLOT_CARRIED)
		&& (!HasEntProp(active, Prop_Data, "m_bInReload") || !GetEntProp(active, Prop_Data, "m_bInReload")));
}

void ResetJoinSurvivorAnimState(int client)
{
	if(!IsValidAliveClient(client) || GetClientTeam(client) != TEAM_SURVIVOR_ID)
		return;
	if(GetFeatureStatus(FeatureType_Native, "PlayerAnimState.FromPlayer") != FeatureStatus_Available
		|| GetFeatureStatus(FeatureType_Native, "PlayerAnimState.ResetMainActivity") != FeatureStatus_Available)
		return;

	PlayerAnimState anim = PlayerAnimState.FromPlayer(client);
	if(anim != view_as<PlayerAnimState>(Address_Null))
		anim.ResetMainActivity();
}

bool IsValidJoinSurvivorModelPath(const char[] model)
{
	return model[0] != '\0' && StrContains(model, "models/infected/", false) == -1;
}

void RestoreSurvivorSwapIdentity(int client, int character, const char[] model)
{
	// Yield post-spawn model rewrites to l4d2_survivor_identity_manager when active;
	// calling SetEntityModel after TakeOverBot/GoAwayFromKeyboard decouples anim state.
	if(IsExternalSurvivorIdentityManagerActive())
		return;

	if(client < 1 || client > MaxClients || !IsClientInGame(client) || GetClientTeam(client) != TEAM_SURVIVOR_ID)
		return;

	// The character manager can select a different model inside either takeover event.
	char current[PLATFORM_MAX_PATH];
	GetClientModel(client, current, sizeof(current));

	char targetModel[PLATFORM_MAX_PATH];
	if(IsValidJoinSurvivorModelPath(model))
	{
		strcopy(targetModel, sizeof(targetModel), model);
	}
	else if(!IsValidJoinSurvivorModelPath(current))
	{
		int fallback = (character >= 0 && character < sizeof(g_SurvivorModels)) ? character : 0;
		if(fallback <= 3
			&& GetFeatureStatus(FeatureType_Native, "L4D2_GetSurvivorSetMod") == FeatureStatus_Available
			&& L4D2_GetSurvivorSetMod() == 1)
		{
			switch(fallback)
			{
				case 0: fallback = 4; // Bill
				case 1: fallback = 5; // Zoey
				case 2: fallback = 7; // Louis
				case 3: fallback = 6; // Francis
			}
		}
		strcopy(targetModel, sizeof(targetModel), g_SurvivorModels[fallback]);
	}

	bool restoreModel = targetModel[0] != '\0' && !StrEqual(current, targetModel, false);
	if(restoreModel)
	{
		if(!IsModelPrecached(targetModel))
			PrecacheModel(targetModel, true);
		SetEntityModel(client, targetModel);
		ResetJoinSurvivorAnimState(client);
	}

	if(character >= 0 && character < sizeof(g_SurvivorModels)
		&& GetEntProp(client, Prop_Send, "m_survivorCharacter") != character)
		SetEntProp(client, Prop_Send, "m_survivorCharacter", character);

	if(!restoreModel || !IsFakeClient(client))
		return;
	for(int i = 0; i < sizeof(g_SurvivorModels); i++)
	{
		if(StrEqual(targetModel, g_SurvivorModels[i], false))
		{
			SetClientInfo(client, "name", g_ModelNames[i]);
			break;
		}
	}
}

int GetJoinNativeCharForModel(int model, int survivorSet)
{
	if(survivorSet == 1)
	{
		switch(model)
		{
			case 4: return 0; // Bill
			case 5: return 1; // Zoey
			case 6: return 3; // Francis
			case 7: return 2; // Louis
		}
		return -1;
	}
	return (0 <= model <= 3) ? model : -1;
}

int FindJoinCharacterOccupant(int character, int excludeClient)
{
	for(int i = 1; i <= MaxClients; i++)
	{
		if(i == excludeClient || !IsSurvivor(i))
			continue;
		if(GetEntProp(i, Prop_Send, "m_survivorCharacter") == character)
			return i;
	}
	return 0;
}

void ApplySurvivorModel(int client, int model, bool refreshEquipment = true)
{
	if(!IsModelPrecached(g_SurvivorModels[model]) && PrecacheModel(g_SurvivorModels[model], false) == 0)
	{
		LogError("Unable to precache survivor model %s", g_SurvivorModels[model]);
		return;
	}

	int survivorSet = (GetFeatureStatus(FeatureType_Native, "L4D2_GetSurvivorSetMod") == FeatureStatus_Available)
		? L4D2_GetSurvivorSetMod()
		: 2;
	int character = GetEntProp(client, Prop_Send, "m_survivorCharacter");
	int targetChar = character;
	int nativeChar = GetJoinNativeCharForModel(model, survivorSet);
	if(nativeChar >= 0 && nativeChar != character)
	{
		int charOccupant = FindJoinCharacterOccupant(nativeChar, client);
		if(charOccupant == 0)
		{
			targetChar = nativeChar;
		}
		else if(0 <= character <= 3 && !L4D_HasAnySurvivorLeftSafeArea()
			&& GetJoinNativeCharForModel(GetJoinSurvivorModelIndex(charOccupant), survivorSet) != nativeChar)
		{
			SetEntProp(charOccupant, Prop_Send, "m_survivorCharacter", character);
			targetChar = nativeChar;
		}
	}

	char previous[PLATFORM_MAX_PATH];
	GetClientModel(client, previous, sizeof(previous));
	bool modelChanged = !StrEqual(previous, g_SurvivorModels[model], false);
	if(!modelChanged && GetEntProp(client, Prop_Send, "m_survivorCharacter") == targetChar)
		return;

	if(modelChanged)
		SetEntityModel(client, g_SurvivorModels[model]);
	if(GetEntProp(client, Prop_Send, "m_survivorCharacter") != targetChar)
		SetEntProp(client, Prop_Send, "m_survivorCharacter", targetChar);
	if(modelChanged)
	{
		ResetJoinSurvivorAnimState(client);
		RefreshJoinClientHat(client);
		if(IsFakeClient(client))
			SetClientInfo(client, "name", g_ModelNames[model]);
		if(refreshEquipment)
			RefreshSurvivorModelEquipment(client);
	}
}

void RefreshJoinClientHat(int client)
{
	if(!IsValidAliveClient(client))
		return;
	if(!LibraryExists("l4d_hats")
		|| GetFeatureStatus(FeatureType_Native, "Hats_GetClientHat") != FeatureStatus_Available
		|| GetFeatureStatus(FeatureType_Native, "Hats_SetClientHat") != FeatureStatus_Available)
		return;

	int hat = Hats_GetClientHat(client);
	if(hat >= 0)
		Hats_SetClientHat(client, hat);
}

void RefreshSurvivorModelEquipment(int client)
{
	int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if(active <= MaxClients)
		return;
	int primary = GetPlayerWeaponSlot(client, L4D_WEAPON_SLOT_PRIMARY);
	int primaryRef = primary > MaxClients ? EntIndexToEntRef(primary) : INVALID_ENT_REFERENCE;
	int primaryAmmoType = primary > MaxClients ? GetEntProp(primary, Prop_Send, "m_iPrimaryAmmoType") : -1;
	bool hasPrimaryReserve = 0 < primaryAmmoType < GetEntPropArraySize(client, Prop_Send, "m_iAmmo");
	int primaryReserve = hasPrimaryReserve ? GetEntProp(client, Prop_Send, "m_iAmmo", _, primaryAmmoType) : 0;
	float nextAttack = GetEntPropFloat(client, Prop_Send, "m_flNextAttack");

	// Equip the original non-active entities again so model attachments refresh without replacing the items.
	for(int slot = L4D_WEAPON_SLOT_PILLS; slot >= L4D_WEAPON_SLOT_PRIMARY; slot--)
	{
		if(!IsSurvivor(client))
			return;

		int weapon = GetPlayerWeaponSlot(client, slot);
		if(weapon > MaxClients && weapon != active)
			ReequipSurvivorModelItem(client, weapon, false);
	}
	if(!IsSurvivor(client))
		return;

	// Some ammo plugins adjust the primary reserve even when a different slot is equipped.
	if(hasPrimaryReserve && EntRefToEntIndex(primaryRef) == primary
		&& GetPlayerWeaponSlot(client, L4D_WEAPON_SLOT_PRIMARY) == primary)
		SetEntProp(client, Prop_Send, "m_iAmmo", primaryReserve, _, primaryAmmoType);
	if(GetEntPropFloat(client, Prop_Send, "m_flNextAttack") < nextAttack)
		SetEntPropFloat(client, Prop_Send, "m_flNextAttack", nextAttack);

	// Defer active weapon re-deploy to next frame so l4d2_pickup's same-frame switch lock
	// does not suppress SetViewModel() and leave first-person hands unrefreshed.
	int userid = GetClientUserId(client);
	if(userid > 0 && !g_bJoinPendingActiveReEquip[client])
	{
		g_bJoinPendingActiveReEquip[client] = true;
		RequestFrame(Frame_JoinReequipActiveWeapon, userid);
	}
}

void Frame_JoinReequipActiveWeapon(int userid)
{
	int client = GetClientOfUserId(userid);
	if(client < 1 || client > MaxClients)
		return;

	g_bJoinPendingActiveReEquip[client] = false;
	if(!CanChangeSurvivorModel(client))
		return;

	int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if(active <= MaxClients || GetEntPropEnt(active, Prop_Send, "m_hOwnerEntity") != client)
		return;

	float nextAttack = GetEntPropFloat(client, Prop_Send, "m_flNextAttack");
	ReequipSurvivorModelItem(client, active, true);
	if(!IsSurvivor(client))
		return;
	if(GetEntPropFloat(client, Prop_Send, "m_flNextAttack") < nextAttack)
		SetEntPropFloat(client, Prop_Send, "m_flNextAttack", nextAttack);
	ResetJoinSurvivorAnimState(client);
}

void ReequipSurvivorModelItem(int client, int weapon, bool isActive = false)
{
	int ammoType = GetEntProp(weapon, Prop_Send, "m_iPrimaryAmmoType");
	bool hasReserve = 0 < ammoType < GetEntPropArraySize(client, Prop_Send, "m_iAmmo");
	int reserve = hasReserve ? GetEntProp(client, Prop_Send, "m_iAmmo", _, ammoType) : 0;
	int clip = GetEntProp(weapon, Prop_Send, "m_iClip1");
	float nextPrimary = GetEntPropFloat(weapon, Prop_Send, "m_flNextPrimaryAttack");
	float nextSecondary = GetEntPropFloat(weapon, Prop_Send, "m_flNextSecondaryAttack");
	int weaponRef = EntIndexToEntRef(weapon);
	if(!RemovePlayerItem(client, weapon) || EntRefToEntIndex(weaponRef) != weapon || !IsSurvivor(client))
		return;

	if(isActive)
		SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", -1);

	EquipPlayerWeapon(client, weapon);
	if(EntRefToEntIndex(weaponRef) != weapon || !IsSurvivor(client))
		return;

	if(isActive && GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon") == -1)
		SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", weapon);

	SetEntProp(weapon, Prop_Send, "m_iClip1", clip);
	if(hasReserve)
		SetEntProp(client, Prop_Send, "m_iAmmo", reserve, _, ammoType);
	if(GetEntPropFloat(weapon, Prop_Send, "m_flNextPrimaryAttack") < nextPrimary)
		SetEntPropFloat(weapon, Prop_Send, "m_flNextPrimaryAttack", nextPrimary);
	if(GetEntPropFloat(weapon, Prop_Send, "m_flNextSecondaryAttack") < nextSecondary)
		SetEntPropFloat(weapon, Prop_Send, "m_flNextSecondaryAttack", nextSecondary);
}

bool CanUseAdminSurvivorModelMenu(int client)
{
	return IsValidClient(client) && !IsFakeClient(client) && GetUserAdmin(client) != INVALID_ADMIN_ID
		&& CheckCommandAccess(client, "sm_csc", ADMFLAG_GENERIC);
}

bool CheckAdminSurvivorModelAccess(int client)
{
	if(!IsSurvivorModelSelectionEnabled() || !CanUseAdminSurvivorModelMenu(client))
		return false;
	if(L4D_HasAnySurvivorLeftSafeArea())
	{
		CPrintToChat(client, "%t", "Join_ModelTooLate");
		return false;
	}
	if(!CheckCommandAccess(client, "sm_csc_spectator", ADMFLAG_ROOT)
		&& GetClientTeam(client) != TEAM_SURVIVOR_ID
		&& L4D_GetBotOfIdlePlayer(client) <= 0)
	{
		CPrintToChat(client, "%t", "Join_ModelNeedSurvivor");
		return false;
	}
	return true;
}

bool CanTargetSurvivorModel(int client, int target)
{
	return CanChangeSurvivorModel(target) && (client == target || CanTargetSurvivorCharacter(client, target));
}

public Action Command_AdminSurvivorModelMenu(int client, int args)
{
	if(!IsSurvivorModelSelectionEnabled())
		return Plugin_Continue;
	if(!CheckAdminSurvivorModelAccess(client))
		return Plugin_Handled;

	Menu menu = new Menu(SurvivorModelTargetHandler);
	menu.SetTitle("%T", "Join_ModelTargetTitle", client);
	char userid[12], name[MAX_NAME_LENGTH];
	for(int target = 1; target <= MaxClients; target++)
	{
		if(!CanTargetSurvivorModel(client, target))
			continue;
		IntToString(GetClientUserId(target), userid, sizeof(userid));
		GetClientName(target, name, sizeof(name));
		menu.AddItem(userid, name);
	}
	if(menu.ItemCount == 0)
	{
		delete menu;
		CPrintToChat(client, "%t", "No matching client");
	}
	else
		menu.Display(client, MENU_TIME_FOREVER);
	return Plugin_Handled;
}

int SurvivorModelTargetHandler(Menu menu, MenuAction action, int client, int item)
{
	if(action == MenuAction_End)
		delete menu;
	else if(action == MenuAction_Select && CheckAdminSurvivorModelAccess(client))
	{
		char userid[12];
		if(!menu.GetItem(item, userid, sizeof(userid)))
			return 0;
		int targetUserId = StringToInt(userid);
		if(CanTargetSurvivorModel(client, GetClientOfUserId(targetUserId)))
			ShowSurvivorModelMenu(client, targetUserId);
		else
			CPrintToChat(client, "%t", "No matching client");
	}
	return 0;
}

void ShowSurvivorModelMenu(int client, int targetUserId)
{
	int target = GetClientOfUserId(targetUserId);
	Menu menu = new Menu(SurvivorModelChoiceHandler);
	menu.SetTitle("%T", "Join_ModelChoiceTitle", client);
	char item[16];
	for(int i = 0; i < sizeof(g_SurvivorModels); i++)
	{
		FormatEx(item, sizeof(item), "%d %d", targetUserId, i);
		bool occupied = (target > 0 && FindJoinModelOccupant(i, target) != 0);
		menu.AddItem(item, g_ModelNames[i], occupied ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
	}
	menu.Display(client, MENU_TIME_FOREVER);
}

int SurvivorModelChoiceHandler(Menu menu, MenuAction action, int client, int item)
{
	if(action == MenuAction_End)
		delete menu;
	else if(action == MenuAction_Select && CheckAdminSurvivorModelAccess(client))
	{
		char choice[16];
		if(!menu.GetItem(item, choice, sizeof(choice)))
			return 0;
		int targetUserId;
		int length = StringToIntEx(choice, targetUserId);
		if(length < 1 || targetUserId <= 0)
			return 0;

		int model = StringToInt(choice[length]);
		if(model < 0 || model >= sizeof(g_SurvivorModels))
			return 0;

		int target = GetClientOfUserId(targetUserId);
		if(CanTargetSurvivorModel(client, target))
		{
			if(GetJoinSurvivorModelIndex(target) == model)
				return 0;
			if(FindJoinModelOccupant(model, target) != 0)
			{
				CPrintToChat(client, "%t", "Join_ModelAlreadyUsed");
				return 0;
			}
			ApplySurvivorModel(target, model);
			MarkJoinManualCharacter(target);
			LogAction(client, target, "\"%L\" changed survivor model of \"%L\" to %s", client, target, g_ModelNames[model]);
		}
		else
			CPrintToChat(client, "%t", "No matching client");
	}
	return 0;
}

public void OnAdminMenuReady(Handle menu)
{
	if(g_ModelAdminMenu != TopMenu.FromHandle(menu))
	{
		g_ModelAdminMenu = TopMenu.FromHandle(menu);
		g_ModelAdminItem = INVALID_TOPMENUOBJECT;
	}
	UpdateSurvivorModelAdminMenu();
}

void UpdateSurvivorModelAdminMenu()
{
	if(g_ModelAdminMenu == null)
		return;

	if(!IsSurvivorModelSelectionEnabled())
	{
		if(g_ModelAdminItem != INVALID_TOPMENUOBJECT)
		{
			g_ModelAdminMenu.Remove(g_ModelAdminItem);
			g_ModelAdminItem = INVALID_TOPMENUOBJECT;
		}
	}
	else if(g_ModelAdminItem == INVALID_TOPMENUOBJECT)
	{
		TopMenuObject category = g_ModelAdminMenu.FindCategory(ADMINMENU_PLAYERCOMMANDS);
		if(category != INVALID_TOPMENUOBJECT)
			g_ModelAdminItem = g_ModelAdminMenu.AddItem("Select player's survivor", SelectSurvivorModelAdminItem, category, "sm_csc", ADMFLAG_GENERIC);
	}
}

void SelectSurvivorModelAdminItem(TopMenu menu, TopMenuAction action, TopMenuObject item, int client, char[] buffer, int maxlength)
{
	if(action == TopMenuAction_DisplayOption)
		Format(buffer, maxlength, "%T", "Join_ModelAdminItem", client);
	else if(action == TopMenuAction_SelectOption)
		Command_AdminSurvivorModelMenu(client, 0);
}

void Event_SurvivorModelBotReplacement(Event event, const char[] name, bool dontBroadcast)
{
	if(!IsSurvivorModelSelectionEnabled() || !g_ModelBotsChange.BoolValue
		|| IsCharacterPluginRunning("duoren/l4d2_survivor_identity_manager.smx")
		|| IsCharacterPluginRunning("duoren/l4d2_character_manager.smx"))
		return;
	if(g_ModelSelection.IntValue == -1
		&& GetFeatureStatus(FeatureType_Native, "LGO_IsMatchModeLoaded") == FeatureStatus_Available
		&& LGO_IsMatchModeLoaded())
		return;

	int player = GetClientOfUserId(event.GetInt("player"));
	int bot = GetClientOfUserId(event.GetInt("bot"));
	if(!IsSurvivor(player) || !IsFakeClient(player) || !IsSurvivor(bot) || !IsFakeClient(bot))
		return;

	char model[PLATFORM_MAX_PATH];
	int counts[sizeof(g_SurvivorModels)];
	for(int client = 1; client <= MaxClients; client++)
	{
		if(client == bot || !IsSurvivor(client))
			continue;
		GetClientModel(client, model, sizeof(model));
		for(int i = 0; i < sizeof(g_SurvivorModels); i++)
		{
			if(StrEqual(model, g_SurvivorModels[i], false))
			{
				counts[i]++;
				break;
			}
		}
	}

	int least = 0;
	for(int i = 1; i < sizeof(g_SurvivorModels); i++)
	{
		if(counts[i] < counts[least])
			least = i;
	}
	ApplySurvivorModel(bot, least, false);
}

// ====================================================================================================
// Admin Multi-Priority Survivor Character Preferences (Versus / non-PVE modes, safe area only)
// ====================================================================================================

void ResetAllJoinPrefState()
{
	for(int i = 0; i <= MaxClients; i++)
	{
		g_bJoinPrefApplied[i] = false;
		g_bJoinManualChar[i] = false;
		g_bJoinPrefMenuDirty[i] = false;
		g_bJoinPrefOpenedFromMenu[i] = false;
		g_bJoinPendingActiveReEquip[i] = false;
		g_iJoinPrefEditChar[i] = -1;
		g_iJoinPrefRetryCount[i] = 0;
	}
}

void ResetJoinPrefClient(int client)
{
	if(1 <= client <= MaxClients)
	{
		g_bJoinPrefApplied[client] = false;
		g_bJoinManualChar[client] = false;
		g_bJoinPrefMenuDirty[client] = false;
		g_bJoinPrefOpenedFromMenu[client] = false;
		g_bJoinPendingActiveReEquip[client] = false;
		g_iJoinPrefEditChar[client] = -1;
		g_iJoinPrefRetryCount[client] = 0;
	}
}

void MarkJoinManualCharacter(int client)
{
	if(1 <= client <= MaxClients)
		g_bJoinManualChar[client] = true;
}

void OnJoinSurvivorTeamEntered(int client)
{
	if(!IsJoinSurvivorPrefEnabled() || L4D_HasAnySurvivorLeftSafeArea())
		return;
	if(!g_bJoinPrefApplied[client] && !g_bJoinManualChar[client])
		ScheduleJoinPrefApply(client, 0.4);
}

public void L4D_RPG_OnClientDataLoaded(int client)
{
	if(client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;
	if(!IsJoinSurvivorPrefEnabled() || L4D_HasAnySurvivorLeftSafeArea())
		return;
	if(!g_bJoinPrefApplied[client] && !g_bJoinManualChar[client])
		ScheduleJoinPrefApply(client, 0.25);
}

void Event_JoinPrefRoundStart(Event event, const char[] name, bool dontBroadcast)
{
	for(int i = 0; i <= MaxClients; i++)
	{
		g_bJoinPrefApplied[i] = false;
		g_bJoinManualChar[i] = false;
		g_iJoinPrefRetryCount[i] = 0;
	}

	if(IsJoinSurvivorPrefEnabled())
		g_hJoinPrefBatch = CreateTimer(0.6, Timer_JoinApplyAllPrefs, _, TIMER_FLAG_NO_MAPCHANGE);
}

void Event_JoinPrefBotPlayerReplace(Event event, const char[] name, bool dontBroadcast)
{
	if(!IsJoinSurvivorPrefEnabled() || L4D_HasAnySurvivorLeftSafeArea())
		return;

	int player = GetClientOfUserId(event.GetInt("player"));
	if(player > 0 && IsClientInGame(player) && !IsFakeClient(player)
		&& !g_bJoinPrefApplied[player] && !g_bJoinManualChar[player])
	{
		ScheduleJoinPrefApply(player, 0.35);
	}
}

void ScheduleJoinPrefApply(int client, float delay)
{
	if(!IsJoinSurvivorPrefEnabled() || !IsValidClient(client) || IsFakeClient(client))
		return;
	if(!AnnePref_CanUsePref(client))
		return;

	CreateTimer(delay, Timer_JoinApplyClientPref, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_JoinApplyAllPrefs(Handle timer)
{
	if(timer != g_hJoinPrefBatch)
		return Plugin_Stop;
	g_hJoinPrefBatch = null;

	if(!IsJoinSurvivorPrefEnabled() || L4D_HasAnySurvivorLeftSafeArea() || !AnnePref_RpgReady())
		return Plugin_Stop;

	int admins[MAXPLAYERS + 1];
	int count = AnnePref_CollectAdminsByImmunity(admins);
	for(int i = 0; i < count; i++)
	{
		int client = admins[i];
		if(!g_bJoinManualChar[client])
			TryApplyJoinAdminPref(client, false);
	}
	return Plugin_Stop;
}

public Action Timer_JoinApplyClientPref(Handle timer, any userid)
{
	// Let the sorted round-start pass handle everyone who is already ready.
	if(g_hJoinPrefBatch != null)
		return Plugin_Stop;
	int client = GetClientOfUserId(userid);
	if(client <= 0 || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Stop;
	if(!IsJoinSurvivorPrefEnabled() || L4D_HasAnySurvivorLeftSafeArea())
		return Plugin_Stop;
	if(g_bJoinManualChar[client] || g_bJoinPrefApplied[client])
		return Plugin_Stop;

	TryApplyJoinAdminPref(client, false);
	return Plugin_Stop;
}

int GetJoinSurvivorModelIndex(int client)
{
	if(!IsValidClient(client))
		return -1;

	char model[PLATFORM_MAX_PATH];
	GetClientModel(client, model, sizeof(model));
	for(int i = 0; i < sizeof(g_SurvivorModels); i++)
	{
		if(StrEqual(model, g_SurvivorModels[i], false))
			return i;
	}
	return -1;
}

int FindJoinModelOccupant(int modelIndex, int excludeClient)
{
	for(int i = 1; i <= MaxClients; i++)
	{
		if(i == excludeClient || !IsSurvivor(i))
			continue;
		if(GetJoinSurvivorModelIndex(i) == modelIndex)
			return i;
	}
	return 0;
}

bool TakeOverPureSurvivorBot(int client, int targetBot)
{
	if(!CanSwapCharacter(client) || !CanAssignSurvivorBot(client, targetBot))
		return false;

	int targetBotId = GetClientUserId(targetBot);
	int oldBotId = IdleCharacterForSwap(client);
	if(oldBotId == 0)
		return false;

	if(AssignSurvivorBot(client, targetBotId) && ResumeIdleCharacter(client, targetBotId))
		return true;

	if(AssignSurvivorBot(client, oldBotId))
		ResumeIdleCharacter(client, oldBotId);
	return false;
}

bool SwapSurvivorWithIdleHuman(int client, int occupantBot, int occHuman)
{
	if(!CanSwapCharacter(client) || !IsValidPlayerInTeam(occHuman, TEAM_SPECTATOR))
		return false;
	if(!CanAssignSurvivorBot(client, occupantBot, occHuman))
		return false;

	int occBotId = GetClientUserId(occupantBot);
	int clientBotId = IdleCharacterForSwap(client);
	if(clientBotId == 0)
		return false;

	if(AssignSurvivorBot(client, occBotId, occHuman)
		&& AssignSurvivorBot(occHuman, clientBotId, client)
		&& ResumeIdleCharacter(client, occBotId))
	{
		return true;
	}

	if(AssignSurvivorBot(client, clientBotId, occHuman))
		ResumeIdleCharacter(client, clientBotId);
	AssignSurvivorBot(occHuman, occBotId, client);
	return false;
}

/**
 * Return codes:
 *   0 = not ready / unavailable
 *   1 = already holding best obtainable preference
 *   2 = switched successfully
 *   3 = no preference could be applied
 */
int ApplyJoinPrefRecursive(int client, int depth, int lockedCharMask, bool visited[MAXPLAYERS + 1], bool manualTrigger, int &outChar)
{
	outChar = -1;
	if(depth >= ANNE_PREF_CHAR_COUNT || client < 1 || client > MaxClients || visited[client])
		return 3;
	if(!IsJoinSurvivorPrefEnabled() || L4D_HasAnySurvivorLeftSafeArea() || !AnnePref_CanUsePref(client))
		return 0;
	if(!CanSwapCharacter(client))
		return 0;

	int prefs[ANNE_PREF_CHAR_COUNT];
	int prefCount, forceSwap;
	if(!AnnePref_ReadClient(client, prefs, prefCount, forceSwap))
		return 0;
	if(prefCount == 0)
		return 3;

	visited[client] = true;
	int curIdx = GetJoinSurvivorModelIndex(client);

	for(int p = 0; p < prefCount; p++)
	{
		int desired = prefs[p];
		if(desired < 0 || desired >= sizeof(g_SurvivorModels))
			continue;
		if((lockedCharMask & (1 << desired)) != 0)
			continue;

		if(curIdx == desired)
		{
			outChar = desired;
			g_bJoinPrefApplied[client] = true;
			return 1;
		}

		int occupant = FindJoinModelOccupant(desired, client);
		if(occupant == 0)
		{
			if(IsSurvivorModelSelectionEnabled() && CanChangeSurvivorModel(client))
			{
				ApplySurvivorModel(client, desired, true);
				outChar = desired;
				g_bJoinPrefApplied[client] = true;
				if(depth == 0)
					CPrintToChat(client, "%t", "Join_PrefAppliedSelf", g_ModelNames[desired]);
				return 2;
			}
			continue;
		}

		int occHuman = IsFakeClient(occupant) ? L4D_GetIdlePlayerOfBot(occupant) : occupant;
		if(occHuman == client)
		{
			outChar = desired;
			g_bJoinPrefApplied[client] = true;
			return 1;
		}

		// Pure Bot (no idle human attached): take over Bot directly in safe area.
		if(occHuman <= 0 || !IsClientInGame(occHuman) || IsFakeClient(occHuman))
		{
			if(TakeOverPureSurvivorBot(client, occupant))
			{
				outChar = desired;
				g_bJoinPrefApplied[client] = true;
				if(depth == 0)
					CPrintToChat(client, "%t", "Join_PrefAppliedSelf", g_ModelNames[desired]);
				return 2;
			}
			continue;
		}

		// Occupied by another human (or their idle Bot).
		if(forceSwap == 0 || !AnnePref_CanDisplaceHuman(client, occHuman))
			continue;

		bool wasIdle = IsFakeClient(occupant);
		bool swapped = false;
		if(wasIdle)
			swapped = SwapSurvivorWithIdleHuman(client, occupant, occHuman);
		else if(CanSwapCharacter(occHuman))
			swapped = SwapSurvivorCharacters(client, occHuman);

		if(!swapped)
			continue;

		// Cascade displaced lower-immunity admin to their next available preference.
		if(AnnePref_CanUsePref(occHuman) && !visited[occHuman])
		{
			if(wasIdle)
			{
				// The spectator can only choose again after taking back the assigned Bot.
				g_bJoinPrefApplied[occHuman] = false;
				g_iJoinPrefRetryCount[occHuman] = 0;
			}
			else
			{
				int dummyChar;
				ApplyJoinPrefRecursive(occHuman, depth + 1, lockedCharMask | (1 << desired), visited, false, dummyChar);
			}
		}

		int finalVictimChar = -1;
		if(IsSurvivor(occHuman))
			finalVictimChar = GetJoinSurvivorModelIndex(occHuman);
		else
		{
			int idleBot = L4D_GetBotOfIdlePlayer(occHuman);
			if(idleBot > 0)
				finalVictimChar = GetJoinSurvivorModelIndex(idleBot);
		}
		if(finalVictimChar < 0 || finalVictimChar >= sizeof(g_ModelNames))
			finalVictimChar = curIdx >= 0 ? curIdx : 0;

		outChar = desired;
		g_bJoinPrefApplied[client] = true;
		if(depth == 0)
			CPrintToChat(client, "%t", "Join_PrefAppliedSwap", g_ModelNames[desired], occHuman);
		if(IsValidClient(occHuman) && !IsFakeClient(occHuman))
			CPrintToChat(occHuman, "%t", "Join_PrefDisplacedByAdmin", client, g_ModelNames[desired], g_ModelNames[finalVictimChar]);
		return 2;
	}

	if(depth == 0 && manualTrigger)
		CPrintToChat(client, "%t", "Join_PrefNoMatch");
	return 3;
}

void TryApplyJoinAdminPref(int client, bool manualTrigger)
{
	if(!IsJoinSurvivorPrefEnabled() || !AnnePref_CanUsePref(client))
		return;

	if(L4D_HasAnySurvivorLeftSafeArea())
	{
		if(manualTrigger)
			CPrintToChat(client, "%t", "Join_PrefTooLate");
		return;
	}

	if(!CanSwapCharacter(client))
	{
		if(!manualTrigger && IsSurvivor(client) && g_iJoinPrefRetryCount[client] < 6)
		{
			g_iJoinPrefRetryCount[client]++;
			ScheduleJoinPrefApply(client, 1.0);
		}
		else if(manualTrigger)
		{
			CPrintToChat(client, "%t", "Join_PrefNeedSurvivor");
		}
		return;
	}

	bool visited[MAXPLAYERS + 1];
	int appliedChar;
	int res = ApplyJoinPrefRecursive(client, 0, 0, visited, manualTrigger, appliedChar);
	if(res == 1 && manualTrigger && appliedChar >= 0 && appliedChar < sizeof(g_ModelNames))
		CPrintToChat(client, "%t", "Join_PrefAlreadyBest", g_ModelNames[appliedChar]);
}

public Action Command_JoinSurvivorPref(int client, int args)
{
	if(IsExternalSurvivorIdentitySelectActive())
		return Plugin_Continue;
	if(!IsValidClient(client) || IsFakeClient(client))
		return Plugin_Handled;

	return HandleJoinPrefCommand(client, args, 1);
}

Action HandleJoinPrefCommand(int client, int args, int firstArg)
{
	if(!IsJoinSurvivorPrefEnabled())
	{
		CPrintToChat(client, "%t", "Join_PrefDisabled");
		return Plugin_Handled;
	}
	if(!AnnePref_CanUsePref(client))
		return Plugin_Handled;

	int prefs[ANNE_PREF_CHAR_COUNT];
	int count, forceSwap;
	if(!AnnePref_ReadClient(client, prefs, count, forceSwap))
	{
		CPrintToChat(client, "%t", "Join_PrefDbUnavailable");
		return Plugin_Handled;
	}

	if(args < firstArg)
	{
		ShowJoinPrefMainMenu(client, false);
		return Plugin_Handled;
	}

	char arg1[64];
	GetCmdArg(firstArg, arg1, sizeof(arg1));
	TrimString(arg1);

	if(StrEqual(arg1, "off", false) || StrEqual(arg1, "clear", false) || StrEqual(arg1, "none", false) || StrEqual(arg1, "reset", false))
	{
		int empty[ANNE_PREF_CHAR_COUNT];
		if(!AnnePref_SaveClient(client, empty, 0, forceSwap))
		{
			CPrintToChat(client, "%t", "Join_PrefDbUnavailable");
			return Plugin_Handled;
		}
		CPrintToChat(client, "%t", "Join_PrefCleared");
		return Plugin_Handled;
	}

	if(StrEqual(arg1, "apply", false) || StrEqual(arg1, "now", false))
	{
		g_bJoinManualChar[client] = false;
		g_bJoinPrefApplied[client] = false;
		TryApplyJoinAdminPref(client, true);
		return Plugin_Handled;
	}

	if(StrEqual(arg1, "force", false))
	{
		int nextForce = forceSwap ? 0 : 1;
		if(args >= firstArg + 1)
		{
			char arg2[16];
			GetCmdArg(firstArg + 1, arg2, sizeof(arg2));
			if(StrEqual(arg2, "on", false) || StrEqual(arg2, "1", false) || StrEqual(arg2, "true", false))
				nextForce = 1;
			else if(StrEqual(arg2, "off", false) || StrEqual(arg2, "0", false) || StrEqual(arg2, "false", false))
				nextForce = 0;
		}
		if(!AnnePref_SaveClient(client, prefs, count, nextForce))
		{
			CPrintToChat(client, "%t", "Join_PrefDbUnavailable");
			return Plugin_Handled;
		}
		char stateText[32];
		FormatEx(stateText, sizeof(stateText), "%T", nextForce ? "Join_PrefStateOn" : "Join_PrefStateOff", client);
		CPrintToChat(client, "%t", "Join_PrefForceUpdated", stateText);
		if(nextForce && count > 0 && !L4D_HasAnySurvivorLeftSafeArea())
		{
			g_bJoinManualChar[client] = false;
			g_bJoinPrefApplied[client] = false;
			TryApplyJoinAdminPref(client, false);
		}
		return Plugin_Handled;
	}

	int newPrefs[ANNE_PREF_CHAR_COUNT];
	int newCount = 0;
	char token[64], parts[8][32];
	for(int a = firstArg; a <= args; a++)
	{
		GetCmdArg(a, token, sizeof(token));
		int pieceCount = ExplodeString(token, ",", parts, sizeof(parts), sizeof(parts[]));
		for(int k = 0; k < pieceCount; k++)
		{
			TrimString(parts[k]);
			if(parts[k][0] == '\0')
				continue;
			int idx = AnnePref_FindCharByToken(parts[k]);
			if(idx == -1)
			{
				CPrintToChat(client, "%t", "Join_PrefUsage");
				return Plugin_Handled;
			}
			AnnePref_ListAppend(newPrefs, newCount, idx);
		}
	}

	if(newCount == 0)
	{
		CPrintToChat(client, "%t", "Join_PrefUsage");
		return Plugin_Handled;
	}

	if(!AnnePref_SaveClient(client, newPrefs, newCount, forceSwap))
	{
		CPrintToChat(client, "%t", "Join_PrefDbUnavailable");
		return Plugin_Handled;
	}

	char summary[96], stateText[32];
	AnnePref_FormatSummary(newPrefs, newCount, summary, sizeof(summary));
	FormatEx(stateText, sizeof(stateText), "%T", forceSwap ? "Join_PrefStateOn" : "Join_PrefStateOff", client);
	CPrintToChat(client, "%t", "Join_PrefSaved", summary, stateText);

	if(!L4D_HasAnySurvivorLeftSafeArea())
	{
		g_bJoinManualChar[client] = false;
		g_bJoinPrefApplied[client] = false;
		TryApplyJoinAdminPref(client, true);
	}
	return Plugin_Handled;
}

void FormatJoinPrefEntryLabel(int client, char[] buffer, int maxlen)
{
	int prefs[ANNE_PREF_CHAR_COUNT];
	int count, forceSwap;
	if(!AnnePref_ReadClient(client, prefs, count, forceSwap) || count == 0)
	{
		FormatEx(buffer, maxlen, "%T", "Join_PrefMenuEntryEmpty", client);
		return;
	}

	char summary[64], stateText[16];
	AnnePref_FormatSummary(prefs, count, summary, sizeof(summary));
	if(strlen(summary) > 26)
	{
		summary[23] = '.';
		summary[24] = '.';
		summary[25] = '.';
		summary[26] = '\0';
	}
	FormatEx(stateText, sizeof(stateText), "%T", forceSwap ? "Join_PrefStateOn" : "Join_PrefStateOff", client);
	FormatEx(buffer, maxlen, "%T", "Join_PrefMenuEntry", client, summary, stateText);
}

void ShowJoinPrefMainMenu(int client, bool fromAdminMenu)
{
	if(!IsJoinSurvivorPrefEnabled())
	{
		CPrintToChat(client, "%t", "Join_PrefDisabled");
		return;
	}
	if(!AnnePref_CanUsePref(client))
		return;

	int prefs[ANNE_PREF_CHAR_COUNT];
	int count, forceSwap;
	if(!AnnePref_ReadClient(client, prefs, count, forceSwap))
	{
		CPrintToChat(client, "%t", "Join_PrefDbUnavailable");
		return;
	}

	g_bJoinPrefOpenedFromMenu[client] = fromAdminMenu;

	char summary[96], stateText[32], label[128], info[8];
	if(count > 0)
		AnnePref_FormatSummary(prefs, count, summary, sizeof(summary));
	else
		FormatEx(summary, sizeof(summary), "%T", "Join_PrefNone", client);
	FormatEx(stateText, sizeof(stateText), "%T", forceSwap ? "Join_PrefStateOn" : "Join_PrefStateOff", client);

	Menu menu = new Menu(JoinPrefMainMenuHandler);
	menu.SetTitle("%T", "Join_PrefMenuTitle", client, summary, stateText);

	FormatEx(label, sizeof(label), "%T", "Join_PrefMenuToggleForce", client, stateText);
	menu.AddItem("force", label);

	FormatEx(label, sizeof(label), "%T", "Join_PrefMenuApplyNow", client);
	menu.AddItem("apply", label, count > 0 ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	FormatEx(label, sizeof(label), "%T", "Join_PrefMenuClear", client);
	menu.AddItem("clear", label, count > 0 ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	for(int i = 0; i < ANNE_PREF_CHAR_COUNT; i++)
	{
		FormatEx(info, sizeof(info), "c%d", i);
		int rank = AnnePref_ListIndexOf(prefs, count, i);
		if(rank != -1)
			FormatEx(label, sizeof(label), "%T", "Join_PrefMenuCharRanked", client, rank + 1, g_ModelNames[i]);
		else
			FormatEx(label, sizeof(label), "%T", "Join_PrefMenuCharAdd", client, g_ModelNames[i]);
		menu.AddItem(info, label);
	}

	menu.ExitBackButton = fromAdminMenu;
	menu.Display(client, MENU_TIME_FOREVER);
}

int JoinPrefMainMenuHandler(Menu menu, MenuAction action, int client, int item)
{
	if(action == MenuAction_End)
		delete menu;
	else if(action == MenuAction_Select)
	{
		if(!IsJoinSurvivorPrefEnabled() || !AnnePref_CanUsePref(client))
			return 0;

		int prefs[ANNE_PREF_CHAR_COUNT];
		int count, forceSwap;
		if(!AnnePref_ReadClient(client, prefs, count, forceSwap))
		{
			CPrintToChat(client, "%t", "Join_PrefDbUnavailable");
			return 0;
		}

		char info[8];
		if(!menu.GetItem(item, info, sizeof(info)))
			return 0;

		if(StrEqual(info, "force"))
		{
			forceSwap = forceSwap ? 0 : 1;
			if(!AnnePref_SaveClient(client, prefs, count, forceSwap))
			{
				CPrintToChat(client, "%t", "Join_PrefDbUnavailable");
				return 0;
			}
			g_bJoinPrefMenuDirty[client] = true;
			ShowJoinPrefMainMenu(client, g_bJoinPrefOpenedFromMenu[client]);
		}
		else if(StrEqual(info, "apply"))
		{
			g_bJoinPrefMenuDirty[client] = false;
			g_bJoinManualChar[client] = false;
			g_bJoinPrefApplied[client] = false;
			TryApplyJoinAdminPref(client, true);
		}
		else if(StrEqual(info, "clear"))
		{
			int empty[ANNE_PREF_CHAR_COUNT];
			if(!AnnePref_SaveClient(client, empty, 0, forceSwap))
			{
				CPrintToChat(client, "%t", "Join_PrefDbUnavailable");
				return 0;
			}
			g_bJoinPrefMenuDirty[client] = false;
			CPrintToChat(client, "%t", "Join_PrefCleared");
			ShowJoinPrefMainMenu(client, g_bJoinPrefOpenedFromMenu[client]);
		}
		else if(info[0] == 'c')
		{
			int charIdx = StringToInt(info[1]);
			if(charIdx < 0 || charIdx >= ANNE_PREF_CHAR_COUNT)
				return 0;

			int rank = AnnePref_ListIndexOf(prefs, count, charIdx);
			if(rank == -1)
			{
				AnnePref_ListAppend(prefs, count, charIdx);
				if(!AnnePref_SaveClient(client, prefs, count, forceSwap))
				{
					CPrintToChat(client, "%t", "Join_PrefDbUnavailable");
					return 0;
				}
				g_bJoinPrefMenuDirty[client] = true;
				ShowJoinPrefMainMenu(client, g_bJoinPrefOpenedFromMenu[client]);
			}
			else
			{
				ShowJoinPrefItemActionMenu(client, charIdx, rank);
			}
		}
	}
	else if(action == MenuAction_Cancel)
	{
		if((item == MenuCancel_Exit || item == MenuCancel_ExitBack) && IsValidClient(client))
		{
			if(g_bJoinPrefMenuDirty[client])
			{
				g_bJoinPrefMenuDirty[client] = false;
				if(!L4D_HasAnySurvivorLeftSafeArea())
				{
					g_bJoinManualChar[client] = false;
					g_bJoinPrefApplied[client] = false;
					TryApplyJoinAdminPref(client, false);
				}
			}
			bool backToMain = g_bJoinPrefOpenedFromMenu[client];
			g_bJoinPrefOpenedFromMenu[client] = false;
			if(item == MenuCancel_ExitBack && backToMain)
				Command_SwapCharacterAlias(client, 0);
		}
	}
	return 0;
}

void ShowJoinPrefItemActionMenu(int client, int charIdx, int rank)
{
	g_iJoinPrefEditChar[client] = charIdx;
	Menu menu = new Menu(JoinPrefItemActionMenuHandler);
	menu.SetTitle("%T", "Join_PrefItemTitle", client, g_ModelNames[charIdx], rank + 1);

	char label[64];
	if(rank > 0)
	{
		FormatEx(label, sizeof(label), "%T", "Join_PrefItemTop", client);
		menu.AddItem("top", label);
	}
	if(rank > 1)
	{
		FormatEx(label, sizeof(label), "%T", "Join_PrefItemUp", client);
		menu.AddItem("up", label);
	}
	FormatEx(label, sizeof(label), "%T", "Join_PrefItemRemove", client);
	menu.AddItem("remove", label);

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

int JoinPrefItemActionMenuHandler(Menu menu, MenuAction action, int client, int item)
{
	if(action == MenuAction_End)
		delete menu;
	else if(action == MenuAction_Select)
	{
		if(!IsJoinSurvivorPrefEnabled() || !AnnePref_CanUsePref(client))
			return 0;

		int charIdx = g_iJoinPrefEditChar[client];
		int prefs[ANNE_PREF_CHAR_COUNT];
		int count, forceSwap;
		if(!AnnePref_ReadClient(client, prefs, count, forceSwap))
		{
			CPrintToChat(client, "%t", "Join_PrefDbUnavailable");
			return 0;
		}

		int rank = AnnePref_ListIndexOf(prefs, count, charIdx);
		if(rank == -1)
		{
			ShowJoinPrefMainMenu(client, g_bJoinPrefOpenedFromMenu[client]);
			return 0;
		}

		char info[12];
		if(!menu.GetItem(item, info, sizeof(info)))
			return 0;

		if(StrEqual(info, "top"))
			AnnePref_ListMoveToFront(prefs, count, rank);
		else if(StrEqual(info, "up"))
			AnnePref_ListMoveUp(prefs, count, rank);
		else if(StrEqual(info, "remove"))
			AnnePref_ListRemoveAt(prefs, count, rank);

		if(!AnnePref_SaveClient(client, prefs, count, forceSwap))
		{
			CPrintToChat(client, "%t", "Join_PrefDbUnavailable");
			return 0;
		}

		g_bJoinPrefMenuDirty[client] = true;
		ShowJoinPrefMainMenu(client, g_bJoinPrefOpenedFromMenu[client]);
	}
	else if(action == MenuAction_Cancel && item == MenuCancel_ExitBack && IsValidClient(client))
	{
		ShowJoinPrefMainMenu(client, g_bJoinPrefOpenedFromMenu[client]);
	}
	return 0;
}
