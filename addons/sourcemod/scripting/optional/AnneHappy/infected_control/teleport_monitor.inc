#if defined _infected_control_teleport_monitor_included
    #endinput
#endif
#define _infected_control_teleport_monitor_included

static void TeleportMonitor_ResetInvisibleTime(int client)
{
    gST.teleInvisibleSeconds[client] = 0.0;
    gST.teleLastSampleTime[client] = 0.0;
}

static void TeleportMonitor_PauseInvisibleTime(int client)
{
    // 保留已累计时间，但不把暂停到下次可计时检查的间隔算进去。
    gST.teleLastSampleTime[client] = 0.0;
}

static void TeleportMonitor_ResetAllInvisibleTime()
{
    for (int client = 1; client <= MaxClients; client++)
        TeleportMonitor_ResetInvisibleTime(client);
}

void TeleportMonitor_CancelPendingReuse()
{
    TeleportMonitor_ResetAllInvisibleTime();
    TeleportReuseQueue_Clear();
    for (int client = 1; client <= MaxClients; client++)
    {
        gST.teleReuseQueued[client] = false;
        gST.teleReuseQueuedAt[client] = 0.0;
    }
}

static void TeleportMonitor_PauseAllInvisibleTime()
{
    for (int client = 1; client <= MaxClients; client++)
        TeleportMonitor_PauseInvisibleTime(client);
}

static float TeleportMonitor_AccumulateInvisibleTime(int client, float now)
{
    float last = gST.teleLastSampleTime[client];
    if (last > 0.0 && now >= last)
        gST.teleInvisibleSeconds[client] += now - last;

    gST.teleLastSampleTime[client] = now;
    return gST.teleInvisibleSeconds[client];
}

// 传送监督（1s）：出生宽限 + 跑男/anti-bait 快通道。
Action Timer_TeleportTick(Handle timer)
{
    if (timer != gST.hTeleport)
        return Plugin_Stop;

    g_fTeleportHeartbeat = GetGameTime();
    if (!gST.bLate || !gCV.bTeleport)
    {
        TeleportMonitor_CancelPendingReuse();
        gST.hTeleport = INVALID_HANDLE;
        return Plugin_Stop;
    }

    if (g_bPauseLib && IsInPause())
    {
        TeleportMonitor_PauseAllInvisibleTime();
        return Plugin_Continue;
    }

    float now = GetGameTime();
    ElevatorRide_Update(now);
    if (ElevatorRide_IsActive())
    {
        TeleportMonitor_PauseAllInvisibleTime();
        ElevatorRide_CullLeftBehindSpecials(now);
        return Plugin_Continue;
    }

    RefreshLastGoodSurPctTick();
    // AntiBait_Update() 已在 Timer_CheckSpawnWindow 中每秒调用，此处不重复调用

    if (Survivors_AllPinnedOrDown())
    {
        TeleportMonitor_PauseAllInvisibleTime();
        return Plugin_Continue;
    }

    Visibility_EnsureCurrentEyeSnapshot();
    bool antiBaitFastTpActive = AntiBait_IsFastTeleportActive();
    bool highestSurPctReady = false;
    int highestSurPct = -1;

    for (int c = 1; c <= MaxClients; c++)
    {
        if (!IsInfectedBot(c) || !IsPlayerAlive(c)
            || IsGhost(c) || IsClientInKickQueue(c))
        {
            if (gST.teleReuseQueued[c])
                TeleportReuse_CancelClient(c, "dead_or_invalid_tick");
            TeleportMonitor_ResetInvisibleTime(c);
            continue;
        }

        int zc = GetInfectedClass(c);
        if (zc == ZC_TANK)
        {
            TeleportMonitor_ResetInvisibleTime(c);
            continue;
        }

        // 外围诱敌窗口内的诱饵特感豁免卡位传送，避免游荡放声期间被误判卡位重传。
        if (AntiBait_IsLureClient(c))
        {
            if (gST.teleReuseQueued[c])
                TeleportReuse_CancelClient(c, "lure_exempt");
            TeleportMonitor_ResetInvisibleTime(c);
            continue;
        }

        // 已在原地复用队列中等待找点的特感：防止重复入队/重复踢出，并监督失格取消与等待超时回退。
        if (gST.teleReuseQueued[c])
        {
            if (!TeleportReuseQueue_HasClient(c))
            {
                gST.teleReuseQueued[c] = false;
                gST.teleReuseQueuedAt[c] = 0.0;
            }
            else if (!gCV.bTeleportReuseEntity)
            {
                TeleportReuse_CancelClient(c, "cvar_disabled_tick");
            }
            else
            {
                float reuseOrigin[3];
                GetClientAbsOrigin(c, reuseOrigin);
                if (!highestSurPctReady)
                {
                    highestSurPct = GetHighestSurvivorFlowPercentSafe();
                    highestSurPctReady = true;
                }

                bool reuseEligible = CanReuseEntityForTeleport(c, zc, now);
                TeleportEligibility reuseElig = EvaluateTeleportEligibility(
                    c, reuseOrigin, now, highestSurPct, false);
                if (!reuseEligible || reuseElig != TeleportEligible_Allow)
                {
                    TeleportReuse_CancelClient(c, "lost_eligibility_tick");
                    // 仍满足传送条件、只是失去“原地复用”资格（掉血/着火/冷却等）时保留累计隐身时间，
                    // 下一次巡检直接走 Kick 重刷；真正交战/需暂停时才清零或暂停。
                    if (reuseElig == TeleportEligible_Pause || reuseElig == TeleportEligible_Allow)
                        TeleportMonitor_PauseInvisibleTime(c);
                    else
                        TeleportMonitor_ResetInvisibleTime(c);
                    continue;
                }

                if (gST.teleReuseQueuedAt[c] > 0.0
                    && (now - gST.teleReuseQueuedAt[c]) >= TELEPORT_REUSE_WAIT_TIMEOUT)
                {
                    float invisSecs = gST.teleInvisibleSeconds[c];
                    TeleportReuse_CancelClient(c, "wait_timeout_tick");
                    Teleport_ExecuteKickFallback(c, zc, invisSecs, now, false, "reuse-timeout");
                    continue;
                }

                continue;
            }
        }

        if (TeleportState_IsInSpawnGrace(c, now))
        {
            TeleportMonitor_ResetInvisibleTime(c);
            continue;
        }

        float origin[3];
        GetClientAbsOrigin(c, origin);
        bool vis = IsPosVisibleSDK(origin, true);
        if (vis)
        {
            float invisibleSecs = gST.teleInvisibleSeconds[c];
            if (invisibleSecs >= 5.0)
                LogMsg("[TP] %N visible again (reset elapsed=%.2f)", c, invisibleSecs);

            TeleportMonitor_ResetInvisibleTime(c);
            continue;
        }

        if (!highestSurPctReady)
        {
            highestSurPct = GetHighestSurvivorFlowPercentSafe();
            highestSurPctReady = true;
        }

        // 单次巡检合并距离、最高进度与控人/Spitter 保护判定，避免与
        // CanBeTeleport / AntiBait_ShouldFastTeleport 重复计算。
        TeleportEligibility eligibility = EvaluateTeleportEligibility(
            c, origin, now, highestSurPct, false);
        if (eligibility == TeleportEligible_Reset)
        {
            TeleportMonitor_ResetInvisibleTime(c);
            continue;
        }
        if (eligibility == TeleportEligible_Pause)
        {
            TeleportMonitor_PauseInvisibleTime(c);
            continue;
        }

        float invisibleSecs = TeleportMonitor_AccumulateInvisibleTime(c, now);

        if (zc == view_as<int>(SI_Smoker))
        {
            if (!IsSmokerReadyToAttack(c))
            {
                int elapsedWhole = RoundToFloor(invisibleSecs);
                if (elapsedWhole > 0 && elapsedWhole % 5 == 0)
                    LogMsg("[TP] smoker %N: ability not ready -> skip teleport (elapsed=%.2f)", c, invisibleSecs);
                continue;
            }
        }

        float needSecs = float(gCV.iTeleportCheckTime);
        bool runnerFastPath = (gST.bPickRushMan
            && TeleportQueue_Length() == 0
            && TeleportReuseQueue_Length() == 0);
        if (runnerFastPath && gCV.fTeleportRunnerFast > 0.0 && gCV.fTeleportRunnerFast < needSecs)
            needSecs = gCV.fTeleportRunnerFast;
        if (antiBaitFastTpActive && gCV.fAntiBaitFastTeleport < needSecs)
            needSecs = gCV.fAntiBaitFastTeleport;
        if (needSecs < MIN_TELEPORT_SECONDS) needSecs = MIN_TELEPORT_SECONDS;

        if (invisibleSecs >= needSecs)
        {
            if (zc >= 1 && zc <= SI_COUNT)
            {
                int userid = GetClientUserId(c);
                if (gCV.bTeleportReuseEntity && userid > 0
                    && CanReuseEntityForTeleport(c, zc, now))
                {
                    TeleportReuseQueue_Push(userid, zc, now);
                    gST.teleReuseQueued[c] = true;
                    gST.teleReuseQueuedAt[c] = now;

                    float born = g_LastSpawnTime[c];
                    float age = born > 0.0 ? now - born : -1.0;
                    LogMsg("[TP REUSE] enqueue %N userid=%d class=%s invisible=%.2f age=%.2f grace=%.2f%s (queue=%d totalSI=%d)",
                           c, userid, g_sInfectedClassNames[zc], invisibleSecs,
                           age, gCV.fTeleportSpawnGrace,
                           runnerFastPath ? " (runner-fast)" : "",
                           TeleportReuseQueue_Length(), gST.totalSI);
                }
                else
                {
                    Teleport_ExecuteKickFallback(
                        c, zc, invisibleSecs, now, runnerFastPath,
                        gCV.bTeleportReuseEntity ? "reuse-ineligible" : "reuse-disabled");
                }
            }
        }
    }

    int oldTarget = gST.targetSurvivor;
    int newTarget = Tactical_ResolveRuntimeTarget();
    if (newTarget != oldTarget)
    {
        gST.targetSurvivor = newTarget;
        SpawnAttempts_OnTargetChanged(newTarget);
        Debug_Print("[TARGET] runtime change old=%d new=%d; all directed bands reset",
            oldTarget, newTarget);
    }
    return Plugin_Continue;
}
