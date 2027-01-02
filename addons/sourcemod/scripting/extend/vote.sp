#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <builtinvotes>
#include <left4dhooks>
#include <colors>
#include <anne_ai_version>
#undef REQUIRE_PLUGIN
#include <confogl>
#include <sourcebanspp>
#include <l4dstats>

#define VOTE_DEFAULT_CONFIG "configs/cfgs.txt"
#define VOTE_MENU_NAME_LENGTH 128
#define VOTE_LOBBY_UNRESERVE_COMMAND "sm_lobby_unreserve"
#define VOTE_LOBBY_UNRESERVE_MESSAGE "删除大厅，允许更多玩家进入"
#define LOBBY_UNRESERVE_TYPE_AUTOMATIC 1

bool g_bSourceBansSystemAvailable = false, g_bl4dstatsSystemAvailable = false;
public void OnAllPluginsLoaded(){
	g_bSourceBansSystemAvailable = LibraryExists("sourcebans++");
	g_bl4dstatsSystemAvailable = LibraryExists("l4d_stats");
	RestoreDefaultVoteFileIfNoMatchMode();
}
public void OnLibraryAdded(const char[] name)
{
	if ( StrEqual(name, "sourcebans++") ) { g_bSourceBansSystemAvailable = true; }
	else if ( StrEqual(name, "l4d_stats") ) { g_bl4dstatsSystemAvailable = true; }
	else if ( StrEqual(name, "confogl") ) { RestoreDefaultVoteFileIfNoMatchMode(); }
}
public void OnLibraryRemoved(const char[] name)
{
    if ( StrEqual(name, "sourcebans++") ) { g_bSourceBansSystemAvailable = true; }
	else if ( StrEqual(name, "l4d_stats") ) { g_bl4dstatsSystemAvailable = true; }
}

public Plugin myinfo =
{
	name = "Vote for run command or cfg file",
	description = "使用!vote投票执行命令或cfg文件",
	author = "东",
	version = "1.5",
	url = "https://github.com/fantasylidong/"
};
/*
1.0 版本 初始发布
1.1 版本 限制旁观使用投票功能
1.2 版本 旁观不参与投票
1.3 版本 增加Cvar控制投票文件, 1.11新语法, 增加sourcebans 1天封禁投票[分数大于300000]
*/

Handle
	g_hVote,
	g_hVoteKick,
	g_hVoteBan,	
	g_hCfgsKV;

ConVar
	g_hVoteFilelocation;

char
	g_sCfg[128],
	g_sVoteFile[128];

int 
	banclient,
	kickclient;

Handle g_hDefaultVoteFileTimer = null;
ConVar g_hAnneVersion = null;
int g_iAnneVersionRevision;
int g_iVoteAnneVersionRevision;



public void OnPluginStart()
{
	LoadTranslations("vote.phrases");
	char g_sBuffer[128];
	g_hVoteFilelocation = CreateConVar("votecfgfile", VOTE_DEFAULT_CONFIG, "投票文件的位置(位于sourcemod/文件夹)", FCVAR_NONE);
	//GetGameFolderName(g_sBuffer, sizeof(g_sBuffer));
	GetConVarString(g_hVoteFilelocation, g_sVoteFile, sizeof(g_sVoteFile));
	RegConsoleCmd("sm_vote", VoteRequest);
	RegConsoleCmd("sm_votekick", KickRequest);
	RegConsoleCmd("sm_voteban", BanRequest);
	RegAdminCmd("sm_cancelvote", VoteCancle, ADMFLAG_GENERIC, "管理员终止此次投票", "", 0);
	g_hVoteFilelocation.AddChangeHook(FileLocationChanged);
	g_hCfgsKV = CreateKeyValues("Cfgs", "", "");
	BuildPath(Path_SM, g_sBuffer, 128, g_sVoteFile);
	if (!FileToKeyValues(g_hCfgsKV, g_sBuffer))
	{
		SetFailState("无法加载%s文件!", g_sVoteFile);
	}
}

public void FileLocationChanged(ConVar convar, const char[] oldValue, const char[] newValue){
	char g_sBuffer[128];
	GetConVarString(g_hVoteFilelocation, g_sVoteFile, sizeof(g_sVoteFile));
	//GetGameFolderName(g_sBuffer, sizeof(g_sBuffer));
	g_hCfgsKV = CreateKeyValues("Cfgs", "", "");
	BuildPath(Path_SM, g_sBuffer, 128, g_sVoteFile);
	if (!FileToKeyValues(g_hCfgsKV, g_sBuffer))
	{
		SetFailState("无法加载%s文件!", g_sVoteFile);
	}
}

public void OnPluginEnd()
{
	if (g_hDefaultVoteFileTimer != null)
	{
		KillTimer(g_hDefaultVoteFileTimer);
		g_hDefaultVoteFileTimer = null;
	}
}

public void LGO_OnMatchModeUnloaded()
{
	QueueRestoreDefaultVoteFile();
}

public Action VoteCancle(int client, int args)
{
	if (IsBuiltinVoteInProgress())
	{
		CancelBuiltinVote();
		CPrintToChatAll("%t", "Vote_AdministratorCanceledCurrentVote");
		return Plugin_Handled;
	}
	ReplyToCommand(client, "%t", "Vote_NoVoteInProgress");
	return Plugin_Handled;
}

// *************************
// 			生还者
// *************************
// 判断是否有效玩家 id，有效返回 true，无效返回 false
stock bool IsValidClient(int client)
{
	if (client > 0 && client <= MaxClients && IsClientConnected(client) && IsClientInGame(client))
	{
		return true;
	}
	else
	{
		return false;
	}
}

stock bool IsPlayer(int client)
{
	int team = GetClientTeam(client);
	return (team == 2 || team == 3);
}

public Action VoteRequest(int client, int args)
{
	if (!client)
	{
		return Plugin_Handled;
	}
	if (IsValidClient(client) && !IsPlayer(client))
	{
		CPrintToChat(client, "%t", "Vote_BystandersNotAllowedVoteExecute");
		return Plugin_Handled;
	}
	if (args > 0)
	{
		char sCfg[128];
		char sBuffer[256];
		GetCmdArg(1, sCfg, sizeof(sCfg));
		BuildPath(Path_SM, sBuffer, sizeof(sBuffer), "../../cfg/%s", sCfg);
		if (DirExists(sBuffer))
		{
			FindConfigName(sCfg, sBuffer, sizeof(sBuffer));
			if (StartVote(client, sBuffer, sCfg))
			{
				strcopy(g_sCfg, sizeof(g_sCfg), sCfg);
				FakeClientCommand(client, "Vote Yes");
			}
			return Plugin_Handled;
		}
	}
	ShowVoteMenu(client);
	return Plugin_Handled;
}

bool FindConfigName(char[] cfg, char[] message, int maxlength)
{
	KvRewind(g_hCfgsKV);
	if (KvGotoFirstSubKey(g_hCfgsKV, true))
	{
		while (KvJumpToKey(g_hCfgsKV, cfg, false))
		{
			if (KvGotoNextKey(g_hCfgsKV, true))
			{
			}
		}
		KvGetString(g_hCfgsKV, "message", message, maxlength, "");
		return true;
	}
	return false;
}

void ShowVoteMenu(int client)
{
	DisplayBuiltinVoteMenu(client);
}

void DisplayBuiltinVoteMenu(int client)
{
	Handle hMenu = CreateMenu(VoteMenuHandler, MENU_ACTIONS_DEFAULT);
	SetMenuTitle(hMenu, "选择:");
	char sBuffer[64];
	KvRewind(g_hCfgsKV);
	if (KvGotoFirstSubKey(g_hCfgsKV, true))
	{
		do {
			KvGetSectionName(g_hCfgsKV, sBuffer, sizeof(sBuffer));
			if (!AnneAI_IsDynamicDifficultyAvailable() && IsDynamicAiVoteCategory())
				continue;
			AddMenuItem(hMenu, sBuffer, sBuffer, ITEMDRAW_DEFAULT);
		} while (KvGotoNextKey(g_hCfgsKV, true));
	}
	if (ShouldOfferLobbyUnreserveVote())
	{
		AddMenuItem(hMenu, VOTE_LOBBY_UNRESERVE_COMMAND, VOTE_LOBBY_UNRESERVE_MESSAGE, ITEMDRAW_DEFAULT);
	}
	DisplayMenu(hMenu, client, 20);
}

bool DisplayBuiltinVoteCommandMenu(int client, const char[] category)
{
	char sInfo[128];
	char sBuffer[128];
	KvRewind(g_hCfgsKV);
	if (KvJumpToKey(g_hCfgsKV, category, false) && KvGotoFirstSubKey(g_hCfgsKV, true))
	{
		Handle hMenu = CreateMenu(ConfigsMenuHandler, MENU_ACTIONS_DEFAULT);
		Format(sBuffer, sizeof(sBuffer), "选择 %s :", category);
		SetMenuTitle(hMenu, sBuffer);
		do {
			KvGetSectionName(g_hCfgsKV, sInfo,  sizeof(sInfo));
			KvGetString(g_hCfgsKV, "message", sBuffer, sizeof(sBuffer), "");
			if (IsHiddenAnneWeaponVoteCommand(sInfo))
				continue;
			if (IsHiddenDynamicAiTierVoteCommand(sInfo))
				continue;
			if (IsHiddenLegacyTankVoteCommand(sInfo))
				continue;
			if (IsDynamicAiVoteCommand(sInfo) && !AnneAI_IsDynamicDifficultyAvailable())
				continue;
			int itemStyle = ITEMDRAW_DEFAULT;
			if (!IsWeaponVoteAllowed(sInfo)
				|| IsArchivedAiVoteBlocked(sInfo)
				|| (L4D_HasAnySurvivorLeftSafeArea() && IsRestartMapVoteCommand(sInfo)))
			{
				itemStyle = ITEMDRAW_DISABLED;
			}
			AddMenuItem(hMenu, sInfo, sBuffer, itemStyle);
		} while (KvGotoNextKey(g_hCfgsKV, true));
		if (GetMenuItemCount(hMenu) == 0)
		{
			CloseHandle(hMenu);
			CPrintToChat(client, "%t", "Vote_DynamicAiUnavailable");
			ShowVoteMenu(client);
			return true;
		}
		DisplayMenu(hMenu, client, 20);
		return true;
	}

	return false;
}

public int VoteMenuHandler(Handle menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char sInfo[128];
		GetMenuItem(menu, param2, sInfo, sizeof(sInfo));
		HandleVoteCategorySelected(param1, sInfo);
	}
	if (action == MenuAction_End)
	{
		CloseHandle(menu);
	}
	return 0;
}

public int ConfigsMenuHandler(Handle menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char sInfo[128];
		char sBuffer[128];
		int style;
		GetMenuItem(menu, param2, sInfo, sizeof(sInfo), style, sBuffer, sizeof(sBuffer));
		HandleVoteCommandSelected(param1, sInfo, sBuffer);
	}
	if (action == MenuAction_End)
	{
		CloseHandle(menu);
	}
	if (action == MenuAction_Cancel)
	{
		ShowVoteMenu(param1);
	}
	return 0;
}

void HandleVoteCategorySelected(int client, const char[] category)
{
	if (StrEqual(category, VOTE_LOBBY_UNRESERVE_COMMAND, false))
	{
		HandleVoteCommandSelected(client, VOTE_LOBBY_UNRESERVE_COMMAND, VOTE_LOBBY_UNRESERVE_MESSAGE);
		return;
	}

	if (!DisplayBuiltinVoteCommandMenu(client, category))
	{
		CPrintToChat(client, "%t", "Vote_NoRelatedFilesExist");
		ShowVoteMenu(client);
	}
}

bool ShouldOfferLobbyUnreserveVote()
{
	ConVar unreserveType = FindConVar("l4d2_lmm_unreserve_type");
	return unreserveType != null && unreserveType.IntValue != LOBBY_UNRESERVE_TYPE_AUTOMATIC;
}

void HandleVoteCommandSelected(int client, const char[] command, const char[] message)
{
	if (IsSpawnVoteMenuCommand(command))
	{
		FakeClientCommand(client, command);
	}
	else if (!StrEqual(command, "sm_votekick", true))
	{
		if (StartVote(client, message, command))
		{
			FakeClientCommand(client, "Vote Yes");
		}
		else
		{
			ShowVoteMenu(client);
		}
	}
	else
	{
		FakeClientCommand(client, "sm_votekick");
	}
}

void QueueRestoreDefaultVoteFile()
{
	if (g_hDefaultVoteFileTimer != null)
	{
		return;
	}

	g_hDefaultVoteFileTimer = CreateTimer(0.2, Timer_RestoreDefaultVoteFile, _, TIMER_FLAG_NO_MAPCHANGE);
}

Action Timer_RestoreDefaultVoteFile(Handle timer)
{
	g_hDefaultVoteFileTimer = null;
	RestoreDefaultVoteFileIfNoMatchMode();
	return Plugin_Stop;
}

void RestoreDefaultVoteFileIfNoMatchMode()
{
	if (IsConfoglMatchModeLoaded())
	{
		return;
	}

	RestoreDefaultVoteFile();
}

bool IsConfoglMatchModeLoaded()
{
	if (GetFeatureStatus(FeatureType_Native, "LGO_IsMatchModeLoaded") != FeatureStatus_Available)
	{
		return false;
	}

	return LGO_IsMatchModeLoaded();
}

void RestoreDefaultVoteFile()
{
	if (g_hVoteFilelocation == null)
	{
		return;
	}

	char currentFile[128];
	g_hVoteFilelocation.GetString(currentFile, sizeof(currentFile));
	if (StrEqual(currentFile, VOTE_DEFAULT_CONFIG, false))
	{
		return;
	}

	g_hVoteFilelocation.RestoreDefault();
}

bool IsSpawnVoteMenuCommand(const char[] command)
{
	return StrEqual(command, "sm_spawnvote", false)
		|| StrEqual(command, "sm_sivote", false)
		|| StrEqual(command, "sm刷特", false);
}

bool IsRestartMapVoteCommand(const char[] command)
{
	char sCommand[128];
	strcopy(sCommand, sizeof(sCommand), command);
	TrimString(sCommand);

	return StrEqual(sCommand, "sm_restartmap", false);
}

bool IsAnneWeaponVoteCommand(const char[] command)
{
	return StrContains(command, "sm_cvar ZonemodWeapon ", false) == 0;
}

bool ParseAnneWeaponVoteMode(const char[] command, int &weaponMode)
{
	if (!IsAnneWeaponVoteCommand(command))
		return false;

	char value[16];
	strcopy(value, sizeof(value), command[22]);
	TrimString(value);
	if (value[0] < '0' || value[0] > '9')
		return false;

	weaponMode = StringToInt(value);
	return weaponMode >= 0 && weaponMode <= 5;
}

bool IsHiddenAnneWeaponVoteCommand(const char[] command)
{
	int weaponMode;
	if (!ParseAnneWeaponVoteMode(command, weaponMode))
		return false;

	return !AnneAI_IsWeaponModeAvailable(weaponMode, IsSinglePlayerAnneVoteMode());
}

bool IsSinglePlayerAnneVoteMode()
{
	char mode[64];
	if (GetFeatureStatus(FeatureType_Native, "LGO_GetConfigName") == FeatureStatus_Available)
		LGO_GetConfigName(mode, sizeof(mode));
	if (mode[0] != '\0')
		return StrEqual(mode, "alone", false) || StrEqual(mode, "hunters", false);

	if (StrEqual(g_sVoteFile, "configs/singleplayermode.txt", false)
		|| StrEqual(g_sVoteFile, "configs/hunters.txt", false))
	{
		return true;
	}

	ConVar ready = FindConVar("l4d_ready_cfg_name");
	if (ready == null)
		return false;

	char tags[64];
	ready.GetString(tags, sizeof(tags));
	return StrContains(tags, "Alone", false) != -1
		|| StrContains(tags, "1vHunters", false) != -1;
}

bool IsWeaponVoteAllowed(const char[] command)
{
	if (!IsAnneWeaponVoteCommand(command))
		return true;

	int weaponMode;
	if (!ParseAnneWeaponVoteMode(command, weaponMode))
		return false;

	bool singlePlayer = IsSinglePlayerAnneVoteMode();
	if (!AnneAI_IsWeaponModeAvailable(weaponMode, singlePlayer))
		return false;
	if (weaponMode != 2 && weaponMode != 5)
		return true;
	if (singlePlayer)
		return true;

	ConVar limit = FindConVar("l4d_infected_limit");
	return limit != null && limit.IntValue >= 10;
}

bool IsDynamicAiVoteCommand(const char[] command)
{
	char name[64];
	BreakString(command, name, sizeof(name));
	return StrEqual(name, "sm_aidiff", false) || StrEqual(name, "sm_aidiff_reload", false);
}

bool IsHiddenDynamicAiTierVoteCommand(const char[] command)
{
	char name[64];
	int next = BreakString(command, name, sizeof(name));
	if (!StrEqual(name, "sm_aidiff", false) || next == -1)
		return false;

	// 26-12 起动态难度收敛为普通(2)/困难(3)/专家(4)+音理(6)四档；26-07 与 26-08 归档版本保留当时的简单(1)/极限(5)六档投票。
	if (AnneAI_IsArchivedVersion())
		return false;

	char arg[16];
	BreakString(command[next], arg, sizeof(arg));
	TrimString(arg);
	if (arg[0] < '0' || arg[0] > '9')
		return false;

	int level = StringToInt(arg);
	return level == 1 || level == 5;
}

bool IsHiddenLegacyTankVoteCommand(const char[] command)
{
	// 现行版（ai_tank3.smx）已无消耗克与狡猾克，隐藏菜单中的旧 ai_tank_2 专属投票项；归档版本按各自时代门控。
	if (AnneAI_IsArchivedVersion())
		return false;

	char name[64];
	char target[128];
	int next = BreakString(command, name, sizeof(name));
	if (next == -1)
		return false;
	if (!StrEqual(name, "sm_cvar", false) && !StrEqual(name, "exec", false))
		return false;
	BreakString(command[next], target, sizeof(target));
	return AnneAI_IsLegacyTank2VoteTarget(target);
}

bool IsAiVoteCommand(const char[] command)
{
	if (IsDynamicAiVoteCommand(command))
		return true;

	char name[64];
	char target[128];
	int next = BreakString(command, name, sizeof(name));
	if (StrContains(name, "ai_", false) == 0)
		return true;
	if (next == -1)
		return false;
	BreakString(command[next], target, sizeof(target));
	if (StrEqual(name, "sm_cvar", false))
		return StrContains(target, "ai_", false) == 0
			|| StrContains(target, "ah_ai_dynamic_", false) == 0;
	return StrEqual(name, "exec", false)
		&& (StrEqual(target, "vote/Consume_on.cfg", false)
			|| StrEqual(target, "vote/Consume_off.cfg", false)
			|| StrEqual(target, "vote/tank_bhop_on.cfg", false)
			|| StrEqual(target, "vote/tank_bhop_off.cfg", false));
}

bool IsArchivedAiVoteBlocked(const char[] command)
{
	if (!AnneAI_IsArchivedVersion() || !IsAiVoteCommand(command))
		return false;
	if (IsDynamicAiVoteCommand(command))
		return !AnneAI_IsDynamicDifficultyAvailable();

	char name[64];
	char target[128];
	int next = BreakString(command, name, sizeof(name));
	if (next == -1)
		return true;
	BreakString(command[next], target, sizeof(target));
	return !AnneAI_IsArchivedVoteSupported(target);
}

// Called while the vote KV cursor is on a category; restore it before returning.
bool IsDynamicAiVoteCategory()
{
	if (!KvGotoFirstSubKey(g_hCfgsKV, true))
		return false;
	bool dynamicOnly = true;
	char command[128];
	do {
		KvGetSectionName(g_hCfgsKV, command, sizeof(command));
		if (!IsDynamicAiVoteCommand(command))
			dynamicOnly = false;
	} while (KvGotoNextKey(g_hCfgsKV, true));
	KvGoBack(g_hCfgsKV);
	return dynamicOnly;
}

bool IsAiVoteAllowed(const char[] command, int client = 0)
{
	if (IsHiddenDynamicAiTierVoteCommand(command) || IsHiddenLegacyTankVoteCommand(command))
	{
		if (client > 0)
			CPrintToChat(client, "%t", "Vote_AiSettingsChanged");
		return false;
	}
	if (IsArchivedAiVoteBlocked(command))
	{
		if (client > 0)
			CPrintToChat(client, "%t", "Vote_ArchivedAiPreset");
		return false;
	}
	if (IsDynamicAiVoteCommand(command) && !AnneAI_IsDynamicDifficultyAvailable())
	{
		if (client > 0)
			CPrintToChat(client, "%t", "Vote_DynamicAiUnavailable");
		return false;
	}
	return true;
}

void RefreshAnneVersionHook()
{
	if (g_hAnneVersion != null)
		return;
	g_hAnneVersion = FindConVar("AnnePluginVersion");
	if (g_hAnneVersion != null)
		g_hAnneVersion.AddChangeHook(OnAnneVersionChanged);
}

void OnAnneVersionChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	g_iAnneVersionRevision++;
}

bool StartVote(int client, const char[] cfgname, const char[] command)
{
	if (!IsWeaponVoteAllowed(command) || !IsAiVoteAllowed(command, client))
		return false;

	if (L4D_HasAnySurvivorLeftSafeArea() && IsRestartMapVoteCommand(command))
	{
		CPrintToChat(client, "%t", "Vote_CannotVoteResetCurrentMap");
		return false;
	}

	if (!IsBuiltinVoteInProgress())
	{
		char sBuffer[64];
		RefreshAnneVersionHook();
		strcopy(g_sCfg, sizeof(g_sCfg), command);
		g_iVoteAnneVersionRevision = g_iAnneVersionRevision;
		g_hVote = CreateBuiltinVote(VoteActionHandler, BuiltinVoteType_Custom_YesNo, BuiltinVoteAction_Cancel | BuiltinVoteAction_VoteEnd | BuiltinVoteAction_End);
		Format(sBuffer, 64, "执行 '%s' ?", cfgname);
		SetBuiltinVoteArgument(g_hVote, sBuffer);
		SetBuiltinVoteInitiator(g_hVote, client);
		SetBuiltinVoteResultCallback(g_hVote, VoteResultHandler);
		DisplayBuiltinVoteToAllNonSpectators(g_hVote, 20);
		FakeClientCommand(client, "Vote Yes");
		CPrintToChatAll("%t", "Vote_InitiatedVote", client);
		return true;
	}
	CPrintToChat(client, "%t", "Vote_AlreadyVoteProgress");
	return false;
}

public void VoteActionHandler(Handle vote, BuiltinVoteAction action, int param1, int param2)
{
	switch (action)
	{
		case BuiltinVoteAction_End:
		{
			g_hVote = INVALID_HANDLE;
			CloseHandle(vote);
		}
		case BuiltinVoteAction_Cancel:
		{
			DisplayBuiltinVoteFail(vote, view_as<BuiltinVoteFailReason>(param1));
		}
	}
}

public void VoteResultHandler(Handle vote, int num_votes, int num_clients, const int[][] client_info, int num_items, const int[][] item_info)
{
	for (int i = 0; i< num_items; i++)
	{
		if (item_info[i][BUILTINVOTEINFO_ITEM_INDEX] == BUILTINVOTES_VOTE_YES)
		{
			if (item_info[i][BUILTINVOTEINFO_ITEM_VOTES] >= (num_votes * 0.6))
			{
				if (g_hVote == vote)
				{
					if (IsAnneWeaponVoteCommand(g_sCfg) && (!IsWeaponVoteAllowed(g_sCfg)
						|| g_iVoteAnneVersionRevision != g_iAnneVersionRevision))
					{
						DisplayBuiltinVoteFail(vote, BuiltinVoteFail_Loses);
						return;
					}
					if (!IsAiVoteAllowed(g_sCfg)
						|| (IsAiVoteCommand(g_sCfg) && g_iVoteAnneVersionRevision != g_iAnneVersionRevision))
					{
						DisplayBuiltinVoteFail(vote, BuiltinVoteFail_Loses);
						CPrintToChatAll("%t", "Vote_AiSettingsChanged");
						return;
					}
					DisplayBuiltinVotePass(vote, "文件正在加载...");
					ServerCommand("%s", g_sCfg);
					return;
				}
				if (g_hVoteKick == vote)
				{
					DisplayBuiltinVotePass(vote, "投票已完成...");
					KickClient(kickclient, "投票踢出");
					return;
				}
				if (g_hVoteBan == vote)
				{
					DisplayBuiltinVotePass(vote, "投票已完成...");
					if(g_bSourceBansSystemAvailable){
						SBPP_BanPlayer(0, banclient, 1440, "投票封禁");
					}else
					{
						BanClient(banclient,  1440, ADMFLAG_BAN, "投票封禁", "你已被当前服务器踢出，原因为投票封禁");
					}
				}
			}
		}
	}
	DisplayBuiltinVoteFail(vote, BuiltinVoteFail_Loses);
}

public Action KickRequest(int client, int args)
{
	if (client && client <= MaxClients)
	{
		CreateVotekickMenu(client);
		return Plugin_Handled;
	}
	return Plugin_Handled;
}

void CreateVotekickMenu(int client)
{
	Handle menu = CreateMenu(Menu_Voteskick, MENU_ACTIONS_DEFAULT);
	char name[126];
	char info[128];
	char playerid[128];
	SetMenuTitle(menu, "选择踢出玩家");
	int i = 1;
	while (i <= MaxClients)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
		{
			Format(playerid, sizeof(playerid), "%i", GetClientUserId(i));
			if (GetClientName(i, name, sizeof(name)))
			{
				Format(info, sizeof(info), "%s", name);
				AddMenuItem(menu, playerid, info, ITEMDRAW_DEFAULT);
			}
		}
		i++;
	}
	DisplayMenu(menu, client, 30);
}

public int Menu_Voteskick(Handle menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char name[128];
		GetMenuItem(menu, param2, name, sizeof(name));
		kickclient = GetClientOfUserId(StringToInt(name));
		CPrintToChatAll("%t", "Vote_InitiatesVoteKick", param1, kickclient);
		if (DisplayVoteKickMenu(param1))
		{
			FakeClientCommand(param1, "Vote Yes");
		}
	}
	return 0;
}

public bool DisplayVoteKickMenu(int client)
{
	if (!IsBuiltinVoteInProgress())
	{
		char sBuffer[128];
		g_hVoteKick = CreateBuiltinVote(VoteActionHandler, BuiltinVoteType_Custom_YesNo, BuiltinVoteAction_Cancel | BuiltinVoteAction_VoteEnd | BuiltinVoteAction_End);
		Format(sBuffer, 128, "踢出 '%N' ?", kickclient);
		SetBuiltinVoteArgument(g_hVoteKick, sBuffer);
		SetBuiltinVoteInitiator(g_hVoteKick, client);
		SetBuiltinVoteResultCallback(g_hVoteKick, VoteResultHandler);
		DisplayBuiltinVoteToAllNonSpectators(g_hVoteKick, 20);
		FakeClientCommand(client, "Vote Yes");
		CPrintToChatAll("%t", "Vote_InitiatedVote", client);
		return true;
	}
	CPrintToChat(client, "%t", "Vote_AlreadyVoteProgress");
	return false;
}

public Action BanRequest(int client, int args)
{
	if(g_bl4dstatsSystemAvailable){
		if(l4dstats_GetClientScore(client) < 100000){
			CPrintToChat(client, "%t", "Vote_NotPreventBanMisusedRequires");
			return Plugin_Handled;
		}else{
			CPrintToChat(client, "%t", "Vote_UsePowerCautionAbuseBans");
		}
	}
	if (client && client <= MaxClients)
	{
		CreateVoteBanMenu(client);
		return Plugin_Handled;
	}
	return Plugin_Handled;
}

void CreateVoteBanMenu(int client)
{
	Handle menu = CreateMenu(Menu_VotesBan, MENU_ACTIONS_DEFAULT);
	char name[126];
	char info[128];
	char playerid[128];
	SetMenuTitle(menu, "选择封禁玩家");
	int i = 1;
	while (i <= MaxClients)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
		{
			Format(playerid, sizeof(playerid), "%i", GetClientUserId(i));
			if (GetClientName(i, name, sizeof(name)))
			{
				Format(info, sizeof(info), "%s", name);
				AddMenuItem(menu, playerid, info, ITEMDRAW_DEFAULT);
			}
		}
		i++;
	}
	DisplayMenu(menu, client, 30);
}

public int Menu_VotesBan(Handle menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char name[128];
		GetMenuItem(menu, param2, name, sizeof(name));
			banclient = GetClientOfUserId(StringToInt(name));
			CPrintToChatAll("%t", "Vote_InitiatesVoteBanOneDay", param1, banclient);
			if (DisplayVoteBanMenu(param1))
		{
			FakeClientCommand(param1, "Vote Yes");
		}
	}
	return 0;
}

public bool DisplayVoteBanMenu(int client)
{
	if (!IsBuiltinVoteInProgress())
	{
		int iNumPlayers;
		int iPlayers[MAXPLAYERS];
		int i = 1;
		while (i <= MaxClients)
		{
			if(IsClientInGame(i) && !IsFakeClient(i))
			{
				iNumPlayers++;
				iPlayers[iNumPlayers] = i;
			}
			i++;
		}
		char sBuffer[128];
		g_hVoteBan = CreateBuiltinVote(VoteActionHandler, BuiltinVoteType_Custom_YesNo, BuiltinVoteAction_Cancel | BuiltinVoteAction_VoteEnd | BuiltinVoteAction_End);
		Format(sBuffer, 128, "封禁 '%N' 一天?", banclient);
		SetBuiltinVoteArgument(g_hVoteBan, sBuffer);
		SetBuiltinVoteInitiator(g_hVoteBan, client);
		SetBuiltinVoteResultCallback(g_hVoteBan, VoteResultHandler);
		DisplayBuiltinVoteToAll(g_hVoteBan, 20);
		FakeClientCommand(client, "Vote Yes");
		CPrintToChatAll("%t", "Vote_InitiatedVote", client);
		return true;
	}
	CPrintToChat(client, "%t", "Vote_AlreadyVoteProgress");
	return false;
}
