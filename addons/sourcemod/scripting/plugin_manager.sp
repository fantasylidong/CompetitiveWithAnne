#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#undef REQUIRE_PLUGIN
#include <confogl>
#define REQUIRE_PLUGIN
#include "confoglcompmod/includes/untracked_cvars.inc"

#define PLUGIN_VERSION "1.2.6"
#define UNLOAD_BATCH 16
#define STAGED_LOAD_BATCH 16
#define MAX_UNLOAD_WAIT_FRAMES 60
#define REISSUE_UNLOAD_WAIT_FRAME 20
#define BATCH_ACK_TIMEOUT 3.0
#define STAGED_CMD_MAXLEN 512
#define STAGED_EXEC_MAX_DEPTH 8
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
	g_aStagedCmds,
	g_aBaseline;

ConVar
	g_cvCvarRestoreEnable,
	g_cvCvarRestoreDebug,
	g_cvBaselineSvPure,
	g_cvRefreshExecCfg,
	g_cvMatchPostExecCfg,
	g_cvHibernateWhenEmpty;

// sv_pure is an engine command, not a ConVar. Unknown levels must not be guessed.
int g_iLastSvPure = -1;
int g_iMatchSvPure = -1;

Handle g_hAckWatchdog;

int g_iNextUnload;
int g_iNextStaged;
int g_iBatchToken;
int g_iExpectedAckToken;
int g_iUnloadWaitFrames;
bool
	g_bUnloading = false,
	g_bFinalizing = false,
	g_bRefresh = false,
	g_bInMatch = false,
	g_bExecutingStaged = false,
	g_bWaitingUnloadAck = false,
	g_bWaitingStagedAck = false,
	g_bReissuedUnload = false,
	g_bInterruptedByMapChange = false;

public Plugin myinfo =
{
	name = "Plugin Manager",
	author = "Sir (heavily influenced by keyCat), Anne",
	version = PLUGIN_VERSION,
	description = "Unloads plugins from last to first loaded while keeping a protected list loaded and restoring pre-match ConVars.",
	url = "https://github.com/SirPlease/L4D2-Competitive-Rework"
};

void EnsureStagedCmds()
{
	if (g_aStagedCmds == null)
		g_aStagedCmds = new ArrayList(ByteCountToCells(STAGED_CMD_MAXLEN));
}

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax)
{
	EnsureStagedCmds();
	CreateNative("PM_GetMatchBaseline", Native_GetMatchBaseline);
	CreateNative("PM_PrepareMatchRestore", Native_PrepareMatchRestore);
	CreateNative("PM_ClearStagedCfgs", Native_ClearStagedCfgs);
	CreateNative("PM_QueueStagedCfg", Native_QueueStagedCfg);
	CreateNative("PM_IsStagedExecPending", Native_IsStagedExecPending);
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_aProtected = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
	g_aUnloadQueue = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
	EnsureStagedCmds();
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
		"pm_refresh_execcfg", "anne_p.cfg;sourcemod/player_weapon_attrs_autoload.cfg",
		"Optional semicolon-separated cfg files under cfg/ executed after sm plugins refresh when not switching match modes.",
		FCVAR_NONE
	);
	g_cvMatchPostExecCfg = CreateConVar(
		"pm_match_post_execcfg", "sourcemod/player_weapon_attrs_autoload.cfg",
		"Optional semicolon-separated cfg files under cfg/ appended to staged match plugin loads when present.",
		FCVAR_NONE
	);

	// Gotta protect ourself of course.
	char sSelf[PLATFORM_MAX_PATH];
	GetPluginFilename(null, sSelf, sizeof(sSelf));
	Protect(sSelf);
	Protect("linux_auto_restart.smx");

	RegServerCmd("pm_unload_plugins", Cmd_UnloadPlugins, "pm_unload_plugins [match|refresh] - Unloads every unprotected plugin from last to first loaded, restores ConVar baseline, then reloads auto-load plugins if \"refresh\" is given.");
	RegServerCmd("pm_protect", Cmd_Protect, "pm_protect <plugin> - Keeps a plugin loaded through pm_unload_plugins.");
	RegServerCmd("pm_protect_list", Cmd_ProtectList, "Lists the protected plugins.");
	RegServerCmd("pm_cvar_baseline_capture", Cmd_CaptureBaseline, "pm_cvar_baseline_capture [force] - Captures the listed ConVars outside a match.");
	RegServerCmd("pm_cvar_baseline_restore", Cmd_RestoreBaseline, "pm_cvar_baseline_restore - Restores the listed ConVars outside a match.");
	RegServerCmd("pm_cvar_baseline_diff", Cmd_DiffBaseline, "pm_cvar_baseline_diff [limit] - Lists differences from the pre-match snapshot.");

	// Check out the .cfg file for instructions
	ServerCommand("exec protectedplugins.cfg");

	g_cvHibernateWhenEmpty = FindConVar("sv_hibernate_when_empty");
	EnsureNoHibernate();
}

public void OnMapStart()
{
	EnsureNoHibernate();
	if (!g_bInterruptedByMapChange)
		return;

	g_bInterruptedByMapChange = false;
	ConVar reloading = FindConVar("confogl_match_reloaded");
	if (reloading != null)
		reloading.SetInt(0);
	ServerCommand("sm plugins load_unlock");
	ServerCommand("sm plugins refresh");
	ExecRefreshConfigs();
}

public void OnMapEnd()
{
	delete g_hAckWatchdog;

	bool interrupted = g_bUnloading
		|| g_bWaitingUnloadAck
		|| g_bFinalizing
		|| g_bExecutingStaged
		|| g_bWaitingStagedAck
		|| g_iNextUnload > 0
		|| (g_aStagedCmds != null && g_iNextStaged < g_aStagedCmds.Length);

	if (!interrupted)
		return;

	LogError("[Plugin Manager] Map changed while plugin transition was in progress (unloading=%d finalizing=%d refresh=%d staged=%d); scheduling recovery refresh on next map.",
		g_bUnloading, g_bFinalizing, g_bRefresh, g_bExecutingStaged);

	if (g_aUnloadQueue != null)
		g_aUnloadQueue.Clear();
	if (g_aStagedCmds != null)
		g_aStagedCmds.Clear();

	g_iNextUnload = 0;
	g_iNextStaged = 0;
	g_iUnloadWaitFrames = 0;
	g_bUnloading = false;
	g_bWaitingUnloadAck = false;
	g_bFinalizing = false;
	g_bRefresh = false;
	g_bExecutingStaged = false;
	g_bWaitingStagedAck = false;
	g_bReissuedUnload = false;
	g_bInMatch = false;
	g_bInterruptedByMapChange = true;
}

void EnsureNoHibernate()
{
	if (g_cvHibernateWhenEmpty == null)
		g_cvHibernateWhenEmpty = FindConVar("sv_hibernate_when_empty");
	if (g_cvHibernateWhenEmpty != null && g_cvHibernateWhenEmpty.IntValue != 0)
		g_cvHibernateWhenEmpty.IntValue = 0;
}

public void OnPluginEnd()
{
	delete g_hAckWatchdog;
}

bool IsMatchBusy()
{
	return g_bInMatch || g_bUnloading || g_bWaitingUnloadAck || g_bFinalizing || g_bExecutingStaged || g_bWaitingStagedAck || IsMatchModeLoadedSafe() || IsChangeMatchPending();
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
	return (g_cvCvarRestoreEnable == null || g_cvCvarRestoreEnable.BoolValue) && g_aBaseline != null;
}

int Native_ClearStagedCfgs(Handle plugin, int numParams)
{
	if (g_bExecutingStaged)
		return 0;

	EnsureStagedCmds();
	g_aStagedCmds.Clear();
	g_iNextStaged = 0;
	return 1;
}

int Native_QueueStagedCfg(Handle plugin, int numParams)
{
	char sCfg[PLATFORM_MAX_PATH];
	GetNativeString(1, sCfg, sizeof(sCfg));
	TrimString(sCfg);
	if (!sCfg[0] || g_bExecutingStaged)
		return 0;

	EnsureStagedCmds();
	ExpandCfgIntoStagedQueue(sCfg, 0);
	return 1;
}

int Native_IsStagedExecPending(Handle plugin, int numParams)
{
	return (g_bUnloading || g_bWaitingUnloadAck || g_iNextUnload > 0 || g_bExecutingStaged || g_bWaitingStagedAck || (g_aStagedCmds != null && g_iNextStaged < g_aStagedCmds.Length)) ? 1 : 0;
}

Action Cmd_UnloadPlugins(int args)
{
	char sArg[16];
	GetCmdArg(1, sArg, sizeof(sArg));

	if (StrEqual(sArg, "_ack", false))
	{
		char sTok[16];
		GetCmdArg(2, sTok, sizeof(sTok));
		HandleUnloadAck(StringToInt(sTok));
		return Plugin_Handled;
	}
	if (StrEqual(sArg, "_staged_ack", false))
	{
		char sTok[16];
		GetCmdArg(2, sTok, sizeof(sTok));
		HandleStagedAck(StringToInt(sTok));
		return Plugin_Handled;
	}

	// "continue" and "finalize" are kept for backwards compatibility; normal flow uses Cbuf ack + RequestFrame.
	if (StrEqual(sArg, "continue", false))
		UnloadNextBatch();
	else if (StrEqual(sArg, "finalize", false))
		FinalizeUnload();
	else
	{
		if (g_bFinalizing || g_bUnloading || g_bWaitingUnloadAck || g_bExecutingStaged || g_bWaitingStagedAck || g_iNextUnload > 0)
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
	EnsureNoHibernate();
	g_aUnloadQueue.Clear();
	delete g_hAckWatchdog;
	g_bWaitingUnloadAck = false;
	g_bWaitingStagedAck = false;
	g_iUnloadWaitFrames = 0;
	g_bReissuedUnload = false;
	if (!entering)
	{
		g_aStagedCmds.Clear();
		g_iNextStaged = 0;
		g_bExecutingStaged = false;
	}
	g_bUnloading = true;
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

	// Wait for Cbuf_Execute to drain load_unlock and any prior backlog (e.g., AutoExecConfig
	// burst after sm plugins refresh) before queueing the first unload batch on the next host frame.
	ServerCommand("sm plugins load_unlock");
	ArmUnloadAck();
}

void ArmUnloadAck()
{
	g_bWaitingUnloadAck = true;
	g_iExpectedAckToken = ++g_iBatchToken;
	delete g_hAckWatchdog;
	g_hAckWatchdog = CreateTimer(BATCH_ACK_TIMEOUT, Timer_UnloadAckWatchdog, g_iExpectedAckToken);
	ServerCommand("pm_unload_plugins _ack %d", g_iExpectedAckToken);
}

void HandleUnloadAck(int token)
{
	if (!g_bWaitingUnloadAck || token != g_iExpectedAckToken)
		return;

	g_bWaitingUnloadAck = false;
	delete g_hAckWatchdog;
	RequestFrame(Frame_AfterUnloadAck);
}

Action Timer_UnloadAckWatchdog(Handle timer, int token)
{
	g_hAckWatchdog = null;
	if (!g_bWaitingUnloadAck || token != g_iExpectedAckToken)
		return Plugin_Stop;

	LogError("[Plugin Manager] Timed out waiting for unload batch ack %d; continuing.", token);
	g_bWaitingUnloadAck = false;
	RequestFrame(Frame_AfterUnloadAck);
	return Plugin_Stop;
}

void Frame_AfterUnloadAck(any data)
{
	if (!g_bUnloading || g_bWaitingUnloadAck)
		return;

	if (g_iNextUnload > 0)
		UnloadNextBatch();
	else if (g_bFinalizing)
		FinalizeUnload();
	else
		CompleteMatchUnload();
}

void Frame_CompleteMatchUnload(any data)
{
	CompleteMatchUnload();
}

void Frame_FinalizeUnload(any data)
{
	FinalizeUnload();
}

void UnloadNextBatch()
{
	if (!g_bUnloading || g_bWaitingUnloadAck)
		return;

	if (g_iNextUnload <= 0)
	{
		if (g_bFinalizing)
			FinalizeUnload();
		else
			CompleteMatchUnload();
		return;
	}

	char sFilename[PLATFORM_MAX_PATH];

	for (int i = 0; i < UNLOAD_BATCH && g_iNextUnload > 0; i++)
	{
		g_aUnloadQueue.GetString(--g_iNextUnload, sFilename, sizeof(sFilename));
		ServerCommand("sm plugins unload %s", sFilename);
	}

	// Gate the next batch on Cbuf_Execute draining this batch, then yield one GameFrame
	// so multi-tick _Host_RunFrame catchup bursts cannot overflow CCommandBuffer or trigger
	// command_buffer ServerExecute() deferred unloads.
	ArmUnloadAck();
}

bool HasPendingUnloadedPlugins(bool logRemaining)
{
	bool found = false;
	Handle iterator = GetPluginIterator();
	char filename[PLATFORM_MAX_PATH];
	while (MorePlugins(iterator))
	{
		GetPluginFilename(ReadPlugin(iterator), filename, sizeof(filename));
		if (g_aUnloadQueue.FindString(filename) == -1)
			continue;

		found = true;
		if (!logRemaining)
			break;
		LogError("[Plugin Manager] Plugin still loaded after unload: %s", filename);
	}
	delete iterator;
	return found;
}

int RequeuePendingUnloads()
{
	ArrayList remaining = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
	Handle iterator = GetPluginIterator();
	char filename[PLATFORM_MAX_PATH];
	while (MorePlugins(iterator))
	{
		GetPluginFilename(ReadPlugin(iterator), filename, sizeof(filename));
		if (g_aUnloadQueue.FindString(filename) != -1)
			remaining.PushString(filename);
	}
	delete iterator;

	g_aUnloadQueue.Clear();
	for (int i = 0; i < remaining.Length; i++)
	{
		remaining.GetString(i, filename, sizeof(filename));
		g_aUnloadQueue.PushString(filename);
	}
	delete remaining;

	g_iNextUnload = g_aUnloadQueue.Length;
	return g_iNextUnload;
}

// Returns true while still waiting for queued/deferred unloads to finish.
bool WaitForPendingUnloads(bool isFinalize)
{
	if (!HasPendingUnloadedPlugins(false))
		return false;

	g_iUnloadWaitFrames++;
	if (g_iUnloadWaitFrames == REISSUE_UNLOAD_WAIT_FRAME && !g_bReissuedUnload)
	{
		g_bReissuedUnload = true;
		if (RequeuePendingUnloads() > 0)
		{
			UnloadNextBatch();
			return true;
		}
		return false;
	}

	if (g_iUnloadWaitFrames < MAX_UNLOAD_WAIT_FRAMES)
	{
		RequestFrame(isFinalize ? Frame_FinalizeUnload : Frame_CompleteMatchUnload);
		return true;
	}

	HasPendingUnloadedPlugins(true);
	return false;
}

void CompleteMatchUnload()
{
	if (!g_bUnloading || g_bFinalizing || g_bWaitingUnloadAck || g_iNextUnload > 0)
		return;

	// Never start loading match plugins while any unloaded plugin is still in memory
	// (including SourceMod Plugin_Unloading deferred unloads).
	if (WaitForPendingUnloads(false))
		return;

	g_aUnloadQueue.Clear();
	g_bUnloading = false;
	g_iUnloadWaitFrames = 0;
	g_bReissuedUnload = false;

	if (g_aStagedCmds.Length > 0)
	{
		QueueOptionalMatchPostConfigs();
		g_iNextStaged = 0;
		g_bExecutingStaged = true;
		ExecNextStagedBatch();
	}
}

bool IsPluginLoadLockCommand(const char[] sLine)
{
	char sPart1[32], sPart2[32], sPart3[32];
	int idx = BreakString(sLine, sPart1, sizeof(sPart1));
	if (idx == -1 || !StrEqual(sPart1, "sm", false))
		return false;
	int next = BreakString(sLine[idx], sPart2, sizeof(sPart2));
	if (next == -1 || !StrEqual(sPart2, "plugins", false))
		return false;
	idx += next;
	next = BreakString(sLine[idx], sPart3, sizeof(sPart3));
	if (!StrEqual(sPart3, "load_lock", false))
		return false;
	if (next == -1)
		return true;
	char sTrailing[16];
	BreakString(sLine[idx + next], sTrailing, sizeof(sTrailing));
	return sTrailing[0] == '\0';
}

bool IsCommandDependentOnPrivateAttrs(const char[] sLine)
{
	if (StrContains(sLine, "l4d2_player_attr_db_weapon_config", false) != -1
		|| StrContains(sLine, "ZonemodWeapon", false) != -1
		|| StrContains(sLine, "extend/l4d_stats", false) != -1
		|| StrContains(sLine, "extend/l4d2_weapon_balance_stats", false) != -1)
	{
		return true;
	}

	char sCmd[64];
	BreakString(sLine, sCmd, sizeof(sCmd));
	return StrEqual(sCmd, "sm_weapon_attributes_reset", false)
		|| StrEqual(sCmd, "sm_weapon", false);
}

int FindMatchPostInsertIndex()
{
	char sQueued[STAGED_CMD_MAXLEN];
	for (int i = 0; i < g_aStagedCmds.Length; i++)
	{
		g_aStagedCmds.GetString(i, sQueued, sizeof(sQueued));
		if (IsCommandDependentOnPrivateAttrs(sQueued))
			return i;
	}
	return g_aStagedCmds.Length;
}

void QueueOptionalMatchPostConfigs()
{
	if (g_cvMatchPostExecCfg == null)
		return;

	char sRaw[256];
	g_cvMatchPostExecCfg.GetString(sRaw, sizeof(sRaw));
	TrimString(sRaw);
	if (sRaw[0] == '\0')
		return;

	char sPieces[8][PLATFORM_MAX_PATH];
	int iCount = ExplodeString(sRaw, ";", sPieces, sizeof(sPieces), sizeof(sPieces[]));
	char sAbsPath[PLATFORM_MAX_PATH];
	int insertIdx = FindMatchPostInsertIndex();

	for (int i = 0; i < iCount; i++)
	{
		TrimString(sPieces[i]);
		if (!sPieces[i][0] || StrContains(sPieces[i], "\"") != -1
			|| StrContains(sPieces[i], "\n") != -1 || StrContains(sPieces[i], "\r") != -1)
			continue;

		char sNormalized[PLATFORM_MAX_PATH];
		strcopy(sNormalized, sizeof(sNormalized), sPieces[i]);
		int len = strlen(sNormalized);
		if (len < 4 || !StrEqual(sNormalized[len - 4], ".cfg", false))
			StrCat(sNormalized, sizeof(sNormalized), ".cfg");

		BuildPath(Path_SM, sAbsPath, sizeof(sAbsPath), "../../cfg/%s", sNormalized);
		if (!FileExists(sAbsPath))
			continue;

		int beforeLen = g_aStagedCmds.Length;
		ExpandCfgIntoStagedQueue(sNormalized, 0);
		for (int j = g_aStagedCmds.Length - 1; j >= beforeLen; j--)
		{
			char sQueued[STAGED_CMD_MAXLEN];
			g_aStagedCmds.GetString(j, sQueued, sizeof(sQueued));
			if (IsPluginLoadLockCommand(sQueued))
				g_aStagedCmds.Erase(j);
		}

		int addedCount = g_aStagedCmds.Length - beforeLen;
		if (insertIdx < beforeLen && addedCount > 0)
		{
			char sMoved[STAGED_CMD_MAXLEN];
			for (int k = 0; k < addedCount; k++)
			{
				int srcIdx = beforeLen + k;
				g_aStagedCmds.GetString(srcIdx, sMoved, sizeof(sMoved));
				g_aStagedCmds.Erase(srcIdx);
				g_aStagedCmds.ShiftUp(insertIdx);
				g_aStagedCmds.SetString(insertIdx, sMoved);
				insertIdx++;
			}
		}
		else
		{
			insertIdx = g_aStagedCmds.Length;
		}
	}
}

void ArmStagedAck()
{
	g_bWaitingStagedAck = true;
	g_iExpectedAckToken = ++g_iBatchToken;
	delete g_hAckWatchdog;
	g_hAckWatchdog = CreateTimer(BATCH_ACK_TIMEOUT, Timer_StagedAckWatchdog, g_iExpectedAckToken);
	ServerCommand("pm_unload_plugins _staged_ack %d", g_iExpectedAckToken);
}

void HandleStagedAck(int token)
{
	if (!g_bWaitingStagedAck || token != g_iExpectedAckToken)
		return;

	g_bWaitingStagedAck = false;
	delete g_hAckWatchdog;
	RequestFrame(Frame_ExecNextStagedBatch);
}

Action Timer_StagedAckWatchdog(Handle timer, int token)
{
	g_hAckWatchdog = null;
	if (!g_bWaitingStagedAck || token != g_iExpectedAckToken)
		return Plugin_Stop;

	LogError("[Plugin Manager] Timed out waiting for staged load batch ack %d; continuing.", token);
	g_bWaitingStagedAck = false;
	RequestFrame(Frame_ExecNextStagedBatch);
	return Plugin_Stop;
}

void Frame_ExecNextStagedBatch(any data)
{
	ExecNextStagedBatch();
}

void ExecNextStagedBatch()
{
	if (!g_bExecutingStaged || g_bWaitingStagedAck)
		return;

	if (g_iNextStaged >= g_aStagedCmds.Length)
	{
		g_aStagedCmds.Clear();
		g_iNextStaged = 0;
		g_bExecutingStaged = false;
		delete g_hAckWatchdog;
		return;
	}

	char sCmd[STAGED_CMD_MAXLEN];
	for (int i = 0; i < STAGED_LOAD_BATCH && g_iNextStaged < g_aStagedCmds.Length; i++)
	{
		g_aStagedCmds.GetString(g_iNextStaged++, sCmd, sizeof(sCmd));
		ServerCommand("%s", sCmd);
	}

	// Gate the next batch on Cbuf_Execute draining this batch and yield one GameFrame
	// even after the last batch so all queued ServerCommands finish before Confogl runs confogl.cfg.
	ArmStagedAck();
}

void StripCfgComment(const char[] sRaw, char[] sOut, int iMaxLen)
{
	bool inQuotes = false;
	int out = 0;
	for (int i = 0; sRaw[i] != '\0' && out + 1 < iMaxLen; i++)
	{
		int ch = sRaw[i];
		if (ch == '\r' || ch == '\n')
			break;
		if (ch == '\\' && inQuotes && (sRaw[i + 1] == '"' || sRaw[i + 1] == '\\'))
		{
			sOut[out++] = ch;
			if (out + 1 < iMaxLen)
				sOut[out++] = sRaw[++i];
			continue;
		}
		if (ch == '"')
		{
			inQuotes = !inQuotes;
		}
		else if (!inQuotes && ch == '/' && sRaw[i + 1] == '/')
		{
			break;
		}
		sOut[out++] = ch;
	}
	sOut[out] = '\0';
	TrimString(sOut);
}

bool TryExtractSingleExecTarget(const char[] sLine, char[] sTarget, int iMaxLen)
{
	// Skip lines with unquoted semicolons so compound commands execute verbatim.
	bool inQuotes = false;
	for (int i = 0; sLine[i] != '\0'; i++)
	{
		if (sLine[i] == '"')
			inQuotes = !inQuotes;
		else if (!inQuotes && sLine[i] == ';')
			return false;
	}

	char sCmd[32];
	int next = BreakString(sLine, sCmd, sizeof(sCmd));
	if (next == -1 || !StrEqual(sCmd, "exec", false))
		return false;

	char sArg[PLATFORM_MAX_PATH];
	int trailing = BreakString(sLine[next], sArg, sizeof(sArg));
	if (!sArg[0])
		return false;
	if (trailing != -1)
	{
		char sExtra[16];
		BreakString(sLine[next + trailing], sExtra, sizeof(sExtra));
		if (sExtra[0] != '\0')
			return false;
	}

	strcopy(sTarget, iMaxLen, sArg);
	return true;
}

void ExpandCfgIntoStagedQueue(const char[] sCfgRel, int depth)
{
	char sNormalized[PLATFORM_MAX_PATH];
	strcopy(sNormalized, sizeof(sNormalized), sCfgRel);
	TrimString(sNormalized);
	if (!sNormalized[0])
		return;

	int len = strlen(sNormalized);
	if (len < 4 || !StrEqual(sNormalized[len - 4], ".cfg", false))
		StrCat(sNormalized, sizeof(sNormalized), ".cfg");

	char sAbsPath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, sAbsPath, sizeof(sAbsPath), "../../cfg/%s", sNormalized);
	if (depth >= STAGED_EXEC_MAX_DEPTH || !FileExists(sAbsPath))
	{
		char sFallback[STAGED_CMD_MAXLEN];
		FormatEx(sFallback, sizeof(sFallback), "exec \"%s\"", sCfgRel);
		g_aStagedCmds.PushString(sFallback);
		return;
	}

	File hFile = OpenFile(sAbsPath, "r");
	if (hFile == null)
	{
		char sFallback[STAGED_CMD_MAXLEN];
		FormatEx(sFallback, sizeof(sFallback), "exec \"%s\"", sCfgRel);
		g_aStagedCmds.PushString(sFallback);
		return;
	}

	char sRaw[STAGED_CMD_MAXLEN];
	char sClean[STAGED_CMD_MAXLEN];
	char sSubCfg[PLATFORM_MAX_PATH];
	bool firstLine = true;
	while (!hFile.EndOfFile() && hFile.ReadLine(sRaw, sizeof(sRaw)))
	{
		int start = 0;
		if (firstLine)
		{
			firstLine = false;
			if ((sRaw[0] & 0xFF) == 0xEF && (sRaw[1] & 0xFF) == 0xBB && (sRaw[2] & 0xFF) == 0xBF)
				start = 3;
		}
		StripCfgComment(sRaw[start], sClean, sizeof(sClean));
		if (!sClean[0])
			continue;

		if (TryExtractSingleExecTarget(sClean, sSubCfg, sizeof(sSubCfg)))
			ExpandCfgIntoStagedQueue(sSubCfg, depth + 1);
		else
			g_aStagedCmds.PushString(sClean);
	}
	delete hFile;
}

void FinalizeUnload()
{
	if (!g_bFinalizing || g_bWaitingUnloadAck || g_iNextUnload > 0)
		return;

	if (WaitForPendingUnloads(true))
		return;

	g_aUnloadQueue.Clear();
	g_bUnloading = false;
	g_iUnloadWaitFrames = 0;
	g_bReissuedUnload = false;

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
