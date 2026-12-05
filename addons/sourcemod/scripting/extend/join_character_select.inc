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

ConVar g_ModelSelection, g_ModelBotsChange;
TopMenu g_ModelAdminMenu;
TopMenuObject g_ModelAdminItem = INVALID_TOPMENUOBJECT;

void InitSurvivorModelSelection()
{
	if(GetEngineVersion() != Engine_Left4Dead2)
		return;

	LoadTranslations("common.phrases");
	g_ModelSelection = CreateConVar("join_survivor_models", "-1", "Admin models and optional bot models (-1 auto bot models outside matches, 0 disabled, 1 also allow auto bot models in matches)", _, true, -1.0, true, 1.0);
	g_ModelBotsChange = CreateConVar("l4d_scs_botschange", "0", "Use the least represented model when a bot replaces another bot", _, true, 0.0, true, 1.0);
	CreateConVar("l4d_csm_admins_only", "1", "Legacy l4dscs.cfg option. Model menus always require admin access.");
	CreateConVar("l4d_scs_zoey", "1", "Legacy l4dscs.cfg option. Model changes preserve the survivor identity.");
	CreateConVar("l4d_scs_cookies", "0", "Legacy l4dscs.cfg option. Personal model selection is disabled.");
	// Read the old settings without generating a config containing the rest of join's ConVars.
	AutoExecConfig(false, "l4dscs");
	g_ModelSelection.AddChangeHook(SurvivorModelSelectionChanged);

	RegAdminCmd("sm_csc", Command_AdminSurvivorModelMenu, ADMFLAG_GENERIC, "Select a survivor's model");
	HookEvent("player_bot_replace", Event_SurvivorModelBotReplacement);
}

public void OnMapStart()
{
	PrecacheSurvivorSelectionModels();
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

bool IsSurvivorModelSelectionEnabled()
{
	if(g_ModelSelection == null || g_ModelSelection.IntValue == 0)
		return false;
	// A join-only hot update can leave the original plugin running until configs are updated.
	return !IsCharacterPluginRunning("duoren/survivor_chat_select.smx");
}

void PrecacheSurvivorSelectionModels()
{
	if(!IsSurvivorModelSelectionEnabled())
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

void RestoreSurvivorSwapIdentity(int client, int character, const char[] model)
{
	// The character manager can select a different model inside either takeover event.
	char current[PLATFORM_MAX_PATH];
	GetClientModel(client, current, sizeof(current));
	bool restoreModel = model[0] != '\0' && !StrEqual(current, model, false);
	if(restoreModel)
		SetEntityModel(client, model);

	if(GetEntProp(client, Prop_Send, "m_survivorCharacter") != character)
		SetEntProp(client, Prop_Send, "m_survivorCharacter", character);

	if(!restoreModel || !IsFakeClient(client))
		return;
	for(int i = 0; i < sizeof(g_SurvivorModels); i++)
	{
		if(StrEqual(model, g_SurvivorModels[i], false))
		{
			SetClientInfo(client, "name", g_ModelNames[i]);
			break;
		}
	}
}

void ApplySurvivorModel(int client, int model, bool refreshEquipment = true)
{
	if(!IsModelPrecached(g_SurvivorModels[model]) && PrecacheModel(g_SurvivorModels[model], false) == 0)
	{
		LogError("Unable to precache survivor model %s", g_SurvivorModels[model]);
		return;
	}

	char previous[PLATFORM_MAX_PATH];
	GetClientModel(client, previous, sizeof(previous));
	if(StrEqual(previous, g_SurvivorModels[model], false))
		return;

	// A survivor's logical ID depends on the active character set and is used by scoring and respawns.
	int character = GetEntProp(client, Prop_Send, "m_survivorCharacter");
	SetEntityModel(client, g_SurvivorModels[model]);
	if(GetEntProp(client, Prop_Send, "m_survivorCharacter") != character)
		SetEntProp(client, Prop_Send, "m_survivorCharacter", character);

	if(refreshEquipment)
		RefreshSurvivorModelEquipment(client);
}

void RefreshSurvivorModelEquipment(int client)
{
	int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if(active <= MaxClients)
		return;
	int activeRef = EntIndexToEntRef(active);
	int primary = GetPlayerWeaponSlot(client, L4D_WEAPON_SLOT_PRIMARY);
	int primaryRef = primary > MaxClients ? EntIndexToEntRef(primary) : INVALID_ENT_REFERENCE;
	int primaryAmmoType = primary > MaxClients ? GetEntProp(primary, Prop_Send, "m_iPrimaryAmmoType") : -1;
	bool hasPrimaryReserve = 0 < primaryAmmoType < GetEntPropArraySize(client, Prop_Send, "m_iAmmo");
	int primaryReserve = hasPrimaryReserve ? GetEntProp(client, Prop_Send, "m_iAmmo", _, primaryAmmoType) : 0;
	float nextAttack = GetEntPropFloat(client, Prop_Send, "m_flNextAttack");

	// Equip the original entities again so model attachments refresh without replacing the items.
	for(int slot = L4D_WEAPON_SLOT_PILLS; slot >= L4D_WEAPON_SLOT_PRIMARY; slot--)
	{
		if(!IsSurvivor(client))
			return;

		int weapon = GetPlayerWeaponSlot(client, slot);
		if(weapon > MaxClients && weapon != active)
			ReequipSurvivorModelItem(client, weapon);
	}
	if(!IsSurvivor(client))
		return;
	if(EntRefToEntIndex(activeRef) == active && GetEntPropEnt(active, Prop_Send, "m_hOwnerEntity") == client)
		ReequipSurvivorModelItem(client, active);
	if(!IsSurvivor(client))
		return;

	// Some ammo plugins adjust the primary reserve even when a different slot is equipped.
	if(hasPrimaryReserve && EntRefToEntIndex(primaryRef) == primary
		&& GetPlayerWeaponSlot(client, L4D_WEAPON_SLOT_PRIMARY) == primary)
		SetEntProp(client, Prop_Send, "m_iAmmo", primaryReserve, _, primaryAmmoType);
	if(GetEntPropFloat(client, Prop_Send, "m_flNextAttack") < nextAttack)
		SetEntPropFloat(client, Prop_Send, "m_flNextAttack", nextAttack);
}

void ReequipSurvivorModelItem(int client, int weapon)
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

	EquipPlayerWeapon(client, weapon);
	if(EntRefToEntIndex(weaponRef) != weapon || !IsSurvivor(client))
		return;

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
	return true;
}

bool CanTargetSurvivorModel(int client, int target)
{
	return CanChangeSurvivorModel(target) && (client == target || CanTargetSurvivorCharacter(client, target));
}

public Action Command_AdminSurvivorModelMenu(int client, int args)
{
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
	Menu menu = new Menu(SurvivorModelChoiceHandler);
	menu.SetTitle("%T", "Join_ModelChoiceTitle", client);
	char item[16];
	for(int i = 0; i < sizeof(g_SurvivorModels); i++)
	{
		FormatEx(item, sizeof(item), "%d %d", targetUserId, i);
		menu.AddItem(item, g_ModelNames[i]);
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
			ApplySurvivorModel(target, model);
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
