#pragma semicolon 1
#pragma newdecls required
#pragma tabsize 0
#include <sourcemod>
#include <colors>
#include <sdktools>
#include <sdkhooks>
#include <left4dhooks>
#include <SteamWorks>
#include <anne_ai_version>
#undef REQUIRE_PLUGIN
#include <confogl>
#define IsValidClient(%1)		(1 <= %1 <= MaxClients && IsClientInGame(%1))
#define LEGACY_WEPID_SMG_SILENCED	7
#define LEGACY_WEPID_SMG_MP5		33
#define LEGACY_MODEL_SMG_SILENCED	"models/w_models/weapons/w_smg_a.mdl"

//#include <smlib>
//#define PLUGIN_VERSION	"2022-08"
ConVar
	g_hCvarInfectedTime,
	g_hCvarInfectedLimit,
	g_hCvarTankBhop,
	g_hCvarWeapon,
	g_hCvarCoop,
	g_hCvarPluginVersion,
	g_hCvarAiDynamicEnable,
	g_hCvarAiCurrentLevel,
	g_hCvarAiCurrentMode,
	g_hCvarAiFixedLevel;

int 
	CommonLimit,
	CommonTime,
	TankBhop,
	Weapon,
	MaxPlayers;
char PLUGIN_VERSION[64];
char g_sAppliedPluginVersion[64];
char g_sPendingVersionCfg[PLATFORM_MAX_PATH];
bool g_bPendingVersionSwitch;

public void OnPluginStart()
{
	LoadTranslations("text.phrases");
	g_hCvarInfectedTime = FindConVar("versus_special_respawn_interval");
	g_hCvarInfectedLimit = FindConVar("l4d_infected_limit");
	g_hCvarTankBhop = FindConVar("ai_Tank_Bhop");
	RefreshDynamicAiCvars();
	g_hCvarWeapon = CreateConVar("ZonemodWeapon", "0", "", 0, false, 0.0, false, 0.0);
	g_hCvarPluginVersion = CreateConVar("AnnePluginVersion", "Latest", "Anne插件版本");
	if(g_hCvarInfectedTime != null)
		HookConVarChange(g_hCvarInfectedTime, Cvar_InfectedTime);
	if(g_hCvarInfectedLimit != null)
		HookConVarChange(g_hCvarInfectedLimit, Cvar_InfectedLimit);
	if(g_hCvarTankBhop != null)
		HookConVarChange(g_hCvarTankBhop, CvarTankBhop);
	HookConVarChange(g_hCvarWeapon, CvarWeapon);
	HookConVarChange(g_hCvarPluginVersion, CvarPluginVersion);
	if(g_hCvarInfectedTime != null)
		CommonTime = GetConVarInt(g_hCvarInfectedTime);
	if(g_hCvarInfectedLimit != null)
		CommonLimit = GetConVarInt(g_hCvarInfectedLimit);
	if(g_hCvarTankBhop != null)
		TankBhop = GetConVarInt(g_hCvarTankBhop);
	Weapon = GetConVarInt(g_hCvarWeapon);
	RegConsoleCmd("sm_xx",InfectedStatus);
	g_hCvarCoop = CreateConVar("coopmode", "0");
	HookEvent("player_incapacitated_start", Incap_Event, EventHookMode_Post);
	HookEvent("player_incapacitated", Incap_Event, EventHookMode_Post);
	HookEvent("round_start", event_RoundStart);
	RegServerCmd("anne_sync_mp5_rule", Cmd_SyncMp5Rule, "按当前 Anne 版本与枪械同步地图 MP5 的替换规则");
	RegServerCmd("anne_unload_ai", Cmd_UnloadAnneVersionPlugins, "按 cfg/vote/Anne/unloadall.cfg 顺序仅卸载当前已加载的 Anne AI 与刷特插件");
	RegAdminCmd("sm_killall", killall, ADMFLAG_BAN, "处死所有玩家");
}

public void OnAllPluginsLoaded()
{
	RefreshDynamicAiCvars();
}

public void OnPluginEnd()
{
	g_hCvarWeapon.RestoreDefault();
}

public Action killall(int client, int args)
{
	if(IsValidClient(client) && GetClientTeam(client) == 2)
		SlaySurvivors();
	return Plugin_Handled;
}

public void SlaySurvivors() { //incap everyone
	for(int i=1; i<=MaxClients ; i++)
		if(IsValidPlayer(i,true,false) && GetClientTeam(i)==2)
			ForcePlayerSuicide(i);
}

public void Incap_Event(Handle event, char[] name, bool dontBroadcast)
{
	int Incap = GetClientOfUserId(GetEventInt(event, "userid"));
	if(Incap > 0 && GetConVarBool(g_hCvarCoop))
	{
		ForcePlayerSuicide(Incap);
	}
}


//离开安全门重新加载插件（理论上不应该在此插件完成）
public Action L4D_OnFirstSurvivorLeftSafeArea(int client)
{
	ServerCommand("sm_startspawn");
	return Plugin_Continue;
}
public void Cvar_InfectedTime(ConVar convar, const char[] oldValue, const char[] newValue)
{
	CommonTime = GetConVarInt(g_hCvarInfectedTime);
}
public void Cvar_InfectedLimit(ConVar convar, const char[] oldValue, const char[] newValue)
{
	CommonLimit = GetConVarInt(g_hCvarInfectedLimit);
	char tags[64];
	tags[0] = '\0';
	ConVar readyCfgName = FindConVar("l4d_ready_cfg_name");
	if(readyCfgName != null)
		GetConVarString(readyCfgName, tags, sizeof(tags));
	if (IsAnnePlusWeaponMode(Weapon) && CommonLimit < 10
		&& StrContains(tags, "HardCore", false) == -1
		&& StrContains(tags, "Shotgun", false) == -1
		&& (StrContains(tags, "WitchParty", false) != -1 || StrContains(tags, "AllCharger", false) != -1 || StrContains(tags, "AnneHappy", false) != -1))
	{
		g_hCvarWeapon.IntValue = GetDefaultAnneWeaponForCurrentVersion();
		CPrintToChatAll("%t", "Text_NotExceed10SpecialAnne");
	}
}
public void CvarTankBhop(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if(g_hCvarTankBhop != null)
		TankBhop = GetConVarInt(g_hCvarTankBhop);
}

bool IsAnnePlusWeaponMode(int weaponMode)
{
	return weaponMode == 2 || weaponMode == 5;
}

int GetDefaultAnneWeaponForCurrentVersion()
{
	return AnneAI_GetDefaultWeaponMode();
}

void ExecAnneWeaponConfig(int weaponMode)
{
	switch (weaponMode)
	{
		case 1:
			ServerCommand("exec vote/weapon/zonemod.cfg");
		case 2:
			ServerCommand("exec vote/weapon/AnneHappyPlusOld.cfg");
		case 3:
			ServerCommand("exec vote/weapon/AnneHappyOld.cfg");
		case 4:
			ServerCommand("exec vote/weapon/AnneHappy2608.cfg");
		case 5:
			ServerCommand("exec vote/weapon/AnneHappyPlus2608.cfg");
		default:
			ServerCommand("exec vote/weapon/AnneHappy.cfg");
	}
}

bool IsManagedAnneWeaponMode()
{
	// 模式加载期间 ReadyUp 仍可能显示上一模式，优先用 Confogl 目录名区分硬核和喷子药役。
	char mode[64];
	if (GetFeatureStatus(FeatureType_Native, "LGO_GetConfigName") == FeatureStatus_Available)
		LGO_GetConfigName(mode, sizeof(mode));
	if (mode[0] != '\0')
	{
		return StrEqual(mode, "annehappy", false)
			|| StrEqual(mode, "witchparty", false)
			|| StrEqual(mode, "allcharger", false)
			|| StrEqual(mode, "alone", false)
			|| StrEqual(mode, "hunters", false);
	}

	ConVar ready = FindConVar("l4d_ready_cfg_name");
	if (ready == null)
		return false;
	ready.GetString(mode, sizeof(mode));
	if (StrContains(mode, "HardCore", false) != -1 || StrContains(mode, "Shotgun", false) != -1)
		return false;
	return StrContains(mode, "AnneHappy", false) != -1
		|| StrContains(mode, "WitchParty", false) != -1
		|| StrContains(mode, "AllCharger", false) != -1
		|| StrContains(mode, "Alone", false) != -1
		|| StrContains(mode, "1vHunters", false) != -1;
}

public void CvarPluginVersion(ConVar convar, const char[] oldValue, const char[] newValue)
{
	Format(PLUGIN_VERSION, sizeof(PLUGIN_VERSION), "%s", newValue);
	bool versionChanged = !StrEqual(g_sAppliedPluginVersion, newValue, false);
	strcopy(g_sAppliedPluginVersion, sizeof(g_sAppliedPluginVersion), newValue);

	if (!IsManagedAnneWeaponMode())
		return;

	if (versionChanged)
	{
		int defaultWeapon = GetDefaultAnneWeaponForCurrentVersion();
		if (g_hCvarWeapon.IntValue != defaultWeapon)
			g_hCvarWeapon.IntValue = defaultWeapon;
		else
		{
			SyncLegacyMp5Rule(true);
			ExecAnneWeaponConfig(defaultWeapon);
		}
		return;
	}

	EnforceAnneWeapon();
}

public void OnConfigsExecuted()
{
	EnforceAnneWeapon();
	RequestFrame(Frame_SyncShotgunSpreadAfterConfogl);
}

void Frame_SyncShotgunSpreadAfterConfogl()
{
	if (!IsManagedAnneWeaponMode())
		return;

	ConVar centerPellet = FindConVar("sgspread_center_pellet");
	if (centerPellet != null)
		centerPellet.IntValue = (Weapon == 2) ? 0 : 1;
}

// 老 Anne / 旧 Anne+ 枪械没有 MP5 数据，当时地图上的 MP5 会换成消音冲锋枪，随机刷新点也只出 Uzi 和消音。
// annehappy / witchparty / allcharger 的 shared_settings.cfg 每张图重置武器规则后调用本命令，
// 赶在 l4d2_weaponrules 扫描地图武器之前补上；alone 与 hunters 的模式配置本来就有这条规则。
Action Cmd_SyncMp5Rule(int args)
{
	SyncLegacyMp5Rule(false);
	return Plugin_Handled;
}

// L4D2 CCommandBuffer 上限为 8192 字节，且执行 cfg 期间追加的命令排在当前 cfg 剩余行之后。
// 入口 cfg 只调用 anne_unload_ai <applyCfg>：本帧仅解锁并卸载当前已加载插件（<1 KB），
// 下一帧缓冲区清空且旧插件卸载完成后再执行目标版本加载 cfg，杜绝 8 KB 溢出与解锁顺序倒置。
Action Cmd_UnloadAnneVersionPlugins(int args)
{
	char nextCfg[PLATFORM_MAX_PATH];
	nextCfg[0] = '\0';
	if (args >= 1)
	{
		GetCmdArg(1, nextCfg, sizeof(nextCfg));
		TrimString(nextCfg);
		StripQuotes(nextCfg);
	}

	char relPath[PLATFORM_MAX_PATH];
	if (args >= 2)
	{
		GetCmdArg(2, relPath, sizeof(relPath));
		TrimString(relPath);
		StripQuotes(relPath);
	}
	else
	{
		strcopy(relPath, sizeof(relPath), "vote/Anne/unloadall.cfg");
	}

	char absPath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, absPath, sizeof(absPath), "../../cfg/%s", relPath);
	File file = OpenFile(absPath, "r");
	if (file == null)
	{
		LogError("[AnneVersion] Failed to open unload manifest: %s", absPath);
		return Plugin_Handled;
	}

	ServerCommand("sm plugins load_unlock");

	char line[256];
	char pluginFile[PLATFORM_MAX_PATH];
	while (!file.EndOfFile() && file.ReadLine(line, sizeof(line)))
	{
		int comment = StrContains(line, "//");
		if (comment != -1)
			line[comment] = '\0';
		TrimString(line);
		if (StrContains(line, "sm plugins unload ", false) != 0)
			continue;

		strcopy(pluginFile, sizeof(pluginFile), line[18]);
		TrimString(pluginFile);
		StripQuotes(pluginFile);
		if (pluginFile[0] == '\0')
			continue;

		if (FindPluginByFile(pluginFile) != null)
			ServerCommand("sm plugins unload %s", pluginFile);
	}

	delete file;

	if (nextCfg[0] != '\0')
	{
		if (StrContains(nextCfg, ";") != -1 || StrContains(nextCfg, "\n") != -1 || StrContains(nextCfg, "\r") != -1)
		{
			LogError("[AnneVersion] Invalid target version cfg: %s", nextCfg);
			return Plugin_Handled;
		}
		BuildPath(Path_SM, absPath, sizeof(absPath), "../../cfg/%s", nextCfg);
		if (!FileExists(absPath))
		{
			LogError("[AnneVersion] Target version cfg not found: %s", absPath);
			return Plugin_Handled;
		}
		strcopy(g_sPendingVersionCfg, sizeof(g_sPendingVersionCfg), nextCfg);
		if (!g_bPendingVersionSwitch)
		{
			g_bPendingVersionSwitch = true;
			RequestFrame(Frame_ApplyAnneVersionSwitch);
		}
	}

	return Plugin_Handled;
}

void Frame_ApplyAnneVersionSwitch(any data)
{
	g_bPendingVersionSwitch = false;
	if (g_sPendingVersionCfg[0] == '\0')
		return;

	char cfg[PLATFORM_MAX_PATH];
	strcopy(cfg, sizeof(cfg), g_sPendingVersionCfg);
	g_sPendingVersionCfg[0] = '\0';
	ServerCommand("exec %s", cfg);
}

bool IsLegacyMp5RuleMode()
{
	char mode[64];
	if (GetFeatureStatus(FeatureType_Native, "LGO_GetConfigName") == FeatureStatus_Available)
		LGO_GetConfigName(mode, sizeof(mode));
	return StrEqual(mode, "annehappy", false)
		|| StrEqual(mode, "witchparty", false)
		|| StrEqual(mode, "allcharger", false);
}

bool ShouldReplaceLegacyMp5()
{
	if (!IsLegacyMp5RuleMode())
		return false;
	int weapon = g_hCvarWeapon != null ? g_hCvarWeapon.IntValue : Weapon;
	return weapon == 2 || weapon == 3;
}

void SyncLegacyMp5Rule(bool replaceExisting)
{
	static bool replaced;
	if (!IsLegacyMp5RuleMode())
		return;

	bool replace = ShouldReplaceLegacyMp5();
	if (replace)
		InsertServerCommand("l4d2_addweaponrule smg_mp5 smg_silenced");
	else if (replaced)
		InsertServerCommand("l4d2_addweaponrule smg_mp5 smg_mp5");

	ConVar keep = FindConVar("l4d2_spawn_variety_mp5_keep");
	if (keep != null)
	{
		if (replace)
			keep.FloatValue = 0.0;
		else if (replaced)
			keep.RestoreDefault();
	}
	replaced = replace;

	if (replace && replaceExisting && IsServerProcessing())
		ReplaceExistingMp5Entities();
}

void ReplaceExistingMp5Entities()
{
	if (!IsModelPrecached(LEGACY_MODEL_SMG_SILENCED))
		PrecacheModel(LEGACY_MODEL_SMG_SILENCED, true);

	char classname[64];
	for (int client = 1; client <= MaxClients; client++)
	{
		if (!Survivor(client) || !IsPlayerAlive(client))
			continue;
		int primary = GetPlayerWeaponSlot(client, 0);
		if (primary <= MaxClients || !IsValidEntity(primary))
			continue;
		if (!GetEdictClassname(primary, classname, sizeof(classname)) || !StrEqual(classname, "weapon_smg_mp5"))
			continue;
		RemovePlayerItem(client, primary);
		AcceptEntityInput(primary, "Kill");
		GivePlayerItem(client, "weapon_smg_silenced");
	}

	static int spawners[2049];
	static int looseWeapons[2049];
	int spawnerCount = 0;
	int looseCount = 0;
	int maxEnts = GetMaxEntities();
	for (int ent = MaxClients + 1; ent < maxEnts; ent++)
	{
		if (!IsValidEntity(ent) || !IsValidEdict(ent))
			continue;
		if (!GetEdictClassname(ent, classname, sizeof(classname)))
			continue;

		if (StrEqual(classname, "weapon_smg_mp5_spawn")
			|| (StrEqual(classname, "weapon_spawn") && GetEntProp(ent, Prop_Send, "m_weaponID") == LEGACY_WEPID_SMG_MP5))
		{
			if (spawnerCount < sizeof(spawners))
				spawners[spawnerCount++] = ent;
		}
		else if (StrEqual(classname, "weapon_smg_mp5") && GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity") == -1)
		{
			if (looseCount < sizeof(looseWeapons))
				looseWeapons[looseCount++] = ent;
		}
	}

	float origin[3], angles[3];
	char countBuf[16];
	for (int i = 0; i < spawnerCount; i++)
	{
		int ent = spawners[i];
		if (!IsValidEntity(ent))
			continue;

		int itemCount = 5;
		if (HasEntProp(ent, Prop_Data, "m_itemCount"))
		{
			int rawCount = GetEntProp(ent, Prop_Data, "m_itemCount");
			if (rawCount > 0)
				itemCount = rawCount;
		}
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", origin);
		GetEntPropVector(ent, Prop_Send, "m_angRotation", angles);
		AcceptEntityInput(ent, "Kill");

		int replacement = CreateEntityByName("weapon_spawn");
		if (replacement == -1 || !IsValidEntity(replacement))
			continue;
		SetEntProp(replacement, Prop_Send, "m_weaponID", LEGACY_WEPID_SMG_SILENCED);
		SetEntityModel(replacement, LEGACY_MODEL_SMG_SILENCED);
		IntToString(itemCount, countBuf, sizeof(countBuf));
		DispatchKeyValue(replacement, "count", countBuf);
		TeleportEntity(replacement, origin, angles, NULL_VECTOR);
		DispatchSpawn(replacement);
		SetEntityMoveType(replacement, MOVETYPE_NONE);
	}

	for (int i = 0; i < looseCount; i++)
	{
		int ent = looseWeapons[i];
		if (!IsValidEntity(ent))
			continue;

		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", origin);
		GetEntPropVector(ent, Prop_Send, "m_angRotation", angles);
		AcceptEntityInput(ent, "Kill");

		int replacement = CreateEntityByName("weapon_smg_silenced");
		if (replacement == -1 || !IsValidEntity(replacement))
			continue;
		TeleportEntity(replacement, origin, angles, NULL_VECTOR);
		DispatchSpawn(replacement);
	}
}

Action Timer_ReplaceLegacyMp5(Handle timer)
{
	if (ShouldReplaceLegacyMp5())
		ReplaceExistingMp5Entities();
	return Plugin_Stop;
}

bool EnforceAnneWeapon()
{
	if (Weapon == 0 || Weapon == 1 || (AnneAI_UsesLegacyWeaponRules() && Weapon >= 2 && Weapon <= 5))
		return false;

	if (!IsManagedAnneWeaponMode())
		return false;

	g_hCvarWeapon.IntValue = GetDefaultAnneWeaponForCurrentVersion();
	return true;
}

public void CvarWeapon(ConVar convar, const char[] oldValue, const char[] newValue)
{
	Weapon = GetConVarInt(g_hCvarWeapon);
	if (EnforceAnneWeapon())
		return;

	char tags[64];
	tags[0] = '\0';
	ConVar readyCfgName = FindConVar("l4d_ready_cfg_name");
	if(readyCfgName != null)
		GetConVarString(readyCfgName, tags, sizeof(tags));

	if (IsAnnePlusWeaponMode(Weapon))
	{
		if (CommonLimit < 10 && StrContains(tags, "Alone", false) == -1 && StrContains(tags, "1vHunters", false) == -1)
		{
			CPrintToChatAll("%t", "Text_CannotUseAnneHappyPlus");
			g_hCvarWeapon.IntValue = GetDefaultAnneWeaponForCurrentVersion();
			return;
		}
	}

	SyncLegacyMp5Rule(true);
	ExecAnneWeaponConfig(Weapon);
}


void printinfo(int client = 0, bool All = true)
{
	if(All)
	{
		for(int i = 1; i <= MaxClients; i++)
		{
			if(IsClientInGame(i) && (!IsFakeClient(i) || IsClientSourceTV(i)))
				PrintInfoToClient(i);
		}
		PrintTraitorStatus();
		return;
	}

	PrintInfoToClient(client);
	PrintTraitorStatus(client, false);
}

void AppendChatPart(char[] buffer, int maxlen, const char[] part)
{
	if(part[0] == '\0')
		return;
	if(buffer[0] == '\0')
		strcopy(buffer, maxlen, part);
	else
		Format(buffer, maxlen, "%s %s", buffer, part);
}

void PrintInfoToClient(int client)
{
	if(!IsValidClient(client))
		return;

	SetGlobalTransTarget(client);

	char line1[384];
	char line2[256];
	char line3[384];
	char part[192];
	char weaponName[32];
	char spawnMode[32];
	line1[0] = '\0';
	line3[0] = '\0';

	bool archivedAi = AnneAI_IsArchivedVersion();
	if(archivedAi)
		FormatEx(line1, sizeof(line1), "%t", "Text_ArchivedAiPreset");
	else if(g_hCvarTankBhop != null)
		FormatEx(line1, sizeof(line1), "%t", TankBhop > 0 ? "Text_TankBhopOn" : "Text_TankBhopOff");

	if(Weapon == 3)
		FormatEx(weaponName, sizeof(weaponName), "%T", "Text_WeaponOldAnne", client);
	else if(Weapon == 2)
		FormatEx(weaponName, sizeof(weaponName), "%T", "Text_WeaponOldAnnePlus", client);
	else if(Weapon == 4)
		FormatEx(weaponName, sizeof(weaponName), "%T", "Text_WeaponAnne2608", client);
	else if(Weapon == 5)
		FormatEx(weaponName, sizeof(weaponName), "%T", "Text_WeaponAnnePlus2608", client);
	else
		strcopy(weaponName, sizeof(weaponName), Weapon == 1 ? "Zone" : "Anne");
	FormatEx(part, sizeof(part), "%t", "Text_Weapon", weaponName);
	AppendChatPart(line1, sizeof(line1), part);

	if(BuildAiDifficultyText(client, part, sizeof(part)))
		AppendChatPart(line1, sizeof(line1), part);

	if(PLUGIN_VERSION[0] == '\0')
		GetConVarString(g_hCvarPluginVersion, PLUGIN_VERSION, sizeof(PLUGIN_VERSION));

	ConVar autoSpawnTimeControl = FindConVar("inf_EnableAutoSpawnTime");
	FormatEx(spawnMode, sizeof(spawnMode), "%T",
		(autoSpawnTimeControl != null && autoSpawnTimeControl.BoolValue) ? "Text_SpawnAuto" : "Text_SpawnFixed",
		client);
	FormatEx(line2, sizeof(line2), "%t", "Text_SpecialInfected", spawnMode, CommonLimit, CommonTime, PLUGIN_VERSION);

	ConVar spawnDistanceMin = FindConVar("inf_SpawnDistanceMin");
	if(spawnDistanceMin != null)
	{
		FormatEx(part, sizeof(part), "%t", "Text_SpawnDistanceMin", GetConVarInt(spawnDistanceMin));
		AppendChatPart(line3, sizeof(line3), part);
	}

	ConVar teleportCheckTime = FindConVar("inf_TeleportCheckTime");
	if(teleportCheckTime != null)
	{
		FormatEx(part, sizeof(part), "%t", "Text_TeleportUnseen", GetConVarInt(teleportCheckTime));
		AppendChatPart(line3, sizeof(line3), part);
	}

	ConVar returnBlood = FindConVar("ReturnBlood");
	if(returnBlood != null && GetConVarInt(returnBlood) > 0)
	{
		FormatEx(part, sizeof(part), "%t", "Text_ReturnBloodOn");
		AppendChatPart(line3, sizeof(line3), part);
	}

	if(AnneAI_IsArchivedVoteSupported("vote/Consume_on.cfg"))
	{
		ConVar tankConsume = FindConVar("ai_TankConsume");
		if(tankConsume != null && GetConVarInt(tankConsume) > 0)
		{
			FormatEx(part, sizeof(part), "%t", "Text_TankConsumeOn");
			AppendChatPart(line3, sizeof(line3), part);
		}
		else if(AnneAI_IsArchivedVoteSupported("ai_TankSneakTime"))
		{
			ConVar tankSneakTime = FindConVar("ai_TankSneakTime");
			if(tankSneakTime != null && GetConVarFloat(tankSneakTime) > 0.0)
			{
				FormatEx(part, sizeof(part), "%t", "Text_SneakyTankOn");
				AppendChatPart(line3, sizeof(line3), part);
			}
		}
	}

	CPrintToChat(client, "%s", line1);
	CPrintToChat(client, "%s", line2);
	if(line3[0] != '\0')
		CPrintToChat(client, "%s", line3);
}

void PrintTraitorStatus(int client = 0, bool all = true)
{
	if(!AnneVersionSupportsTraitor())
		return;

	ConVar traitorEnable = FindConVar("inf_traitor_enable");
	ConVar traitorMaxSlots = FindConVar("inf_traitor_max_slots");
	if(traitorEnable == null || traitorMaxSlots == null)
		return;

	char phrase[64];
	strcopy(phrase, sizeof(phrase), traitorEnable.BoolValue
		? "Text_TraitorStatusEnabled"
		: "Text_TraitorStatusDisabled");
	if(!TranslationPhraseExists(phrase))
		return;

	int slots = traitorMaxSlots.IntValue;
	if(all)
		CPrintToChatAll("%t", phrase, slots);
	else if(client >= 1 && client <= MaxClients && IsClientInGame(client))
		CPrintToChat(client, "%t", phrase, slots);
}

bool AnneVersionSupportsTraitor()
{
	return AnneAI_GetVersionMonth() >= 202607;
}

void RefreshDynamicAiCvars()
{
	if(g_hCvarAiDynamicEnable == null)
		g_hCvarAiDynamicEnable = FindConVar("ah_ai_dynamic_enable");
	if(g_hCvarAiCurrentLevel == null)
		g_hCvarAiCurrentLevel = FindConVar("ah_ai_dynamic_current_level");
	if(g_hCvarAiCurrentMode == null)
		g_hCvarAiCurrentMode = FindConVar("ah_ai_dynamic_current_mode");
	if(g_hCvarAiFixedLevel == null)
		g_hCvarAiFixedLevel = FindConVar("ah_ai_dynamic_fixed_level");
}

bool BuildAiDifficultyText(int langClient, char[] buffer, int maxlen)
{
	if(!AnneAI_IsDynamicDifficultyAvailable())
		return false;

	RefreshDynamicAiCvars();

	if(g_hCvarAiCurrentLevel == null)
		return false;
	if(g_hCvarAiDynamicEnable != null && !g_hCvarAiDynamicEnable.BoolValue)
		return false;

	int level = g_hCvarAiCurrentLevel.IntValue;
	int mode = g_hCvarAiCurrentMode != null ? g_hCvarAiCurrentMode.IntValue : 0;
	int fixedLevel = g_hCvarAiFixedLevel != null ? g_hCvarAiFixedLevel.IntValue : 0;

	if(level <= 0 && fixedLevel > 0)
	{
		level = fixedLevel;
		mode = 1;
	}

	char modeName[16];
	char levelName[16];
	char levelPhrase[32];
	FormatEx(modeName, sizeof(modeName), "%T", mode > 0 ? "Text_AiModeFixed" : "Text_AiModeAuto", langClient);
	GetAiLevelPhrase(level, levelPhrase, sizeof(levelPhrase));
	FormatEx(levelName, sizeof(levelName), "%T", levelPhrase, langClient);
	FormatEx(buffer, maxlen, "%T", "Text_AiDifficulty", langClient, modeName, levelName);
	return true;
}

void GetAiLevelPhrase(int level, char[] buffer, int maxlen)
{
	switch(level)
	{
		case 1:
			strcopy(buffer, maxlen, "Text_AiLevelEasy");
		case 2:
			strcopy(buffer, maxlen, "Text_AiLevelNormal");
		case 3:
			strcopy(buffer, maxlen, "Text_AiLevelHard");
		case 4:
			strcopy(buffer, maxlen, "Text_AiLevelExpert");
		case 5:
			strcopy(buffer, maxlen, "Text_AiLevelExtreme");
		case 6:
			strcopy(buffer, maxlen, "Text_AiLevelNeri");
		default:
			strcopy(buffer, maxlen, "Text_AiLevelPending");
	}
}

public Action InfectedStatus(int Client, int args)
{ 
	printinfo(Client);
	return Plugin_Handled;
}
public void event_RoundStart(Handle event, char[] name, bool dontBroadcast)
{
	printinfo();
	if (ShouldReplaceLegacyMp5())
		CreateTimer(0.6, Timer_ReplaceLegacyMp5, _, TIMER_FLAG_NO_MAPCHANGE);
}
public void OnClientPutInServer(int Client)
{
	//FormatTime(sBuffer, sizeof(sBuffer), "%Y/%m/%d");
	if (IsValidPlayer(Client, false))
	{
		int humanCount = 0;
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsValidPlayer(i, false))
				humanCount++;
		}
		MaxPlayers = humanCount;
		if(MaxPlayers >= getBotLimit())
		{
			ConVar gjrj = FindConVar("sb_fix_enabled");
			if(gjrj != null && gjrj.BoolValue)
				SetConVarInt(gjrj, false);
		}
		printinfo(Client, false);
	}
}
stock bool IsValidPlayer(int Client, bool AllowBot = true, bool AllowDeath = true)
{
	if (Client < 1 || Client > MaxClients)
		return false;
	if (!IsClientConnected(Client) || !IsClientInGame(Client))
		return false;
	if (!AllowBot)
	{
		if (IsFakeClient(Client))
			return false;
	}

	if (!AllowDeath)
	{
		if (!IsPlayerAlive(Client))
			return false;
	}	
	return true;
}



stock bool Survivor(int i)
{
    return i > 0 && i <= MaxClients && IsClientInGame(i) && GetClientTeam(i) == 2;
}
stock bool Incapacitated(int client)
{
    bool bIsIncapped = false;
    if (Survivor(client)) 
	{
		if (GetEntProp(client, Prop_Send, "m_isIncapacitated") > 0) bIsIncapped = true;
		if (!IsPlayerAlive(client)) bIsIncapped = true;
	}
    return bIsIncapped;
}

stock int getBotLimit()
{
	return FindConVar("survivor_limit").IntValue;
}
