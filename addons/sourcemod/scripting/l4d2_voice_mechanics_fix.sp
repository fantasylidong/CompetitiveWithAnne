#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <dhooks>
#undef REQUIRE_EXTENSIONS
#include <sourcescramble>
#define REQUIRE_EXTENSIONS

#define GAMEDATA_FILE			"l4d2_voice_mechanics_fix"
#define KEY_ONVOICETRANSMIT		"CTerrorPlayer::OnVoiceTransmit"
#define PATCH_ONVOICETRANSMIT	"CTerrorPlayer::OnVoiceTransmit::Skip"

/*
	Every voice packet a player sends ends up affecting the game in some way
	- Infected:
		Plays a Zombie.Voice growl to the other teams and
		pushes their actual idle lines back by 2 whoppin' seconds
		(most noticeable would be the Jockey)
	- Survivors:
		Increases the noise level of the Survivors as well as resetting their "decay timer"
		This results into the Survivors showing brighter glows and
		being selected when an infected is getting their ghost spawn.
*/

MemoryPatch g_hPatch_OnVoiceTransmit;
DynamicHook g_hDHook_OnVoiceTransmit;
bool g_bPatchActive;

public Plugin myinfo =
{
	name = "[L4D2] Voice Chat Mechanics Fix",
	author = "Sir",
	description = "Stops in-game voice chat from affecting game mechanics & audio.",
	version = "2.0",
	url = "https://github.com/SirPlease/L4D2-Competitive-Rework"
};

public void OnPluginStart()
{
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "gamedata/%s.txt", GAMEDATA_FILE);
	if (!FileExists(path))
	{
		LogError("[l4d2_voice_mechanics_fix] Missing gamedata \"%s.txt\"; plugin idle.", GAMEDATA_FILE);
		return;
	}

	GameData conf = new GameData(GAMEDATA_FILE);
	if (conf == null)
	{
		LogError("[l4d2_voice_mechanics_fix] Failed to load gamedata \"%s\"; plugin idle.", GAMEDATA_FILE);
		return;
	}

	// Primary 0-CPU path: 1-byte ret (0xC3) MemoryPatch on CTerrorPlayer::OnVoiceTransmit
	if (GetFeatureStatus(FeatureType_Native, "MemoryPatch.CreateFromConf") == FeatureStatus_Available
		&& conf.GetMemSig(KEY_ONVOICETRANSMIT) != Address_Null)
	{
		g_hPatch_OnVoiceTransmit = MemoryPatch.CreateFromConf(conf, PATCH_ONVOICETRANSMIT);
		if (g_hPatch_OnVoiceTransmit != null && g_hPatch_OnVoiceTransmit.Validate() && g_hPatch_OnVoiceTransmit.Enable())
		{
			g_bPatchActive = true;
		}
		else
		{
			delete g_hPatch_OnVoiceTransmit;
			LogError("[l4d2_voice_mechanics_fix] MemoryPatch verify/enable failed; falling back to DHook.");
		}
	}

	// Prepare the per-client fallback for Windows and SourceScramble unloads.
	g_hDHook_OnVoiceTransmit = DynamicHook.FromConf(conf, KEY_ONVOICETRANSMIT);
	delete conf;

	if (!g_bPatchActive)
		HookExistingVoiceClients();
}

void HookExistingVoiceClients()
{
	if (g_hDHook_OnVoiceTransmit == null)
	{
		LogError("[l4d2_voice_mechanics_fix] Missing DHook setup for \"%s\"; plugin idle.", KEY_ONVOICETRANSMIT);
		return;
	}

	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsClientInGame(client))
			OnClientPutInServer(client);
	}
}

public void OnLibraryRemoved(const char[] name)
{
	if (strcmp(name, "sourcescramble") != 0 || !g_bPatchActive)
		return;

	g_hPatch_OnVoiceTransmit = null;
	g_bPatchActive = false;
	HookExistingVoiceClients();
}

public void OnPluginEnd()
{
	if (g_hPatch_OnVoiceTransmit != null)
	{
		if (g_bPatchActive)
		{
			g_hPatch_OnVoiceTransmit.Disable();
			g_bPatchActive = false;
		}
		delete g_hPatch_OnVoiceTransmit;
	}

	delete g_hDHook_OnVoiceTransmit;
}

public void OnClientPutInServer(int client)
{
	if (g_bPatchActive || g_hDHook_OnVoiceTransmit == null || IsFakeClient(client))
	{
		return;
	}

	g_hDHook_OnVoiceTransmit.HookEntity(Hook_Pre, client, DHook_OnVoiceTransmit);
}

// Relax, this will only block the side effects and not actual voice chat itself..
MRESReturn DHook_OnVoiceTransmit(int client)
{
	return MRES_Supercede;
}
