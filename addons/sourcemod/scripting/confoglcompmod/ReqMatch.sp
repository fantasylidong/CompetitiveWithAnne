#if defined __reg_match_included
	#endinput
#endif
#define __reg_match_included

#define RM_DEBUG	   false
#define RM_MODULE_NAME "ReqMatch"
#include "includes/untracked_cvars.inc"

// Keep a second handle to the pre-match snapshot across plugin_manager reloads.
native ArrayList PM_GetMatchBaseline(int &svPure);
native bool PM_PrepareMatchRestore(ArrayList baseline, int svPure);
native bool PM_ClearStagedCfgs();
native bool PM_QueueStagedCfg(const char[] cfgRelPath);
native bool PM_IsStagedExecPending();
static ArrayList RM_MatchBaseline;
static int RM_BaselineSvPure = -1;

#define MAPRESTARTTIME 3.0
#define RESETMINTIME   60.0

static int RM_iAutoloadGeneration;
static bool RM_bInitialConfigQueued;

static bool
	RM_bDebugEnabled = RM_DEBUG,
	// RM_bMatchRequest[2] = {false, ...},
	RM_bIsMatchModeLoaded = false,
	RM_bIsAMatchActive	  = false,
	RM_bIsPluginsLoaded	  = false,
	RM_bIsMapRestarted	  = false,
	RM_bStagedLoadPending = false;

static Handle
	RM_hFwdMatchLoad   = null,
	RM_hFwdMatchUnload = null,
	RM_hFwdResetMode   = null;

static ConVar
	RM_hSbAllBotGame	   = null,
	RM_hDoRestart		   = null,
	// RM_hAllowVoting = null,
	RM_hReloaded		   = null,
	RM_hChangeMap		   = null,
	RM_hChangeMatch		   = null,
	RM_hAutoLoad		   = null,
	RM_hAutoCfg			   = null,
	RM_hConfigFile_On	   = null,
	RM_hConfigFile_Plugins = null,
	RM_hConfigFile_Off	   = null,
	RM_hUntrackedCvarResetFile = null,
	RM_hUntrackedCvarResetDebug = null;

void RM_APL()
{
	MarkNativeAsOptional("PM_GetMatchBaseline");
	MarkNativeAsOptional("PM_PrepareMatchRestore");
	MarkNativeAsOptional("PM_ClearStagedCfgs");
	MarkNativeAsOptional("PM_QueueStagedCfg");
	MarkNativeAsOptional("PM_IsStagedExecPending");
	RM_hFwdMatchLoad   = CreateGlobalForward("LGO_OnMatchModeLoaded", ET_Ignore);
	RM_hFwdMatchUnload = CreateGlobalForward("LGO_OnMatchModeUnloaded", ET_Ignore);
	RM_hFwdResetMode   = CreateGlobalForward("ResetMode", ET_Ignore);

	CreateNative("LGO_IsMatchModeLoaded", native_IsMatchModeLoaded);
}

void RM_OnModuleStart()
{
	HookEvent("player_connect_full", RM_Event_PlayerConnectFull, EventHookMode_Post);

	RM_hDoRestart		   = CreateConVarEx("match_restart", "1", "Sets whether the plugin will restart the map upon match mode being forced or requested", _, true, 0.0, true, 1.0);
	// RM_hAllowVoting = CreateConVarEx("match_allowvoting", "1", "Sets whether players can vote/request for match mode", _, true, 0.0, true, 1.0);
	RM_hAutoLoad		   = CreateConVarEx("match_autoload", "0", "Has match mode start up automatically when a player connects and the server is not in match mode", _, true, 0.0, true, 1.0);
	RM_hAutoCfg			   = CreateConVarEx("match_autoconfig", "", "Specify which config to load if the autoloader is enabled");
	RM_hConfigFile_On	   = CreateConVarEx("match_execcfg_on", "confogl.cfg", "Execute this config file upon match mode starts and every map after that.");
	// RM_hConfigFile_Plugins = CreateConVarEx("match_execcfg_plugins", "confogl_plugins.cfg", "Execute this config file upon match mode starts. This will only get executed once and meant for plugins that needs to be loaded."); //original
	RM_hConfigFile_Plugins = CreateConVarEx("match_execcfg_plugins", "generalfixes.cfg;confogl_plugins.cfg;sharedplugins.cfg", "Execute this config file upon match mode starts. This will only get executed once and meant for plugins that needs to be loaded.");	   // rework
	RM_hConfigFile_Off	   = CreateConVarEx("match_execcfg_off", "confogl_off.cfg", "Execute this config file upon match mode ends.");
	RM_hUntrackedCvarResetFile = CreateConVarEx("match_untracked_cvar_reset_file", RM_UNTRACKED_CVAR_RESET_PATH, "File under addons/sourcemod listing untracked cvars restored on resetmatch.");
	RM_hUntrackedCvarResetDebug = CreateConVarEx("match_untracked_cvar_reset_debug", "0", "Log untracked cvar reset details during resetmatch.", _, true, 0.0, true, 1.0);

	// RegConsoleCmd("sm_match", RM_Cmd_Match);
	RegAdminCmd("sm_forcematch", RM_Cmd_ForceMatch, ADMFLAG_CONFIG, "Forces the game to use match mode");
	RegAdminCmd("sm_fm", RM_Cmd_ForceMatch, ADMFLAG_CONFIG, "Forces the game to use match mode");
	RegAdminCmd("sm_resetmatch", RM_Cmd_ResetMatch, ADMFLAG_CONFIG, "Forces match mode to turn off REGRADLESS for always on or forced match");
	RegAdminCmd("sm_forcechangematch", RM_CMD_ChangeMatch, ADMFLAG_CONFIG, "Forces the match to be changed");
	RegAdminCmd("sm_fchmatch", RM_CMD_ChangeMatch, ADMFLAG_CONFIG, "Forces the match to be changed");

	RM_hSbAllBotGame = FindConVar("sb_all_bot_game");

	RM_hReloaded	 = FindConVarEx("match_reloaded");
	if (RM_hReloaded == null)
	{
		RM_hReloaded = CreateConVarEx("match_reloaded", "0", "DONT TOUCH THIS CVAR! This is to prevent match feature keep looping, however the plugin takes care of it. Don't change it!", FCVAR_DONTRECORD | FCVAR_UNLOGGED);
	}

	RM_hChangeMap = FindConVarEx("match_map");
	if (RM_hChangeMap == null)
	{
		RM_hChangeMap = CreateConVarEx("match_map", "", "DONT TOUCH THIS CVAR! This is to store the map that we'll be changing to", FCVAR_DONTRECORD | FCVAR_UNLOGGED);
	}

	RM_hChangeMatch = FindConVarEx("match_change");
	if (RM_hChangeMatch == null)
	{
		RM_hChangeMatch = CreateConVarEx("match_change", "", "DONT TOUCH THIS CVAR! This is to store the config that we'll be changing to", FCVAR_DONTRECORD | FCVAR_UNLOGGED);
	}

	if (RM_hReloaded.BoolValue)
	{
		if (RM_bDebugEnabled || IsDebugEnabled())
		{
			LogMessage("[%s] Plugin was reloaded from match mode, executing match load", RM_MODULE_NAME);
		}

		RM_bIsPluginsLoaded = true;
		RM_hReloaded.SetInt(0);
		if (GetFeatureStatus(FeatureType_Native, "PM_IsStagedExecPending") == FeatureStatus_Available && PM_IsStagedExecPending())
		{
			// Loads on a later frame, after the late-load OnMapStart, so there is no config to skip there.
			RM_bStagedLoadPending = true;
			RequestFrame(RM_Frame_FinishReloadedMatchLoad);
		}
		else
		{
			RM_bInitialConfigQueued = true;
			RM_Match_Load();
		}
		return;
	}

	// chmatch - unloading the old match mode reloaded us, now load the new one on the next frame
	// so sm plugins refresh and the incoming match unload/load do not share a single server tick.
	char sConfig[128];
	RM_hChangeMatch.GetString(sConfig, sizeof(sConfig));

	if (sConfig[0] != '\0')
	{
		if (RM_bDebugEnabled || IsDebugEnabled())
		{
			LogMessage("[%s] Plugin was reloaded by chmatch, loading %s", RM_MODULE_NAME, sConfig);
		}

		RM_hChangeMatch.SetString("");
		if (RM_UpdateCfgOn(sConfig))
		{
			RM_bStagedLoadPending = true;
			RequestFrame(RM_Frame_ChangeMatchLoad);
		}
	}
}

static void RM_Frame_ChangeMatchLoad(any data)
{
	RM_bStagedLoadPending = false;
	if (RM_bIsMatchModeLoaded)
		return;

	RM_Match_Load();
}

static void RM_Frame_FinishReloadedMatchLoad(any data)
{
	if (GetFeatureStatus(FeatureType_Native, "PM_IsStagedExecPending") == FeatureStatus_Available && PM_IsStagedExecPending())
	{
		RequestFrame(RM_Frame_FinishReloadedMatchLoad);
		return;
	}

	RM_bStagedLoadPending = false;
	if (RM_bIsMatchModeLoaded)
		return;

	RM_Match_Load();
}

void RM_OnMapStart()
{
	// Late-load OnMapStart follows the initial config queued by RM_OnModuleStart.
	if (RM_bInitialConfigQueued)
	{
		RM_bInitialConfigQueued = false;
		return;
	}

	if (!RM_bIsMatchModeLoaded)
	{
		return;
	}

	if (RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] New map, executing match config...", RM_MODULE_NAME);
	}

	RM_Match_Load();
}

void RM_OnMapEnd()
{
	RM_bInitialConfigQueued = false;
	// A queued autoload must not survive a map transition.
	RM_iAutoloadGeneration++;
}

static void RM_Event_PlayerConnectFull(Event event, const char[] name, bool dontBroadcast)
{
	if (!RM_hAutoLoad.BoolValue || RM_bIsAMatchActive || RM_bStagedLoadPending)
	{
		return;
	}

	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client == 0 || !IsClientInGame(client) || IsFakeClient(client))
	{
		return;
	}

	// PutInServer is too early to reload mode plugins during initial sign-on.
	// Wait for the final connection acknowledgement, then leave its callback.
	DataPack data = new DataPack();
	data.WriteCell(GetClientSerial(client));
	data.WriteCell(RM_iAutoloadGeneration);
	RequestFrame(RM_Frame_Autoload, data);
}

static void RM_Frame_Autoload(DataPack data)
{
	data.Reset();
	int client = GetClientFromSerial(data.ReadCell());
	int generation = data.ReadCell();
	delete data;

	if (generation != RM_iAutoloadGeneration || !RM_hAutoLoad.BoolValue || RM_bIsAMatchActive || RM_bStagedLoadPending)
	{
		return;
	}

	if (client == 0 || !IsClientInGame(client) || IsFakeClient(client))
	{
		return;
	}

	char buffer[128];
	RM_hAutoCfg.GetString(buffer, sizeof(buffer));
	TrimString(buffer);

	// Loading without a valid config only unloads the server's plugins, confogl included.
	if (buffer[0] == '\0' || !RM_UpdateCfgOn(buffer))
	{
		LogError("[%s] confogl_match_autoload is on, but confogl_match_autoconfig \"%s\" isn't a valid config. No match mode loaded.", RM_MODULE_NAME, buffer);
		return;
	}

	RM_Match_Load();
}

static void RM_Match_Load()
{
	if (RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] Match Load", RM_MODULE_NAME);
	}
	//RemoveCustomServerTag("hidden");

	if (!RM_bIsPluginsLoaded && !RM_HasPluginManager(0))
	{
		RM_hChangeMap.SetString("");
		return;
	}

	if (!RM_bIsAMatchActive)
	{
		RM_bIsAMatchActive = true;
	}

	char sBuffer[128];

	if (!RM_bIsPluginsLoaded)
	{
		if (RM_bDebugEnabled || IsDebugEnabled())
		{
			LogMessage("[%s] Loading plugins and reload self", RM_MODULE_NAME);
		}

		RM_hReloaded.SetInt(1);
		RM_hConfigFile_Plugins.GetString(sBuffer, sizeof(sBuffer));

		// ExecuteCfg(sBuffer); //original
		// rework
		char sPieces[32][256];
		int	 iNumPieces = ExplodeString(sBuffer, ";", sPieces, sizeof(sPieces), sizeof(sPieces[]));

		bool bStaged = GetFeatureStatus(FeatureType_Native, "PM_ClearStagedCfgs") == FeatureStatus_Available
			&& GetFeatureStatus(FeatureType_Native, "PM_QueueStagedCfg") == FeatureStatus_Available;
		if (bStaged)
		{
			PM_ClearStagedCfgs();
		}

		// Unlocking and Unloading Plugins (plugin_manager, last to first loaded, keeping protected plugins).
		ServerCommand("pm_unload_plugins match");

		// Loading Plugins (staged across frames via plugin_manager when available).
		for (int i = 0; i < iNumPieces; i++)
		{
			if (bStaged)
			{
				char sExecArg[PLATFORM_MAX_PATH];
				if (ResolveExecCfgArg(sPieces[i], sExecArg, sizeof(sExecArg)))
				{
					PM_QueueStagedCfg(sExecArg);
				}
			}
			else
			{
				ExecuteCfg(sPieces[i]);
			}
		}
		// rework end

		return;
	}

	if (!RM_bIsMatchModeLoaded && GetFeatureStatus(FeatureType_Native, "PM_GetMatchBaseline") == FeatureStatus_Available)
		RM_MatchBaseline = PM_GetMatchBaseline(RM_BaselineSvPure);

	RM_hSbAllBotGame.SetInt(1);
	RM_hConfigFile_On.GetString(sBuffer, sizeof(sBuffer));
	ExecuteCfg(sBuffer);

	if (RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] Match config executed", RM_MODULE_NAME);
	}

	if (RM_bIsMatchModeLoaded)
	{
		return;
	}

	if (RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] Setting match mode active", RM_MODULE_NAME);
	}

	RM_bIsMatchModeLoaded = true;
	IsPluginEnabled(true, true);

	//PrintToChatAll("\x01[\x05Confogl\x01] Match mode loaded!");
	CPrintToChatAll("%t", "ConfoglCompMod_CompetitionModeLoaded");

	// The cvar outlives us, so a map left in it would be used by every later match load.
	char sMap[PLATFORM_MAX_PATH];
	RM_hChangeMap.GetString(sMap, sizeof(sMap));
	RM_hChangeMap.SetString("");

	if (!RM_bIsMapRestarted && RM_hDoRestart.BoolValue)
	{
		if (strlen(sMap) > 0)
		  CPrintToChatAll("%t", "ConfoglCompMod_ChangeMap", sMap);
		else {
			GetCurrentMap(sMap, sizeof(sMap));
			CPrintToChatAll("%t", "ConfoglCompMod_RestartMap");

		}

		DataPack hDp;
		CreateDataTimer(MAPRESTARTTIME, RM_Match_MapRestart_Timer, hDp);
		hDp.WriteString(sMap);
	}

	if (RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] Match mode loaded!", RM_MODULE_NAME);
	}

	Call_StartForward(RM_hFwdMatchLoad);
	Call_Finish();
}

/*
	plugin_manager.smx does the unloading when a match loads, unloads or changes.
	Without it a match wouldn't load properly, so match loads and changes are refused instead.
*/
static bool RM_HasPluginManager(int client)
{
	if (CommandExists("pm_unload_plugins"))
	{
		return true;
	}

	LogError("[%s] plugin_manager.smx isn't loaded, match modes can't load, unload or change without it.", RM_MODULE_NAME);

	if (client > 0 && IsClientInGame(client))
	{
		CPrintToChat(client, "%t", "ConfoglCompMod_PluginManagerRequired");
	}
	else {
		PrintToServer("[Confogl] plugin_manager.smx is required to load or change match modes.");
	}

	return false;
}

static void RM_Match_Unload(bool bForced = false)
{
	RM_iAutoloadGeneration++;

	bool bIsHumansOnServer = IsHumansOnServer();

	if (!bIsHumansOnServer || bForced)
	{
		if (RM_bDebugEnabled || IsDebugEnabled())
		{
			LogMessage("[%s] Match is no longer active, sb_all_bot_game reset to 0, IsHumansOnServer %b, bForced %b", RM_MODULE_NAME, bIsHumansOnServer, bForced);
		}

		RM_bIsAMatchActive = false;
		//RM_hSbAllBotGame.SetInt(0);
	}

	if (bIsHumansOnServer && !bForced)
	{
		return;
	}

	if (RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] Unloading match mode...", RM_MODULE_NAME);
	}

	// Still unload the match, its plugins just stay loaded.
	RM_HasPluginManager(0);

	char sBuffer[128];
	RM_bIsMatchModeLoaded = false;
	IsPluginEnabled(true, false);
	RM_bIsMapRestarted	= false;
	RM_bIsPluginsLoaded = false;

	Call_StartForward(RM_hFwdMatchUnload);
	Call_Finish();

	Call_StartForward(RM_hFwdResetMode);
	Call_Finish();

	// A valid snapshot takes precedence. Do not fire change hooks with intermediate defaults.
	if (GetFeatureStatus(FeatureType_Native, "PM_PrepareMatchRestore") != FeatureStatus_Available
		|| !PM_PrepareMatchRestore(RM_MatchBaseline, RM_BaselineSvPure))
		RM_RestoreUntrackedCvars();
	delete RM_MatchBaseline;

	//PrintToChatAll("\x01[\x05Confogl\x01] Match mode unloaded!");
	CPrintToChatAll("%t", "ConfoglCompMod_CompetitionConfigurationUninstalled");
	//AddCustomServerTag("hidden");

	// Ends with "pm_unload_plugins refresh" exec runs a cfg's lines after everything already queued,
	// so the unload has to be in the cfg itself to come after the rest of it.
	RM_hConfigFile_Off.GetString(sBuffer, sizeof(sBuffer));
	ExecuteCfg(sBuffer);

	if (RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] Match mode unloaded!", RM_MODULE_NAME);
	}
}

static void RM_RestoreUntrackedCvars()
{
	char sPath[PLATFORM_MAX_PATH];
	File hFile = OpenUntrackedCvarFile(RM_hUntrackedCvarResetFile, sPath, sizeof(sPath));
	if (hFile == null)
	{
		if (RM_hUntrackedCvarResetDebug.BoolValue || RM_bDebugEnabled || IsDebugEnabled())
		{
			LogMessage("[%s] Untracked cvar reset file not found: %s", RM_MODULE_NAME, sPath);
		}

		return;
	}

	int iRestored = 0;
	int iMissing = 0;
	int iSkipped = 0;
	char sLine[256];
	char sCvar[128];

	while (!hFile.EndOfFile() && hFile.ReadLine(sLine, sizeof(sLine)))
	{
		if (!ParseResetCvarName(sLine, sCvar, sizeof(sCvar)))
		{
			iSkipped++;
			continue;
		}

		ConVar hCvar = FindConVar(sCvar);
		if (hCvar == null)
		{
			iMissing++;

			if (RM_hUntrackedCvarResetDebug.BoolValue || RM_bDebugEnabled || IsDebugEnabled())
			{
				LogMessage("[%s] Untracked cvar missing, skip reset: %s", RM_MODULE_NAME, sCvar);
			}

			continue;
		}

		if (hCvar.Flags & FCVAR_PROTECTED)
		{
			iSkipped++;
			continue;
		}
		hCvar.RestoreDefault();
		iRestored++;
	}

	delete hFile;

	if (RM_hUntrackedCvarResetDebug.BoolValue || RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] Untracked cvar reset complete: restored %d, missing %d, skipped %d", RM_MODULE_NAME, iRestored, iMissing, iSkipped);
	}
}

static Action RM_Match_MapRestart_Timer(Handle hTimer, DataPack hDp)
{
	ServerCommand("sm plugins load_lock");	  // rework

	if (RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] Restarting map...", RM_MODULE_NAME);
	}

	char sMap[PLATFORM_MAX_PATH];
	hDp.Reset();
	hDp.ReadString(sMap, sizeof(sMap));

	ForceChangeLevel(sMap, "Match restart");

	RM_bIsMapRestarted = true;

	return Plugin_Stop;
}

static bool RM_UpdateCfgOn(const char[] cfgfile)
{
	if (SetCustomCfg(cfgfile)) {
		//PrintToChatAll("\x01[\x05Confogl\x01] Using \"\x04%s\x01\" config.", cfgfile);
		CPrintToChatAll("%t", "ConfoglCompMod_LoadConfiguration", cfgfile);

		if (RM_bDebugEnabled || IsDebugEnabled())
		{
			LogMessage("[%s] Starting match on config %s", RM_MODULE_NAME, cfgfile);
		}

		return true;
	}

	return false;
}

static Action RM_Cmd_ForceMatch(int client, int args)
{
	if (RM_bIsMatchModeLoaded || RM_bStagedLoadPending)
	{
		return Plugin_Handled;
	}

	if (RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] Match mode forced to load!", RM_MODULE_NAME);
	}

	char sBuffer[128];
	GetCmdArg(1, sBuffer, sizeof(sBuffer));
	TrimString(sBuffer);

	// An empty name would load without a config, which only unloads the server's plugins.
	if (sBuffer[0] == '\0')
	{
		// SetCustomCfg(""); //old code
		// RM_Match_Load(); //old code

		if (client == 0)
		{
			PrintToServer("[Confogl] Please specify a config to load.");
		}
		else {
			// PrintToChat(client, "\x01[\x05Confogl\x01] Please specify a \x04config\x01 to load.");
			CPrintToChat(client, "%t", "ConfoglCompMod_SpecifyConfigLoad");
		}
		return Plugin_Handled;
	}

	if (!RM_HasPluginManager(client))
	{
		return Plugin_Handled;
	}

	char sMap[PLATFORM_MAX_PATH], sDisplayName[PLATFORM_MAX_PATH];

	if (args == 2)
	{
		GetCmdArg(2, sMap, sizeof(sMap));

		if (FindMap(sMap, sDisplayName, sizeof(sDisplayName)) == FindMap_NotFound)
		{
			if (client == 0)
			{
				PrintToServer("[Confogl] Map %s not found!", sMap);
			}
			else {
				CPrintToChat(client, "%t", "ConfoglCompMod_MapNotFound", sMap);
			}
			return Plugin_Handled;
		}

		GetMapDisplayName(sDisplayName, sDisplayName, sizeof(sDisplayName));
	}

	// Announces and stores the config, so the map has to be checked before it.
	// RM_UpdateCfgOn(sBuffer); //old code

	if (!RM_UpdateCfgOn(sBuffer))
	{
		if (client == 0)
		{
			PrintToServer("[Confogl] Config %s not found!", sBuffer);
		}
		else {
			// PrintToChat(client, "\x01[\x05Confogl\x01] Please specify a \"\x04%s\x01\" to load.", sBuffer);
			CPrintToChat(client, "%t", "ConfoglCompMod_ConfigNotFound", sBuffer);
		}

		return Plugin_Handled;
	}

	// Empty without a map argument, which drops the map of an earlier load that never finished.
	RM_hChangeMap.SetString(sDisplayName);

	RM_Match_Load();

	return Plugin_Handled;
}

static Action RM_Cmd_ResetMatch(int client, int args)
{
	if (!RM_bIsMatchModeLoaded)
	{
		return Plugin_Handled;
	}

	if (RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] Match mode forced to unload!", RM_MODULE_NAME);
	}

	RM_Match_Unload(true);

	return Plugin_Handled;
}

static Action RM_CMD_ChangeMatch(int client, int args)
{
	char sBuffer[128];

	if (!RM_bIsMatchModeLoaded)
	{
		// The old match is unloaded and we're about to be reloaded to load the new one,
		// or a load is already waiting for the match plugins.
		RM_hChangeMatch.GetString(sBuffer, sizeof(sBuffer));
		if (sBuffer[0] != '\0' || RM_bStagedLoadPending || RM_hReloaded.BoolValue)
		{
			return Plugin_Handled;
		}

		// Nothing to change from, so just load the match.
		return RM_Cmd_ForceMatch(client, args);
	}

	GetCmdArg(1, sBuffer, sizeof(sBuffer));
	TrimString(sBuffer);

	// An empty name would reset the running match's config path.
	if (sBuffer[0] == '\0')
	{
		if (client == 0)
		{
			PrintToServer("[Confogl] Please specify a config to load.");
		}
		else {
			CPrintToChat(client, "%t", "ConfoglCompMod_SpecifyConfigLoad");
		}
		return Plugin_Handled;
	}

	if (!RM_HasPluginManager(client))
	{
		return Plugin_Handled;
	}

	char sMap[PLATFORM_MAX_PATH], sDisplayName[PLATFORM_MAX_PATH];

	if (args == 2)
	{
		GetCmdArg(2, sMap, sizeof(sMap));

		if (FindMap(sMap, sDisplayName, sizeof(sDisplayName)) == FindMap_NotFound)
		{
			if (client == 0)
			{
				PrintToServer("[Confogl] Map %s not found!", sMap);
			}
			else {
				CPrintToChat(client, "%t", "ConfoglCompMod_MapNotFound", sMap);
			}
			return Plugin_Handled;
		}

		GetMapDisplayName(sDisplayName, sDisplayName, sizeof(sDisplayName));
	}

	// Validate the target without changing the old mode's confogl_off.cfg directory.
	char targetDir[PLATFORM_MAX_PATH];
	char sResolved[128];
	if (!ResolveCustomCfgDir(sBuffer, targetDir, sizeof(targetDir), sResolved, sizeof(sResolved)))
	{
		if (client == 0)
		{
			PrintToServer("[Confogl] Config %s not found!", sBuffer);
		}
		else {
			CPrintToChat(client, "%t", "ConfoglCompMod_ConfigNotFound", sBuffer);
		}

		return Plugin_Handled;
	}

	RM_hChangeMap.SetString(sDisplayName);

	if (RM_bDebugEnabled || IsDebugEnabled())
	{
		LogMessage("[%s] Match mode forced to unload! [Change in this case!]", RM_MODULE_NAME);
	}

	// The unload reloads every plugin, us included. RM_OnModuleStart then loads the new config.
	RM_hChangeMatch.SetString(sResolved);
	RM_Match_Unload(true);

	return Plugin_Handled;
}

/*static Action RM_Cmd_Match(int client, int args)
{
	if (RM_bIsMatchModeLoaded || (!IsVersus() && !IsScavenge()) || !RM_hAllowVoting.BoolValue) {
		return Plugin_Handled;
	}

	int iTeam = GetClientTeam(client);
	if ((iTeam == L4D2Team_Survivor || iTeam == L4D2Team_Infected) && !RM_bMatchRequest[iTeam - 2]) {
		RM_bMatchRequest[iTeam - 2] = true;
	} else {
		return Plugin_Handled;
	}

	if (RM_bMatchRequest[0] && RM_bMatchRequest[1]) {
		//PrintToChatAll("\x01[\x05Confogl\x01] Both teams have agreed to start a competitive match!");
		CPrintToChatAll("{blue}[{default}Confogl{blue}]{default} Both teams have agreed to start a competitive match!");

		RM_Match_Load();
	} else if (RM_bMatchRequest[0] || RM_bMatchRequest[1]) {
		//PrintToChatAll("\x01[\x05Confogl\x01] The \x04%s\x01 have requested to start a competitive match. The \x04%s\x01 must accept with match command!",
								//g_sTeamName[iTeam + 4], g_sTeamName[iTeam + 3]);
		CPrintToChatAll("{blue}[{default}Confogl{blue}]{default} The {olive}%s{default} have requested to start a competitive match. The {olive}%s{default} must accept with match command!", \
								g_sTeamName[iTeam + 4], g_sTeamName[iTeam + 3]);

		if (args > 0) { // cfgfile specified
			char sBuffer[128];
			GetCmdArg(1, sBuffer, sizeof(sBuffer));
			RM_UpdateCfgOn(sBuffer);
		} else {
			SetCustomCfg("");
		}

		CreateTimer(30.0, RM_MatchRequestTimeout);
	}

	return Plugin_Handled;
}

static Action RM_MatchRequestTimeout(Handle hTimer)
{
	RM_ResetMatchRequest();

	return Plugin_Stop;
}*/

void RM_OnClientDisconnect(int client)
{
	if (!RM_bIsMatchModeLoaded || IsFakeClient(client))
	{
		return;
	}

	CreateTimer(RESETMINTIME, RM_MatchResetTimer);
}

static Action RM_MatchResetTimer(Handle hTimer)
{
	RM_Match_Unload();

	return Plugin_Stop;
}

/*static void RM_ResetMatchRequest()
{
	RM_hConfigFile_On.RestoreDefault();

	RM_bMatchRequest[0] = false;
	RM_bMatchRequest[1] = false;
}*/

stock bool IsAMatchActive()
{
	return RM_bIsAMatchActive;
}

static int native_IsMatchModeLoaded(Handle plugin, int numParams)
{
	return RM_bIsMatchModeLoaded;
}
