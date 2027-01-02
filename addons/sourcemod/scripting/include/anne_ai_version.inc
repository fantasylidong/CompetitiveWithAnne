#if defined _anne_ai_version_included
 #endinput
#endif
#define _anne_ai_version_included

#include <sourcemod>

// AnnePluginVersion accepts legacy dates (21-7-7), release months (2026-08),
// and suffixed test labels (2026-12测试版, 2026-12-beta).
stock int AnneAI_ParseVersionMonth(const char[] value)
{
	if (strlen(value) >= 64)
		return 0;
	char version[64];
	strcopy(version, sizeof(version), value);
	TrimString(version);
	if (StrEqual(version, "Latest", false))
		return 999912;

	ReplaceString(version, sizeof(version), ".", "-");
	ReplaceString(version, sizeof(version), "/", "-");

	int pos = 0;
	int yearDigits = 0;
	int year = 0;
	while (version[pos] >= '0' && version[pos] <= '9')
	{
		if (++yearDigits > 4)
			return 0;
		year = year * 10 + (version[pos] - '0');
		pos++;
	}
	if ((yearDigits != 2 && yearDigits != 4) || version[pos] != '-')
		return 0;
	pos++;

	int monthDigits = 0;
	int month = 0;
	while (version[pos] >= '0' && version[pos] <= '9')
	{
		if (++monthDigits > 2)
			return 0;
		month = month * 10 + (version[pos] - '0');
		pos++;
	}
	if (monthDigits < 1 || month < 1 || month > 12)
		return 0;

	if (version[pos] == '-' && version[pos + 1] >= '0' && version[pos + 1] <= '9')
	{
		pos++;
		int dayDigits = 0;
		int day = 0;
		while (version[pos] >= '0' && version[pos] <= '9')
		{
			if (++dayDigits > 2)
				return 0;
			day = day * 10 + (version[pos] - '0');
			pos++;
		}
		if (day < 1 || day > 31)
			return 0;
		if (version[pos] == '-' && version[pos + 1] >= '0' && version[pos + 1] <= '9')
			return 0;
	}

	if (year > 0 && year < 100)
		year += 2000;
	if (year < 2000)
		return 0;
	return year * 100 + month;
}

stock int AnneAI_GetVersionMonth()
{
	ConVar versionCvar = FindConVar("AnnePluginVersion");
	if (versionCvar == null)
		return 0;
	char version[64];
	versionCvar.GetString(version, sizeof(version));
	return AnneAI_ParseVersionMonth(version);
}

// 仅 22-07 ~ 24-05（ai_tank_2.smx）存在、25-10 起（含现行版 ai_tank3.smx）已退役的 Tank 投票目标。
stock bool AnneAI_IsLegacyTank2VoteTarget(const char[] target)
{
	return StrEqual(target, "ai_TankSneakTime", false)
		|| StrEqual(target, "ai_TankConsume", false)
		|| StrEqual(target, "ai_TankThrowRange", false)
		|| StrEqual(target, "vote/Consume_on.cfg", false)
		|| StrEqual(target, "vote/Consume_off.cfg", false);
}

// 归档版本的 AI 参数固定，只放行该版本当时就有的 Tank 投票。
stock bool AnneAI_IsArchivedVoteSupported(const char[] target)
{
	int version = AnneAI_GetVersionMonth();
	if (StrEqual(target, "ai_TankSneakTime", false))
		return version >= 202212 && version <= 202405;
	if (StrEqual(target, "vote/Consume_on.cfg", false) || StrEqual(target, "vote/Consume_off.cfg", false))
		return version >= 202207 && version <= 202405;
	if (StrEqual(target, "vote/tank_bhop_on.cfg", false) || StrEqual(target, "vote/tank_bhop_off.cfg", false))
		return version >= 202206;
	return false;
}

stock bool AnneAI_IsArchivedVersion()
{
	int version = AnneAI_GetVersionMonth();
	return version > 0 && version < 202701;
}

// 2026-08 及更早的历史版本统一默认 26-08 完善枪械（4），2027-01 正式版起默认正式 Anne 枪械（0）。
stock int AnneAI_GetDefaultWeaponMode()
{
	int version = AnneAI_GetVersionMonth();
	if (version > 0 && version < 202701)
		return 4;
	return 0;
}

// 兼容历史调用：2027-01 之前的归档版本。
stock bool AnneAI_UsesLegacyWeaponRules()
{
	int version = AnneAI_GetVersionMonth();
	return version > 0 && version < 202701;
}

// 2027-01 正式版多人模式只开放正式 Anne（0）与 zonemod（1）两套武器；
// 单人模式（Alone / 1vHunters）与 2026-08 及更早的历史版本开放全部 6 套（Plus 武器在非单人模式下仍需 10 特以上，由调用方校验）。
stock bool AnneAI_IsWeaponModeAvailable(int weaponMode, bool isSinglePlayer = false)
{
	if (weaponMode < 0 || weaponMode > 5)
		return false;
	return weaponMode <= 1 || isSinglePlayer || AnneAI_UsesLegacyWeaponRules();
}

#if defined _confogl_included
// 单人模式（Alone / 1vHunters）：模式加载期间 ReadyUp 仍可能显示上一模式，优先用 Confogl 目录名，
// 未加载 Confogl 模式时回退 l4d_ready_cfg_name。需在本文件之前 #include <confogl>。
stock bool AnneAI_IsSinglePlayerMode()
{
	char mode[64];
	if (GetFeatureStatus(FeatureType_Native, "LGO_GetConfigName") == FeatureStatus_Available)
		LGO_GetConfigName(mode, sizeof(mode));
	if (mode[0] != '\0')
		return StrEqual(mode, "alone", false) || StrEqual(mode, "hunters", false);

	ConVar ready = FindConVar("l4d_ready_cfg_name");
	if (ready == null)
		return false;
	ready.GetString(mode, sizeof(mode));
	return StrContains(mode, "Alone", false) != -1
		|| StrContains(mode, "1vHunters", false) != -1;
}
#endif

// 26-07 起自带动态难度；归档版本用各自的 dynamic_ai_difficulty_<版本>.cfg。
stock bool AnneAI_IsDynamicDifficultyAvailable()
{
	if (AnneAI_GetVersionMonth() < 202607
		|| !LibraryExists("annehappy_dynamic_ai_difficulty"))
		return false;
	Handle plugin = FindPluginByFile("optional/AnneHappy/annehappy_dynamic_ai_difficulty.smx");
	if (plugin == null)
		plugin = FindPluginByFile("annehappy_dynamic_ai_difficulty.smx");
	return plugin != null && GetPluginStatus(plugin) == Plugin_Running;
}
