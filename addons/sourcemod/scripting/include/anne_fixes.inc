#if defined _anne_fixes_included
    #endinput
#endif
#define _anne_fixes_included

#define ANNE_FIXES_LIBRARY "anne_fixes"

enum AnneFixesModule
{
    AnneFixesModule_PassFilter = 1,
    AnneFixesModule_RocketJump = 2,
    AnneFixesModule_FireBullets = 3,
    AnneFixesModule_LadderBlock = 4,
    AnneFixesModule_VomitHitboxes = 5
};

enum AnneFixesPassFilterRule
{
    AnneFixesPassFilter_LadderCollision = (1 << 0),
    AnneFixesPassFilter_CollisionAdjust = (1 << 1),
    AnneFixesPassFilter_JockeyedLadder  = (1 << 2),
    AnneFixesPassFilter_PunchBlock      = (1 << 3),
    AnneFixesPassFilter_TongueBlock     = (1 << 4),
    AnneFixesPassFilter_SpitSpread      = (1 << 5)
};

/**
 * Returns whether the given anne_fixes C++ module is currently active
 * (ConVar enabled and underlying detours installed).
 */
native bool AnneFixes_IsModuleActive(AnneFixesModule module);

/**
 * Registers or unregisters an M1 PassServerEntityFilter rule owned by the calling plugin.
 * Automatically cleared if the calling plugin unloads or is paused.
 * Returns whether the M1 PassFilter C++ module is currently active.
 */
native bool AnneFixes_SetPassFilterRule(AnneFixesPassFilterRule rule, bool enabled);

/**
 * Registers or unregisters an M2/M3 module consumer owned by the calling plugin.
 * Automatically cleared if the calling plugin unloads or is paused.
 * Returns whether the module is currently active.
 */
native bool AnneFixes_SetModulePlugin(AnneFixesModule module, bool enabled);

// M1: l4d2_collision_adjustments configuration and smoker-pull state sync
native void AnneFixes_SetCollisionAdjustConfig(bool rockCommon, bool smokerCommon, bool rockIncap);
native void AnneFixes_SetClientPulled(int client, bool pulled);
native void AnneFixes_ResetPulled();

// M1: l4d_tongue_block_fix configuration sync
native void AnneFixes_SetTongueBlockConfig(int tipFlag, int flyFlag);

// M1: l4d2_spit_spread_patch filter classes and detonate object sync
native void AnneFixes_ClearSpitFilterClasses();
native void AnneFixes_AddSpitFilterClass(const char[] classname);
native void AnneFixes_SetSpitDetonateEntity(int entity);

// M2: l4d2_ladderblock configuration and charger state sync
native void AnneFixes_SetLadderBlockConfig(int flags, int immune);
native void AnneFixes_SetClientCharging(int client, bool charging);

/**
 * Emits a precached sound to a single client over the reliable netchan stream
 * (SVC_Sounds reliable), bypassing the unreliable CGameClient::m_Sounds queue
 * (sv_multiplayer_sounds) and UDP snapshot loss.
 * Invokes IEngineSound::EmitSound directly via SH_CALL (bypassing AddNormalSoundHook)
 * so third-party Plugin_Changed hooks cannot downgrade the reliable filter.
 *
 * @param client        In-game client index (1..MaxClients).
 * @param sample        Precached sound path relative to sound/.
 * @param entity        Source entity index/ref, SOUND_FROM_PLAYER (-2), SOUND_FROM_LOCAL_PLAYER (-1), or SOUND_FROM_WORLD (0).
 * @param channel       Sound channel 0..7 (default 6 = SNDCHAN_STATIC).
 * @param level         Sound level 0..511 dB (default 75 = SNDLEVEL_NORMAL).
 * @param flags         Sound flags 0..511 (default 0 = SND_NOFLAGS; SND_STOP cannot be combined with other flags or non-zero soundtime).
 * @param volume        Volume 0.0..1.0 (default 1.0 = SNDVOL_NORMAL).
 * @param pitch         Pitch 1..255 (0..255 with SND_STOP; default 100 = SNDPITCH_NORMAL).
 * @param speakerentity Optional speaker entity index/ref (-1 = none).
 * @param soundtime     Scheduled server soundtime (default 0.0 = immediate).
 * @return              True if dispatched reliably, false if disabled/unavailable/invalid.
 */
native bool AnneFixes_EmitSoundToClientReliable(
    int client,
    const char[] sample,
    int entity = -2,
    int channel = 6,
    int level = 75,
    int flags = 0,
    float volume = 1.0,
    int pitch = 100,
    int speakerentity = -1,
    float soundtime = 0.0);

/**
 * Sends a reliable unicast SND_STOP to a single client instead of the engine's
 * all-player broadcast StopSound. Bypasses AddNormalSoundHook via SH_CALL.
 *
 * @param client        In-game client index (1..MaxClients).
 * @param entity        Source entity index/ref, SOUND_FROM_PLAYER (-2), SOUND_FROM_LOCAL_PLAYER (-1), or SOUND_FROM_WORLD (0).
 * @param channel       Sound channel 0..7.
 * @param sample        Precached sound path relative to sound/.
 * @return              True if dispatched reliably, false if disabled/unavailable/invalid.
 */
native bool AnneFixes_StopSoundToClient(
    int client,
    int entity,
    int channel,
    const char[] sample);

/**
 * Called whenever an anne_fixes_* module ConVar changes effective active state at runtime.
 */
forward void AnneFixes_OnModuleStateChanged(AnneFixesModule module, bool enabled);

/**
 * Releases fallback detours that wrap anne_fixes detours before the extension unloads.
 */
forward void AnneFixes_OnUnloading();

public Extension __ext_anne_fixes =
{
    name = "Anne Fixes",
    file = "anne_fixes.ext",
#if defined AUTOLOAD_EXTENSIONS
    autoload = 1,
#else
    autoload = 0,
#endif
#if defined REQUIRE_EXTENSIONS
    required = 1,
#else
    required = 0,
#endif
};

#if !defined REQUIRE_EXTENSIONS
public void __ext_anne_fixes_SetNTVOptional()
{
    MarkNativeAsOptional("AnneFixes_IsModuleActive");
    MarkNativeAsOptional("AnneFixes_SetPassFilterRule");
    MarkNativeAsOptional("AnneFixes_SetModulePlugin");
    MarkNativeAsOptional("AnneFixes_SetCollisionAdjustConfig");
    MarkNativeAsOptional("AnneFixes_SetClientPulled");
    MarkNativeAsOptional("AnneFixes_ResetPulled");
    MarkNativeAsOptional("AnneFixes_SetTongueBlockConfig");
    MarkNativeAsOptional("AnneFixes_ClearSpitFilterClasses");
    MarkNativeAsOptional("AnneFixes_AddSpitFilterClass");
    MarkNativeAsOptional("AnneFixes_SetSpitDetonateEntity");
    MarkNativeAsOptional("AnneFixes_SetLadderBlockConfig");
    MarkNativeAsOptional("AnneFixes_SetClientCharging");
    MarkNativeAsOptional("AnneFixes_EmitSoundToClientReliable");
    MarkNativeAsOptional("AnneFixes_StopSoundToClient");
}
#endif
