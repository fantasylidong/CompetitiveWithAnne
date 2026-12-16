/**
 * Survivor index set (survivor_set) public interface
 *
 * Provided by l4d2_survivor_set_manager.
 * Other plugins use this interface to read "which survivor index set the engine is
 * actually using right now", without having to read the cvars or hook the engine
 * themselves.
 */
#if defined _l4d2_survivor_set_included
    #endinput
#endif
#define _l4d2_survivor_set_included

/**
 * Immediately run one "least repeated survivor" arrangement (equivalent to sm_setleast)
 *
 * Provided by l4d2_survivor_identity_setleast.
 * The manager calls this when Identity_of_l4d2_in_l4d1_map becomes 0, to rearrange
 * the leftover 4-7 survivors on the field (indices that only exist when an L4D1 map
 * uses the L4D2 pool) back into place.
 */
native void L4D2_SetLeast_Run();

/**
 * Dependency probe: confirms that l4d2_survivor_identity_setleast is loaded
 */
native bool L4D2_SetLeast_IsAvailable();

/**
 * Read the survivor index set the engine is actually using
 *
 * @return 1 = L4D1 (0=Bill 1=Zoey 2=Louis 3=Francis)
 *         2 = L4D2 (0=Nick 1=Rochelle 2=Coach 3=Ellis 4=Bill 5=Zoey 6=Francis 7=Louis)
 */
native int L4D2_SurvivorSet_GetEffective();

/**
 * The index set has changed (map change / toggle switch)
 *
 * @param newSet The new effective index set (1 or 2)
 */
forward void L4D2_OnSurvivorSetChanged(int newSet);

/**
 * Release the newborn character reservation for a survivor entity.
 *
 * Provided by l4d2_survivor_identity_manager.
 * Selection plugins call this after manually changing a survivor's character
 * so a pending newborn binding cannot revert the new identity within the spawn window.
 */
native void L4D2_IdentityManager_ReleaseNewChar(int client);
