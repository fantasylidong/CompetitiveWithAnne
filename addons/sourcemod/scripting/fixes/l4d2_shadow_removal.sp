#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <entitylump>

bool g_bLateLoad;

public Plugin myinfo =
{
	name = "L4D2 Shadow Removal",
	author = "Sir",
	description = "A plugin that removes Shadows so that Survivors can't see Infected Players their shadows through walls and the like.",
	version = "1.2",
	url = "https://github.com/SirPlease/L4D2-Competitive-Rework"
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "This plugin requires Left 4 Dead 2.");
		return APLRes_SilentFailure;
	}

	g_bLateLoad = late;
	return APLRes_Success;
}

public void OnPluginStart()
{
	if (g_bLateLoad && IsServerProcessing())
	{
		ApplyToLiveShadowControl();
	}
}

public void OnMapInit(const char[] mapName)
{
	bool found = false;
	char classname[64];

	for (int i = 0; i < EntityLump.Length(); i++)
	{
		EntityLumpEntry entry = EntityLump.Get(i);
		entry.GetNextKey("classname", classname, sizeof(classname));
		if (StrEqual(classname, "shadow_control", false))
		{
			found = true;
			int keyIdx = entry.FindKey("disableallshadows");
			if (keyIdx != -1)
			{
				entry.Update(keyIdx, NULL_STRING, "1");
				while ((keyIdx = entry.FindKey("disableallshadows", keyIdx)) != -1)
				{
					entry.Update(keyIdx, NULL_STRING, "1");
				}
			}
			else
			{
				entry.Append("disableallshadows", "1");
			}
		}
		delete entry;
	}

	if (!found)
	{
		int index = EntityLump.Append();
		EntityLumpEntry entry = EntityLump.Get(index);
		entry.Append("classname", "shadow_control");
		entry.Append("disableallshadows", "1");
		delete entry;
	}
}

void ApplyToLiveShadowControl()
{
	bool found = false;
	int iEnt = -1;
	while ((iEnt = FindEntityByClassname(iEnt, "shadow_control")) != -1)
	{
		found = true;
		SetVariantInt(1);
		AcceptEntityInput(iEnt, "SetShadowsDisabled");
	}

	if (!found)
	{
		iEnt = CreateEntityByName("shadow_control");
		if (iEnt != -1)
		{
			DispatchKeyValue(iEnt, "disableallshadows", "1");
			DispatchSpawn(iEnt);
			SetVariantInt(1);
			AcceptEntityInput(iEnt, "SetShadowsDisabled");
		}
	}
}
