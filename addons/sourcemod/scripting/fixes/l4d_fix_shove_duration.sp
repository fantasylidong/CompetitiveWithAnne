#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <dhooks>
#include <left4dhooks>

#define PLUGIN_VERSION "1.2"

public Plugin myinfo =
{
    name = "[L4D & 2] Fix Shove Duration",
    author = "Forgetest",
    description = "Fix SI getting shoved by \"nothing\".",
    version = PLUGIN_VERSION,
    url = "https://github.com/Target5150/MoYu_Server_Stupid_Plugins"
};

#define GAMEDATA_FILE "l4d_fix_shove_duration"
#define KEY_FUNCTION "CTerrorPlayer::OnShovedByLunge"
#define BOT_GRACE_MAX_PING 0.10
#define BOT_GRACE_MAX_LERP 0.05

ConVar z_gun_swing_duration;
ConVar g_hCvarBotMaxGrace;

float g_fBotMaxGrace;
float g_fLungeOffset[MAXPLAYERS + 1];
float g_fJockeyOffset[MAXPLAYERS + 1];

public void OnPluginStart()
{
    GameData conf = new GameData(GAMEDATA_FILE);
    if ( !conf )
        SetFailState("Missing gamedata \""...GAMEDATA_FILE..."\"");

    DynamicDetour hDetour = DynamicDetour.FromConf(conf, KEY_FUNCTION);
    if ( !hDetour )
        SetFailState("Missing detour setup \""...KEY_FUNCTION..."\"");
    if ( !hDetour.Enable(Hook_Pre, DTR_OnShovedByLunge) || !hDetour.Enable(Hook_Post, DTR_OnShovedByLunge_Post) )
        SetFailState("Failed to detour \""...KEY_FUNCTION..."\"");

    delete hDetour;
    delete conf;

    z_gun_swing_duration = FindConVar("z_gun_swing_duration");
    g_hCvarBotMaxGrace = CreateConVar(
        "l4d_shove_duration_bot_max_grace",
        "0.0",
        "Extra IsShoving() latency grace (seconds) for human survivors against AI bot Hunters/Jockeys (0=disabled, capped by min(RTT, 100ms)/2 + min(lerp, 50ms)).",
        FCVAR_NONE,
        true, 0.0,
        true, 0.10
    );
    g_fBotMaxGrace = g_hCvarBotMaxGrace.FloatValue;
    g_hCvarBotMaxGrace.AddChangeHook(OnBotMaxGraceChanged);
}

public void OnMapEnd()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        g_fLungeOffset[i] = 0.0;
        g_fJockeyOffset[i] = 0.0;
    }
}

public void OnClientDisconnect(int client)
{
    if (client > 0 && client <= MaxClients)
    {
        g_fLungeOffset[client] = 0.0;
        g_fJockeyOffset[client] = 0.0;
    }
}

void OnBotMaxGraceChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    g_fBotMaxGrace = convar.FloatValue;
}

/*
bool CTerrorPlayer::IsShoving()
{
    if ( !m_shovingTimer.HasStarted() )
        return false;

    return m_shovingTimer.IsLessThen( 1.0 );
}
*/

MRESReturn DTR_OnShovedByLunge(DHookReturn hReturn, DHookParam hParams)
{
    if (hParams.IsNull(1))
        return MRES_Ignored;

    int client = hParams.Get(1);
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return MRES_Ignored;

    int attacker = hParams.IsNull(2) ? 0 : hParams.Get(2);
    g_fLungeOffset[client] = 0.0;

    IntervalTimer timer = GetShovingTimer(client);
    if (ITimer_HasStarted(timer))
    {
        float offset = ComputeShoveOffset(client, attacker);
        ITimer_OffsetTimestamp(timer, offset);
        g_fLungeOffset[client] = offset;
    }

    return MRES_Ignored;
}

MRESReturn DTR_OnShovedByLunge_Post(DHookReturn hReturn, DHookParam hParams)
{
    if (hParams.IsNull(1))
        return MRES_Ignored;

    int client = hParams.Get(1);
    if (client > 0 && client <= MaxClients && g_fLungeOffset[client] != 0.0)
    {
        if (IsClientInGame(client))
            ITimer_OffsetTimestamp(GetShovingTimer(client), -g_fLungeOffset[client]);
        g_fLungeOffset[client] = 0.0;
    }

    return MRES_Ignored;
}

public Action L4D2_OnJockeyRide(int victim, int attacker)
{
    if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim))
        return Plugin_Continue;

    g_fJockeyOffset[victim] = 0.0;

    IntervalTimer timer = GetShovingTimer(victim);
    if (ITimer_HasStarted(timer))
    {
        float offset = ComputeShoveOffset(victim, attacker);
        ITimer_OffsetTimestamp(timer, offset);
        g_fJockeyOffset[victim] = offset;
    }

    return Plugin_Continue;
}

public void L4D2_OnJockeyRide_Post(int victim, int attacker)
{
    RestoreJockeyShoveTimer(victim);
}

public void L4D2_OnJockeyRide_PostHandled(int victim, int attacker)
{
    RestoreJockeyShoveTimer(victim);
}

void RestoreJockeyShoveTimer(int victim)
{
    if (victim > 0 && victim <= MaxClients && g_fJockeyOffset[victim] != 0.0)
    {
        if (IsClientInGame(victim))
            ITimer_OffsetTimestamp(GetShovingTimer(victim), -g_fJockeyOffset[victim]);
        g_fJockeyOffset[victim] = 0.0;
    }
}

float ComputeBotShoveGrace(int victim, int attacker)
{
    if (g_fBotMaxGrace <= 0.0)
        return 0.0;
    if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim) || IsFakeClient(victim))
        return 0.0;
    if (attacker <= 0 || attacker > MaxClients || !IsClientInGame(attacker) || !IsFakeClient(attacker))
        return 0.0;

    float rtt = GetClientAvgLatency(victim, NetFlow_Both);
    if (rtt < 0.0)
        rtt = 0.0;
    else if (rtt > BOT_GRACE_MAX_PING)
        rtt = BOT_GRACE_MAX_PING;

    float lerp = GetEntPropFloat(victim, Prop_Data, "m_fLerpTime");
    if (lerp < 0.0)
        lerp = 0.0;
    else if (lerp > BOT_GRACE_MAX_LERP)
        lerp = BOT_GRACE_MAX_LERP;

    float grace = rtt * 0.5 + lerp;
    if (grace > g_fBotMaxGrace)
        grace = g_fBotMaxGrace;

    return grace;
}

float ComputeShoveOffset(int victim, int attacker)
{
    float effDuration = z_gun_swing_duration.FloatValue + ComputeBotShoveGrace(victim, attacker);
    if (effDuration < 0.0)
        effDuration = 0.0;
    else if (effDuration > 1.0)
        effDuration = 1.0;

    return effDuration - 1.0;
}

void ITimer_OffsetTimestamp(IntervalTimer timer, float offset)
{
    if ( ITimer_HasStarted(timer) )
    {
        float timestamp = __ITimer_GetTimestamp(timer);
        ITimer_SetTimestamp(timer, timestamp + offset);
    }
}

// wait for left4dhooks update to fix this one
/*
any Direct_ITimer_GetTimestamp(Handle plugin, int numParams) // Native "ITimer_GetTimestamp"
{
    CountdownTimer timer = GetNativeCell(1); // CountdownTimer
    return Stock_CTimer_GetTimestamp(timer); // ctimer
}
*/
float __ITimer_GetTimestamp(IntervalTimer timer)
{
    return LoadFromAddress(view_as<Address>(timer) + view_as<Address>(4), NumberType_Int32);
}

IntervalTimer GetShovingTimer(int client)
{
    static int s_iOffs_ShovingTimer = -1;
    if ( s_iOffs_ShovingTimer == -1 )
        s_iOffs_ShovingTimer = FindSendPropInfo("CTerrorPlayer", "m_customAbility") + 164;

    return view_as<IntervalTimer>(GetEntityAddress(client) + view_as<Address>(s_iOffs_ShovingTimer));
}
