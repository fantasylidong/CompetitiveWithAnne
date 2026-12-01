/*
*	Target Override (AnneHappy edition)
*	Copyright (C) 2022 Silvers, 2026 AnneHappy
*
*	This program is free software: you can redistribute it and/or modify
*	it under the terms of the GNU General Public License as published by
*	the Free Software Foundation, either version 3 of the License, or
*	(at your option) any later version.
*
*	This program is distributed in the hope that it will be useful,
*	but WITHOUT ANY WARRANTY; without even the implied warranty of
*	MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
*	GNU General Public License for more details.
*
*	You should have received a copy of the GNU General Public License
*	along with this program.  If not, see <https://www.gnu.org/licenses/>.
*/

#if defined _target_override_included
 #endinput
#endif
#define _target_override_included



public SharedPlugin __pl_target_override =
{
	name = "l4d_target_override",
	file = "l4d_target_override.smx",
#if defined REQUIRE_PLUGIN
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_target_override_SetNTVOptional()
{
	MarkNativeAsOptional("AnneTarget_GetVictim");
	MarkNativeAsOptional("AnneTarget_SetVictim");
	MarkNativeAsOptional("AnneTarget_CountOnVictim");
	MarkNativeAsOptional("AnneTarget_SetSharedCap");
	MarkNativeAsOptional("AnneTarget_GetSharedCap");
	MarkNativeAsOptional("AnneTarget_SetClientCap");
	MarkNativeAsOptional("AnneTarget_GetRule");

	// Legacy (2.x) API, kept for the archived rollback plugins
	MarkNativeAsOptional("L4D_TargetOverride_GetOption");
	MarkNativeAsOptional("L4D_TargetOverride_SetOption");
	MarkNativeAsOptional("L4D_TargetOverride_GetValue");
	MarkNativeAsOptional("L4D_TargetOverride_GetTargetedCap");
	MarkNativeAsOptional("L4D_TargetOverride_SetTargetedCap");
	MarkNativeAsOptional("L4D_TargetOverride_SetLastVictim");
}
#endif



// ====================================================================================================
//					ANNE API (3.x)
// ====================================================================================================
// Class bit masks used by the AnneTarget_* natives (same layout as SI_Target_limit's SI_enable_option):
// 1=Smoker 2=Boomer 4=Hunter 8=Spitter 16=Jockey 32=Charger 64=Tank

// Per-class rules from "data/l4d_target_override.cfg", read with AnneTarget_GetRule
enum AnneTargetRule
{
	AnneTargetRule_Pinned	= 0,	// (int)	Ignore survivors pinned by: 1=Smoker 2=Hunter 4=Jockey 8=Charger
	AnneTargetRule_Incap	= 1,	// (int)	0=Ignore incapped 1=Allow 3=Only when everyone is incapped
	AnneTargetRule_Safe		= 2,	// (int)	1=Do not target survivors inside a saferoom
}

/**
* @brief Returns the ledger victim of a Special Infected (who it is currently registered as targeting).
*
* @param	attacker	Special Infected client index
*
* @return	Survivor client index, the attacker itself when every survivor is pinned, or 0 for none
*/
native int AnneTarget_GetVictim(int attacker);

// Call from AI behavior after ChooseVictim returns, so later post hooks have already settled the target.
// Returns the fallback when the ledger holds no living survivor (cleared on a team change / takeover,
// or the attacker itself when every survivor is pinned), so AI logic keeps its own cached target.
stock int AnneTarget_GetVictimOrDefault(int attacker, int fallback)
{
	if (GetFeatureStatus(FeatureType_Native, "AnneTarget_GetVictim") != FeatureStatus_Available)
		return fallback;

	int victim = AnneTarget_GetVictim(attacker);
	if (victim >= 1 && victim <= MaxClients && victim != attacker && IsClientInGame(victim)
		&& GetClientTeam(victim) == 2 && IsPlayerAlive(victim))
		return victim;
	return fallback;
}

/**
* @brief Registers a Special Infected's victim in the "targeted" ledger.
* @notes For AI plugins that rewrite targets through Left4DHooks "L4D2_OnChooseVictim", so both targeting
*        channels share one per-survivor count. The registered victim is kept for the class "wait" time.
*
* @param	attacker	Special Infected client index
* @param	victim		Survivor client index, 0 to clear
*
* @noreturn
*/
native void AnneTarget_SetVictim(int attacker, int victim);

/**
* @brief Counts how many Special Infected are registered as targeting a survivor.
*
* @param	victim		Survivor client index
* @param	classMask	Classes to count (see bit masks above). -1 = the classes covered by the active cap, 0 = all
*
* @return	Number of Special Infected targeting the survivor
*/
native int AnneTarget_CountOnVictim(int victim, int classMask = -1);

/**
* @brief Sets the shared "targeted" cap: every class in classMask counts toward one pool per survivor
*        and stops choosing a survivor whose pool is full. Takes precedence over the data config "targeted".
* @notes Runtime state, not reset by "sm_to_reload" or map changes. Cleared when this plugin unloads.
*
* @param	classMask	Classes sharing the cap (see bit masks above), 0 to disable
* @param	cap			Maximum Special Infected per survivor, 0 to disable
*
* @noreturn
*/
native void AnneTarget_SetSharedCap(int classMask, int cap);

/**
* @brief Returns the shared "targeted" cap.
*
* @param	classMask	Receives the classes sharing the cap
*
* @return	Current shared cap, 0 when disabled
*/
native int AnneTarget_GetSharedCap(int &classMask = 0);

/**
* @brief Sets a per-survivor cap that replaces the shared/class cap for that survivor (e.g. flow leader x2).
* @notes Cleared automatically when the client disconnects.
*
* @param	client		Survivor client index
* @param	cap			Maximum Special Infected targeting this survivor, 0 = use the shared/class cap
*
* @noreturn
*/
native void AnneTarget_SetClientCap(int client, int cap);

/**
* @brief Returns a per-class targeting rule from the data config.
*
* @param	zombieClass	Game zombie class (1=Smoker ... 6=Charger, 8=Tank)
* @param	rule		Rule to read
*
* @return	Rule value, -1 on an invalid class or rule
*/
native any AnneTarget_GetRule(int zombieClass, AnneTargetRule rule);



// ====================================================================================================
//					LEGACY API (2.x) - DEPRECATED
// ====================================================================================================
// Kept unchanged so the archived rollback plugins (ai_versions/26-07, 26-08, infected_control26-08...)
// still compile and run. New code must use the AnneTarget_* natives above.

enum VALUE_OPTION_INDEX
{
	VALUE_INDEX_VICTIM		= 0,	// (int)	- The attackers last client being targeted
	VALUE_INDEX_SWITCH		= 1,	// (float)	- The attackers time since target switched (related to "last" option value)
	VALUE_INDEX_ATTACK		= 2,	// (float)	- Time since last damage to a client
	VALUE_INDEX_ATTACKER	= 3,	// (int)	- Last client to damage the attacker
	VALUE_INDEX_ORDER		= 4,	// (int)	- The attackers last targeting "order" used
	VALUE_INDEX_TOTAL		= 5,	// (int)	- Total number of SI targeting the client when "targeted" is active
}

enum TARGET_SI_INDEX
{
	SI_TANK			= 0,	// Tank
	SI_SMOKER		= 1,	// Smoker
	SI_BOOMER		= 2,	// Boomer
	SI_HUNTER		= 3,	// Hunter
	SI_SPITTER		= 4,	// Spitter
	SI_JOCKEY		= 5,	// Jockey
	SI_CHARGER		= 6		// Charger
}

enum TARGET_OPTION_INDEX
{
	INDEX_PINNED	= 0,	// (int)	- "pinned"
	INDEX_INCAP		= 1,	// (int)	- "incap"
	INDEX_VOMS		= 2,	// (int)	- "voms" (removed in 3.0, always 0)
	INDEX_VOMS2		= 3,	// (int)	- "voms2"
	INDEX_RANGE		= 4,	// (float)	- "range" (removed in 3.1, always 0.0)
	INDEX_DIST		= 5,	// (float)	- "dist"
	INDEX_WAIT		= 6,	// (float)	- "wait"
	INDEX_LAST		= 7,	// (int)	- "last"
	INDEX_TIME		= 8,	// (float)	- "time"
	INDEX_SAFE			= 9,	// (int)	- "safe"
	INDEX_TARGETED		= 10,	// (int)	- "targeted"
	INDEX_TARGETED_MASK	= 11,	// (int)	- bit mask of SI classes counted toward "targeted" (0 = all)
}

/**
* @brief Deprecated. Fires whenever this plugin overrides a Special Infected's target (only while a listener exists).
* @return	Plugin_Continue to keep, Plugin_Changed to modify the victim or Plugin_Handled to use the game's choice
*/
forward Action L4D_OnTargetOverride(int attacker, int &victim, int order);

/** Deprecated. Use AnneTarget_GetVictim / AnneTarget_CountOnVictim. */
native any L4D_TargetOverride_GetValue(int client, VALUE_OPTION_INDEX option);

/** Deprecated. Use AnneTarget_GetRule. */
native any L4D_TargetOverride_GetOption(TARGET_SI_INDEX index, TARGET_OPTION_INDEX option);

/** Deprecated. Use AnneTarget_SetSharedCap. */
native void L4D_TargetOverride_SetOption(TARGET_SI_INDEX index, TARGET_OPTION_INDEX option, any value);

/** Deprecated. Returns the per-survivor cap set with AnneTarget_SetClientCap. */
native int L4D_TargetOverride_GetTargetedCap(int client);

/** Deprecated. Use AnneTarget_SetClientCap. */
native void L4D_TargetOverride_SetTargetedCap(int client, int cap);

/** Deprecated. Use AnneTarget_SetVictim. */
native void L4D_TargetOverride_SetLastVictim(int attacker, int victim);
