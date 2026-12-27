#if defined _l4d_stats_persistence_included
	#endinput
#endif
#define _l4d_stats_persistence_included

// 数据库连接、玩家/地图持久化、基础查询和相关计分定时器。

// Make connection to database.

// allowBlock=false 用在游戏过程中的按需重连：共享连接未就绪时不在主线程阻塞。
bool:ConnectDB(bool:allowBlock=true)
{
	if (db != INVALID_HANDLE)
		return true;

	if (!SQL_CheckConfig(DB_CONF_NAME))
	{
		LogError("Databases.cfg missing '%s' entry!", DB_CONF_NAME);
		return false;
	}

	new String:Error[256];
	db = AnneDB_ConnectSyncCompat(DB_CONF_NAME, Error, sizeof(Error), AnneDBLane_Shared, allowBlock);

	if (db == INVALID_HANDLE)
	{
		LogError("Failed to connect to database: %s", Error);
		return false;
	}

	// 共享连接的字符集由 anne_db 统一设置；自己的连接用 SetCharset，自动重连后依然有效。
	if (!AnneDB_SetCharsetIfOwned(db, "utf8mb4"))
	{
		if (SQL_GetError(db, Error, sizeof(Error)))
			LogError("Failed to update encoding to utf8mb4: %s", Error);
		else
			LogError("Failed to update encoding to utf8mb4: unknown");

		CloseHandle(db);
		db = INVALID_HANDLE;
		return false;
	}

	g_bPlayerServerNameColumnReady = EnsurePlayerServerNameColumn();
	g_bMapRecordsTablesReady = MapRecords_CheckSchema();
	g_bQuarterRankTableReady = false;
	QuarterRank_EnsureCurrentQuarter();

	// 大部分表结构由外部 SQL 管理；季度表保留一次兼容迁移，避免旧主键继续覆盖历史季度。
	return true;
}

bool:EnsurePlayerServerNameColumn()
{
	decl String:query[512], String:Error[256];
	Format(query, sizeof(query), "SHOW COLUMNS FROM `%splayers` LIKE 'lastservername'", DbPrefix);

	new Handle:hndl = AnneDB_LockedQuery(db, query, Error, sizeof(Error));
	if (hndl == INVALID_HANDLE)
	{
		LogError("EnsurePlayerServerNameColumn failed to inspect players table: %s", Error);
		return false;
	}

	new bool:Exists = SQL_GetRowCount(hndl) > 0;
	CloseHandle(hndl);
	if (Exists)
		return true;

	Format(query, sizeof(query), "ALTER TABLE `%splayers` ADD COLUMN `lastservername` VARCHAR(128) CHARACTER SET utf8mb4 NOT NULL DEFAULT '' AFTER `ip`", DbPrefix);
	if (!AnneDB_LockedFastQuery(db, query, Error, sizeof(Error)))
	{
		LogError("EnsurePlayerServerNameColumn failed to add lastservername: %s", Error);
		return false;
	}

	LogMessage("[l4d_stats] players.lastservername column created.");
	return true;
}

// 检测是否为连接丢失错误
bool:IsDBConnectionLostError(const String:error[])
{
	return (StrContains(error, "Lost connection", false) != -1
		|| StrContains(error, "server has gone away", false) != -1);
}

public Action:timer_ProtectedFriendly(Handle:timer, any:data)
{
	new Handle:Pack = data;
	ResetPack(Pack);
	new TimerUserID = ReadPackCell(Pack);
	new TimerRoundToken = ReadPackCell(Pack);
	new client = GetClientOfUserId(TimerUserID);

	if (client <= 0 || client > MaxClients)
	{
		return Plugin_Stop;
	}

	if (TimerProtectedFriendly[client] != timer)
	{
		return Plugin_Stop;
	}

	TimerProtectedFriendly[client] = INVALID_HANDLE;

	if (TimerRoundToken != ProtectedFriendlyRoundToken || StatsDisabled() || CampaignOver || !Stats_IsRpgRoundValid() || !Stats_IsSurvivorHuman(client))
	{
		ProtectedFriendlyCounter[client] = 0;
		return Plugin_Stop;
	}

	new ProtectedFriendlies = ProtectedFriendlyCounter[client];
	ProtectedFriendlyCounter[client] = 0;

	if (ProtectedFriendlies <= 0)
	{
		return Plugin_Stop;
	}

	new Score = ModifyScoreDifficulty(GetConVarInt(cvar_Protect), 2, 3, TEAM_SURVIVORS);
	Score = NewPlayerBonus_ApplyScoreMultiplier(client, Score);
	decl String:UserName[MAX_LINE_WIDTH];
	GetClientName(client, UserName, sizeof(UserName));

	decl String:ExtraSet[128];
	Format(ExtraSet, sizeof(ExtraSet), ", award_protect = award_protect + %i", ProtectedFriendlies);
	Stats_ApplyClientScore(client, Score, "protect_teammate", "base=l4d_stats_protect,difficulty,newbie_multiplier", ExtraSet, true, TEAM_SURVIVORS);
	QuarterRank_RecordField(client, "award_protect", ProtectedFriendlies);

	if (Score > 0)
	{
		new Mode = GetConVarInt(cvar_AnnounceMode);

		if (Mode == 1 || Mode == 2)
			StatsPrintToChat(client, "L4DStats_ProtectedTeammateSelf", Score);
		else if (Mode == 3)
			StatsPrintToChatAll("L4DStats_ProtectedTeammateAll", UserName, Score);
	}
}
// Team infected damage score

public Action:timer_InfectedDamageCheck(Handle:timer, any:userid)
{
	new data;
	if (!Stats_ResolveHumanQueryUserId(userid, data))
		return;

	TimerInfectedDamageCheck[data] = INVALID_HANDLE;

	if (data == 0 || IsClientBot(data))
		return;

	new InfectedDamage = GetConVarInt(cvar_InfectedDamage);

	new Score = 0;
	new DamageCounter = 0;

	if (InfectedDamage > 1)
	{
		if (InfectedDamageCounter[data] < InfectedDamage)
			return;

		new TotalDamage = InfectedDamageCounter[data];

		while (TotalDamage >= InfectedDamage)
		{
			DamageCounter += InfectedDamage;
			TotalDamage -= InfectedDamage;
			Score++;
		}
	}
	else
	{
		DamageCounter = InfectedDamageCounter[data];
		Score = InfectedDamageCounter[data];
	}

	Score = ModifyScoreDifficultyFloat(Score, 0.75, 0.5, TEAM_INFECTED);

	if (Score > 0)
	{
		InfectedDamageCounter[data] -= DamageCounter;

		new Mode = GetConVarInt(cvar_AnnounceMode);

			Stats_ApplyClientScore(data, Score, "infected_damage", "base=damage/l4d_stats_infected_damage,difficulty", "", false, TEAM_INFECTED);

		decl String:MapPoints[32];
		Stats_GetMapPointsFieldForTeam(TEAM_INFECTED, MapPoints, sizeof(MapPoints));
		UpdateMapStat(MapPoints, Score);

		if (Mode == 1 || Mode == 2)
		{
			if (InfectedDamage > 1)
				StatsPrintToChat(data, "L4DStats_InfectedDamageRewardSelf", DamageCounter, Score);
		}
		else if (Mode == 3)
		{
			decl String:Name[MAX_LINE_WIDTH];
			GetClientName(data, Name, sizeof(Name));
			if (InfectedDamage > 1)
				StatsPrintToChatAll("L4DStats_InfectedDamageRewardAll", Name, DamageCounter, Score);
		}
	}
}

// Get Boomer points

GetBoomerPoints(VictimCount)
{
	if (VictimCount <= 0)
		return 0;

	return GetConVarInt(cvar_BoomerSuccess) * VictimCount;
}

// Calculate Boomer vomit hits and check Boomer Perfect Blindness award

public Action:timer_BoomerBlindnessCheck(Handle:timer, any:userid)
{
	new data;
	if (!Stats_ResolveHumanQueryUserId(userid, data))
		return;

	TimerBoomerPerfectCheck[data] = INVALID_HANDLE;

	if (data > 0 && !IsClientBot(data) && IsClientInGame(data) && GetClientTeam(data) == TEAM_INFECTED && BoomerHitCounter[data] > 0)
	{
		new HitCounter = BoomerHitCounter[data];
		BoomerHitCounter[data] = 0;
		new OriginalHitCounter = HitCounter;
		new BoomerPerfectHits = GetConVarInt(cvar_BoomerPerfectHits);
		new BoomerPerfectSuccess = GetConVarInt(cvar_BoomerPerfectSuccess);
		new Score = 0;
		new AwardCounter = 0;

		//PrintToConsole(0, "timer_BoomerBlindnessCheck -> HitCounter = %i / BoomerPerfectHits = %i", HitCounter, BoomerPerfectHits);

		while (HitCounter >= BoomerPerfectHits)
		{
			HitCounter -= BoomerPerfectHits;
			Score += BoomerPerfectSuccess;
			AwardCounter++;
			//PrintToConsole(0, "timer_BoomerBlindnessCheck -> Score = %i", Score);
		}

		Score += GetBoomerPoints(HitCounter);
		//PrintToConsole(0, "timer_BoomerBlindnessCheck -> Total Score = %i", Score);
		Score = ModifyScoreDifficultyFloat(Score, 0.75, 0.5, TEAM_INFECTED);

			decl String:ExtraSet[256];
			Format(ExtraSet, sizeof(ExtraSet), ", award_perfect_blindness = award_perfect_blindness + %i, infected_boomer_blinded = infected_boomer_blinded + %i, infected_boomer_vomits = infected_boomer_vomits + %i", AwardCounter, OriginalHitCounter, (BoomerVomitUpdated[data] ? 0 : 1));
			Stats_ApplyClientScore(data, Score, "boomer_blindness", "base=l4d_stats_boomersuccess_or_perfect,difficulty,blind_count", ExtraSet, false, TEAM_INFECTED);

		if (!BoomerVomitUpdated[data])
			UpdateMapStat("infected_boomer_vomits", 1);
		UpdateMapStat("infected_boomer_blinded", HitCounter);

		BoomerVomitUpdated[data] = false;

		if (Score > 0)
		{
			decl String:MapPoints[32];
			Stats_GetMapPointsFieldForTeam(TEAM_INFECTED, MapPoints, sizeof(MapPoints));
			UpdateMapStat(MapPoints, Score);

			new Mode = GetConVarInt(cvar_AnnounceMode);

			if (Mode == 1 || Mode == 2)
			{
				if (AwardCounter > 0)
					StatsPrintToChat(data, "L4DStats_PerfectBoomSelf", Score);
				else
					StatsPrintToChat(data, "L4DStats_GenericPointsSelf", Score);
			}
			else if (Mode == 3)
			{
				decl String:Name[MAX_LINE_WIDTH];
				GetClientName(data, Name, sizeof(Name));
				if (AwardCounter > 0)
					StatsPrintToChatAll("L4DStats_PerfectBoomAll", Name, Score);
				else
					StatsPrintToChatAll("L4DStats_GenericPointsAll", Name, Score);
			}
		}

		if (AwardCounter > 0 && EnableSounds_Boomer_Vomit && GetConVarBool(cvar_SoundsEnabled))
			EmitSoundToAll(StatsSound_Boomer_Vomit);
	}
}


// Perform player init.

public Action:InitPlayers(Handle:timer)
{
	if (db == INVALID_HANDLE)
		return;

	decl String:query[64];
	Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers", DbPrefix);
	SQL_TQuery(db, GetRankTotal, query);

	new maxplayers = MaxClients;

	for (new i = 1; i <= maxplayers; i++)
	{
		if (IsClientConnected(i) && IsClientInGame(i) && !IsClientBot(i))
		{
			CheckPlayerDB(i);

			QueryClientPoints(i);
			QuarterRank_QueryClient(i);

			TimerPoints[i] = 0;
			TimerKills[i] = 0;
		}
	}
}

QueryClientPoints(Client, SQLTCallback:callback=INVALID_FUNCTION)
{
	decl String:SteamID[MAX_LINE_WIDTH];

	GetClientRankAuthString(Client, SteamID, sizeof(SteamID));
	QueryClientPointsSteamID(Client, SteamID, callback);
}

QueryClientPointsSteamID(Client, const String:SteamID[], SQLTCallback:callback=INVALID_FUNCTION)
{
	if (callback == INVALID_FUNCTION)
		callback = GetClientPoints;

	decl String:query[512];

	Format(query, sizeof(query), "SELECT %s FROM %splayers WHERE steamid = '%s'", DB_PLAYERS_TOTALPOINTS, DbPrefix, SteamID);

	SQL_TQuery(db, callback, query, GetClientUserId(Client));
}

QueryClientPointsDP(Handle:dp, SQLTCallback:callback)
{
	decl String:query[1024], String:SteamID[MAX_LINE_WIDTH];
	new client;

	if (!Stats_ResolvePackedQueryClient(dp, client))
		return;

	ResetPack(dp);
	ReadPackCell(dp);
	ReadPackString(dp, SteamID, sizeof(SteamID));

	Format(query, sizeof(query), "SELECT %s FROM %splayers WHERE steamid = '%s'", DB_PLAYERS_TOTALPOINTS, DbPrefix, SteamID);

	SQL_TQuery(db, callback, query, dp);
}

QueryClientRank(Client, SQLTCallback:callback=INVALID_FUNCTION)
{
	if (callback == INVALID_FUNCTION)
		callback = GetClientRank;

	decl String:query[256];

	Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE %s >= %i", DbPrefix, DB_PLAYERS_TOTALPOINTS, ClientPoints[Client]);

	SQL_TQuery(db, callback, query, GetClientUserId(Client));
}

QueryClientRankDP(Handle:dp, SQLTCallback:callback)
{
	decl String:query[256];
	new Client;

	if (!Stats_ResolvePackedQueryClient(dp, Client))
		return;

	Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE %s >= %i", DbPrefix, DB_PLAYERS_TOTALPOINTS, ClientPoints[Client]);

	SQL_TQuery(db, callback, query, dp);
}

QueryClientGameModeRankDP(Handle:dp, SQLTCallback:callback)
{
	new Client;
	if (!Stats_ResolvePackedQueryClient(dp, Client))
		return;

	decl String:query[1024];
	if (InvalidGameMode())
	{
		Format(query, sizeof(query), "SELECT 0");
	}
	else
	{
		switch (Stats_GetCurrentStatsGamemodeID())
		{
			case GAMEMODE_VERSUS:
			{
				Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_versus > 0 AND points_survivors + points_infected >= %i", DbPrefix, ClientGameModePoints[Client][GAMEMODE_VERSUS]);
			}
			case GAMEMODE_REALISM:
			{
				Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_realism > 0 AND points_realism >= %i", DbPrefix, ClientGameModePoints[Client][GAMEMODE_REALISM]);
			}
			case GAMEMODE_SURVIVAL:
			{
				Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_survival > 0 AND points_survival >= %i", DbPrefix, ClientGameModePoints[Client][GAMEMODE_SURVIVAL]);
			}
			case GAMEMODE_SCAVENGE:
			{
				Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_scavenge > 0 AND points_scavenge_survivors + points_scavenge_infected >= %i", DbPrefix, ClientGameModePoints[Client][GAMEMODE_SCAVENGE]);
			}
			case GAMEMODE_REALISMVERSUS:
			{
				Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_realismversus > 0 AND points_realism_survivors + points_realism_infected >= %i", DbPrefix, ClientGameModePoints[Client][GAMEMODE_REALISMVERSUS]);
			}
			case GAMEMODE_OTHERMUTATIONS:
			{
				Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_mutations > 0 AND points_mutations >= %i", DbPrefix, ClientGameModePoints[Client][GAMEMODE_OTHERMUTATIONS]);
			}
			default:
			{
				Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime > 0 AND points >= %i", DbPrefix, ClientGameModePoints[Client][GAMEMODE_COOP]);
			}
		}
	}

	SQL_TQuery(db, callback, query, dp);
}
/*
QueryClientGameModePoints(Client, SQLTCallback:callback=INVALID_FUNCTION)
{
	decl String:SteamID[MAX_LINE_WIDTH];

	GetClientRankAuthString(Client, SteamID, sizeof(SteamID));
	QueryClientGameModePointsStmID(Client, SteamID, callback);
}

QueryClientGameModePointsStmID(Client, const String:SteamID[], SQLTCallback:callback=INVALID_FUNCTION)
{
	if (cbGetRankTotal == INVALID_HANDLE)
		callback = GetClientGameModePoints;

	decl String:query[1024];

	Format(query, sizeof(query), "SELECT points, points_survivors + points_infected, points_realism, points_survival, points_scavenge_survivors + points_scavenge_infected + points_realism_survivors + points_realism_infected, points_mutations FROM %splayers WHERE steamid = '%s'", DbPrefix, SteamID);

	SQL_TQuery(db, callback, query, Client);
}
*/
QueryClientGameModePointsDP(Handle:dp, SQLTCallback:callback)
{
	decl String:query[1024], String:SteamID[MAX_LINE_WIDTH];
	new client;

	if (!Stats_ResolvePackedQueryClient(dp, client))
		return;

	ResetPack(dp);
	ReadPackCell(dp);
	ReadPackString(dp, SteamID, sizeof(SteamID));

	Format(query, sizeof(query), "SELECT points, points_survivors + points_infected, points_realism, points_survival, points_scavenge_survivors + points_scavenge_infected, points_realism_survivors + points_realism_infected, points_mutations FROM %splayers WHERE steamid = '%s'", DbPrefix, SteamID);

	SQL_TQuery(db, callback, query, dp);
}
/*
QueryRanks()
{
	QueryRank_1();
	QueryRank_2();
}
*/
QueryRank_1(Handle:dp=INVALID_HANDLE, SQLTCallback:callback=INVALID_FUNCTION)
{
	if (callback == INVALID_FUNCTION)
		callback = GetRankTotal;

	decl String:query[1024];

	Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers", DbPrefix);

	SQL_TQuery(db, callback, query, dp);
}

QueryRank_2(Handle:dp=INVALID_HANDLE, SQLTCallback:callback=INVALID_FUNCTION)
{
	if (callback == INVALID_FUNCTION)
		callback = GetGameModeRankTotal;

	decl String:query[1024];

	switch (Stats_GetCurrentStatsGamemodeID())
	{
		case GAMEMODE_VERSUS:
		{
			Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_versus > 0", DbPrefix);
		}
		case GAMEMODE_REALISM:
		{
			Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_realism > 0", DbPrefix);
		}
		case GAMEMODE_SURVIVAL:
		{
			Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_survival > 0", DbPrefix);
		}
		case GAMEMODE_SCAVENGE:
		{
			Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_scavenge > 0", DbPrefix);
		}
		case GAMEMODE_REALISMVERSUS:
		{
			Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_realismversus > 0", DbPrefix);
		}
		case GAMEMODE_OTHERMUTATIONS:
		{
			Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime_mutations > 0", DbPrefix);
		}
		default:
		{
			Format(query, sizeof(query), "SELECT COUNT(*) FROM %splayers WHERE playtime > 0", DbPrefix);
		}
	}

	SQL_TQuery(db, callback, query, dp);
}

QueryClientStats(Client, CallingMethod=CM_UNKNOWN)
{
	decl String:SteamID[MAX_LINE_WIDTH];

	GetClientRankAuthString(Client, SteamID, sizeof(SteamID));
	QueryClientStatsSteamID(Client, SteamID, CallingMethod);
}

stock bool:Stats_ShouldUseReadOnlyRankDisplay(Client, const String:SteamID[], CallingMethod)
{
	if (CallingMethod != CM_RANK && CallingMethod != CM_TOP10)
		return false;

	if (!Stats_IsValidHumanClient(Client))
		return false;

	decl String:ClientID[MAX_LINE_WIDTH];
	GetClientRankAuthString(Client, ClientID, sizeof(ClientID));

	return !StrEqual(ClientID, SteamID, false);
}

stock Stats_BuildRankDisplayGameModeSQL(String:ModeRankSQL[], ModeRankMax, String:ModeTotalSQL[], ModeTotalMax)
{
	if (InvalidGameMode())
	{
		strcopy(ModeRankSQL, ModeRankMax, "0");
		strcopy(ModeTotalSQL, ModeTotalMax, "0");
		return;
	}

	decl String:OuterPoints[128], String:RankPoints[128], String:RankTimeWhere[64], String:TotalTimeWhere[64];
	switch (Stats_GetCurrentStatsGamemodeID())
	{
		case GAMEMODE_VERSUS:
		{
			strcopy(OuterPoints, sizeof(OuterPoints), "p.points_survivors + p.points_infected");
			strcopy(RankPoints, sizeof(RankPoints), "gm.points_survivors + gm.points_infected");
			strcopy(RankTimeWhere, sizeof(RankTimeWhere), "gm.playtime_versus > 0");
			strcopy(TotalTimeWhere, sizeof(TotalTimeWhere), "gm_total.playtime_versus > 0");
		}
		case GAMEMODE_REALISM:
		{
			strcopy(OuterPoints, sizeof(OuterPoints), "p.points_realism");
			strcopy(RankPoints, sizeof(RankPoints), "gm.points_realism");
			strcopy(RankTimeWhere, sizeof(RankTimeWhere), "gm.playtime_realism > 0");
			strcopy(TotalTimeWhere, sizeof(TotalTimeWhere), "gm_total.playtime_realism > 0");
		}
		case GAMEMODE_SURVIVAL:
		{
			strcopy(OuterPoints, sizeof(OuterPoints), "p.points_survival");
			strcopy(RankPoints, sizeof(RankPoints), "gm.points_survival");
			strcopy(RankTimeWhere, sizeof(RankTimeWhere), "gm.playtime_survival > 0");
			strcopy(TotalTimeWhere, sizeof(TotalTimeWhere), "gm_total.playtime_survival > 0");
		}
		case GAMEMODE_SCAVENGE:
		{
			strcopy(OuterPoints, sizeof(OuterPoints), "p.points_scavenge_survivors + p.points_scavenge_infected");
			strcopy(RankPoints, sizeof(RankPoints), "gm.points_scavenge_survivors + gm.points_scavenge_infected");
			strcopy(RankTimeWhere, sizeof(RankTimeWhere), "gm.playtime_scavenge > 0");
			strcopy(TotalTimeWhere, sizeof(TotalTimeWhere), "gm_total.playtime_scavenge > 0");
		}
		case GAMEMODE_REALISMVERSUS:
		{
			strcopy(OuterPoints, sizeof(OuterPoints), "p.points_realism_survivors + p.points_realism_infected");
			strcopy(RankPoints, sizeof(RankPoints), "gm.points_realism_survivors + gm.points_realism_infected");
			strcopy(RankTimeWhere, sizeof(RankTimeWhere), "gm.playtime_realismversus > 0");
			strcopy(TotalTimeWhere, sizeof(TotalTimeWhere), "gm_total.playtime_realismversus > 0");
		}
		case GAMEMODE_OTHERMUTATIONS:
		{
			strcopy(OuterPoints, sizeof(OuterPoints), "p.points_mutations");
			strcopy(RankPoints, sizeof(RankPoints), "gm.points_mutations");
			strcopy(RankTimeWhere, sizeof(RankTimeWhere), "gm.playtime_mutations > 0");
			strcopy(TotalTimeWhere, sizeof(TotalTimeWhere), "gm_total.playtime_mutations > 0");
		}
		default:
		{
			strcopy(OuterPoints, sizeof(OuterPoints), "p.points");
			strcopy(RankPoints, sizeof(RankPoints), "gm.points");
			strcopy(RankTimeWhere, sizeof(RankTimeWhere), "gm.playtime > 0");
			strcopy(TotalTimeWhere, sizeof(TotalTimeWhere), "gm_total.playtime > 0");
		}
	}

	Format(ModeRankSQL, ModeRankMax, "(SELECT COUNT(*) FROM %splayers AS gm WHERE %s AND (%s) >= (%s))", DbPrefix, RankTimeWhere, RankPoints, OuterPoints);
	Format(ModeTotalSQL, ModeTotalMax, "(SELECT COUNT(*) FROM %splayers AS gm_total WHERE %s)", DbPrefix, TotalTimeWhere);
}

stock Stats_BuildRankDisplayQuarterSQL(String:QuarterJoinSQL[], QuarterJoinMax, String:QuarterFieldsSQL[], QuarterFieldsMax)
{
	QuarterRank_EnsureCurrentQuarter();

	if (!QuarterRank_Enabled())
	{
		QuarterJoinSQL[0] = '\0';
		strcopy(QuarterFieldsSQL, QuarterFieldsMax, "0, 0, 0, 0");
		return;
	}

	Format(QuarterJoinSQL, QuarterJoinMax, "LEFT JOIN `%sscore_quarter` AS q ON q.steamid = p.steamid AND q.quarter_key = %i", DbPrefix, g_iQuarterRankKey);
	Format(QuarterFieldsSQL, QuarterFieldsMax, "IFNULL(q.points, 0), IFNULL(q.playtime, 0), CASE WHEN IFNULL(q.points, 0) <= 0 THEN 0 ELSE (SELECT COUNT(*) FROM `%sscore_quarter` AS qr WHERE qr.quarter_key = %i AND qr.points >= q.points AND qr.points > 0) END, (SELECT COUNT(*) FROM `%sscore_quarter` AS qt WHERE qt.quarter_key = %i AND qt.points > 0)", DbPrefix, g_iQuarterRankKey, DbPrefix, g_iQuarterRankKey);
}

QueryReadOnlyRankDisplaySteamID(Client, const String:SteamID[])
{
	decl String:EscSteamID[MAX_LINE_WIDTH * 2 + 1];
	SQL_EscapeString(db, SteamID, EscSteamID, sizeof(EscSteamID));

	decl String:ModeRankSQL[512], String:ModeTotalSQL[256];
	Stats_BuildRankDisplayGameModeSQL(ModeRankSQL, sizeof(ModeRankSQL), ModeTotalSQL, sizeof(ModeTotalSQL));

	decl String:QuarterJoinSQL[256], String:QuarterFieldsSQL[1024];
	Stats_BuildRankDisplayQuarterSQL(QuarterJoinSQL, sizeof(QuarterJoinSQL), QuarterFieldsSQL, sizeof(QuarterFieldsSQL));

	decl String:query[4096];
	Format(query, sizeof(query), "SELECT p.name, p.%s, p.%s, p.kills, p.versus_kills_survivors + p.scavenge_kills_survivors + p.realism_kills_survivors + p.mutations_kills_survivors, p.headshots, (SELECT COUNT(*) FROM %splayers AS rp WHERE rp.%s >= p.%s), (SELECT COUNT(*) FROM %splayers), %s, %s, %s FROM %splayers AS p %s WHERE p.steamid = '%s'", DB_PLAYERS_TOTALPLAYTIME, DB_PLAYERS_TOTALPOINTS, DbPrefix, DB_PLAYERS_TOTALPOINTS, DB_PLAYERS_TOTALPOINTS, DbPrefix, ModeRankSQL, ModeTotalSQL, QuarterFieldsSQL, DbPrefix, QuarterJoinSQL, EscSteamID);
	SQL_TQuery(db, DisplayRankSnapshot, query, GetClientUserId(Client));
}

QueryClientStatsSteamID(Client, const String:SteamID[], CallingMethod=CM_UNKNOWN)
{
	if (Stats_ShouldUseReadOnlyRankDisplay(Client, SteamID, CallingMethod))
	{
		QueryReadOnlyRankDisplaySteamID(Client, SteamID);
		return;
	}

	new Handle:dp = CreateDataPack();

	WritePackCell(dp, GetClientUserId(Client));
	WritePackString(dp, SteamID);
	WritePackCell(dp, CallingMethod);

	QueryClientStatsDP(dp);
}

QueryClientStatsDP(Handle:dp)
{
	QueryClientGameModePointsDP(dp, QueryClientStatsDP_1);
}

public QueryClientStatsDP_1(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	new client;
	if (!Stats_BeginPackedClientQuery(dp, client, hndl, error, "QueryClientStatsDP_1"))
		return;

	GetClientGameModePoints(owner, hndl, error, GetClientUserId(client));

	QueryClientPointsDP(dp, QueryClientStatsDP_2);
}

public QueryClientStatsDP_2(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	new client;
	if (!Stats_BeginPackedClientQuery(dp, client, hndl, error, "QueryClientStatsDP_2"))
		return;

	GetClientPoints(owner, hndl, error, GetClientUserId(client));

	QueryClientGameModeRankDP(dp, QueryClientStatsDP_3);
}

public QueryClientStatsDP_3(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	new client;
	if (!Stats_BeginPackedClientQuery(dp, client, hndl, error, "QueryClientStatsDP_3"))
		return;

	GetClientGameModeRank(owner, hndl, error, GetClientUserId(client));

	QueryClientRankDP(dp, QueryClientStatsDP_4);
}

public QueryClientStatsDP_4(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	new client;
	if (!Stats_BeginPackedClientQuery(dp, client, hndl, error, "QueryClientStatsDP_4"))
		return;

	GetClientRank(owner, hndl, error, GetClientUserId(client));

	QueryRank_1(dp, QueryClientStatsDP_5);
}

public QueryClientStatsDP_5(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	new client;
	if (!Stats_BeginPackedClientQuery(dp, client, hndl, error, "QueryClientStatsDP_5"))
		return;

	GetRankTotal(owner, hndl, error, GetClientUserId(client));

	QueryRank_2(dp, QueryClientStatsDP_6);
}

public QueryClientStatsDP_6(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	new client;
	if (!Stats_BeginPackedClientQuery(dp, client, hndl, error, "QueryClientStatsDP_6"))
		return;

	GetGameModeRankTotal(owner, hndl, error, GetClientUserId(client));

	QuarterRank_QueryClientPointsDP(dp, QueryClientStatsDP_7);
}

public QueryClientStatsDP_7(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	new client;
	if (!Stats_BeginPackedClientQuery(dp, client, hndl, error, "QueryClientStatsDP_7"))
		return;

	QuarterRank_GetClientPoints(owner, hndl, error, GetClientUserId(client));

	QuarterRank_QueryClientRankDP(dp, QueryClientStatsDP_8);
}

public QueryClientStatsDP_8(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	new client;
	if (!Stats_BeginPackedClientQuery(dp, client, hndl, error, "QueryClientStatsDP_8"))
		return;

	QuarterRank_GetClientRank(owner, hndl, error, GetClientUserId(client));

	QuarterRank_QueryTotalDP(dp, QueryClientStatsDP_9);
}

public QueryClientStatsDP_9(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	if (hndl == INVALID_HANDLE)
	{
		Stats_CloseQueryData(dp);
		LogError("QueryClientStatsDP_9 Query failed: %s", error);
		return;
	}

	if (dp == INVALID_HANDLE)
		return;

	decl String:SteamID[MAX_LINE_WIDTH];

	ResetPack(dp);

	new userid = ReadPackCell(dp);
	ReadPackString(dp, SteamID, sizeof(SteamID));
	new CallingMethod = ReadPackCell(dp);

	CloseHandle(dp);
	dp = INVALID_HANDLE;

	new Client;
	if (!Stats_ResolveHumanQueryUserId(userid, Client))
		return;

	QuarterRank_GetTotal(owner, hndl, error, GetClientUserId(Client));

	// Callback
	if (CallingMethod == CM_RANK)
	{
		QueryClientStatsDP_Rank(Client, SteamID);
	}
	else if (CallingMethod == CM_TOP10)
	{
		QueryClientStatsDP_Top10(Client, SteamID);
	}
	else if (CallingMethod == CM_NEXTRANK)
	{
		QueryClientStatsDP_NextRank(Client, SteamID);
	}
	else if (CallingMethod == CM_NEXTRANKFULL)
	{
		QueryClientStatsDP_NextRankFull(Client, SteamID);
	}
	else if (CallingMethod == CM_PLAYERJOINED)
	{
		QueryClientStatsDP_PlayerJoined(Client, SteamID);
	}
}

QueryClientStatsDP_Rank(Client, const String:SteamID[])
{
	decl String:query[1024];
	Format(query, sizeof(query), "SELECT name, %s, %s, kills, versus_kills_survivors + scavenge_kills_survivors + realism_kills_survivors + mutations_kills_survivors, headshots FROM %splayers WHERE steamid = '%s'", DB_PLAYERS_TOTALPLAYTIME, DB_PLAYERS_TOTALPOINTS, DbPrefix, SteamID);
	SQL_TQuery(db, DisplayRank, query, GetClientUserId(Client));
}

QueryClientStatsDP_Top10(Client, const String:SteamID[])
{
	decl String:query[1024];
	Format(query, sizeof(query), "SELECT name, %s, %s, kills, versus_kills_survivors + scavenge_kills_survivors + realism_kills_survivors + mutations_kills_survivors, headshots FROM %splayers WHERE steamid = '%s'", DB_PLAYERS_TOTALPLAYTIME, DB_PLAYERS_TOTALPOINTS, DbPrefix, SteamID);
	SQL_TQuery(db, DisplayRank, query, GetClientUserId(Client));
}

QueryClientStatsDP_NextRank(Client, const String:SteamID[])
{
	decl String:query[1024];
	Format(query, sizeof(query), "SELECT (%s + 1) - %i FROM %splayers WHERE (%s) >= %i AND steamid <> '%s' ORDER BY (%s) ASC LIMIT 1", DB_PLAYERS_TOTALPOINTS, ClientPoints[Client], DbPrefix, DB_PLAYERS_TOTALPOINTS, ClientPoints[Client], SteamID, DB_PLAYERS_TOTALPOINTS);
	SQL_TQuery(db, DisplayClientNextRank, query, GetClientUserId(Client));

	if (TimerRankChangeCheck[Client] != INVALID_HANDLE)
		TriggerTimer(TimerRankChangeCheck[Client], true);
}

QueryClientStatsDP_NextRankFull(Client, const String:SteamID[])
{
	decl String:query[2048];
	Format(query, sizeof(query), "SELECT (%s + 1) - %i FROM %splayers WHERE (%s) >= %i AND steamid <> '%s' ORDER BY (%s) ASC LIMIT 1", DB_PLAYERS_TOTALPOINTS, ClientPoints[Client], DbPrefix, DB_PLAYERS_TOTALPOINTS, ClientPoints[Client], SteamID, DB_PLAYERS_TOTALPOINTS);
	SQL_TQuery(db, GetClientNextRank, query, GetClientUserId(Client));

	decl String:query1[1024], String:query2[256], String:query3[1024];
	Format(query1, sizeof(query1), "SELECT name, (%s) AS totalpoints FROM %splayers WHERE (%s) >= %i AND steamid <> '%s' ORDER BY totalpoints ASC LIMIT 3", DB_PLAYERS_TOTALPOINTS, DbPrefix, DB_PLAYERS_TOTALPOINTS, ClientPoints[Client], SteamID);
	Format(query2, sizeof(query2), "SELECT name, %i AS totalpoints FROM %splayers WHERE steamid = '%s'", ClientPoints[Client], DbPrefix, SteamID);
	Format(query3, sizeof(query3), "SELECT name, (%s) as totalpoints FROM %splayers WHERE (%s) < %i ORDER BY totalpoints DESC LIMIT 3", DB_PLAYERS_TOTALPOINTS, DbPrefix, DB_PLAYERS_TOTALPOINTS, ClientPoints[Client]);
	Format(query, sizeof(query), "(%s) UNION (%s) UNION (%s) ORDER BY totalpoints DESC", query1, query2, query3);
	SQL_TQuery(db, DisplayNextRankFull, query, GetClientUserId(Client));

	if (TimerRankChangeCheck[Client] != INVALID_HANDLE)
		TriggerTimer(TimerRankChangeCheck[Client], true);
}

// Check if a map is already in the DB.

CheckCurrentMapDB()
{
	if (StatsDisabled(true))
		return;

	decl String:MapName[MAX_LINE_WIDTH];
	GetCurrentMap(MapName, sizeof(MapName));

	decl String:query[512];
	Format(query, sizeof(query), "SELECT name FROM %smaps WHERE name = LOWER('%s') AND gamemode = %i AND mutation = '%s'", DbPrefix, MapName, Stats_GetCurrentStatsGamemodeID(), CurrentMutation);

	SQL_TQuery(db, InsertMapDB, query);
}

// Insert a map into the database if they do not already exist.

public InsertMapDB(Handle:owner, Handle:hndl, const String:error[], any:data)
{
	if (db == INVALID_HANDLE)
		return;

	if (hndl == INVALID_HANDLE)
	{
		LogError("InsertMapDB failed! Reason: %s", error);
		return;
	}

	if (StatsDisabled(true))
		return;

	if (!SQL_GetRowCount(hndl))
	{
		decl String:MapName[MAX_LINE_WIDTH];
		GetCurrentMap(MapName, sizeof(MapName));

		decl String:query[512];
		Format(query, sizeof(query), "INSERT IGNORE INTO %smaps SET name = LOWER('%s'), custom = 1, gamemode = %i", DbPrefix, MapName, Stats_GetCurrentStatsGamemodeID());

		SQL_TQuery(db, SQLErrorCheckCallback, query);
	}
}

// Check if a player is already in the DB, and update their timestamp and playtime.

CheckPlayerDB(client)
{
	if (StatsDisabled())
		return;

	if (IsClientBot(client))
		return;

	decl String:SteamID[MAX_LINE_WIDTH];
	GetClientRankAuthString(client, SteamID, sizeof(SteamID));

	decl String:query[512];
	Format(query, sizeof(query), "SELECT steamid FROM %splayers WHERE steamid = '%s'", DbPrefix, SteamID);
	SQL_TQuery(db, InsertPlayerDB, query, Stats_CreateClientIdentityPack(client, SteamID));

	ReadClientRankMuteSteamID(client, SteamID);
}

ReadClientRankMute(Client)
{
	// Check stats disabled and is client bot before calling this method!

	decl String:SteamID[MAX_LINE_WIDTH];
	GetClientRankAuthString(Client, SteamID, sizeof(SteamID));

	ReadClientRankMuteSteamID(Client, SteamID);
}

ReadClientRankMuteSteamID(Client, const String:SteamID[])
{
	// Check stats disabled and is client bot before calling this method!

	decl String:query[512];
	Format(query, sizeof(query), "SELECT mute FROM %ssettings WHERE steamid = '%s'", DbPrefix, SteamID);
	SQL_TQuery(db, GetClientRankMute, query, Stats_CreateClientIdentityPack(Client, SteamID));
}

// Insert a player into the database if they do not already exist.

public InsertPlayerDB(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	if (dp == INVALID_HANDLE)
		return;

	ResetPack(dp);
	new userid = ReadPackCell(dp);
	decl String:SteamID[MAX_LINE_WIDTH];
	ReadPackString(dp, SteamID, sizeof(SteamID));
	CloseHandle(dp);

	if (db == INVALID_HANDLE)
		return;

	if (hndl == INVALID_HANDLE)
	{
		LogError("InsertPlayerDB failed! Reason: %s", error);
		return;
	}

	if (StatsDisabled())
		return;

	if (!SQL_GetRowCount(hndl) && !Stats_IsInvalidRankAuthString(SteamID))
	{
		new String:query[512];
		Format(query, sizeof(query), "INSERT IGNORE INTO %splayers SET steamid = '%s'", DbPrefix, SteamID);
		SQL_TQuery(db, SQLErrorCheckCallback, query);
	}

	new client;
	if (Stats_ResolveHumanQueryAuth(userid, SteamID, client))
		UpdatePlayer(client);
}

// Insert a player into the settings database if they do not already exist.

public SetClientRankMute(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	if (dp == INVALID_HANDLE)
		return;

	ResetPack(dp);
	new userid = ReadPackCell(dp);
	decl String:SteamID[MAX_LINE_WIDTH];
	ReadPackString(dp, SteamID, sizeof(SteamID));

	if (db == INVALID_HANDLE)
	{
		CloseHandle(dp);
		return;
	}

	if (hndl == INVALID_HANDLE)
	{
		CloseHandle(dp);
		LogError("SetClientRankMute failed! Reason: %s", error);
		return;
	}

	if (StatsDisabled())
	{
		CloseHandle(dp);
		return;
	}

	new client;
	new bool:IdentityMatches = Stats_ResolveHumanQueryAuth(userid, SteamID, client);

	if (SQL_GetAffectedRows(hndl) == 0)
	{
		if (IdentityMatches)
			ClientRankMute[client] = false;

		CloseHandle(dp);
		return;
	}

	CloseHandle(dp);

	if (IdentityMatches)
		ReadClientRankMute(client);
}

// Insert a player into the settings database if they do not already exist.

public GetClientRankMute(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	if (dp == INVALID_HANDLE)
		return;

	ResetPack(dp);
	new userid = ReadPackCell(dp);
	decl String:SteamID[MAX_LINE_WIDTH];
	ReadPackString(dp, SteamID, sizeof(SteamID));

	if (db == INVALID_HANDLE)
	{
		CloseHandle(dp);
		return;
	}

	if (hndl == INVALID_HANDLE)
	{
		CloseHandle(dp);
		LogError("GetClientRankMute failed! Reason: %s", error);
		return;
	}

	if (StatsDisabled())
	{
		CloseHandle(dp);
		return;
	}

	if (!SQL_GetRowCount(hndl))
	{
		if (Stats_IsInvalidRankAuthString(SteamID))
		{
			CloseHandle(dp);
			return;
		}

		new String:query[512];
		Format(query, sizeof(query), "INSERT IGNORE INTO %ssettings SET steamid = '%s'", DbPrefix, SteamID);
		SQL_TQuery(db, SetClientRankMute, query, dp);
		return;
	}

	new client;
	if (Stats_ResolveHumanQueryAuth(userid, SteamID, client))
	{
		while (SQL_FetchRow(hndl))
		{
			ClientRankMute[client] = (SQL_FetchInt(hndl, 0) != 0);
		}
	}

	CloseHandle(dp);
}

// Run a SQL query, used for UPDATE's only.

SendSQLUpdate(const String:query[], SQLTCallback:callback=INVALID_FUNCTION)
{
	if (db == INVALID_HANDLE)
	{
		return;
	}

	if (callback == INVALID_FUNCTION)
	{
		callback = SQLErrorCheckCallback;
	}

	if (DEBUG)
	{
		if (QueryCounter >= 256)
		{
			QueryCounter = 0;
		}

		new queryid = QueryCounter++;

		Format(QueryBuffer[queryid], MAX_QUERY_COUNTER, query);

		SQL_TQuery(db, callback, query, queryid);
	}
	else
	{
		SQL_TQuery(db, callback, query);
	}
}

// Report error on sql query;

public SQLErrorCheckCallback(Handle:owner, Handle:hndl, const String:error[], any:queryid)
{
	if (db == INVALID_HANDLE)
	{
		return;
	}

		if(!StrEqual("", error))
		{
			if (IsDBConnectionLostError(error))
			{
				if (DEBUG)
					LogMessage("SQL connection lost: %s (Query: \"%s\")", error, QueryBuffer[queryid]);
				else
					LogMessage("SQL connection lost: %s", error);

				return;
			}

			if (DEBUG)
			{
				LogError("SQL Error: %s (Query: \"%s\")", error, QueryBuffer[queryid]);
		}
		else
		{
			LogError("SQL Error: %s", error);
		}

	}
}

stock bool IsPlayer(int client)
{
	int team = GetClientTeam(client);
	return (team == 2 || team == 3);
}

// Perform player update of name, playtime, and timestamp.

public UpdatePlayer(client)
{
	if (!IsClientConnected(client) && !IsClientInGame(client))
	{
		return;
	}


	decl String:SteamID[MAX_LINE_WIDTH];
	GetClientRankAuthString(client, SteamID, sizeof(SteamID));

	decl String:Name[MAX_LINE_WIDTH];
	GetClientName(client, Name, sizeof(Name));

	ReplaceString(Name, sizeof(Name), "<?php", "");
	ReplaceString(Name, sizeof(Name), "<?PHP", "");
	ReplaceString(Name, sizeof(Name), "?>", "");
	ReplaceString(Name, sizeof(Name), "\\", "");
	ReplaceString(Name, sizeof(Name), "\"", "");
	ReplaceString(Name, sizeof(Name), "'", "");
	ReplaceString(Name, sizeof(Name), ";", "");
	ReplaceString(Name, sizeof(Name), "�", "");
	ReplaceString(Name, sizeof(Name), "`", "");

	UpdatePlayerFull(client, SteamID, Name);
}

// Perform player update of name, playtime, and timestamp.

public UpdatePlayerFull(Client, const String:SteamID[], const String:Name[])
{
	// Client can be ZERO! Look at UpdatePlayerCallback.

	decl String:Playtime[32];
	Stats_GetPlaytimeColumnForMode(Stats_GetCurrentStatsGamemodeID(), Playtime, sizeof(Playtime));

	decl String:IP[16];
	GetClientIP(Client, IP, sizeof(IP));

	decl String:Hostname[128];
	decl String:EscHostname[257];
	if (cvar_Hostname != INVALID_HANDLE)
		GetConVarString(cvar_Hostname, Hostname, sizeof(Hostname));
	else
		Hostname[0] = '\0';
	SQL_EscapeString(db, Hostname, EscHostname, sizeof(EscHostname));
	decl String:ServerNameSet[320];
	if (g_bPlayerServerNameColumnReady)
		Format(ServerNameSet, sizeof(ServerNameSet), ", lastservername = '%s'", EscHostname);
	else
		ServerNameSet[0] = '\0';

	decl String:query[1024];
	//方便网页显示具体游玩模式
	int mode = 0;
	if(IsAnne() == 1)
	{
		mode = 1;
	}else if(IsWitchParty())
	{
		mode = 2;
	}else if(IsAllCharger())
	{
		mode = 3;
	}else if(IsAlone())
	{
		mode = 4;
	}else if(Is1vht())
	{
		mode = 5;
	}else if(IsAnneShotgunMode())
	{
		mode = 7;
	}else if(IsAnne() == 2)
	{
		mode = 6;
	}

	new bool:CountPlaytime = Stats_ShouldCountClientPlaytime(Client);
	//旁观者更新时间戳，但是不增加游戏时间，这样来方便统计在线人数
	if(!CountPlaytime || !ModeStats_IsRankedMode())
		Format(query, sizeof(query), "UPDATE %splayers SET lastontime = UNIX_TIMESTAMP(), lastannemode = %i, lastgamemode = %i, name = '%s', ip = '%s'%s WHERE steamid = '%s'", DbPrefix, mode, CurrentGamemodeID, Name, IP, ServerNameSet, SteamID);
	else
		Format(query, sizeof(query), "UPDATE %splayers SET lastontime = UNIX_TIMESTAMP(), %s = %s + 1, lastannemode = %i, lastgamemode = %i, name = '%s', ip = '%s'%s WHERE steamid = '%s'", DbPrefix, Playtime, Playtime, mode, CurrentGamemodeID, Name, IP, ServerNameSet, SteamID);

	new Handle:dp = CreateDataPack();
	WritePackCell(dp, Client > 0 ? GetClientUserId(Client) : 0);
	WritePackString(dp, SteamID);
	SQL_TQuery(db, UpdatePlayerCallback, query, dp);
	if (CountPlaytime)
	{
		ModeStats_RecordPlaytime(Client, 1);
		QuarterRank_RecordPlaytime(Client, 1);
	}
}

// Report error on sql query;

public UpdatePlayerCallback(Handle:owner, Handle:hndl, const String:error[], any:dp)
{
	if (dp == INVALID_HANDLE)
		return;

	ResetPack(dp);
	new userid = ReadPackCell(dp);
	decl String:SteamID[MAX_LINE_WIDTH];
	ReadPackString(dp, SteamID, sizeof(SteamID));
	CloseHandle(dp);

	if (db == INVALID_HANDLE)
		return;

	if (!StrEqual("", error))
	{
		if (userid > 0 && !Stats_IsInvalidRankAuthString(SteamID))
		{
			UpdatePlayerFull(0, SteamID, "INVALID_CHARACTERS");
			return;
		}

		LogError("SQL Error: %s", error);
	}
}

// maps 表的计数先按列累加，每分钟以及换图、卸载时合并成一条 UPDATE。
// 整行有 90 列，逐事件更新会让 ROW binlog 每次都记录前后两份整行。
static StringMap g_hMapStatInts = null;
static StringMap g_hMapStatFloats = null;
static char g_sMapStatMap[64];
static int g_iMapStatGamemode = 0;
static char g_sMapStatQuery[16384];

static void MapStats_Prepare(const char[] mapName, int gamemode)
{
	if (g_hMapStatInts == null)
	{
		g_hMapStatInts = new StringMap();
		g_hMapStatFloats = new StringMap();
	}

	if (g_iMapStatGamemode != gamemode || !StrEqual(g_sMapStatMap, mapName))
	{
		MapStats_Flush();
		// 数据库不可用时上一张图的计数无法写出，丢弃以免记到新图上。
		g_hMapStatInts.Clear();
		g_hMapStatFloats.Clear();
		strcopy(g_sMapStatMap, sizeof(g_sMapStatMap), mapName);
		g_iMapStatGamemode = gamemode;
	}
}

void MapStats_Flush()
{
	if (db == INVALID_HANDLE || g_hMapStatInts == null || g_hMapStatInts.Size + g_hMapStatFloats.Size == 0)
		return;

	char column[MAX_LINE_WIDTH];
	int length = FormatEx(g_sMapStatQuery, sizeof(g_sMapStatQuery), "UPDATE %smaps SET ", DbPrefix);
	bool first = true;

	StringMapSnapshot keys = g_hMapStatInts.Snapshot();
	for (int i = 0; i < keys.Length; i++)
	{
		int value;
		keys.GetKey(i, column, sizeof(column));
		g_hMapStatInts.GetValue(column, value);
		length += FormatEx(g_sMapStatQuery[length], sizeof(g_sMapStatQuery) - length, "%s%s = %s + %i", first ? "" : ", ", column, column, value);
		first = false;
	}
	delete keys;

	keys = g_hMapStatFloats.Snapshot();
	for (int i = 0; i < keys.Length; i++)
	{
		float value;
		keys.GetKey(i, column, sizeof(column));
		g_hMapStatFloats.GetValue(column, value);
		length += FormatEx(g_sMapStatQuery[length], sizeof(g_sMapStatQuery) - length, "%s%s = %s + %f", first ? "" : ", ", column, column, value);
		first = false;
	}
	delete keys;

	FormatEx(g_sMapStatQuery[length], sizeof(g_sMapStatQuery) - length, " WHERE name = LOWER('%s') and gamemode = %i", g_sMapStatMap, g_iMapStatGamemode);
	g_hMapStatInts.Clear();
	g_hMapStatFloats.Clear();
	SendSQLUpdate(g_sMapStatQuery);
}

// Perform a map stat update.
public UpdateMapStat(const String:Field[], Score)
{
	if (Score <= 0)
	{
		return;
	}

	decl String:MapName[64];
	GetCurrentMap(MapName, sizeof(MapName));

	decl String:DiffSQL[MAX_LINE_WIDTH];
	decl String:Difficulty[MAX_LINE_WIDTH];
	GetConVarString(cvar_Difficulty, Difficulty, sizeof(Difficulty));

	if (StrEqual(Difficulty, "normal", false)) Format(DiffSQL, sizeof(DiffSQL), "nor");
	else if (StrEqual(Difficulty, "hard", false)) Format(DiffSQL, sizeof(DiffSQL), "adv");
	else if (StrEqual(Difficulty, "impossible", false)) Format(DiffSQL, sizeof(DiffSQL), "exp");
	else return;

	decl String:FieldSQL[MAX_LINE_WIDTH];
	Format(FieldSQL, sizeof(FieldSQL), "%s_%s", Field, DiffSQL);

	MapStats_Prepare(MapName, Stats_GetCurrentStatsGamemodeID());
	int pending = 0;
	g_hMapStatInts.GetValue(FieldSQL, pending);
	g_hMapStatInts.SetValue(FieldSQL, pending + Score);
}

// Perform a map stat update.
public UpdateMapStatFloat(const String:Field[], Float:Value)
{
	if (Value <= 0)
	{
		return;
	}

	decl String:MapName[64];
	GetCurrentMap(MapName, sizeof(MapName));

	decl String:DiffSQL[MAX_LINE_WIDTH];
	decl String:Difficulty[MAX_LINE_WIDTH];
	GetConVarString(cvar_Difficulty, Difficulty, sizeof(Difficulty));

	if (StrEqual(Difficulty, "normal", false)) Format(DiffSQL, sizeof(DiffSQL), "nor");
	else if (StrEqual(Difficulty, "hard", false)) Format(DiffSQL, sizeof(DiffSQL), "adv");
	else if (StrEqual(Difficulty, "impossible", false)) Format(DiffSQL, sizeof(DiffSQL), "exp");
	else return;

	decl String:FieldSQL[MAX_LINE_WIDTH];
	Format(FieldSQL, sizeof(FieldSQL), "%s_%s", Field, DiffSQL);

	MapStats_Prepare(MapName, Stats_GetCurrentStatsGamemodeID());
	float pending = 0.0;
	g_hMapStatFloats.GetValue(FieldSQL, pending);
	g_hMapStatFloats.SetValue(FieldSQL, pending + Value);
}
