#if defined _infected_control_wave_control_included
    #endinput
#endif
#define _infected_control_wave_control_included

// 波控制：负责开波、诱敌分批控制、自动刷特窗口以及暂停恢复。
// 重构后使用 WaveDecider 进行决策，本模块只负责执行。

static int AntiBait_ComputeLureCount(int &outHunter, int &outSmoker)
{
    outHunter = 0;
    outSmoker = 0;
    if (gCV.iSiLimit <= 1 || gCV.AllCharger.BoolValue)
        return 0;

    int waveNumber = gST.waveIndex + 1;
    int aiBudget = Traitor_AdjustWaveSpawnBudget(gCV.iSiLimit, waveNumber);
    int slotsLeft = gCV.iSiLimit - gST.totalSI;
    if (aiBudget < slotsLeft)
        slotsLeft = aiBudget;
    if (slotsLeft <= 1)
        return 0;

    // 诱敌数量按特感上限 / 4 向上取整，且至少保留 1 个名额给后续主力波。
    int wantLure = (gCV.iSiLimit + 3) / 4;
    if (wantLure > slotsLeft - 1)
        wantLure = slotsLeft - 1;
    if (wantLure <= 0)
        return 0;

    RecalcSiCapFromAlive(false);
    int availHunter = CheckClassEnabled(view_as<int>(SI_Hunter)) ? gST.siCap[view_as<int>(SI_Hunter) - 1] : 0;
    int availSmoker = CheckClassEnabled(view_as<int>(SI_Smoker)) ? gST.siCap[view_as<int>(SI_Smoker) - 1] : 0;
    if (availHunter < 0) availHunter = 0;
    if (availSmoker < 0) availSmoker = 0;

    int availTotal = availHunter + availSmoker;
    if (availTotal <= 0)
        return 0;

    int total = (wantLure < availTotal) ? wantLure : availTotal;
    bool hunterFirst = (GetRandomInt(0, 1) == 0);
    for (int i = 0; i < total; i++)
    {
        bool pickHunter = ((i % 2) == 0) ? hunterFirst : !hunterFirst;
        if (pickHunter && outHunter < availHunter)
            outHunter++;
        else if (outSmoker < availSmoker)
            outSmoker++;
        else if (outHunter < availHunter)
            outHunter++;
    }
    return outHunter + outSmoker;
}

int AntiBait_StartLurePhase(float now)
{
    int hunterCount = 0;
    int smokerCount = 0;
    int totalLure = AntiBait_ComputeLureCount(hunterCount, smokerCount);
    if (totalLure <= 0)
        return 0;

    AntiBait_EndLurePhase(false);
    ClearPathCache();
    ResetWaveClassSpawnCounts();

    gQ.spawn.Clear();
    Queue_SyncSizes();
    gST.siQueueCount = 0;

    int hLeft = hunterCount;
    int sLeft = smokerCount;
    bool nextHunter = (GetRandomInt(0, 1) == 0);
    while (hLeft > 0 || sLeft > 0)
    {
        if (nextHunter && hLeft > 0)
        {
            SpawnQueue_Push(view_as<int>(SI_Hunter));
            hLeft--;
        }
        else if (sLeft > 0)
        {
            SpawnQueue_Push(view_as<int>(SI_Smoker));
            sLeft--;
        }
        else if (hLeft > 0)
        {
            SpawnQueue_Push(view_as<int>(SI_Hunter));
            hLeft--;
        }
        nextHunter = !nextHunter;
    }

    gST.siQueueCount = SpawnQueue_Length();
    if (gST.siQueueCount > gCV.iSiLimit)
        gST.siQueueCount = gCV.iSiLimit;

    gST.lureActive = true;
    gST.lureStartTime = now;
    gST.lurePlannedCount = totalLure;
    gST.lurePendingSpawns = gST.siQueueCount;
    gST.lureSpawnedCount = 0;
    gST.lureReleasedSpawnedCount = 0;

    gST.targetSurvivor = Tactical_ResolveWaveTarget();
    SpawnAttempts_OnWaveTargetSelected(gST.targetSurvivor);
    Debug_Print("[LURE] dispatched total=%d (H=%d S=%d) timeout=%.1fs",
        totalLure, hunterCount, smokerCount, gCV.fAntiBaitLureTimeout);
    return totalLure;
}

void AntiBait_EndLurePhase(bool captureForWave)
{
    bool wasActive = gST.lureActive;
    gST.lureReleasedSpawnedCount = (captureForWave && wasActive) ? gST.lureSpawnedCount : 0;

    if (wasActive)
    {
        gQ.spawn.Clear();
        Queue_SyncSizes();
        gST.siQueueCount = 0;
    }

    gST.lureActive = false;
    gST.lureStartTime = 0.0;
    gST.lurePlannedCount = 0;
    gST.lurePendingSpawns = 0;
    gST.lureSpawnedCount = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        gST.lureInfected[i] = false;
        gST.lureInfectedUserId[i] = 0;
    }

    AnneAI_ClearAllLureSafe();
}

void AntiBait_OnLureUnpause(float pausedFor)
{
    if (!gST.lureActive || pausedFor <= 0.0)
        return;

    gST.lureStartTime += pausedFor;
    float remain = gCV.fAntiBaitLureTimeout - (GetGameTime() - gST.lureStartTime);
    if (remain < 1.0) remain = 1.0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (AntiBait_IsLureClient(i))
            AnneAI_SetLureStateSafe(i, true, remain + 4.0);
    }
}

bool AntiBait_IsLureClient(int client)
{
    if (!gST.lureActive || client < 1 || client > MaxClients || !gST.lureInfected[client])
        return false;

    if (!IsClientInGame(client) || !IsPlayerAlive(client)
        || GetClientUserId(client) != gST.lureInfectedUserId[client])
    {
        gST.lureInfected[client] = false;
        gST.lureInfectedUserId[client] = 0;
        return false;
    }
    return true;
}

void AntiBait_OnLureSpawnCommitted(int client)
{
    if (!gST.lureActive || gST.lurePendingSpawns <= 0)
        return;
    if (client < 1 || client > MaxClients || !IsClientInGame(client))
        return;

    gST.lurePendingSpawns--;
    gST.lureSpawnedCount++;
    gST.lureInfected[client] = true;
    gST.lureInfectedUserId[client] = GetClientUserId(client);
    AnneAI_SetLureStateSafe(client, true, gCV.fAntiBaitLureTimeout + 4.0);
    Debug_Print("[LURE] probe spawned client=%d spawned=%d/%d",
        client, gST.lureSpawnedCount, gST.lurePlannedCount);
}

void AntiBait_ClearLureClient(int client, bool releaseIfAllGone)
{
    if (client < 1 || client > MaxClients)
        return;

    bool wasLure = gST.lureInfected[client];
    gST.lureInfected[client] = false;
    gST.lureInfectedUserId[client] = 0;
    if (wasLure)
        AnneAI_SetLureStateSafe(client, false);

    if (!wasLure || !releaseIfAllGone || !gST.lureActive || gST.lurePendingSpawns > 0)
        return;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (AntiBait_IsLureClient(i))
            return;
    }
    WaveDecider_OnLureEngaged("lure_lost");
}

void StartWave()
{
    int lureAlreadySpawned = gST.lureReleasedSpawnedCount;
    gST.lureReleasedSpawnedCount = 0;
    if (gST.lureActive)
        AntiBait_EndLurePhase(false);

    // 下一次开波就是上一波的自然结算边界；首波时没有活动报告。
    WaveSpawnReport_End("next_wave");
    ClearPathCache();
    RecalcSiCapFromAlive(true);
    if (lureAlreadySpawned <= 0)
        ResetWaveClassSpawnCounts();
    Tactical_OnWaveStart();

    gST.survCount = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsValidSurvivor(i) && IsPlayerAlive(i) && gST.survCount < sizeof(gST.survIdx))
            gST.survIdx[gST.survCount++] = i;
    }

    int waveNumber = gST.waveIndex + 1;
    int aiBudget = Traitor_AdjustWaveSpawnBudget(gCV.iSiLimit, waveNumber);
    int remainingBudget = aiBudget - lureAlreadySpawned;
    if (remainingBudget < 0)
        remainingBudget = 0;
    gST.siQueueCount   += remainingBudget;

    gST.bShouldCheck = true;
    gST.waveIndex++;
    Traitor_AdvanceNoDamageWaveBlocks();
    Traitor_OnWaveReleased(gST.waveIndex);
    gST.lastWaveAvgFlow = GetSurAvrFlow();
    gST.lastSpawnSecs   = 0;
    gST.lastWaveStartTime = GetGameTime();

    if (gST.siQueueCount > gCV.iSiLimit)
        gST.siQueueCount = gCV.iSiLimit;

    FillSpawnQueueToPendingBudget(false);
    Tactical_PrioritizeBreachQueue();

    AntiBait_OnWaveStart();
    gST.targetSurvivor = Tactical_ResolveWaveTarget();
    SpawnAttempts_OnWaveTargetSelected(gST.targetSurvivor);
    WaveSpawnReport_Begin(
        gST.waveIndex, aiBudget, gST.siQueueCount, gST.lastWaveStartTime);
    WaveDecider_OnWaveStart();  // 通知波决策器
    Traitor_ActivateWaitingClients(); // 仅在新的 EarlyCheck 安全窗口晋升普通内鬼
    Debug_Print("Start wave %d", gST.waveIndex);
}

Action Timer_StartNewWave(Handle timer)
{
    if (timer != gST.hSpawn)
        return Plugin_Stop;

    gST.hSpawn = INVALID_HANDLE;
    StartWave();
    return Plugin_Stop;
}

static void ScheduleNextWave()
{
    gST.bShouldCheck = false;
    StopTrackedTimer(gST.hSpawn);
    gST.hSpawn = CreateTimer(0.1, Timer_StartNewWave, _, TIMER_FLAG_NO_MAPCHANGE);
}

Action Timer_CheckSpawnWindow(Handle timer)
{
    if (timer != gST.hCheck)
        return Plugin_Stop;

    g_fWaveCheckHeartbeat = GetGameTime();
    if (!gST.bLate)
    {
        gST.hCheck = INVALID_HANDLE;
        return Plugin_Stop;
    }

    // 暂停检查
    if (g_bPauseLib && IsInPause())
    {
        if (gST.hSpawn != INVALID_HANDLE)
        {
            gST.unpauseDelay = gCV.fSiInterval - (GetGameTime() - gST.lastWaveStartTime);
            if (gST.unpauseDelay < 0.1)
                gST.unpauseDelay = 0.1;
            StopTrackedTimer(gST.hSpawn);
            gST.bPausedSpawnTimer = true;
        }
        return Plugin_Continue;
    }

    ElevatorRide_Update(GetGameTime());
    if (ElevatorRide_IsActive())
        return Plugin_Continue;

    gST.lastSpawnSecs++;

    // 更新 Anti-Bait 状态
    AntiBait_Update();

    // 更新波决策器（核心逻辑）
    WaveDecider_Update();

    // 兼容性：保持原有的手动触发逻辑（如果波决策器未激活）
    if (!WaveDecider_IsActive() && gST.bShouldCheck && gST.hSpawn == INVALID_HANDLE)
    {
        int survivorLimit = (gCV.SurvivorLimit != null) ? gCV.SurvivorLimit.IntValue : 4;
        if (survivorLimit >= 2 && IsAnyTankOrAboveHalfSurvivorDownOrDied(1) && !DifficultyStrategy_CanEvaluateWave())
            return Plugin_Continue;

        bool reachedConfiguredSpawnTime = DifficultyStrategy_CanStartConfiguredWave();
        if (reachedConfiguredSpawnTime)
        {
            if (gST.siQueueCount == gCV.iSiLimit)
            {
                gST.lastSpawnSecs = 0;
            }
            else
            {
                Tactical_PrepareBreachWave();
                ScheduleNextWave();
            }
        }
    }

    return Plugin_Continue;
}

void PauseSpawnTimer()
{
    if (gST.hSpawn != INVALID_HANDLE)
    {
        gST.unpauseDelay = gCV.fSiInterval - (GetGameTime() - gST.lastWaveStartTime);
        if (gST.unpauseDelay < 0.1)
            gST.unpauseDelay = 0.1;
        StopTrackedTimer(gST.hSpawn);
        gST.bPausedSpawnTimer = true;
        Debug_Print("Pause spawn timer, resume after %.2f", gST.unpauseDelay);
    }
}

void UnpauseSpawnTimer(float delay)
{
    if (gST.bPausedSpawnTimer && gST.hSpawn == INVALID_HANDLE)
    {
        gST.bPausedSpawnTimer = false;
        gST.hSpawn = CreateTimer(delay, Timer_StartNewWave, _, TIMER_FLAG_NO_MAPCHANGE);
        Debug_Print("Resume spawn in %.2f", delay);
    }
}
