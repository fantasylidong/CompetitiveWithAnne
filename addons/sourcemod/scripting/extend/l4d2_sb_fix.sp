#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <colors>
#include <sdktools>
#include <sdkhooks>

public Plugin myinfo =
{
	name = "L4D2 Survivor Bot Fix",
	author = "DingbatFlat, HarryPotter",
	description = "Survivor Bot Fix. Improve Survivor Bot",
	version = "1.10",
	url = ""
}

/*
// ====================================================================================================

About:

- Main items that can be improve bots by introducing this plugin.

Help a pinning Survivor.
Attack a Common Infected.
Attack a Special Infected.
Attack a Tank.
Bash a flying Hunter and Jockey.
Shoot a tank rock.
Shoot a Witch (Controls the attack timing when have a shotgun).
Restrict switching to the sub weapon.

And the action during incapacitated.

// ====================================================================================================
*/

#define SOUND_SELECT "level/gnomeftw.wav"
#define SOUND_SWING	"ui/pickup_guitarriff10.wav"

#define ZC_SMOKER       1
#define ZC_BOOMER       2
#define ZC_HUNTER       3
#define ZC_SPITTER      4
#define ZC_JOCKEY       5
#define ZC_CHARGER      6
#define ZC_TANK         8

#define MAXPLAYERS1     (MAXPLAYERS + 1)
#define MAXENTITIES     2048

#define WITCH_INCAPACITATED 1
#define WITCH_KILLED 2

// Target acquisition throttle (~13.3Hz, within 10~15Hz budget)
#define SB_SCAN_INTERVAL 0.075
#define OWNER_SMOKER_RANGE_SQ (750.0 * 750.0)

enum struct BotScanCache
{
	float nextScanTime;
	bool lastScanIncap;
	int aHunterJockey;
	int aCapSmoker;
	int aCapSurvivor;
	int aCapInfected;
	int aTankRockRef;
	int aWitchRef;
	int aCommonRef;
	int iCIMeleeCount;
	int newTarget;

	int incapCapper;
	int incapCommonRef;
	int incapTarget;
}

/****************************************************************************************************/

// ====================================================================================================
// Handle
// ====================================================================================================
ConVar sb_fix_enabled				= null;
ConVar sb_fix_select_type			= null;
ConVar sb_fix_select_number		= null;
ConVar sb_fix_select_character_name	= null;

ConVar sb_fix_dont_switch_secondary	= null;

ConVar sb_fix_help_enabled			= null;
ConVar sb_fix_help_range			= null;
ConVar sb_fix_help_shove_type		= null;
ConVar sb_fix_help_shove_reloading	= null;

ConVar sb_fix_ci_enabled			= null;
ConVar sb_fix_ci_range				= null;
ConVar sb_fix_ci_melee_allow		= null;
ConVar sb_fix_ci_melee_range		= null;

ConVar sb_fix_si_enabled			= null;
ConVar sb_fix_si_range				= null;
ConVar sb_fix_si_ignore_boomer		= null;
ConVar sb_fix_si_ignore_boomer_range	= null;

ConVar sb_fix_tank_enabled			= null;
ConVar sb_fix_tank_range			= null;

ConVar sb_fix_si_tank_priority_type	= null;

ConVar sb_fix_bash_enabled			= null;
ConVar sb_fix_bash_hunter_chance	= null;
ConVar sb_fix_bash_hunter_range	= null;
ConVar sb_fix_bash_jockey_chance	= null;
ConVar sb_fix_bash_jockey_range		= null;

ConVar sb_fix_rock_enabled			= null;
ConVar sb_fix_rock_range			= null;

ConVar sb_fix_witch_enabled		= null;
ConVar sb_fix_witch_range			= null;
ConVar sb_fix_witch_range_incapacitated	= null;
ConVar sb_fix_witch_range_killed		= null;
ConVar sb_fix_witch_shotgun_control	= null;
ConVar sb_fix_witch_shotgun_range_max	= null;
ConVar sb_fix_witch_shotgun_range_min	= null;

ConVar sb_fix_prioritize_ownersmoker	= null;

ConVar sb_fix_incapacitated_enabled	= null;

ConVar sb_fix_debug				= null;

// ====================================================================================================
// SendProp
// ====================================================================================================
int g_Velo, g_iOffsetAmmo, g_iPrimaryAmmoType;

// ====================================================================================================
// Cached ConVars
// ====================================================================================================
bool g_bEnabled;
int c_iSelectType;
int c_iSelectNumber;

bool c_bDontSwitchSecondary;

bool c_bHelp_Enabled;
float c_fHelp_Range;
float c_fHelp_RangeSq;
int c_iHelp_ShoveType;
bool c_bHelp_ShoveOnlyReloading;

bool c_bCI_Enabled;
float c_fCI_Range;
float c_fCI_RangeSq;
bool c_bCI_MeleeEnabled;
float c_fCI_MeleeRange;
float c_fCI_MeleeRangeSq;

bool c_bSI_Enabled;
float c_fSI_Range;
float c_fSI_RangeSq;
bool c_bSI_IgnoreBoomer;
float c_fSI_IgnoreBoomerRange;
float c_fSI_IgnoreBoomerRangeSq;

bool c_bTank_Enabled;
float c_fTank_Range;
float c_fTank_RangeSq;

int c_iSITank_PriorityType;

bool c_bBash_Enabled;
int c_iBash_HunterChance;
float c_fBash_HunterRange;
float c_fBash_HunterRangeSq;
int c_iBash_JockeyChance;
float c_fBash_JockeyRange;
float c_fBash_JockeyRangeSq;

bool c_bRock_Enabled;
float c_fRock_Range;
float c_fRock_RangeSq;

bool c_bWitch_Enabled;
float c_fWitch_Range;
float c_fWitch_RangeSq;
float c_fWitch_Range_Incapacitated;
float c_fWitch_Range_IncapacitatedSq;
float c_fWitch_Range_Killed;
float c_fWitch_Range_KilledSq;
bool c_bWitch_Shotgun_Control;
float c_fWitch_Shotgun_Range_Max;
float c_fWitch_Shotgun_Range_Min;

bool c_bPrioritize_OwnerSmoker;

bool c_bIncapacitated_Enabled;

bool c_bDebug_Enabled;

// ====================================================================================================
// Compact Entity Tracking (replaces 3x O(2048) scans)
// ====================================================================================================
int g_iCommonList[MAXENTITIES];
int g_iCommonPos[MAXENTITIES];
int g_iCommonCount;

int g_iWitchList[MAXENTITIES];
int g_iWitchPos[MAXENTITIES];
int g_iWitchCount;
int g_iWitch_Process[MAXENTITIES];

int g_iRockList[MAXENTITIES];
int g_iRockPos[MAXENTITIES];
int g_iRockCount;

bool g_bWitchActive = false;

// ====================================================================================================
// Per-Client State
// ====================================================================================================
int g_Stock_NextThinkTick[MAXPLAYERS1];
bool g_bWeaponSwitchHooked[MAXPLAYERS1];
bool g_bFixTarget[MAXPLAYERS1];
bool g_bDanger[MAXPLAYERS1];
bool g_bCommonWithinMelee[MAXPLAYERS1];
bool g_bShove[MAXPLAYERS1][MAXPLAYERS1];
BotScanCache g_BotCache[MAXPLAYERS1];

// ====================================================================================================
// Round
// ====================================================================================================
bool LeftSafeRoom = false;
bool TimerAlreadyWorking = false;

/****************************************************************************************************/

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "Plugin only supports Left 4 Dead 2.");
		return APLRes_SilentFailure;
	}

	RegPluginLibrary("l4d2_sb_fix");
	return APLRes_Success;
}

public void OnPluginStart()
{
	LoadTranslations("l4d2_sb_fix.phrases");

	// Loaded on-demand via vote: default enabled when loaded.
	sb_fix_enabled				= CreateConVar("sb_fix_enabled", "0", "Enable the plugin. <0: Disable, 1: Enable>", FCVAR_NONE, true, 0.0, true, 1.0);
	// ---------------------------------
	sb_fix_select_type				= CreateConVar("sb_fix_select_type", "0", "Which survivor bots to improved. <0: All, 1: Randomly select X people when left the safe area, 2: Enter the character name of the survivor bot to improve in \"sb_fix_select_character_name\">", FCVAR_NONE, true, 0.0, true, 2.0);
	sb_fix_select_number			= CreateConVar("sb_fix_select_number", "1", "If \"sb_fix_select_type\" is 1, Enter the number of survivor bots. <0 ~ 4>", FCVAR_NONE, true, 0.0);
	sb_fix_select_character_name	= CreateConVar("sb_fix_select_character_name", "", "If \"sb_fix_select_type\" is 4, Enter the character name to improved. Separate with spaces. Example: \"nick francis bill\"", FCVAR_NONE);
	// ---------------------------------
	sb_fix_dont_switch_secondary	= CreateConVar("sb_fix_dont_switch_secondary", "1", "Disallow switching to the secondary weapon until the primary weapon is out of ammo. <0:No, 1:Yes | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	// ---------------------------------
	sb_fix_help_enabled			= CreateConVar("sb_fix_help_enabled", "1", "Help a pinning survivor. <0: Disable, 1: Enable | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	sb_fix_help_range				= CreateConVar("sb_fix_help_range", "1200", "Range to shoot/search a pinning survivor. <1 ~ 3000 | def: 1200>", FCVAR_NONE, true, 1.0, true, 3000.0);
	sb_fix_help_shove_type			= CreateConVar("sb_fix_help_shove_type", "2", "Whether to help by shove. <0: Not help by shove, 1: Smoker only, 2: Smoker and Jockey, 3: Smoker, Jockey and Hunter | def: 2>", FCVAR_NONE, true, 0.0, true, 3.0);
	sb_fix_help_shove_reloading		= CreateConVar("sb_fix_help_shove_reloading", "0", "If \"sb_fix_help_shove_type\" is 2 or more, it is shove only while reloading. <0: No, 1: Yes | def: 0>", FCVAR_NONE, true, 0.0, true, 1.0);
	// ---------------------------------
	sb_fix_ci_enabled				= CreateConVar("sb_fix_ci_enabled", "1", "Deal with Common Infecteds. <0: Disable, 1: Enable | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	sb_fix_ci_range				= CreateConVar("sb_fix_ci_range", "500", "Range to shoot/search a Common Infected. <1 ~ 2000 | def: 500>", FCVAR_NONE, true, 1.0, true, 2000.0);
	sb_fix_ci_melee_allow			= CreateConVar("sb_fix_ci_melee_allow", "1", "Allow to deal with the melee weapon. <0: Disable 1: Enable | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	sb_fix_ci_melee_range			= CreateConVar("sb_fix_ci_melee_range", "160", "If \"sb_fix_ci_melee_allow\" is enabled, range to deal with the melee weapon. <1 ~ 500 | def: 160>", FCVAR_NONE, true, 1.0, true, 500.0);
	// ---------------------------------
	sb_fix_si_enabled				= CreateConVar("sb_fix_si_enabled", "1", "Deal with Special Infecteds. <0: Disable, 1: Enable | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	sb_fix_si_range				= CreateConVar("sb_fix_si_range", "500", "Range to shoot/search a Special Infected. <1 ~ 3000 | def: 500>", FCVAR_NONE, true, 1.0, true, 3000.0);
	sb_fix_si_ignore_boomer		= CreateConVar("sb_fix_si_ignore_boomer", "1", "Ignore a Boomer near Survivors (and shove a Boomer). <0: No, 1: Yes | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	sb_fix_si_ignore_boomer_range	= CreateConVar("sb_fix_si_ignore_boomer_range", "200", "Range to ignore a Boomer. <1 ~ 900 | def: 200>", FCVAR_NONE, true, 1.0, true, 500.0);
	// ---------------------------------
	sb_fix_tank_enabled			= CreateConVar("sb_fix_tank_enabled", "1", "Deal with Tanks. <0: Disable, 1: Enable | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	sb_fix_tank_range				= CreateConVar("sb_fix_tank_range", "1200", "Range to shoot/search a Tank. <1 ~ 3000 | def: 1200>", FCVAR_NONE, true, 1.0, true, 3000.0);
	// ---------------------------------
	sb_fix_si_tank_priority_type		= CreateConVar("sb_fix_si_tank_priority_type", "0", "When a Special Infected and a Tank is together within the specified range, which to prioritize. <0: Nearest, 1: Special Infected, 2: Tank | def: 0>", FCVAR_NONE, true, 0.0, true, 2.0);
	// ---------------------------------
	sb_fix_bash_enabled			= CreateConVar("sb_fix_bash_enabled", "1", "Bash a flying Hunter or Jockey. <0: Disable, 1: Enable | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	sb_fix_bash_hunter_chance		= CreateConVar("sb_fix_bash_hunter_chance", "100", "Chance of bash a flying Hunter. (Even 100 doesn't can perfectly shove). <1 ~ 100 | def: 100>", FCVAR_NONE, true, 0.0, true, 100.0);
	sb_fix_bash_hunter_range		= CreateConVar("sb_fix_bash_hunter_range", "145", "Range to bash/search a flying Hunter. <1 ~ 500 | def: 145>", FCVAR_NONE, true, 1.0, true, 500.0);
	sb_fix_bash_jockey_chance		= CreateConVar("sb_fix_bash_jockey_chance", "100", "Chance of bash a flying Jockey. (Even 100 doesn't can perfectly shove). <1 ~ 100 | def: 100>", FCVAR_NONE, true, 0.0, true, 100.0);
	sb_fix_bash_jockey_range		= CreateConVar("sb_fix_bash_jockey_range", "125", "Range to bash/search a flying Jockey. <1 ~ 500 | def: 125>", FCVAR_NONE, true, 1.0, true, 500.0);
	// ---------------------------------
	sb_fix_rock_enabled			= CreateConVar("sb_fix_rock_enabled", "1", "Shoot a tank rock. <0: Disable, 1: Enable | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	sb_fix_rock_range				= CreateConVar("sb_fix_rock_range", "700", "Range to shoot/search a tank rock. <1 ~ 2000 | def: 700>", FCVAR_NONE, true, 1.0, true, 2000.0);
	// ---------------------------------
	sb_fix_witch_enabled			= CreateConVar("sb_fix_witch_enabled", "1", "Shoot a rage Witch. <0: Disable, 1: Enable | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	sb_fix_witch_range				= CreateConVar("sb_fix_witch_range", "1500", "Range to shoot/search a rage Witch. <1 ~ 2000 | def: 1500>", FCVAR_NONE, true, 1.0, true, 2000.0);
	sb_fix_witch_range_incapacitated	= CreateConVar("sb_fix_witch_range_incapacitated", "1000", "Range to shoot/search a Witch that incapacitated a survivor. <0 ~ 2000 | def: 1000>", FCVAR_NONE, true, 0.0, true, 2000.0);
	sb_fix_witch_range_killed		= CreateConVar("sb_fix_witch_range_killed", "0", "Range to shoot/search a Witch that killed a survivor. <0 ~ 2000 | def: 0>", FCVAR_NONE, true, 0.0, true, 2000.0);
	sb_fix_witch_shotgun_control	= CreateConVar("sb_fix_witch_shotgun_control", "1", "[Witch] If have the shotgun, controls the attack timing. <0: Disable, 1: Enable | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	sb_fix_witch_shotgun_range_max	= CreateConVar("sb_fix_witch_shotgun_range_max", "300", "If a Witch is within distance of the values, stop the attack. <1 ~ 1000 | def: 300>", FCVAR_NONE, true, 1.0, true, 1000.0);
	sb_fix_witch_shotgun_range_min	= CreateConVar("sb_fix_witch_shotgun_range_min", "70", "If a Witch is at distance of the values or more, stop the attack. <1 ~ 500 | def: 70>", FCVAR_NONE, true, 1.0, true, 500.0);
	// ---------------------------------
	sb_fix_prioritize_ownersmoker	= CreateConVar("sb_fix_prioritize_ownersmoker", "1", "Priority given to dealt a Smoker that is try to pinning self. <0: No, 1: Yes | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	// ---------------------------------
	sb_fix_incapacitated_enabled		= CreateConVar("sb_fix_incapacitated_enabled", "1", "Enable Incapacitated Cmd. <0: Disable, 1: Enable | def: 1>", FCVAR_NONE, true, 0.0, true, 1.0);
	// ---------------------------------
	sb_fix_debug					= CreateConVar("sb_fix_debug", "0", "[For debug] Print the action status. <0:Disable, 1:Enable>", FCVAR_NONE, true, 0.0, true, 1.0);

	sb_fix_help_enabled.AddChangeHook(SBHelp_ChangeConvar);
	sb_fix_help_range.AddChangeHook(SBHelp_ChangeConvar);
	sb_fix_help_shove_type.AddChangeHook(SBHelp_ChangeConvar);
	sb_fix_help_shove_reloading.AddChangeHook(SBHelp_ChangeConvar);
	// ---------------------------------
	sb_fix_ci_enabled.AddChangeHook(SBCI_ChangeConvar);
	sb_fix_ci_range.AddChangeHook(SBCI_ChangeConvar);
	sb_fix_ci_melee_allow.AddChangeHook(SBCI_ChangeConvar);
	sb_fix_ci_melee_range.AddChangeHook(SBCI_ChangeConvar);
	// ---------------------------------
	sb_fix_si_enabled.AddChangeHook(SBSI_ChangeConvar);
	sb_fix_si_range.AddChangeHook(SBSI_ChangeConvar);
	sb_fix_si_ignore_boomer.AddChangeHook(SBSI_ChangeConvar);
	sb_fix_si_ignore_boomer_range.AddChangeHook(SBSI_ChangeConvar);
	// ---------------------------------
	sb_fix_tank_enabled.AddChangeHook(SBTank_ChangeConvar);
	sb_fix_tank_range.AddChangeHook(SBTank_ChangeConvar);
	// ---------------------------------
	sb_fix_si_tank_priority_type.AddChangeHook(SBTank_ChangeConvar);
	// ---------------------------------
	sb_fix_bash_enabled.AddChangeHook(SBBash_ChangeConvar);
	sb_fix_bash_hunter_chance.AddChangeHook(SBBash_ChangeConvar);
	sb_fix_bash_hunter_range.AddChangeHook(SBBash_ChangeConvar);
	sb_fix_bash_jockey_chance.AddChangeHook(SBBash_ChangeConvar);
	sb_fix_bash_jockey_range.AddChangeHook(SBBash_ChangeConvar);
	// ---------------------------------
	sb_fix_rock_enabled.AddChangeHook(SBEnt_ChangeConvar);
	sb_fix_rock_range.AddChangeHook(SBEnt_ChangeConvar);
	sb_fix_witch_enabled.AddChangeHook(SBEnt_ChangeConvar);
	sb_fix_witch_range.AddChangeHook(SBEnt_ChangeConvar);
	sb_fix_witch_range_incapacitated.AddChangeHook(SBEnt_ChangeConvar);
	sb_fix_witch_range_killed.AddChangeHook(SBEnt_ChangeConvar);
	sb_fix_witch_shotgun_control.AddChangeHook(SBEnt_ChangeConvar);
	sb_fix_witch_shotgun_range_max.AddChangeHook(SBEnt_ChangeConvar);
	sb_fix_witch_shotgun_range_min.AddChangeHook(SBEnt_ChangeConvar);
	// ---------------------------------
	sb_fix_enabled.AddChangeHook(SBConfigChangeConvar);
	sb_fix_select_type.AddChangeHook(SBConfigChangeConvar);
	sb_fix_select_number.AddChangeHook(SBConfigChangeConvar);
	sb_fix_dont_switch_secondary.AddChangeHook(SBConfigChangeConvar);
	sb_fix_prioritize_ownersmoker.AddChangeHook(SBConfigChangeConvar);
	sb_fix_incapacitated_enabled.AddChangeHook(SBConfigChangeConvar);
	sb_fix_debug.AddChangeHook(SBConfigChangeConvar);
	// ---------------------------------
	sb_fix_select_type.AddChangeHook(SBSelectChangeConvar);
	sb_fix_select_number.AddChangeHook(SBSelectChangeConvar);
	sb_fix_select_character_name.AddChangeHook(SBSelectChangeConvar);

	AutoExecConfig(true, "l4d2_sb_fix");
	RefreshAllConVars();
	ResetEntityTracking();

	HookEvent("round_start", Event_RoundStart);
	HookEvent("player_team", Event_PlayerTeam);
	HookEvent("bot_player_replace", Event_BotAndPlayerReplace, EventHookMode_Post);
	HookEvent("player_bot_replace", Event_PlayerBotReplace, EventHookMode_Post);

	HookEvent("player_incapacitated", Event_PlayerIncapacitated);
	HookEvent("player_death", Event_PlayerDeath);

	HookEvent("witch_harasser_set", Event_WitchRage);

	g_Velo = FindSendPropInfo("CBasePlayer", "m_vecVelocity[0]");
	g_iOffsetAmmo = FindSendPropInfo("CTerrorPlayer", "m_iAmmo");
	g_iPrimaryAmmoType = FindSendPropInfo("CBaseCombatWeapon", "m_iPrimaryAmmoType");

	for (int x = 1; x <= MaxClients; x++)
	{
		ResetClientState(x, false);
	}

	CreateTimer(3.0, Timer_ShoveChance, _, TIMER_REPEAT);
}

public void OnPluginEnd()
{
	// The ConVar outlives this plugin and is read by RPG and the score rules.
	if (sb_fix_enabled != null)
		sb_fix_enabled.BoolValue = false;

	for (int x = 1; x <= MaxClients; x++)
	{
		UnhookBotWeaponSwitch(x);
	}
}

public void OnMapStart()
{
	PrecacheSound(SOUND_SELECT);
	PrecacheSound(SOUND_SWING);

	RefreshAllConVars();
	ResetEntityTracking();
	ScanExistingEntities();
	TimerAlreadyWorking = false;

	for (int x = 1; x <= MaxClients; x++)
	{
		// Do not clear g_bWeaponSwitchHooked here (OnMapEnd handles map-change reset);
		// SyncBotWeaponSwitchHook guards against double-hooking on late load.
		g_bFixTarget[x] = false;
		g_bDanger[x] = false;
		g_bCommonWithinMelee[x] = false;
		g_Stock_NextThinkTick[x] = 0;
		ResetBotScanCache(x);
		for (int y = 1; y <= MaxClients; y++)
		{
			g_bShove[x][y] = false;
		}

		if (IsClientInGame(x))
		{
			SyncBotWeaponSwitchHook(x, GetClientTeam(x));
		}
	}

	if (LeftStartArea())
	{
		LeftSafeRoom = true;
		SelectImprovedTarget();
	}
	else
	{
		LeftSafeRoom = false;
		InitTimers();
	}
}

public void OnMapEnd()
{
	ResetEntityTracking();
	LeftSafeRoom = false;
	TimerAlreadyWorking = false;

	for (int x = 1; x <= MaxClients; x++)
	{
		ResetClientState(x, false);
	}
}

public void OnConfigsExecuted()
{
	RefreshAllConVars();
}

public void OnAllPluginsLoaded()
{
	RefreshAllConVars();
}

void RefreshAllConVars()
{
	input_Help();
	input_CI();
	input_SI();
	input_Tank();
	input_Bash();
	input_Entity();
	inputConfig();
}

public void SBHelp_ChangeConvar(Handle convar, const char[] oldValue, const char[] newValue)	{ input_Help(); }
public void SBCI_ChangeConvar(Handle convar, const char[] oldValue, const char[] newValue)	{ input_CI(); }
public void SBSI_ChangeConvar(Handle convar, const char[] oldValue, const char[] newValue)	{ input_SI(); }
public void SBTank_ChangeConvar(Handle convar, const char[] oldValue, const char[] newValue)	{ input_Tank(); }
public void SBBash_ChangeConvar(Handle convar, const char[] oldValue, const char[] newValue)	{ input_Bash(); }
public void SBEnt_ChangeConvar(Handle convar, const char[] oldValue, const char[] newValue)	{ input_Entity(); }

public void SBConfigChangeConvar(Handle convar, const char[] oldValue, const char[] newValue)
{
	bool wasEnabled = g_bEnabled;
	inputConfig();
	// 投票按需加载时 OnMapStart 早于 sm_cvar sb_fix_enabled 1，这里在 0→1 时补选改进目标。
	if (convar == sb_fix_enabled && !wasEnabled && g_bEnabled)
		SelectImprovedTarget();
}

public void SBSelectChangeConvar(Handle convar, const char[] oldValue, const char[] newValue) { SelectImprovedTarget(); }

void input_Help()
{
	c_bHelp_Enabled = GetConVarBool(sb_fix_help_enabled);
	c_fHelp_Range = GetConVarInt(sb_fix_help_range) * 1.0;
	c_fHelp_RangeSq = c_fHelp_Range * c_fHelp_Range;
	c_iHelp_ShoveType = GetConVarInt(sb_fix_help_shove_type);
	c_bHelp_ShoveOnlyReloading = GetConVarBool(sb_fix_help_shove_reloading);
}

void input_CI()
{
	c_bCI_Enabled = GetConVarBool(sb_fix_ci_enabled);
	c_fCI_Range = GetConVarInt(sb_fix_ci_range) * 1.0;
	c_fCI_RangeSq = c_fCI_Range * c_fCI_Range;
	c_bCI_MeleeEnabled = GetConVarBool(sb_fix_ci_melee_allow);
	c_fCI_MeleeRange = GetConVarInt(sb_fix_ci_melee_range) * 1.0;
	c_fCI_MeleeRangeSq = c_fCI_MeleeRange * c_fCI_MeleeRange;
}

void input_SI()
{
	c_bSI_Enabled = GetConVarBool(sb_fix_si_enabled);
	c_fSI_Range = GetConVarInt(sb_fix_si_range) * 1.0;
	c_fSI_RangeSq = c_fSI_Range * c_fSI_Range;
	c_bSI_IgnoreBoomer = GetConVarBool(sb_fix_si_ignore_boomer);
	c_fSI_IgnoreBoomerRange = GetConVarInt(sb_fix_si_ignore_boomer_range) * 1.0;
	c_fSI_IgnoreBoomerRangeSq = c_fSI_IgnoreBoomerRange * c_fSI_IgnoreBoomerRange;
}

void input_Tank()
{
	c_bTank_Enabled = GetConVarBool(sb_fix_tank_enabled);
	c_fTank_Range = GetConVarInt(sb_fix_tank_range) * 1.0;
	c_fTank_RangeSq = c_fTank_Range * c_fTank_Range;

	c_iSITank_PriorityType = GetConVarInt(sb_fix_si_tank_priority_type);
}

void input_Bash()
{
	c_bBash_Enabled = GetConVarBool(sb_fix_bash_enabled);
	c_iBash_HunterChance = GetConVarInt(sb_fix_bash_hunter_chance);
	c_fBash_HunterRange = GetConVarInt(sb_fix_bash_hunter_range) * 1.0;
	c_fBash_HunterRangeSq = c_fBash_HunterRange * c_fBash_HunterRange;
	c_iBash_JockeyChance = GetConVarInt(sb_fix_bash_jockey_chance);
	c_fBash_JockeyRange = GetConVarInt(sb_fix_bash_jockey_range) * 1.0;
	c_fBash_JockeyRangeSq = c_fBash_JockeyRange * c_fBash_JockeyRange;
}

void input_Entity()
{
	c_bRock_Enabled = GetConVarBool(sb_fix_rock_enabled);
	c_fRock_Range = GetConVarInt(sb_fix_rock_range) * 1.0;
	c_fRock_RangeSq = c_fRock_Range * c_fRock_Range;

	c_bWitch_Enabled = GetConVarBool(sb_fix_witch_enabled);
	c_fWitch_Range = GetConVarInt(sb_fix_witch_range) * 1.0;
	c_fWitch_RangeSq = c_fWitch_Range * c_fWitch_Range;
	c_fWitch_Range_Incapacitated = GetConVarInt(sb_fix_witch_range_incapacitated) * 1.0;
	c_fWitch_Range_IncapacitatedSq = c_fWitch_Range_Incapacitated * c_fWitch_Range_Incapacitated;
	c_fWitch_Range_Killed = GetConVarInt(sb_fix_witch_range_killed) * 1.0;
	c_fWitch_Range_KilledSq = c_fWitch_Range_Killed * c_fWitch_Range_Killed;
	c_bWitch_Shotgun_Control = GetConVarBool(sb_fix_witch_shotgun_control);
	c_fWitch_Shotgun_Range_Max = GetConVarInt(sb_fix_witch_shotgun_range_max) * 1.0;
	c_fWitch_Shotgun_Range_Min = GetConVarInt(sb_fix_witch_shotgun_range_min) * 1.0;
}

void inputConfig()
{
	g_bEnabled = GetConVarBool(sb_fix_enabled);
	c_iSelectType = GetConVarInt(sb_fix_select_type);
	c_iSelectNumber = GetConVarInt(sb_fix_select_number);

	c_bDontSwitchSecondary = GetConVarBool(sb_fix_dont_switch_secondary);

	c_bPrioritize_OwnerSmoker = GetConVarBool(sb_fix_prioritize_ownersmoker);

	c_bIncapacitated_Enabled = GetConVarBool(sb_fix_incapacitated_enabled);

	c_bDebug_Enabled = GetConVarBool(sb_fix_debug);
}

/****************************************************************************************************/

/* ================================================================================================
*=
*=		Compact Entity Array Management
*=
================================================================================================ */
void ResetEntityTracking()
{
	for (int i = 0; i < MAXENTITIES; i++)
	{
		g_iCommonPos[i] = -1;
		g_iWitchPos[i] = -1;
		g_iWitch_Process[i] = 0;
		g_iRockPos[i] = -1;
	}
	g_iCommonCount = 0;
	g_iWitchCount = 0;
	g_iRockCount = 0;
	g_bWitchActive = false;
}

void TrackCommon(int entity)
{
	if (g_iCommonPos[entity] == -1)
	{
		g_iCommonPos[entity] = g_iCommonCount;
		g_iCommonList[g_iCommonCount++] = entity;
	}
}

void UntrackCommon(int entity)
{
	int pos = g_iCommonPos[entity];
	if (pos == -1)
		return;

	int last = g_iCommonList[--g_iCommonCount];
	if (pos < g_iCommonCount)
	{
		g_iCommonList[pos] = last;
		g_iCommonPos[last] = pos;
	}
	g_iCommonPos[entity] = -1;
}

void TrackWitch(int entity)
{
	g_iWitch_Process[entity] = 0;
	if (g_iWitchPos[entity] == -1)
	{
		g_iWitchPos[entity] = g_iWitchCount;
		g_iWitchList[g_iWitchCount++] = entity;
	}
}

void UntrackWitch(int entity)
{
	g_iWitch_Process[entity] = 0;
	int pos = g_iWitchPos[entity];
	if (pos == -1)
		return;

	int last = g_iWitchList[--g_iWitchCount];
	if (pos < g_iWitchCount)
	{
		g_iWitchList[pos] = last;
		g_iWitchPos[last] = pos;
	}
	g_iWitchPos[entity] = -1;
}

void TrackRock(int entity)
{
	if (g_iRockPos[entity] == -1)
	{
		g_iRockPos[entity] = g_iRockCount;
		g_iRockList[g_iRockCount++] = entity;
	}
}

void UntrackRock(int entity)
{
	int pos = g_iRockPos[entity];
	if (pos == -1)
		return;

	int last = g_iRockList[--g_iRockCount];
	if (pos < g_iRockCount)
	{
		g_iRockList[pos] = last;
		g_iRockPos[last] = pos;
	}
	g_iRockPos[entity] = -1;
}

void ScanExistingEntities()
{
	int maxEnts = GetMaxEntities();
	if (maxEnts > MAXENTITIES)
		maxEnts = MAXENTITIES;

	char classname[32];
	for (int entity = MaxClients + 1; entity < maxEnts; entity++)
	{
		if (!IsValidEntity(entity))
			continue;

		GetEntityClassname(entity, classname, sizeof(classname));
		if (classname[0] == 'i' && strcmp(classname, "infected") == 0)
		{
			TrackCommon(entity);
		}
		else if (classname[0] == 'w' && strcmp(classname, "witch") == 0)
		{
			TrackWitch(entity);
			if (GetEntProp(entity, Prop_Data, "m_iHealth") > 0 && IsWitchRage(entity))
			{
				g_bWitchActive = true;
			}
		}
		else if (classname[0] == 't' && strcmp(classname, "tank_rock") == 0)
		{
			TrackRock(entity);
		}
	}
}

/* ================================================================================================
*=
*=		Per-Client State & Dynamic WeaponSwitch Hook (Team 2 Survivor Bots Only)
*=
================================================================================================ */
void ResetBotScanCache(int client)
{
	g_BotCache[client].nextScanTime = 0.0;
	g_BotCache[client].lastScanIncap = false;
	g_BotCache[client].aHunterJockey = -1;
	g_BotCache[client].aCapSmoker = -1;
	g_BotCache[client].aCapSurvivor = -1;
	g_BotCache[client].aCapInfected = -1;
	g_BotCache[client].aTankRockRef = INVALID_ENT_REFERENCE;
	g_BotCache[client].aWitchRef = INVALID_ENT_REFERENCE;
	g_BotCache[client].aCommonRef = INVALID_ENT_REFERENCE;
	g_BotCache[client].iCIMeleeCount = 0;
	g_BotCache[client].newTarget = -1;
	g_BotCache[client].incapCapper = -1;
	g_BotCache[client].incapCommonRef = INVALID_ENT_REFERENCE;
	g_BotCache[client].incapTarget = -1;
}

void ResetClientState(int client, bool unhook)
{
	if (client <= 0 || client > MaxClients)
		return;

	if (unhook)
		UnhookBotWeaponSwitch(client);
	else
		g_bWeaponSwitchHooked[client] = false;

	g_bFixTarget[client] = false;
	g_bDanger[client] = false;
	g_bCommonWithinMelee[client] = false;
	g_Stock_NextThinkTick[client] = 0;
	ResetBotScanCache(client);

	for (int x = 1; x <= MaxClients; x++)
	{
		g_bShove[client][x] = false;
		g_bShove[x][client] = false;
	}
}

void SyncBotWeaponSwitchHook(int client, int team)
{
	if (client <= 0 || client > MaxClients)
		return;

	if (team == 2 && IsClientInGame(client) && IsFakeClient(client))
	{
		if (!g_bWeaponSwitchHooked[client])
		{
			SDKHook(client, SDKHook_WeaponSwitch, WeaponSwitch);
			g_bWeaponSwitchHooked[client] = true;
		}
	}
	else
	{
		UnhookBotWeaponSwitch(client);
	}
}

void UnhookBotWeaponSwitch(int client)
{
	if (client <= 0 || client > MaxClients || !g_bWeaponSwitchHooked[client])
		return;

	if (IsClientInGame(client))
		SDKUnhook(client, SDKHook_WeaponSwitch, WeaponSwitch);

	g_bWeaponSwitchHooked[client] = false;
}

public void OnClientPutInServer(int client)
{
	ResetClientState(client, false);
	SyncBotWeaponSwitchHook(client, GetClientTeam(client));
}

public void OnClientDisconnect(int client)
{
	ResetClientState(client, true);
}

void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	int team = event.GetInt("team");
	SyncBotWeaponSwitchHook(client, team);
	if (team != 2)
		ResetBotScanCache(client);
}

/* ================================================================================================
*=
*=		Round / Start Ready / Select Improved Targets
*=
================================================================================================ */
public Action Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	for (int x = 1; x <= MaxClients; x++)
	{
		g_bFixTarget[x] = false;
		g_bDanger[x] = false;
		g_bCommonWithinMelee[x] = false;
		g_Stock_NextThinkTick[x] = 0;
		ResetBotScanCache(x);
	}

	LeftSafeRoom = false;

	InitTimers();
	return Plugin_Continue;
}

public Action Event_BotAndPlayerReplace(Event event, const char[] name, bool dontBroadcast)
{
	int bot = GetClientOfUserId(event.GetInt("bot"));
	int player = GetClientOfUserId(event.GetInt("player"));

	if (bot > 0 && bot <= MaxClients && IsClientInGame(bot))
		SyncBotWeaponSwitchHook(bot, GetClientTeam(bot));
	if (player > 0 && player <= MaxClients && IsClientInGame(player))
		SyncBotWeaponSwitchHook(player, GetClientTeam(player));

	if (LeftSafeRoom && bot > 0 && bot <= MaxClients && g_bFixTarget[bot])
	{
		SelectImprovedTarget();
	}
	return Plugin_Continue;
}

void Event_PlayerBotReplace(Event event, const char[] name, bool dontBroadcast)
{
	int bot = GetClientOfUserId(event.GetInt("bot"));
	int player = GetClientOfUserId(event.GetInt("player"));

	if (bot > 0 && bot <= MaxClients && IsClientInGame(bot))
		SyncBotWeaponSwitchHook(bot, GetClientTeam(bot));
	if (player > 0 && player <= MaxClients && IsClientInGame(player))
		SyncBotWeaponSwitchHook(player, GetClientTeam(player));
}

void InitTimers()
{
	if (LeftSafeRoom)
		SelectImprovedTarget();
	else if (!TimerAlreadyWorking)
	{
		TimerAlreadyWorking = true;
		CreateTimer(1.0, Timer_PlayerLeftCheck, _, TIMER_FLAG_NO_MAPCHANGE);
	}
}

public Action Timer_PlayerLeftCheck(Handle Timer)
{
	if (LeftStartArea())
	{
		if (!LeftSafeRoom)
		{
			LeftSafeRoom = true;
			SelectImprovedTarget();
		}

		TimerAlreadyWorking = false;
	}
	else
	{
		CreateTimer(1.0, Timer_PlayerLeftCheck, _, TIMER_FLAG_NO_MAPCHANGE);
	}
	return Plugin_Stop;
}

bool LeftStartArea()
{
	int ent = GetPlayerResourceEntity();
	if (ent != -1 && IsValidEntity(ent))
	{
		return GetEntProp(ent, Prop_Send, "m_hasAnySurvivorLeftSafeArea", 1) == 1;
	}
	return false;
}

void SelectImprovedTarget()
{
	if (!g_bEnabled || !LeftSafeRoom) return; // Select targets when left the safe area.

	EmitSoundToAll(SOUND_SELECT, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.5);

	if (c_iSelectType == 1)
	{
		for (int x = 1; x <= MaxClients; x++)
			g_bFixTarget[x] = false;

		int count = 0;
		for (int x = 1; x <= MaxClients; x++)
		{
			if (isSurvivorBot(x))
			{
				g_bFixTarget[x] = true;
				count++;
			}

			if (count >= c_iSelectNumber) { break; }
		}
	}
	else if (c_iSelectType == 2)
	{
		static char sSelectName[256];
		GetConVarString(sb_fix_select_character_name, sSelectName, sizeof(sSelectName));

		for (int x = 1; x <= MaxClients; x++)
		{
			if (isSurvivorBot(x))
			{
				char sName[128];
				GetClientName(x, sName, sizeof(sName));
				g_bFixTarget[x] = (strcmp(sSelectName, sName) == 0);
			}
			else
			{
				g_bFixTarget[x] = false;
			}
		}
	}
}

public Action Timer_ShoveChance(Handle Timer)
{
	if (g_bEnabled && (c_iBash_HunterChance < 100 || c_iBash_JockeyChance < 100))
	{
		for (int sb = 1; sb <= MaxClients; sb++)
		{
			if (isSurvivorBot(sb) && IsPlayerAlive(sb))
			{
				for (int x = 1; x <= MaxClients; x++)
				{
					if (isInfected(x) && IsPlayerAlive(x))
					{
						int zombieClass = getZombieClass(x);
						if (zombieClass == ZC_HUNTER)
						{
							g_bShove[sb][x] = (GetRandomInt(0, 100) <= c_iBash_HunterChance);
						}
						else if (zombieClass == ZC_JOCKEY)
						{
							g_bShove[sb][x] = (GetRandomInt(0, 100) <= c_iBash_JockeyChance);
						}
					}
				}
			}
		}
	}
	return Plugin_Continue;
}

/****************************************************************************************************/

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse,
	float vel[3], float angles[3], int &weapon)
{
	if (!g_bEnabled)
		return Plugin_Continue;

	if (!isSurvivorBot(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	if (c_iSelectType >= 1 && !g_bFixTarget[client])
		return Plugin_Continue;

	Action ret = Plugin_Continue;

	if (isIncapacitated(client))
	{
		if (c_bIncapacitated_Enabled)
		{
			if (onSBRunCmd_Incapacitated(client, buttons, vel, angles) == Plugin_Changed)
				ret = Plugin_Changed;
		}
	}
	else
	{
		if (onSBRunCmd(client, buttons, vel, angles) == Plugin_Changed)
			ret = Plugin_Changed;
	}

	if (onSBSlotActionCmd(client, buttons, vel, angles) == Plugin_Changed)
		ret = Plugin_Changed;

	return ret;
}

/****************************************************************************************************/

/* ================================================================================================
*=
*=		Weapon Switch
*=
================================================================================================ */
public Action WeaponSwitch(int client, int weapon)
{
	if (!g_bEnabled) return Plugin_Continue;
	if (!isSurvivor(client) || !IsFakeClient(client) || !IsValidEntity(weapon)) return Plugin_Continue;

	int slot0 = GetPlayerWeaponSlot(client, 0);
	if (isIncapacitated(client) || slot0 == -1) return Plugin_Continue;

	char classname[32];
	GetEntityClassname(weapon, classname, sizeof(classname));

	if (isHaveItem(classname, "weapon_melee")
		|| isHaveItem(classname, "weapon_pistol")
		|| isHaveItem(classname, "weapon_pistol_magnum")
		|| isHaveItem(classname, "weapon_dual_pistol"))
	{
		if (c_bDontSwitchSecondary)
		{
			int clip = GetEntProp(slot0, Prop_Send, "m_iClip1");
			int extra_ammo = PrimaryExtraAmmoCheck(client, slot0);

			if (!g_bCommonWithinMelee[client] && (clip != 0 || extra_ammo != 0))
				return Plugin_Handled;
		}
	}
	else if (strcmp(classname, "weapon_first_aid_kit") == 0
		|| strcmp(classname, "weapon_defibrillator") == 0)
	{
		if (g_bDanger[client]) return Plugin_Handled;
	}

	return Plugin_Continue;
}

Action onSBSlotActionCmd(int client, int &buttons, float vel[3], float angles[3])
{
	#pragma unused buttons
	#pragma unused vel
	#pragma unused angles

	if (isIncapacitated(client))
		return Plugin_Continue;

	int slot0 = GetPlayerWeaponSlot(client, 0);
	if (slot0 <= MaxClients)
		return Plugin_Continue;

	int weapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (weapon <= MaxClients)
		return Plugin_Continue;

	char classname[32];
	GetEntityClassname(weapon, classname, sizeof(classname));

	if (StrEqual(classname, "weapon_melee")
		|| StrContains(classname, "pistol", false) > -1)
	{
		if (c_bDontSwitchSecondary && !g_bCommonWithinMelee[client])
		{
			int clip = GetEntProp(slot0, Prop_Send, "m_iClip1");
			int extra_ammo = PrimaryExtraAmmoCheck(client, slot0);
			if (clip != 0 || extra_ammo != 0)
			{
				char main_weapon[32];
				GetEntityClassname(slot0, main_weapon, sizeof(main_weapon));
				UseItem(client, main_weapon);
			}
		}
	}
	else if (StrEqual(classname, "weapon_first_aid_kit")
		|| StrEqual(classname, "weapon_defibrillator"))
	{
		if (g_bDanger[client])
		{
			char main_weapon[32];
			GetEntityClassname(slot0, main_weapon, sizeof(main_weapon));
			UseItem(client, main_weapon);
		}
	}
	return Plugin_Continue;
}

/****************************************************************************************************/

/* ================================================================================================
*=
*=		Target Scanning (Throttled 10~15Hz, Squared-Distance Pre-Filtered, Compact Entity Arrays)
*=
================================================================================================ */
void ScanStandingTargets(int client, const float self_pos[3], const float self_eye[3])
{
	bool needsHelpExceptSmoker = NeedsTeammateHelp_ExceptSmoker(client);
	bool needsHelp = needsHelpExceptSmoker || HasValidEnt(client, "m_tongueOwner");

	int bestSI = -1;
	float bestSIDistSq = 1.0e12;
	int bestTank = -1;
	float bestTankDistSq = 1.0e12;
	float target_pos[3];

	if ((c_bSI_Enabled || c_bTank_Enabled) && !needsHelpExceptSmoker)
	{
		for (int x = 1; x <= MaxClients; ++x)
		{
			if (!isInfected(x) || !IsPlayerAlive(x) || isIncapacitated(x))
				continue;

			int zombieClass = getZombieClass(x);
			bool isTank = (zombieClass == ZC_TANK);
			if (isTank ? !c_bTank_Enabled : !c_bSI_Enabled)
				continue;

			// Early skip based on priority if a higher-priority class is already acquired.
			if (c_iSITank_PriorityType == 1 && isTank && bestSI > 0)
				continue;
			if (c_iSITank_PriorityType == 2 && !isTank && bestTank > 0)
				continue;

			GetClientAbsOrigin(x, target_pos);
			float distSq = GetVectorDistance(self_pos, target_pos, true);

			float maxRangeSq = isTank ? c_fTank_RangeSq : c_fSI_RangeSq;
			if (distSq > maxRangeSq)
				continue;

			float currentBestSq;
			if (c_iSITank_PriorityType == 0)
				currentBestSq = (bestSIDistSq < bestTankDistSq) ? bestSIDistSq : bestTankDistSq;
			else
				currentBestSq = isTank ? bestTankDistSq : bestSIDistSq;

			if (distSq >= currentBestSq)
				continue;

			if (!isVisibleToFromEye(client, self_eye, x))
				continue;

			if (isTank)
			{
				bestTankDistSq = distSq;
				bestTank = x;
			}
			else
			{
				bestSIDistSq = distSq;
				bestSI = x;
			}
		}
	}

	int new_target = -1;
	if (c_iSITank_PriorityType == 1)
		new_target = (bestSI > 0) ? bestSI : bestTank;
	else if (c_iSITank_PriorityType == 2)
		new_target = (bestTank > 0) ? bestTank : bestSI;
	else
		new_target = (bestSIDistSq <= bestTankDistSq) ? bestSI : bestTank;

	int aCap_Survivor = -1;
	float min_dist_CapSurSq = c_fHelp_RangeSq;

	int aCap_Infected = -1;
	float min_dist_CapInfSq = c_fHelp_RangeSq;

	if (c_bHelp_Enabled && !needsHelpExceptSmoker)
	{
		for (int x = 1; x <= MaxClients; ++x)
		{
			if (x == client || !IsClientInGame(x))
				continue;

			int team = GetClientTeam(x);
			if (team == 2)
			{
				if (!NeedsTeammateHelp(x))
					continue;

				GetClientAbsOrigin(x, target_pos);
				float distSq = GetVectorDistance(self_pos, target_pos, true);
				if (distSq >= min_dist_CapSurSq)
					continue;

				if (isVisibleToFromEye(client, self_eye, x) || isVisibleTo(x, client))
				{
					min_dist_CapSurSq = distSq;
					aCap_Survivor = x;
				}
			}
			else if (team == 3 && !isGhost(x))
			{
				if (!CappingSuvivor(x))
					continue;

				GetClientAbsOrigin(x, target_pos);
				float distSq = GetVectorDistance(self_pos, target_pos, true);
				if (distSq >= min_dist_CapInfSq)
					continue;

				if (isVisibleToFromEye(client, self_eye, x) || isVisibleTo(x, client))
				{
					min_dist_CapInfSq = distSq;
					aCap_Infected = x;
				}
			}
		}
	}

	// Find a Smoker who is tonguing self (no line-of-sight trace required; check direct m_tongueOwner first)
	int aCapSmoker = -1;
	if (c_bPrioritize_OwnerSmoker)
	{
		int tongueOwner = GetEntPropEnt(client, Prop_Send, "m_tongueOwner");
		if (isInfected(tongueOwner) && IsPlayerAlive(tongueOwner))
		{
			GetClientAbsOrigin(tongueOwner, target_pos);
			if (GetVectorDistance(self_pos, target_pos, true) < OWNER_SMOKER_RANGE_SQ)
			{
				aCapSmoker = tongueOwner;
			}
		}
		else
		{
			float min_dist_CapSmoSq = OWNER_SMOKER_RANGE_SQ;
			for (int x = 1; x <= MaxClients; ++x)
			{
				if (isInfected(x) && IsPlayerAlive(x) && GetEntPropEnt(x, Prop_Send, "m_tongueVictim") == client)
				{
					GetClientAbsOrigin(x, target_pos);
					float distSq = GetVectorDistance(self_pos, target_pos, true);
					if (distSq < min_dist_CapSmoSq)
					{
						min_dist_CapSmoSq = distSq;
						aCapSmoker = x;
					}
				}
			}
		}
	}

	// Find a flying Hunter or Jockey
	int aHunterJockey = -1;
	float min_dist_HunJocSq = 1.0e12;
	if (c_bBash_Enabled && !needsHelpExceptSmoker)
	{
		for (int x = 1; x <= MaxClients; ++x)
		{
			if (!isInfected(x) || !IsPlayerAlive(x) || isStagger(x))
				continue;

			int zombieClass = getZombieClass(x);
			float bashRangeSq;
			if (zombieClass == ZC_HUNTER)
			{
				if (c_iBash_HunterChance < 100 && !g_bShove[client][x])
					continue;
				if (!(GetClientButtons(x) & IN_DUCK))
					continue;
				float hunterVelocity[3];
				GetEntDataVector(x, g_Velo, hunterVelocity);
				if (hunterVelocity[2] == 0.0)
					continue;
				bashRangeSq = c_fBash_HunterRangeSq;
			}
			else if (zombieClass == ZC_JOCKEY)
			{
				if (c_iBash_JockeyChance < 100 && !g_bShove[client][x])
					continue;
				float jockeyVelocity[3];
				GetEntDataVector(x, g_Velo, jockeyVelocity);
				if (jockeyVelocity[2] == 0.0)
					continue;
				bashRangeSq = c_fBash_JockeyRangeSq;
			}
			else
			{
				continue;
			}

			GetClientAbsOrigin(x, target_pos);
			float distSq = GetVectorDistance(self_pos, target_pos, true);
			if (distSq >= bashRangeSq || distSq >= min_dist_HunJocSq)
				continue;

			if (!isVisibleToFromEye(client, self_eye, x))
				continue;

			min_dist_HunJocSq = distSq;
			aHunterJockey = x;
		}
	}

	// Find Common Infected via compact tracked array
	int aCommonInfected = -1;
	int iCI_MeleeCount = 0;
	float min_dist_CISq = c_fCI_RangeSq;
	if (c_bCI_Enabled && !needsHelp && g_iCommonCount > 0)
	{
		float maxCheckSq = (c_fCI_RangeSq > c_fCI_MeleeRangeSq) ? c_fCI_RangeSq : c_fCI_MeleeRangeSq;
		float ci_pos[3];

		for (int i = g_iCommonCount - 1; i >= 0; --i)
		{
			int iEntity = g_iCommonList[i];
			if (!IsValidEntity(iEntity))
			{
				UntrackCommon(iEntity);
				continue;
			}

			if (GetEntProp(iEntity, Prop_Data, "m_iHealth") <= 0)
				continue;

			GetEntPropVector(iEntity, Prop_Data, "m_vecAbsOrigin", ci_pos);
			float distSq = GetVectorDistance(self_pos, ci_pos, true);
			if (distSq > maxCheckSq)
				continue;

			bool inMelee = (distSq <= c_fCI_MeleeRangeSq);
			bool canBeatShoot = (distSq < min_dist_CISq);

			// If neither in melee radius nor closer than current best shoot target, skip trace!
			if (!inMelee && !canBeatShoot)
				continue;

			bool validShootSeq = false;
			if (canBeatShoot)
			{
				int iSeq = GetEntProp(iEntity, Prop_Send, "m_nSequence", 2);
				validShootSeq = ((iSeq <= 121) || (iSeq >= 135 && iSeq <= 189) || (iSeq >= 200 && iSeq <= 205) || (iSeq >= 224));
				if (!inMelee && !validShootSeq)
					continue;
			}

			if (!isVisibleToEntityPos(iEntity, ci_pos, client, self_eye))
				continue;

			if (canBeatShoot && validShootSeq)
			{
				min_dist_CISq = distSq;
				aCommonInfected = iEntity;
			}

			if (inMelee)
			{
				iCI_MeleeCount++;
			}
		}
	}

	// Find a rage Witch via compact tracked array
	int aWitch = -1;
	float min_dist_WitchSq = 1.0e12;
	if (g_bWitchActive && c_bWitch_Enabled && !needsHelp && g_iWitchCount > 0)
	{
		float witch_pos[3];
		for (int i = g_iWitchCount - 1; i >= 0; --i)
		{
			int iEntity = g_iWitchList[i];
			if (!IsValidEntity(iEntity))
			{
				UntrackWitch(iEntity);
				continue;
			}

			if (GetEntProp(iEntity, Prop_Data, "m_iHealth") <= 0 || !IsWitchRage(iEntity))
				continue;

			float maxRangeSq;
			int proc = g_iWitch_Process[iEntity];
			if (proc == 0)
				maxRangeSq = c_fWitch_RangeSq;
			else if (proc == WITCH_INCAPACITATED)
				maxRangeSq = c_fWitch_Range_IncapacitatedSq;
			else if (proc == WITCH_KILLED)
				maxRangeSq = c_fWitch_Range_KilledSq;
			else
				continue;

			if (maxRangeSq <= 0.0)
				continue;

			GetEntPropVector(iEntity, Prop_Data, "m_vecAbsOrigin", witch_pos);
			float distSq = GetVectorDistance(self_pos, witch_pos, true);
			if (distSq >= maxRangeSq || distSq >= min_dist_WitchSq)
				continue;

			if (!isVisibleToEntityPos(iEntity, witch_pos, client, self_eye))
				continue;

			min_dist_WitchSq = distSq;
			aWitch = iEntity;
		}
	}

	// Find a tank rock via compact tracked array
	int aTankRock = -1;
	float rock_min_distSq = c_fRock_RangeSq;
	if (c_bRock_Enabled && !needsHelp && g_iRockCount > 0)
	{
		float rock_pos[3];
		for (int i = g_iRockCount - 1; i >= 0; --i)
		{
			int iEntity = g_iRockList[i];
			if (!IsValidEntity(iEntity))
			{
				UntrackRock(iEntity);
				continue;
			}

			GetEntPropVector(iEntity, Prop_Data, "m_vecAbsOrigin", rock_pos);
			float distSq = GetVectorDistance(self_pos, rock_pos, true);
			if (distSq >= rock_min_distSq)
				continue;

			if (!isVisibleToEntityPos(iEntity, rock_pos, client, self_eye))
				continue;

			rock_min_distSq = distSq;
			aTankRock = iEntity;
		}
	}

	g_BotCache[client].aHunterJockey = aHunterJockey;
	g_BotCache[client].aCapSmoker = aCapSmoker;
	g_BotCache[client].aCapSurvivor = aCap_Survivor;
	g_BotCache[client].aCapInfected = aCap_Infected;
	g_BotCache[client].aTankRockRef = (aTankRock > MaxClients) ? EntIndexToEntRef(aTankRock) : INVALID_ENT_REFERENCE;
	g_BotCache[client].aWitchRef = (aWitch > MaxClients) ? EntIndexToEntRef(aWitch) : INVALID_ENT_REFERENCE;
	g_BotCache[client].aCommonRef = (aCommonInfected > MaxClients) ? EntIndexToEntRef(aCommonInfected) : INVALID_ENT_REFERENCE;
	g_BotCache[client].iCIMeleeCount = iCI_MeleeCount;
	g_BotCache[client].newTarget = new_target;
}

void ValidateStandingCache(int client)
{
	int hj = g_BotCache[client].aHunterJockey;
	if (hj > 0 && (!isInfected(hj) || !IsPlayerAlive(hj) || isStagger(hj)))
	{
		g_BotCache[client].aHunterJockey = -1;
		g_BotCache[client].nextScanTime = 0.0;
	}

	int cs = g_BotCache[client].aCapSmoker;
	if (cs > 0 && (!isInfected(cs) || !IsPlayerAlive(cs) || GetEntPropEnt(cs, Prop_Send, "m_tongueVictim") != client))
	{
		g_BotCache[client].aCapSmoker = -1;
		g_BotCache[client].nextScanTime = 0.0;
	}

	int capSur = g_BotCache[client].aCapSurvivor;
	if (capSur > 0 && (!isSurvivor(capSur) || !NeedsTeammateHelp(capSur)))
	{
		g_BotCache[client].aCapSurvivor = -1;
		g_BotCache[client].nextScanTime = 0.0;
	}

	int capInf = g_BotCache[client].aCapInfected;
	if (capInf > 0 && (!isInfected(capInf) || !IsPlayerAlive(capInf) || !CappingSuvivor(capInf)))
	{
		g_BotCache[client].aCapInfected = -1;
		g_BotCache[client].nextScanTime = 0.0;
	}

	if (g_BotCache[client].aTankRockRef != INVALID_ENT_REFERENCE)
	{
		int rock = EntRefToEntIndex(g_BotCache[client].aTankRockRef);
		if (rock == INVALID_ENT_REFERENCE || !IsValidEntity(rock))
		{
			g_BotCache[client].aTankRockRef = INVALID_ENT_REFERENCE;
			g_BotCache[client].nextScanTime = 0.0;
		}
	}

	if (g_BotCache[client].aWitchRef != INVALID_ENT_REFERENCE)
	{
		int witch = EntRefToEntIndex(g_BotCache[client].aWitchRef);
		if (witch == INVALID_ENT_REFERENCE || !IsValidEntity(witch) || GetEntProp(witch, Prop_Data, "m_iHealth") <= 0)
		{
			g_BotCache[client].aWitchRef = INVALID_ENT_REFERENCE;
			g_BotCache[client].nextScanTime = 0.0;
		}
	}

	if (g_BotCache[client].aCommonRef != INVALID_ENT_REFERENCE)
	{
		int ci = EntRefToEntIndex(g_BotCache[client].aCommonRef);
		if (ci == INVALID_ENT_REFERENCE || !IsValidEntity(ci) || GetEntProp(ci, Prop_Data, "m_iHealth") <= 0)
		{
			g_BotCache[client].aCommonRef = INVALID_ENT_REFERENCE;
			g_BotCache[client].nextScanTime = 0.0;
		}
	}

	int nt = g_BotCache[client].newTarget;
	if (nt > 0 && (!isInfected(nt) || !IsPlayerAlive(nt) || isIncapacitated(nt)))
	{
		g_BotCache[client].newTarget = -1;
		g_BotCache[client].nextScanTime = 0.0;
	}
}

/* ================================================================================================
*=
*=		SB Run Cmd
*=
================================================================================================ */
Action onSBRunCmd(int client, int &buttons, float vel[3], float angles[3])
{
	#pragma unused vel

	if (GetEntityMoveType(client) == MOVETYPE_LADDER)
		return Plugin_Continue;

	float self_pos[3], self_eye[3];
	GetClientAbsOrigin(client, self_pos);
	GetClientEyePosition(client, self_eye);

	float now = GetGameTime();
	if (g_BotCache[client].lastScanIncap)
	{
		g_BotCache[client].lastScanIncap = false;
		g_BotCache[client].nextScanTime = 0.0;
	}
	if (g_BotCache[client].nextScanTime <= 0.0)
	{
		ScanStandingTargets(client, self_pos, self_eye);
		// Stagger bot scan phases slightly across frames.
		g_BotCache[client].nextScanTime = now + SB_SCAN_INTERVAL + float(client & 3) * 0.015;
	}
	else if (now >= g_BotCache[client].nextScanTime)
	{
		ScanStandingTargets(client, self_pos, self_eye);
		g_BotCache[client].nextScanTime = now + SB_SCAN_INTERVAL;
	}
	else
	{
		ValidateStandingCache(client);
	}

	int aHunterJockey = g_BotCache[client].aHunterJockey;
	int aCapSmoker = g_BotCache[client].aCapSmoker;
	int aCap_Survivor = g_BotCache[client].aCapSurvivor;
	int aCap_Infected = g_BotCache[client].aCapInfected;
	int aTankRock = (g_BotCache[client].aTankRockRef != INVALID_ENT_REFERENCE) ? EntRefToEntIndex(g_BotCache[client].aTankRockRef) : -1;
	int aWitch = (g_BotCache[client].aWitchRef != INVALID_ENT_REFERENCE) ? EntRefToEntIndex(g_BotCache[client].aWitchRef) : -1;
	int aCommonInfected = (g_BotCache[client].aCommonRef != INVALID_ENT_REFERENCE) ? EntRefToEntIndex(g_BotCache[client].aCommonRef) : -1;
	int iCI_MeleeCount = g_BotCache[client].iCIMeleeCount;
	int new_target = g_BotCache[client].newTarget;

	/* --------------------------------------------------------------------------------------------------------------------------------------------------------------
	*****************************
	*		Get The Weapon		*
	*****************************
	--------------------------------------------------------------------------------------------------------------------------------------------------------------- */

	int weapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");

	char AW_Classname[32];
	AW_Classname[0] = '\0';
	if (weapon > MaxClients && IsValidEntity(weapon))
		GetEntityClassname(weapon, AW_Classname, sizeof(AW_Classname));

	char main_weapon[32];
	main_weapon[0] = '\0';
	int slot0 = GetPlayerWeaponSlot(client, 0);
	if (slot0 > MaxClients && IsValidEntity(slot0))
		GetEntityClassname(slot0, main_weapon, sizeof(main_weapon));

	/* --------------------------------------------------------------------------------------------------------------------------------------------------------------
	**********************
	*		Action		 *
	**********************
	--------------------------------------------------------------------------------------------------------------------------------------------------------------- */

	if (g_bDanger[client])
	{
		if (isHaveItem(AW_Classname, "weapon_first_aid_kit"))
		{
			if (main_weapon[0] != '\0')
			{
				UseItem(client, main_weapon);
			}
			else
			{
				char sub_weapon[32];
				sub_weapon[0] = '\0';
				int slot1 = GetPlayerWeaponSlot(client, 1);
				if (slot1 > MaxClients && IsValidEntity(slot1))
				{
					GetEntityClassname(slot1, sub_weapon, sizeof(sub_weapon));
					UseItem(client, sub_weapon);
				}
			}
		}
	}

	if (g_bCommonWithinMelee[client])
	{
		if (aCommonInfected < 1)
		{
			g_bCommonWithinMelee[client] = false;
		}
		else
		{
			float common_e_pos[3];
			GetEntPropVector(aCommonInfected, Prop_Data, "m_vecOrigin", common_e_pos);
			if (GetVectorDistance(self_pos, common_e_pos, true) > c_fCI_MeleeRangeSq)
				g_bCommonWithinMelee[client] = false;
		}
	}

	/* ====================================================================================================
	*
	*   優先度A : Bash | flying Hunter, Jockey
	*
	==================================================================================================== */
	if (aHunterJockey > 0)
	{
		g_bDanger[client] = true;

		float e_pos[3], lookat[3];
		GetClientAbsOrigin(aHunterJockey, e_pos);
		e_pos[2] += -10.0;

		MakeVectorFromPoints(self_pos, e_pos, lookat);
		GetVectorAngles(lookat, angles);

		TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);
		buttons |= IN_ATTACK2;
		if (c_bDebug_Enabled)
		{
			CPrintToChatAll("%t", "L4D2SBFix_ShovedFlying", GetGameTime(), client, aHunterJockey, aHunterJockey);
			EmitSoundToAll(SOUND_SWING, client);
		}
		return Plugin_Changed;
	}

	/* ====================================================================================================
	*
	*   優先度B : Self Smoker | aCapSmoker
	*
	==================================================================================================== */
	if (aCapSmoker > 0)
	{
		g_bDanger[client] = true;

		float e_pos[3], lookat[3];
		GetEntPropVector(aCapSmoker, Prop_Data, "m_vecOrigin", e_pos);
		e_pos[2] += 5.0;

		MakeVectorFromPoints(self_pos, e_pos, lookat);
		GetVectorAngles(lookat, angles);

		if (c_bDebug_Enabled) CPrintToChatAll("%t", "L4D2SBFix_CapSmoker", GetGameTime(), client, aCapSmoker, aCapSmoker);

		TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);

		float aimdist = GetVectorDistance(self_pos, e_pos);

		if (aimdist < 100.0) buttons |= IN_ATTACK2;
		else
		{
			buttons &= ~IN_ATTACK2;
			buttons |= IN_DUCK;
		}

		if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
		else buttons |= IN_ATTACK;

		return Plugin_Changed;
	}

	/* ====================================================================================================
	*
	*  優先度C : Help | aCap_Infected, aCap_Survivor
	*
	==================================================================================================== */
	if (aCap_Survivor > 0)
	{
		g_bDanger[client] = true;

		float e_pos[3], lookat[3];
		GetClientEyePosition(aCap_Survivor, e_pos);

		if (HasValidEnt(aCap_Survivor, "m_pounceAttacker")) e_pos[2] += 5.0;
		else if (aCapSmoker > 0)
		{
			GetClientEyePosition(aCapSmoker, e_pos);
			e_pos[2] += -10.0;
		}

		float aimdist = GetVectorDistance(self_eye, e_pos);

		MakeVectorFromPoints(self_eye, e_pos, lookat);
		GetVectorAngles(lookat, angles);

		if (c_bDebug_Enabled) CPrintToChatAll("%t", "L4D2SBFix_CapSurvivor", GetGameTime(), client, aCap_Survivor, aCap_Survivor);

		if (isHaveItem(AW_Classname, "weapon_first_aid_kit")
			|| isHaveItem(AW_Classname, "weapon_defibrillator")
			|| HasValidEnt(client, "m_reviveTarget"))
		{
			UseItem(client, main_weapon);
		}

		if (isHaveItem(AW_Classname, "weapon_melee") && aimdist > 110.0)
		{
			g_bCommonWithinMelee[client] = false;
			UseItem(client, main_weapon);
		}

		if (!isHaveItem(AW_Classname, "weapon_melee") || aimdist < 110.0)
		{
			TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);

			if ((c_iHelp_ShoveType >= 1 && HasValidEnt(aCap_Survivor, "m_tongueOwner") && aimdist < 110.0)
				|| (c_iHelp_ShoveType >= 2 && HasValidEnt(aCap_Survivor, "m_jockeyAttacker") && aimdist < 100.0)
				|| (c_iHelp_ShoveType >= 3 && HasValidEnt(aCap_Survivor, "m_pounceAttacker") && aimdist < 100.0))
			{
				if (!c_bHelp_ShoveOnlyReloading || isReloading(client))
					buttons |= IN_ATTACK2;
			}

			if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
			else buttons |= IN_ATTACK;

			return Plugin_Changed;
		}
	}
	else if (aCap_Infected > 0)
	{
		g_bDanger[client] = true;

		int zombieClass = getZombieClass(aCap_Infected);

		float e_pos[3], lookat[3];
		if (aCapSmoker > 0)
		{
			GetClientEyePosition(aCapSmoker, e_pos);
			e_pos[2] += -10.0;
		}
		else
		{
			GetClientEyePosition(aCap_Infected, e_pos);

			if (zombieClass == ZC_SMOKER || zombieClass == ZC_CHARGER) e_pos[2] += -9.0;
			else if (zombieClass == ZC_HUNTER) e_pos[2] += -14.0;
		}

		float aimdist = GetVectorDistance(self_eye, e_pos);

		if (zombieClass == ZC_CHARGER && aimdist < 300.0) e_pos[2] += 10.0;

		MakeVectorFromPoints(self_eye, e_pos, lookat);
		GetVectorAngles(lookat, angles);

		if (c_bDebug_Enabled) CPrintToChatAll("%t", "L4D2SBFix_CapInfected", GetGameTime(), client, aCap_Infected, aCap_Infected);

		if (isHaveItem(AW_Classname, "weapon_first_aid_kit")
			|| isHaveItem(AW_Classname, "weapon_defibrillator")
			|| HasValidEnt(client, "m_reviveTarget"))
		{
			UseItem(client, main_weapon);
		}

		if (isHaveItem(AW_Classname, "weapon_melee") && aimdist > 110.0)
		{
			g_bCommonWithinMelee[client] = false;
			UseItem(client, main_weapon);
		}

		if (!isHaveItem(AW_Classname, "weapon_melee") || aimdist < 110.0)
		{
			TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);

			if (aimdist < 100.0
				&& ((c_iHelp_ShoveType >= 1 && zombieClass == ZC_SMOKER)
					|| (c_iHelp_ShoveType >= 2 && zombieClass == ZC_JOCKEY)
					|| (c_iHelp_ShoveType >= 3 && zombieClass == ZC_HUNTER)))
			{
				if (!c_bHelp_ShoveOnlyReloading || isReloading(client))
					buttons |= IN_ATTACK2;
			}

			if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
			else buttons |= IN_ATTACK;

			return Plugin_Changed;
		}
	}

	/* ====================================================================================================
	*
	*   優先度D : Tank Rock, Witch
	*
	==================================================================================================== */
	if (aTankRock > MaxClients && !HasValidEnt(client, "m_reviveTarget"))
	{
		float rock_e_pos[3], lookat[3];
		GetEntPropVector(aTankRock, Prop_Data, "m_vecAbsOrigin", rock_e_pos);
		rock_e_pos[2] += -50.0;

		MakeVectorFromPoints(self_pos, rock_e_pos, lookat);
		GetVectorAngles(lookat, angles);

		float aimdist = GetVectorDistance(self_pos, rock_e_pos);

		if (aimdist > 40.0 && !isHaveItem(AW_Classname, "weapon_melee"))
		{
			TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);

			if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
			else buttons |= IN_ATTACK;
		}

		return Plugin_Changed;
	}

	if (aWitch > MaxClients)
	{
		float witch_e_pos[3], lookat[3];
		GetEntPropVector(aWitch, Prop_Data, "m_vecAbsOrigin", witch_e_pos);
		witch_e_pos[2] += 40.0;

		MakeVectorFromPoints(self_eye, witch_e_pos, lookat);
		GetVectorAngles(lookat, angles);

		if (c_bDebug_Enabled) CPrintToChatAll("%t", "L4D2SBFix_Witch", GetGameTime(), client, aWitch);

		TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);

		float aimdist = GetVectorDistance(self_eye, witch_e_pos);

		if (c_bWitch_Shotgun_Control && StrContains(AW_Classname, "shotgun", false) != -1)
		{
			if (aimdist < 150.0) buttons |= IN_DUCK;

			if (aimdist < c_fWitch_Shotgun_Range_Min || aimdist > c_fWitch_Shotgun_Range_Max)
			{
				if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
				else buttons |= IN_ATTACK;
			}
			else
			{
				buttons &= ~IN_ATTACK;
			}
			return Plugin_Changed;
		}

		if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
		else buttons |= IN_ATTACK;

		return Plugin_Changed;
	}

	/* ====================================================================================================
	*
	*   優先度E : Common Infected
	*
	==================================================================================================== */
	if (aCommonInfected > MaxClients)
	{
		if (!HasValidEnt(client, "m_reviveTarget") && !isHaveItem(AW_Classname, "weapon_first_aid_kit"))
		{
			int iNextThinkTick = GetEntProp(aCommonInfected, Prop_Data, "m_nNextThinkTick");

			if (g_Stock_NextThinkTick[client] != iNextThinkTick)
			{
				float common_e_pos[3], lookat[3];
				GetEntPropVector(aCommonInfected, Prop_Data, "m_vecOrigin", common_e_pos);
				common_e_pos[2] += 40.0;

				float aimdist = GetVectorDistance(self_eye, common_e_pos);

				int iSeq = GetEntProp(aCommonInfected, Prop_Send, "m_nSequence", 2);
				if (iSeq >= 182 && iSeq <= 189) common_e_pos[2] += -10.0;

				MakeVectorFromPoints(self_eye, common_e_pos, lookat);
				GetVectorAngles(lookat, angles);

				g_Stock_NextThinkTick[client] = iNextThinkTick;

				if (c_bDebug_Enabled) CPrintToChatAll("%t", "L4D2SBFix_CommonsDistMeleeCount", GetGameTime(), client, aCommonInfected, aimdist, iCI_MeleeCount);

				if (c_bCI_MeleeEnabled
					&& aimdist <= c_fCI_MeleeRange
					&& iCI_MeleeCount > 2)
				{
					g_bCommonWithinMelee[client] = true;

					char sub_weapon[32];
					sub_weapon[0] = '\0';
					int slot1 = GetPlayerWeaponSlot(client, 1);
					if (slot1 > MaxClients && IsValidEntity(slot1))
						GetEntityClassname(slot1, sub_weapon, sizeof(sub_weapon));

					if (isHaveItem(sub_weapon, "weapon_melee") && !isHaveItem(AW_Classname, "weapon_melee"))
					{
						UseItem(client, sub_weapon);
					}
				}

				if (new_target > 0)
				{
					if (aimdist <= 90.0) TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);
				}
				else
				{
					if (isHaveItem(AW_Classname, "weapon_melee"))
					{
						if (aimdist <= 90.0) TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);
					}
					else
					{
						TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);
					}
				}

				if (new_target < 1 || aimdist <= 90.0)
				{
					if (isHaveItem(AW_Classname, "weapon_melee"))
					{
						if (GetRandomInt(0, 6) == 0)
						{
							if (aimdist <= 50.0) buttons |= IN_ATTACK2;
							else if (aimdist > 50.0 && aimdist <= 90.0) buttons |= IN_ATTACK;
						}
						else
						{
							if (aimdist <= 90.0) buttons |= IN_ATTACK;
						}
					}
					else
					{
						if (aimdist > 60.0)
						{
							if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
							else buttons |= IN_ATTACK;
						}
						else
						{
							if (GetRandomInt(0, 8) == 0)
							{
								if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
								else buttons |= IN_ATTACK;
							}
							else
							{
								buttons |= IN_ATTACK2;
							}

							if (isReloading(client))
							{
								if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK2;
								else buttons |= IN_ATTACK2;
							}
						}
					}
					return Plugin_Changed;
				}
			}
		}
	}

	/* ====================================================================================================
	*
	*   優先度F : Special Infected and Tank (new_target)
	*
	==================================================================================================== */
	if (new_target > 0)
	{
		float e_pos[3], lookat[3];
		int zombieClass = getZombieClass(new_target);

		if (aCapSmoker > 0)
		{
			GetClientAbsOrigin(aCapSmoker, e_pos);
			e_pos[2] += -10.0;
		}
		else
		{
			GetClientAbsOrigin(new_target, e_pos);
			if (zombieClass == ZC_HUNTER && (GetClientButtons(new_target) & IN_DUCK))
			{
				if (GetVectorDistance(self_pos, e_pos, true) > 62500.0) e_pos[2] += -30.0;
				else e_pos[2] += -35.0;
			}
			else if (zombieClass == ZC_JOCKEY)
			{
				e_pos[2] += -30.0;
			}
			else
			{
				e_pos[2] += -10.0;
			}
		}

		if (zombieClass == ZC_TANK && aTankRock > MaxClients) return Plugin_Continue;

		float aimdist = GetVectorDistance(self_pos, e_pos);

		if (aimdist < 200.0) g_bDanger[client] = true;

		MakeVectorFromPoints(self_pos, e_pos, lookat);
		GetVectorAngles(lookat, angles);

		if (isHaveItem(AW_Classname, "weapon_first_aid_kit")
			|| isHaveItem(AW_Classname, "weapon_defibrillator")
			|| HasValidEnt(client, "m_reviveTarget"))
		{
			if (aimdist > 250.0) return Plugin_Continue;
			UseItem(client, main_weapon);
		}

		if (isHaveItem(AW_Classname, "weapon_shotgun_chrome")
			|| isHaveItem(AW_Classname, "weapon_shotgun_spas")
			|| isHaveItem(AW_Classname, "weapon_pumpshotgun")
			|| isHaveItem(AW_Classname, "weapon_autoshotgun"))
		{
			if (aimdist > 1000.0) return Plugin_Continue;
		}

		if (isHaveItem(AW_Classname, "weapon_melee") && aCommonInfected < 1)
		{
			if (aimdist > 100.0) UseItem(client, main_weapon);
		}

		bool isTargetBoomer = false;
		bool isBoomer_Shoot_OK = false;

		if (c_bSI_IgnoreBoomer && zombieClass == ZC_BOOMER)
		{
			float voS_pos[3];
			for (int s = 1; s <= MaxClients; ++s)
			{
				if (isSurvivor(s) && IsPlayerAlive(s))
				{
					float fVomit = GetEntPropFloat(s, Prop_Send, "m_vomitStart");
					if (now - fVomit > 10.0)
					{
						GetClientAbsOrigin(s, voS_pos);
						if (GetVectorDistance(voS_pos, e_pos, true) >= c_fSI_IgnoreBoomerRangeSq)
						{
							isBoomer_Shoot_OK = true;
						}
						else
						{
							isBoomer_Shoot_OK = false;
							break;
						}
					}
				}
			}
			isTargetBoomer = true;
		}

		if ((zombieClass == ZC_JOCKEY && g_bShove[client][new_target])
			|| zombieClass == ZC_SMOKER
			|| (isTargetBoomer && !isBoomer_Shoot_OK))
		{
			if (aimdist < 90.0 && !isStagger(new_target))
			{
				TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);
				buttons |= IN_ATTACK2;
				if (c_bDebug_Enabled)
				{
					CPrintToChatAll("%t", "L4D2SBFix_NewTargetShoved", GetGameTime(), client, new_target, new_target);
					EmitSoundToAll(SOUND_SWING, client);
				}
				return Plugin_Changed;
			}
		}

		if (!isHaveItem(AW_Classname, "weapon_melee") || aimdist < 100.0)
		{
			if (c_bDebug_Enabled)
			{
				if (!isTargetBoomer) CPrintToChatAll("%t", "L4D2SBFix_NewTarget", GetGameTime(), client, new_target, new_target);
				else CPrintToChatAll("%t", "L4D2SBFix_NewTargetShoot", GetGameTime(), client, new_target, new_target, (isBoomer_Shoot_OK) ? "OK" : "NO");
			}

			if (!isTargetBoomer || isBoomer_Shoot_OK)
			{
				TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);

				if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
				else buttons |= IN_ATTACK;
			}

			return Plugin_Changed;
		}
	}

	g_bDanger[client] = false;
	return Plugin_Continue;
}

/* ================================================================================================
*=
*= 		Incapacitated Run Cmd
*=
================================================================================================ */
void ScanIncapTargets(int client, const float self_eye[3])
{
	int aCapper = -1;
	int new_target = -1;
	int aCommonInfected = -1;

	if (!NeedsTeammateHelp(client))
	{
		float min_dist_CapSq = 1.0e12;
		float target_pos[3];

		for (int x = 1; x <= MaxClients; ++x)
		{
			if (x == client || !IsClientInGame(x))
				continue;

			int team = GetClientTeam(x);
			if (team == 2)
			{
				if (!NeedsTeammateHelp(x))
					continue;

				GetClientAbsOrigin(x, target_pos);
				float distSq = GetVectorDistance(self_eye, target_pos, true);
				if (distSq >= min_dist_CapSq)
					continue;

				if (isVisibleToFromEye(client, self_eye, x) || isVisibleTo(x, client))
				{
					min_dist_CapSq = distSq;
					aCapper = x;
				}
			}
			else if (team == 3 && !isGhost(x))
			{
				if (!CappingSuvivor(x))
					continue;

				GetClientAbsOrigin(x, target_pos);
				float distSq = GetVectorDistance(self_eye, target_pos, true);
				if (distSq >= min_dist_CapSq)
					continue;

				if (isVisibleToFromEye(client, self_eye, x) || isVisibleTo(x, client))
				{
					min_dist_CapSq = distSq;
					aCapper = x;
				}
			}
		}

		if (aCapper < 1)
		{
			float min_distSq = 1.0e12;

			for (int x = 1; x <= MaxClients; ++x)
			{
				if (!isInfected(x) || !IsPlayerAlive(x))
					continue;

				GetClientAbsOrigin(x, target_pos);
				float distSq = GetVectorDistance(self_eye, target_pos, true);
				if (distSq >= min_distSq)
					continue;

				if (isVisibleToFromEye(client, self_eye, x) || isVisibleTo(x, client))
				{
					min_distSq = distSq;
					new_target = x;
					aCommonInfected = -1;
				}
			}

			if (c_bCI_Enabled && g_iCommonCount > 0)
			{
				float ci_pos[3];
				for (int i = g_iCommonCount - 1; i >= 0; --i)
				{
					int iEntity = g_iCommonList[i];
					if (!IsValidEntity(iEntity))
					{
						UntrackCommon(iEntity);
						continue;
					}

					if (GetEntProp(iEntity, Prop_Data, "m_iHealth") <= 0)
						continue;

					GetEntPropVector(iEntity, Prop_Data, "m_vecAbsOrigin", ci_pos);
					float distSq = GetVectorDistance(self_eye, ci_pos, true);
					if (distSq >= min_distSq)
						continue;

					if (!isVisibleToEntityPos(iEntity, ci_pos, client, self_eye))
						continue;

					min_distSq = distSq;
					aCommonInfected = iEntity;
					new_target = -1;
				}
			}
		}
	}

	g_BotCache[client].incapCapper = aCapper;
	g_BotCache[client].incapCommonRef = (aCommonInfected > MaxClients) ? EntIndexToEntRef(aCommonInfected) : INVALID_ENT_REFERENCE;
	g_BotCache[client].incapTarget = new_target;
}

void ValidateIncapCache(int client)
{
	int cap = g_BotCache[client].incapCapper;
	if (cap > 0)
	{
		bool valid = (isSurvivor(cap) && NeedsTeammateHelp(cap))
			|| (isInfected(cap) && IsPlayerAlive(cap) && CappingSuvivor(cap));
		if (!valid)
		{
			g_BotCache[client].incapCapper = -1;
			g_BotCache[client].nextScanTime = 0.0;
		}
	}

	if (g_BotCache[client].incapCommonRef != INVALID_ENT_REFERENCE)
	{
		int ci = EntRefToEntIndex(g_BotCache[client].incapCommonRef);
		if (ci == INVALID_ENT_REFERENCE || !IsValidEntity(ci) || GetEntProp(ci, Prop_Data, "m_iHealth") <= 0)
		{
			g_BotCache[client].incapCommonRef = INVALID_ENT_REFERENCE;
			g_BotCache[client].nextScanTime = 0.0;
		}
	}

	int nt = g_BotCache[client].incapTarget;
	if (nt > 0 && (!isInfected(nt) || !IsPlayerAlive(nt)))
	{
		g_BotCache[client].incapTarget = -1;
		g_BotCache[client].nextScanTime = 0.0;
	}
}

Action onSBRunCmd_Incapacitated(int client, int &buttons, float vel[3], float angles[3])
{
	#pragma unused vel

	float self_eye[3];
	GetClientEyePosition(client, self_eye);

	float now = GetGameTime();
	if (!g_BotCache[client].lastScanIncap)
	{
		g_BotCache[client].lastScanIncap = true;
		g_BotCache[client].nextScanTime = 0.0;
	}
	if (g_BotCache[client].nextScanTime <= 0.0)
	{
		ScanIncapTargets(client, self_eye);
		g_BotCache[client].nextScanTime = now + SB_SCAN_INTERVAL + float(client & 3) * 0.015;
	}
	else if (now >= g_BotCache[client].nextScanTime)
	{
		ScanIncapTargets(client, self_eye);
		g_BotCache[client].nextScanTime = now + SB_SCAN_INTERVAL;
	}
	else
	{
		ValidateIncapCache(client);
	}

	int aCapper = g_BotCache[client].incapCapper;
	int aCommonInfected = (g_BotCache[client].incapCommonRef != INVALID_ENT_REFERENCE) ? EntRefToEntIndex(g_BotCache[client].incapCommonRef) : -1;
	int new_target = g_BotCache[client].incapTarget;

	if (aCapper > 0)
	{
		float e_pos[3], lookat[3];
		GetClientEyePosition(aCapper, e_pos);
		e_pos[2] += -15.0;

		if (isSurvivor(aCapper) && HasValidEnt(aCapper, "m_pounceAttacker"))
			e_pos[2] += 18.0;

		if (isInfected(aCapper) && getZombieClass(aCapper) == ZC_HUNTER)
			e_pos[2] += -15.0;

		MakeVectorFromPoints(self_eye, e_pos, lookat);
		GetVectorAngles(lookat, angles);

		if (c_bDebug_Enabled)
		{
			if (isSurvivor(aCapper)) CPrintToChatAll("%t", "L4D2SBFix_CapSurvivorIncapacitated", GetGameTime(), client, aCapper);
			else CPrintToChatAll("%t", "L4D2SBFix_CapInfectedIncapacitated", GetGameTime(), client, aCapper);
		}
		TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);

		if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
		else buttons |= IN_ATTACK;

		return Plugin_Changed;
	}

	if (aCommonInfected > MaxClients)
	{
		float common_e_pos[3], lookat[3];
		GetEntPropVector(aCommonInfected, Prop_Data, "m_vecOrigin", common_e_pos);
		common_e_pos[2] += 35.0;

		MakeVectorFromPoints(self_eye, common_e_pos, lookat);
		GetVectorAngles(lookat, angles);

		if (c_bDebug_Enabled)
		{
			float aimdist = GetVectorDistance(self_eye, common_e_pos);
			CPrintToChatAll("%t", "L4D2SBFix_CommonsIncapacitatedDist", GetGameTime(), client, aimdist);
		}

		TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);

		if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
		else buttons |= IN_ATTACK;

		return Plugin_Changed;
	}

	if (new_target > 0)
	{
		float e_pos[3], lookat[3];
		GetClientEyePosition(new_target, e_pos);
		e_pos[2] += -15.0;

		int zombieClass = getZombieClass(new_target);
		if (zombieClass == ZC_JOCKEY)
		{
			e_pos[2] += -30.0;
		}
		else if (zombieClass == ZC_HUNTER)
		{
			if ((GetClientButtons(new_target) & IN_DUCK) || HasValidEnt(new_target, "m_pounceVictim"))
				e_pos[2] += -25.0;
		}

		MakeVectorFromPoints(self_eye, e_pos, lookat);
		GetVectorAngles(lookat, angles);

		if (c_bDebug_Enabled) CPrintToChatAll("%t", "L4D2SBFix_IntTargetIncapacitated", GetGameTime(), client, new_target);

		TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);

		if (GetRandomInt(0, 4) == 0) buttons &= ~IN_ATTACK;
		else buttons |= IN_ATTACK;

		return Plugin_Changed;
	}

	return Plugin_Continue;
}

/* ================================================================================================
*=
*=		Events & Entity Lifecycle
*=
================================================================================================ */
public Action Event_PlayerIncapacitated(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_bEnabled) return Plugin_Continue;

	int victim = GetClientOfUserId(event.GetInt("userid"));
	int attackerentid = event.GetInt("attackerentid");

	if (isSurvivor(victim) && IsValidEntityIndex(attackerentid) && g_iWitchPos[attackerentid] != -1)
	{
		g_iWitch_Process[attackerentid] = WITCH_INCAPACITATED;
	}

	return Plugin_Continue;
}

public Action Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_bEnabled) return Plugin_Continue;

	int victim = GetClientOfUserId(event.GetInt("userid"));
	int attackerentid = event.GetInt("attackerentid");

	if (isSurvivor(victim) && IsValidEntityIndex(attackerentid) && g_iWitchPos[attackerentid] != -1)
	{
		g_iWitch_Process[attackerentid] = WITCH_KILLED;
	}

	return Plugin_Continue;
}

public Action Event_WitchRage(Event event, const char[] name, bool dontBroadcast)
{
	int attacker = GetClientOfUserId(event.GetInt("userid"));

	if (isSurvivor(attacker))
	{
		g_bWitchActive = true;
	}
	return Plugin_Continue;
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (!IsValidEntityIndex(entity))
		return;

	if (classname[0] == 'i' && strcmp(classname, "infected") == 0)
	{
		TrackCommon(entity);
	}
	else if (classname[0] == 'w' && strcmp(classname, "witch") == 0)
	{
		TrackWitch(entity);
	}
	else if (classname[0] == 't' && strcmp(classname, "tank_rock") == 0)
	{
		TrackRock(entity);
	}
}

public void OnEntityDestroyed(int entity)
{
	if (!IsValidEntityIndex(entity))
		return;

	if (g_iCommonPos[entity] != -1)
	{
		UntrackCommon(entity);
		return;
	}

	if (g_iRockPos[entity] != -1)
	{
		UntrackRock(entity);
		return;
	}

	if (g_iWitchPos[entity] != -1)
	{
		UntrackWitch(entity);
		if (g_bWitchActive)
		{
			bool anyRage = false;
			for (int i = g_iWitchCount - 1; i >= 0; --i)
			{
				int w = g_iWitchList[i];
				if (!IsValidEntity(w))
				{
					UntrackWitch(w);
					continue;
				}
				if (GetEntProp(w, Prop_Data, "m_iHealth") > 0 && IsWitchRage(w))
				{
					anyRage = true;
					break;
				}
			}
			if (!anyRage)
				g_bWitchActive = false;
		}
	}
}

/* ================================================================================================
*=
*=		Helpers
*=
================================================================================================ */
bool NeedsTeammateHelp(int client)
{
	return HasValidEnt(client, "m_tongueOwner")
		|| HasValidEnt(client, "m_pounceAttacker")
		|| HasValidEnt(client, "m_jockeyAttacker")
		|| HasValidEnt(client, "m_carryAttacker")
		|| HasValidEnt(client, "m_pummelAttacker");
}

bool NeedsTeammateHelp_ExceptSmoker(int client)
{
	return HasValidEnt(client, "m_pounceAttacker")
		|| HasValidEnt(client, "m_jockeyAttacker")
		|| HasValidEnt(client, "m_carryAttacker")
		|| HasValidEnt(client, "m_pummelAttacker");
}

bool CappingSuvivor(int client)
{
	return HasValidEnt(client, "m_tongueVictim")
		|| HasValidEnt(client, "m_pounceVictim")
		|| HasValidEnt(client, "m_jockeyVictim")
		|| HasValidEnt(client, "m_carryVictim")
		|| HasValidEnt(client, "m_pummelVictim");
}

bool HasValidEnt(int client, const char[] entprop)
{
	int ent = GetEntPropEnt(client, Prop_Send, entprop);
	return (ent > 0 && ent <= MaxClients && IsClientInGame(ent));
}

bool IsWitchRage(int id)
{
	return GetEntPropFloat(id, Prop_Send, "m_rage") >= 1.0;
}

bool isGhost(int i)
{
	return view_as<bool>(GetEntProp(i, Prop_Send, "m_isGhost"));
}

bool isSurvivorBot(int i)
{
	return isSurvivor(i) && IsFakeClient(i);
}

bool isInfected(int i)
{
	return i > 0 && i <= MaxClients && IsClientInGame(i) && GetClientTeam(i) == 3 && !isGhost(i);
}

bool isSurvivor(int i)
{
	return i > 0 && i <= MaxClients && IsClientInGame(i) && GetClientTeam(i) == 2;
}

int getZombieClass(int client)
{
	return GetEntProp(client, Prop_Send, "m_zombieClass");
}

bool isIncapacitated(int client)
{
	return GetEntProp(client, Prop_Send, "m_isIncapacitated", 1) == 1;
}

bool isReloading(int client)
{
	int slot0 = GetPlayerWeaponSlot(client, 0);
	if (slot0 > MaxClients && IsValidEntity(slot0))
	{
		return GetEntProp(slot0, Prop_Data, "m_bInReload") > 0;
	}
	return false;
}

bool isStagger(int client)
{
	float staggerPos[3];
	GetEntPropVector(client, Prop_Send, "m_staggerStart", staggerPos);
	return (staggerPos[0] != 0.0 || staggerPos[1] != 0.0 || staggerPos[2] != 0.0);
}

bool isHaveItem(const char[] FItem, const char[] SItem)
{
	return strcmp(FItem, SItem) == 0;
}

void UseItem(int client, const char[] FItem)
{
	if (FItem[0] != '\0')
		FakeClientCommand(client, "use %s", FItem);
}

int PrimaryExtraAmmoCheck(int client, int weapon_index)
{
	int offset = GetEntData(weapon_index, g_iPrimaryAmmoType) * 4;
	if (offset > 0)
		return GetEntData(client, g_iOffsetAmmo + offset);
	return 0;
}

public bool traceFilter(int entity, int mask, any self)
{
	return entity != self;
}

// Determine if the head of the target can be seen from client's precomputed eye position
bool isVisibleToFromEye(int client, const float self_eye[3], int target)
{
	bool ret = false;
	float target_eye[3], lookat[3], aim_angles[3];
	GetClientEyePosition(target, target_eye);
	MakeVectorFromPoints(self_eye, target_eye, lookat);
	GetVectorAngles(lookat, aim_angles);

	Handle trace = TR_TraceRayFilterEx(self_eye, aim_angles, MASK_VISIBLE, RayType_Infinite, traceFilter, client);
	if (TR_DidHit(trace) && TR_GetEntityIndex(trace) == target)
		ret = true;
	delete trace;
	return ret;
}

// Determine if the head of the target can be seen from the client
bool isVisibleTo(int client, int target)
{
	float self_eye[3];
	GetClientEyePosition(client, self_eye);
	return isVisibleToFromEye(client, self_eye, target);
}

// Determine if entity at target_pos can see client's eye
bool isVisibleToEntityPos(int target, const float target_pos[3], int client, const float self_eye[3])
{
	bool ret = false;
	float lookat[3], aim_angles[3];
	MakeVectorFromPoints(target_pos, self_eye, lookat);
	GetVectorAngles(lookat, aim_angles);

	Handle trace = TR_TraceRayFilterEx(target_pos, aim_angles, MASK_VISIBLE, RayType_Infinite, traceFilter, target);
	if (TR_DidHit(trace) && TR_GetEntityIndex(trace) == client)
		ret = true;
	delete trace;
	return ret;
}

bool IsValidEntityIndex(int entity)
{
	return (entity > MaxClients && entity < MAXENTITIES);
}
