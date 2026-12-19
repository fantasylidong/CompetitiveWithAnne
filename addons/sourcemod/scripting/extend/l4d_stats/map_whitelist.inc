#if defined _l4d_stats_map_whitelist_included
	#endinput
#endif
#define _l4d_stats_map_whitelist_included

// 官方地图精确集合与三方图过关积分白名单加载模块。
// 说明：仅控制普通章节过关团队分（安全屋/不惊动Witch/不用B数）与救援通关分；
// 地图计时、地图记录以及局内击杀特感/救人/打克等分数不受白名单拦截。

#define STATS_MAP_WHITELIST_DEFAULT_FILE "configs/l4d_stats_map_whitelist.cfg"
#define STATS_MAP_WHITELIST_MAX_DEPTH 4

ConVar g_cvMapWhitelistEnable = null;
ConVar g_cvMapWhitelistFile = null;
StringMap g_hOfficialScoreMaps = null;
StringMap g_hScoreMapWhitelist = null;
char g_sMapWhitelistLoadedPath[PLATFORM_MAX_PATH] = "";
int g_iMapWhitelistLoadedMTime = -1;
bool g_bMapWhitelistLoadedOnce = false;

static const char g_sOfficialL4D2Maps[][] =
{
	// Dead Center (C1)
	"c1m1_hotel",
	"c1m2_streets",
	"c1m3_mall",
	"c1m4_atrium",
	// Dark Carnival (C2)
	"c2m1_highway",
	"c2m2_fairgrounds",
	"c2m3_coaster",
	"c2m4_barns",
	"c2m5_concert",
	// Swamp Fever (C3)
	"c3m1_plankcountry",
	"c3m2_swamp",
	"c3m3_shantytown",
	"c3m4_plantation",
	// Hard Rain (C4)
	"c4m1_milltown_a",
	"c4m2_sugarmill_a",
	"c4m3_sugarmill_b",
	"c4m4_milltown_b",
	"c4m5_milltown_escape",
	// The Parish (C5)
	"c5m1_waterfront",
	"c5m2_park",
	"c5m3_cemetery",
	"c5m4_quarter",
	"c5m5_bridge",
	// The Passing (C6)
	"c6m1_riverbank",
	"c6m2_bedlam",
	"c6m3_port",
	// The Sacrifice (C7)
	"c7m1_docks",
	"c7m2_barge",
	"c7m3_port",
	// No Mercy (C8)
	"c8m1_apartment",
	"c8m2_subway",
	"c8m3_sewers",
	"c8m4_interior",
	"c8m5_rooftop",
	// Crash Course (C9)
	"c9m1_alleys",
	"c9m2_lots",
	// Death Toll (C10)
	"c10m1_caves",
	"c10m2_drainage",
	"c10m3_ranchhouse",
	"c10m4_mainstreet",
	"c10m5_houseboat",
	// Dead Air (C11)
	"c11m1_greenhouse",
	"c11m2_offices",
	"c11m3_garage",
	"c11m4_terminal",
	"c11m5_runway",
	// Blood Harvest (C12)
	"c12m1_hilltop",
	"c12m2_traintunnel",
	"c12m3_bridge",
	"c12m4_barn",
	"c12m5_cornfield",
	// Cold Stream (C13)
	"c13m1_alpinecreek",
	"c13m2_southpinestream",
	"c13m3_memorialbridge",
	"c13m4_cutthroatcreek",
	// The Last Stand (C14)
	"c14m1_junkyard",
	"c14m2_lighthouse"
};

stock void MapWhitelist_ToLower(char[] text)
{
	for (int i = 0; text[i] != '\0'; i++)
	{
		text[i] = CharToLower(text[i]);
	}
}

stock void MapWhitelist_InitOfficialMaps()
{
	if (g_hOfficialScoreMaps == null)
	{
		g_hOfficialScoreMaps = new StringMap();
	}
	else
	{
		g_hOfficialScoreMaps.Clear();
	}

	for (int i = 0; i < sizeof(g_sOfficialL4D2Maps); i++)
	{
		g_hOfficialScoreMaps.SetValue(g_sOfficialL4D2Maps[i], 1, true);
	}
}

stock void MapWhitelist_Init()
{
	MapWhitelist_InitOfficialMaps();

	if (g_hScoreMapWhitelist == null)
	{
		g_hScoreMapWhitelist = new StringMap();
	}

	g_cvMapWhitelistEnable = CreateConVar("l4d_stats_map_whitelist_enable", "1", "是否启用三方图过关积分白名单。0=仅官方地图发放过关/救援积分, 1=官方地图与白名单三方图发放过关/救援积分", 0, true, 0.0, true, 1.0);
	g_cvMapWhitelistFile = CreateConVar("l4d_stats_map_whitelist_file", STATS_MAP_WHITELIST_DEFAULT_FILE, "三方图过关积分白名单配置文件路径（相对于 addons/sourcemod/）。", 0);
	g_cvMapWhitelistFile.AddChangeHook(MapWhitelist_OnFileChanged);

	RegServerCmd("sm_stats_reload_map_whitelist", Command_StatsReloadMapWhitelist, "Reload the l4d_stats custom map scoring whitelist.");
	RegServerCmd("sm_stats_check_map_whitelist", Command_StatsCheckMapWhitelist, "Check whether the current or specified map is eligible for l4d_stats completion scores.");

	MapWhitelist_Reload(true);
}

stock void MapWhitelist_Cleanup()
{
	delete g_hOfficialScoreMaps;
	delete g_hScoreMapWhitelist;
	g_sMapWhitelistLoadedPath[0] = '\0';
	g_iMapWhitelistLoadedMTime = -1;
	g_bMapWhitelistLoadedOnce = false;
}

public void MapWhitelist_OnFileChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	MapWhitelist_Reload(true);
}

stock bool MapWhitelist_ResolvePath(char[] fullPath, int maxlen)
{
	char relPath[PLATFORM_MAX_PATH];
	if (g_cvMapWhitelistFile != null)
	{
		g_cvMapWhitelistFile.GetString(relPath, sizeof(relPath));
	}
	else
	{
		strcopy(relPath, sizeof(relPath), STATS_MAP_WHITELIST_DEFAULT_FILE);
	}

	TrimString(relPath);
	if (relPath[0] == '\0')
	{
		strcopy(relPath, sizeof(relPath), STATS_MAP_WHITELIST_DEFAULT_FILE);
	}

	if (relPath[0] == '/' || relPath[0] == '\\' || StrContains(relPath, "..", false) != -1)
	{
		LogError("Invalid l4d_stats_map_whitelist_file path '%s'; refusing to load outside addons/sourcemod/.", relPath);
		fullPath[0] = '\0';
		return false;
	}

	BuildPath(Path_SM, fullPath, maxlen, "%s", relPath);
	return true;
}

stock void MapWhitelist_ParseSection(KeyValues kv, int depth)
{
	if (depth > STATS_MAP_WHITELIST_MAX_DEPTH)
	{
		return;
	}

	if (!kv.GotoFirstSubKey(false))
	{
		return;
	}

	char entryKey[PLATFORM_MAX_PATH];
	do
	{
		if (kv.GetDataType(NULL_STRING) == KvData_None)
		{
			MapWhitelist_ParseSection(kv, depth + 1);
		}
		else
		{
			kv.GetSectionName(entryKey, sizeof(entryKey));
			TrimString(entryKey);
			if (entryKey[0] == '\0')
			{
				continue;
			}

			MapWhitelist_ToLower(entryKey);
			if (kv.GetNum(NULL_STRING, 1) != 0)
			{
				g_hScoreMapWhitelist.SetValue(entryKey, 1, true);
			}
			else
			{
				g_hScoreMapWhitelist.Remove(entryKey);
			}
		}
	}
	while (kv.GotoNextKey(false));

	kv.GoBack();
}

stock bool MapWhitelist_Reload(bool force = false)
{
	if (g_hScoreMapWhitelist == null)
	{
		g_hScoreMapWhitelist = new StringMap();
	}

	char fullPath[PLATFORM_MAX_PATH];
	if (!MapWhitelist_ResolvePath(fullPath, sizeof(fullPath)))
	{
		g_hScoreMapWhitelist.Clear();
		g_sMapWhitelistLoadedPath[0] = '\0';
		g_iMapWhitelistLoadedMTime = -1;
		g_bMapWhitelistLoadedOnce = true;
		return false;
	}

	int mtime = FileExists(fullPath) ? GetFileTime(fullPath, FileTime_LastChange) : -1;
	if (!force && g_bMapWhitelistLoadedOnce && StrEqual(fullPath, g_sMapWhitelistLoadedPath, false) && mtime == g_iMapWhitelistLoadedMTime)
	{
		return true;
	}

	g_hScoreMapWhitelist.Clear();
	strcopy(g_sMapWhitelistLoadedPath, sizeof(g_sMapWhitelistLoadedPath), fullPath);
	g_iMapWhitelistLoadedMTime = mtime;
	g_bMapWhitelistLoadedOnce = true;

	if (!FileExists(fullPath))
	{
		LogError("Custom map score whitelist not found: %s (only official maps will award completion scores).", fullPath);
		return false;
	}

	KeyValues kv = new KeyValues("L4DStatsMapWhitelist");
	if (!kv.ImportFromFile(fullPath))
	{
		delete kv;
		LogError("Failed to parse custom map score whitelist: %s (only official maps will award completion scores).", fullPath);
		return false;
	}

	MapWhitelist_ParseSection(kv, 0);
	delete kv;
	return true;
}

stock bool MapWhitelist_IsOfficialMapName(const char[] mapname)
{
	if (mapname[0] == '\0')
	{
		return false;
	}

	if (g_hOfficialScoreMaps == null)
	{
		MapWhitelist_InitOfficialMaps();
	}

	char normalized[PLATFORM_MAX_PATH];
	strcopy(normalized, sizeof(normalized), mapname);
	TrimString(normalized);
	MapWhitelist_ToLower(normalized);

	int dummy = 0;
	return g_hOfficialScoreMaps.GetValue(normalized, dummy);
}

stock bool MapWhitelist_IsCustomWhitelistedMapName(const char[] mapname)
{
	if (mapname[0] == '\0')
	{
		return false;
	}

	if (g_cvMapWhitelistEnable != null && !g_cvMapWhitelistEnable.BoolValue)
	{
		return false;
	}

	if (!g_bMapWhitelistLoadedOnce)
	{
		MapWhitelist_Reload(false);
	}

	if (g_hScoreMapWhitelist == null || g_hScoreMapWhitelist.Size == 0)
	{
		return false;
	}

	char normalized[PLATFORM_MAX_PATH];
	strcopy(normalized, sizeof(normalized), mapname);
	TrimString(normalized);
	MapWhitelist_ToLower(normalized);

	int dummy = 0;
	return g_hScoreMapWhitelist.GetValue(normalized, dummy);
}

stock bool MapWhitelist_IsMapScoreEligible(const char[] mapname)
{
	if (MapWhitelist_IsOfficialMapName(mapname))
	{
		return true;
	}

	return MapWhitelist_IsCustomWhitelistedMapName(mapname);
}

stock bool Stats_IsScoreEligibleMap()
{
	char mapname[PLATFORM_MAX_PATH];
	GetCurrentMap(mapname, sizeof(mapname));
	return MapWhitelist_IsMapScoreEligible(mapname);
}

public Action Command_StatsReloadMapWhitelist(int args)
{
	bool ok = MapWhitelist_Reload(true);
	int count = (g_hScoreMapWhitelist != null) ? g_hScoreMapWhitelist.Size : 0;
	PrintToServer("[l4d_stats] Map whitelist reload %s (%d custom maps loaded from %s).",
		ok ? "succeeded" : "failed", count, g_sMapWhitelistLoadedPath);
	return Plugin_Handled;
}

public Action Command_StatsCheckMapWhitelist(int args)
{
	char mapname[PLATFORM_MAX_PATH];
	if (args >= 1)
	{
		GetCmdArg(1, mapname, sizeof(mapname));
	}
	else
	{
		GetCurrentMap(mapname, sizeof(mapname));
	}

	bool official = MapWhitelist_IsOfficialMapName(mapname);
	bool whitelisted = MapWhitelist_IsCustomWhitelistedMapName(mapname);
	bool eligible = official || whitelisted;
	PrintToServer("[l4d_stats] Map '%s': official=%d, whitelisted=%d, completion_score_eligible=%d (whitelist_enabled=%d, loaded=%d).",
		mapname,
		official ? 1 : 0,
		whitelisted ? 1 : 0,
		eligible ? 1 : 0,
		(g_cvMapWhitelistEnable == null || g_cvMapWhitelistEnable.BoolValue) ? 1 : 0,
		(g_hScoreMapWhitelist != null) ? g_hScoreMapWhitelist.Size : 0);
	return Plugin_Handled;
}
