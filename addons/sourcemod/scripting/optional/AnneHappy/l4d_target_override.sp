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

/*======================================================================================
	基于 SilverShot 的 [L4D & L4D2] Target Override 2.28 重构，只服务 AnneHappy 系列模式。
	原版：https://forums.alliedmods.net/showthread.php?t=322311

	3.0 (2026-11-27)
	- 只支持 L4D2，硬依赖 left4dhooks；去掉 L4D1 分支、模式开关 cvar（allow/modes/modes_off/modes_tog）、
	  搜索方式 / 生还者队伍 / 特感职业 / forward 开关 cvar 和 benchmark 代码。Anne 一直使用的组合
	  （全职业接管、可见范围内按直线距离、仅 2 队生还者）固定下来。
	- 生还者状态改为实时读 netprop（控、倒地、挂边、胆汁 m_itTimer、安全屋），不再依赖事件维护的
	  标记，去掉“事件没复位导致误判被控”的补救代码；修正 order 4 的运算符优先级问题。
	- 账本（谁在锁谁）统一：被控/倒地/安全屋/胆汁等职业规则变化时，保持目标前会重新校验，不再一直
	  锁着已经不允许打的人；特感死亡、换队、断线都会立刻清账。
	- 新增 AnneTarget_* API：共享锁定上限（AnneTarget_SetSharedCap，运行时状态，不会被 sm_to_reload
	  或换图清零）、按人上限、按职业掩码计数、读职业规则。旧 L4D_TargetOverride_* native 与
	  L4D_OnTargetOverride forward 保留为兼容层，供归档的回滚版插件使用；forward 只有存在监听者时才调用。
	- 新增 sm_to_status 查看账本与上限。

	3.1 (2026-11-27)
	- 只保留 Anne 数据配置用到的选项：order 1/2/3/4/5/7/10/12、pinned、incap 0/1/3、voms2、dist、wait、
	  last、time、safe、targeted。删掉 order 6/8/9/11/13/14/15/16/17、"voms"、"range"、incap 2。
	- 架机枪的生还者不再被排除，按普通生还者参与选人（Tank 打机枪手补丁保留）。
	- 可见范围内没有合适人选时，改为在全队里按规则和上限挑人，不再直接交给游戏原生逻辑；
	  Anne 的特感大多刷在视线外，原来这时上限、被控、安全屋规则都不生效。
	- 所有合适的人都已锁满时，分给超出上限最少（同数取最近）的人，而不是交给游戏原生逻辑叠在同一个人身上。

	3.4 (2026-12-29)
	- 新增 l4d_target_override_config：归档旧版切换时换用该版本当时的规则文件。
	- 规则文件 tank 段可写 "override" "1"，让 Tank 也按规则选人；旧版 Tank AI 自己不选靶，要靠这条。
======================================================================================*/

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <dhooks>
#include <left4dhooks>
#include <l4d_target_override>
#include <anne_spawn_accel>

#define PLUGIN_VERSION		"3.4"
#define GAMEDATA			"l4d_target_override"
#define CONFIG_DATA			"data/l4d_target_override.cfg"

#define TEAM_SURVIVOR		2
#define TEAM_INFECTED		3
#define ZC_TANK				8

#define CLASS_COUNT			7		// 规则数组下标：0=Tank，1..6=Smoker..Charger
#define MAX_ORDERS			8
#define ORDER_BUFFER		48

// pinned 掩码，与旧版数据配置一致
#define PIN_SMOKER			1
#define PIN_HUNTER			2
#define PIN_JOCKEY			4
#define PIN_CHARGER			8

enum struct ClassRule
{
	int order[MAX_ORDERS];
	int orderCount;
	int pinned;
	int incap;
	int voms2;
	int safe;
	int last;
	int targeted;		// 数据配置 / 旧 API 写入的职业级上限
	int targetedMask;	// 旧 API：计入该职业上限的职业掩码（0=全部）
	float dist;
	float wait;
	float time;
}

ClassRule g_Rule[CLASS_COUNT];
bool g_bTankRules;		// 规则文件 tank 段 "override" 1：Tank 也按规则选人（归档旧版的 Tank AI 自己不选靶）

// 账本：特感 -> 当前登记的目标（同步维护 O(1) 受害者分职业计数）
int g_iVictim[MAXPLAYERS + 1];
int g_iVictimClass[MAXPLAYERS + 1];		// -1=未计入, 0..CLASS_COUNT-1=计入的职业下标
int g_iVictimOrder[MAXPLAYERS + 1];
float g_fSwitchAt[MAXPLAYERS + 1];
bool g_bExternalSet[MAXPLAYERS + 1];	// 本次 ChooseVictim 里 AI 插件已通过 AnneTarget_SetVictim 登记目标

int g_iVictimClassCount[MAXPLAYERS + 1][CLASS_COUNT];
int g_iVictimTotalCount[MAXPLAYERS + 1];

// order 7：最近一次用子弹/近战打这只特感的生还者
int g_iLastAttacker[MAXPLAYERS + 1];	// userid
float g_fLastAttack[MAXPLAYERS + 1];

// 上限
int g_iSharedCap;
int g_iSharedMask;
int g_iClientCap[MAXPLAYERS + 1];

DynamicDetour g_hDetour;
GlobalForward g_hLegacyForward;
bool g_bHurtHooked;

// Tank 打机枪手补丁
Address g_pFixAddr;
int g_iFixCount;
int g_iFixBytes[64];
bool g_bPatched;

// anne_spawn_accel O(1) 路网距离场选敌
ConVar g_hNavField;
ConVar g_hConfig;
bool g_bNavFieldEnabled = true;
bool g_bNavFieldAvailable;
int g_iNavFieldHits;
int g_iNavFieldFallbacks;

public Plugin myinfo =
{
	name = "[L4D2] Target Override (AnneHappy)",
	author = "SilverShot, AnneHappy",
	description = "Overrides Special Infected targeting of Survivors for AnneHappy modes.",
	version = PLUGIN_VERSION,
	url = "https://github.com/fantasylidong/CompetitiveWithAnne"
}

// ====================================================================================================
//					START / END
// ====================================================================================================
public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	if( GetEngineVersion() != Engine_Left4Dead2 )
	{
		strcopy(error, err_max, "Plugin only supports Left 4 Dead 2.");
		return APLRes_SilentFailure;
	}

	CreateNative("AnneTarget_GetVictim",		Native_GetVictim);
	CreateNative("AnneTarget_SetVictim",		Native_SetVictim);
	CreateNative("AnneTarget_CountOnVictim",	Native_CountOnVictim);
	CreateNative("AnneTarget_SetSharedCap",		Native_SetSharedCap);
	CreateNative("AnneTarget_GetSharedCap",		Native_GetSharedCap);
	CreateNative("AnneTarget_SetClientCap",		Native_SetClientCap);
	CreateNative("AnneTarget_GetRule",			Native_GetRule);

	CreateNative("L4D_TargetOverride_GetValue",			Legacy_GetValue);
	CreateNative("L4D_TargetOverride_GetOption",		Legacy_GetOption);
	CreateNative("L4D_TargetOverride_SetOption",		Legacy_SetOption);
	CreateNative("L4D_TargetOverride_GetTargetedCap",	Native_GetClientCap);
	CreateNative("L4D_TargetOverride_SetTargetedCap",	Native_SetClientCap);
	CreateNative("L4D_TargetOverride_SetLastVictim",	Native_SetVictim);

	g_hLegacyForward = new GlobalForward("L4D_OnTargetOverride", ET_Hook, Param_Cell, Param_CellByRef, Param_Cell);

	MarkNativeAsOptional("AnneSpawn_IsActive");
	MarkNativeAsOptional("AnneSpawn_GetNavDistToSurvivor");
	MarkNativeAsOptional("AnneSpawn_PickNearestSurvivorByNav");

	RegPluginLibrary("l4d_target_override");
	return APLRes_Success;
}

public void OnPluginStart()
{
	GameData hGameData = new GameData(GAMEDATA);
	if( hGameData == null )
		SetFailState("Failed to load \"%s.txt\" gamedata.", GAMEDATA);

	g_hDetour = DynamicDetour.FromConf(hGameData, "BossZombiePlayerBot::ChooseVictim");
	if( g_hDetour == null )
		SetFailState("Failed to find \"BossZombiePlayerBot::ChooseVictim\" signature.");

	// 游戏默认让 Tank 忽略架机枪的生还者，这里把 MinigunnerScan 的跳转 NOP 掉，
	// 架机枪的人按普通生还者参与选人。
	g_pFixAddr = hGameData.GetAddress("TankAttack::Update");
	int offs = hGameData.GetOffset("TankAttack__Update_Offset");
	g_iFixCount = hGameData.GetOffset("TankAttack__Update_Count");
	int match = hGameData.GetOffset("TankAttack__Update_Match");
	delete hGameData;

	if( !g_pFixAddr || offs == -1 || g_iFixCount < 1 || g_iFixCount > sizeof(g_iFixBytes) || match == -1 )
		SetFailState("Failed to load the \"TankAttack::Update\" patch data.");

	g_pFixAddr += view_as<Address>(offs);
	for( int i = 0; i < g_iFixCount; i++ )
		g_iFixBytes[i] = LoadFromAddress(g_pFixAddr + view_as<Address>(i), NumberType_Int8);
	if( g_iFixBytes[0] != match )
		SetFailState("Failed to load, byte mis-match @ %d (0x%02X != 0x%02X)", offs, g_iFixBytes[0], match);

	if( !g_hDetour.Enable(Hook_Pre, ChooseVictim_Pre) || !g_hDetour.Enable(Hook_Post, ChooseVictim_Post) )
		SetFailState("Failed to detour \"BossZombiePlayerBot::ChooseVictim\".");
	SetPatch(true);

	CreateConVar("l4d_target_override_version", PLUGIN_VERSION, "Target Override plugin version.", FCVAR_DONTRECORD);
	g_hNavField = CreateConVar("l4d_target_override_nav_field", "1", "Use anne_spawn_accel O(1) reverse nav distance field for survivor target distance (0=Euclidean fallback).", 0, true, 0.0, true, 1.0);
	g_hNavField.AddChangeHook(OnNavFieldConVarChanged);
	g_bNavFieldEnabled = g_hNavField.BoolValue;

	g_hConfig = CreateConVar("l4d_target_override_config", CONFIG_DATA, "Targeting rules file, relative to addons/sourcemod. Archived Anne versions point it at their own rules.", FCVAR_NONE);
	g_hConfig.AddChangeHook(OnConfigConVarChanged);

	HookEvent("round_start",	Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_spawn",	Event_PlayerReset);
	HookEvent("player_death",	Event_PlayerReset);
	HookEvent("player_team",	Event_PlayerReset);
	// Bot<->player takeover keeps the infected alive without death/team events; clear both sides
	// so the O(1) per-victim counters never keep a stale slot occupied.
	HookEvent("player_bot_replace",	Event_BotReplace);
	HookEvent("bot_player_replace",	Event_BotReplace);

	RegAdminCmd("sm_to_reload",	CmdReload,	ADMFLAG_ROOT, "Reloads the data config.");
	RegAdminCmd("sm_to_status",	CmdStatus,	ADMFLAG_ROOT, "Shows the targeting ledger and caps.");

	RefreshNavFieldAvailability();
	ResetAllLedger();
	LoadConfig();
}

public void OnAllPluginsLoaded()
{
	RefreshNavFieldAvailability();
}

public void OnLibraryAdded(const char[] name)
{
	if( StrEqual(name, ANNE_SPAWN_ACCEL_LIBRARY) )
		RefreshNavFieldAvailability();
}

public void OnLibraryRemoved(const char[] name)
{
	if( StrEqual(name, ANNE_SPAWN_ACCEL_LIBRARY) )
		g_bNavFieldAvailable = false;
}

void OnNavFieldConVarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	g_bNavFieldEnabled = convar.BoolValue;
}

// 切换 Anne 版本时换用该版本的规则文件
void OnConfigConVarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	LoadConfig();
	ResetAllLedger();
}

void RefreshNavFieldAvailability()
{
	g_bNavFieldAvailable = LibraryExists(ANNE_SPAWN_ACCEL_LIBRARY)
		&& GetFeatureStatus(FeatureType_Native, "AnneSpawn_GetNavDistToSurvivor") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "AnneSpawn_PickNearestSurvivorByNav") == FeatureStatus_Available;
}

bool UseNavField()
{
	return g_bNavFieldEnabled && g_bNavFieldAvailable;
}

public void OnPluginEnd()
{
	SetPatch(false);
}

void SetPatch(bool patch)
{
	if( patch == g_bPatched )
		return;

	g_bPatched = patch;
	for( int i = 0; i < g_iFixCount; i++ )
		StoreToAddress(g_pFixAddr + view_as<Address>(i), patch ? 0x90 : g_iFixBytes[i], NumberType_Int8);
}

// ====================================================================================================
//					DATA CONFIG
// ====================================================================================================
public void OnMapStart()
{
	LoadConfig();
}

public void OnMapEnd()
{
	g_iNavFieldHits = 0;
	g_iNavFieldFallbacks = 0;
	ResetAllLedger();
}

Action CmdReload(int client, int args)
{
	LoadConfig();
	PrintReply(client, "[TargetOverride] Data config reloaded.");
	return Plugin_Handled;
}

void LoadConfig()
{
	char sConfig[PLATFORM_MAX_PATH], sPath[PLATFORM_MAX_PATH];
	g_hConfig.GetString(sConfig, sizeof(sConfig));
	BuildPath(Path_SM, sPath, sizeof(sPath), "%s", sConfig);

	KeyValues kv = new KeyValues("target_patch");
	bool loaded = kv.ImportFromFile(sPath);
	if( !loaded && !StrEqual(sConfig, CONFIG_DATA) )
	{
		LogError("Error loading file: \"%s\", using \"%s\".", sPath, CONFIG_DATA);
		strcopy(sConfig, sizeof(sConfig), CONFIG_DATA);
		BuildPath(Path_SM, sPath, sizeof(sPath), CONFIG_DATA);
		loaded = kv.ImportFromFile(sPath);
	}
	if( !loaded )
	{
		delete kv;
		SetFailState("Error loading file: \"%s\".", sPath);
	}

	static const char sKeys[CLASS_COUNT][] = { "tank", "smoker", "boomer", "hunter", "spitter", "jockey", "charger" };
	g_bTankRules = false;
	for( int i = 0; i < CLASS_COUNT; i++ )
	{
		ClassRule rule;
		if( kv.JumpToKey(sKeys[i]) )
		{
			if( i == 0 )
				g_bTankRules = kv.GetNum("override") != 0;

			char buffer[ORDER_BUFFER];
			char parts[MAX_ORDERS][4];
			kv.GetString("order", buffer, sizeof(buffer));
			int count = ExplodeString(buffer, ",", parts, MAX_ORDERS, sizeof(parts[]));
			for( int j = 0; j < count; j++ )
			{
				int order = StringToInt(parts[j]);
				if( IsSupportedOrder(order) )
					rule.order[rule.orderCount++] = order;
				else if( order != 0 )
					LogError("Unsupported order %d for \"%s\" in %s, ignored.", order, sKeys[i], sConfig);
			}

			rule.pinned		= kv.GetNum("pinned");
			rule.incap		= kv.GetNum("incap");
			rule.voms2		= kv.GetNum("voms2");
			rule.safe		= kv.GetNum("safe");
			rule.last		= kv.GetNum("last");
			rule.targeted	= kv.GetNum("targeted");
			rule.dist		= kv.GetFloat("dist");
			rule.wait		= kv.GetFloat("wait");
			rule.time		= kv.GetFloat("time");
			kv.Rewind();
		}
		g_Rule[i] = rule;
	}
	delete kv;

	UpdateHurtHook();
}

// order 7 需要 player_hurt；没有职业启用 "last" 时不挂这个高频事件
void UpdateHurtHook()
{
	bool need;
	for( int i = 0; i < CLASS_COUNT; i++ )
	{
		if( g_Rule[i].last )
		{
			need = true;
			break;
		}
	}

	if( need && !g_bHurtHooked )
		HookEvent("player_hurt", Event_PlayerHurt);
	else if( !need && g_bHurtHooked )
		UnhookEvent("player_hurt", Event_PlayerHurt);
	g_bHurtHooked = need;
}

// ====================================================================================================
//					EVENTS
// ====================================================================================================
public void OnClientDisconnect(int client)
{
	g_iClientCap[client] = 0;
	g_bExternalSet[client] = false;
	ResetClient(client);
}

void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_iNavFieldHits = 0;
	g_iNavFieldFallbacks = 0;
	ResetAllLedger();
}

void Event_PlayerReset(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if( client )
		ResetClient(client);
}

void Event_BotReplace(Event event, const char[] name, bool dontBroadcast)
{
	int player = GetClientOfUserId(event.GetInt("player"));
	int bot = GetClientOfUserId(event.GetInt("bot"));
	if( player )
		ResetClient(player);
	if( bot )
		ResetClient(bot);
}

void Event_PlayerHurt(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	int attacker = event.GetInt("attacker");
	if( client && attacker && (event.GetInt("type") & (DMG_BULLET|DMG_SLASH|DMG_CLUB)) )
	{
		g_iLastAttacker[client] = attacker;
		g_fLastAttack[client] = GetGameTime();
	}
}

void ResetAllLedger()
{
	for( int i = 0; i <= MAXPLAYERS; i++ )
	{
		g_iVictim[i] = 0;
		g_iVictimClass[i] = -1;
		g_iVictimOrder[i] = 0;
		g_fSwitchAt[i] = 0.0;
		g_bExternalSet[i] = false;
		g_iLastAttacker[i] = 0;
		g_fLastAttack[i] = 0.0;
		g_iClientCap[i] = 0;
		g_iVictimTotalCount[i] = 0;
		for( int c = 0; c < CLASS_COUNT; c++ )
			g_iVictimClassCount[i][c] = 0;
	}
}

// 清掉 client 自己的账，以及所有锁定 client 的账
void ResetClient(int client)
{
	ClearLedger(client);
	g_iLastAttacker[client] = 0;
	g_fLastAttack[client] = 0.0;

	for( int i = 1; i <= MaxClients; i++ )
	{
		if( g_iVictim[i] == client )
			ClearLedger(i);
	}
}

void ClearLedger(int attacker)
{
	int oldVictim = g_iVictim[attacker];
	int oldCls = g_iVictimClass[attacker];
	if( oldVictim >= 1 && oldVictim <= MAXPLAYERS && oldVictim != attacker && oldCls >= 0 && oldCls < CLASS_COUNT )
	{
		if( g_iVictimClassCount[oldVictim][oldCls] > 0 )
			g_iVictimClassCount[oldVictim][oldCls]--;
		if( g_iVictimTotalCount[oldVictim] > 0 )
			g_iVictimTotalCount[oldVictim]--;
	}

	g_iVictim[attacker] = 0;
	g_iVictimClass[attacker] = -1;
	g_iVictimOrder[attacker] = 0;
	g_fSwitchAt[attacker] = 0.0;
}

void RegisterVictim(int attacker, int victim, int order, int cls)
{
	if( victim <= 0 || victim > MaxClients )
	{
		ClearLedger(attacker);
		return;
	}

	int newCls = (victim != attacker && cls >= 0 && cls < CLASS_COUNT) ? cls : -1;
	if( g_iVictim[attacker] == victim && g_iVictimClass[attacker] == newCls )
	{
		if( order != 0 )
			g_iVictimOrder[attacker] = order;
		return;
	}

	ClearLedger(attacker);

	g_iVictim[attacker] = victim;
	g_iVictimOrder[attacker] = order;
	g_iVictimClass[attacker] = newCls;
	if( newCls >= 0 )
	{
		g_iVictimClassCount[victim][newCls]++;
		g_iVictimTotalCount[victim]++;
		g_fSwitchAt[attacker] = GetGameTime() + g_Rule[newCls].wait;
	}
	else
	{
		g_fSwitchAt[attacker] = 0.0;
	}
}

// ====================================================================================================
//					DETOUR
// ====================================================================================================
MRESReturn ChooseVictim_Pre(int attacker, DHookReturn hReturn)
{
	if( attacker < 1 || attacker > MaxClients )
		return MRES_Ignored;

	g_bExternalSet[attacker] = false;

	int cls = GetClassIndex(attacker);
	if( cls < 0 )
	{
		ClearLedger(attacker);
		return MRES_Ignored;
	}

	// Tank 的最终选靶由 ai_tank3 在 L4D2_OnChooseVictim 按寻路距离与爬梯冻结结算，
	// Pre 阶段直接放行，消除无用的 PVS 与直线距离遍历；Post 阶段统一回填账本供 spechud 读取。
	// 归档旧版的 Tank AI 不自己选靶，由规则文件的 "override" 让 Tank 也走下面的规则。
	if( cls == 0 && !g_bTankRules )
		return MRES_Ignored;

	float now = GetGameTime();

	// 槽位未经过事件直接换职业时清掉旧账，保证分职业计数不漂移
	int last = g_iVictim[attacker];
	if( last > 0 && last != attacker && g_iVictimClass[attacker] != cls )
	{
		ClearLedger(attacker);
		last = 0;
	}

	// =========================
	// 保持当前目标：wait 时间内或在 dist 范围内，且目标仍存活并符合职业规则。
	// 目标死亡 / 倒地 / 被控 / 进安全屋 / 失效时绕过 wait 立即重选。
	// =========================
	bool teamScanned = false;
	bool allIncap = false;
	bool allPinned = false;

	if( last > 0 && last != attacker )
	{
		bool keep = IsAliveSurvivor(last);
		if( keep )
		{
			if( g_Rule[cls].incap == 3 && IsIncapped(last) )
			{
				ScanTeam(cls, allIncap, allPinned);
				teamScanned = true;
			}
			keep = PassesRules(cls, last, allIncap)
				&& (g_iVictimOrder[attacker] == 0 || OrderTest(attacker, last, cls, g_iVictimOrder[attacker]) == last);
		}

		if( keep )
		{
			if( g_fSwitchAt[attacker] > now + g_Rule[cls].wait + 1.0 )
				g_fSwitchAt[attacker] = 0.0;

			if( now <= g_fSwitchAt[attacker] )
				return Override(attacker, last, hReturn);

			if( g_Rule[cls].dist > 0.0 && TargetDistanceBetween(attacker, last) < g_Rule[cls].dist )
			{
				g_fSwitchAt[attacker] = now + g_Rule[cls].wait;
				return Override(attacker, last, hReturn);
			}
		}
	}
	ClearLedger(attacker);

	if( !teamScanned )
		ScanTeam(cls, allIncap, allPinned);

	// =========================
	// 选人：先看可见范围（PVS）内的人；若 PVS 内无合适人选或均已满上限，
	// 直接在 Pre 阶段按规则与 SI_Target_limit 上限在全队结算，确保
	// left4dhooks L4D2_OnChooseVictim 与 AnneTarget_GetVictim 账本顺序确定、无 PVS 外缓存撕裂。
	// =========================
	int candidates[MAXPLAYERS + 1];
	int overflow, newOrder;

	int count = GatherCandidates(attacker, cls, allIncap, true, candidates, overflow);
	if( !g_Rule[cls].voms2 && count == 0 && overflow == 0 )
		count = GatherCandidates(attacker, cls, allIncap, true, candidates, overflow, true);
	int newVictim = PickByOrder(attacker, cls, allIncap, candidates, count, newOrder);

	if( !newVictim )
	{
		int teamOverflow;
		count = GatherCandidates(attacker, cls, allIncap, false, candidates, teamOverflow);
		if( !g_Rule[cls].voms2 && count == 0 && teamOverflow == 0 )
			count = GatherCandidates(attacker, cls, allIncap, false, candidates, teamOverflow, true);
		newVictim = PickByOrder(attacker, cls, allIncap, candidates, count, newOrder);

		if( !newVictim && teamOverflow )
		{
			newVictim = teamOverflow;
			newOrder = 0;
		}
		else if( !newVictim && allPinned )
		{
			newVictim = attacker;
			newOrder = 0;
		}
	}

	if( !newVictim )
		return MRES_Ignored;

	RegisterVictim(attacker, newVictim, newOrder, cls);
	return Override(attacker, newVictim, hReturn);
}

// incap 3：全员倒地才打倒地；pinned：全员被控时选自己，避免去打被控的人
void ScanTeam(int cls, bool &allIncap, bool &allPinned)
{
	allIncap = g_Rule[cls].incap == 3;
	allPinned = g_Rule[cls].pinned != 0;
	if( !allIncap && !allPinned )
		return;

	bool any;
	for( int i = 1; i <= MaxClients; i++ )
	{
		if( !IsAliveSurvivor(i) )
			continue;
		any = true;
		if( allIncap && !IsIncapped(i) )
			allIncap = false;
		if( allPinned && !IsPinnedByMask(i, g_Rule[cls].pinned) )
			allPinned = false;
		if( !allIncap && !allPinned )
			return;
	}
	if( !any )
	{
		allIncap = false;
		allPinned = false;
	}
}

// 收集通过职业规则、未锁满的生还者，优先按 O(1) 路网距离场由近到远排列，
// 扩展未就绪或禁用时无缝回退直线距离。
// 锁满的人里记下超出上限最少（同数取最近）的一个到 overflow，用于全员锁满时分流。
int GatherCandidates(int attacker, int cls, bool allIncap, bool visibleOnly, int[] candidates, int &overflow, bool ignoreBile = false)
{
	overflow = 0;
	float vEye[3], vPos[3];
	GetClientEyePosition(attacker, vEye);

	int pool[MAXPLAYERS + 1];
	int poolCount;
	if( visibleOnly )
	{
		poolCount = GetClientsInRange(vEye, RangeType_Visibility, pool, sizeof(pool));
	}
	else
	{
		for( int i = 1; i <= MaxClients; i++ )
			pool[poolCount++] = i;
	}

	int mask;
	int classCap = GetActiveCap(cls, mask);
	bool useNav = UseNavField();

	int eligible[MAXPLAYERS + 1];
	float euclidDists[MAXPLAYERS + 1];
	float navDists[MAXPLAYERS + 1];
	bool hasNav[MAXPLAYERS + 1];
	int eligibleCount;
	bool anyNavHit;

	for( int i = 0; i < poolCount; i++ )
	{
		int victim = pool[i];
		if( victim == attacker || !IsAliveSurvivor(victim) || !PassesRules(cls, victim, allIncap, ignoreBile) )
			continue;

		GetClientAbsOrigin(victim, vPos);
		eligible[eligibleCount] = victim;
		euclidDists[eligibleCount] = GetVectorDistance(vEye, vPos);
		if( useNav )
		{
			float navDist;
			if( AnneSpawn_GetNavDistToSurvivor(attacker, victim, navDist) )
			{
				hasNav[eligibleCount] = true;
				navDists[eligibleCount] = navDist;
				anyNavHit = true;
			}
			else
			{
				hasNav[eligibleCount] = false;
				navDists[eligibleCount] = 0.0;
			}
		}
		eligibleCount++;
	}

	if( eligibleCount > 0 && useNav )
	{
		if( anyNavHit )
			g_iNavFieldHits++;
		else
			g_iNavFieldFallbacks++;
	}

	float dists[MAXPLAYERS + 1];
	int count;
	int overflowExcess = 2147483647;
	float overflowDist;

	for( int i = 0; i < eligibleCount; i++ )
	{
		int victim = eligible[i];
		float dist = anyNavHit
			? (hasNav[i] ? navDists[i] : (100000.0 + euclidDists[i]))
			: euclidDists[i];

		if( classCap > 0 )
		{
			int cap = g_iClientCap[victim] > 0 ? g_iClientCap[victim] : classCap;
			int excess = CountOnVictim(victim, attacker, mask) - cap;
			if( excess >= 0 )
			{
				if( excess < overflowExcess || (excess == overflowExcess && dist < overflowDist) )
				{
					overflow = victim;
					overflowExcess = excess;
					overflowDist = dist;
				}
				continue;
			}
		}

		// 插入排序，人数很少
		int j = count++;
		while( j > 0 && dists[j - 1] > dist )
		{
			dists[j] = dists[j - 1];
			candidates[j] = candidates[j - 1];
			j--;
		}
		dists[j] = dist;
		candidates[j] = victim;
	}
	return count;
}

// 按职业 order 依次在候选里找人；incap 3 且全员倒地时直接取最近的人
int PickByOrder(int attacker, int cls, bool allIncap, const int[] candidates, int count, int &pickedOrder)
{
	pickedOrder = 0;
	if( count <= 0 )
		return 0;
	if( allIncap )
	{
		if( count > 1 && UseNavField() )
		{
			float navDist;
			int picked = AnneSpawn_PickNearestSurvivorByNav(attacker, candidates, count, navDist);
			if( picked > 0 )
			{
				g_iNavFieldHits++;
				return picked;
			}
		}
		return candidates[0];
	}

	int matched[MAXPLAYERS + 1];
	for( int o = 0; o < g_Rule[cls].orderCount; o++ )
	{
		int order = g_Rule[cls].order[o];
		if( order == 7 && !g_Rule[cls].last )
			continue;

		// order 7 选的是最近攻击者本人，不看候选列表；只有他本身也是候选（过了规则和上限）才算数
		if( order == 7 )
		{
			int lastAttacker = OrderTest(attacker, 0, cls, 7);
			for( int i = 0; lastAttacker && i < count; i++ )
			{
				if( candidates[i] == lastAttacker )
				{
					pickedOrder = 7;
					return lastAttacker;
				}
			}
			continue;
		}

		int matchedCount = 0;
		for( int i = 0; i < count; i++ )
		{
			if( OrderTest(attacker, candidates[i], cls, order) )
				matched[matchedCount++] = candidates[i];
		}
		if( matchedCount > 0 )
		{
			pickedOrder = order;
			if( matchedCount > 1 && UseNavField() )
			{
				float navDist;
				int picked = AnneSpawn_PickNearestSurvivorByNav(attacker, matched, matchedCount, navDist);
				if( picked > 0 )
				{
					g_iNavFieldHits++;
					return picked;
				}
			}
			return matched[0];
		}
	}
	return 0;
}

MRESReturn Override(int attacker, int victim, DHookReturn hReturn)
{
	if( g_hLegacyForward.FunctionCount > 0 )
	{
		int changed = victim;
		Action result;
		Call_StartForward(g_hLegacyForward);
		Call_PushCell(attacker);
		Call_PushCellRef(changed);
		Call_PushCell(g_iVictimOrder[attacker]);
		Call_Finish(result);

		if( result == Plugin_Handled )
			return MRES_Ignored;
		if( result == Plugin_Changed && changed >= 0 && changed <= MaxClients )
		{
			victim = changed;
			RegisterVictim(attacker, changed, g_iVictimOrder[attacker], GetClassIndex(attacker));
		}
	}

	hReturn.Value = victim;
	return MRES_Supercede;
}

// 统一收口账本：left4dhooks 的 L4D2_OnChooseVictim 跑完后，
// 把最终返回给引擎的目标（含 Tank 的 ai_tank3 选靶及任意 AI 改靶）同步写入账本，
// 确保 AnneTarget_GetVictim、O(1) 计数与引擎/spechud 一致。
MRESReturn ChooseVictim_Post(int attacker, DHookReturn hReturn)
{
	if( attacker < 1 || attacker > MaxClients )
		return MRES_Ignored;

	bool external = g_bExternalSet[attacker];
	g_bExternalSet[attacker] = false;

	int cls = GetClassIndex(attacker);
	if( cls < 0 )
	{
		ClearLedger(attacker);
		return MRES_Ignored;
	}

	int victim = hReturn.Value;
	if( victim == -1 )
		victim = 0;

	if( external && g_iVictim[attacker] == victim && (victim == attacker || g_iVictimClass[attacker] == cls) )
		return MRES_Ignored;

	if( victim >= 1 && victim <= MaxClients && victim != attacker && IsAliveSurvivor(victim) )
	{
		if( g_iVictim[attacker] != victim || g_iVictimClass[attacker] != cls )
			RegisterVictim(attacker, victim, 0, cls);
	}
	else if( victim == attacker )
	{
		if( g_iVictim[attacker] != attacker )
			RegisterVictim(attacker, attacker, 0, cls);
	}
	else
	{
		ClearLedger(attacker);
	}
	return MRES_Ignored;
}

// ====================================================================================================
//					RULES
// ====================================================================================================
// 职业规则：胆汁、安全屋、倒地、被控。allIncap=全员倒地（incap 3 此时才允许打倒地的人）。
bool PassesRules(int cls, int victim, bool allIncap, bool ignoreBile = false)
{
	if( !ignoreBile && !g_Rule[cls].voms2 && IsBiled(victim) )
		return false;

	if( g_Rule[cls].safe && IsInSaferoom(victim) )
		return false;

	if( IsIncapped(victim) )
	{
		switch( g_Rule[cls].incap )
		{
			case 0: return false;
			case 3: if( !allIncap ) return false;
		}
	}

	if( g_Rule[cls].pinned && IsPinnedByMask(victim, g_Rule[cls].pinned) )
		return false;

	return true;
}

int OrderTest(int attacker, int victim, int cls, int order)
{
	int result;
	switch( order )
	{
		case 1:		// 正常生还者
		{
			if( !IsLedged(victim) && !IsIncapped(victim) && !IsBiled(victim) && !IsPinnedByMask(victim, PIN_SMOKER|PIN_HUNTER|PIN_JOCKEY|PIN_CHARGER) )
				result = victim;
		}
		case 2:		// 被喷
		{
			if( IsBiled(victim) )
				result = victim;
		}
		case 3:		// 倒地（不含挂边）
		{
			if( IsIncapped(victim) && !IsLedged(victim) )
				result = victim;
		}
		case 4:		// 被控
		{
			if( IsPinnedByMask(victim, PIN_SMOKER|PIN_HUNTER|PIN_JOCKEY|PIN_CHARGER) )
				result = victim;
		}
		case 5:		// 挂边
		{
			if( IsLedged(victim) )
				result = victim;
		}
		case 7:		// 最近攻击者（子弹/近战）
		{
			if( g_iLastAttacker[attacker] && g_fLastAttack[attacker] + g_Rule[cls].time > GetGameTime() )
			{
				int lastAttacker = GetClientOfUserId(g_iLastAttacker[attacker]);
				if( IsAliveSurvivor(lastAttacker) )
					result = lastAttacker;
				else
					g_iLastAttacker[attacker] = 0;
			}
		}
		case 10:	// 被牛锤地
		{
			if( GetEntPropEnt(victim, Prop_Send, "m_pummelAttacker") > 0 )
				result = victim;
		}
		case 12:	// 正在救人
		{
			if( GetEntPropEnt(victim, Prop_Send, "m_reviveTarget") > 0 )
				result = victim;
		}
	}

	return result;
}

bool IsSupportedOrder(int order)
{
	switch( order )
	{
		case 1, 2, 3, 4, 5, 7, 10, 12: return true;
	}
	return false;
}

// ====================================================================================================
//					CAPS / LEDGER
// ====================================================================================================
// 该职业生效的上限与计数掩码；cap=0 表示不受限
int GetActiveCap(int cls, int &mask)
{
	int bit = ClassBit(cls);
	if( g_iSharedCap > 0 && (g_iSharedMask & bit) )
	{
		mask = g_iSharedMask;
		return g_iSharedCap;
	}

	mask = g_Rule[cls].targetedMask;
	return g_Rule[cls].targeted;
}

// 所有生效上限覆盖的职业掩码（0=全部职业）
int GetCountedMask()
{
	if( g_iSharedCap > 0 )
		return g_iSharedMask;

	int mask;
	for( int i = 0; i < CLASS_COUNT; i++ )
	{
		if( g_Rule[i].targeted > 0 )
		{
			if( g_Rule[i].targetedMask == 0 )
				return 0;
			mask |= g_Rule[i].targetedMask;
		}
	}
	return mask;
}

int CountOnVictim(int victim, int exclude, int mask)
{
	if( victim < 1 || victim > MaxClients )
		return 0;

	int total;
	if( mask == 0 )
	{
		total = g_iVictimTotalCount[victim];
	}
	else
	{
		for( int c = 0; c < CLASS_COUNT; c++ )
		{
			if( (ClassBit(c) & mask) != 0 )
				total += g_iVictimClassCount[victim][c];
		}
	}

	if( exclude >= 1 && exclude <= MaxClients && g_iVictim[exclude] == victim )
	{
		int exCls = g_iVictimClass[exclude];
		if( exCls >= 0 && exCls < CLASS_COUNT && (mask == 0 || (ClassBit(exCls) & mask) != 0) )
		{
			if( total > 0 )
				total--;
		}
	}
	return total;
}

// ====================================================================================================
//					NATIVES
// ====================================================================================================
int Native_GetVictim(Handle plugin, int numParams)
{
	int attacker = GetNativeCell(1);
	if( attacker < 1 || attacker > MaxClients )
		return ThrowNativeError(SP_ERROR_NATIVE, "Invalid attacker index (%d)", attacker);
	return g_iVictim[attacker];
}

int Native_SetVictim(Handle plugin, int numParams)
{
	int attacker = GetNativeCell(1);
	int victim = GetNativeCell(2);
	if( attacker < 1 || attacker > MaxClients )
		return ThrowNativeError(SP_ERROR_NATIVE, "Invalid attacker index (%d)", attacker);
	if( victim < 0 || victim > MaxClients )
		return ThrowNativeError(SP_ERROR_NATIVE, "Invalid victim index (%d)", victim);

	if( victim > 0 && victim != attacker && !IsAliveSurvivor(victim) )
		ClearLedger(attacker);
	else
		RegisterVictim(attacker, victim, 0, GetClassIndex(attacker));
	g_bExternalSet[attacker] = true;
	return 0;
}

int Native_CountOnVictim(Handle plugin, int numParams)
{
	int victim = GetNativeCell(1);
	int mask = GetNativeCell(2);
	if( victim < 1 || victim > MaxClients )
		return ThrowNativeError(SP_ERROR_NATIVE, "Invalid victim index (%d)", victim);
	return CountOnVictim(victim, 0, mask == -1 ? GetCountedMask() : mask);
}

int Native_SetSharedCap(Handle plugin, int numParams)
{
	int mask = GetNativeCell(1);
	int cap = GetNativeCell(2);
	if( mask <= 0 || cap <= 0 )
	{
		mask = 0;
		cap = 0;
	}
	g_iSharedMask = mask;
	g_iSharedCap = cap;
	return 0;
}

int Native_GetSharedCap(Handle plugin, int numParams)
{
	SetNativeCellRef(1, g_iSharedMask);
	return g_iSharedCap;
}

int Native_SetClientCap(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	int cap = GetNativeCell(2);
	if( client < 1 || client > MaxClients )
		return ThrowNativeError(SP_ERROR_NATIVE, "Invalid client index (%d)", client);
	g_iClientCap[client] = cap > 0 ? cap : 0;
	return 0;
}

int Native_GetClientCap(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	if( client < 1 || client > MaxClients )
		return ThrowNativeError(SP_ERROR_NATIVE, "Invalid client index (%d)", client);
	return g_iClientCap[client];
}

any Native_GetRule(Handle plugin, int numParams)
{
	int cls = ZombieClassToIndex(GetNativeCell(1));
	if( cls < 0 )
		return -1;

	switch( GetNativeCell(2) )
	{
		case AnneTargetRule_Pinned:		return g_Rule[cls].pinned;
		case AnneTargetRule_Incap:		return g_Rule[cls].incap;
		case AnneTargetRule_Safe:		return g_Rule[cls].safe;
	}
	return -1;
}

// ---------- 旧 API 兼容层 ----------
any Legacy_GetValue(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	if( client < 1 || client > MaxClients )
		return -1;

	switch( view_as<VALUE_OPTION_INDEX>(GetNativeCell(2)) )
	{
		case VALUE_INDEX_VICTIM:	return g_iVictim[client];
		case VALUE_INDEX_SWITCH:	return g_fSwitchAt[client];
		case VALUE_INDEX_ATTACK:	return g_fLastAttack[client];
		case VALUE_INDEX_ATTACKER:	return g_iLastAttacker[client];
		case VALUE_INDEX_ORDER:		return g_iVictimOrder[client];
		case VALUE_INDEX_TOTAL:		return CountOnVictim(client, 0, GetCountedMask());
	}
	return -1;
}

any Legacy_GetOption(Handle plugin, int numParams)
{
	int cls = GetNativeCell(1);
	if( cls < 0 || cls >= CLASS_COUNT )
		return -1;

	switch( view_as<TARGET_OPTION_INDEX>(GetNativeCell(2)) )
	{
		case INDEX_PINNED:			return g_Rule[cls].pinned;
		case INDEX_INCAP:			return g_Rule[cls].incap;
		case INDEX_VOMS:			return 0;
		case INDEX_VOMS2:			return g_Rule[cls].voms2;
		case INDEX_RANGE:			return 0.0;
		case INDEX_DIST:			return g_Rule[cls].dist;
		case INDEX_WAIT:			return g_Rule[cls].wait;
		case INDEX_LAST:			return g_Rule[cls].last;
		case INDEX_TIME:			return g_Rule[cls].time;
		case INDEX_SAFE:			return g_Rule[cls].safe;
		case INDEX_TARGETED:		return g_Rule[cls].targeted;
		case INDEX_TARGETED_MASK:	return g_Rule[cls].targetedMask;
	}
	return -1;
}

int Legacy_SetOption(Handle plugin, int numParams)
{
	int cls = GetNativeCell(1);
	if( cls < 0 || cls >= CLASS_COUNT )
		return 0;

	any value = GetNativeCell(3);
	switch( view_as<TARGET_OPTION_INDEX>(GetNativeCell(2)) )
	{
		case INDEX_PINNED:			g_Rule[cls].pinned = value;
		case INDEX_INCAP:			g_Rule[cls].incap = value;
		case INDEX_VOMS2:			g_Rule[cls].voms2 = value;
		case INDEX_DIST:			g_Rule[cls].dist = value;
		case INDEX_WAIT:			g_Rule[cls].wait = value;
		case INDEX_LAST:			{ g_Rule[cls].last = value; UpdateHurtHook(); }
		case INDEX_TIME:			g_Rule[cls].time = value;
		case INDEX_SAFE:			g_Rule[cls].safe = value;
		case INDEX_TARGETED:		g_Rule[cls].targeted = value;
		case INDEX_TARGETED_MASK:	g_Rule[cls].targetedMask = value;
	}
	return 0;
}

// ====================================================================================================
//					STATUS
// ====================================================================================================
Action CmdStatus(int client, int args)
{
	int countedMask = GetCountedMask();
	PrintReply(client, "[TargetOverride] shared cap=%d mask=%d counted mask=%d nav_field=%d ext=%d hits=%d fallback=%d",
		g_iSharedCap, g_iSharedMask, countedMask,
		g_bNavFieldEnabled ? 1 : 0, g_bNavFieldAvailable ? 1 : 0,
		g_iNavFieldHits, g_iNavFieldFallbacks);

	for( int i = 1; i <= MaxClients; i++ )
	{
		if( IsAliveSurvivor(i) )
			PrintReply(client, "  survivor %N: targeted=%d client cap=%d", i, CountOnVictim(i, 0, countedMask), g_iClientCap[i]);
	}

	for( int i = 1; i <= MaxClients; i++ )
	{
		if( GetClassIndex(i) < 0 )
			continue;
		int victim = g_iVictim[i];
		if( victim > 0 && victim <= MaxClients && IsClientInGame(victim) )
			PrintReply(client, "  SI %N (class %d): victim=%N order=%d", i, GetEntProp(i, Prop_Send, "m_zombieClass"), victim, g_iVictimOrder[i]);
		else
			PrintReply(client, "  SI %N (class %d): victim=none", i, GetEntProp(i, Prop_Send, "m_zombieClass"));
	}
	return Plugin_Handled;
}

// 管理命令只输出到控制台，不进聊天框
void PrintReply(int client, const char[] format, any ...)
{
	char buffer[256];
	VFormat(buffer, sizeof(buffer), format, 3);
	if( client > 0 && IsClientInGame(client) )
		PrintToConsole(client, "%s", buffer);
	else
		PrintToServer("%s", buffer);
}

// ====================================================================================================
//					STOCKS
// ====================================================================================================
bool IsAliveSurvivor(int client)
{
	return client >= 1 && client <= MaxClients && IsClientInGame(client) && GetClientTeam(client) == TEAM_SURVIVOR && IsPlayerAlive(client);
}

bool IsIncapped(int client)
{
	return GetEntProp(client, Prop_Send, "m_isIncapacitated", 1) == 1;
}

bool IsLedged(int client)
{
	return GetEntProp(client, Prop_Send, "m_isHangingFromLedge", 1) == 1;
}

bool IsBiled(int client)
{
	return GetEntPropFloat(client, Prop_Send, "m_itTimer", 1) > GetGameTime();
}

bool IsInSaferoom(int client)
{
	return L4D_IsInFirstCheckpoint(client) || L4D_IsInLastCheckpoint(client);
}

bool IsPinnedByMask(int client, int mask)
{
	if( (mask & PIN_SMOKER) && GetEntPropEnt(client, Prop_Send, "m_tongueOwner") > 0 )
		return true;
	if( (mask & PIN_HUNTER) && GetEntPropEnt(client, Prop_Send, "m_pounceAttacker") > 0 )
		return true;
	if( (mask & PIN_JOCKEY) && GetEntPropEnt(client, Prop_Send, "m_jockeyAttacker") > 0 )
		return true;
	if( (mask & PIN_CHARGER) && (GetEntPropEnt(client, Prop_Send, "m_carryAttacker") > 0 || GetEntPropEnt(client, Prop_Send, "m_pummelAttacker") > 0) )
		return true;
	return false;
}

float DistanceBetween(int a, int b)
{
	float va[3], vb[3];
	GetClientAbsOrigin(a, va);
	GetClientAbsOrigin(b, vb);
	return GetVectorDistance(va, vb);
}

float TargetDistanceBetween(int attacker, int victim)
{
	if( UseNavField() )
	{
		float navDist;
		if( AnneSpawn_GetNavDistToSurvivor(attacker, victim, navDist) )
		{
			g_iNavFieldHits++;
			return navDist;
		}
		g_iNavFieldFallbacks++;
	}
	return DistanceBetween(attacker, victim);
}

// 游戏 zombieClass（1..6，8=Tank）-> 规则下标
int ZombieClassToIndex(int zc)
{
	if( zc == ZC_TANK ) return 0;
	if( zc >= 1 && zc <= 6 ) return zc;
	return -1;
}

// 存活特感 -> 规则下标，其它返回 -1
int GetClassIndex(int client)
{
	if( client < 1 || client > MaxClients || !IsClientInGame(client) || GetClientTeam(client) != TEAM_INFECTED || !IsPlayerAlive(client) )
		return -1;
	return ZombieClassToIndex(GetEntProp(client, Prop_Send, "m_zombieClass"));
}

// 规则下标 -> 职业掩码（1=Smoker ... 32=Charger，64=Tank）
int ClassBit(int cls)
{
	if( cls == 0 ) return 64;
	if( cls >= 1 && cls <= 6 ) return 1 << (cls - 1);
	return 0;
}
