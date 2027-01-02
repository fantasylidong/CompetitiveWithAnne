#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>

#define PLUGIN_VERSION "1.1.1"

#define TEAM_SPECTATOR 1
#define TEAM_SURVIVOR  2
#define TEAM_INFECTED  3

#define OBS_MODE_IN_EYE 4
#define OBS_MODE_CHASE  5

#define POLL_INTERVAL     0.1
#define ROUND_START_GRACE 3.0  // 回合开始后引擎可能重新分配镜头，这段时间内的切换不当作玩家选择
#define ROUND_END_GRACE   15.0 // 团灭/过关到下一回合开始之间
#define MAP_END_GRACE     60.0 // 换图加载期间，正常情况下会被 round_start 提前改写
#define REVERT_WINDOW     1.0  // 切回后这段时间内镜头又变了，日志标记为“疑似被引擎改回”
#define RESTORE_LOG_GAP   1.0  // 同一旁观者的切回日志最短间隔，期间的重复尝试合并计数

/**
 * 旁观者观战对象记忆：
 *  - 只有原对象还活着时旁观者自己切走，才改记新对象；
 *  - 原对象死亡、闲置、被踢或离队导致引擎自动切走不算换人；
 *  - 记住的对象重新以活着的生还者出现（团灭重开、换图、电击、救援、闲置返回）时，
 *    把镜头切回他，只改观战目标，不改第一/第三人称模式。
 *
 * 切回优先让旁观者执行服务器端 spec_player，走引擎自己的有效性检查和 SetObserverTarget；
 * 没切过去才直接写 m_hObserverTarget。l4d2_spec_target_memory_debug 1 时把每次判断写入
 * logs/l4d2_spec_target_memory.log，用于在测试服核对判断是否准确。
 */

enum MemoryState
{
	Memory_Empty,   // 没有记住任何人
	Memory_Alive,   // 记住的人现在是活着的生还者
	Memory_Waiting, // 记住的人暂时不可观战（死亡、闲置、换图加载中），继续等他
	Memory_Stale    // 记住的人已离开（断线、换到特感或纯旁观），可以被新选择覆盖
};

static const char g_sMemoryState[][] = { "empty", "alive", "waiting", "stale" };

ConVar g_cvEnable;
ConVar g_cvDebug;
bool   g_bEnable;
bool   g_bDebug;
float  g_fGraceUntil;
float  g_fNextPoll;
char   g_sLogPath[PLATFORM_MAX_PATH];

int   g_iOwnerUserId[MAXPLAYERS + 1]; // 本槽位数据所属旁观者的 userid，防止槽位复用串号
int   g_iLastTarget[MAXPLAYERS + 1];  // 上次轮询看到的观战目标 userid，0 表示未在跟随视角
int   g_iLastMode[MAXPLAYERS + 1];    // 上次轮询看到的观战模式，-1 表示未知
int   g_iMemUserId[MAXPLAYERS + 1];   // 记住的对象 userid，0 表示没有
int   g_iMemChar[MAXPLAYERS + 1];     // 记住的对象的生还者角色，用于电脑生还者换图重建或被真人接管
bool  g_bMemBot[MAXPLAYERS + 1];
bool  g_bIdle[MAXPLAYERS + 1];        // 每次轮询刷新：该玩家处于闲置（有电脑替身）
int   g_iRestoredUserId[MAXPLAYERS + 1];
float g_fRestoredAt[MAXPLAYERS + 1];
float g_fRestoreLogAt[MAXPLAYERS + 1];
int   g_iRestoreRepeat[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name        = "L4D2 Spectator Target Memory",
	author      = "morzlee",
	description = "Remembers the survivor each spectator chose and switches back when that survivor is alive again",
	version     = PLUGIN_VERSION,
	url         = "https://github.com/fantasylidong/CompetitiveWithAnne"
};

public void OnPluginStart()
{
	g_cvEnable = CreateConVar("l4d2_spec_target_memory_enable", "1", "1 = 记住旁观者自己选的观战对象，并在其复活后自动切回", FCVAR_NONE, true, 0.0, true, 1.0);
	g_cvDebug = CreateConVar("l4d2_spec_target_memory_debug", "0", "1 = 把每次换人判断和切回结果写入 logs/l4d2_spec_target_memory.log", FCVAR_NONE, true, 0.0, true, 1.0);
	g_bEnable = g_cvEnable.BoolValue;
	g_bDebug = g_cvDebug.BoolValue;
	g_cvEnable.AddChangeHook(OnEnableChanged);
	g_cvDebug.AddChangeHook(OnDebugChanged);

	BuildPath(Path_SM, g_sLogPath, sizeof(g_sLogPath), "logs/l4d2_spec_target_memory.log");

	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("round_end", Event_RoundEnd);
	HookEvent("mission_lost", Event_RoundEnd);
	HookEvent("map_transition", Event_RoundEnd);

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
		{
			OnClientPutInServer(i);
		}
	}
}

void OnEnableChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	g_bEnable = convar.BoolValue;
	for (int i = 1; i <= MaxClients; i++)
	{
		g_iLastTarget[i] = 0;
		g_iLastMode[i] = -1;
	}
}

void OnDebugChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	g_bDebug = convar.BoolValue;
}

public void OnMapEnd()
{
	ExtendGrace(MAP_END_GRACE);
	DebugLog("map_end: grace %.0fs", MAP_END_GRACE);
}

void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_fGraceUntil = GetEngineTime() + ROUND_START_GRACE;
	DebugLog("round_start: grace %.0fs", ROUND_START_GRACE);
}

void Event_RoundEnd(Event event, const char[] name, bool dontBroadcast)
{
	ExtendGrace(ROUND_END_GRACE);
	DebugLog("%s: grace %.0fs", name, ROUND_END_GRACE);
}

void ExtendGrace(float seconds)
{
	float until = GetEngineTime() + seconds;
	if (until > g_fGraceUntil)
	{
		g_fGraceUntil = until;
	}
}

public void OnClientPutInServer(int client)
{
	// 换图时 userid 不变，记忆保留；真正断线重连会拿到新的 userid，记忆随之清空。
	int userid = GetClientUserId(client);
	if (g_iOwnerUserId[client] != userid)
	{
		g_iOwnerUserId[client] = userid;
		ForgetMemory(client);
	}
	g_iLastTarget[client] = 0;
	g_iLastMode[client] = -1;
	g_iRestoredUserId[client] = 0;
	g_iRestoreRepeat[client] = 0;
	g_fRestoreLogAt[client] = 0.0;
}

public void OnGameFrame()
{
	if (!g_bEnable)
	{
		return;
	}

	float now = GetEngineTime();
	if (now < g_fNextPoll)
	{
		return;
	}
	g_fNextPoll = now + POLL_INTERVAL;

	// 闲置标记只在轮询真人旁观者时读取（闲置玩家本身也在旁观队），没有真人旁观就不用刷新。
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && GetClientTeam(i) == TEAM_SPECTATOR)
		{
			RefreshIdleOwners();
			break;
		}
	}

	bool grace = now < g_fGraceUntil;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && GetClientTeam(i) == TEAM_SPECTATOR && !g_bIdle[i])
		{
			PollSpectator(i, grace, now);
		}
		else
		{
			g_iLastTarget[i] = 0;
			g_iLastMode[i] = -1;
		}
	}
}

void PollSpectator(int client, bool grace, float now)
{
	int mode = GetEntProp(client, Prop_Send, "m_iObserverMode");
	if (mode != g_iLastMode[client])
	{
		if (g_bDebug && g_iLastMode[client] != -1)
		{
			DebugLog("MODE spec=%N<%d> %d -> %d grace=%d", client, GetClientUserId(client), g_iLastMode[client], mode, grace);
		}
		g_iLastMode[client] = mode;
	}

	if (mode != OBS_MODE_IN_EYE && mode != OBS_MODE_CHASE)
	{
		// 自由视角等模式不跟随任何人，也不改记忆。
		g_iLastTarget[client] = 0;
		return;
	}

	int current = GetEntPropEnt(client, Prop_Send, "m_hObserverTarget");
	if (current < 1 || current > MaxClients || !IsClientInGame(current))
	{
		current = 0;
	}
	int currentUserId = current ? GetClientUserId(current) : 0;

	int resolved;
	MemoryState state = ResolveMemory(client, resolved);

	// 目标变了：如果切走时原目标还活着，说明是旁观者自己切的。
	// 原目标已死亡、闲置、被踢或离队，则是引擎自动切走，不算换人。
	int last = g_iLastTarget[client];
	if (last && last != currentUserId)
	{
		int oldTarget = GetClientOfUserId(last);
		bool oldAlive = IsLivePlayer(oldTarget);
		bool suspectRevert = last == g_iRestoredUserId[client] && now - g_fRestoredAt[client] < REVERT_WINDOW;
		MemoryState before = state;

		char decision[48];
		if (grace)
		{
			decision = "ignored:grace";
		}
		else if (!oldAlive)
		{
			decision = "auto:old-not-alive";
		}
		else if (state == Memory_Waiting)
		{
			decision = "ignored:memory-waiting";
		}
		else
		{
			Remember(client, current);
			state = ResolveMemory(client, resolved);
			decision = g_iMemUserId[client] ? "voluntary:remember" : "voluntary:clear";
		}

		if (g_bDebug)
		{
			char oldDesc[96], newDesc[96], memDesc[128];
			DescribeUserId(last, oldDesc, sizeof(oldDesc));
			DescribePlayer(current, newDesc, sizeof(newDesc));
			DescribeMemory(client, state, memDesc, sizeof(memDesc));
			DebugLog("CHANGE spec=%N<%d> old=%s new=%s mode=%d memBefore=%s decision=%s mem=%s%s",
				client, GetClientUserId(client), oldDesc, newDesc, mode, g_sMemoryState[before], decision, memDesc,
				suspectRevert ? " SUSPECT-ENGINE-REVERT" : "");
		}
	}
	else if (!last && g_bDebug)
	{
		char newDesc[96], memDesc[128];
		DescribePlayer(current, newDesc, sizeof(newDesc));
		DescribeMemory(client, state, memDesc, sizeof(memDesc));
		DebugLog("FOLLOW spec=%N<%d> target=%s mode=%d grace=%d mem=%s", client, GetClientUserId(client), newDesc, mode, grace, memDesc);
	}
	g_iLastTarget[client] = currentUserId;

	// 还没有记忆（刚进旁观）或记住的人已离开：把正在看的活着的生还者记下来。
	if ((state == Memory_Empty || state == Memory_Stale) && !grace)
	{
		if (IsAliveSurvivor(current))
		{
			Remember(client, current);
			if (g_bDebug)
			{
				char newDesc[96];
				DescribePlayer(current, newDesc, sizeof(newDesc));
				DebugLog("ADOPT spec=%N<%d> target=%s was=%s", client, GetClientUserId(client), newDesc, g_sMemoryState[state]);
			}
		}
		return;
	}

	// 记住的人又活着了，镜头却不在他身上：切回去，第一/第三人称保持原样。
	if (state == Memory_Alive && resolved != current)
	{
		RestoreTarget(client, current, resolved, mode, grace, now);
	}
}

void RestoreTarget(int client, int from, int target, int mode, bool grace, float now)
{
	// 优先走引擎自己的 spec_player：会检查目标是否可观战并调用 SetObserverTarget（含视野重置）。
	FakeClientCommand(client, "spec_player %d", target);

	char method[24];
	if (GetEntPropEnt(client, Prop_Send, "m_hObserverTarget") == target)
	{
		method = "spec_player";
	}
	else
	{
		SetEntPropEnt(client, Prop_Send, "m_hObserverTarget", target);
		method = GetEntPropEnt(client, Prop_Send, "m_hObserverTarget") == target ? "netprop" : "failed";
	}

	int targetUserId = GetClientUserId(target);
	g_iLastTarget[client] = targetUserId;
	g_iRestoredUserId[client] = targetUserId;
	g_fRestoredAt[client] = now;

	if (!g_bDebug)
	{
		return;
	}

	// 宽限期内引擎反复改写会导致每次轮询都切回一次，日志合并计数，避免刷屏。
	if (now - g_fRestoreLogAt[client] < RESTORE_LOG_GAP)
	{
		g_iRestoreRepeat[client]++;
		return;
	}

	char fromDesc[96], toDesc[96];
	DescribePlayer(from, fromDesc, sizeof(fromDesc));
	DescribePlayer(target, toDesc, sizeof(toDesc));
	DebugLog("RESTORE spec=%N<%d> from=%s to=%s mode=%d method=%s grace=%d repeatsSinceLastLog=%d",
		client, GetClientUserId(client), fromDesc, toDesc, mode, method, grace, g_iRestoreRepeat[client]);
	g_fRestoreLogAt[client] = now;
	g_iRestoreRepeat[client] = 0;
}

void Remember(int client, int target)
{
	if (IsAliveSurvivor(target))
	{
		g_iMemUserId[client] = GetClientUserId(target);
		g_bMemBot[client] = IsFakeClient(target);
		g_iMemChar[client] = GetEntProp(target, Prop_Send, "m_survivorCharacter");
	}
	else
	{
		// 自己切去看特感等非生还者，视为不再跟随之前的生还者。
		ForgetMemory(client);
	}
}

void ForgetMemory(int client)
{
	g_iMemUserId[client] = 0;
	g_bMemBot[client] = false;
	g_iMemChar[client] = -1;
}

MemoryState ResolveMemory(int client, int &resolved)
{
	resolved = 0;

	int userid = g_iMemUserId[client];
	if (!userid)
	{
		return Memory_Empty;
	}

	int target = GetClientOfUserId(userid);
	if (IsAliveSurvivor(target))
	{
		resolved = target;
		return Memory_Alive;
	}

	if (g_bMemBot[client])
	{
		// 电脑生还者在换图时会重建，也可能被真人接管：按角色找回。
		bool exists;
		for (int i = 1; i <= MaxClients; i++)
		{
			if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || GetEntProp(i, Prop_Send, "m_survivorCharacter") != g_iMemChar[client])
			{
				continue;
			}
			if (IsPlayerAlive(i))
			{
				resolved = i;
				return Memory_Alive;
			}
			exists = true;
		}
		return exists ? Memory_Waiting : Memory_Stale;
	}

	if (!target)
	{
		return Memory_Stale; // 已断线
	}
	if (!IsClientInGame(target))
	{
		return Memory_Waiting; // 换图加载中
	}

	switch (GetClientTeam(target))
	{
		case TEAM_SURVIVOR:  return Memory_Waiting; // 死亡，等复活
		case TEAM_SPECTATOR: return g_bIdle[target] ? Memory_Waiting : Memory_Stale;
	}
	return Memory_Stale; // 换到特感方等
}

void RefreshIdleOwners()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		g_bIdle[i] = false;
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsFakeClient(i) || GetClientTeam(i) != TEAM_SURVIVOR || !HasEntProp(i, Prop_Send, "m_humanSpectatorUserID"))
		{
			continue;
		}
		int owner = GetClientOfUserId(GetEntProp(i, Prop_Send, "m_humanSpectatorUserID"));
		if (owner > 0)
		{
			g_bIdle[owner] = true;
		}
	}
}

bool IsAliveSurvivor(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client) && GetClientTeam(client) == TEAM_SURVIVOR && IsPlayerAlive(client);
}

bool IsLivePlayer(int client)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
	{
		return false;
	}
	int team = GetClientTeam(client);
	return team == TEAM_SURVIVOR || team == TEAM_INFECTED;
}

// ---------------------------------------------------------------- 调试日志

void DebugLog(const char[] format, any ...)
{
	if (!g_bDebug)
	{
		return;
	}
	char buffer[512];
	VFormat(buffer, sizeof(buffer), format, 2);
	LogToFileEx(g_sLogPath, "%s", buffer);
}

void DescribeUserId(int userid, char[] buffer, int maxlen)
{
	int client = GetClientOfUserId(userid);
	if (!client)
	{
		FormatEx(buffer, maxlen, "<%d>[gone]", userid);
		return;
	}
	DescribePlayer(client, buffer, maxlen);
}

void DescribePlayer(int client, char[] buffer, int maxlen)
{
	if (client <= 0 || client > MaxClients || !IsClientConnected(client))
	{
		strcopy(buffer, maxlen, "none");
		return;
	}
	if (!IsClientInGame(client))
	{
		FormatEx(buffer, maxlen, "%N<%d>[loading]", client, GetClientUserId(client));
		return;
	}

	char status[24];
	switch (GetClientTeam(client))
	{
		case TEAM_SURVIVOR: status = IsPlayerAlive(client) ? "survivor-alive" : "survivor-dead";
		case TEAM_INFECTED: status = IsPlayerAlive(client) ? "infected-alive" : "infected-dead";
		case TEAM_SPECTATOR: status = g_bIdle[client] ? "idle" : "spectator";
		default: status = "unassigned";
	}
	FormatEx(buffer, maxlen, "%N<%d>[%s%s]", client, GetClientUserId(client), status, IsFakeClient(client) ? ",bot" : "");
}

void DescribeMemory(int client, MemoryState state, char[] buffer, int maxlen)
{
	if (!g_iMemUserId[client])
	{
		strcopy(buffer, maxlen, "empty");
		return;
	}
	char who[96];
	DescribeUserId(g_iMemUserId[client], who, sizeof(who));
	FormatEx(buffer, maxlen, "%s(%s,char=%d,%s)", who, g_bMemBot[client] ? "bot" : "human", g_iMemChar[client], g_sMemoryState[state]);
}
