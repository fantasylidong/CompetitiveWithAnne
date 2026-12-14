#define RM_UNTRACKED_CVAR_RESET_PATH "configs/confogl_untracked_cvar_resets.txt"

stock File OpenUntrackedCvarFile(ConVar config, char[] path, int maxlength)
{
	char relative[PLATFORM_MAX_PATH];
	if (config != null)
		config.GetString(relative, sizeof(relative));
	TrimString(relative);
	if (!relative[0])
		strcopy(relative, sizeof(relative), RM_UNTRACKED_CVAR_RESET_PATH);

	BuildPath(Path_SM, path, maxlength, "%s", relative);
	return OpenFile(path, "r");
}

stock bool ParseResetCvarName(char[] line, char[] name, int maxlength)
{
	for (int i = 0; line[i]; i++)
	{
		if (line[i] == '#' || line[i] == ';' || (line[i] == '/' && line[i + 1] == '/'))
		{
			line[i] = '\0';
			break;
		}
	}
	if (!TrimString(line))
		return false;

	BreakString(line, name, maxlength);
	TrimString(name);
	// Never reset the next match's handoff state or re-apply a relative Charger scale.
	return name[0] != '\0' && strncmp(name, "pm_", 3, false) != 0
		&& !StrEqual(name, "confogl_match_change", false)
		&& !StrEqual(name, "confogl_match_map", false)
		&& !StrEqual(name, "confogl_customcfg", false)
		&& !StrEqual(name, "confogl_match_reloaded", false)
		&& !StrEqual(name, "confogl_match_execcfg_plugins", false)
		&& !StrEqual(name, "z_charge_max_force", false)
		&& !StrEqual(name, "z_charge_min_force", false);
}
