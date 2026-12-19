/*
	SourcePawn is Copyright (C) 2006-2008 AlliedModders LLC.  All rights reserved.
	SourceMod is Copyright (C) 2006-2008 AlliedModders LLC.  All rights reserved.
	Pawn and SMALL are Copyright (C) 1997-2008 ITB CompuPhase.
	Source is Copyright (C) Valve Corporation.
	All trademarks are property of their respective owners.

	This program is free software: you can redistribute it and/or modify it
	under the terms of the GNU General Public License as published by the
	Free Software Foundation, either version 3 of the License, or (at your
	option) any later version.

	This program is distributed in the hope that it will be useful, but
	WITHOUT ANY WARRANTY; without even the implied warranty of
	MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
	General Public License for more details.

	You should have received a copy of the GNU General Public License along
	with this program. If not, see <http://www.gnu.org/licenses/>.
*/

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <colors>
#include <left4dhooks>
#undef REQUIRE_PLUGIN
#include <veterans>
#include <updater>
#include <infected_control>
#include <SteamWorks>
#include <confogl>
#include <adminmenu>
#include <rpg>
#include <l4d_hats>
#include <anne_survivor_pref>
#include <basecomm>
#include <sourcecomms>

#define IsValidClient(%1)		(1 <= %1 <= MaxClients && IsClientInGame(%1))
#define IsValidAliveClient(%1)	(1 <= %1 <= MaxClients && IsClientInGame(%1) && IsPlayerAlive(%1))
#define DONATE_CONFIG_FILE "configs/anne_donate.cfg"
#define DONATE_MAX_OPTIONS 16
#define DONATE_HINT_INTERVAL 4.0
#define DONATE_CHAT_REMIND_TICKS 15
#define DONATE_HTTP_TIMEOUT_MS 30000
#define JOIN_MOTD_DELAY 4.0
#define ANNE_INFECTED_ENFORCE_INTERVAL 10.0
#define STEAM_AUTH_NOTIFY_COOLDOWN 3.0
#define TEAM_SPECTATOR 1
#define TEAM_SURVIVOR_ID 2
#define TEAM_INFECTED 3
#define OBS_MODE_IN_EYE 4
#define OBS_MODE_CHASE 5
#define ZC_TANK 8

public Plugin myinfo =
{
	name = "simple join",
	author = "东",
	description = "A plugin designed CompetitiveWithAnne package change player team.",
	version = "1.9.5",
	url = "https://github.com/fantasylidong/CompetitiveWithAnne"
};
#define AUTOUPDATE_URL_LENGTH 256
#define UPDATE_URL_PUBLIC "http://anne.trygek.com/plugin_update/Anne_Updater_NoDatabase.txt"
#define UPDATE_URL_PRIVATE "http://anne.trygek.com/plugin_update/private/Anne_Updater_Private.txt"
#define AUTOUPDATE_NO_DATABASE 1
#define AUTOUPDATE_DATABASE 2
#define AUTOUPDATE_RESTORE_FILE "data/join_autoupdate.restore"
#define CORE_RELOAD_PENDING_FILE "data/join_core_reload.pending"
#define INFECTED_CONTROL_PLUGIN "optional/AnneHappy/infected_control.smx"

bool  
	g_bUpdateSystemAvailable = false, 
	g_bGroupSystemAvailable = false,
	g_bInfectedControlAvailable = false,
	g_bAutoUpdaterRegistered = false,
	g_bAutoUpdaterInitialCheckRequested = false,
	g_bDonateHttpPending[MAXPLAYERS + 1] = { false };

char
	g_sDonateAmount[MAXPLAYERS + 1][16],
	g_sDonateMethod[MAXPLAYERS + 1][16],
	g_sDonateNote[MAXPLAYERS + 1][128],
	g_sDonateOptionAmount[DONATE_MAX_OPTIONS][16],
	g_sDonateOptionDisplay[DONATE_MAX_OPTIONS][64],
	g_sAutoUpdaterUrl[AUTOUPDATE_URL_LENGTH];

Handle
	g_hAwayTimer[MAXPLAYERS + 1],
	g_hDonateRemindTimer[MAXPLAYERS + 1],
	g_hSteamAuthTimer[MAXPLAYERS + 1];

StringMap
	g_hSteamAuthAllowedCommands = null;

enum SteamAuthBlockNotice
{
	SteamAuthNotice_Pending = 0,
	SteamAuthNotice_Command,
	SteamAuthNotice_Chat
};

bool
	g_bSteamAuthBlockNotified[MAXPLAYERS + 1] = { false },
	g_bSteamAuthVoiceMuted[MAXPLAYERS + 1] = { false };

float
	g_fSteamAuthNotifyAt[MAXPLAYERS + 1] = { 0.0 },
	g_fSteamAuthWatchStart[MAXPLAYERS + 1] = { 0.0 };

int
	g_iSteamAuthVerifiedUserId[MAXPLAYERS + 1] = { 0 },
	g_iAdminJoinAnnouncedUserId[MAXPLAYERS + 1] = { 0 },
	g_iDonateOptionCount = 0,
	g_iDonateRemindTicks[MAXPLAYERS + 1] = { 0 };

ConVar
	hCvarMotdTitle,
	hCvarMotdUrl,
	hCvarMotdLanguageRedirect,
	hCvarMotdUrlEn,
	hCvarMotdUrlChi,
	hCvarMotdUrlZho,
	hCvarMotdUrlJp,
	hCvarMotdUrlKo,
	hCvarNewPlayerGuideUrl,
	hCvarEnableAutoupdate,
	hCvarAutoupdatePublicUrl,
	hCvarAutoupdatePrivateUrl,
	hCvarEnableInf,
	hCvarTraitorEnable,
	hCvarKickFamilyAccount,
	hCvarIPUrl,
	hCvarDonateUrl,
	hCvarRequireSteamAuth,
	hCvarSteamAuthTimeout,
	hCvarSteamAuthBlockCommands,
	hCvarSteamAuthBlockChat,
	hCvarSteamAuthBlockVoice,
	hCvarAllTalk;

#include "join_character_select.inc"

public void OnPluginStart()
{
	LoadTranslations("join.phrases");
	InitSurvivorModelSelection();
	InitSteamAuthAllowedCommands();
	hCvarEnableInf = CreateConVar("join_enable_inf", "1", "是否可以开启加入特感", _, true, 0.0, true, 1.0);
	hCvarRequireSteamAuth = CreateConVar("join_require_steam_auth", "1", "SteamID 通过 Steam 验证前禁止加入生还者或特感队伍（只能旁观）", _, true, 0.0, true, 1.0);
	hCvarSteamAuthTimeout = CreateConVar("join_steam_auth_timeout", "180", "进入游戏后多少秒仍未通过 Steam 验证就踢出并提示重连（不含读图加载时间）；0 = 只拦截不踢。服务器自身连不上 Steam 时不踢", _, true, 0.0, true, 1800.0);
	hCvarSteamAuthBlockCommands = CreateConVar("join_steam_auth_block_commands", "1", "SteamID 通过 Steam 验证前禁止除旁观和引擎必需命令外的所有命令", _, true, 0.0, true, 1.0);
	hCvarSteamAuthBlockChat = CreateConVar("join_steam_auth_block_chat", "1", "SteamID 通过 Steam 验证前禁止普通聊天", _, true, 0.0, true, 1.0);
	hCvarSteamAuthBlockVoice = CreateConVar("join_steam_auth_block_voice", "1", "SteamID 通过 Steam 验证前临时禁用语音发言", _, true, 0.0, true, 1.0);
	hCvarRequireSteamAuth.AddChangeHook(OnSteamAuthSettingChanged);
	hCvarSteamAuthBlockVoice.AddChangeHook(OnSteamAuthSettingChanged);
	hCvarAllTalk = FindConVar("sv_alltalk");
	if(hCvarAllTalk != null)
		hCvarAllTalk.AddChangeHook(OnAllTalkChangedForSteamAuth);
	hCvarKickFamilyAccount = CreateConVar("join_enable_kickfamilyaccount", "1", "是否开启踢出家庭共享账户", _, true, 0.0, true, 1.0);
	hCvarEnableAutoupdate = CreateConVar("join_autoupdate", "0", "AnneHappy自动更新：0关闭，1无数据库插件，2含数据库插件（白名单服务器额外含隐藏插件）", _, true, 0.0, true, 2.0);
	hCvarAutoupdatePublicUrl = CreateConVar("join_autoupdate_public_url", UPDATE_URL_PUBLIC, "join_autoupdate为1时使用的无数据库更新清单URL");
	hCvarAutoupdatePrivateUrl = CreateConVar("join_autoupdate_private_url", UPDATE_URL_PRIVATE, "join_autoupdate为2时使用的数据库更新清单URL，白名单服务器额外包含隐藏插件");
	hCvarMotdTitle = CreateConVar("sm_cfgmotd_title", "AnneHappy电信服");
	hCvarMotdUrl = CreateConVar("sm_cfgmotd_url", "http://anne.trygek.com/l4d2/");  // 主页以后更换为数据库控制
	hCvarMotdLanguageRedirect = CreateConVar("sm_cfgmotd_language_redirect", "1", "是否根据客户端语言为!web/MOTD添加lang参数或使用语言专用URL", _, true, 0.0, true, 1.0);
	hCvarMotdUrlEn = CreateConVar("sm_cfgmotd_url_en", "", "英语客户端专用MOTD URL，留空则使用sm_cfgmotd_url并追加lang参数");
	hCvarMotdUrlChi = CreateConVar("sm_cfgmotd_url_chi", "", "简体中文客户端专用MOTD URL，留空则使用sm_cfgmotd_url并追加lang参数");
	hCvarMotdUrlZho = CreateConVar("sm_cfgmotd_url_zho", "", "繁体中文客户端专用MOTD URL，留空则使用sm_cfgmotd_url并追加lang参数");
	hCvarMotdUrlJp = CreateConVar("sm_cfgmotd_url_jp", "", "日语客户端专用MOTD URL，留空则使用sm_cfgmotd_url并追加lang参数");
	hCvarMotdUrlKo = CreateConVar("sm_cfgmotd_url_ko", "", "韩语客户端专用MOTD URL，留空则使用sm_cfgmotd_url并追加lang参数");
	hCvarNewPlayerGuideUrl = CreateConVar("sm_new_player_guide_url", "http://anne.trygek.com/l4d2/guide", "新玩家进服自动打开的玩法指南URL，留空则使用sm_cfgmotd_url");
	hCvarIPUrl = CreateConVar("sm_cfgip_url", "http://anne.trygek.com/ip.php");	// 服务器ip页面，以后更换为数据库控制
	hCvarDonateUrl = CreateConVar("sm_donate_url", "http://anne.trygek.com/sponsor/l4d2.php"); //赞助页面
	hCvarEnableAutoupdate.AddChangeHook(UpdateStatuChange);
	hCvarAutoupdatePublicUrl.AddChangeHook(UpdateStatuChange);
	hCvarAutoupdatePrivateUrl.AddChangeHook(UpdateStatuChange);
	RestorePendingAutoUpdateMode();
	// 全局前置拦截未验证 SteamID 玩家的非白名单指令与聊天，确保早于所有业务命令生效。
	AddCommandListener(Command_SteamAuthGuard, "");
	RegConsoleCmd("sm_away", AFKTurnClientToSpe);
	RegConsoleCmd("sm_afk", AFKTurnClientToSpe);
	RegConsoleCmd("sm_spec", AFKTurnClientToSpe);
	RegConsoleCmd("sm_s", AFKTurnClientToSpe);
	RegAdminCmd("sm_swapchar", Command_SwapCharacter, ADMFLAG_GENERIC, "Open the survivor character swap menu");
	RegConsoleCmd("sm_c", Command_SwapCharacterAlias, "Open the admin survivor character menu");
	AddCommandListener(Listen_SwapCharacterAlias, "sm_c");
	RegConsoleCmd("sm_joininfected", TurnClientToInfected);
	RegConsoleCmd("sm_team3", TurnClientToInfected);
	RegConsoleCmd("sm_inf", TurnClientToInfected);
	RegConsoleCmd("sm_infected", TurnClientToInfected);
	RegConsoleCmd("sm_zombie", TurnClientToInfected);
	RegConsoleCmd("sm_join", TurnClientToSurvivors);
	RegConsoleCmd("sm_jg", TurnClientToSurvivors);
	RegConsoleCmd("sm_team2", TurnClientToSurvivors);
	RegConsoleCmd("sm_joingame", TurnClientToSurvivors);
	RegConsoleCmd("sm_survivor", TurnClientToSurvivors);
	RegConsoleCmd("sm_donate", DonateServer);
	RegConsoleCmd("sm_wc", FinishDonatePayment);
	RegConsoleCmd("sm_wanchen", FinishDonatePayment);
	RegConsoleCmd("sm_finish", FinishDonatePayment);
	RegConsoleCmd("sm_wccancel", CancelDonatePayment);
	RegAdminCmd("sm_donate_reload", ReloadDonateConfig, ADMFLAG_CONFIG, "Reload donate amount config");

	AddCommandListener(Command_Setinfo, "jointeam");
	AddCommandListener(Command_Setinfo1, "chooseteam");
	RegConsoleCmd("sm_ip", ShowAnneServerIP);
	RegConsoleCmd("sm_web", ShowAnneServerWeb);
	RegAdminCmd("sm_restartmap", RestartMap, ADMFLAG_ROOT, "restarts map");
	HookEvent("player_disconnect", PlayerDisconnect_Event, EventHookMode_Pre);
	HookEvent("player_team", Event_PlayerTeam);
	HookEvent("finale_win", Event_RoundEndReloadUpdatedPlugins, EventHookMode_PostNoCopy);
	HookEvent("mission_lost", Event_RoundEndReloadUpdatedPlugins, EventHookMode_PostNoCopy);
	HookEvent("map_transition", Event_RoundEndReloadUpdatedPlugins, EventHookMode_PostNoCopy);
	HookEvent("round_end", Event_RoundEndReloadUpdatedPlugins, EventHookMode_PostNoCopy);
	CreateTimer(ANNE_INFECTED_ENFORCE_INTERVAL, Timer_EnforceAnneInfectedTeam, _, TIMER_REPEAT);
	LoadDonateConfig();
	PrimeSteamAuthStateForOnlineClients();
}

public void OnPluginEnd()
{
	for(int client = 1; client <= MaxClients; client++)
	{
		if(g_bSteamAuthVoiceMuted[client])
		{
			g_bSteamAuthVoiceMuted[client] = false;
			if(IsValidClient(client) && !IsFakeClient(client))
				ReleaseSteamAuthVoiceMute(client);
		}
	}
	delete g_hSteamAuthAllowedCommands;
}

public void UpdateStatuChange(ConVar convar, const char[] oldValue, const char[] newValue)
{
	RefreshAutoUpdater(true);
}

void RefreshAutoUpdater(bool requestInitialCheck = false)
{
	if (!g_bUpdateSystemAvailable)
	{
		return;
	}

	char updateUrl[AUTOUPDATE_URL_LENGTH];
	if (!GetAutoUpdateUrl(updateUrl, sizeof(updateUrl)))
	{
		if (g_bAutoUpdaterRegistered)
		{
			Updater_RemovePlugin();
			g_bAutoUpdaterRegistered = false;
		}
		g_bAutoUpdaterInitialCheckRequested = false;
		g_sAutoUpdaterUrl[0] = '\0';
		return;
	}

	if (!g_bAutoUpdaterRegistered || !StrEqual(g_sAutoUpdaterUrl, updateUrl))
	{
		if (g_bAutoUpdaterRegistered)
		{
			Updater_RemovePlugin();
		}

		Updater_AddPlugin(updateUrl);
		strcopy(g_sAutoUpdaterUrl, sizeof(g_sAutoUpdaterUrl), updateUrl);
		g_bAutoUpdaterRegistered = true;
		g_bAutoUpdaterInitialCheckRequested = false;
	}

	if (requestInitialCheck && !g_bAutoUpdaterInitialCheckRequested && Updater_ForceUpdate())
	{
		g_bAutoUpdaterInitialCheckRequested = true;
	}
}

bool GetAutoUpdateUrl(char[] updateUrl, int maxLength)
{
	updateUrl[0] = '\0';

	switch (hCvarEnableAutoupdate.IntValue)
	{
		case AUTOUPDATE_NO_DATABASE:
		{
			hCvarAutoupdatePublicUrl.GetString(updateUrl, maxLength);
		}
		case AUTOUPDATE_DATABASE:
		{
			hCvarAutoupdatePrivateUrl.GetString(updateUrl, maxLength);
		}
		default:
		{
			return false;
		}
	}

	TrimString(updateUrl);
	return updateUrl[0] != '\0';
}

public void OnAllPluginsLoaded(){
	g_bGroupSystemAvailable = LibraryExists("veterans");
	g_bUpdateSystemAvailable = LibraryExists("updater");
	g_bInfectedControlAvailable = LibraryExists("infected_control");
	RefreshTraitorEnableConVar();
	RefreshAutoUpdater(true);
}
public void OnLibraryAdded(const char[] name)
{
    if ( StrEqual(name, "veterans") ) { g_bGroupSystemAvailable = true; }
	else if(StrEqual(name, "updater")) { g_bUpdateSystemAvailable = true; RefreshAutoUpdater(true); }
	else if(StrEqual(name, "infected_control"))
	{
		g_bInfectedControlAvailable = true;
		RefreshTraitorEnableConVar();
	}
	else if(StrEqual(name, "All_round_survivor_identity_select"))
	{
		UpdateSurvivorModelAdminMenu();
	}
}
public void OnLibraryRemoved(const char[] name)
{
    if ( StrEqual(name, "veterans") ) { g_bGroupSystemAvailable = false; }
	else if (StrEqual(name, "updater"))
	{
		g_bUpdateSystemAvailable = false;
		g_bAutoUpdaterRegistered = false;
		g_bAutoUpdaterInitialCheckRequested = false;
		g_sAutoUpdaterUrl[0] = '\0';
	}
	else if (StrEqual(name, "infected_control"))
	{
		g_bInfectedControlAvailable = false;
		hCvarTraitorEnable = null;
	}
	else if (StrEqual(name, "adminmenu"))
	{
		g_ModelAdminMenu = null;
		g_ModelAdminItem = INVALID_TOPMENUOBJECT;
	}
	else if (StrEqual(name, "All_round_survivor_identity_select"))
	{
		UpdateSurvivorModelAdminMenu();
	}
}

public void Updater_OnLoaded()
{
	g_bUpdateSystemAvailable = true;
	RefreshAutoUpdater(true);
}

public void Updater_OnPluginUpdated()
{
	int autoUpdateMode = hCvarEnableAutoupdate.IntValue;
	if (!SavePendingAutoUpdateMode(autoUpdateMode))
	{
		LogError("Unable to persist join_autoupdate=%d; skipping hot reload.", autoUpdateMode);
		return;
	}
	if (!SavePendingCoreReload())
		LogError("Unable to schedule infected_control reload for the next round.");

	bool shouldRelock = LibraryExists("confogl")
		&& GetFeatureStatus(FeatureType_Native, "LGO_IsMatchModeLoaded") == FeatureStatus_Available
		&& LGO_IsMatchModeLoaded();

	if (shouldRelock)
	{
		ServerCommand("sm plugins load_unlock");
	}

	Updater_ReloadPlugin();

	if (shouldRelock)
	{
		ServerCommand("sm plugins load_lock");
	}
}

bool SavePendingCoreReload()
{
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), CORE_RELOAD_PENDING_FILE);

	File file = OpenFile(path, "w");
	if (file == null)
		return false;

	file.WriteLine("1");
	delete file;
	return true;
}

bool ConsumePendingCoreReload()
{
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), CORE_RELOAD_PENDING_FILE);
	if (!FileExists(path))
		return false;

	DeleteFile(path);
	return true;
}

public void Event_RoundEndReloadUpdatedPlugins(Event event, const char[] name, bool dontBroadcast)
{
	if (!ConsumePendingCoreReload() || !IsCurrentInfectedControlRunning())
		return;

	bool shouldRelock = LibraryExists("confogl")
		&& GetFeatureStatus(FeatureType_Native, "LGO_IsMatchModeLoaded") == FeatureStatus_Available
		&& LGO_IsMatchModeLoaded();

	if (shouldRelock)
		ServerCommand("sm plugins load_unlock");
	ServerCommand("sm plugins reload %s", INFECTED_CONTROL_PLUGIN);
	if (shouldRelock)
		ServerCommand("sm plugins load_lock");
}

bool IsCurrentInfectedControlRunning()
{
	Handle plugin = FindPluginByFile(INFECTED_CONTROL_PLUGIN);
	return plugin != INVALID_HANDLE && GetPluginStatus(plugin) == Plugin_Running;
}

bool SavePendingAutoUpdateMode(int mode)
{
	if (mode < AUTOUPDATE_NO_DATABASE || mode > AUTOUPDATE_DATABASE)
	{
		return false;
	}

	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), AUTOUPDATE_RESTORE_FILE);

	File file = OpenFile(path, "w");
	if (file == null)
	{
		return false;
	}

	file.WriteLine("%d", mode);
	delete file;
	return true;
}

bool RestorePendingAutoUpdateMode()
{
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), AUTOUPDATE_RESTORE_FILE);
	if (!FileExists(path))
	{
		return false;
	}

	char value[16];
	File file = OpenFile(path, "r");
	if (file == null || !file.ReadLine(value, sizeof(value)))
	{
		delete file;
		DeleteFile(path);
		LogError("Unable to restore join_autoupdate after hot reload.");
		return false;
	}

	delete file;
	DeleteFile(path);

	int mode = StringToInt(value);
	if (mode < AUTOUPDATE_NO_DATABASE || mode > AUTOUPDATE_DATABASE)
	{
		LogError("Invalid pending join_autoupdate value: %d", mode);
		return false;
	}

	hCvarEnableAutoupdate.SetInt(mode);
	return true;
}

public void SteamWorks_OnValidateClient(int ownerauthid, int authid)
{
	if (ownerauthid > 0 && ownerauthid != authid && hCvarKickFamilyAccount.BoolValue)
	{
		char SteamID[32];
		Format(SteamID, 32, "STEAM_1:%d:%d", (authid & 1), (authid >> 1));
		int client = GetIndexBySteamID(SteamID);
		if (client != -1)
		{
			KickClient(client, "家庭共享账户无法进入本服务器组");
		}
	}
}

int GetIndexBySteamID(const char[] SteamID)
{
	char AuthStringToCompareWith[32];
	for (int i = 1; i <= MaxClients; i++)
	{ 
		if (IsClientConnected(i) && GetClientAuthId(i, AuthId_Steam2, AuthStringToCompareWith, sizeof(AuthStringToCompareWith)) && StrEqual(AuthStringToCompareWith, SteamID))
		{
			return i;
		}
	}
	return -1;
}

public Action RestartMap(int client,int args)
{
	CrashMap();
	return Plugin_Handled;
}

stock void CrashMap()
{
	char mapname[64];
	GetCurrentMap(mapname, sizeof(mapname));
	ServerCommand("changelevel %s", mapname);
}

//玩家加入游戏
public void OnClientConnected(int client)
{
	if(!IsFakeClient(client))
	{
		CPrintToChatAll("%t", "Join_CrawlingServer", client);
	}
}

// 连接时还拿不到 SteamID，管理员身份要到这里（Steam 验证和管理员读取都完成后）才能确认。
// 只有 c（ServerGuest 组或同级的 "10:c"）不算管理员，不提示。
public void OnClientPostAdminCheck(int client)
{
	if(IsFakeClient(client))
		return;

	int userId = GetClientUserId(client);
	if(g_iAdminJoinAnnouncedUserId[client] == userId)
		return;

	AdminId admin = GetUserAdmin(client);
	if(admin != INVALID_ADMIN_ID && (GetAdminFlags(admin, Access_Effective) & ~ADMFLAG_KICK) != 0)
	{
		g_iAdminJoinAnnouncedUserId[client] = userId;
		CPrintToChatAll("%t", "Join_AdminJoinedGame", client);
	}
}

public Action PlayerDisconnect_Event(Handle event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(GetEventInt(event,"userid"));

    if (!(1 <= client <= MaxClients))
        return Plugin_Handled;

    if (!IsClientInGame(client))
        return Plugin_Handled;

    if (IsFakeClient(client))
        return Plugin_Handled;

    char reason[64], phrase[64], message[128];
    GetEventString(event, "reason", reason, sizeof(reason));

    if(StrContains(reason, "connection rejected", false) != -1)
    {
        phrase = "Join_ReasonConnectionRejected";
    }
    else if(StrContains(reason, "timed out", false) != -1)
    {
        phrase = "Join_ReasonTimedOut";
    }
    else if(StrContains(reason, "by console", false) != -1)
    {
        phrase = "Join_ReasonKickedByConsole";
    }
    else if(StrContains(reason, "by user", false) != -1)
    {
        phrase = "Join_ReasonDisconnectByUser";
    }
    else if(StrContains(reason, "ping is too high", false) != -1)
    {
        phrase = "Join_ReasonPingTooHigh";
    }
    else if(StrContains(reason, "No Steam logon", false) != -1)
    {
        phrase = "Join_ReasonNoSteamLogon";
    }
    else if(StrContains(reason, "Steam account is being used in another", false) != -1)
    {
        phrase = "Join_ReasonSteamAccountInUse";
    }
    else if(StrContains(reason, "Steam Connection lost", false) != -1)
    {
        phrase = "Join_ReasonSteamConnectionLost";
    }
    else if(StrContains(reason, "This Steam account does not own this game", false) != -1)
    {
        phrase = "Join_ReasonGameNotOwned";
    }
    else if(StrContains(reason, "Validation Rejected", false) != -1)
    {
        phrase = "Join_ReasonValidationRejected";
    }
    else if(StrContains(reason, "Certificate Length", false) != -1)
    {
        phrase = "Join_ReasonCertificateLength";
    }
    else if(StrContains(reason, "Pure server", false) != -1)
    {
        phrase = "Join_ReasonPureServer";
    }
    else
    {
        phrase[0] = '\0';
    }

    // 断线原因需要按每个玩家的语言翻译，所以不能用 CPrintToChatAll 统一格式化
    for(int i = 1; i <= MaxClients; i++)
    {
        if(!IsClientInGame(i) || IsFakeClient(i))
            continue;

        if(phrase[0] != '\0')
            FormatEx(message, sizeof(message), "%T", phrase, i);
        else
            strcopy(message, sizeof(message), reason);

        CPrintToChat(i, "%t", "Join_LeftGameReason", client, message);
    }

    return Plugin_Handled;
} 

public Action Event_PlayerTeam(Handle event, const char[] name, bool dontBroadcast)
{
	int client = GetEventInt(event, "userid");
	int target = GetClientOfUserId(client);
	int team = GetEventInt(event, "team");
	bool disconnect = GetEventBool(event, "disconnect");
	if(IsValidPlayer(target) && GetEventInt(event, "oldteam") != team)
		CancelAwayTimer(target);

	// 兜底：引擎自动分队、其他插件直接 ChangeClientTeam 都会走到这里。
	if(!disconnect && IsSteamAuthBlocked(target))
	{
		// SpecListener 会在 player_team(旁观) 里覆写 ListeningFlags，下一帧补回 VOICE_MUTED。
		RequestFrame(Frame_SyncSteamAuthVoiceMute, GetClientUserId(target));
		if(team == TEAM_SURVIVOR_ID || team == TEAM_INFECTED)
		{
			CreateTimer(0.1, Timer_EnforceSteamAuthTeam, GetClientUserId(target), TIMER_FLAG_NO_MAPCHANGE);
			return Plugin_Continue;
		}
	}

	if (IsValidPlayer(target) && !disconnect && team == TEAM_SURVIVOR_ID && !IsFakeClient(target))
	{
		OnJoinSurvivorTeamEntered(target);
	}

	if (IsValidPlayer(target) && !disconnect && team == TEAM_INFECTED && ShouldRestrictInfectedTeam())
	{
		if(IsFakeClient(target))
			return Plugin_Handled;

		if(!IsProtectedInfectedControlTraitor(target))
			MoveClientToSpectator(target, true, true);

		// Keep a short fallback in case the engine rejects a team change while
		// it is still finishing the automatic versus-team assignment.
		CreateTimer(0.1, Timer_CheckDetay2, GetClientUserId(target), TIMER_FLAG_NO_MAPCHANGE);
	}
	//CreateTimer(0.1, Timer_MobChange, 0, TIMER_FLAG_NO_MAPCHANGE);
	return Plugin_Continue;
}

public Action Timer_CheckDetay2(Handle Timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if(client <= 0)
		return Plugin_Stop;

	if(IsProtectedInfectedControlTraitor(client))
		return Plugin_Stop;

	if(IsValidPlayerInTeam(client, TEAM_INFECTED))
		MoveClientToSpectator(client, true, true);
	return Plugin_Stop;
}

public Action Timer_MoveClientToSpectator(Handle Timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if(client <= 0)
		return Plugin_Stop;

	g_hAwayTimer[client] = null;
	if(!IsValidClient(client))
		return Plugin_Stop;

	if(IsPinned(client))
	{
		CPrintToChat(client, "%t", "Join_AwayPinned");
		return Plugin_Stop;
	}

	if(IsGettingUp(client))
	{
		CPrintToChat(client, "%t", "Join_AwayGettingUp");
		return Plugin_Stop;
	}

	MoveClientToSpectator(client, false, IsAnneManagedMode());
	return Plugin_Stop;
}

bool CancelAwayTimer(int client)
{
	if(g_hAwayTimer[client] == null)
		return false;

	delete g_hAwayTimer[client];
	g_hAwayTimer[client] = null;
	return true;
}

public void OnMapEnd()
{
	g_bMapStarted = false;
	g_hJoinPrefBatch = null;
	for(int client = 1; client <= MaxClients; client++)
	{
		CancelAwayTimer(client);
		// TIMER_FLAG_NO_MAPCHANGE 会在换图时销毁计时器，这里只清句柄。
		g_hSteamAuthTimer[client] = null;
		g_bSteamAuthVoiceMuted[client] = false;
		g_fSteamAuthNotifyAt[client] = 0.0;
		g_fSteamAuthWatchStart[client] = 0.0;
	}
}

// ---------------------------------------------------------------------------
// SteamID 未验证的玩家只能旁观，并默认禁用非必需指令、聊天与语音
// ---------------------------------------------------------------------------

void InitSteamAuthAllowedCommands()
{
	delete g_hSteamAuthAllowedCommands;
	g_hSteamAuthAllowedCommands = new StringMap();

	// 仅保留旁观操控与客户端连接/界面必需的引擎命令，其余全部默认拦截。
	// jointeam（仅限 1/spectator）、joingame 与 say/say_team 在拦截器里单独处理。
	static const char allowedCommands[][] =
	{
		"spec_next",
		"spec_prev",
		"spec_mode",
		"spec_player",
		"spec_goto",
		"spec_lerpto",
		"spec_autodirector",
		"spec_menu",
		"joinspectator",
		"vmodenable",
		"vban",
		"closed_htmlpage",
		"menuopen",
		"menuclosed",
		"menuselect",
		"disconnect",
		"retry",
		"+lookatweapon",
		"-lookatweapon",
		"snd_setsoundparam"
	};

	for(int i = 0; i < sizeof(allowedCommands); i++)
	{
		g_hSteamAuthAllowedCommands.SetValue(allowedCommands[i], 1);
	}
}

void PrimeSteamAuthStateForOnlineClients()
{
	for(int client = 1; client <= MaxClients; client++)
	{
		if(!IsClientConnected(client) || IsFakeClient(client))
			continue;

		if(HasValidSteamAuth(client))
		{
			g_iSteamAuthVerifiedUserId[client] = GetClientUserId(client);
			continue;
		}

		if(IsClientInGame(client))
		{
			StartSteamAuthWatch(client);
			int team = GetClientTeam(client);
			if(IsSteamAuthBlocked(client) && (team == TEAM_SURVIVOR_ID || team == TEAM_INFECTED))
				CreateTimer(0.1, Timer_EnforceSteamAuthTeam, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
		}
	}
}

public void OnSteamAuthSettingChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	for(int client = 1; client <= MaxClients; client++)
	{
		if(!IsClientConnected(client) || IsFakeClient(client))
			continue;

		if(!hCvarRequireSteamAuth.BoolValue)
		{
			StopSteamAuthWatch(client);
			SyncSteamAuthVoiceMute(client);
			continue;
		}

		if(IsSteamAuthBlocked(client))
		{
			if(IsClientInGame(client))
			{
				if(g_hSteamAuthTimer[client] == null)
					StartSteamAuthWatch(client);
				else
					SyncSteamAuthVoiceMute(client);

				int team = GetClientTeam(client);
				if(team == TEAM_SURVIVOR_ID || team == TEAM_INFECTED)
					CreateTimer(0.1, Timer_EnforceSteamAuthTeam, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
			}
		}
		else
		{
			SyncSteamAuthVoiceMute(client);
		}
	}
}

public void OnAllTalkChangedForSteamAuth(ConVar convar, const char[] oldValue, const char[] newValue)
{
	// SpecListener 会在 sv_alltalk 变为 0 时把旁观设为 VOICE_LISTENALL，需补回未验证玩家的临时静音。
	for(int client = 1; client <= MaxClients; client++)
	{
		if(IsValidClient(client) && !IsFakeClient(client) && IsSteamAuthBlocked(client))
			RequestFrame(Frame_SyncSteamAuthVoiceMute, GetClientUserId(client));
	}
}

// 真人且 SteamID 还没有通过 Steam 验证（或拿到的是 STEAM_ID_ 开头的占位值）。
//
// SourceMod 每次换图（包括章节过关）都会清掉所有玩家的验证状态再重新排队验证，
// 中间有一段空档。所以这次连接里只要验证过一次就一直放行：userid 在换图时不变，
// 真正断线重连会换新 userid，旧记录自然失效。
bool IsSteamAuthBlocked(int client)
{
	if(!hCvarRequireSteamAuth.BoolValue || client <= 0 || client > MaxClients || !IsClientConnected(client) || IsFakeClient(client))
		return false;

	int userid = GetClientUserId(client);
	if(g_iSteamAuthVerifiedUserId[client] == userid)
		return false;

	if(!HasValidSteamAuth(client))
		return true;

	g_iSteamAuthVerifiedUserId[client] = userid;
	return false;
}

bool HasValidSteamAuth(int client)
{
	if(!IsClientAuthorized(client))
		return false;

	char auth[32];
	if(!GetClientAuthId(client, AuthId_Steam2, auth, sizeof(auth), true))
		return false;
	return strncmp(auth, "STEAM_ID_", 9) != 0 && strncmp(auth, "STEAM_", 6) == 0;
}

bool IsSpectatorJoinArgument(const char[] arg)
{
	return StrEqual(arg, "spectator", false) || StrEqual(arg, "1");
}

bool IsSteamAuthAllowedCommand(const char[] command)
{
	if(g_hSteamAuthAllowedCommands == null || command[0] == '\0')
		return false;

	char lower[64];
	int i = 0;
	while(command[i] != '\0')
	{
		if(i >= sizeof(lower) - 1)
			return false;
		char c = command[i];
		lower[i] = (c >= 'A' && c <= 'Z') ? (c + ('a' - 'A')) : c;
		i++;
	}
	lower[i] = '\0';

	int dummy;
	return g_hSteamAuthAllowedCommands.GetValue(lower, dummy);
}

bool IsSteamAuthChatTrigger(const char[] text)
{
	int pos = 0;
	while(text[pos] == ' ' || text[pos] == '\t' || text[pos] == '\r' || text[pos] == '\n' || text[pos] == '"')
	{
		pos++;
	}
	return text[pos] == '!' || text[pos] == '/';
}

void NotifySteamAuthBlocked(int client)
{
	NotifySteamAuthBlockedNotice(client, SteamAuthNotice_Pending);
}

void NotifySteamAuthBlockedNotice(int client, SteamAuthBlockNotice notice)
{
	if(!IsValidClient(client))
		return;

	float now = GetEngineTime();
	if(g_fSteamAuthNotifyAt[client] > now)
		return;

	g_fSteamAuthNotifyAt[client] = now + STEAM_AUTH_NOTIFY_COOLDOWN;
	g_bSteamAuthBlockNotified[client] = true;
	switch(notice)
	{
		case SteamAuthNotice_Command:
			CPrintToChat(client, "%t", "Join_SteamAuthCmdBlocked");
		case SteamAuthNotice_Chat:
			CPrintToChat(client, "%t", "Join_SteamAuthChatBlocked");
		default:
			CPrintToChat(client, "%t", "Join_SteamAuthPending");
	}
}

bool IsClientFormallyMuted(int client)
{
	if(!IsValidClient(client))
		return false;

	if(GetFeatureStatus(FeatureType_Native, "BaseComm_IsClientMuted") == FeatureStatus_Available
		&& BaseComm_IsClientMuted(client))
	{
		return true;
	}

	if(GetFeatureStatus(FeatureType_Native, "SourceComms_GetClientMuteType") == FeatureStatus_Available
		&& SourceComms_GetClientMuteType(client) != bNot)
	{
		return true;
	}

	return false;
}

void ReleaseSteamAuthVoiceMute(int client)
{
	if(!IsValidClient(client) || IsFakeClient(client))
		return;

	// 若玩家已被 BaseComm / SourceComms 正式禁麦，绝不解除其静音标记。
	if(IsClientFormallyMuted(client))
		return;

	int flags = GetClientListeningFlags(client);
	if((flags & VOICE_MUTED) != 0)
		SetClientListeningFlags(client, flags & ~VOICE_MUTED);
}

void SyncSteamAuthVoiceMute(int client)
{
	if(client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	bool wantMute = IsSteamAuthBlocked(client) && hCvarSteamAuthBlockVoice.BoolValue;
	if(wantMute)
	{
		int flags = GetClientListeningFlags(client);
		if((flags & VOICE_MUTED) == 0)
			SetClientListeningFlags(client, flags | VOICE_MUTED);
		g_bSteamAuthVoiceMuted[client] = true;
		return;
	}

	if(g_bSteamAuthVoiceMuted[client])
	{
		g_bSteamAuthVoiceMuted[client] = false;
		ReleaseSteamAuthVoiceMute(client);
	}
}

public void Frame_SyncSteamAuthVoiceMute(int userid)
{
	int client = GetClientOfUserId(userid);
	if(client > 0)
		SyncSteamAuthVoiceMute(client);
}

Action HandleSteamAuthSayGuard(int client, int argc)
{
	char rawChat[256];
	if(argc > 0)
	{
		GetCmdArgString(rawChat, sizeof(rawChat));
		StripQuotes(rawChat);
	}
	bool isTrigger = IsSteamAuthChatTrigger(rawChat);

	if(hCvarSteamAuthBlockChat.BoolValue)
	{
		NotifySteamAuthBlockedNotice(client, isTrigger ? SteamAuthNotice_Command : SteamAuthNotice_Chat);
		return Plugin_Stop;
	}

	if(hCvarSteamAuthBlockCommands.BoolValue && isTrigger)
	{
		NotifySteamAuthBlockedNotice(client, SteamAuthNotice_Command);
		return Plugin_Stop;
	}

	return Plugin_Continue;
}

public Action Command_SteamAuthGuard(int client, const char[] command, int argc)
{
	if(client <= 0 || client > MaxClients || !IsClientConnected(client) || IsFakeClient(client))
		return Plugin_Continue;

	if(!IsSteamAuthBlocked(client))
		return Plugin_Continue;

	if(StrEqual(command, "say", false) || StrEqual(command, "say_team", false))
		return HandleSteamAuthSayGuard(client, argc);

	if(StrEqual(command, "jointeam", false))
	{
		char arg[32];
		if(argc >= 1)
			GetCmdArg(1, arg, sizeof(arg));
		if(IsSpectatorJoinArgument(arg))
			return Plugin_Continue;

		NotifySteamAuthBlocked(client);
		return Plugin_Stop;
	}

	if(!hCvarSteamAuthBlockCommands.BoolValue)
		return Plugin_Continue;

	// 拦截原版 joingame 避免闪进生还者/特感顶掉 Bot；若停留在未分队则平稳放入旁观。
	if(StrEqual(command, "joingame", false))
	{
		if(IsClientInGame(client) && GetClientTeam(client) == 0)
			ChangeClientTeam(client, TEAM_SPECTATOR);
		NotifySteamAuthBlocked(client);
		return Plugin_Stop;
	}

	if(IsSteamAuthAllowedCommand(command))
		return Plugin_Continue;

	if(IsClientInGame(client))
		NotifySteamAuthBlockedNotice(client, SteamAuthNotice_Command);
	return Plugin_Stop;
}

// 双保险：阻止 SourceMod ChatTriggers（! / /）及直接挂钩 OnClientSayCommand 的业务插件。
public Action OnClientSayCommand(int client, const char[] command, const char[] sArgs)
{
	if(client <= 0 || client > MaxClients || !IsClientConnected(client) || IsFakeClient(client))
		return Plugin_Continue;

	if(!IsSteamAuthBlocked(client))
		return Plugin_Continue;

	bool isTrigger = IsSteamAuthChatTrigger(sArgs);
	if(hCvarSteamAuthBlockChat.BoolValue)
	{
		NotifySteamAuthBlockedNotice(client, isTrigger ? SteamAuthNotice_Command : SteamAuthNotice_Chat);
		return Plugin_Stop;
	}

	if(hCvarSteamAuthBlockCommands.BoolValue && isTrigger)
	{
		NotifySteamAuthBlockedNotice(client, SteamAuthNotice_Command);
		return Plugin_Stop;
	}

	return Plugin_Continue;
}

void StartSteamAuthWatch(int client)
{
	StopSteamAuthWatch(client);
	g_bSteamAuthBlockNotified[client] = false;
	g_fSteamAuthNotifyAt[client] = 0.0;
	g_fSteamAuthWatchStart[client] = 0.0;
	if(!IsSteamAuthBlocked(client))
	{
		SyncSteamAuthVoiceMute(client);
		return;
	}

	g_fSteamAuthWatchStart[client] = GetEngineTime();
	SyncSteamAuthVoiceMute(client);
	RequestFrame(Frame_SyncSteamAuthVoiceMute, GetClientUserId(client));

	// 每 5 秒检查一次：已验证就提示放行；超时就踢出。
	g_hSteamAuthTimer[client] = CreateTimer(5.0, Timer_SteamAuthWatch, GetClientUserId(client), TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

void StopSteamAuthWatch(int client)
{
	g_fSteamAuthWatchStart[client] = 0.0;
	if(g_hSteamAuthTimer[client] != null)
	{
		delete g_hSteamAuthTimer[client];
		g_hSteamAuthTimer[client] = null;
	}
}

public void OnClientAuthorized(int client, const char[] auth)
{
	if(IsFakeClient(client) || !HasValidSteamAuth(client))
		return;

	g_iSteamAuthVerifiedUserId[client] = GetClientUserId(client);
	SyncSteamAuthVoiceMute(client);

	if(g_hSteamAuthTimer[client] == null)
		return;

	StopSteamAuthWatch(client);
	if(IsClientInGame(client) && g_bSteamAuthBlockNotified[client])
		CPrintToChat(client, "%t", "Join_SteamAuthPassed");
}

public Action Timer_SteamAuthWatch(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if(client <= 0)
		return Plugin_Stop;

	if(!IsSteamAuthBlocked(client))
	{
		g_hSteamAuthTimer[client] = null;
		g_fSteamAuthWatchStart[client] = 0.0;
		SyncSteamAuthVoiceMute(client);
		if(g_iSteamAuthVerifiedUserId[client] == userid && IsClientInGame(client) && g_bSteamAuthBlockNotified[client])
			CPrintToChat(client, "%t", "Join_SteamAuthPassed");
		return Plugin_Stop;
	}

	SyncSteamAuthVoiceMute(client);
	if(IsClientInGame(client) && !g_bSteamAuthBlockNotified[client])
	{
		NotifySteamAuthBlocked(client);
	}

	int timeout = hCvarSteamAuthTimeout.IntValue;
	if(timeout <= 0)
		return Plugin_Continue;

	float now = GetEngineTime();
	if(g_fSteamAuthWatchStart[client] <= 0.0)
	{
		g_fSteamAuthWatchStart[client] = now;
		return Plugin_Continue;
	}

	if((now - g_fSteamAuthWatchStart[client]) < float(timeout))
		return Plugin_Continue;

	// 服务器自己连不上 Steam 时，所有新玩家都会卡在未验证，此时只拦截不踢。
	if(IsServerSteamOffline())
		return Plugin_Continue;

	g_hSteamAuthTimer[client] = null;
	g_fSteamAuthWatchStart[client] = 0.0;
	KickClient(client, "%T", "Join_SteamAuthKick", client);
	return Plugin_Stop;
}

bool IsServerSteamOffline()
{
	return GetFeatureStatus(FeatureType_Native, "SteamWorks_IsConnected") == FeatureStatus_Available
		&& !SteamWorks_IsConnected();
}

public Action Timer_EnforceSteamAuthTeam(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if(client <= 0 || !IsValidClient(client) || !IsSteamAuthBlocked(client))
		return Plugin_Stop;

	int team = GetClientTeam(client);
	if(team != TEAM_SURVIVOR_ID && team != TEAM_INFECTED)
		return Plugin_Stop;

	MoveClientToSpectator(client, true, true);
	RequestFrame(Frame_SyncSteamAuthVoiceMute, userid);
	NotifySteamAuthBlocked(client);
	return Plugin_Stop;
}

// 接管生还者 bot（闲置回来、!join 以外的接管方式）同样拦截。
public Action L4D_OnTakeOverBot(int client)
{
	if(IsSteamAuthBlocked(client))
	{
		NotifySteamAuthBlocked(client);
		return Plugin_Handled;
	}
	return Plugin_Continue;
}


public void OnClientPutInServer(int client)
{
	StartSteamAuthWatch(client);
	if(client > 0 && IsClientConnected(client) && !IsFakeClient(client) && ShouldRestrictInfectedTeam())
	{
		//ServerCommand("sm_addbot2");
		CreateTimer(3.0, Timer_CheckDetay, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
	}

	QueueJoinMotd(client);
}

void QueueJoinMotd(int client)
{
	if(!IsValidClient(client) || IsFakeClient(client))
		return;

	CreateTimer(JOIN_MOTD_DELAY, Timer_ShowJoinMotd, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_ShowJoinMotd(Handle timer, any userid)
{
	int client = GetClientOfUserId(userid);
	if(!IsValidClient(client) || IsFakeClient(client))
		return Plugin_Stop;

	if (IsClientExemptFromJoinMotd(client))
		return Plugin_Stop;

	ShowNewPlayerGuideToPlayer(client);
	return Plugin_Stop;
}

bool IsClientExemptFromJoinMotd(int client)
{
	if(CheckCommandAccess(client, "", ADMFLAG_SLAY))
		return true;

	return g_bGroupSystemAvailable
		&& GetFeatureStatus(FeatureType_Native, "Veterans_Get") == FeatureStatus_Available
		&& Veterans_Get(client, view_as<TARGET_OPTION_INDEX>(GOURP_MEMBER));
}

public void OnClientDisconnect(int client)
{
	if(1 <= client <= MaxClients)
	{
		g_iAdminJoinAnnouncedUserId[client] = 0;
		g_bSteamAuthBlockNotified[client] = false;
		g_bSteamAuthVoiceMuted[client] = false;
		g_fSteamAuthNotifyAt[client] = 0.0;
		CancelAwayTimer(client);
		ResetDonateClientState(client);
		StopSteamAuthWatch(client);
		ResetJoinPrefClient(client);
	}
}

public Action Timer_CheckDetay(Handle Timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if(client <= 0)
		return Plugin_Stop;

	if(IsProtectedInfectedControlTraitor(client))
		return Plugin_Stop;

	if(IsValidPlayerInTeam(client, TEAM_INFECTED))
	{
		MoveClientToSpectator(client, true, true);
	}
	return Plugin_Stop;
}

public Action Timer_EnforceAnneInfectedTeam(Handle timer)
{
	if(!IsAnneManagedMode() || !ShouldRestrictInfectedTeam())
		return Plugin_Continue;

	for(int client = 1; client <= MaxClients; client++)
	{
		if(!IsValidClient(client)
			|| IsFakeClient(client)
			|| GetClientTeam(client) != TEAM_INFECTED
			|| IsProtectedInfectedControlTraitor(client))
		{
			continue;
		}

		MoveClientToSpectator(client, true, true);
	}

	return Plugin_Continue;
}

public Action TurnClientToInfected(int client, int args) 
{
	if(!IsValidClient(client))
		return Plugin_Handled;

	if(IsSteamAuthBlocked(client))
	{
		NotifySteamAuthBlocked(client);
		return Plugin_Handled;
	}

	if(IsTraitorModeEnabled())
	{
		PrintTraitorTeamJoinBlocked(client);
		return Plugin_Handled;
	}

	if(!IsInfectTeamFull() && hCvarEnableInf.BoolValue)
	{
		ClientCommand(client, "jointeam infected");
	}
	return Plugin_Handled;
}

void checkbot(){
	int count=0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && GetClientTeam(i) == 2)
		{
			count++;
		}
	}
	for(;count < FindConVar("survivor_limit").IntValue; count++){
		ServerCommand("sb_add");
	}	
}

public Action TurnClientToSurvivors(int client, int args)
{ 
	if(!IsValidClient(client) || IsFakeClient(client) || IsClientInKickQueue(client))
		return Plugin_Handled;

	if(CancelAwayTimer(client))
	{
		CPrintToChat(client, "%t", "Join_AwayCancelled");
		return Plugin_Handled;
	}

	if(IsSteamAuthBlocked(client))
	{
		NotifySteamAuthBlocked(client);
		return Plugin_Handled;
	}

	if(IsSurvivor(client))
		return Plugin_Handled;

	if(GetClientTeam(client) == TEAM_SPECTATOR)
	{
		int bot = FindSurvivorJoinBot(client);
		if(bot == 0)
			CPrintToChat(client, "%t", "Join_NoAvailableSurvivorBot");
		else if(!TakeOverSurvivorJoinBot(client, bot) && IsValidPlayerInTeam(client, TEAM_SPECTATOR))
			CPrintToChat(client, "%t", "Join_SurvivorBotTakeoverFailed");
		return Plugin_Handled;
	}

	checkbot();
	if(!IsSuivivorTeamFull())
	{
		ReturnControlledInfectedToBot(client);
		ClientCommand(client, "jointeam survivor");
	}
	return Plugin_Handled;
}

int FindSurvivorJoinBot(int client)
{
	int watched;
	int observerMode = GetEntProp(client, Prop_Send, "m_iObserverMode");
	if(observerMode == OBS_MODE_IN_EYE || observerMode == OBS_MODE_CHASE)
		watched = GetEntPropEnt(client, Prop_Send, "m_hObserverTarget");

	int bots[MAXPLAYERS + 1], count, humans;
	for(int candidate = 1; candidate <= MaxClients; candidate++)
	{
		if(!IsSurvivor(candidate))
			continue;
		if(!IsFakeClient(candidate))
			humans++;
		else if(CanAssignSurvivorBot(client, candidate))
			bots[count++] = candidate;
	}

	if(humans >= FindConVar("survivor_limit").IntValue)
		return 0;
	if(CanAssignSurvivorBot(client, watched))
		return watched;
	return count > 0 ? bots[GetRandomInt(0, count - 1)] : 0;
}

bool TakeOverSurvivorJoinBot(int client, int bot)
{
	int userid = GetClientUserId(client);
	int botId = GetClientUserId(bot);
	int previousBot = L4D_GetBotOfIdlePlayer(client);
	int previousBotId = previousBot > 0 ? GetClientUserId(previousBot) : 0;
	int observer = GetEntPropEnt(client, Prop_Send, "m_hObserverTarget");
	int observerRef = observer > 0 ? EntIndexToEntRef(observer) : INVALID_ENT_REFERENCE;

	if(AssignSurvivorBot(client, botId) && ResumeIdleCharacter(client, botId))
		return true;

	client = GetClientOfUserId(userid);
	if(!IsValidPlayerInTeam(client, TEAM_SPECTATOR))
		return false;

	if(previousBotId != botId)
	{
		bot = GetClientOfUserId(botId);
		if(IsSurvivor(bot) && IsFakeClient(bot) && L4D_GetIdlePlayerOfBot(bot) == client)
			SetEntProp(bot, Prop_Send, "m_humanSpectatorUserID", 0);
		if(previousBotId > 0)
			AssignSurvivorBot(client, previousBotId);
	}
	SetEntPropEnt(client, Prop_Send, "m_hObserverTarget", EntRefToEntIndex(observerRef));
	return false;
}

public Action AFKTurnClientToSpe(int client, int args) 
{
	if(!IsValidClient(client))
		return Plugin_Handled;

	if(GetClientTeam(client) == TEAM_SPECTATOR)
		return Plugin_Handled;

	if(IsPinned(client))
	{
		CancelAwayTimer(client);
		CPrintToChat(client, "%t", "Join_AwayPinned");
		return Plugin_Handled;
	}

	if(IsGettingUp(client))
	{
		CancelAwayTimer(client);
		CPrintToChat(client, "%t", "Join_AwayGettingUp");
		return Plugin_Handled;
	}

	if(g_hAwayTimer[client] != null)
	{
		CPrintToChat(client, "%t", "Join_AwayPending");
		return Plugin_Handled;
	}

	g_hAwayTimer[client] = CreateTimer(3.0, Timer_MoveClientToSpectator, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
	CPrintToChat(client, "%t", "Join_AwayScheduled");
	return Plugin_Handled;
}

public Action Listen_SwapCharacterAlias(int client, const char[] command, int args)
{
	// Give authorized swaps priority over other plugins that already use sm_c.
	return Command_SwapCharacterAlias(client, args);
}

public Action Command_SwapCharacterAlias(int client, int args)
{
	if(args >= 1 && IsJoinSurvivorPrefEnabled() && AnnePref_CanUsePref(client))
	{
		char sub[16];
		GetCmdArg(1, sub, sizeof(sub));
		if(StrEqual(sub, "pref", false))
		{
			HandleJoinPrefCommand(client, args, 2);
			return Plugin_Stop;
		}
	}

	bool canSwap = HasCharacterSwapPermission(client);
	bool canChangeModel = IsSurvivorModelSelectionEnabled() && CanUseAdminSurvivorModelMenu(client);
	bool canPref = IsJoinSurvivorPrefEnabled() && AnnePref_CanUsePref(client);
	int optionCount = (canSwap ? 1 : 0) + (canChangeModel ? 1 : 0) + (canPref ? 1 : 0);
	if(optionCount == 0)
		return Plugin_Continue;
	if(optionCount == 1)
	{
		if(canSwap)
			Command_SwapCharacter(client, args);
		else if(canChangeModel)
			Command_AdminSurvivorModelMenu(client, args);
		else
			ShowJoinPrefMainMenu(client, false);
		return Plugin_Stop;
	}

	Menu menu = new Menu(CharacterAdminMenuHandler);
	menu.SetTitle("%T", "Join_CharacterAdminTitle", client);
	char label[128];
	if(canSwap)
	{
		FormatEx(label, sizeof(label), "%T", "Join_CharacterAdminSwap", client);
		menu.AddItem("swap", label);
	}
	if(canChangeModel)
	{
		FormatEx(label, sizeof(label), "%T", "Join_ModelAdminItem", client);
		menu.AddItem("model", label);
	}
	if(canPref)
	{
		FormatJoinPrefEntryLabel(client, label, sizeof(label));
		menu.AddItem("pref", label);
	}
	menu.Display(client, 20);
	return Plugin_Stop;
}

int CharacterAdminMenuHandler(Menu menu, MenuAction action, int client, int item)
{
	if(action == MenuAction_End)
		delete menu;
	else if(action == MenuAction_Select)
	{
		char choice[8];
		if(menu.GetItem(item, choice, sizeof(choice)))
		{
			if(StrEqual(choice, "swap"))
				Command_SwapCharacter(client, 0);
			else if(StrEqual(choice, "model"))
				Command_AdminSurvivorModelMenu(client, 0);
			else if(StrEqual(choice, "pref"))
				ShowJoinPrefMainMenu(client, true);
		}
	}
	return 0;
}

public Action Command_SwapCharacter(int client, int args)
{
	if(!CheckCharacterSwapAccess(client))
		return Plugin_Handled;

	Menu menu = new Menu(CharacterSwapMenuHandler);
	menu.SetTitle("%T", "Join_SwapCharMenuTitle", client);
	char userid[12], name[MAX_NAME_LENGTH];
	for(int target = 1; target <= MaxClients; target++)
	{
		if(!CanTargetCharacterSwap(client, target))
			continue;

		IntToString(GetClientUserId(target), userid, sizeof(userid));
		GetClientName(target, name, sizeof(name));
		menu.AddItem(userid, name);
	}

	if(menu.ItemCount == 0)
	{
		delete menu;
		CPrintToChat(client, "%t", "Join_SwapCharNoTargets");
	}
	else
		menu.Display(client, 20);

	return Plugin_Handled;
}

public int CharacterSwapMenuHandler(Menu menu, MenuAction action, int client, int item)
{
	if(action == MenuAction_End)
		delete menu;
	else if(action == MenuAction_Select && CheckCharacterSwapAccess(client))
	{
		char userid[12];
		if(!menu.GetItem(item, userid, sizeof(userid)))
			return 0;
		int target = GetClientOfUserId(StringToInt(userid));
		if(!CanTargetCharacterSwap(client, target))
		{
			CPrintToChat(client, "%t", "Join_SwapCharTargetUnavailable");
			return 0;
		}

		bool swapped = SwapSurvivorCharacters(client, target);
		if(swapped)
		{
			MarkJoinManualCharacter(client);
			MarkJoinManualCharacter(target);
			LogAction(client, target, "\"%L\" swapped survivor characters with \"%L\"", client, target);
			CPrintToChat(client, "%t", "Join_SwapCharDone", target);
			CPrintToChat(target, "%t", "Join_SwapCharDone", client);
		}
		else if(IsValidClient(client))
			CPrintToChat(client, "%t", "Join_SwapCharFailed");
	}
	return 0;
}

bool HasCharacterSwapPermission(int client)
{
	return IsValidClient(client) && !IsFakeClient(client) && GetUserAdmin(client) != INVALID_ADMIN_ID
		&& CheckCommandAccess(client, "sm_swapchar", ADMFLAG_GENERIC);
}

bool CheckCharacterSwapAccess(int client)
{
	if(!HasCharacterSwapPermission(client))
		return false;

	if(L4D_HasAnySurvivorLeftSafeArea())
	{
		CPrintToChat(client, "%t", "Join_SwapCharTooLate");
		return false;
	}

	if(!CanSwapCharacter(client))
	{
		CPrintToChat(client, "%t", "Join_SwapCharInvalidState");
		return false;
	}
	return true;
}

bool CanTargetCharacterSwap(int client, int target)
{
	if(client == target || !CanSwapCharacter(target))
		return false;

	return CanTargetSurvivorCharacter(client, target);
}

bool CanTargetSurvivorCharacter(int client, int target)
{
	AdminId admin = GetUserAdmin(client);
	AdminId other = GetUserAdmin(target);
	return other == INVALID_ADMIN_ID
		|| (admin != INVALID_ADMIN_ID && admin.ImmunityLevel > other.ImmunityLevel && admin.CanTarget(other));
}

bool CanSwapCharacter(int client)
{
	return CanChangeSurvivorState(client) && !IsFakeClient(client);
}

bool CanChangeSurvivorState(int client)
{
	return IsSurvivor(client) && IsPlayerAlive(client) && !IsClientInKickQueue(client)
		&& g_hAwayTimer[client] == null && !IsSteamAuthBlocked(client)
		&& !L4D_IsPlayerIncapacitated(client) && !L4D_IsPlayerHangingFromLedge(client)
		&& !IsPinned(client) && !IsGettingUp(client);
}

bool SwapSurvivorCharacters(int client, int target)
{
	int clientBotId = IdleCharacterForSwap(client);
	if(clientBotId == 0)
		return false;

	int targetBotId = IdleCharacterForSwap(target);
	if(AssignSurvivorBot(client, targetBotId, target)
		&& AssignSurvivorBot(target, clientBotId, client)
		&& ResumeIdleCharacter(target, clientBotId))
	{
		if(ResumeIdleCharacter(client, targetBotId) && IsSurvivor(target))
			return true;

		// Put the initiating player's original character back under bot control for rollback.
		clientBotId = IdleCharacterForSwap(target);
	}

	if(AssignSurvivorBot(client, clientBotId, target))
		ResumeIdleCharacter(client, clientBotId);
	if(AssignSurvivorBot(target, targetBotId, client))
		ResumeIdleCharacter(target, targetBotId);
	return false;
}

int IdleCharacterForSwap(int client)
{
	if(!CanSwapCharacter(client))
		return 0;

	int character = GetEntProp(client, Prop_Send, "m_survivorCharacter");
	char model[PLATFORM_MAX_PATH];
	GetClientModel(client, model, sizeof(model));

	L4D_GoAwayFromKeyboard(client);
	int bot = IsValidClient(client) ? L4D_GetBotOfIdlePlayer(client) : -1;
	if(bot <= 0 || IsClientInKickQueue(bot))
		return 0;

	RestoreSurvivorSwapIdentity(bot, character, model);
	return GetClientUserId(bot);
}

bool CanAssignSurvivorBot(int client, int bot, int other = 0)
{
	if(!IsSurvivor(bot) || !IsFakeClient(bot) || !IsPlayerAlive(bot)
		|| GetClientHealth(bot) < 1 || IsClientInKickQueue(bot)
		|| !HasEntProp(bot, Prop_Send, "m_humanSpectatorUserID"))
		return false;

	int owner = L4D_GetIdlePlayerOfBot(bot);
	return owner <= 0 || owner == client || owner == other;
}

bool AssignSurvivorBot(int client, int botId, int other = 0)
{
	int bot = GetClientOfUserId(botId);
	if(!IsValidPlayerInTeam(client, TEAM_SPECTATOR) || !CanAssignSurvivorBot(client, bot, other))
		return false;

	if(L4D_GetIdlePlayerOfBot(bot) != client)
	{
		// TakeOverBot should see only the intended bot assigned to this player.
		ReleaseSurvivorBotOwnership(client);
		SetEntProp(bot, Prop_Send, "m_humanSpectatorUserID", 0);
		L4D_SetHumanSpec(bot, client);
		if(L4D_GetIdlePlayerOfBot(bot) != client)
			return false;
	}

	SetEntPropEnt(client, Prop_Send, "m_hObserverTarget", bot);
	return true;
}

bool ResumeIdleCharacter(int client, int botId)
{
	if(!IsValidPlayerInTeam(client, TEAM_SPECTATOR))
		return false;

	int bot = L4D_GetBotOfIdlePlayer(client);
	if(bot <= 0 || GetClientUserId(bot) != botId || IsClientInKickQueue(bot))
		return false;

	int character = GetEntProp(bot, Prop_Send, "m_survivorCharacter");
	char model[PLATFORM_MAX_PATH];
	GetClientModel(bot, model, sizeof(model));

	L4D_TakeOverBot(client);
	if(!IsSurvivor(client) || !IsPlayerAlive(client))
		return false;

	RestoreSurvivorSwapIdentity(client, character, model);
	return true;
}

void MoveClientToSpectator(int client, bool forcedTeamCleanup = false, bool preserveControlledInfected = false)
{
	if(!IsValidClient(client))
		return;

	int userid = GetClientUserId(client);
	ReleaseSurvivorBotOwnership(client);

	if(GetClientTeam(client) == TEAM_INFECTED && IsPlayerAlive(client))
	{
		int zombieClass = GetEntProp(client, Prop_Send, "m_zombieClass");
		bool isTank = zombieClass == ZC_TANK;
		bool isMaterialized = !GetEntProp(client, Prop_Send, "m_isGhost", 1);

		if(isTank && !forcedTeamCleanup && !IsAnneManagedMode())
		{
			return;
		}

		if(isTank || (preserveControlledInfected && isMaterialized))
			L4D_ReplaceWithBot(client);
	}

	ChangeClientTeam(client, TEAM_SPECTATOR);
	ReleaseSurvivorBotOwnership(client);
	CreateTimer(0.1, Timer_ReleaseSurvivorBotOwnership, userid, TIMER_FLAG_NO_MAPCHANGE);
}

void ReturnControlledInfectedToBot(int client)
{
	if(!IsAnneManagedMode()
		|| !IsValidClient(client)
		|| GetClientTeam(client) != TEAM_INFECTED
		|| !IsPlayerAlive(client)
		|| GetEntProp(client, Prop_Send, "m_isGhost", 1))
	{
		return;
	}

	L4D_ReplaceWithBot(client);
}

public Action Timer_ReleaseSurvivorBotOwnership(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if(IsValidClient(client))
		ReleaseSurvivorBotOwnership(client);
	return Plugin_Stop;
}

void ReleaseSurvivorBotOwnership(int client)
{
	int userid = GetClientUserId(client);
	for(int bot = 1; bot <= MaxClients; bot++)
	{
		if(!IsClientInGame(bot)
			|| !IsFakeClient(bot)
			|| !HasEntProp(bot, Prop_Send, "m_humanSpectatorUserID")
			|| GetEntProp(bot, Prop_Send, "m_humanSpectatorUserID") != userid)
		{
			continue;
		}

		SetEntProp(bot, Prop_Send, "m_humanSpectatorUserID", 0);
	}
}

bool IsAnneMode()
{
	ConVar readyCfgName = FindConVar("l4d_ready_cfg_name");
	if(readyCfgName == null)
		return false;

	char cfgName[128];
	readyCfgName.GetString(cfgName, sizeof(cfgName));
	return StrContains(cfgName, "AnneHappy", false) != -1
		|| StrContains(cfgName, "AnneCoop", false) != -1
		|| StrContains(cfgName, "AnneRealism", false) != -1
		|| StrContains(cfgName, "AnneMutation4", false) != -1
		|| StrContains(cfgName, "AllCharger", false) != -1
		|| StrContains(cfgName, "1vHunters", false) != -1
		|| StrContains(cfgName, "WitchParty", false) != -1
		|| StrContains(cfgName, "Alone", false) != -1;
}

bool IsProtectedInfectedControlTraitor(int client)
{
	if(!IsTraitorModeEnabled())
		return false;

	return g_bInfectedControlAvailable
		&& GetFeatureStatus(FeatureType_Native, "InfectedControl_IsTraitorClient") == FeatureStatus_Available
		&& IsValidClient(client)
		&& InfectedControl_IsTraitorClient(client);
}

bool IsTraitorModeEnabled()
{
	if(!g_bInfectedControlAvailable)
		return false;

	if(GetFeatureStatus(FeatureType_Native, "InfectedControl_IsTraitorModeEnabled") == FeatureStatus_Available)
		return InfectedControl_IsTraitorModeEnabled();

	return hCvarTraitorEnable != null && hCvarTraitorEnable.BoolValue;
}

void RefreshTraitorEnableConVar()
{
	hCvarTraitorEnable = g_bInfectedControlAvailable ? FindConVar("inf_traitor_enable") : null;
}

bool IsRegisteredInfectedControlTraitor(int client)
{
	return g_bInfectedControlAvailable
		&& GetFeatureStatus(FeatureType_Native, "InfectedControl_IsTraitorRegistered") == FeatureStatus_Available
		&& IsValidClient(client)
		&& InfectedControl_IsTraitorRegistered(client);
}

bool ShouldRestrictInfectedTeam()
{
	return !hCvarEnableInf.BoolValue || IsTraitorModeEnabled();
}

bool IsAnneManagedMode()
{
	return g_bInfectedControlAvailable || IsAnneMode();
}

void PrintTraitorTeamJoinBlocked(int client)
{
	if(GetFeatureStatus(FeatureType_Native, "InfectedControl_IsTraitorRegistered") != FeatureStatus_Available)
	{
		CPrintToChat(client, "%t", "Join_TraitorStateSynchronizing");
		return;
	}

	if(IsRegisteredInfectedControlTraitor(client))
		CPrintToChat(client, "%t", "Join_TraitorTeamManagedAutomatically");
	else
		CPrintToChat(client, "%t", "Join_TraitorRegistrationRequired");
}

bool IsInfectedJoinArgument(const char[] arg)
{
	return StrEqual(arg, "infected", false) || StrEqual(arg, "3");
}

public Action Command_Setinfo(int client, const char[] command, int args)
{
	char arg[32];
	GetCmdArg(1, arg, sizeof(arg));
	if(IsSteamAuthBlocked(client) && !IsSpectatorJoinArgument(arg))
	{
		NotifySteamAuthBlocked(client);
		return Plugin_Handled;
	}
	if(IsTraitorModeEnabled() && IsInfectedJoinArgument(arg))
	{
		if(IsValidClient(client))
			PrintTraitorTeamJoinBlocked(client);
		return Plugin_Handled;
	}

	if (!hCvarEnableInf.BoolValue && (!StrEqual(arg, "survivor") || IsSuivivorTeamFull()))
	{
		return Plugin_Handled;
	}
	return Plugin_Continue;
} 

public Action Command_Setinfo1(int client, const char[] command, int args)
{
	if(IsSteamAuthBlocked(client))
	{
		NotifySteamAuthBlocked(client);
		return Plugin_Handled;
	}
	if(hCvarEnableInf.BoolValue){
    	return Plugin_Continue;
	}
	else
	{
		return Plugin_Handled;
	}
} 

public Action ShowAnneServerIP(int client, int args) 
{
	char title[64], baseUrl[192], url[768], serverName[192], encodedServerName[576], separator[2];
	GetConVarString(hCvarMotdTitle, title, sizeof(title));
	GetConVarString(hCvarIPUrl, baseUrl, sizeof(baseUrl));

	ConVar hHostname = FindConVar("hostname");
	if(hHostname != null)
	{
		GetConVarString(hHostname, serverName, sizeof(serverName));
	}
	else
	{
		strcopy(serverName, sizeof(serverName), "");
	}

	UrlEncode(serverName, encodedServerName, sizeof(encodedServerName));
	strcopy(separator, sizeof(separator), StrContains(baseUrl, "?", false) == -1 ? "?" : "&");
	Format(url, sizeof(url), "%s%sserver=%s", baseUrl, separator, encodedServerName);
	AppendClientLanguageParam(client, url, sizeof(url));

	ShowMOTDPanel(client, title, url, MOTDPANEL_TYPE_URL);
	return Plugin_Handled;
}

public Action ShowAnneServerWeb(int client, int args) 
{
	char title[64], url[768];
	GetConVarString(hCvarMotdTitle, title, sizeof(title));
	BuildLocalizedMotdUrl(client, url, sizeof(url));
	ShowMOTDPanel(client, title, url, MOTDPANEL_TYPE_URL);	
	return Plugin_Handled;
}

public Action DonateServer(int client, int args)
{
	if(!IsValidClient(client) || IsFakeClient(client))
		return Plugin_Handled;

	if(IsDonateHttpPending(client))
		return Plugin_Handled;

	CancelDonateRemindTimer(client);

	if(args >= 2)
	{
		char amount[16], method[16], note[128];
		note[0] = '\0';
		GetCmdArg(1, amount, sizeof(amount));
		GetCmdArg(2, method, sizeof(method));
		if(!IsDonateMethodAllowed(method))
		{
			CPrintToChat(client, "%t", "Join_AnneDonatePaymentMethodOnly");
			strcopy(g_sDonateAmount[client], sizeof(g_sDonateAmount[]), amount);
			g_sDonateMethod[client][0] = '\0';
			g_sDonateNote[client][0] = '\0';
			CancelDonateRemindTimer(client);
			ShowDonateMethodMenu(client);
			return Plugin_Handled;
		}
		if(args >= 3)
		{
			GetCmdArg(3, note, sizeof(note));
		}
		strcopy(g_sDonateAmount[client], sizeof(g_sDonateAmount[]), amount);
		strcopy(g_sDonateMethod[client], sizeof(g_sDonateMethod[]), method);
		strcopy(g_sDonateNote[client], sizeof(g_sDonateNote[]), note);
		ShowDonateWebToPlayer(client, amount, method);
		return Plugin_Handled;
	}

	ShowDonateAmountMenu(client);
	return Plugin_Handled;
}

public Action FinishDonatePayment(int client, int args)
{
	if(!IsValidClient(client) || IsFakeClient(client))
		return Plugin_Handled;

	char email[128];
	email[0] = '\0';
	if(args < 1)
	{
		CPrintToChat(client, "%t", "Join_FinishRemindsAdministratorVerify");
		return Plugin_Handled;
	}

	GetCmdArg(1, email, sizeof(email));
	TrimString(email);
	if(email[0] == '\0')
	{
		CPrintToChat(client, "%t", "Join_FinishRemindsAdministratorVerify");
		return Plugin_Handled;
	}

	TrySubmitDonateFinish(client, email);
	return Plugin_Handled;
}

public Action CancelDonatePayment(int client, int args)
{
	if(!IsValidClient(client) || IsFakeClient(client))
		return Plugin_Handled;

	if(IsDonateHttpPending(client))
		return Plugin_Handled;

	ClearDonatePending(client);
	CancelDonateRemindTimer(client);
	CancelClientMenu(client, true);
	PrintHintText(client, " ");
	CPrintToChat(client, "%t", "Join_AnneDonateCancelled");
	return Plugin_Handled;
}

public Action ReloadDonateConfig(int client, int args)
{
	LoadDonateConfig();
	ReplyToCommand(client, "[AnneDonate] 已重新读取赞助配置，共 %d 个档位。", g_iDonateOptionCount);
	return Plugin_Handled;
}

public void ResetMode()
{
	for(int i = 1; i <= MaxClients; i++)
	{
		if(IsValidClient(i) && !IsFakeClient(i))
		{
			CPrintToChat(i, "%t", "Join_AnneDonateCurrentlyPeakPeriod");
			ShowDonateAmountMenu(i);
		}
	}
}

public void ShowMotdToPlayer(int client)
{
	char title[64], url[768];
	GetConVarString(hCvarMotdTitle, title, sizeof(title));
	BuildLocalizedMotdUrl(client, url, sizeof(url));
	ShowMOTDPanel(client, title, url, MOTDPANEL_TYPE_URL);	
}

public void ShowNewPlayerGuideToPlayer(int client)
{
	char title[64], url[768];
	GetConVarString(hCvarMotdTitle, title, sizeof(title));
	BuildNewPlayerGuideUrl(client, url, sizeof(url));
	ShowMOTDPanel(client, title, url, MOTDPANEL_TYPE_URL);
}

void BuildNewPlayerGuideUrl(int client, char[] url, int maxlen)
{
	hCvarNewPlayerGuideUrl.GetString(url, maxlen);
	TrimString(url);
	if(url[0] == '\0')
	{
		BuildLocalizedMotdUrl(client, url, maxlen);
		return;
	}

	AppendClientLanguageParam(client, url, maxlen);
}

void BuildLocalizedMotdUrl(int client, char[] url, int maxlen)
{
	GetConVarString(hCvarMotdUrl, url, maxlen);
	if(!hCvarMotdLanguageRedirect.BoolValue || !IsValidClient(client))
	{
		return;
	}

	char sourceCode[16], webCode[16];
	GetClientLanguageCode(client, sourceCode, sizeof(sourceCode));
	GetWebLanguageCode(sourceCode, webCode, sizeof(webCode));
	if(webCode[0] == '\0')
	{
		return;
	}

	char localizedUrl[768];
	if(GetLocalizedMotdOverride(sourceCode, localizedUrl, sizeof(localizedUrl)))
	{
		strcopy(url, maxlen, localizedUrl);
		return;
	}

	AppendUrlParam(url, maxlen, "lang", webCode);
}

void GetClientLanguageCode(int client, char[] code, int maxlen)
{
	code[0] = '\0';
	int language = GetClientLanguage(client);
	GetLanguageInfo(language, code, maxlen);
}

void GetWebLanguageCode(const char[] sourceCode, char[] webCode, int maxlen)
{
	webCode[0] = '\0';
	if(StrEqual(sourceCode, "chi", false))
	{
		strcopy(webCode, maxlen, "zh-CN");
	}
	else if(StrEqual(sourceCode, "zho", false))
	{
		strcopy(webCode, maxlen, "zh-CN");
	}
	else if(StrEqual(sourceCode, "en", false))
	{
		strcopy(webCode, maxlen, "en");
	}
	else if(StrEqual(sourceCode, "jp", false) || StrEqual(sourceCode, "ja", false))
	{
		strcopy(webCode, maxlen, "ja");
	}
	else if(StrEqual(sourceCode, "ko", false))
	{
		strcopy(webCode, maxlen, "ko");
	}
}

void GetLocalizedWebLanguageCode(int client, char[] webCode, int maxlen)
{
	webCode[0] = '\0';
	if(!hCvarMotdLanguageRedirect.BoolValue || !IsValidClient(client))
	{
		return;
	}

	char sourceCode[16];
	GetClientLanguageCode(client, sourceCode, sizeof(sourceCode));
	GetWebLanguageCode(sourceCode, webCode, maxlen);
}

bool GetLocalizedMotdOverride(const char[] sourceCode, char[] url, int maxlen)
{
	url[0] = '\0';
	if(StrEqual(sourceCode, "chi", false))
	{
		hCvarMotdUrlChi.GetString(url, maxlen);
	}
	else if(StrEqual(sourceCode, "zho", false))
	{
		hCvarMotdUrlZho.GetString(url, maxlen);
	}
	else if(StrEqual(sourceCode, "en", false))
	{
		hCvarMotdUrlEn.GetString(url, maxlen);
	}
	else if(StrEqual(sourceCode, "jp", false) || StrEqual(sourceCode, "ja", false))
	{
		hCvarMotdUrlJp.GetString(url, maxlen);
	}
	else if(StrEqual(sourceCode, "ko", false))
	{
		hCvarMotdUrlKo.GetString(url, maxlen);
	}
	TrimString(url);
	return url[0] != '\0';
}

void AppendClientLanguageParam(int client, char[] url, int maxlen)
{
	char webCode[16];
	GetLocalizedWebLanguageCode(client, webCode, sizeof(webCode));
	if(webCode[0] == '\0')
	{
		return;
	}

	AppendUrlParam(url, maxlen, "lang", webCode);
}

void AppendUrlParam(char[] url, int maxlen, const char[] key, const char[] value)
{
	if(url[0] == '\0' || value[0] == '\0')
	{
		return;
	}

	char encodedValue[64], separator[2], nextUrl[768];
	UrlEncode(value, encodedValue, sizeof(encodedValue));
	strcopy(separator, sizeof(separator), StrContains(url, "?", false) == -1 ? "?" : "&");
	Format(nextUrl, sizeof(nextUrl), "%s%s%s=%s", url, separator, key, encodedValue);
	strcopy(url, maxlen, nextUrl);
}

void CancelDonateRemindTimer(int client)
{
	if(!(1 <= client <= MaxClients))
		return;

	delete g_hDonateRemindTimer[client];
	g_hDonateRemindTimer[client] = null;
}

void ClearDonatePending(int client)
{
	if(!(1 <= client <= MaxClients))
		return;

	g_sDonateAmount[client][0] = '\0';
	g_sDonateMethod[client][0] = '\0';
	g_sDonateNote[client][0] = '\0';
}

void ResetDonateClientState(int client)
{
	ClearDonatePending(client);
	CancelDonateRemindTimer(client);
	if(1 <= client <= MaxClients)
		g_bDonateHttpPending[client] = false;
}

void RestartDonateRemindTimer(int client)
{
	CancelDonateRemindTimer(client);
	if(!IsValidClient(client) || IsFakeClient(client))
		return;

	g_iDonateRemindTicks[client] = 0;
	PrintHintText(client, "%T", "Join_AnneDonateCompletionHint", client);
	g_hDonateRemindTimer[client] = CreateTimer(DONATE_HINT_INTERVAL, Timer_DonateRemind, GetClientUserId(client), TIMER_REPEAT);
}

bool IsDonateHttpPending(int client)
{
	if(!(1 <= client <= MaxClients) || !g_bDonateHttpPending[client])
		return false;

	CPrintToChat(client, "%t", "Join_AnneDonatePaymentSubmitInProgress");
	return true;
}

void TrySubmitDonateFinish(int client, const char[] email)
{
	if(IsDonateHttpPending(client))
		return;

	if(g_sDonateAmount[client][0] == '\0' || g_sDonateMethod[client][0] == '\0')
	{
		CPrintToChat(client, "%t", "Join_AnneDonateSponsorshipConfirmedNot");
		ShowDonateAmountMenu(client);
		return;
	}

	char emailCopy[128];
	strcopy(emailCopy, sizeof(emailCopy), email);
	TrimString(emailCopy);
	if(emailCopy[0] != '\0' && !IsDonateEmailValid(emailCopy))
	{
		CPrintToChat(client, "%t", "Join_AnneDonateEmailInvalid");
		return;
	}

	SubmitDonateFinishRequest(client, g_sDonateAmount[client], g_sDonateMethod[client], g_sDonateNote[client], emailCopy);
}

public Action Timer_DonateRemind(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if(client == 0)
		return Plugin_Stop;

	if(!IsClientInGame(client))
		return Plugin_Continue;

	if(IsFakeClient(client) || g_sDonateAmount[client][0] == '\0' || g_sDonateMethod[client][0] == '\0')
	{
		if(g_hDonateRemindTimer[client] == timer)
			g_hDonateRemindTimer[client] = null;
		return Plugin_Stop;
	}

	if(g_bDonateHttpPending[client])
		return Plugin_Continue;

	PrintHintText(client, "%T", "Join_AnneDonateCompletionHint", client);
	g_iDonateRemindTicks[client]++;
	if(g_iDonateRemindTicks[client] >= DONATE_CHAT_REMIND_TICKS)
	{
		g_iDonateRemindTicks[client] = 0;
		CPrintToChat(client, "%t", "Join_FinishRemindsAdministratorVerify");
	}

	return Plugin_Continue;
}

void ShowDonateWebToPlayer(int client, const char[] amount, const char[] method)
{
	char steam64[32], name[MAX_NAME_LENGTH], encodedName[MAX_NAME_LENGTH * 3 + 1], encodedAmount[48], encodedMethod[48];
	if(!GetClientAuthId(client, AuthId_SteamID64, steam64, sizeof(steam64), true))
	{
		strcopy(steam64, sizeof(steam64), "");
	}

	GetClientName(client, name, sizeof(name));
	UrlEncode(name, encodedName, sizeof(encodedName));
	UrlEncode(amount, encodedAmount, sizeof(encodedAmount));
	UrlEncode(method, encodedMethod, sizeof(encodedMethod));

	char title[64], baseUrl[192], url[768], separator[2];
	GetConVarString(hCvarMotdTitle, title, sizeof(title));
	GetDonateBaseUrl(baseUrl, sizeof(baseUrl));
	strcopy(separator, sizeof(separator), StrContains(baseUrl, "?", false) == -1 ? "?" : "&");

	if(amount[0] != '\0' && method[0] != '\0')
	{
		Format(url, sizeof(url), "%s%ssteam_id=%s&name=%s&game=1&amount=%s&method=%s", baseUrl, separator, steam64, encodedName, encodedAmount, encodedMethod);
	}
	else
	{
		Format(url, sizeof(url), "%s%ssteam_id=%s&name=%s", baseUrl, separator, steam64, encodedName);
	}
	AppendClientLanguageParam(client, url, sizeof(url));

	PrintToConsole(client, "[AnneDonate] Open donate url: %s", url);
	ShowMOTDPanel(client, title, url, MOTDPANEL_TYPE_URL);

	if(amount[0] != '\0' && method[0] != '\0')
	{
		CPrintToChat(client, "%t", "Join_FinishRemindsAdministratorVerify");
		RestartDonateRemindTimer(client);
	}
}

void ShowDonateAmountMenu(int client)
{
	char title[64], webOnly[64];
	Format(title, sizeof(title), "%T", "Join_AnneDonateAmountMenuTitle", client);
	Format(webOnly, sizeof(webOnly), "%T", "Join_AnneDonateAmountMenuWebOnly", client);

	Menu menu = new Menu(DonateAmountMenuHandler);
	menu.SetTitle(title);
	for(int i = 0; i < g_iDonateOptionCount; i++)
	{
		menu.AddItem(g_sDonateOptionAmount[i], g_sDonateOptionDisplay[i]);
	}
	menu.AddItem("web", webOnly);
	menu.ExitButton = true;
	menu.Display(client, 20);
}

public int DonateAmountMenuHandler(Menu menu, MenuAction action, int client, int item)
{
	if(action == MenuAction_Select)
	{
		if(IsDonateHttpPending(client))
			return 0;

		char amount[16];
		menu.GetItem(item, amount, sizeof(amount));
		if(StrEqual(amount, "web"))
		{
			ClearDonatePending(client);
			CancelDonateRemindTimer(client);
			ShowDonateWebToPlayer(client, "", "");
		}
		else
		{
			strcopy(g_sDonateAmount[client], sizeof(g_sDonateAmount[]), amount);
			g_sDonateMethod[client][0] = '\0';
			g_sDonateNote[client][0] = '\0';
			CancelDonateRemindTimer(client);
			ShowDonateMethodMenu(client);
		}
	}
	else if(action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void ShowDonateMethodMenu(int client)
{
	char title[64], wechat[32], alipay[32];
	Format(title, sizeof(title), "%T", "Join_AnneDonateMethodMenuTitle", client);
	Format(wechat, sizeof(wechat), "%T", "Join_AnneDonateMethodWeChat", client);
	Format(alipay, sizeof(alipay), "%T", "Join_AnneDonateMethodAlipay", client);

	Menu menu = new Menu(DonateMethodMenuHandler);
	menu.SetTitle(title);
	menu.AddItem("wechat", wechat);
	menu.AddItem("alipay", alipay);
	menu.ExitButton = true;
	menu.Display(client, 20);
}

bool IsDonateMethodAllowed(const char[] method)
{
	return StrEqual(method, "wechat", false) || StrEqual(method, "alipay", false);
}

bool IsDonateEmailValid(char[] email)
{
	TrimString(email);

	int length = strlen(email);
	if(length < 3)
		return false;

	int atPos = FindCharInString(email, '@');
	int lastAtPos = FindCharInString(email, '@', true);
	int dotPos = FindCharInString(email, '.', true);

	if(atPos <= 0 || atPos != lastAtPos)
		return false;
	if(dotPos <= atPos + 1 || dotPos >= length - 1)
		return false;

	for(int i = 0; i < length; i++)
	{
		if(IsCharSpace(email[i]))
			return false;
	}

	return true;
}

public int DonateMethodMenuHandler(Menu menu, MenuAction action, int client, int item)
{
	if(action == MenuAction_Select)
	{
		if(IsDonateHttpPending(client))
			return 0;

		char method[16];
		menu.GetItem(item, method, sizeof(method));
		strcopy(g_sDonateMethod[client], sizeof(g_sDonateMethod[]), method);
		ShowDonateWebToPlayer(client, g_sDonateAmount[client], method);
	}
	else if(action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void SubmitDonateFinishRequest(int client, const char[] amount, const char[] method, const char[] note, const char[] email)
{
	if(IsDonateHttpPending(client))
		return;

	char baseUrl[192], steam64[32], name[MAX_NAME_LENGTH];
	GetDonateBaseUrl(baseUrl, sizeof(baseUrl));
	GetClientName(client, name, sizeof(name));

	if(!GetClientAuthId(client, AuthId_SteamID64, steam64, sizeof(steam64), true))
	{
		CPrintToChat(client, "%t", "Join_AnneDonateUnableObtainSteamID64");
		return;
	}

	if(GetFeatureStatus(FeatureType_Native, "SteamWorks_CreateHTTPRequest") != FeatureStatus_Available)
	{
		CPrintToChat(client, "%t", "Join_AnneDonateSteamWorksNotAvailable");
		return;
	}

	Handle request = SteamWorks_CreateHTTPRequest(k_EHTTPMethodPOST, baseUrl);
	if(request == null)
	{
		CPrintToChat(client, "%t", "Join_AnneDonatePaymentCompletionPrompt");
		return;
	}

	SteamWorks_SetHTTPRequestAbsoluteTimeoutMS(request, DONATE_HTTP_TIMEOUT_MS);
	SteamWorks_SetHTTPRequestGetOrPostParameter(request, "direct_steam_id", steam64);
	SteamWorks_SetHTTPRequestGetOrPostParameter(request, "direct_name", name);
	SteamWorks_SetHTTPRequestGetOrPostParameter(request, "amount", amount);
	SteamWorks_SetHTTPRequestGetOrPostParameter(request, "method", method);
	SteamWorks_SetHTTPRequestGetOrPostParameter(request, "note", note);
	SteamWorks_SetHTTPRequestGetOrPostParameter(request, "email", email);
	SteamWorks_SetHTTPRequestGetOrPostParameter(request, "direct_email", email);
	SteamWorks_SetHTTPRequestGetOrPostParameter(request, "game", "1");
	SteamWorks_SetHTTPRequestGetOrPostParameter(request, "game_action", "paid");
	SteamWorks_SetHTTPRequestContextValue(request, GetClientUserId(client));
	SteamWorks_SetHTTPCallbacks(request, DonateFinishCompleted);

	g_bDonateHttpPending[client] = true;
	if(!SteamWorks_SendHTTPRequest(request))
	{
		g_bDonateHttpPending[client] = false;
		delete request;
		CPrintToChat(client, "%t", "Join_AnneDonatePaymentCompletionPrompt");
		return;
	}

	CancelDonateRemindTimer(client);
	CPrintToChat(client, "%t", "Join_AnneDonateRecordingPaymentCompletion");
}

public void DonateFinishCompleted(Handle request, bool failure, bool requestSuccessful, EHTTPStatusCode statusCode, any userid)
{
	int client = GetClientOfUserId(userid);
	bool httpFailed = failure || !requestSuccessful || statusCode < k_EHTTPStatusCode200OK || statusCode >= k_EHTTPStatusCode300MultipleChoices;

	if(1 <= client <= MaxClients)
	{
		g_bDonateHttpPending[client] = false;
		if(!httpFailed)
		{
			ClearDonatePending(client);
			CancelDonateRemindTimer(client);
		}
		else if(IsValidClient(client) && !IsFakeClient(client))
			RestartDonateRemindTimer(client);
	}

	if(IsValidClient(client) && !IsFakeClient(client))
	{
		if(httpFailed)
			CPrintToChat(client, "%t", "Join_AnneDonatePaymentCompletionPrompts", statusCode);
		else
			CPrintToChat(client, "%t", "Join_AnneDonatePaymentCompletionPromptSynchronized");
	}
	delete request;
}

void GetDonateBaseUrl(char[] baseUrl, int maxlen)
{
	GetConVarString(hCvarDonateUrl, baseUrl, maxlen);
	ReplaceString(baseUrl, maxlen, "/l4d2/sponsor/l4d2.php", "/sponsor/l4d2.php", false);
}

void LoadDonateConfig()
{
	g_iDonateOptionCount = 0;

	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), DONATE_CONFIG_FILE);

	KeyValues kv = new KeyValues("AnneDonate");
	if(kv.ImportFromFile(path) && kv.JumpToKey("items") && kv.GotoFirstSubKey())
	{
		do
		{
			if(g_iDonateOptionCount >= DONATE_MAX_OPTIONS)
				break;

			kv.GetString("amount", g_sDonateOptionAmount[g_iDonateOptionCount], sizeof(g_sDonateOptionAmount[]));
			kv.GetString("display", g_sDonateOptionDisplay[g_iDonateOptionCount], sizeof(g_sDonateOptionDisplay[]));
			if(g_sDonateOptionAmount[g_iDonateOptionCount][0] != '\0' && g_sDonateOptionDisplay[g_iDonateOptionCount][0] != '\0')
			{
				g_iDonateOptionCount++;
			}
		}
		while(kv.GotoNextKey());
	}
	delete kv;

	if(g_iDonateOptionCount == 0)
	{
		AddDefaultDonateOption("20", "20 元 / 30 天");
		AddDefaultDonateOption("100", "100 元 / 180 天");
		AddDefaultDonateOption("168", "168 元 / 365 天");
	}
}

void AddDefaultDonateOption(const char[] amount, const char[] display)
{
	if(g_iDonateOptionCount >= DONATE_MAX_OPTIONS)
		return;

	strcopy(g_sDonateOptionAmount[g_iDonateOptionCount], sizeof(g_sDonateOptionAmount[]), amount);
	strcopy(g_sDonateOptionDisplay[g_iDonateOptionCount], sizeof(g_sDonateOptionDisplay[]), display);
	g_iDonateOptionCount++;
}

stock void UrlEncode(const char[] input, char[] output, int maxlen)
{
	int written = 0;
	for(int i = 0; input[i] != '\0' && written < maxlen - 1; i++)
	{
		int c = input[i];
		if(c < 0)
			c += 256;

		if((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == '~')
		{
			output[written++] = view_as<char>(c);
		}
		else if(written < maxlen - 3)
		{
			Format(output[written], maxlen - written, "%%%02X", c);
			written += 3;
		}
		else
		{
			break;
		}
	}
	output[written] = '\0';
}

//判断特感是否已经满人
stock bool IsInfectTeamFull() 
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && GetClientTeam(i) == 3)
		{
			count ++;
		}
	}
	if(count >= FindConVar("z_max_player_zombies").IntValue){
		return true;
	}		
	else
	{
		return false;
	}
}

//判断生还是否已经满人
stock bool IsSuivivorTeamFull() 
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && GetClientTeam(i) == 2 && IsPlayerAlive(i) && IsFakeClient(i))
		{
			return false;
		}
	}
	return true;
}
//判断是否为生还者
stock bool IsSurvivor(int client) 
{
	if(client > 0 && client <= MaxClients && IsClientInGame(client) && GetClientTeam(client) == 2) 
	{
		return true;
	} 
	else 
	{
		return false;
	}
}

//判断是否为玩家再队伍里
stock bool IsValidPlayerInTeam(int client,int team)
{
	if(IsValidPlayer(client))
	{
		if(GetClientTeam(client)==team)
		{
			return true;
		}
	}
	return false;
}

stock bool IsValidPlayer(int client, bool AllowBot = true, bool AllowDeath = true)
{
	if (client < 1 || client > MaxClients)
		return false;
	if (!IsClientConnected(client) || !IsClientInGame(client))
		return false;
	if (!AllowBot)
	{
		if (IsFakeClient(client))
			return false;
	}

	if (!AllowDeath)
	{
		if (!IsPlayerAlive(client))
			return false;
	}	
	
	return true;
}

bool IsGettingUp(int client)
{
	if(!IsSurvivor(client) || !IsPlayerAlive(client))
		return false;

	PlayerAnimState anim = PlayerAnimState.FromPlayer(client);
	// Event flags also cover the frame before the main activity changes after release.
	if(anim.m_bIsPouncedOn || anim.m_bIsHitByCharger || anim.m_bIsPounded
		|| anim.m_bIsSlammedIntoWall || anim.m_bIsSlammedIntoGround || anim.m_bIsPunchedByTank)
		return true;

	// Activity IDs work across all survivor models, unlike model-specific sequences.
	switch(anim.GetMainActivity())
	{
		case L4D2_ACT_TERROR_POUNCED_TO_STAND,
			L4D2_ACT_TERROR_HIT_BY_TANKPUNCH,
			L4D2_ACT_TERROR_IDLE_FALL_FROM_TANKPUNCH,
			L4D2_ACT_TERROR_TANKPUNCH_LAND,
			L4D2_ACT_TERROR_HIT_BY_CHARGER,
			L4D2_ACT_TERROR_IDLE_FALL_FROM_CHARGERHIT,
			L4D2_ACT_TERROR_CHARGERHIT_LAND_SLOW,
			L4D2_ACT_TERROR_CHARGER_PUMMELED,
			L4D2_ACT_TERROR_SLAMMED_WALL,
			L4D2_ACT_TERROR_SLAMMED_GROUND:
			return true;
	}
	return false;
}

//判断生还者是否已经被控
stock bool IsPinned(int client) 
{
	bool bIsPinned = false;
	if (IsSurvivor(client)) 
	{
		if( GetEntPropEnt(client, Prop_Send, "m_tongueOwner") > 0 ) bIsPinned = true; // smoker
		if( GetEntPropEnt(client, Prop_Send, "m_pounceAttacker") > 0 ) bIsPinned = true; // hunter
		if( GetEntPropEnt(client, Prop_Send, "m_carryAttacker") > 0 ) bIsPinned = true; // charger carry
		if( GetEntPropEnt(client, Prop_Send, "m_pummelAttacker") > 0 ) bIsPinned = true; // charger pound
		if( GetEntPropEnt(client, Prop_Send, "m_jockeyAttacker") > 0 ) bIsPinned = true; // jockey
	}		
	return bIsPinned;
}
