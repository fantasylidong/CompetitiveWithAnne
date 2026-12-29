#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <dhooks>
#include <left4dhooks>

#define PLUGIN_VERSION "1.5.0"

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
#define BOT_GRACE_MAX_PING 0.15
#define BOT_GRACE_MAX_LERP 0.10
#define ZC_JOCKEY 5
#define AIR_JOCKEY_SHOVE_SPEED 260.0
#define AIR_JOCKEY_SHOVE_UP_SPEED 150.0

ConVar z_gun_swing_duration;
ConVar g_hCvarBotBaseGrace;
ConVar g_hCvarBotMaxGrace;
ConVar g_hCvarAirJockeyFix;

float g_fBotBaseGrace;
float g_fBotMaxGrace;
int g_iAirJockeyFix;
float g_fLungeOffset[MAXPLAYERS + 1];
float g_fJockeyOffset[MAXPLAYERS + 1];
int g_iRideContactVictim[MAXPLAYERS + 1];
bool g_bRideContactAirborne[MAXPLAYERS + 1];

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
    g_hCvarBotBaseGrace = CreateConVar(
        "l4d_shove_duration_bot_base_grace",
        "0.0",
        "Base extra IsShoving() grace (seconds) for human survivors against AI bot Hunters/Jockeys before adding RTT + lerp (0=latency-only).",
        FCVAR_NONE,
        true, 0.0,
        true, 0.30
    );
    g_hCvarBotMaxGrace = CreateConVar(
        "l4d_shove_duration_bot_max_grace",
        "0.0",
        "Max extra IsShoving() latency grace (seconds) for human survivors against AI bot Hunters/Jockeys (0=disabled, computed as min(base + min(RTT, 150ms) + min(lerp, 100ms), max)).",
        FCVAR_NONE,
        true, 0.0,
        true, 0.30
    );
    g_hCvarAirJockeyFix = CreateConVar(
        "l4d_shove_duration_air_jockey_fix",
        "0.0",
        "Apply stagger, knockback velocity, and shove hit sound when an airborne Jockey is shoved on contact inside OnLeptOnSurvivor (0=disabled, 1=AI Jockeys only, 2=all Jockeys).",
        FCVAR_NONE,
        true, 0.0,
        true, 2.0
    );
    g_hCvarBotBaseGrace.SetBounds(ConVarBound_Lower, true, 0.0);
    g_hCvarBotBaseGrace.SetBounds(ConVarBound_Upper, true, 0.30);
    g_hCvarBotMaxGrace.SetBounds(ConVarBound_Lower, true, 0.0);
    g_hCvarBotMaxGrace.SetBounds(ConVarBound_Upper, true, 0.30);
    g_hCvarAirJockeyFix.SetBounds(ConVarBound_Lower, true, 0.0);
    g_hCvarAirJockeyFix.SetBounds(ConVarBound_Upper, true, 2.0);
    g_fBotBaseGrace = g_hCvarBotBaseGrace.FloatValue;
    g_fBotMaxGrace = g_hCvarBotMaxGrace.FloatValue;
    g_iAirJockeyFix = g_hCvarAirJockeyFix.IntValue;
    g_hCvarBotBaseGrace.AddChangeHook(OnBotGraceChanged);
    g_hCvarBotMaxGrace.AddChangeHook(OnBotGraceChanged);
    g_hCvarAirJockeyFix.AddChangeHook(OnBotGraceChanged);
}

public void OnMapStart()
{
    PrecacheScriptSound("Weapon.HitInfected");
}

public void OnMapEnd()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        g_fLungeOffset[i] = 0.0;
        g_fJockeyOffset[i] = 0.0;
        g_iRideContactVictim[i] = 0;
        g_bRideContactAirborne[i] = false;
    }
}

public void OnClientDisconnect(int client)
{
    if (client > 0 && client <= MaxClients)
    {
        g_fLungeOffset[client] = 0.0;
        g_fJockeyOffset[client] = 0.0;
        g_iRideContactVictim[client] = 0;
        g_bRideContactAirborne[client] = false;
        for (int i = 1; i <= MaxClients; i++)
        {
            if (g_iRideContactVictim[i] == client)
            {
                g_iRideContactVictim[i] = 0;
                g_bRideContactAirborne[i] = false;
            }
        }
    }
}

void OnBotGraceChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    g_fBotBaseGrace = g_hCvarBotBaseGrace.FloatValue;
    g_fBotMaxGrace = g_hCvarBotMaxGrace.FloatValue;
    g_iAirJockeyFix = g_hCvarAirJockeyFix.IntValue;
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
    if (attacker > 0 && attacker <= MaxClients)
    {
        g_iRideContactVictim[attacker] = 0;
        g_bRideContactAirborne[attacker] = false;
    }

    if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim))
        return Plugin_Continue;

    if (g_iAirJockeyFix > 0 && attacker > 0 && attacker <= MaxClients
        && IsClientInGame(attacker) && GetClientTeam(attacker) == 3 && IsPlayerAlive(attacker)
        && GetEntProp(attacker, Prop_Send, "m_zombieClass") == ZC_JOCKEY
        && GetClientTeam(victim) == 2)
    {
        g_iRideContactVictim[attacker] = victim;
        g_bRideContactAirborne[attacker] = (GetEntPropEnt(attacker, Prop_Send, "m_hGroundEntity") == -1);
    }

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
    ClearRideContactState(attacker);
    RestoreJockeyShoveTimer(victim);
}

public void L4D2_OnJockeyRide_PostHandled(int victim, int attacker)
{
    ClearRideContactState(attacker);
    RestoreJockeyShoveTimer(victim);
}

void ClearRideContactState(int attacker)
{
    if (attacker > 0 && attacker <= MaxClients)
    {
        g_iRideContactVictim[attacker] = 0;
        g_bRideContactAirborne[attacker] = false;
    }
}

public void L4D_OnShovedBySurvivor_Post(int client, int victim, const float vecDir[3])
{
    if (g_iAirJockeyFix <= 0 || client <= 0 || client > MaxClients || victim <= 0 || victim > MaxClients)
        return;

    if (g_iRideContactVictim[victim] != client)
        return;

    bool wasAirborne = g_bRideContactAirborne[victim];
    g_iRideContactVictim[victim] = 0;
    g_bRideContactAirborne[victim] = false;

    if (!IsClientInGame(client) || GetClientTeam(client) != 2)
        return;
    if (!IsClientInGame(victim) || GetClientTeam(victim) != 3 || !IsPlayerAlive(victim))
        return;
    if (GetEntProp(victim, Prop_Send, "m_zombieClass") != ZC_JOCKEY)
        return;
    if (g_iAirJockeyFix == 1 && !IsFakeClient(victim))
        return;

    // Grounded contact shoves already entered OnStunned + m_staggerTimer inside OnShovedBySurvivor.
    // Airborne contact shoves skip OnStunned/stagger and only pass a unit-length shove vector,
    // leaving the Jockey carrying its full 700 u/s leap momentum onto the survivor's head.
    if (L4D_IsPlayerStaggering(victim))
        return;
    if (!wasAirborne && GetEntPropEnt(victim, Prop_Send, "m_hGroundEntity") != -1)
        return;

    int ability = GetEntPropEnt(victim, Prop_Send, "m_customAbility");
    if (ability > MaxClients && IsValidEntity(ability) && HasEntProp(ability, Prop_Send, "m_isLeaping"))
    {
        if (GetEntProp(ability, Prop_Send, "m_isLeaping", 1) != 0)
            SetEntProp(ability, Prop_Send, "m_isLeaping", 0, 1);
    }

    float jockeyPos[3], eyeAng[3], pushDir[3];
    GetClientAbsOrigin(victim, jockeyPos);
    GetClientEyeAngles(client, eyeAng);
    eyeAng[0] = 0.0;
    eyeAng[2] = 0.0;
    GetAngleVectors(eyeAng, pushDir, NULL_VECTOR, NULL_VECTOR);
    pushDir[2] = 0.0;
    if (NormalizeVector(pushDir, pushDir) <= 0.0)
    {
        float survPos[3];
        GetClientAbsOrigin(client, survPos);
        pushDir[0] = jockeyPos[0] - survPos[0];
        pushDir[1] = jockeyPos[1] - survPos[1];
        pushDir[2] = 0.0;
        if (NormalizeVector(pushDir, pushDir) <= 0.0)
            pushDir[0] = 1.0;
    }

    float staggerSource[3];
    staggerSource[0] = jockeyPos[0] - pushDir[0] * 64.0;
    staggerSource[1] = jockeyPos[1] - pushDir[1] * 64.0;
    staggerSource[2] = jockeyPos[2];
    L4D_StaggerPlayer(victim, client, staggerSource);

    float knockVel[3];
    knockVel[0] = pushDir[0] * AIR_JOCKEY_SHOVE_SPEED;
    knockVel[1] = pushDir[1] * AIR_JOCKEY_SHOVE_SPEED;
    knockVel[2] = AIR_JOCKEY_SHOVE_UP_SPEED;
    TeleportEntity(victim, NULL_VECTOR, NULL_VECTOR, knockVel);

    EmitGameSoundToAll("Weapon.HitInfected", client);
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

    float grace = g_fBotBaseGrace + rtt + lerp;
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
