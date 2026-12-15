#if defined __confogl_configs_included
	#endinput
#endif
#define __confogl_configs_included

#define CONFIGS_MODULE_NAME				"Configs"

static const char
	customCfgDir[] = "cfgogl";

static char
	DirSeparator = '\0',
	configsPath[PLATFORM_MAX_PATH] = "\0",
	cfgPath[PLATFORM_MAX_PATH] = "\0",
	customCfgPath[PLATFORM_MAX_PATH] = "\0",
	customCfgName[PLATFORM_MAX_PATH] = "\0";

static ConVar
	hCustomConfig = null;

void Configs_APL()
{
	CreateNative("LGO_BuildConfigPath", _native_BuildConfigPath);
	CreateNative("LGO_ExecuteConfigCfg", _native_ExecConfigCfg);
	CreateNative("LGO_GetConfigName", _native_GetConfigName);
}

void Configs_OnModuleStart()
{
	InitPaths();

	hCustomConfig = CreateConVarEx("customcfg", "", "DONT TOUCH THIS CVAR! This is more magic bullshit!", FCVAR_DONTRECORD|FCVAR_UNLOGGED);

	char cfgString[PLATFORM_MAX_PATH];
	hCustomConfig.GetString(cfgString, sizeof(cfgString));
	SetCustomCfg(cfgString);

	hCustomConfig.RestoreDefault();
}

static void InitPaths()
{
	BuildPath(Path_SM, configsPath, sizeof(configsPath), "configs/confogl/");
	BuildPath(Path_SM, cfgPath, sizeof(cfgPath), "../../cfg/");

	DirSeparator = cfgPath[(strlen(cfgPath) - 1)];
}

bool ResolveCustomCfgDir(const char[] cfgname, char[] path, int maxlength, char[] resolvedName = "", int resolvedMax = 0)
{
	if (!cfgname[0])
		return false;

	int length = FormatEx(path, maxlength, "%s%s%c%s", cfgPath, customCfgDir, DirSeparator, cfgname);
	if (length + 1 < maxlength && DirExists(path))
	{
		path[length] = DirSeparator;
		path[length + 1] = 0;
		if (resolvedMax > 0)
			strcopy(resolvedName, resolvedMax, cfgname);
		return true;
	}

	if (StrContains(cfgname, "/") != -1 || StrContains(cfgname, "\\") != -1 || StrEqual(cfgname, ".") || StrEqual(cfgname, ".."))
		return false;

	char baseDir[PLATFORM_MAX_PATH];
	FormatEx(baseDir, sizeof(baseDir), "%s%s", cfgPath, customCfgDir);
	DirectoryListing dir = OpenDirectory(baseDir);
	if (dir == null)
		return false;

	char entry[PLATFORM_MAX_PATH];
	FileType type;
	bool found = false;
	while (dir.GetNext(entry, sizeof(entry), type))
	{
		if (type != FileType_Directory || !StrEqual(entry, cfgname, false))
			continue;

		length = FormatEx(path, maxlength, "%s%s%c%s", cfgPath, customCfgDir, DirSeparator, entry);
		if (length + 1 < maxlength && DirExists(path))
		{
			path[length] = DirSeparator;
			path[length + 1] = 0;
			if (resolvedMax > 0)
				strcopy(resolvedName, resolvedMax, entry);
			found = true;
		}
		break;
	}
	delete dir;
	return found;
}

bool SetCustomCfg(const char[] cfgname)
{
	if (!strlen(cfgname)) {
		customCfgPath[0] = 0;
		hCustomConfig.RestoreDefault();

		if (IsDebugEnabled()) {
			LogMessage("[%s] Custom Config Path Reset - Using Default", CONFIGS_MODULE_NAME);
		}

		return true;
	}

	char path[PLATFORM_MAX_PATH];
	char resolved[PLATFORM_MAX_PATH];
	if (!ResolveCustomCfgDir(cfgname, path, sizeof(path), resolved, sizeof(resolved))) {
		Debug_LogError(CONFIGS_MODULE_NAME, "Invalid custom config directory: %s", cfgname);
		return false;
	}

	strcopy(customCfgPath, sizeof(customCfgPath), path);
	strcopy(customCfgName, sizeof(customCfgName), resolved);
	hCustomConfig.SetString(resolved);

	return true;
}

void BuildConfigPath(char[] buffer, const int maxlength, const char[] sFileName)
{
	if (customCfgPath[0]) {
		FormatEx(buffer, maxlength, "%s%s", customCfgPath, sFileName);

		if (FileExists(buffer)) {
			if (IsDebugEnabled()) {
				LogMessage("[%s] Built custom config path: %s", CONFIGS_MODULE_NAME, buffer);
			}

			return;
		} else {
			if (IsDebugEnabled()) {
				LogMessage("[%s] Custom config not available: %s", CONFIGS_MODULE_NAME, buffer);
			}
		}
	}

	FormatEx(buffer, maxlength, "%s%s", configsPath, sFileName);
	if (IsDebugEnabled()) {
		LogMessage("[%s] Built default config path: %s", CONFIGS_MODULE_NAME, buffer);
	}
}

bool ResolveExecCfgArg(const char[] sFileName, char[] sOut, int iMaxLen)
{
	if (strlen(sFileName) == 0) {
		return false;
	}

	char sFilePath[PLATFORM_MAX_PATH];

	if (customCfgPath[0]) {
		FormatEx(sFilePath, sizeof(sFilePath), "%s%s", customCfgPath, sFileName);

		if (FileExists(sFilePath)) {
			if (IsDebugEnabled()) {
				LogMessage("[%s] Executing custom cfg file %s", CONFIGS_MODULE_NAME, sFilePath);
			}

			FormatEx(sOut, iMaxLen, "%s%s", customCfgPath[strlen(cfgPath)], sFileName);
			return true;
		} else {
			if (IsDebugEnabled()) {
				LogMessage("[%s] Couldn't find custom cfg file %s, trying default", CONFIGS_MODULE_NAME, sFilePath);
			}
		}
	}

	FormatEx(sFilePath, sizeof(sFilePath), "%s%s", cfgPath, sFileName);

	if (FileExists(sFilePath)) {
		if (IsDebugEnabled()) {
			LogMessage("[%s] Executing default config %s", CONFIGS_MODULE_NAME, sFilePath);
		}

		strcopy(sOut, iMaxLen, sFileName);
		return true;
	}

	Debug_LogError(CONFIGS_MODULE_NAME, "Could not execute server config \"%s\", file not found", sFilePath);
	return false;
}

void ExecuteCfg(const char[] sFileName)
{
	char sExecArg[PLATFORM_MAX_PATH];
	if (!ResolveExecCfgArg(sFileName, sExecArg, sizeof(sExecArg))) {
		return;
	}

	ServerCommand("exec %s", sExecArg);
}

static int _native_BuildConfigPath(Handle plugin, int numParams)
{
	int iLen = 0;
	GetNativeStringLength(3, iLen);

	int iNewLen = iLen + 1;
	char[] sFileName = new char[iNewLen];
	GetNativeString(3, sFileName, iNewLen);

	iLen = GetNativeCell(2);

	char[] sBuf = new char[iLen];
	BuildConfigPath(sBuf, iLen, sFileName);
	SetNativeString(1, sBuf, iLen);

	return 1;
}

static int _native_ExecConfigCfg(Handle plugin, int numParams)
{
	int iLen = 0;
	GetNativeStringLength(1, iLen);

	int iNewLen = iLen + 1;
	char[] sFileName = new char[iNewLen];
	GetNativeString(1, sFileName, iNewLen);

	ExecuteCfg(sFileName);

	return 1;
}

static int _native_GetConfigName(Handle plugin, int numParams)
{
	SetNativeString(1, customCfgName, GetNativeCell(2), true);
	return 1;
}
