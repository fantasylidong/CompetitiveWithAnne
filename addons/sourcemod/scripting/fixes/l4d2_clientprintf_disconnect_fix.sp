#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sourcescramble>

#define GAMEDATA_FILE "l4d2_clientprintf_disconnect_fix"
#define PATCH_PRINTF  "CBaseClient::ClientPrintf::NullNetChannel"
#define PATCH_REMOVE  "CGameServer::RemoveClientFromGame::ConnectedCheck"

public Plugin myinfo =
{
	name        = "[L4D2] ClientPrintf & Early Disconnect Crash Fix",
	author      = "anne",
	description = "Guard CBaseClient::ClientPrintf against null m_NetChannel and fire ClientDisconnect when disconnecting in SIGNONSTATE_CONNECTED.",
	version     = "1.0",
	url         = "https://github.com/fantasylidong/CompetitiveWithAnne"
};

MemoryPatch g_hPatchPrintf;
MemoryPatch g_hPatchRemove;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int errMax)
{
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, errMax, "Plugin only supports Left 4 Dead 2.");
		return APLRes_SilentFailure;
	}
	return APLRes_Success;
}

public void OnPluginStart()
{
	GameData gd = new GameData(GAMEDATA_FILE);
	if (gd == null)
	{
		LogError("Missing gamedata \"%s\"; patches disabled.", GAMEDATA_FILE);
		return;
	}

	g_hPatchPrintf = EnablePatch(gd, PATCH_PRINTF);
	g_hPatchRemove = EnablePatch(gd, PATCH_REMOVE);
	delete gd;
}

public void OnPluginEnd()
{
	DisablePatch(g_hPatchPrintf);
	DisablePatch(g_hPatchRemove);
}

MemoryPatch EnablePatch(GameData gd, const char[] name)
{
	MemoryPatch patch = MemoryPatch.CreateFromConf(gd, name);
	if (patch == null || !patch.Validate())
	{
		LogError("Patch \"%s\" failed validation; engine binary may have changed or OS unsupported.", name);
		delete patch;
		return null;
	}

	if (!patch.Enable())
	{
		LogError("Patch \"%s\" failed to enable.", name);
		delete patch;
		return null;
	}

	LogMessage("Enabled patch \"%s\".", name);
	return patch;
}

void DisablePatch(MemoryPatch &patch)
{
	if (patch != null)
	{
		patch.Disable();
		delete patch;
	}
}
