#if defined _l4d_stats_events_team_included
	#endinput
#endif
#define _l4d_stats_events_team_included

// 团队事件和 L4D2 事件：过关、团灭、控人、成就、Witch 等。

// Campaign win code.

public Action:event_CampaignWin(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (CampaignOver || StatsDisabled())
		return;

	CampaignOver = true;
	if (g_brpgAvailable && !L4D_RPG_GetGlobalValue(INDEX_VALID))
	{
		StopMapTiming();
		return;
	}
	if (!IsNormalMode() && !IsThisRoundValid())
	{
		StopMapTiming();
		return;
	}

	StopMapTiming();
	new Float:TotalTime = GetEngineTime() - MapTimingStartTime;
	if(TotalTime < 30.0)
	{
		StatsPrintToChatAll("L4DStats_MapTimeTooShortNoReward");
		return;
	}

	if (CurrentGamemodeID == GAMEMODE_SCAVENGE ||
			CurrentGamemodeID == GAMEMODE_SURVIVAL)
		return;

	new Score = ModifyScoreDifficulty(GetConVarInt(cvar_VictorySurvivors), 4, 12, TEAM_SURVIVORS);
	new FormulaBaseScore = Score;
	new Mode = GetConVarInt(cvar_AnnounceMode);
	new SurvivorCount = GetEventInt(event, "survivorcount");
	new ClientTeam, bool:NegativeScore = GetConVarBool(cvar_EnableNegativeScore);
	if(SurvivorCount>4)
		SurvivorCount=4;
	Score *= SurvivorCount;
	new FormulaAnneMode = 0;
	new FormulaInfected = 0;

	if((AnneMultiPlayerMode() || SinglePlayerMode())){
		int inf= GetAnneInfectedNumber();
		FormulaAnneMode = SinglePlayerMode() ? 2 : 1;
		FormulaInfected = inf;
		if(inf <= 4)
		{
			if(AnneMultiPlayerMode())
				Score = RoundToFloor(Score * (1 - (4 - inf) * 0.2));
		}
		else if(inf > 4 && inf <= 6)
			Score = RoundToFloor(Score + Score * (inf - 4) * 0.1);
		else if(inf > 6 && inf <= 8)
			Score = RoundToFloor(Score + Score * (inf - 4) * 0.2);
		else if(inf>8)
			Score = RoundToFloor(Score + Score * (inf-4)*0.3);
	}

	new FormulaAbovePlayers = 0;
	if(IsAboveFourPeople())
	{
		FormulaAbovePlayers = getSurvivorNum();
		Score = RoundToFloor(Score * (4.0 / FormulaAbovePlayers));
	}

	new FormulaHighAi = IsGaoJiRenJiEnabled() ? 1 : 0;
	if(FormulaHighAi)
	{
		Score = RoundToFloor(Score * 0.5);
	}

	// HardCore 奖励增加50%
	new FormulaHardcore = IsAnne() == 2 ? 1 : 0;
	if(FormulaHardcore)
	{
		Score = RoundToFloor(1.5 * Score);
	}

	new FormulaFun = IsFunGame() > 1 ? 1 : 0;
	if(FormulaFun)
	{
		//娱乐模式完成关卡统一只给100分
		if(Score > 400)
			Score = 400;
		//return Plugin_Continue;
	}

	if (!Stats_IsScoreEligibleMap())
		return;

	new maxplayers = MaxClients;
	for (new i = 1; i <= maxplayers; i++)
	{
		if (IsClientConnected(i) && IsClientInGame(i) && !IsClientBot(i))
		{
			ClientTeam = GetClientTeam(i);

			if (ClientTeam == TEAM_SURVIVORS)
			{
					new FormulaNewbie = NewPlayerBonus_ShouldApplyToClient(i) ? view_as<int>(NewPlayerBonus_GetMultiplier()) : 0;
					new ClientScore = NewPlayerBonus_ApplyScoreMultiplier(i, Score);

					if (ClientScore > 0)
					{
						decl String:ScoreFormula[MAX_MESSAGE_WIDTH];
						Format(ScoreFormula, sizeof(ScoreFormula), "v3c:%i:%i:%i:%i:%i:%i:%i:%i:%i", FormulaBaseScore, SurvivorCount, FormulaAnneMode, FormulaInfected, FormulaAbovePlayers, FormulaHighAi, FormulaHardcore, FormulaFun, FormulaNewbie);
						ClientScore = Stats_AdjustAnnePlusScore(ClientScore, ScoreFormula, sizeof(ScoreFormula));
						Stats_ApplyClientScore(i, ClientScore, "campaign_win", ScoreFormula, ", award_campaigns = award_campaigns + 1", true, TEAM_SURVIVORS);
					}
					else
						Stats_ApplyClientScore(i, ClientScore, "campaign_win", "", ", award_campaigns = award_campaigns + 1", false, TEAM_SURVIVORS);
				}
				else if (ClientTeam == TEAM_INFECTED && NegativeScore)
				{
					if (Score > 0)
						Stats_ApplyClientScore(i, Score * (-1), "campaign_infected_penalty", "base=campaign_win_score,negative_score", "", false, TEAM_INFECTED);
			}
		}
	}

	if (Mode && Score > 0)
	{
		new SurvivorScore = Stats_AdjustAnnePlusScore(Score);
		StatsPrintToChatTeam(TEAM_SURVIVORS, "L4DStats_FinaleSurvivorReward", SurvivorCount, SurvivorScore);
		NewPlayerBonus_AnnounceMultiplier(true, SurvivorScore);

		if (NegativeScore)
			StatsPrintToChatTeam(TEAM_INFECTED, "L4DStats_FinaleInfectedPenalty", Score);
	}
}

// Safe House reached code. Points are given to all players.
// Also, Witch Not Disturbed code, points also given to all players.

public Action:event_MapTransitionPre(Handle:event, const String:name[], bool:dontBroadcast)
{
	MapChangingForConnectAnnounce = true;

	if (StatsDisabled())
		return;
	g_broundend = true;
}

public Action:event_MapTransition(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;
	CheckSurvivorsWin();
}

// Begin panic event.

public Action:event_PanicEvent(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	if (CampaignOver || PanicEvent)
		return;

	PanicEvent = true;

	if (CurrentGamemodeID == GAMEMODE_SURVIVAL)
	{
		SurvivalStart();
		return;
	}

	CreateTimer(75.0, timer_PanicEventEnd);
}

// Panic Event with no Incaps code. Points given to all players.

public Action:timer_PanicEventEnd(Handle:timer, Handle:hndl)
{
	if (StatsDisabled())
		return;

	if (CampaignOver || CurrentGamemodeID == GAMEMODE_SURVIVAL)
		return;

	new Mode = GetConVarInt(cvar_AnnounceMode);

	if (PanicEvent && !PanicEventIncap)
	{
		new Score = ModifyScoreDifficulty(GetConVarInt(cvar_Panic), 2, 4, TEAM_SURVIVORS);

		if (Score > 0)
		{
				new maxplayers = MaxClients;
			for (new i = 1; i <= maxplayers; i++)
			{
				if (IsClientConnected(i) && IsClientInGame(i) && !IsClientBot(i))
				{
						Stats_ApplyClientScore(i, Score, "panic_event_survived", "base=l4d_stats_panic,difficulty", "", true, TEAM_SURVIVORS);
				}
			}

			if (Mode)
				StatsPrintToChatTeam(TEAM_SURVIVORS, "L4DStats_HordeNoIncapReward", Score);
		}
	}

	PanicEvent = false;
	PanicEventIncap = false;
}

// Begin Boomer blind.

public Action:event_PlayerBlind(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "attacker"));

	if (StatsGetClientTeam(Attacker) != TEAM_INFECTED)
		return;

	PlayerVomited = true;

//	new bool:Infected = GetEventBool(event, "infected");
//
//	if (!Infected)
//		return;

	new Victim = GetClientOfUserId(GetEventInt(event, "userid"));

	if (IsClientBot(Attacker))
		return;

	PlayerBlinded[Victim][0] = 1;
	PlayerBlinded[Victim][1] = Attacker;

	BoomerHitCounter[Attacker]++;

	if (TimerBoomerPerfectCheck[Attacker] != INVALID_HANDLE)
	{
		CloseHandle(TimerBoomerPerfectCheck[Attacker]);
		TimerBoomerPerfectCheck[Attacker] = INVALID_HANDLE;
	}

	TimerBoomerPerfectCheck[Attacker] = CreateTimer(6.0, timer_BoomerBlindnessCheck, GetClientUserId(Attacker));
}

// Boomer Mob Survival with no Incaps code. Points are given to all players.

public Action:event_PlayerBlindEnd(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;
	
	if(IsFunGame())
	{
		//娱乐模式团灭不掉分也不奖励分
		return ;
	}
	new Player = GetClientOfUserId(GetEventInt(event, "userid"));

	if (StatsGetClientTeam(Player) != TEAM_SURVIVORS)
		return;

	if (Player > 0)
		CreateTimer(INF_WEAROFF_TIME, timer_EndBoomerBlinded, GetClientUserId(Player));

	new Mode = GetConVarInt(cvar_AnnounceMode);

	if (PlayerVomited && !PlayerVomitedIncap)
	{
		new Score = ModifyScoreDifficulty(GetConVarInt(cvar_BoomerMob), 2, 5, TEAM_SURVIVORS);

		if (Score > 0)
		{
				new maxplayers = MaxClients;
			for (new i = 1; i <= maxplayers; i++)
			{
				if (IsClientConnected(i) && IsClientInGame(i) && !IsClientBot(i) && GetClientTeam(i) == 2)
				{
						Stats_ApplyClientScore(i, Score, "boomer_mob_survived", "base=l4d_stats_boomermob,difficulty", "", true, TEAM_SURVIVORS);
				}
			}
			if (Mode)
				StatsPrintToChatTeam(TEAM_SURVIVORS, "L4DStats_BoomerNoDeathReward", Score);
		}
	}

	PlayerVomited = false;
	PlayerVomitedIncap = false;
}

// Friendly Incapicitate code. Also handles if players should be awarded
// points for surviving a Panic Event or Boomer Mob without incaps.

PlayerIncap(Attacker, Victim)
{
	// Stats enabled and CampaignOver is checked by the caller

	if (PanicEvent)
		PanicEventIncap = true;

	if (PlayerVomited)
		PlayerVomitedIncap = true;

	if (Victim <= 0)
		return;

	if (!Attacker || IsClientBot(Attacker))
	{
		// Attacker is normal indected but the Victim was infected by blinding and/or paralysation.
		if (Attacker == 0
				&& Victim > 0
				&& (PlayerBlinded[Victim][0] && PlayerBlinded[Victim][1]
					|| PlayerParalyzed[Victim][0] && PlayerParalyzed[Victim][1]
					|| PlayerLunged[Victim][0] && PlayerLunged[Victim][1]
					|| PlayerCarried[Victim][0] && PlayerCarried[Victim][1]
					|| PlayerPlummeled[Victim][0] && PlayerPlummeled[Victim][1]
					|| PlayerJockied[Victim][0] && PlayerJockied[Victim][1])
				&& IsGamemodeVersus())
			PlayerIncapExternal(Victim);

		if (CurrentGamemodeID == GAMEMODE_SURVIVAL && Victim > 0)
			CheckSurvivorsAllDown();

		return;
	}

	new AttackerTeam = GetClientTeam(Attacker);
	new VictimTeam = GetClientTeam(Victim);
	new Mode = GetConVarInt(cvar_AnnounceMode);

	if (VictimTeam == TEAM_SURVIVORS)
		CheckSurvivorsAllDown();

	// Attacker is a Survivor
	if (AttackerTeam == TEAM_SURVIVORS && VictimTeam == TEAM_SURVIVORS)
	{
			decl String:AttackerName[MAX_LINE_WIDTH];
		GetClientName(Attacker, AttackerName, sizeof(AttackerName));

		decl String:VictimName[MAX_LINE_WIDTH];
		GetClientName(Victim, VictimName, sizeof(VictimName));

		new Score = 0;
		if (GetConVarBool(cvar_EnableNegativeScore))
		{
			if (!IsClientBot(Victim))
				Score = ModifyScoreDifficultyNR(GetConVarInt(cvar_FIncap), 2, 4, TEAM_SURVIVORS);
			else
			{
				new Float:BotScoreMultiplier = GetConVarFloat(cvar_BotScoreMultiplier);

				if (BotScoreMultiplier > 0.0)
					Score = RoundToNearest(ModifyScoreDifficultyNR(GetConVarInt(cvar_FIncap), 2, 4, TEAM_SURVIVORS) * BotScoreMultiplier);
			}
		}
		else
			Mode = 0;

			if(IsNormalMode()){
				Score = RoundToFloor(Score / 5.0);
			}

			Stats_ApplyClientScore(Attacker, Score * (-1), "friendly_incap_penalty", "base=l4d_stats_fincap,difficulty,negative_score", ", award_fincap = award_fincap + 1", false, TEAM_SURVIVORS);
				QuarterRank_RecordField(Attacker, "award_fincap", 1);

		if (Mode == 1 || Mode == 2)
			StatsPrintToChat(Attacker, "L4DStats_TeamIncapPenaltySelf", Score, VictimName);
		else if (Mode == 3)
			StatsPrintToChatAll("L4DStats_TeamIncapPenaltyAll", AttackerName, Score, VictimName);
	}

	// Attacker is an Infected
	else if (AttackerTeam == TEAM_INFECTED && VictimTeam == TEAM_SURVIVORS)
	{
		SurvivorIncappedByInfected(Attacker, Victim, Mode);
	}
}

// Friendly Incapacitate event.

public Action:event_PlayerIncap(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "attacker"));
	new Victim = GetClientOfUserId(GetEventInt(event, "userid"));

	if(L4D_HasAnySurvivorLeftSafeArea())PlayerIncap(Attacker, Victim);
}

// Save friendly from being dragged by Smoker.

public Action:event_TongueSave(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	new Victim = GetClientOfUserId(GetEventInt(event, "victim"));
	new Savior = GetClientOfUserId(GetEventInt(event, "userid"));

	HunterSmokerSave(Savior, Victim, GetConVarInt(cvar_SmokerDrag), 2, 3, INF_ID_SMOKER, "award_smoker");
}

// Save friendly from being choked by Smoker.

public Action:event_ChokeSave(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	new Victim = GetClientOfUserId(GetEventInt(event, "victim"));
	new Savior = GetClientOfUserId(GetEventInt(event, "userid"));

	HunterSmokerSave(Savior, Victim, GetConVarInt(cvar_ChokePounce), 2, 3, INF_ID_SMOKER, "award_smoker");
}

// Save friendly from being pounced by Hunter.

public Action:event_PounceSave(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	new Savior = GetClientOfUserId(GetEventInt(event, "userid"));
	new Victim = GetClientOfUserId(GetEventInt(event, "Victim"));

	if (Victim > 0)
		CreateTimer(INF_WEAROFF_TIME, timer_EndHunterLunged, GetClientUserId(Victim));

	HunterSmokerSave(Savior, Victim, GetConVarInt(cvar_ChokePounce), 2, 3, INF_ID_HUNTER, "award_hunter");
}

// Player is hanging from a ledge.

public Action:event_PlayerFallDamage(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver || !IsGamemodeVersus())
		return;

	new Victim = GetClientOfUserId(GetEventInt(event, "userid"));
	new Attacker = GetClientOfUserId(GetEventInt(event, "causer"));
	new Damage = RoundToNearest(GetEventFloat(event, "damage"));

	if (Attacker == 0 && PlayerJockied[Victim][0] && PlayerJockied[Victim][1])
		Attacker = PlayerJockied[Victim][1];

	if (Attacker == 0 || IsClientBot(Attacker) || GetClientTeam(Attacker) != TEAM_INFECTED || GetClientTeam(Victim) != TEAM_SURVIVORS || Damage <= 0)
		return;

	new VictimHealth = GetClientHealth(Victim);
	new VictimIsIncap = GetEntProp(Victim, Prop_Send, "m_isIncapacitated");

	// If the victim health is zero or below zero or is incapacitated don't count the damage from the fall
	if (VictimHealth <= 0 || VictimIsIncap != 0)
		return;

	// Damage should never exceed the amount of healt the fallen survivor had before falling down.
	if (VictimHealth < Damage)
		Damage = VictimHealth;

	if (Damage <= 0)
		return;

	SurvivorHurt(Attacker, Victim, Damage);
}

// Player melee killed an infected

public Action:event_MeleeKill(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "userid"));
	//new EntityID = GetEventInt(event, "entityid");
	//new bool:Ambushed = GetEventBool(event, "ambush");

	if (Attacker == 0 || IsClientBot(Attacker) || GetClientTeam(Attacker) != TEAM_SURVIVORS || !IsClientConnected(Attacker) || !IsClientInGame(Attacker))
		return;

	IncrementMeleeKills(Attacker);
}

// Player is hanging from a ledge.

public Action:event_PlayerLedge(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || !IsGamemodeVersus())
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "causer"));
	new Victim = GetClientOfUserId(GetEventInt(event, "userid"));

	if (Attacker == 0 && PlayerJockied[Victim][0] && PlayerJockied[Victim][1])
		Attacker = PlayerJockied[Victim][1];

	if (Attacker == 0 || IsClientBot(Attacker) || GetClientTeam(Attacker) != TEAM_INFECTED)
		return;

	new Score = ModifyScoreDifficultyFloat(GetConVarInt(cvar_PlayerLedgeSuccess), 0.9, 0.8, TEAM_INFECTED);

	if (Score > 0)
	{
		decl String:VictimName[MAX_LINE_WIDTH];
		GetClientName(Victim, VictimName, sizeof(VictimName));

		new Mode = GetConVarInt(cvar_AnnounceMode);

			Stats_ApplyClientScore(Attacker, Score, "ledge_grab", "base=l4d_stats_playerledgesuccess,difficulty", ", award_ledgegrab = award_ledgegrab + 1", false, TEAM_INFECTED);

		decl String:MapPoints[32];
		Stats_GetMapPointsFieldForTeam(TEAM_INFECTED, MapPoints, sizeof(MapPoints));
		UpdateMapStat(MapPoints, Score);

		if (Mode == 1 || Mode == 2)
			StatsPrintToChat(Attacker, "L4DStats_LedgeHangSelf", VictimName, Score);
		else if (Mode == 3)
		{
			decl String:AttackerName[MAX_LINE_WIDTH];
			GetClientName(Attacker, AttackerName, sizeof(AttackerName));
			StatsPrintToChatAll("L4DStats_LedgeHangAll", AttackerName, VictimName, Score);
		}
	}
}

// Player spawned in game.

public Action:event_PlayerSpawn(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	new Player = GetClientOfUserId(GetEventInt(event, "userid"));

	if (Player == 0)
		return;

	InitializeClientInf(Player);
	Stats_RecordHeldSupportItems(Player);

	ClientInfectedType[Player] = 0;
	BoomerHitCounter[Player] = 0;
	BoomerVomitUpdated[Player] = false;
	SmokerDamageCounter[Player] = 0;
	SpitterDamageCounter[Player] = 0;
	JockeyDamageCounter[Player] = 0;
	ChargerDamageCounter[Player] = 0;
	ChargerImpactCounter[Player] = 0;
	TankPointsCounter[Player] = 0;
	TankDamageCounter[Player] = 0;
	TankDamageTotalCounter[Player] = 0;
	TankSurvivorKillCounter[Player] = 0;
	ChargerCarryVictim[Player] = 0;
	ChargerPlummelVictim[Player] = 0;
	JockeyVictim[Player] = 0;
	JockeyRideStartTime[Player] = 0;

	PlayerBlinded[Player][0] = 0;
	PlayerBlinded[Player][1] = 0;
	PlayerParalyzed[Player][0] = 0;
	PlayerParalyzed[Player][1] = 0;
	PlayerLunged[Player][0] = 0;
	PlayerLunged[Player][1] = 0;
	PlayerPlummeled[Player][0] = 0;
	PlayerPlummeled[Player][1] = 0;
	PlayerCarried[Player][0] = 0;
	PlayerCarried[Player][1] = 0;
	PlayerJockied[Player][0] = 0;
	PlayerJockied[Player][1] = 0;

	if (!IsClientBot(Player))
		SetClientInfectedType(Player);

	if (ChargerImpactCounterTimer[Player] != INVALID_HANDLE)
		CloseHandle(ChargerImpactCounterTimer[Player]);

	ChargerImpactCounterTimer[Player] = INVALID_HANDLE;
}

// Player hurt. Used for calculating damage points for the Infected players and also
// the friendly fire damage when Friendly Fire Mode is set to Damage Based.

public Action:event_PlayerHurt(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "attacker"));
	new Victim = GetClientOfUserId(GetEventInt(event, "userid"));

	// Self inflicted damage does not count
	if (Attacker == Victim)
		return;

	if (Attacker == 0 || IsClientBot(Attacker))
	{
		// Attacker is normal indected but the Victim was infected by blinding and/or paralysation.
		if (Attacker == 0
				&& Victim > 0
				&& (PlayerBlinded[Victim][0] && PlayerBlinded[Victim][1]
					|| PlayerParalyzed[Victim][0] && PlayerParalyzed[Victim][1]
					|| PlayerLunged[Victim][0] && PlayerLunged[Victim][1]
					|| PlayerCarried[Victim][0] && PlayerCarried[Victim][1]
					|| PlayerPlummeled[Victim][0] && PlayerPlummeled[Victim][1]
					|| PlayerJockied[Victim][0] && PlayerJockied[Victim][1])
				&& IsGamemodeVersus())
			SurvivorHurtExternal(event, Victim);

		return;
	}

	new Damage = GetEventInt(event, "dmg_health");
	new AttackerTeam = GetClientTeam(Attacker);
	new AttackerInfType = -1;

	new VictimTeam = GetClientTeam(Victim);
	if (AttackerTeam == VictimTeam && AttackerTeam == TEAM_INFECTED)
		return;

	if (Attacker > 0&&L4D_HasAnySurvivorLeftSafeArea())
	{
		if (AttackerTeam == TEAM_INFECTED)
			AttackerInfType = ClientInfectedType[Attacker];
		else if (AttackerTeam == TEAM_SURVIVORS && GetConVarInt(cvar_FriendlyFireMode) == 2)
		{
			if (VictimTeam == TEAM_SURVIVORS)
			{
				if (FriendlyFireTimer[Attacker][0] != INVALID_HANDLE)
				{
					CloseHandle(FriendlyFireTimer[Attacker][0]);
					FriendlyFireTimer[Attacker][0] = INVALID_HANDLE;
				}

				decl String:AttackerID[MAX_LINE_WIDTH];
				GetClientRankAuthString(Attacker, AttackerID, sizeof(AttackerID));
				decl String:AttackerName[MAX_LINE_WIDTH];
				GetClientName(Attacker, AttackerName, sizeof(AttackerName));

				// Using datapack to deliver the needed info so that the attacker can't escape the penalty by disconnecting

				new Handle:dp = INVALID_HANDLE;
				new OldHumanDamage = 0;
				new OldBotDamage = 0;

				if (!GetTrieValue(FriendlyFireDamageTrie, AttackerID, dp))
				{
					dp = CreateDataPack();
					SetTrieValue(FriendlyFireDamageTrie, AttackerID, dp);
				}
				else
				{
					// Read old damage value
					ResetPack(dp);
					OldHumanDamage = ReadPackCell(dp);
					OldBotDamage = ReadPackCell(dp);
				}

				if (IsClientBot(Victim))
					OldBotDamage += Damage;
				else
					OldHumanDamage += Damage;

				ResetPack(dp, true);

				WritePackCell(dp, OldHumanDamage);
				WritePackCell(dp, OldBotDamage);
					WritePackCell(dp, GetClientUserId(Attacker));
					WritePackString(dp, AttackerID);
					WritePackString(dp, AttackerName);
					WritePackCell(dp, CurrentPoints[Attacker]);

				// This may fail! What happens when a player skips and another joins with the same Client ID (is this even possible in such short time?)
				FriendlyFireTimer[Attacker][0] = CreateTimer(5.0, timer_FriendlyFireDamageEnd, dp);

				return;
			}
		}
	}
	if (AttackerInfType < 0)
		return;

//	decl String:AttackerID[MAX_LINE_WIDTH];
//	GetClientRankAuthString(Attacker, AttackerID, sizeof(AttackerID));

//	new Mode;
//	new Victim = GetClientOfUserId(GetEventInt(event, "userid"));
//	decl String:VictimName[MAX_LINE_WIDTH];
//	new VictimTeam = 0;
//	new Score = 0;

//	if (Victim > 0)
//	{
//		GetClientName(Victim, VictimName, sizeof(VictimName));
//		VictimTeam = GetClientTeam(Victim);
//	}
//	else
//		Format(VictimName, sizeof(VictimName), "UNKNOWN");

//	if (VictimTeam == TEAM_INFECTED)
//	{
//		decl String:query[1024];
//
//		Score = GetConVarInt(cvar_FFire);
//		Format(query, sizeof(query), "UPDATE %splayers SET points_infected = points_infected - %i WHERE steamid = '%s'", DbPrefix, Score, AttackerID);
//		SendSQLUpdate(query);
//
//		UpdateMapStat("points_infected", Score * -1);
//		Mode = GetConVarInt(cvar_AnnounceMode);
//
//		if (Mode == 1 || Mode == 2)
//			StatsPrintToChat(Attacker, "You have {lightgreen}LOST {green}%i {default}points for {lightgreen}Friendly Firing {olive}%s{default}!", Score, VictimName);
//		else if (Mode == 3)
//		{
//			decl String:AttackerName[MAX_LINE_WIDTH];
//			GetClientName(Attacker, AttackerName, sizeof(AttackerName));
//			StatsPrintToChatAll("{olive}%s {default}has {lightgreen}LOST {green}%i {default}points for {lightgreen}Friendly Firing {olive}%s{default}!", AttackerName, Score, VictimName);
//		}
//
//		return;
//	}

	SurvivorHurt(Attacker, Victim, Damage, AttackerInfType, event);
}

// Smoker events.

public Action:event_SmokerGrap(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || !IsGamemodeVersus() || CampaignOver)
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "userid"));
	new Victim = GetClientOfUserId(GetEventInt(event, "victim"));

	PlayerParalyzed[Victim][0] = 1;
	PlayerParalyzed[Victim][1] = Attacker;
}

// Jockey events.

public Action:event_JockeyStart(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "userid"));
	new Victim = GetClientOfUserId(GetEventInt(event, "victim"));

	PlayerJockied[Victim][0] = 1;
	PlayerJockied[Victim][1] = Attacker;

	JockeyVictim[Attacker] = Victim;
	JockeyRideStartTime[Attacker] = 0;

	if (Attacker == 0 || IsClientBot(Attacker) || !IsClientConnected(Attacker) || !IsClientInGame(Attacker))
		return;

	JockeyRideStartTime[Attacker] = GetTime();

	decl String:query[1024];
	decl String:iID[MAX_LINE_WIDTH];
	GetClientRankAuthString(Attacker, iID, sizeof(iID));
	Format(query, sizeof(query), "UPDATE %splayers SET jockey_rides = jockey_rides + 1 WHERE steamid = '%s'", DbPrefix, iID);
	SendSQLUpdate(query);
	UpdateMapStat("jockey_rides", 1);
}

public Action:event_JockeyRelease(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
		return;

	new Jockey = GetClientOfUserId(GetEventInt(event, "userid"));
	new Victim = GetClientOfUserId(GetEventInt(event, "victim"));
	new Rescuer = GetClientOfUserId(GetEventInt(event, "rescuer"));
	new Float:RideLength = GetEventFloat(event, "ride_length");

	if (Rescuer > 0 && Rescuer != Victim && !IsClientBot(Rescuer) && IsClientInGame(Rescuer))
	{
		decl String:JockeyName[MAX_LINE_WIDTH], String:VictimName[MAX_LINE_WIDTH], String:RescuerName[MAX_LINE_WIDTH];
		new Score = ModifyScoreDifficulty(GetConVarInt(cvar_JockeyRide), 2, 3, TEAM_SURVIVORS);
		Score = NewPlayerBonus_ApplyScoreMultiplier(Rescuer, Score);

		if (Score > 0)
		{
			Stats_ApplyClientScore(Rescuer, Score, "save_jockey_ride", "base=l4d_stats_jockeyride,difficulty,newbie_multiplier", ", award_jockey = award_jockey + 1", true, TEAM_SURVIVORS);
		}
		else
			Stats_ApplyClientScore(Rescuer, Score, "save_jockey_ride", "", ", award_jockey = award_jockey + 1", false, TEAM_SURVIVORS);

		GetClientName(Jockey, JockeyName, sizeof(JockeyName));
		GetClientName(Victim, VictimName, sizeof(VictimName));

		new Mode = GetConVarInt(cvar_AnnounceMode);

		if (Score > 0)
		{
			if (Mode == 1 || Mode == 2)
				StatsPrintToChat(Rescuer, "L4DStats_JockeySaveSelf", VictimName, JockeyName, Score);
			else if (Mode == 3)
			{
				GetClientName(Rescuer, RescuerName, sizeof(RescuerName));
				StatsPrintToChatAll("L4DStats_JockeySaveAll", RescuerName, VictimName, JockeyName, Score);
			}
		}
	}

	JockeyVictim[Jockey] = 0;

	if (Jockey == 0 || IsClientBot(Jockey) || !IsClientInGame(Jockey))
	{
		PlayerJockied[Victim][0] = 0;
		PlayerJockied[Victim][1] = 0;
		JockeyRideStartTime[Victim] = 0;
		return;
	}

	UpdateJockeyRideLength(Jockey, RideLength);

	if (Victim > 0)
		CreateTimer(INF_WEAROFF_TIME, timer_EndJockeyRide, GetClientUserId(Victim));
}

public Action:event_JockeyKilled(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "userid"));

	if (Attacker == 0 || IsClientBot(Attacker) || !IsClientInGame(Attacker))
		return;

	new Victim = GetClientOfUserId(GetEventInt(event, "victim"));

	if (Victim > 0)
		CreateTimer(INF_WEAROFF_TIME, timer_EndJockeyRide, GetClientUserId(Victim));
}

// Charger events.

public Action:event_ChargerKilled(Handle:event, const String:name[], bool:dontBroadcast)
{
	int human = CheckSurvivorsHumans();
	if (StatsDisabled() || CampaignOver || human < 3)
		return Plugin_Continue;

	new Killer = GetClientOfUserId(GetEventInt(event, "attacker"));

	if (Killer == 0 || IsClientBot(Killer) || !IsClientInGame(Killer))
		return Plugin_Continue;

	new Charger = GetClientOfUserId(GetEventInt(event, "userid"));
	if (Charger <= 0)
		return Plugin_Continue;

	decl String:KillerName[MAX_LINE_WIDTH];
	new Score = 0;
	new bool:IsMatador = GetEventBool(event, "melee") && GetEventBool(event, "charging");
	new CarryVictim = ChargerCarryVictim[Charger];
	new PummelVictim = ChargerPlummelVictim[Charger];
	new SavedVictim = 0;

	ChargerCarryVictim[Charger] = 0;
	ChargerPlummelVictim[Charger] = 0;

	if (CarryVictim > 0)
	{
		if (CarryVictim != Killer)
		{
			SavedVictim = CarryVictim;
			Score += ModifyScoreDifficulty(GetConVarInt(cvar_ChargerCarry), 2, 3, TEAM_SURVIVORS);
		}
	}
	else if (PummelVictim > 0)
	{
		if (PummelVictim != Killer)
		{
			SavedVictim = PummelVictim;
			Score += ModifyScoreDifficulty(GetConVarInt(cvar_ChargerPlummel), 2, 3, TEAM_SURVIVORS);
		}
	}

	if (IsMatador)
	{
		// Give a Matador award
		Score += ModifyScoreDifficulty(GetConVarInt(cvar_Matador), 2, 3, TEAM_SURVIVORS);
	}

	decl String:ExtraSet[128];
	ExtraSet[0] = '\0';
	if (SavedVictim > 0)
		StrCat(ExtraSet, sizeof(ExtraSet), ", award_charger = award_charger + 1");
	if (IsMatador)
		StrCat(ExtraSet, sizeof(ExtraSet), ", award_matador = award_matador + 1");

	if (Score > 0 || ExtraSet[0] != '\0')
		Stats_ApplyClientScore(Killer, Score, "charger_kill", "base=l4d_stats_chargercarry_or_pummel_or_matador,difficulty", ExtraSet, false, TEAM_SURVIVORS);

	if (Score <= 0)
		return Plugin_Continue;

	UpdateMapStat("points", Score);

	new Mode = GetConVarInt(cvar_AnnounceMode);

	if (Mode)
	{
		GetClientName(Killer, KillerName, sizeof(KillerName));

		if (IsMatador)
		{
			if(IsFunGame() == 2)
				return Plugin_Continue;
			if (Mode == 1 || Mode == 2)
				StatsPrintToChat(Killer, "L4DStats_QuickChargerKillSelf", Score);
			else if (Mode == 3)
				StatsPrintToChatAll("L4DStats_QuickChargerKillAll", KillerName, Score);
		}
		else
		{
			decl String:VictimName[MAX_LINE_WIDTH], String:ChargerName[MAX_LINE_WIDTH];
			new bool:HasChargerName = IsClientConnected(Charger) && IsClientInGame(Charger);

			if (HasChargerName)
				GetClientName(Charger, ChargerName, sizeof(ChargerName));
			else
				ChargerName[0] = '\0';

			if (SavedVictim > 0 && IsClientConnected(SavedVictim) && IsClientInGame(SavedVictim))
			{
				GetClientName(SavedVictim, VictimName, sizeof(VictimName));
			}
			else
				VictimName[0] = '\0';

			if (Mode == 1 || Mode == 2)
			{
				decl String:VictimLabel[MAX_LINE_WIDTH], String:ChargerLabel[MAX_LINE_WIDTH];
				if (VictimName[0] != '\0')
					strcopy(VictimLabel, sizeof(VictimLabel), VictimName);
				else
					StatsFormatPhrase(Killer, VictimLabel, sizeof(VictimLabel), "L4DStats_ASurvivor");
				if (HasChargerName)
					strcopy(ChargerLabel, sizeof(ChargerLabel), ChargerName);
				else
					Stats_FormatInfectedClass(Killer, INF_ID_CHARGER_L4D2, ChargerLabel, sizeof(ChargerLabel));
				StatsPrintToChat(Killer, "L4DStats_ChargerSaveSelf", VictimLabel, ChargerLabel, Score);
			}
			else if (Mode == 3)
			{
				for (new i = 1; i <= MaxClients; i++)
				{
					if (!IsClientConnected(i) || !IsClientInGame(i) || IsClientBot(i))
						continue;
					decl String:VictimLabel[MAX_LINE_WIDTH], String:ChargerLabel[MAX_LINE_WIDTH];
					if (VictimName[0] != '\0')
						strcopy(VictimLabel, sizeof(VictimLabel), VictimName);
					else
						StatsFormatPhrase(i, VictimLabel, sizeof(VictimLabel), "L4DStats_ASurvivor");
					if (HasChargerName)
						strcopy(ChargerLabel, sizeof(ChargerLabel), ChargerName);
					else
						Stats_FormatInfectedClass(i, INF_ID_CHARGER_L4D2, ChargerLabel, sizeof(ChargerLabel));
					StatsPrintToChat(i, "L4DStats_ChargerSaveAll", KillerName, VictimLabel, ChargerLabel, Score);
				}
			}
		}
	}

	return Plugin_Continue;
}

public Action:event_ChargerCarryStart(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "userid"));
	new Victim = GetClientOfUserId(GetEventInt(event, "victim"));

	if (Attacker <= 0 || Victim <= 0)
		return;

	PlayerCarried[Victim][0] = 1;
	PlayerCarried[Victim][1] = Attacker;

	ChargerCarryVictim[Attacker] = Victim;
	ChargerPlummelVictim[Attacker] = 0;

	if (IsClientBot(Attacker) || !IsClientConnected(Attacker) || !IsClientInGame(Attacker))
		return;

	IncrementImpactCounter(Attacker);
}

public Action:event_ChargerCarryRelease(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	//new Attacker = GetClientOfUserId(GetEventInt(event, "userid"));
	new Victim = GetClientOfUserId(GetEventInt(event, "victim"));

	//if (Attacker == 0 || IsClientBot(Attacker) || !IsClientInGame(Attacker))
	//{
	//	ChargerCarryVictim[Attacker] = 0;
	//	PlayerCarried[Victim][0] = 0;
	//	PlayerCarried[Victim][1] = 0;
	//	return;
	//}

	if (Victim > 0)
		CreateTimer(INF_WEAROFF_TIME, timer_EndChargerCarry, GetClientUserId(Victim));
}

public Action:event_ChargerImpact(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "userid"));

	if (Attacker == 0 || IsClientBot(Attacker) || !IsClientConnected(Attacker) || !IsClientInGame(Attacker))
		return;

	//new Victim = GetClientOfUserId(GetEventInt(event, "victim"));
	IncrementImpactCounter(Attacker);
}

IncrementImpactCounter(client)
{
	if (ChargerImpactCounterTimer[client] != INVALID_HANDLE)
		CloseHandle(ChargerImpactCounterTimer[client]);

	ChargerImpactCounterTimer[client] = CreateTimer(3.0, timer_EndCharge, GetClientUserId(client));

	ChargerImpactCounter[client]++;
}

public Action:event_ChargerPummelStart(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "userid"));
	if (Attacker <= 0)
		return;

	// There is no delay on charger carry once the plummel starts
	ChargerCarryVictim[Attacker] = 0;

	new Victim = GetClientOfUserId(GetEventInt(event, "victim"));
	if (Victim <= 0)
		return;

	PlayerPlummeled[Victim][0] = 1;
	PlayerPlummeled[Victim][1] = Attacker;

	ChargerPlummelVictim[Attacker] = Victim;

	//if (Attacker == 0 || IsClientBot(Attacker) || !IsClientInGame(Attacker))
	//	return;
}

public Action:event_ChargerPummelRelease(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "userid"));
	new Victim = GetClientOfUserId(GetEventInt(event, "victim"));

	if (Attacker == 0 || IsClientBot(Attacker) || !IsClientInGame(Attacker))
	{
		if (Victim > 0)
		{
			PlayerPlummeled[Victim][0] = 0;
			PlayerPlummeled[Victim][1] = 0;
		}
		if (Attacker > 0)
			ChargerPlummelVictim[Attacker] = 0;
		return;
	}

	if (Victim > 0)
		CreateTimer(INF_WEAROFF_TIME, timer_EndChargerPlummel, GetClientUserId(Victim));
}

// Hunter events.

public Action:event_HunterRelease(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	new Player = GetClientOfUserId(GetEventInt(event, "victim"));

	if (Player > 0)
		CreateTimer(INF_WEAROFF_TIME, timer_EndHunterLunged, GetClientUserId(Player));
}

// Smoker events.

public Action:event_SmokerRelease(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	new Player = GetClientOfUserId(GetEventInt(event, "victim"));

	if (Player > 0)
		CreateTimer(INF_WEAROFF_TIME, timer_EndSmokerParalyzed, GetClientUserId(Player));
}

// L4D2 ammo upgrade deployed event.

public Action:event_UpgradePackAdded(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
		return;

	if (CurrentGamemodeID == GAMEMODE_SURVIVAL && !SurvivalStarted)
		return;

	new Player = GetClientOfUserId(GetEventInt(event, "userid"));

	if (Player == 0 || IsClientBot(Player))
		return;

	new Score = GetConVarInt(cvar_AmmoUpgradeAdded);

	if (Score > 0)
		Score = ModifyScoreDifficulty(Score, 2, 3, TEAM_SURVIVORS);

	Stats_ApplyClientScore(Player, Score, "upgrade_pack_added", "base=l4d_stats_amupgrade,difficulty", ", award_upgrades_added = award_upgrades_added + 1", false, TEAM_SURVIVORS);

	if (Score > 0)
	{
		new Mode = GetConVarInt(cvar_AnnounceMode);

		if (!Mode)
			return;

		new EntityID = GetEventInt(event, "upgradeid");
		decl String:ModelName[128];
		GetEntPropString(EntityID, Prop_Data, "m_ModelName", ModelName, sizeof(ModelName));
		new UpgradeType = 0;

		if (StrContains(ModelName, "incendiary_ammo", false) >= 0)
			UpgradeType = 1;
		else if (StrContains(ModelName, "exploding_ammo", false) >= 0)
			UpgradeType = 2;

		if (Mode == 1 || Mode == 2)
			StatsPrintToChat(Player, UpgradeType == 1 ? "L4DStats_DeployIncendiarySelf" : (UpgradeType == 2 ? "L4DStats_DeployExplosiveSelf" : "L4DStats_DeployUnknownSelf"), Score);
		else if (Mode == 3)
		{
			decl String:PlayerName[MAX_LINE_WIDTH];
			GetClientName(Player, PlayerName, sizeof(PlayerName));
			StatsPrintToChatAll(UpgradeType == 1 ? "L4DStats_DeployIncendiaryAll" : (UpgradeType == 2 ? "L4DStats_DeployExplosiveAll" : "L4DStats_DeployUnknownAll"), PlayerName, Score);
		}
	}
}

// L4D2 gascan pour completed event.

public Action:event_GascanPoured(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
		return;

	new Player = GetClientOfUserId(GetEventInt(event, "userid"));

	if (Player == 0 || IsClientBot(Player))
		return;

	new Score = GetConVarInt(cvar_GascanPoured);

	if (Score > 0)
		Score = ModifyScoreDifficulty(Score, 2, 3, TEAM_SURVIVORS);

	if(IsFunGame() > 1)
	{
		Score = 0;
		//return Plugin_Continue;
	}
	Stats_ApplyClientScore(Player, Score, "gascan_poured", "base=l4d_stats_gascanpour,difficulty", ", award_gascans_poured = award_gascans_poured + 1", false, TEAM_SURVIVORS);

	if (Score > 0)
	{
		new Mode = GetConVarInt(cvar_AnnounceMode);

		if (Mode == 1 || Mode == 2)
			StatsPrintToChat(Player, "L4DStats_GasCanPouredSelf", Score);
		else if (Mode == 3)
		{
			decl String:PlayerName[MAX_LINE_WIDTH];
			GetClientName(Player, PlayerName, sizeof(PlayerName));
			StatsPrintToChatAll("L4DStats_GasCanPouredAll", PlayerName, Score);
		}
	}
}

// Achievement earned.

/*
56 - Helping Hand
57 - Field Medic
58 - Pharm-Assist
59 - My Bodyguard
60 - Dead Stop
61 - Crownd
62 - Untouchables
63 -
64 - Drag and Drop
65 - Blind Luck
66 - Akimbo Assassin
67 -
68 - Hero Closet
69 - Hunter Punter
70 - Tongue Twister
71 - No Smoking Section
72 -
73 - 101 Cremations
74 - Do Not Disturb
75 - Man Vs Tank
76 - TankBusters
77 - Safety First
78 - No-one Left Behind
79 -
80 -
81 - Unbreakable
82 - Witch Hunter
83 - Red Mist
84 - Pyrotechnician
85 - Zombie Genocidest
86 - Dead Giveaway
87 - Stand Tall
88 -
89 -
90 - Zombicidal Maniac
91 - What are you trying to Prove?
92 -
93 - Nothing Special
94 - Burn the Witch
95 - Towering Inferno
96 - Spinal Tap
97 - Stomach Upset
98 - Brain Salad
99 - Jump Shot
100 - Mercy Killer
101 - Back 2 Help
102 - Toll Collector
103 - Dead Baron
104 - Grim Reaper
105 - Ground Cover
106 - Clean Kill
107 - Big Drag
108 - Chain Smoker
109 - Barf Bagged
110 - Double Jump
111 - All 4 Dead
112 - Dead Wreckening
113 - Lamb 2 Slaughter
114 - Outbreak
*/

public Action:event_Achievement(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
	{
		return;
	}

	new Player = GetClientOfUserId(GetEventInt(event, "player"));
	new Achievement = GetEventInt(event, "achievement");

	if (IsClientBot(Player))
	{
		return;
	}

	if (DEBUG)
	{
		LogMessage("Achievement earned: %i", Achievement);
	}
}

// Saferoom door opens.

public Action:event_DoorOpen(Handle:event, const String:name[], bool:dontBroadcast)
{
	if(MapTimingBlocked || MapTimingStartTime != 0.0 || !GetEventBool(event, "checkpoint") || !GetEventBool(event, "closed") || CurrentGamemodeID == GAMEMODE_SURVIVAL || StatsDisabled())
	{
		MapTimingBlocked = true;
		return Plugin_Continue;
	}

	StartMapTiming();
	Isstart = true;
	NewPlayerBonus_AnnounceRoundStart();

	return Plugin_Continue;
}

public Action:event_StartAreaPre(Handle:event, const String:name[], bool:dontBroadcast)
{
	if(CurrentGamemodeID != GAMEMODE_SURVIVAL && !StatsDisabled())
		Stats_OpenStartGrantedSupportItemWindow();

	return Plugin_Continue;
}

public Action:event_StartArea(Handle:event, const String:name[], bool:dontBroadcast)
{
	if(CurrentGamemodeID != GAMEMODE_SURVIVAL && !StatsDisabled())
		g_bStatsPlaytimeStarted = true;

	if(CurrentGamemodeID != GAMEMODE_SURVIVAL && !StatsDisabled())
	{
		Stats_RecordStartGrantedSupportItems();
		NewPlayerBonus_AnnounceRoundStart();
	}

	if(MapTimingBlocked || MapTimingStartTime != 0.0 || CurrentGamemodeID == GAMEMODE_SURVIVAL || StatsDisabled())
	{
		MapTimingBlocked = true;
		return Plugin_Continue;
	}
	StartMapTiming();
	Isstart = true;
	NewPlayerBonus_AnnounceRoundStart();

	return Plugin_Continue;
}

public Action:event_PlayerTeam(Handle:event, const String:name[], bool:dontBroadcast)
{
	if(GetEventBool(event, "isbot"))
	{
		return Plugin_Continue;
	}

	new Player = GetClientOfUserId(GetEventInt(event, "userid"));
	new NewTeam = GetEventInt(event, "team");
	//new OldTeam = GetEventInt(event, "oldteam");

	if (Player <= 0)
	{
		return Plugin_Continue;
	}

	if (NewTeam == TEAM_SURVIVORS && Stats_HasPlaytimeStarted() && !StatsDisabled())
	{
		Stats_MarkRoundParticipant(Player);
	}

	if(MapTimingBlocked || MapTimingStartTime != 0.0)
	{
		return Plugin_Continue;
	}

	decl String:PlayerID[MAX_LINE_WIDTH];
	GetClientRankAuthString(Player, PlayerID, sizeof(PlayerID));

	RemoveFromTrie(MapTimingSurvivors, PlayerID);
	RemoveFromTrie(MapTimingInfected, PlayerID);

	return Plugin_Continue;
}

// AbilityUse.

public Action:event_AbilityUse(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	new Player = GetClientOfUserId(GetEventInt(event, "userid"));
	GetClientAbsOrigin(Player, HunterPosition[Player]);

	if (!IsClientBot(Player) && GetClientInfectedType(Player) == INF_ID_BOOMER)
	{
		decl String:query[1024];
		decl String:iID[MAX_LINE_WIDTH];
		GetClientRankAuthString(Player, iID, sizeof(iID));
		Format(query, sizeof(query), "UPDATE %splayers SET infected_boomer_vomits = infected_boomer_vomits + 1 WHERE steamid = '%s'", DbPrefix, iID);
		SendSQLUpdate(query);
		UpdateMapStat("infected_boomer_vomits", 1);
		BoomerVomitUpdated[Player] = true;
	}
}

// Player got pounced.

public Action:event_PlayerPounced(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
		return;

	new Attacker = GetClientOfUserId(GetEventInt(event, "userid"));
	new Victim = GetClientOfUserId(GetEventInt(event, "victim"));

	PlayerLunged[Victim][0] = 1;
	PlayerLunged[Victim][1] = Attacker;

	if (IsClientBot(Attacker))
		return;

	new Float:PouncePosition[3];

	GetClientAbsOrigin(Attacker, PouncePosition);
	new PounceDistance = RoundToNearest(GetVectorDistance(HunterPosition[Attacker], PouncePosition));

	if (PounceDistance < MinPounceDistance)
		return;

	new Dmg = RoundToNearest((((PounceDistance - float(MinPounceDistance)) / float(MaxPounceDistance - MinPounceDistance)) * float(MaxPounceDamage)) + 1);
	new DmgCap = GetConVarInt(cvar_HunterDamageCap);

	if (Dmg > DmgCap)
		Dmg = DmgCap;

	new PerfectDmgLimit = GetConVarInt(cvar_HunterPerfectPounceDamage);
	new NiceDmgLimit = GetConVarInt(cvar_HunterNicePounceDamage);

	UpdateHunterDamage(Attacker, Dmg);

	if (Dmg < NiceDmgLimit && Dmg < PerfectDmgLimit)
		return;

	new Mode = GetConVarInt(cvar_AnnounceMode);

	decl String:AttackerName[MAX_LINE_WIDTH];
	GetClientName(Attacker, AttackerName, sizeof(AttackerName));
	decl String:VictimName[MAX_LINE_WIDTH];
	GetClientName(Victim, VictimName, sizeof(VictimName));

	new Score = 0;
	new bool:IsPerfectPounce = false;
	decl String:ExtraSet[128];

	if (Dmg >= PerfectDmgLimit)
	{
		IsPerfectPounce = true;
		Score = GetConVarInt(cvar_HunterPerfectPounceSuccess);
		Format(ExtraSet, sizeof(ExtraSet), ", award_pounce_perfect = award_pounce_perfect + 1");

		if (EnableSounds_Hunter_Perfect && GetConVarBool(cvar_SoundsEnabled))
			EmitSoundToAll(StatsSound_Hunter_Perfect);
	}
	else
	{
		Score = GetConVarInt(cvar_HunterNicePounceSuccess);
		Format(ExtraSet, sizeof(ExtraSet), ", award_pounce_nice = award_pounce_nice + 1");
	}

	Stats_ApplyClientScore(Attacker, Score, IsPerfectPounce ? "hunter_perfect_pounce" : "hunter_nice_pounce", "base=l4d_stats_hunterpouncesuccess,distance", ExtraSet, false, TEAM_INFECTED);
	decl String:MapPoints[32];
	Stats_GetMapPointsFieldForTeam(TEAM_INFECTED, MapPoints, sizeof(MapPoints));
	UpdateMapStat(MapPoints, Score);

	if (Mode == 1 || Mode == 2)
		StatsPrintToChat(Attacker, IsPerfectPounce ? "L4DStats_PerfectPounceSelf" : "L4DStats_NicePounceSelf", VictimName, Score);
	else if (Mode == 3)
		StatsPrintToChatAll(IsPerfectPounce ? "L4DStats_PerfectPounceAll" : "L4DStats_NicePounceAll", AttackerName, VictimName, Score);
}

// Revive friendly code.

public Action:event_RevivePlayer(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	if (CurrentGamemodeID == GAMEMODE_SURVIVAL && !SurvivalStarted)
		return;

	if (!Stats_IsRpgRoundValid())
		return;

	if (GetEventBool(event, "ledge_hang"))
		return;

	new Savior = GetClientOfUserId(GetEventInt(event, "userid"));
	new Victim = GetClientOfUserId(GetEventInt(event, "subject"));
	new Mode = GetConVarInt(cvar_AnnounceMode);

	if (Savior == Victim)
		return;

	if (!Stats_TryConsumeSupportRoundAward(Savior, Victim, SupportReviveAwardCount))
		return;

	decl String:SaviorName[MAX_LINE_WIDTH];
	GetClientName(Savior, SaviorName, sizeof(SaviorName));

	decl String:VictimName[MAX_LINE_WIDTH];
	GetClientName(Victim, VictimName, sizeof(VictimName));
	decl String:VictimID[MAX_LINE_WIDTH];
	GetClientRankAuthString(Victim, VictimID, sizeof(VictimID));

	new Score = ModifyScoreDifficulty(GetConVarInt(cvar_Revive), 2, 3, TEAM_SURVIVORS);
	Score = NewPlayerBonus_ApplyScoreMultiplier(Savior, Score);

	decl String:ScoreFormula[MAX_MESSAGE_WIDTH];
	Format(ScoreFormula, sizeof(ScoreFormula), "base=l4d_stats_revive,difficulty,target=%s,newbie_multiplier", VictimID);
	Stats_ApplyClientScore(Savior, Score, "revive_teammate", ScoreFormula, ", award_revive = award_revive + 1", true, TEAM_SURVIVORS);
	QuarterRank_RecordField(Savior, "award_revive", 1);

	if (Score > 0)
	{
		if (Mode == 1 || Mode == 2)
			StatsPrintToChat(Savior, "L4DStats_ReviveTeammateSelf", VictimName, Score);
		else if (Mode == 3)
			StatsPrintToChatAll("L4DStats_ReviveTeammateAll", SaviorName, VictimName, Score);
	}
}

/*
L4D1:

56 - Helping Hand
57 - Field Medic
58 - Pharm-Assist
59 - My Bodyguard
60 - Dead Stop
61 - Crownd
62 - Untouchables
63 -
64 - Drag and Drop
65 - Blind Luck
66 - Akimbo Assassin
67 -
68 - Hero Closet
69 - Hunter Punter
70 - Tongue Twister
71 - No Smoking Section
72 -
73 - 101 Cremations
74 - Do Not Disturb
75 - Man Vs Tank
76 - TankBusters
77 - Safety First
78 - No-one Left Behind
79 -
80 -
81 - Unbreakable
82 - Witch Hunter
83 - Red Mist
84 - Pyrotechnician
85 - Zombie Genocidest
86 - Dead Giveaway
87 - Stand Tall
88 -
89 -
90 - Zombicidal Maniac
91 - What are you trying to Prove?
92 -
93 - Nothing Special
94 - Burn the Witch
95 - Towering Inferno
96 - Spinal Tap
97 - Stomach Upset
98 - Brain Salad
99 - Jump Shot
100 - Mercy Killer
101 - Back 2 Help
102 - Toll Collector
103 - Dead Baron
104 - Grim Reaper
105 - Ground Cover
106 - Clean Kill
107 - Big Drag
108 - Chain Smoker
109 - Barf Bagged
110 - Double Jump
111 - All 4 Dead
112 - Dead Wreckening
113 - Lamb 2 Slaughter
114 - Outbreak
*/


/*
L4D2:
0 - End of Campaign (Not 100% Sure)
7 - End of Level (Not 100% Sure)
8 - End of Level (Not 100% Sure)
17 - Kill Tank
22 - Random Director Mob
23 - End of Level (Not 100% Sure)
40 - End of Campaign (Not 100% Sure)
67 - Protect Friendly
68 - Give Pain Pills
69 - Give Adrenaline
70 - Give Heatlh (Heal using Med Pack)
71 - End of Level (Not 100% Sure)
72 - End of Campaign (Not 100% Sure)
75 - Save Friendly from Ledge Grasp
76 - Save Friendly from Special Infected
80 - Hero Closet Rescue Survivor
81 - Kill Tank with no deaths
84 - Team Kill
85 - Incap Friendly
86 - Left Friendly for Dead
87 - Friendly Fire
89 - Incap Friendly
95 - Let infected in safe room
99 - Round Restart (All Dead)
*/

// Miscellaneous events and awards. See specific award for info.

public Action:event_Award_L4D2(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
	{
		return;
	}

	new PlayerID = GetEventInt(event, "userid");

	if (!PlayerID)
	{
		return;
	}

	new User = GetClientOfUserId(PlayerID);

	if (IsClientBot(User))
	{
		return;
	}

	new SubjectID = GetEventInt(event, "subjectentid");
	new Mode = GetConVarInt(cvar_AnnounceMode);
	decl String:UserName[MAX_LINE_WIDTH];
	GetClientName(User, UserName, sizeof(UserName));

	new Recipient;
	decl String:RecipientName[MAX_LINE_WIDTH];

	new Score = 0;
	new String:AwardSQL[128];
	new AwardID = GetEventInt(event, "award");

	//StatsPrintToChat(User, "[TEST] Your actions gave you award (ID = %i)", AwardID);

	if (AwardID == 67) // Protect friendly
	{
		Recipient = Stats_ClientFromEntityOrUserId(SubjectID);

		if (!Stats_IsSurvivorHuman(User) || !Stats_IsSurvivorHuman(Recipient) || User == Recipient)
		{
			return;
		}

		if (!Stats_IsRpgRoundValid())
		{
			return;
		}

		ProtectedFriendlyCounter[User]++;

		if (TimerProtectedFriendly[User] != INVALID_HANDLE)
		{
			CloseHandle(TimerProtectedFriendly[User]);
			TimerProtectedFriendly[User] = INVALID_HANDLE;
		}

		new Handle:Pack = CreateDataPack();
		WritePackCell(Pack, GetClientUserId(User));
		WritePackCell(Pack, ProtectedFriendlyRoundToken);
		TimerProtectedFriendly[User] = CreateTimer(3.0, timer_ProtectedFriendly, Pack, TIMER_DATA_HNDL_CLOSE);

		return;
	}

	if (AwardID == 68) // Pills given
	{
		if (!SubjectID)
		{
			return;
		}

		if (CurrentGamemodeID == GAMEMODE_SURVIVAL && !GetConVarBool(cvar_EnableSvMedicPoints))
		{
			return;
		}

		if (!Stats_IsRpgRoundValid())
		{
			return;
		}

		Recipient = Stats_ClientFromEntityOrUserId(SubjectID);

		GivePills(User, Recipient);

		return;
	}

	if (AwardID == 69) // Adrenaline given
	{
		if (!SubjectID)
		{
			return;
		}

		if (CurrentGamemodeID == GAMEMODE_SURVIVAL && !GetConVarBool(cvar_EnableSvMedicPoints))
		{
			return;
		}

		if (!Stats_IsRpgRoundValid())
		{
			return;
		}

		Recipient = Stats_ClientFromEntityOrUserId(SubjectID);

		GiveAdrenaline(User, Recipient);

		return;
	}

	if (AwardID == 85) // Incap friendly
	{
		if (!SubjectID)
		{
			return;
		}

		Recipient = Stats_ClientFromEntityOrUserId(SubjectID);

		PlayerIncap(User, Recipient);

		return;
	}

	if (AwardID == 80) // Respawn friendly
	{
		if (!SubjectID)
		{
			return;
		}

		if (!Stats_IsRpgRoundValid())
		{
			return;
		}

		Recipient = Stats_ClientFromEntityOrUserId(SubjectID);

		if (!Stats_IsSurvivorHuman(User) || !Stats_IsSurvivorHuman(Recipient) || User == Recipient)
		{
			return;
		}

		Score = ModifyScoreDifficulty(GetConVarInt(cvar_Rescue), 2, 3, TEAM_SURVIVORS);
		Score = NewPlayerBonus_ApplyScoreMultiplier(User, Score);
		GetClientName(Recipient, RecipientName, sizeof(RecipientName));
		Format(AwardSQL, sizeof(AwardSQL), ", award_rescue = award_rescue + 1");
		UpdateMapStat("points", Score);

		if (Score > 0)
		{
			if (Mode == 1 || Mode == 2)
			{
				StatsPrintToChat(User, "L4DStats_RescueClosetSelf", RecipientName, Score);
			}
			else if (Mode == 3)
			{
				StatsPrintToChatAll("L4DStats_RescueClosetAll", UserName, RecipientName, Score);
			}
		}
	}
	else if (AwardID == 81) // Kill Tank with no deaths
	{
		Score = ModifyScoreDifficulty(0, 1, 1, TEAM_SURVIVORS);
		Format(AwardSQL, sizeof(AwardSQL), ", award_tankkillnodeaths = award_tankkillnodeaths + 1");
	}
// Moved to event_PlayerDeath
//	else if (AwardID == 84 && !CampaignOver) // Team kill
//	{
//		if (!SubjectID)
//			return;
//
//		Recipient = GetClientOfUserId(GetClientUserId(SubjectID));
//
//		Format(AwardSQL, sizeof(AwardSQL), ", award_teamkill = award_teamkill + 1");
//		Score = ModifyScoreDifficultyNR(GetConVarInt(cvar_FKill), 2, 4, TEAM_SURVIVORS);
//		Score = Score * -1;
//
//		if (Mode == 1 || Mode == 2)
//			StatsPrintToChat(User, "You have {lightgreen}LOST {green}%i {default}points for {lightgreen}Team Killing!", Score);
//		else if (Mode == 3)
//			StatsPrintToChatAll("{olive}%s {default}has {lightgreen}LOST {green}%i {default}points for {lightgreen}Team Killing!", UserName, Score);
//	}
	else if (AwardID == 86) // Left friendly for dead
	{
		Format(AwardSQL, sizeof(AwardSQL), ", award_left4dead = award_left4dead + 1");
		Score = ModifyScoreDifficulty(0, 1, 1, TEAM_SURVIVORS);
	}
	else if (AwardID == 95) // Let infected in safe room
	{
		Format(AwardSQL, sizeof(AwardSQL), ", award_letinsafehouse = award_letinsafehouse + 1");

		Score = 0;
		if (GetConVarBool(cvar_EnableNegativeScore))
			Score = ModifyScoreDifficultyNR(GetConVarInt(cvar_InSafeRoom), 2, 4, TEAM_SURVIVORS);
		else
			Mode = 0;

		if (Mode == 1 || Mode == 2)
			StatsPrintToChat(User, "L4DStats_InfectedEnteredSafeRoomPenaltySelf", Score);
		else if (Mode == 3)
			StatsPrintToChatAll("L4DStats_InfectedEnteredSafeRoomPenaltyAll", UserName, Score);

		Score = Score * -1;
	}
	else if (AwardID == 99) // Round restart
	{
		UpdateMapStat("restarts", 1);
		if(!Isstart)
			return;
		Score=200;
		if (!GetConVarBool(cvar_EnableNegativeScore))
			return;
		if (AnneMultiPlayerMode() || (FindConVar("survivor_limit").IntValue > 2)){
			Score = 200;
		}
		else {
			Score= 0;
		}
		if(IsFunGame())
		{
			Score = 0;
			//return Plugin_Continue;
		}
		if(IsAnne() == 2)
		{
			Score = RoundToFloor(view_as<float>(Score) * 0.4);			
		}
		if (Mode && Score > 0)
			StatsPrintToChat(User, "L4DStats_AllSurvivorsLostRoundPenalty", Score);
		Mode=0;
		Score = Score * -1;
		Isstart=false;
	}
	else
	{
//StatsPrintToChat(User, "[DEBUG] event_Award => %i", AwardID);
		return;
	}

	new String:ScoreReason[MAX_LINE_WIDTH] = "";
	new String:ScoreFormula[MAX_MESSAGE_WIDTH] = "";
	if (Score != 0)
	{
		if (AwardID == 80)
		{
			strcopy(ScoreReason, sizeof(ScoreReason), "rescue_closet");
			Format(ScoreFormula, sizeof(ScoreFormula), "base=l4d_stats_rescue,difficulty,subject=%i,newbie_multiplier", SubjectID);
		}
		else if (AwardID == 95)
		{
			strcopy(ScoreReason, sizeof(ScoreReason), "infected_in_saferoom_penalty");
			strcopy(ScoreFormula, sizeof(ScoreFormula), "base=l4d_stats_insaferoom,difficulty,negative_score");
		}
		else if (AwardID == 99)
		{
			strcopy(ScoreReason, sizeof(ScoreReason), "round_restart_penalty");
			strcopy(ScoreFormula, sizeof(ScoreFormula), "base=l4d_stats_restart_or_anne_restart,difficulty,negative_score");
		}
		else
		{
			strcopy(ScoreReason, sizeof(ScoreReason), "achievement_score");
			Format(ScoreFormula, sizeof(ScoreFormula), "award_id=%i", AwardID);
		}
	}
	Stats_ApplyClientScore(User, Score, ScoreReason, ScoreFormula, AwardSQL, false, TEAM_SURVIVORS);
	if (AwardID == 80)
		QuarterRank_RecordField(User, "award_rescue", 1);
	else if (AwardID == 86)
		QuarterRank_RecordField(User, "award_left4dead", 1);
	else if (AwardID == 95)
		QuarterRank_RecordField(User, "award_letinsafehouse", 1);

}

// Scavenge halftime code.

public Action:event_ScavengeHalftime(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CampaignOver)
		return;

	if (MapRecords_GetPolicy() == MAP_RECORD_POLICY_HISTORY && MapTimingStartTime > 0.0)
		StopMapTimingWithOptions(false, true);

	CampaignOver = true;

	new maxplayers = MaxClients;

	for (new i = 1; i <= maxplayers; i++)
	{
		if (IsClientConnected(i) && IsClientInGame(i) && !IsClientBot(i))
		{
			switch (GetClientTeam(i))
			{
				case TEAM_SURVIVORS:
					InterstitialPlayerUpdate(i);
				case TEAM_INFECTED:
					DoInfectedFinalChecks(i);
			}
		}
	}
}

// Survival started code.

public Action:event_SurvivalStart(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	SurvivalStart();
}

public SurvivalStart()
{
	UpdateMapStat("restarts", 1);
	SurvivalStarted = true;
	g_bStatsPlaytimeStarted = true;
	MapTimingStartTime = 0.0;
	MapTimingBlocked = false;
	StartMapTiming();
}

// Car alarm triggered code.
// ====================================================================================================
// Hook Events (L4D2)
// ====================================================================================================

public Action:event_CarAlarm(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CurrentGamemodeID == GAMEMODE_SURVIVAL || !GetConVarBool(cvar_EnableNegativeScore))
		return;

	new Score = ModifyScoreDifficultyNR(GetConVarInt(cvar_CarAlarm), 2, 3, TEAM_SURVIVORS);
	UpdateMapStat("caralarm", 1);

	if (Score <= 0)
		return;

	int attacker = GetClientOfUserId(GetEventInt(event, "userid"));
	new Mode = GetConVarInt(cvar_AnnounceMode);
	Score*=2;

	if (IsClientConnected(attacker) && IsClientInGame(attacker) && !IsClientBot(attacker) && GetClientTeam(attacker) == TEAM_SURVIVORS)
	{
		Stats_ApplyClientScore(attacker, Score * (-1), "car_alarm_penalty", "base=l4d_stats_caralarm*2,difficulty,negative_score", "", false, TEAM_SURVIVORS);

		if (Mode)
			StatsPrintToChatAll("L4DStats_AlarmCarPenalty", attacker, Score);
	}
}

// Reset Witch existence in the world when a new one is created.

public Action:event_WitchSpawn(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	WitchExists = true;
}

// Witch was crowned!

public Action:event_WitchCrowned(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled() || CurrentGamemodeID == GAMEMODE_SURVIVAL)
		return;

	if (!Stats_IsRpgRoundValid())
		return;

	new Killer = GetClientOfUserId(GetEventInt(event, "userid"));
	new bool:Crowned = GetEventBool(event, "oneshot");

	if (Crowned && Killer > 0 && !IsClientBot(Killer) && IsClientConnected(Killer) && IsClientInGame(Killer))
	{
		new Score = ModifyScoreDifficulty(GetConVarInt(cvar_WitchCrowned), 2, 3, TEAM_SURVIVORS);
		if(IsWitchParty())
		{
			Score = RoundToCeil(Score / 2.0);
		}
		if(IsFunGame())
		{
			Score = 0;
			//return Plugin_Continue;
		}

		Stats_ApplyClientScore(Killer, Score, "witch_crowned", "base=l4d_stats_witchcrowned,difficulty", ", award_witchcrowned = award_witchcrowned + 1", false, TEAM_SURVIVORS);

		if (Score > 0 && GetConVarInt(cvar_AnnounceMode))
		{
			decl String:Name[MAX_LINE_WIDTH];
			GetClientName(Killer, Name, sizeof(Name));

			StatsPrintToChatTeam(TEAM_SURVIVORS, "L4DStats_WitchCrownReward", Name, Score);
		}
	}
}

// Witch was disturbed!

public Action:event_WitchDisturb(Handle:event, const String:name[], bool:dontBroadcast)
{
	if (StatsDisabled())
		return;

	if (WitchExists)
	{
		WitchDisturb = true;

		if (!GetEventInt(event, "userid"))
			return;

		new User = GetClientOfUserId(GetEventInt(event, "userid"));

		if (IsClientBot(User))
			return;

		decl String:UserID[MAX_LINE_WIDTH];
		GetClientRankAuthString(User, UserID, sizeof(UserID));

			decl String:query[1024];
			Format(query, sizeof(query), "UPDATE %splayers SET award_witchdisturb = award_witchdisturb + 1 WHERE steamid = '%s'", DbPrefix, UserID);
			SendSQLUpdate(query);
			QuarterRank_RecordField(User, "award_witchdisturb", 1);
		}
	}
