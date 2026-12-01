#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sourcescramble>

#define GAMEDATA_FILE "l4d2_boomer_human_vomit"
#define PATCH_NAME    "CVomit::UpdateAbility::BotBranch"

public Plugin myinfo =
{
	name        = "[L4D2] Boomer Human Vomit",
	author      = "anne",
	description = "Make AI Boomers use the human (instant trace) vomit path instead of flying particles.",
	version     = "1.0",
	url         = ""
};

MemoryPatch g_hPatch;
ConVar g_cvEnable;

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
	g_cvEnable = CreateConVar("l4d2_boomer_human_vomit", "0",
		"1 = AI Boomers use the human vomit trace (instant hit, no particles), 0 = engine default.",
		FCVAR_NONE, true, 0.0, true, 1.0);
	g_cvEnable.AddChangeHook(OnEnableChanged);

	RegAdminCmd("sm_boomer_human_vomit_status", Cmd_Status, ADMFLAG_ROOT,
		"Report whether the AI Boomer human-vomit patch is applied.");

	GameData gd = new GameData(GAMEDATA_FILE);
	if (gd == null)
	{
		LogError("Missing gamedata \"%s\"; patch disabled.", GAMEDATA_FILE);
		return;
	}

	g_hPatch = MemoryPatch.CreateFromConf(gd, PATCH_NAME);
	delete gd;

	// A failed verify means the binary changed (game update) or another plugin already
	// patched these bytes. Do not fail the plugin: log once and stay on engine default.
	if (g_hPatch == null || !g_hPatch.Validate())
	{
		LogError("Patch \"%s\" failed byte verification; server_srv.so changed. Patch disabled.", PATCH_NAME);
		delete g_hPatch;
		return;
	}

	Apply(g_cvEnable.BoolValue);
}

public void OnPluginEnd()
{
	Apply(false);
}

void OnEnableChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	Apply(convar.BoolValue);
}

void Apply(bool enable)
{
	if (g_hPatch == null)
		return;

	if (enable)
	{
		if (!g_hPatch.Enable())
			LogError("Failed to enable patch \"%s\".", PATCH_NAME);
		else
			LogMessage("AI Boomer human vomit path enabled.");
	}
	else
	{
		g_hPatch.Disable();
	}
}

Action Cmd_Status(int client, int args)
{
	char status[128];
	if (g_hPatch == null)
	{
		strcopy(status, sizeof(status), "[boomer_human_vomit] patch unavailable (gamedata missing or verify failed)");
	}
	else
	{
		Address addr = g_hPatch.Address;
		int b0 = LoadFromAddress(addr, NumberType_Int8) & 0xFF;
		int b1 = LoadFromAddress(addr + view_as<Address>(1), NumberType_Int8) & 0xFF;
		FormatEx(status, sizeof(status), "[boomer_human_vomit] cvar=%d bytes=%02X %02X (%s)",
			g_cvEnable.IntValue, b0, b1, (b0 == 0x90 && b1 == 0x90) ? "patched" : "original");
	}

	if (client == 0)
		PrintToServer("%s", status);
	else
		PrintToConsole(client, "%s", status);
	return Plugin_Handled;
}
