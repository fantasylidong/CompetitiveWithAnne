#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#undef REQUIRE_PLUGIN
#include <confogl>
#define REQUIRE_PLUGIN
#include "confoglcompmod/includes/untracked_cvars.inc"

#define PLUGIN_VERSION "1.1.0"
#define UNLOAD_BATCH 32
#define CVAR_NAME_MAXLEN 128
#define CVAR_VALUE_MAXLEN 256
#define BOUND_EPSILON 0.0001

enum struct BaselineEntry
{
	char name[CVAR_NAME_MAXLEN];
	char value[CVAR_VALUE_MAXLEN];
	bool existed;
	bool hasMin;
	float minVal;
	bool hasMax;
	float maxVal;
}

ArrayList
	g_aProtected,
	g_aUnloadQueue,
	g_aBaseline;

ConVar
	g_cvCvarRestoreEnable,
	g_cvCvarRestoreDebug,
	g_cvBaselineSvPure,
	g_cvRefreshExecCfg;

// sv_pure is an engine command, not a ConVar. Unknown levels must not be guessed.
int g_iLastSvPure = -1;
int g_iMatchSvPure = -1;

int g_iNextUnload;
bool
	g_bFinalizing = false,
	g_bRefresh = false,
	g_bInMatch = false;

public Plugin myinfo =
{
	name = "Plugin Manager",
	author = "Sir (heavily influenced by keyCat), Anne",
	version = PLUGIN_VERSION,
	description = "Unloads plugins from last to first loaded while keeping a protected list loaded and restoring pre-match ConVars.",
	url = "https://github.com/SirPlease/L4D2-Competitive-Rework"
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax)
{
	CreateNative("PM_GetMatchBaseline", Native_GetMatchBaseline);
	CreateNative("PM_PrepareMatchRestore", Native_PrepareMatchRestore);
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_aProtected = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
	g_aUnloadQueue = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
	AddCommandListener(OnSvPure, "sv_pure");

	g_cvCvarRestoreEnable = CreateConVar(
		"pm_cvar_restore_enable", "1",
		"Restore listed ConVar values and bounds after match unload, before refreshing plugins.",
		FCVAR_NONE, true, 0.0, true, 1.0
	);
	g_cvCvarRestoreDebug = CreateConVar(
		"pm_cvar_restore_debug", "0",
		"Log pre-match ConVar capture and restore details.",
		FCVAR_NONE, true, 0.0, true, 1.0
	);
	g_cvBaselineSvPure = CreateConVar(
		"pm_baseline_sv_pure", "-2",
		"sv_pure on match unload (-2 uses the last observed pre-match level, -1 skips, 0-2 override).",
		FCVAR_NONE, true, -2.0, true, 2.0
	);
	g_cvRefreshExecCfg = CreateConVar(
		"pm_refresh_execcfg", "anne_p.cfg",
		"Optional semicolon-separated cfg files under cfg/ executed after sm plugins refresh when not switching match modes.",
		FCVAR_NONE
	);

	// Gotta protect ourself of course.
	char sSelf[PLATFORM_MAX_PATH];
	GetPluginFilename(null, sSelf, sizeof(sSelf));
	Protect(sSelf);

	RegServerCmd("pm_unload_plugins", Cmd_UnloadPlugins, "pm_unload_plugins [match|refresh] - Unloads every unprotected plugin from last to first loaded, restores ConVar baseline, then reloads auto-load plugins if \"refresh\" is given.");
	RegServerCmd("pm_protect", Cmd_Protect, "pm_protect <plugin> - Keeps a plugin loaded through pm_unload_plugins.");
	RegServerCmd("pm_protect_list", Cmd_ProtectList, "Lists the protected plugins.");
	RegServerCmd("pm_cvar_baseline_capture", Cmd_CaptureBaseline, "pm_cvar_baseline_capture [force] - Captures the listed ConVars outside a match.");
	RegServerCmd("pm_cvar_baseline_restore", Cmd_RestoreBaseline, "pm_cvar_baseline_restore - Restores the listed ConVars outside a match.");
	RegServerCmd("pm_cvar_baseline_diff", Cmd_DiffBaseline, "pm_cvar_baseline_diff [limit] - Lists differences from the pre-match snapshot.");

	// Check out the .cfg file for instructions
	ServerCommand("exec protectedplugins.cfg");
}

bool IsMatchBusy()
{
	return g_bInMatch || g_bFinalizing || IsMatchModeLoadedSafe() || IsChangeMatchPending();
}

Action OnSvPure(int client, const char[] command, int args)
{
	if (client == 0 && args == 1 && !IsMatchBusy())
	{
		char level[16];
		GetCmdArg(1, level, sizeof(level));
		if (level[0] >= '0' && level[0] <= '2' && level[1] == '\0')
			g_iLastSvPure = level[0] - '0';
	}
	return Plugin_Continue;
}

public void LGO_OnMatchModeUnloaded()
{
	// A manual snapshot or a previous match is not a valid substitute after a late load.
	if (!g_bInMatch)
	{
		delete g_aBaseline;
		g_iMatchSvPure = -1;
	}
	g_bInMatch = true;
}

int Native_GetMatchBaseline(Handle plugin, int numParams)
{
	if (!g_bInMatch || g_aBaseline == null)
		return 0;

	SetNativeCellRef(1, g_iMatchSvPure);
	return view_as<int>(CloneHandle(g_aBaseline, plugin));
}

int Native_PrepareMatchRestore(Handle plugin, int numParams)
{
	// A manager reloaded during the match can recover the original handle from Confogl.
	ArrayList saved = view_as<ArrayList>(GetNativeCell(1));
	if (g_aBaseline == null && saved != null && saved.BlockSize == sizeof(BaselineEntry))
	{
		g_aBaseline = view_as<ArrayList>(CloneHandle(saved));
		g_iMatchSvPure = GetNativeCell(2);
		g_iLastSvPure = g_iMatchSvPure;
	}
	return g_cvCvarRestoreEnable.BoolValue && g_aBaseline != null;
}

Action Cmd_UnloadPlugins(int args)
{
	char sArg[16];
	GetCmdArg(1, sArg, sizeof(sArg));

	// "continue" and "finalize" are our own queued continuations.
	if (StrEqual(sArg, "continue", false))
		UnloadNextBatch();
	else if (StrEqual(sArg, "finalize", false))
		FinalizeUnload();
	else
	{
		if (g_bFinalizing || g_iNextUnload > 0)
			return Plugin_Handled;

		bool entering = StrEqual(sArg, "match", false);
		if (entering)
		{
			ConVar reloading = FindConVar("confogl_match_reloaded");
			if (reloading == null || !reloading.BoolValue || IsMatchBusy())
				return Plugin_Handled;

			CaptureCvarBaseline();
			g_bInMatch = true;
		}
		StartUnload(StrEqual(sArg, "refresh", false), entering);
	}

	return Plugin_Handled;
}

Action Cmd_Protect(int args)
{
	if (args < 1)
	{
		PrintToServer("[Plugin Manager] Usage: pm_protect <plugin>");
		return Plugin_Handled;
	}

	char sArg[PLATFORM_MAX_PATH];
	GetCmdArg(1, sArg, sizeof(sArg));
	Protect(sArg);

	return Plugin_Handled;
}

Action Cmd_ProtectList(int args)
{
	PrintToServer("[Plugin Manager] %d protected plugin(s):", g_aProtected.Length);

	char sEntry[PLATFORM_MAX_PATH];
	for (int i = 0; i < g_aProtected.Length; i++)
	{
		g_aProtected.GetString(i, sEntry, sizeof(sEntry));
		PrintToServer("- %s", sEntry);
	}

	return Plugin_Handled;
}

Action Cmd_CaptureBaseline(int args)
{
	char arg[16];
	GetCmdArg(1, arg, sizeof(arg));
	if (IsMatchBusy())
		PrintToServer("[Plugin Manager] Cannot capture during a match or transition.");
	else if (g_aBaseline != null && !StrEqual(arg, "force", false) && !StrEqual(arg, "1"))
		PrintToServer("[Plugin Manager] Snapshot exists. Pass 'force' to recapture.");
	else
	{
		CaptureCvarBaseline();
		PrintToServer("[Plugin Manager] Captured %d entries.", g_aBaseline.Length);
	}
	return Plugin_Handled;
}

Action Cmd_RestoreBaseline(int args)
{
	if (IsMatchBusy())
		PrintToServer("[Plugin Manager] Cannot restore during a match or transition.");
	else if (g_aBaseline == null)
		PrintToServer("[Plugin Manager] No snapshot available.");
	else
		RestoreCvarBaseline();
	return Plugin_Handled;
}

Action Cmd_DiffBaseline(int args)
{
	if (g_aBaseline == null)
	{
		PrintToServer("[Plugin Manager] No snapshot available.");
		return Plugin_Handled;
	}

	char arg[16];
	GetCmdArg(1, arg, sizeof(arg));
	int limit = StringToInt(arg);
	CompareCvarBaseline(false, limit > 0 ? limit : 50);
	return Plugin_Handled;
}

void StartUnload(bool bRefresh, bool entering)
{
	g_aUnloadQueue.Clear();
	g_bRefresh = bRefresh;
	// A direct pm_unload_plugins during a match must also release the snapshot.
	g_bFinalizing = bRefresh || (g_bInMatch && !entering);

	char sFilename[PLATFORM_MAX_PATH];
	Handle hIterator = GetPluginIterator();

	while (MorePlugins(hIterator))
	{
		Handle hPlugin = ReadPlugin(hIterator);
		GetPluginFilename(hPlugin, sFilename, sizeof(sFilename));

		// A protected plugin that errored is unloaded too, so it'll load fresh again.
		if (!IsProtected(sFilename) || GetPluginStatus(hPlugin) > Plugin_Paused)
			g_aUnloadQueue.PushString(sFilename);
	}

	delete hIterator;
	g_iNextUnload = g_aUnloadQueue.Length;

	ServerCommand("sm plugins load_unlock");
	UnloadNextBatch();
}

void UnloadNextBatch()
{
	char sFilename[PLATFORM_MAX_PATH];

	for (int i = 0; i < UNLOAD_BATCH && g_iNextUnload > 0; i++)
	{
		g_aUnloadQueue.GetString(--g_iNextUnload, sFilename, sizeof(sFilename));
		ServerCommand("sm plugins unload %s", sFilename);
	}

	if (g_iNextUnload > 0)
		ServerCommand("pm_unload_plugins continue");
	else if (g_bFinalizing)
		ServerCommand("pm_unload_plugins finalize");
	else
		g_aUnloadQueue.Clear();
}

void FinalizeUnload(any retry = 0)
{
	if (!g_bFinalizing || g_iNextUnload > 0)
		return;

	// command_buffer may defer a long unload command to the next frame on overflow.
	Handle iterator = GetPluginIterator();
	char filename[PLATFORM_MAX_PATH];
	while (MorePlugins(iterator))
	{
		GetPluginFilename(ReadPlugin(iterator), filename, sizeof(filename));
		if (g_aUnloadQueue.FindString(filename) == -1)
			continue;

		if (!retry)
		{
			delete iterator;
			RequestFrame(FinalizeUnload, 1);
			return;
		}
		LogError("[Plugin Manager] Plugin still loaded after unload: %s", filename);
	}
	delete iterator;
	g_aUnloadQueue.Clear();

	if (g_bInMatch && g_cvCvarRestoreEnable.BoolValue)
		RestoreCvarBaseline();

	g_bInMatch = false;
	g_bFinalizing = false;
	if (!g_bRefresh)
		return;

	g_bRefresh = false;
	ServerCommand("sm plugins refresh");
	if (!IsChangeMatchPending())
		ExecRefreshConfigs();
}

void CaptureCvarBaseline()
{
	delete g_aBaseline;
	g_aBaseline = new ArrayList(sizeof(BaselineEntry));
	g_iMatchSvPure = g_iLastSvPure;

	// These may be set by the server or changed by plugins outside Confogl tracking.
	// Never fall back to engine defaults for them when a pre-match value is missing.
	static const char snapshotOnly[][] =
	{
		"sb_all_bot_game", "sv_alltalk", "l4d_ready_enabled",
		"confogl_match_execcfg_on", "confogl_match_execcfg_off", "confogl_match_restart",
		"sv_mincmdrate", "sv_minupdaterate", "sv_gravity", "sv_multiplayer_maxtempentities",
		"sv_lagcompensationforcerestore", "nb_player_stop", "versus_force_start_time",
		"z_tank_throw_force", "z_tank_throw_interval", "tank_throw_min_interval",
		"z_pounce_crouch_delay", "z_pounce_silence_range", "hunter_leap_away_give_up_range",
		"hunter_pounce_ready_range", "hunter_pounce_max_loft_angle", "hunter_committed_attack_range"
	};
	for (int i = 0; i < sizeof(snapshotOnly); i++)
		CaptureCvar(snapshotOnly[i], false);

	char path[PLATFORM_MAX_PATH], line[256], name[CVAR_NAME_MAXLEN];
	File file = OpenUntrackedCvarFile(FindConVar("confogl_match_untracked_cvar_reset_file"), path, sizeof(path));
	if (file == null)
	{
		LogError("[Plugin Manager] Cannot read %s, only explicit pre-match values will be restored.", path);
		return;
	}

	while (file.ReadLine(line, sizeof(line)))
	{
		if (ParseResetCvarName(line, name, sizeof(name)))
			CaptureCvar(name, true);
	}
	delete file;
	if (g_cvCvarRestoreDebug.BoolValue)
		LogMessage("[Plugin Manager] Captured %d entries, sv_pure=%d", g_aBaseline.Length, g_iMatchSvPure);
}

void CaptureCvar(const char[] name, bool resetIfNew)
{
	BaselineEntry entry;
	ConVar cv = FindConVar(name);
	entry.existed = cv != null;
	if (entry.existed)
	{
		if (cv.Flags & FCVAR_PROTECTED)
			return;
		cv.GetString(entry.value, sizeof(entry.value));
		entry.hasMin = cv.GetBounds(ConVarBound_Lower, entry.minVal);
		entry.hasMax = cv.GetBounds(ConVarBound_Upper, entry.maxVal);
	}
	else if (!resetIfNew)
		return;

	strcopy(entry.name, sizeof(entry.name), name);
	g_aBaseline.PushArray(entry, sizeof(entry));
}

void RestoreCvarBaseline()
{
	if (g_aBaseline != null)
		CompareCvarBaseline(true, 0);

	int level = g_cvBaselineSvPure.IntValue;
	if (level == -2)
		level = g_iMatchSvPure;
	if (level >= 0)
	{
		g_iLastSvPure = level;
		ServerCommand("sv_pure %d", level);
	}
}

void CompareCvarBaseline(bool restore, int limit)
{
	int values, defaults, bounds, printed;
	bool debug = g_cvCvarRestoreDebug.BoolValue;
	BaselineEntry entry;
	char current[CVAR_VALUE_MAXLEN];
	for (int i = 0; i < g_aBaseline.Length; i++)
	{
		g_aBaseline.GetArray(i, entry, sizeof(entry));
		ConVar cv = FindConVar(entry.name);
		if (cv == null || (cv.Flags & FCVAR_PROTECTED))
			continue;

		// Restore bounds first so a stale limit cannot clamp the saved value.
		bool lowerChanged, upperChanged;
		if (entry.existed)
		{
			float low, high;
			bool hasMin = cv.GetBounds(ConVarBound_Lower, low);
			bool hasMax = cv.GetBounds(ConVarBound_Upper, high);
			lowerChanged = hasMin != entry.hasMin || (hasMin && FloatAbs(low - entry.minVal) > BOUND_EPSILON);
			upperChanged = hasMax != entry.hasMax || (hasMax && FloatAbs(high - entry.maxVal) > BOUND_EPSILON);
			if (lowerChanged || upperChanged)
			{
				bounds++;
				if (restore)
				{
					if (lowerChanged)
						cv.SetBounds(ConVarBound_Lower, entry.hasMin, entry.minVal);
					if (upperChanged)
						cv.SetBounds(ConVarBound_Upper, entry.hasMax, entry.maxVal);
				}
				else if (printed++ < limit)
					PrintToServer("[Plugin Manager] [bounds] %s: (%d:%.3f, %d:%.3f) -> (%d:%.3f, %d:%.3f)",
						entry.name, hasMin, low, hasMax, high, entry.hasMin, entry.minVal, entry.hasMax, entry.maxVal);
			}
		}
		else
			cv.GetDefault(entry.value, sizeof(entry.value));

		cv.GetString(current, sizeof(current));
		if (StrEqual(current, entry.value))
			continue;

		if (entry.existed)
			values++;
		else
			defaults++;

		if (restore)
		{
			if (entry.existed)
				cv.SetString(entry.value);
			else
				cv.RestoreDefault();
			if (debug)
				LogMessage("[Plugin Manager] %s: \"%s\" -> \"%s\"", entry.name, current, entry.value);
		}
		else if (printed++ < limit)
			PrintToServer("[Plugin Manager] %s: \"%s\" -> \"%s\"", entry.name, current, entry.value);
	}

	if (!restore || debug)
		PrintToServer("[Plugin Manager] %s: values=%d, plugin defaults=%d, bounds=%d.",
			restore ? "Restored" : "Differences", values, defaults, bounds);
}

void ExecRefreshConfigs()
{
	char sRaw[256];
	g_cvRefreshExecCfg.GetString(sRaw, sizeof(sRaw));
	TrimString(sRaw);
	if (sRaw[0] == '\0')
		return;

	char sPieces[8][PLATFORM_MAX_PATH];
	int iCount = ExplodeString(sRaw, ";", sPieces, sizeof(sPieces), sizeof(sPieces[]));
	char sAbsPath[PLATFORM_MAX_PATH];

	for (int i = 0; i < iCount; i++)
	{
		TrimString(sPieces[i]);
		if (!sPieces[i][0] || StrContains(sPieces[i], "\"") != -1
			|| StrContains(sPieces[i], "\n") != -1 || StrContains(sPieces[i], "\r") != -1)
			continue;

		BuildPath(Path_SM, sAbsPath, sizeof(sAbsPath), "../../cfg/%s", sPieces[i]);
		if (!FileExists(sAbsPath))
			continue;

		ServerCommand("exec \"%s\"", sPieces[i]);
	}
}

bool IsMatchModeLoadedSafe()
{
	return GetFeatureStatus(FeatureType_Native, "LGO_IsMatchModeLoaded") == FeatureStatus_Available
		&& LGO_IsMatchModeLoaded();
}

bool IsChangeMatchPending()
{
	ConVar cv = FindConVar("confogl_match_change");
	if (cv == null)
		return false;

	char sNext[128];
	cv.GetString(sNext, sizeof(sNext));
	TrimString(sNext);
	return sNext[0] != '\0';
}

void Protect(const char[] sPlugin)
{
	char sPath[PLATFORM_MAX_PATH];
	NormalizePath(sPlugin, sPath, sizeof(sPath));

	if (sPath[0] == '\0' || IsProtected(sPath))
		return;

	g_aProtected.PushString(sPath);
}

bool IsProtected(const char[] sPlugin)
{
	char sPath[PLATFORM_MAX_PATH], sEntry[PLATFORM_MAX_PATH];
	NormalizePath(sPlugin, sPath, sizeof(sPath));

	for (int i = 0; i < g_aProtected.Length; i++)
	{
		g_aProtected.GetString(i, sEntry, sizeof(sEntry));

		if (StrEqual(sEntry, sPath, false))
			return true;
	}

	return false;
}

/*
	Plugins are matched by their path inside 'plugins/'
	to prevent possible issues with server owners having the plugin in multiple folders.
*/
void NormalizePath(const char[] sPath, char[] sOut, int iLen)
{
	strcopy(sOut, iLen, sPath);
	TrimString(sOut);
	ReplaceString(sOut, iLen, "\\", "/");

	int iPathLen = strlen(sOut);
	if (iPathLen > 0 && (iPathLen < 4 || !StrEqual(sOut[iPathLen - 4], ".smx", false)))
		StrCat(sOut, iLen, ".smx");
}
