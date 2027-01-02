#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#undef REQUIRE_PLUGIN
#include <confogl>
#include <anne_cvar_shield>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.0.0"
#define PENDING_PRESET_REL_PATH "data/anne_team_pending_preset.cfg"
#define PRESET_TTL_SECONDS 90
#define PRESET_FUTURE_SKEW_SECONDS 30
#define PRESET_APPLY_DELAY 1.5
#define SI_COUNT_MIN 0
#define SI_COUNT_MAX 24
#define AI_DIFF_MIN 0
#define AI_DIFF_MAX 6

public Plugin myinfo =
{
	name        = "Anne Team Persistent Preset",
	author      = "morzlee",
	description = "Persists team dispatch mode, SI count, and AI difficulty presets across Confogl ForceChangeLevel.",
	version     = PLUGIN_VERSION,
	url         = "https://github.com/fantasylidong/CompetitiveWithAnne"
};

char g_sPendingPath[PLATFORM_MAX_PATH];
Handle g_hApplyTimer = null;
bool g_bLateLoad = false;
bool g_bSkipConfigsUntilMapChange = false;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	g_bLateLoad = late;
	return APLRes_Success;
}

public void OnPluginStart()
{
	BuildPath(Path_SM, g_sPendingPath, sizeof(g_sPendingPath), PENDING_PRESET_REL_PATH);

	RegConsoleCmd(
		"sm_team_preset",
		Cmd_TeamPreset,
		"sm_team_preset <mode_key> <si_count 0..24> <ai_diff 0|2|3|4|6> [map] - Apply or persist Anne team preset across ForceChangeLevel"
	);
}

public void OnMapStart()
{
	CancelApplyTimer();

	if (g_bLateLoad)
	{
		// Late-load happens mid-map during Confogl plugin reload before the 3.0s ForceChangeLevel.
		g_bSkipConfigsUntilMapChange = true;
		g_bLateLoad = false;
		return;
	}

	g_bSkipConfigsUntilMapChange = false;
}

public void OnMapEnd()
{
	CancelApplyTimer();
	g_bLateLoad = false;
	g_bSkipConfigsUntilMapChange = false;
}

public void OnPluginEnd()
{
	CancelApplyTimer();
}

public void OnConfigsExecuted()
{
	if (!FileExists(g_sPendingPath))
	{
		return;
	}

	CancelApplyTimer();
	g_hApplyTimer = CreateTimer(PRESET_APPLY_DELAY, Timer_ApplyPendingPreset);
}

Action Cmd_TeamPreset(int client, int args)
{
	if (!HasTeamPresetAccess(client))
	{
		ReplyTeamPreset(client, "[AnneTeamPreset] error=no_access");
		return Plugin_Handled;
	}

	if (args < 3 || args > 4)
	{
		ReplyTeamPreset(client, "[AnneTeamPreset] error=usage usage=\"sm_team_preset <mode_key> <si_count 0..24> <ai_diff 0|2|3|4|6> [map]\"");
		return Plugin_Handled;
	}

	char sMode[64];
	char sSi[16];
	char sDiff[16];
	GetCmdArg(1, sMode, sizeof(sMode));
	GetCmdArg(2, sSi, sizeof(sSi));
	GetCmdArg(3, sDiff, sizeof(sDiff));
	TrimString(sMode);
	TrimString(sSi);
	TrimString(sDiff);
	NormalizeLowerToken(sMode);

	if (!IsValidSafeToken(sMode, 1, 63))
	{
		ReplyTeamPreset(client, "[AnneTeamPreset] error=invalid_mode mode=%s", sMode);
		return Plugin_Handled;
	}

	if (!ModeConfigDirExists(sMode))
	{
		ReplyTeamPreset(client, "[AnneTeamPreset] error=unknown_mode mode=%s", sMode);
		return Plugin_Handled;
	}

	int iSiCount = 0;
	int iAiDiff = 0;
	if (!ParseStrictNonNegativeInt(sSi, iSiCount)
		|| iSiCount < SI_COUNT_MIN
		|| iSiCount > SI_COUNT_MAX
		|| !ParseStrictNonNegativeInt(sDiff, iAiDiff)
		|| iAiDiff < AI_DIFF_MIN
		|| iAiDiff > AI_DIFF_MAX)
	{
		ReplyTeamPreset(client, "[AnneTeamPreset] error=invalid_args mode=%s si=%s diff=%s", sMode, sSi, sDiff);
		return Plugin_Handled;
	}

	char sTargetMap[PLATFORM_MAX_PATH];
	sTargetMap[0] = '\0';
	if (args >= 4)
	{
		char sRawMap[PLATFORM_MAX_PATH];
		GetCmdArg(4, sRawMap, sizeof(sRawMap));
		TrimString(sRawMap);
		if (sRawMap[0] != '\0')
		{
			char sFoundMap[PLATFORM_MAX_PATH];
			if (!IsValidMapToken(sRawMap, 1, 127) || FindMap(sRawMap, sFoundMap, sizeof(sFoundMap)) == FindMap_NotFound)
			{
				ReplyTeamPreset(client, "[AnneTeamPreset] error=map_not_found map=%s", sRawMap);
				return Plugin_Handled;
			}
			GetMapDisplayName(sFoundMap, sTargetMap, sizeof(sTargetMap));
		}
	}

	char sCurrentMode[64];
	bool bMatchLoaded = GetCurrentMatchModeKey(sCurrentMode, sizeof(sCurrentMode));

	if (bMatchLoaded && StrEqual(sCurrentMode, sMode, false))
	{
		if (sTargetMap[0] != '\0')
		{
			char sCurrentMap[PLATFORM_MAX_PATH];
			GetCurrentMap(sCurrentMap, sizeof(sCurrentMap));
			GetMapDisplayName(sCurrentMap, sCurrentMap, sizeof(sCurrentMap));
			if (!StrEqual(sCurrentMap, sTargetMap, false))
			{
				if (!SavePendingPreset(sMode, iSiCount, iAiDiff, false))
				{
					ReplyTeamPreset(client, "[AnneTeamPreset] error=write_failed mode=%s", sMode);
					return Plugin_Handled;
				}
				ForceChangeLevel(sTargetMap, "AnneTeamPreset map switch");
				ReplyTeamPreset(
					client,
					"[AnneTeamPreset] queued mode=%s si=%d diff=%d map=%s via=ForceChangeLevel",
					sMode,
					iSiCount,
					iAiDiff,
					sTargetMap
				);
				return Plugin_Handled;
			}
		}

		CancelApplyTimer();
		DeletePendingPresetFile();

		bool bSiApplied = false;
		bool bAiApplied = false;
		char sAppliedCfg[128];
		ApplyModePreset(sMode, iSiCount, iAiDiff, bSiApplied, bAiApplied, sAppliedCfg, sizeof(sAppliedCfg));

		ReplyTeamPreset(
			client,
			"[AnneTeamPreset] applied mode=%s si=%d diff=%d si_applied=%d ai_applied=%d",
			sMode,
			iSiCount,
			iAiDiff,
			bSiApplied ? 1 : 0,
			bAiApplied ? 1 : 0
		);
		return Plugin_Handled;
	}

	char sSwitchCmd[32];
	strcopy(sSwitchCmd, sizeof(sSwitchCmd), bMatchLoaded ? "sm_forcechangematch" : "sm_forcematch");
	if (!CommandExists("pm_unload_plugins") || !CommandExists(sSwitchCmd))
	{
		ReplyTeamPreset(client, "[AnneTeamPreset] error=confogl_unavailable cmd=%s", sSwitchCmd);
		return Plugin_Handled;
	}

	ConVar cvRestart = FindConVar("confogl_match_restart");
	bool bAwaitMapChange = (cvRestart == null || cvRestart.BoolValue);

	if (!SavePendingPreset(sMode, iSiCount, iAiDiff, bAwaitMapChange))
	{
		ReplyTeamPreset(client, "[AnneTeamPreset] error=write_failed mode=%s", sMode);
		return Plugin_Handled;
	}

	if (sTargetMap[0] != '\0')
	{
		ServerCommand("%s %s %s", sSwitchCmd, sMode, sTargetMap);
		ReplyTeamPreset(
			client,
			"[AnneTeamPreset] queued mode=%s si=%d diff=%d map=%s via=%s",
			sMode,
			iSiCount,
			iAiDiff,
			sTargetMap,
			sSwitchCmd
		);
	}
	else
	{
		ServerCommand("%s %s", sSwitchCmd, sMode);
		ReplyTeamPreset(
			client,
			"[AnneTeamPreset] queued mode=%s si=%d diff=%d via=%s",
			sMode,
			iSiCount,
			iAiDiff,
			sSwitchCmd
		);
	}

	return Plugin_Handled;
}

Action Timer_ApplyPendingPreset(Handle timer)
{
	g_hApplyTimer = null;

	if (!FileExists(g_sPendingPath))
	{
		return Plugin_Stop;
	}

	KeyValues kv = new KeyValues("AnneTeamPreset");
	if (!kv.ImportFromFile(g_sPendingPath))
	{
		delete kv;
		DeletePendingPresetFile();
		PrintToServer("[AnneTeamPreset] discarded_corrupt_file");
		return Plugin_Stop;
	}

	char sTargetMode[64];
	kv.GetString("mode", sTargetMode, sizeof(sTargetMode), "");
	TrimString(sTargetMode);
	NormalizeLowerToken(sTargetMode);

	int iSiCount = kv.GetNum("si", 0);
	int iAiDiff = kv.GetNum("diff", 0);
	int iCreatedAt = kv.GetNum("created_at", 0);
	int iAwaitMapChange = kv.GetNum("await_map_change", 1);
	delete kv;

	int iNow = GetTime();
	int iAge = iNow - iCreatedAt;
	if (sTargetMode[0] == '\0'
		|| !IsValidSafeToken(sTargetMode, 1, 63)
		|| iCreatedAt <= 0
		|| iAge > PRESET_TTL_SECONDS
		|| iAge < -PRESET_FUTURE_SKEW_SECONDS)
	{
		DeletePendingPresetFile();
		PrintToServer("[AnneTeamPreset] expired mode=%s age=%d", sTargetMode, iAge);
		return Plugin_Stop;
	}

	if (iAwaitMapChange != 0 && g_bSkipConfigsUntilMapChange)
	{
		PrintToServer("[AnneTeamPreset] waiting_map_restart mode=%s si=%d diff=%d", sTargetMode, iSiCount, iAiDiff);
		return Plugin_Stop;
	}

	char sCurrentMode[64];
	bool bMatchLoaded = GetCurrentMatchModeKey(sCurrentMode, sizeof(sCurrentMode));
	if (!bMatchLoaded)
	{
		DeletePendingPresetFile();
		PrintToServer("[AnneTeamPreset] discarded_no_match target=%s", sTargetMode);
		return Plugin_Stop;
	}

	if (!StrEqual(sCurrentMode, sTargetMode, false))
	{
		DeletePendingPresetFile();
		PrintToServer("[AnneTeamPreset] discarded_mode_mismatch target=%s current=%s", sTargetMode, sCurrentMode);
		return Plugin_Stop;
	}

	DeletePendingPresetFile();

	if (iSiCount < SI_COUNT_MIN || iSiCount > SI_COUNT_MAX)
	{
		iSiCount = 0;
	}
	if (iAiDiff < AI_DIFF_MIN || iAiDiff > AI_DIFF_MAX)
	{
		iAiDiff = 0;
	}

	bool bSiApplied = false;
	bool bAiApplied = false;
	char sAppliedCfg[128];
	ApplyModePreset(sTargetMode, iSiCount, iAiDiff, bSiApplied, bAiApplied, sAppliedCfg, sizeof(sAppliedCfg));

	PrintToServer(
		"[AnneTeamPreset] applied_pending mode=%s si=%d diff=%d si_applied=%d ai_applied=%d cfg=%s",
		sTargetMode,
		iSiCount,
		iAiDiff,
		bSiApplied ? 1 : 0,
		bAiApplied ? 1 : 0,
		sAppliedCfg[0] != '\0' ? sAppliedCfg : "none"
	);
	return Plugin_Stop;
}

void ApplyModePreset(
	const char[] modeKey,
	int siCount,
	int aiDiff,
	bool &siApplied,
	bool &aiApplied,
	char[] appliedCfg,
	int appliedCfgMaxLen
)
{
	siApplied = false;
	aiApplied = false;
	appliedCfg[0] = '\0';

	char sPrefix[16];
	if (siCount >= 1 && siCount <= SI_COUNT_MAX)
	{
		if (GetAnneSiCfgPrefix(modeKey, sPrefix, sizeof(sPrefix)))
		{
			char sRelCfg[128];
			char sAbsCfg[PLATFORM_MAX_PATH];
			FormatEx(sRelCfg, sizeof(sRelCfg), "vote/%s/AnneHappy%d.cfg", sPrefix, siCount);
			BuildPath(Path_SM, sAbsCfg, sizeof(sAbsCfg), "../../cfg/%s", sRelCfg);

			if (FileExists(sAbsCfg))
			{
				ServerCommand("exec %s", sRelCfg);
				siApplied = true;
				strcopy(appliedCfg, appliedCfgMaxLen, sRelCfg);
			}
			else
			{
				PrintToServer("[AnneTeamPreset] warn=si_cfg_missing cfg=%s", sRelCfg);
			}
		}
		else if (StrEqual(modeKey, "allcharger", false)
			|| StrEqual(modeKey, "hunters", false)
			|| StrEqual(modeKey, "alone", false))
		{
			ConVar cvInfLimit = FindConVar("l4d_infected_limit");
			if (cvInfLimit != null)
			{
				if (GetFeatureStatus(FeatureType_Native, "AnneCvarShield_AuthorizeTarget") == FeatureStatus_Available)
				{
					AnneCvarShield_AuthorizeTarget("l4d_infected_limit", siCount);
				}
				cvInfLimit.SetInt(siCount);
				siApplied = true;
				strcopy(appliedCfg, appliedCfgMaxLen, "cvar:l4d_infected_limit");
			}
		}
		else if (StrEqual(modeKey, "coop", false) || StrEqual(modeKey, "mutation4", false))
		{
			ConVar cvDirCount = FindConVar("l4d2_dirspawn_count");
			if (cvDirCount != null)
			{
				cvDirCount.SetInt(siCount);
				if (CommandExists("sm_dirspawn_apply"))
				{
					ServerCommand("sm_dirspawn_apply");
				}
				siApplied = true;
				strcopy(appliedCfg, appliedCfgMaxLen, "cvar:l4d2_dirspawn_count");
			}
		}
	}

	if (aiDiff >= AI_DIFF_MIN && aiDiff <= AI_DIFF_MAX && CommandExists("sm_aidiff"))
	{
		ServerCommand("sm_aidiff %d", aiDiff);
		aiApplied = true;
	}
}

bool GetAnneSiCfgPrefix(const char[] modeKey, char[] prefix, int maxlen)
{
	prefix[0] = '\0';

	// Explicitly exclude allcharger so AnneHappyN.cfg never overrides pure charger limits.
	if (StrEqual(modeKey, "allcharger", false))
	{
		return false;
	}

	if (StrEqual(modeKey, "annehappy", false) || StrEqual(modeKey, "witchparty", false))
	{
		strcopy(prefix, maxlen, "normal");
		return true;
	}

	if (StrEqual(modeKey, "annehappy_hardcore", false) || StrEqual(modeKey, "annehappy_shotgun", false))
	{
		strcopy(prefix, maxlen, "hardcore");
		return true;
	}

	return false;
}

bool GetCurrentMatchModeKey(char[] modeKey, int maxlen)
{
	modeKey[0] = '\0';

	if (GetFeatureStatus(FeatureType_Native, "LGO_IsMatchModeLoaded") == FeatureStatus_Available)
	{
		if (!LGO_IsMatchModeLoaded())
		{
			return false;
		}

		if (GetFeatureStatus(FeatureType_Native, "LGO_GetConfigName") == FeatureStatus_Available)
		{
			LGO_GetConfigName(modeKey, maxlen);
			TrimString(modeKey);
			NormalizeLowerToken(modeKey);
			if (modeKey[0] != '\0')
			{
				return true;
			}
		}
	}

	ConVar cvReady = FindConVar("l4d_ready_cfg_name");
	if (cvReady == null)
	{
		return false;
	}

	char sReadyName[128];
	cvReady.GetString(sReadyName, sizeof(sReadyName));
	TrimString(sReadyName);
	if (sReadyName[0] == '\0' || StrEqual(sReadyName, "None", false))
	{
		return false;
	}

	MapReadyCfgNameToModeKey(sReadyName, modeKey, maxlen);
	return true;
}

void MapReadyCfgNameToModeKey(const char[] readyName, char[] modeKey, int maxlen)
{
	if (StrContains(readyName, "AnneHappy Shotgun", false) != -1)
	{
		strcopy(modeKey, maxlen, "annehappy_shotgun");
	}
	else if (StrContains(readyName, "AnneHappy HardCore", false) != -1)
	{
		strcopy(modeKey, maxlen, "annehappy_hardcore");
	}
	else if (StrContains(readyName, "AnneHappy", false) != -1)
	{
		strcopy(modeKey, maxlen, "annehappy");
	}
	else if (StrContains(readyName, "WitchParty", false) != -1)
	{
		strcopy(modeKey, maxlen, "witchparty");
	}
	else if (StrContains(readyName, "AllCharger", false) != -1)
	{
		strcopy(modeKey, maxlen, "allcharger");
	}
	else if (StrContains(readyName, "1vHunters", false) != -1)
	{
		strcopy(modeKey, maxlen, "hunters");
	}
	else if (StrContains(readyName, "Alone", false) != -1)
	{
		strcopy(modeKey, maxlen, "alone");
	}
	else
	{
		strcopy(modeKey, maxlen, readyName);
		NormalizeLowerToken(modeKey);
	}
}

bool SavePendingPreset(const char[] modeKey, int siCount, int aiDiff, bool awaitMapChange)
{
	KeyValues kv = new KeyValues("AnneTeamPreset");
	kv.SetString("mode", modeKey);
	kv.SetNum("si", siCount);
	kv.SetNum("diff", aiDiff);
	kv.SetNum("created_at", GetTime());
	kv.SetNum("await_map_change", awaitMapChange ? 1 : 0);

	bool ok = kv.ExportToFile(g_sPendingPath);
	delete kv;
	return ok;
}

void DeletePendingPresetFile()
{
	if (FileExists(g_sPendingPath))
	{
		DeleteFile(g_sPendingPath);
	}
}

bool HasTeamPresetAccess(int client)
{
	if (client == 0)
	{
		return true;
	}

	// sm_team_preset is registered with RegConsoleCmd (no admin flags), so the
	// command lookup in CheckCommandAccess would grant everyone access. Use
	// override_only so only admin_overrides or the default flags are checked.
	return CheckCommandAccess(client, "sm_team_preset", ADMFLAG_GENERIC, true)
		|| CheckCommandAccess(client, "sm_team_preset", ADMFLAG_CHANGEMAP, true);
}

void ReplyTeamPreset(int client, const char[] fmt, any ...)
{
	char sMessage[256];
	VFormat(sMessage, sizeof(sMessage), fmt, 3);

	if (client == 0)
	{
		PrintToServer("%s", sMessage);
	}
	else
	{
		ReplyToCommand(client, "%s", sMessage);
		PrintToServer("%s", sMessage);
	}
}

bool ModeConfigDirExists(const char[] modeKey)
{
	char sDirPath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, sDirPath, sizeof(sDirPath), "../../cfg/cfgogl/%s", modeKey);
	return DirExists(sDirPath);
}

bool IsValidSafeToken(const char[] value, int minLen, int maxLen)
{
	int len = strlen(value);
	if (len < minLen || len > maxLen)
	{
		return false;
	}

	for (int i = 0; i < len; i++)
	{
		int c = value[i];
		bool isAlphaNum = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
		if (!isAlphaNum && c != '_' && c != '-')
		{
			return false;
		}
	}

	return true;
}

bool IsValidMapToken(const char[] value, int minLen, int maxLen)
{
	int len = strlen(value);
	if (len < minLen || len > maxLen)
	{
		return false;
	}

	if (value[0] == '.' || value[len - 1] == '.')
	{
		return false;
	}

	for (int i = 0; i < len; i++)
	{
		int c = value[i];
		bool isAlphaNum = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
		if (!isAlphaNum && c != '_' && c != '-' && c != '.')
		{
			return false;
		}
		if (c == '.' && i > 0 && value[i - 1] == '.')
		{
			return false;
		}
	}

	return true;
}

void NormalizeLowerToken(char[] value)
{
	int len = strlen(value);
	for (int i = 0; i < len; i++)
	{
		value[i] = CharToLower(value[i]);
	}
}

bool ParseStrictNonNegativeInt(const char[] input, int &outValue)
{
	int len = strlen(input);
	if (len <= 0 || len > 9)
	{
		return false;
	}

	for (int i = 0; i < len; i++)
	{
		if (input[i] < '0' || input[i] > '9')
		{
			return false;
		}
	}

	int parsed = 0;
	int consumed = StringToIntEx(input, parsed, 10);
	if (consumed != len)
	{
		return false;
	}

	outValue = parsed;
	return true;
}

void CancelApplyTimer()
{
	if (g_hApplyTimer != null)
	{
		delete g_hApplyTimer;
		g_hApplyTimer = null;
	}
}
