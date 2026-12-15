#if defined _infected_control_spawn_attempts_included
    #endinput
#endif
#define _infected_control_spawn_attempts_included

// 本文件只做“一次尝试”的执行层：
// - TryNormalSpawnOnce：从普通刷特队列取一个 class，找点并生成。
// - TryTeleportSpawnOnce：从传送队列取一个 class，按 teleportMode 找点并生成。
// - FallbackDirectorPos：职业范围内的 NavArea 全部失败后，对导演 API 点执行同帧安全检查。
//
// 选类、队列补位、波释放时机不在这里改；分别看 class_queue.inc、wave_decider.inc、wave_control.inc。
// 找点质量和性能不在这里改；看 spawn_core.inc / spawn_score.inc。

static int ResolveFallbackTarget(int target)
{
    int tgt = target;
    if (!IsValidSurvivor(tgt) || !IsPlayerAlive(tgt))
        tgt = GetHighestFlowSurvivorSafe();

    if (!IsValidSurvivor(tgt) || !IsPlayerAlive(tgt))
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsValidSurvivor(i) && IsPlayerAlive(i))
            {
                tgt = i;
                break;
            }
        }
    }

    return (IsValidSurvivor(tgt) && IsPlayerAlive(tgt)) ? tgt : 0;
}

static bool DirectorFallback_IsWithinTeamDistance(
    const float pos[3], float &teamMinDistance)
{
    float distanceSq = GetMinLiveEyeDistSquaredToAnySurvivor(pos);
    if (distanceSq >= 1.0e19)
    {
        teamMinDistance = -1.0;
        return false;
    }

    teamMinDistance = SquareRoot(distanceSq);
    return distanceSq <= DIRECTOR_FALLBACK_MAX_TEAM_DISTANCE
        * DIRECTOR_FALLBACK_MAX_TEAM_DISTANCE;
}

static bool DirectorFallback_HasTeamPath(const float pos[3], int target)
{
    // 2000u 是全队最近直线距离上限。绕路按完整搜索范围核验，优先选定目标。
    float range = gCV.fSpawnMax * NAV_PATH_DISTANCE_SCALE;
    if (PathPenalty_NoBuild(pos, target, range, gCV.fSpawnMax) == 0.0)
        return true;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == target || !IsValidSurvivor(i) || !IsPlayerAlive(i) || L4D_IsPlayerIncapacitated(i))
            continue;
        float eye[3];
        GetClientEyePosition(i, eye);
        if (GetVectorDistance(pos, eye) <= DIRECTOR_FALLBACK_MAX_TEAM_DISTANCE
            && PathPenalty_NoBuild(pos, i, range, gCV.fSpawnMax) == 0.0)
            return true;
    }
    return false;
}

static bool SpawnAttempts_IsFallbackPointSafeBeforeCreate(
    float pos[3], bool teleportMode, int target, float &teamMinDistance)
{
    float directExclusion = FloatMax(
        NAV_CANDIDATE_TEAM_EXCLUSION, gCV.fSpawnMin);
    if (teleportMode)
        directExclusion = FloatMax(directExclusion, gCV.fTeleportSpawnMin);
    float requestExclusion = directExclusion + NAV_CANDIDATE_LANDING_MARGIN;
    if (GetMinEyeDistSquaredToAnySurvivor(pos)
        < requestExclusion * requestExclusion)
    {
        return false;
    }

    if (!PassMinSeparation(pos))
        return false;

    Visibility_RefreshEyeSnapshot();
    int rayMode = GetEffectiveVisibilityRayMode();
    float queryPos[3];
    queryPos[0] = pos[0];
    queryPos[1] = pos[1];
    queryPos[2] = pos[2];
    float landingPos[3];
    if (Visibility_TestPointSafetyEx(
            pos, L4D2Direct_GetTerrorNavArea(queryPos), teleportMode, rayMode,
            landingPos)
        != AnneSpawnSafety_Safe)
    {
        return false;
    }
    float landingMin = pos[2] - landingPos[2] > MAX_SAME_AREA_DROP_Z
        ? requestExclusion : directExclusion;
    float landingDistance;
    if (!Visibility_PassesLandingDistance(landingPos, landingMin)
        || !DirectorFallback_IsWithinTeamDistance(landingPos, landingDistance)
        || !PassMinSeparation(landingPos)
        || !Visibility_HasLandingSupport(landingPos)
        || IsSpawnPointInHurtTrigger(landingPos)
        || !DirectorFallback_HasTeamPath(landingPos, target))
        return false;

    pos = landingPos;
    teamMinDistance = landingDistance;
    return true;
}

static bool FallbackDirectorPos(int zc, int target, int tries,
                                bool teleportMode, float outPos[3])
{
    int tgt = ResolveFallbackTarget(target);
    if (tgt <= 0)
    {
        Debug_Print("[FALLBACK API] no valid survivor to reference, abort");
        return false;
    }
    float apiStart = GetEngineTime();
    bool apiHit = L4D_GetRandomPZSpawnPosition(tgt, zc, tries, outPos);
    SpawnPerf_RecordFallbackApiMs((GetEngineTime() - apiStart) * 1000.0, apiHit, zc);
    float teamMinDistance = -1.0;
    bool withinDistance = apiHit
        && DirectorFallback_IsWithinTeamDistance(outPos, teamMinDistance);
    bool safePoint = withinDistance
        && SpawnAttempts_IsFallbackPointSafeBeforeCreate(
            outPos, teleportMode, tgt, teamMinDistance);
    if (apiHit && !withinDistance)
    {
        SpawnPerf_Log(
            "[SpawnPerf][DirectorCap] stage=request class=%s result=rejected teamMinDistance=%.1f cap=%.1f pos=(%.1f %.1f %.1f) target=%d tries=%d",
            g_sInfectedClassNames[zc], teamMinDistance,
            DIRECTOR_FALLBACK_MAX_TEAM_DISTANCE,
            outPos[0], outPos[1], outPos[2], tgt, tries);
    }
    Debug_Print(
        "[FALLBACK API] class=%s target=%d tries=%d result=%s teamMinDistance=%.1f cap=%.1f pos=(%.1f %.1f %.1f)",
        g_sInfectedClassNames[zc], tgt, tries,
        !apiHit ? "miss" : (!withinDistance ? "cap_reject"
            : (safePoint ? "hit" : "safety_reject")),
        teamMinDistance, DIRECTOR_FALLBACK_MAX_TEAM_DISTANCE,
        outPos[0], outPos[1], outPos[2]);
    return safePoint;
}

static int GetAreaIndexForSpawnPoint(const float pos[3])
{
    Address nav = L4D_GetNearestNavArea(pos, 120.0, false, false, false, TEAM_INFECTED);
    if (nav == Address_Null)
        return -1;

    return GetAreaIndexByNavID_Int(L4D_GetNavAreaID(nav));
}

// 导演兜底点无论成功还是失败都短冷却同一个 NavArea：成功是为了分散，
// 失败是为了下一档不要立刻再撞同一片区域。两种情况用同一个时长，因此
// 这里不再接收 success 参数（历史版本的 if/else 两个分支完全相同）。
static void RecordDirectorSpawnResult(const float pos[3])
{
    int areaIdx = GetAreaIndexForSpawnPoint(pos);
    if (areaIdx < 0)
        return;

    TouchNavCooldown(areaIdx, GetGameTime(), NAV_CD_SECS);
}

#define ASSAULT_BURST_FOLLOWUP_DELAY 0.25
#define ASSAULT_BURST_TAIL_DELAY     0.60

static Handle g_hAssaultBurstTimer = null;
static float g_fAssaultBurstLastSpawn = 0.0;
static bool g_bAssaultBurstDirty = false;

void AssaultBurst_Reset()
{
    StopTrackedTimer(g_hAssaultBurstTimer);
    g_fAssaultBurstLastSpawn = 0.0;
    g_bAssaultBurstDirty = false;
}

static Action Timer_AssaultBurst(Handle timer)
{
    if (timer != g_hAssaultBurstTimer)
        return Plugin_Stop;

    g_hAssaultBurstTimer = null;
    bool executed = false;

    if (g_bAssaultBurstDirty)
    {
        L4D2_StartAssault();
        g_bAssaultBurstDirty = false;
        executed = true;
    }

    float remaining = g_fAssaultBurstLastSpawn + ASSAULT_BURST_TAIL_DELAY - GetGameTime();
    if (remaining > 0.0)
    {
        float delay = (remaining < ASSAULT_BURST_FOLLOWUP_DELAY)
            ? remaining
            : ASSAULT_BURST_FOLLOWUP_DELAY;
        g_hAssaultBurstTimer = CreateTimer(delay, Timer_AssaultBurst, _, TIMER_FLAG_NO_MAPCHANGE);
        return Plugin_Stop;
    }

    if (!executed)
        L4D2_StartAssault();
    g_fAssaultBurstLastSpawn = 0.0;
    g_bAssaultBurstDirty = false;
    return Plugin_Stop;
}

static void TriggerAssaultBurst()
{
    g_fAssaultBurstLastSpawn = GetGameTime();
    if (g_hAssaultBurstTimer != null && !IsValidHandle(g_hAssaultBurstTimer))
        g_hAssaultBurstTimer = null;
    if (g_hAssaultBurstTimer != null)
    {
        g_bAssaultBurstDirty = true;
        return;
    }

    L4D2_StartAssault();
    // Preserve one delayed pulse for a single spawn. Later spawns coalesce
    // into the same dirty flag and are serviced at most once per interval.
    g_bAssaultBurstDirty = true;
    g_hAssaultBurstTimer = CreateTimer(
        ASSAULT_BURST_FOLLOWUP_DELAY,
        Timer_AssaultBurst,
        _,
        TIMER_FLAG_NO_MAPCHANGE);
}

static Action Timer_LogSpawnedSIState(Handle timer, any userid)
{
    if (gCV.iDebugMode <= 0)
        return Plugin_Stop;

    int client = GetClientOfUserId(userid);
    if (!IsInfectedBot(client))
    {
        Debug_Print("[SPAWN STATE] userid=%d no longer a valid infected bot", userid);
        return Plugin_Stop;
    }

    float pos[3];
    GetClientAbsOrigin(client, pos);

    float vel[3];
    GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", vel);
    float speed = GetVectorLength(vel);

    Address nav = L4D_GetNearestNavArea(pos, 120.0, false, false, false, TEAM_INFECTED);
    int navid = (nav != Address_Null) ? L4D_GetNavAreaID(nav) : -1;
    float pathPenalty = PathPenalty_NoBuild(pos, gST.targetSurvivor, gCV.fSpawnMax, gCV.fSpawnMax);
    int ground = GetEntPropEnt(client, Prop_Send, "m_hGroundEntity");

    Debug_Print("[SPAWN STATE] %s idx=%d ghost=%d alive=%d move=%d ground=%d speed=%.1f nav=%d path=%s stuck=%d pos=(%.1f %.1f %.1f)",
                g_sInfectedClassNames[GetInfectedClass(client)], client,
                IsGhost(client) ? 1 : 0,
                IsPlayerAlive(client) ? 1 : 0,
                view_as<int>(GetEntityMoveType(client)),
                ground, speed, navid,
                (pathPenalty == 0.0) ? "ok" : "fail",
                WillStuck(pos) ? 1 : 0,
                pos[0], pos[1], pos[2]);

    return Plugin_Stop;
}

static int g_iNormalSearchBand[SI_COUNT];
static int g_iTeleportSearchBand[SI_COUNT];
// 有向 Nav 分层搜索周期的起始时间（0=未开始）。超过
// inf_spawn_nav_band_timeout 直接跳到 Director 兜底档，防止尾段软化后
// 海量后方候选把兜底拖到永远轮不上（如 c2m4_barns@90/95）。
static float g_fNormalBandWalkStart[SI_COUNT];
static float g_fTeleportBandWalkStart[SI_COUNT];

// 普通队列独立计时，原地复用与 Kick 重刷共用传送进度。只有完整的
// Nav + 两档 Director 都失败才增加 delay，跨帧等待、换档和轮转不算失败。
enum struct SpawnRetryState
{
    float delay;
    float retryAfter;
    float nextNavCheck;
    int targetNav;
    int deferTick;

    void Reset()
    {
        this.delay = 0.0;
        this.retryAfter = 0.0;
        this.nextNavCheck = 0.0;
        this.targetNav = -1;
        this.deferTick = -1;
    }

    void Schedule(float now, int navId)
    {
        this.delay = this.delay > 0.0
            ? FloatMin(1.0, this.delay * 2.0) : gCV.fSpawnFailedCycleRetry;
        this.retryAfter = now + this.delay;
        this.nextNavCheck = now + 0.1;
        this.targetNav = navId;
    }

    bool Deferred(int zc, bool teleportMode)
    {
        if (this.deferTick == GetGameTickCount())
            return true;
        if (this.retryAfter <= 0.0)
            return false;

        // 退避期间最多每 0.1 秒查一次脚下 Nav，避免每帧每次轮转都查询。
        float now = GetGameTime();
        if (now < this.retryAfter && now < this.nextNavCheck)
            return true;

        int navId = SpawnAttempts_GetCurrentTargetNavId(zc, teleportMode);
        if (navId > 0 && this.targetNav > 0 && navId != this.targetNav)
        {
            this.Reset();
            return false;
        }
        if (now < this.retryAfter)
        {
            this.nextNavCheck = now + 0.1;
            return true;
        }
        this.retryAfter = 0.0;
        return false;
    }
}

static SpawnRetryState g_NormalRetry[SI_COUNT];
static SpawnRetryState g_TeleportRetry[SI_COUNT];

bool SpawnAttempts_IsFullRetry(int zc, bool teleportMode)
{
    return teleportMode ? g_TeleportRetry[zc - 1].delay > 0.0
                        : g_NormalRetry[zc - 1].delay > 0.0;
}

static int g_iNormalDirectedTarget[SI_COUNT];
static bool g_bNormalDirectedTargetTried[SI_COUNT][MAXPLAYERS + 1];
static bool g_bDirectedTargetTried[MAXPLAYERS + 1];
static int g_iNormalDirectedRetargets[SI_COUNT];
// 传送队列所有职业都没有活体额度时的整体退避截止时间：在此之前不再
// 逐帧 peek/rotate 传送队列，避免 hasSpawnWork 常驻 true 把帧循环空转。
static float g_fTeleportQueueBlockedUntil = 0.0;

#define NORMAL_DIRECTED_RETARGET_LIMIT     3
#define TELEPORT_QUEUE_BLOCKED_RETRY       1.0
#define TELEPORT_REUSE_WAIT_TIMEOUT        6.0
#define TELEPORT_REUSE_PATH_INVALIDATE_TTL 2.0

static bool SpawnAttempts_HasReachedAliveLimit(int zc)
{
    return HasReachedLimit(zc);
}

bool SpawnAttempts_IsTeleportQueueBlocked(float now)
{
    return g_fTeleportQueueBlockedUntil > 0.0 && now < g_fTeleportQueueBlockedUntil;
}

// “临时态”客户端：已被拒绝等待踢出，或已进入踢出队列（传送/内鬼刷新踢出）。
// 这些实体只在 commit/death 时增减计数，任何全图清点（RecalcSiCapFromAlive
// 等）都必须跳过，否则会被计入两次。当前刷特路径已改为创建即提交，不再有
// pending 校验窗口，因此这里只识别踢出队列中的实体。
bool SpawnAttempts_IsTransientSpawnClient(int client)
{
    if (client <= 0 || client > MaxClients)
        return false;
    return IsClientInGame(client) && IsClientInKickQueue(client);
}

static bool SpawnAttempts_HasReachedWaveLimit(int zc)
{
    return HasReachedWaveClassLimit(zc);
}

static int DoSpawnAt(const float pos[3], int zc,
                     bool enforceMinDistance = true)
{
    if (enforceMinDistance)
    {
        float minDistSq = gCV.fSpawnMin * gCV.fSpawnMin;
        if (GetMinEyeDistSquaredToAnySurvivor(pos) < minDistSq)
        {
            Debug_Print("[SPAWN BLOCK] too close (< SpawnMin=%.1f) at (%.1f %.1f %.1f)",
                        gCV.fSpawnMin, pos[0], pos[1], pos[2]);
            return 0;
        }
    }

    int idx = L4D2_SpawnSpecial(zc, pos, NULL_VECTOR);
    if (idx > 0)
    {
        TeleportState_StampSpawn(idx, "spawn_created");
        Debug_Print("[SPAWN CREATED] %s idx=%d request=(%.1f %.1f %.1f)",
            g_sInfectedClassNames[zc], idx, pos[0], pos[1], pos[2]);
        return idx;
    }

    Debug_Print("[SPAWN FAIL] %s at (%.1f %.1f %.1f) -> idx=%d",
        g_sInfectedClassNames[zc], pos[0], pos[1], pos[2], idx);
    return 0;
}

static void SpawnAttempts_CommitSpawn(
    int client, int zc, bool teleportMode, bool fallback,
    WaveSpawnMode mode, float spawnCallMs, const float requestedPos[3],
    int targetSurvivor, float minRange, float maxRange, int areaIdx,
    SpawnScoreDbg score)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return;

    int droppedClass;
    if (teleportMode)
        TeleportQueue_DropHead(droppedClass);
    else
        SpawnQueue_DropHead(droppedClass);

    float now = GetGameTime();
    if (fallback)
    {
        WaveSpawnReport_RecordFallback(
            zc, client, mode, spawnCallMs, requestedPos,
            minRange, maxRange, targetSurvivor);
        RecordDirectorSpawnResult(requestedPos);
    }
    else
    {
        WaveSpawnReport_RecordScored(
            zc, client, mode, spawnCallMs, requestedPos,
            minRange, maxRange, score, targetSurvivor);
        LogChosenSpawnScore(zc, score);
        if (areaIdx >= 0)
            TouchNavCooldown(areaIdx, now, NAV_CD_SECS);
    }

    float actualPos[3];
    actualPos[0] = requestedPos[0];
    actualPos[1] = requestedPos[1];
    actualPos[2] = requestedPos[2];
    GetClientAbsOrigin(client, actualPos);

    SpawnAttempts_RememberActualSpawn(client, requestedPos);
    TeleportState_StampSpawn(client, "spawn_commit");
    g_LastSpawnOkTime = now;
    InvalidateBucketShareCache();
    SpawnSearch_InvalidateFrameCache();
    // 刷出会改变 owner 的剩余名额：先给导向目标记一笔待锁定预留，再让容量缓存
    // 失效，同一帧内后续刷出才能看到新的剩余名额。团队参与集合只看存活/可动，
    // 与容量无关，这里不需要让它失效（否则每次 commit 都重收集、抖动快照指纹）。
    SpawnTarget_ReserveFor(client, zc, targetSurvivor);
    SpawnTarget_InvalidateCapacityCache();
    gST.siAlive[zc - 1]++;
    gST.totalSI++;

    if (teleportMode)
    {
        gST.teleportFallbackCycles[zc - 1] = 0;
        g_TeleportRetry[zc - 1].Reset();
        SpawnAttempts_ResetTeleportProgressFromKickQueue(zc);
    }
    else
    {
        if (gST.siQueueCount > 0)
            gST.siQueueCount--;
        MarkWaveClassSpawned(zc);
        Tactical_OnClassSpawned(zc);
        gST.normalFallbackCycles[zc - 1] = 0;
        SpawnAttempts_ResetNormalProgress(zc);
    }

    TriggerAssaultBurst();
    Debug_Print(
        "[SPAWN OK] %s idx=%d committed immediately request=(%.1f %.1f %.1f) actual=(%.1f %.1f %.1f) delta=%.1f",
        g_sInfectedClassNames[zc], client,
        requestedPos[0], requestedPos[1], requestedPos[2],
        actualPos[0], actualPos[1], actualPos[2],
        GetVectorDistance(requestedPos, actualPos));
    if (gCV.iDebugMode > 0)
    {
        CreateTimer(0.15, Timer_LogSpawnedSIState,
            GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
    }

    int committedUserid = GetClientUserId(client);
    if (committedUserid > 0
        && g_hSpawnCommittedForward != INVALID_HANDLE)
    {
        Call_StartForward(g_hSpawnCommittedForward);
        Call_PushCell(committedUserid);
        Call_Finish();
    }
}

static void SpawnAttempts_RememberActualSpawn(int client,
                                              const float requestedPos[3])
{
    float actualPos[3];
    actualPos[0] = requestedPos[0];
    actualPos[1] = requestedPos[1];
    actualPos[2] = requestedPos[2];
    if (client > 0 && client <= MaxClients && IsClientInGame(client))
        GetClientAbsOrigin(client, actualPos);

    RememberSpawn(actualPos);
}

static bool SelectTacticalNormalQueueHead(int &want)
{
    int guard = SpawnQueue_Length();
    while (guard-- > 0 && SpawnQueue_Peek(want))
    {
        bool supportBlocked = IsSupportGateClassInt(want) && SupportRestrictionActive();
        bool tacticalBlocked = IsSupportGateClassInt(want) && !Tactical_CanReleaseSupport(want);
        if (!supportBlocked && !tacticalBlocked)
            return true;

        SpawnQueue_RotateHead(want);
        Debug_Print("[QUEUE DEFER] %s support=%d tactical=%d",
                    g_sInfectedClassNames[want], supportBlocked ? 1 : 0, tacticalBlocked ? 1 : 0);
    }

    want = 0;
    return false;
}

void SpawnAttempts_ResetSearchProgress()
{
    for (int i = 0; i < SI_COUNT; i++)
    {
        g_iNormalSearchBand[i] = 0;
        g_iTeleportSearchBand[i] = 0;
        g_fNormalBandWalkStart[i] = 0.0;
        g_fTeleportBandWalkStart[i] = 0.0;
        gST.normalFallbackCycles[i] = 0;
        gST.teleportFallbackCycles[i] = 0;
        g_NormalRetry[i].Reset();
        g_TeleportRetry[i].Reset();
    }
    g_fTeleportQueueBlockedUntil = 0.0;
    SpawnSearch_Reset();
}

static void SpawnAttempts_ResetDirectedTargets(int target)
{
    for (int client = 1; client <= MaxClients; client++)
        g_bDirectedTargetTried[client] = false;
    if (target > 0 && target <= MaxClients)
        g_bDirectedTargetTried[target] = true;

    for (int idx = 0; idx < SI_COUNT; idx++)
    {
        g_iNormalDirectedTarget[idx] = target;
        g_iNormalDirectedRetargets[idx] = 0;
        for (int client = 1; client <= MaxClients; client++)
            g_bNormalDirectedTargetTried[idx][client] = false;
        if (target > 0 && target <= MaxClients)
            g_bNormalDirectedTargetTried[idx][target] = true;
    }
}

void SpawnAttempts_OnWaveTargetSelected(int target)
{
    SpawnAttempts_ResetDirectedTargets(target);
    SpawnAttempts_ResetSearchProgress();
}

void SpawnAttempts_OnTargetChanged(int target)
{
    SpawnAttempts_ResetDirectedTargets(target);
    SpawnAttempts_ResetSearchProgress();
}

static bool SpawnAttempts_TryAlternateDirectedTarget(int zc,
                                                     bool teleportMode,
                                                     bool restartRound)
{
    int idx = zc - 1;
    if (idx < 0 || idx >= SI_COUNT)
        return false;
    if (!SpawnAccel_CanUseGraphCandidates())
        return false;
    if (!teleportMode
        && !restartRound
        && g_iNormalDirectedRetargets[idx] >= NORMAL_DIRECTED_RETARGET_LIMIT)
    {
        return false;
    }

    int currentTarget = teleportMode
        ? gST.targetSurvivor : g_iNormalDirectedTarget[idx];
    if (restartRound)
    {
        if (teleportMode)
        {
            for (int client = 1; client <= MaxClients; client++)
                g_bDirectedTargetTried[client] = false;
            if (currentTarget > 0 && currentTarget <= MaxClients)
                g_bDirectedTargetTried[currentTarget] = true;
        }
        else
        {
            g_iNormalDirectedRetargets[idx] = 0;
            for (int client = 1; client <= MaxClients; client++)
                g_bNormalDirectedTargetTried[idx][client] = false;
            if (currentTarget > 0 && currentTarget <= MaxClients)
                g_bNormalDirectedTargetTried[idx][currentTarget] = true;
        }
    }

    int bestTarget = -1;
    int fallbackTarget = -1;
    int bestCoverage = restartRound ? -1 : 0;
    float pathLimit = SpawnAccel_GetCandidatePathLimit();
    float minTeamDistance = FloatMax(
        NAV_CANDIDATE_TEAM_EXCLUSION, gCV.fSpawnMin);
    for (int client = 1; client <= MaxClients; client++)
    {
        bool targetTried = teleportMode
            ? g_bDirectedTargetTried[client]
            : g_bNormalDirectedTargetTried[idx][client];
        if (targetTried || !IsEligibleSpawnTarget(client)
            || SpawnTarget_IsAtCapacity(client))
        {
            continue;
        }
        if (fallbackTarget <= 0)
            fallbackTarget = client;

        int targetNavId;
        if (!SpawnAccel_GetClientNavId(client, targetNavId))
            continue;

        int prepareStatus = SpawnAccel_PrepareTargetCandidates(
            client, NAV_CANDIDATE_RESULT_TTL);
        // 备用快照尚未就绪时让当前目标继续走 Director，不能无限等在兜底之前。
        if (prepareStatus <= 0)
            continue;

        int page[1];
        float distances[1];
        float resultAgeMs;
        int totalInRange;
        int count = AnneSpawn_NavCandidatesCollect(
            client, targetNavId,
            0.0, pathLimit, pathLimit, minTeamDistance,
            NAV_CANDIDATE_RESULT_TTL, 0,
            page, distances, sizeof(page),
            resultAgeMs, totalInRange);
        if (count < 0 || totalInRange <= bestCoverage)
            continue;

        bestTarget = client;
        bestCoverage = totalInRange;
    }

    // A full failed Nav + Director cycle means the current target is exhausted.
    // Even when alternate coverage is still empty/not ready, rotate to another
    // eligible survivor so its directed candidate set can be rebuilt on retry.
    if (bestTarget <= 0 && restartRound)
    {
        bestTarget = fallbackTarget;
        bestCoverage = 0;
    }
    if (bestTarget <= 0)
        return false;

    if (teleportMode)
    {
        gST.targetSurvivor = bestTarget;
        g_bDirectedTargetTried[bestTarget] = true;
        SpawnAttempts_ResetTeleportProgress(zc);
    }
    else
    {
        g_iNormalDirectedTarget[idx] = bestTarget;
        g_bNormalDirectedTargetTried[idx][bestTarget] = true;
        g_iNormalDirectedRetargets[idx]++;
        // 完整周期换人后由 ScheduleFullRetry 统一重置距离档，保留累计退避。
        if (!restartRound)
            SpawnAttempts_ResetNormalProgress(zc);
    }
    Debug_Print("[TARGET] directed %s retarget class=%s old=%d new=%d candidates=%d mode=%s normalRetargets=%d/%d",
        restartRound ? "full-cycle" : "coverage",
        g_sInfectedClassNames[zc], currentTarget, bestTarget, bestCoverage,
        teleportMode ? "teleport" : "normal",
        g_iNormalDirectedRetargets[idx], NORMAL_DIRECTED_RETARGET_LIMIT);
    return true;
}

static void SpawnAttempts_ResetNormalProgress(int zc)
{
    int idx = zc - 1;
    if (idx < 0 || idx >= SI_COUNT)
        return;

    g_iNormalSearchBand[idx] = 0;
    g_fNormalBandWalkStart[idx] = 0.0;
    g_NormalRetry[idx].Reset();
    SpawnSearch_ResetClass(zc, false);
}

static void SpawnAttempts_ResetTeleportProgress(int zc)
{
    int idx = zc - 1;
    if (idx < 0 || idx >= SI_COUNT)
        return;

    g_iTeleportSearchBand[idx] = 0;
    g_fTeleportBandWalkStart[idx] = 0.0;
    g_TeleportRetry[idx].Reset();
    SpawnSearch_ResetClass(zc, true);
}

// 原地复用队列与 Kick 重刷队列共用同一职业的 teleport 搜索进度（游标/距离档/重试时钟）。
// 任一侧只在另一侧没有同职业待处理条目时才清零进度，避免互相把对方的跨帧找点打回起点。
static void SpawnAttempts_ResetTeleportProgressFromReuse(int zc)
{
    if (TeleportQueue_HasClass(zc))
        return;
    SpawnAttempts_ResetTeleportProgress(zc);
}

static void SpawnAttempts_ResetTeleportProgressFromKickQueue(int zc)
{
    if (TeleportReuseQueue_HasClass(zc))
        return;
    SpawnAttempts_ResetTeleportProgress(zc);
}

// 兜底时钟：本搜索周期从第一次尝试起计时；超时且仍停留在 Nav 分层档时，
// 直接推进到 Director 兜底档。周期在成功刷出/完整重试调度时重置。
static void SpawnAttempts_ApplyBandWalkTimeout(int zc, bool teleportMode, int &band)
{
    if (gCV.fSpawnNavBandTimeout <= 0.0)
        return;
    int idx = zc - 1;
    if (idx < 0 || idx >= SI_COUNT || band >= TACTICAL_BAND_STAGES)
        return;

    float now = GetGameTime();
    float start = teleportMode
        ? g_fTeleportBandWalkStart[idx] : g_fNormalBandWalkStart[idx];
    if (start <= 0.0 || start > now)
    {
        if (teleportMode)
            g_fTeleportBandWalkStart[idx] = now;
        else
            g_fNormalBandWalkStart[idx] = now;
        return;
    }

    if (now - start > gCV.fSpawnNavBandTimeout)
    {
        Debug_Print("[SPAWN TIMEOUT] class=%s mode=%s band-walk %.2fs > %.2fs at band=%d; jump to Director fallback stage",
                    g_sInfectedClassNames[zc], teleportMode ? "teleport" : "normal",
                    now - start, gCV.fSpawnNavBandTimeout, band);
        band = TACTICAL_BAND_STAGES;
        SpawnSearch_ResetClass(zc, teleportMode);
    }
}

static bool SpawnAttempts_AdvanceToUsableBand(int zc, bool teleportMode, int &band)
{
    while (band < TACTICAL_BAND_STAGES)
    {
        float minRange;
        float maxRange;
        Tactical_GetDistanceBand(zc, band, teleportMode, minRange, maxRange);
        if (maxRange > minRange + 0.01)
            return true;
        band++;
    }
    return false;
}

static int SpawnAttempts_ResolveCommitTarget(int searchTarget, const SpawnScoreDbg score)
{
    if (score.ownerClient > 0 && IsEligibleSpawnTarget(score.ownerClient)
        && !SpawnTarget_IsAtCapacity(score.ownerClient))
    {
        return score.ownerClient;
    }
    return searchTarget;
}

static int SpawnAttempts_GetSearchTarget(int zc, bool teleportMode)
{
    int idx = zc - 1;
    if (idx < 0 || idx >= SI_COUNT)
        return 0;

    int target = teleportMode
        ? gST.targetSurvivor : g_iNormalDirectedTarget[idx];
    if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
        target = ResolveFallbackTarget(gST.targetSurvivor);
    return target;
}

static int SpawnAttempts_GetCurrentTargetNavId(int zc, bool teleportMode)
{
    int target = SpawnAttempts_GetSearchTarget(zc, teleportMode);
    if (!IsValidSurvivor(target) || !IsPlayerAlive(target))
        return -1;

    float survivorPos[3];
    GetClientAbsOrigin(target, survivorPos);
    Address nav = L4D2Direct_GetTerrorNavArea(survivorPos);
    if (nav == Address_Null)
    {
        nav = L4D_GetNearestNavArea(
            survivorPos, 120.0, false, false, false, TEAM_INFECTED);
    }
    return nav == Address_Null ? -1 : L4D_GetNavAreaID(nav);
}

static void SpawnAttempts_ScheduleFullRetry(int zc, bool teleportMode)
{
    int idx = zc - 1;
    float now = GetGameTime();
    int targetNavId = SpawnAttempts_GetCurrentTargetNavId(zc, teleportMode);
    if (teleportMode)
    {
        g_iTeleportSearchBand[idx] = 0;
        g_fTeleportBandWalkStart[idx] = 0.0;
        g_TeleportRetry[idx].Schedule(now, targetNavId);
    }
    else
    {
        g_iNormalSearchBand[idx] = 0;
        g_fNormalBandWalkStart[idx] = 0.0;
        g_NormalRetry[idx].Schedule(now, targetNavId);
    }
    SpawnSearch_ResetClass(zc, teleportMode);
    Debug_Print("[SPAWN RETRY] class=%s mode=%s nav=%d delay=%.2f",
        g_sInfectedClassNames[zc], teleportMode ? "teleport" : "normal",
        targetNavId, teleportMode ? g_TeleportRetry[idx].delay : g_NormalRetry[idx].delay);
}

static int SpawnAttempts_RotatePendingNormalClass(int zc)
{
    int length = SpawnQueue_Length();
    if (length <= 1)
        return length;

    int moved = 0;
    int head;
    while (moved < length && SpawnQueue_Peek(head) && head == zc)
    {
        SpawnQueue_RotateHead(head);
        moved++;
    }
    return moved;
}

static int SpawnAttempts_RotatePendingTeleportClass(int zc)
{
    int length = TeleportQueue_Length();
    if (length <= 1)
        return length;

    int moved = 0;
    int head;
    while (moved < length && TeleportQueue_Peek(head) && head == zc)
    {
        TeleportQueue_DropHead(head);
        TeleportQueue_Push(head);
        moved++;
    }
    return moved;
}

bool TryNormalSpawnOnce(int &deferred)
{
    int want = 0;
    if (!SelectTacticalNormalQueueHead(want))
    {
        deferred = SpawnQueue_Length();
        return false;
    }
    int searchIdx = want - 1;

    if (SpawnAttempts_HasReachedAliveLimit(want))
    {
        Debug_Print("[SPAWN DROP] class=%s reached alive-cap, drop head", g_sInfectedClassNames[want]);
        SpawnQueue_DropHead(want);
        gST.normalFallbackCycles[want - 1] = 0;
        SpawnAttempts_ResetNormalProgress(want);
        return false;
    }
    if (SpawnAttempts_HasReachedWaveLimit(want))
    {
        Debug_Print("[SPAWN DROP] class=%s reached wave-cap, drop head", g_sInfectedClassNames[want]);
        SpawnQueue_DropHead(want);
        gST.normalFallbackCycles[want - 1] = 0;
        SpawnAttempts_ResetNormalProgress(want);
        return false;
    }

    if (!PassDeathCooldown(want) && !ShouldRelaxDeathCD())
    {
        deferred += SpawnAttempts_RotatePendingNormalClass(want);
        SpawnAttempts_ResetNormalProgress(want);
        Debug_Print("[QUEUE ROTATE] %s under death-cooldown, rotate to tail", g_sInfectedClassNames[want]);
        return false;
    }
    if (g_NormalRetry[searchIdx].Deferred(want, false))
    {
        deferred += SpawnAttempts_RotatePendingNormalClass(want);
        return false;
    }
    int searchTarget = SpawnAttempts_GetSearchTarget(want, false);
    if (searchTarget <= 0)
    {
        deferred += SpawnAttempts_RotatePendingNormalClass(want);
        return false;
    }

    float minRange;
    float maxRange;
    SpawnAttempts_AdvanceToUsableBand(want, false, g_iNormalSearchBand[searchIdx]);
    SpawnAttempts_ApplyBandWalkTimeout(want, false, g_iNormalSearchBand[searchIdx]);
    if (g_iNormalSearchBand[searchIdx] < TACTICAL_BAND_STAGES)
    {
        int band = g_iNormalSearchBand[searchIdx];
        Tactical_GetDistanceBand(want, band, false, minRange, maxRange);
        float graphScanMinRange = Tactical_GetDistanceBandScanMin(
            want, band, false);

        float pos[3];
        int areaIdx = -1;
        SpawnScoreDbg bestDbg;
        SpawnSearchResult searchResult = FindSpawnPosViaNavAreaStep(
            want, searchTarget, minRange, maxRange,
            graphScanMinRange, false, pos, areaIdx, bestDbg);
        if (searchResult == SpawnSearch_Pending)
        {
            g_NormalRetry[searchIdx].deferTick = GetGameTickCount();
            deferred += SpawnAttempts_RotatePendingNormalClass(want);
            return false;
        }

        deferred = 0;
        bool ok = (searchResult == SpawnSearch_Found);
        if (!ok)
        {
            g_iNormalSearchBand[searchIdx]++;
            SpawnAttempts_RotatePendingNormalClass(want);
            return false;
        }

        // FindSpawnPos 只返回当前 tick 完成 safety/path/评分的候选，无需再次
        // 遍历生还者做距离与可见性复查。
        float spawnCallStart = GetEngineTime();
        int spawnedClient = DoSpawnAt(pos, want, false);
        float spawnCallMs = (GetEngineTime() - spawnCallStart) * 1000.0;
        bool spawnOk = (spawnedClient > 0);
        if (!spawnOk)
        {
            WaveSpawnReport_RecordScored(
                want, 0, WaveSpawn_NormalNav, spawnCallMs,
                pos, minRange, maxRange, bestDbg,
                SpawnAttempts_ResolveCommitTarget(searchTarget, bestDbg));
            // 实际生成失败时短冷却该 NavArea，下一档不会立即重复命中同一区域。
            if (areaIdx >= 0)
            {
                float now = GetGameTime();
                TouchNavCooldown(areaIdx, now, NAV_CD_SECS);
            }
            g_iNormalSearchBand[searchIdx]++;
            SpawnAttempts_RotatePendingNormalClass(want);
            return false;
        }
        SpawnAttempts_CommitSpawn(
            spawnedClient, want, false, false,
            WaveSpawn_NormalNav, spawnCallMs, pos,
            SpawnAttempts_ResolveCommitTarget(searchTarget, bestDbg),
            minRange, maxRange, areaIdx, bestDbg);
        return true;
    }

    minRange = FloatMax(NAV_CANDIDATE_TEAM_EXCLUSION, gCV.fSpawnMin)
        + NAV_CANDIDATE_LANDING_MARGIN;
    maxRange = DIRECTOR_FALLBACK_MAX_TEAM_DISTANCE;
    deferred = 0;
    if (!SpawnAccel_CanUseTeamCandidates()
        && !SpawnAttempts_IsFullRetry(want, false)
        && SpawnAttempts_TryAlternateDirectedTarget(want, false, false))
    {
        SpawnAttempts_RotatePendingNormalClass(want);
        return false;
    }
    g_NormalRetry[searchIdx].deferTick = GetGameTickCount();
    float pt[3];
    bool usedExtendedSamples =
        (g_iNormalSearchBand[searchIdx] > TACTICAL_BAND_STAGES);
    bool fallbackFound;
    if (usedExtendedSamples)
    {
        // 第二阶段只增加 Director API 内部尝试次数；安全范围仍固定
        // 为全队最近直线距离 [minRange, 2000]。
        fallbackFound = FallbackDirectorPos(
            want, searchTarget, EXTENDED_DIRECTOR_TRIES, false, pt);
    }
    else
        fallbackFound = FallbackDirectorPos(
            want, searchTarget, DIRECTOR_BASE_API_TRIES, false, pt);
    int fallbackClient = 0;
    if (fallbackFound)
    {
        float spawnCallStart = GetEngineTime();
        fallbackClient = DoSpawnAt(pt, want, false);
        float spawnCallMs = (GetEngineTime() - spawnCallStart) * 1000.0;
        WaveSpawnMode reportMode = WaveSpawn_NormalDirectorRange;
        if (fallbackClient > 0)
        {
            SpawnScoreDbg fallbackScore;
            SpawnAttempts_CommitSpawn(
                fallbackClient, want, false, true,
                reportMode, spawnCallMs, pt,
                searchTarget, minRange, maxRange,
                -1, fallbackScore);
        }
        else
        {
            WaveSpawnReport_RecordFallback(
                want, 0, reportMode, spawnCallMs, pt,
                minRange, maxRange, searchTarget);
        }
    }
    bool fallbackSpawned = (fallbackClient > 0);
    if (fallbackFound && !fallbackSpawned)
        RecordDirectorSpawnResult(pt);

    if (fallbackSpawned)
        return true;

    if (!fallbackSpawned && !usedExtendedSamples)
    {
        int cycleIdx = want - 1;
        gST.normalFallbackCycles[cycleIdx]++;
        if (gST.normalFallbackCycles[cycleIdx] >= EXTENDED_FALLBACK_CYCLES)
        {
            gST.normalFallbackCycles[cycleIdx] = 0;
            g_iNormalSearchBand[searchIdx] = TACTICAL_BAND_STAGES + 1;
            SpawnAttempts_RotatePendingNormalClass(want);
            return false;
        }
    }

    if (usedExtendedSamples)
    {
        if (!SpawnAccel_CanUseTeamCandidates())
            SpawnAttempts_TryAlternateDirectedTarget(want, false, true);
        SpawnAttempts_ScheduleFullRetry(want, false);
    }
    SpawnAttempts_RotatePendingNormalClass(want);
    Debug_Print("[SPAWN FAIL] full range cycle=%d class=%s, rotate",
                gST.normalFallbackCycles[want - 1], g_sInfectedClassNames[want]);
    // Base fallback retries keep their stage so the extended Director pass can
    // be reached. Only a fully exhausted extended cycle restarts directed bands.
    return false;
}

bool TryTeleportSpawnOnce(int &deferred)
{
    int want = 0;
    if (!TeleportQueue_Peek(want))
        return false;
    int searchIdx = want - 1;
    if (gST.totalSI >= gCV.iSiLimit)
        return false;
    if (SpawnAttempts_HasReachedAliveLimit(want))
    {
        RecalcSiCapFromAlive(false);
        if (gST.totalSI >= gCV.iSiLimit)
            return false;

        if (SpawnAttempts_HasReachedAliveLimit(want))
        {
            // 原职业的活体额度已被普通队列/内鬼预留占满：换成还有额度的职业继续
            // 补位；所有职业都满时整体退避，不再逐帧旋转。
            int replacement = ClassQueue_PickTeleportReplacement(want);
            gST.teleportFallbackCycles[want - 1] = 0;
            SpawnAttempts_ResetTeleportProgress(want);
            if (replacement > 0)
            {
                TeleportQueue_DropHead(want);
                TeleportQueue_Push(replacement);
                Debug_Print("[TP QUEUE SUBSTITUTE] %s reached alive-cap -> %s",
                    g_sInfectedClassNames[want], g_sInfectedClassNames[replacement]);
                return false;
            }

            TeleportQueue_DropHead(want);
            TeleportQueue_Push(want);
            g_fTeleportQueueBlockedUntil = GetGameTime() + TELEPORT_QUEUE_BLOCKED_RETRY;
            Debug_Print("[TP QUEUE BLOCKED] %s reached alive-cap and no class has room; back off %.1fs",
                g_sInfectedClassNames[want], TELEPORT_QUEUE_BLOCKED_RETRY);
            return false;
        }
    }
    if (g_TeleportRetry[searchIdx].Deferred(want, true))
    {
        deferred += SpawnAttempts_RotatePendingTeleportClass(want);
        return false;
    }
    int teleportTarget = SpawnAttempts_GetSearchTarget(want, true);
    if (teleportTarget <= 0)
    {
        deferred += SpawnAttempts_RotatePendingTeleportClass(want);
        return false;
    }

    float minRange;
    float maxRange;
    SpawnAttempts_AdvanceToUsableBand(want, true, g_iTeleportSearchBand[searchIdx]);
    SpawnAttempts_ApplyBandWalkTimeout(want, true, g_iTeleportSearchBand[searchIdx]);
    if (g_iTeleportSearchBand[searchIdx] < TACTICAL_BAND_STAGES)
    {
        int band = g_iTeleportSearchBand[searchIdx];
        Tactical_GetDistanceBand(want, band, true, minRange, maxRange);
        float graphScanMinRange = Tactical_GetDistanceBandScanMin(
            want, band, true);

        float pos[3];
        int areaIdx = -1;
        SpawnScoreDbg bestDbg;
        SpawnSearchResult searchResult = FindSpawnPosViaNavAreaStep(
            want, teleportTarget, minRange, maxRange,
            graphScanMinRange, true, pos, areaIdx, bestDbg);
        if (searchResult == SpawnSearch_Pending)
        {
            g_TeleportRetry[searchIdx].deferTick = GetGameTickCount();
            deferred += SpawnAttempts_RotatePendingTeleportClass(want);
            return false;
        }

        deferred = 0;
        bool ok = (searchResult == SpawnSearch_Found);
        if (!ok)
        {
            g_iTeleportSearchBand[searchIdx]++;
            SpawnAttempts_RotatePendingTeleportClass(want);
            return false;
        }

        // teleportMode 的倒地视线口径已在当前 tick 的安全判定中处理。
        float spawnCallStart = GetEngineTime();
        int spawnedClient = DoSpawnAt(pos, want, false);
        float spawnCallMs = (GetEngineTime() - spawnCallStart) * 1000.0;
        bool spawnOk = (spawnedClient > 0);
        if (!spawnOk)
        {
            WaveSpawnReport_RecordScored(
                want, 0, WaveSpawn_TeleportNav, spawnCallMs,
                pos, minRange, maxRange, bestDbg,
                SpawnAttempts_ResolveCommitTarget(teleportTarget, bestDbg));
            if (areaIdx >= 0)
            {
                float now = GetGameTime();
                TouchNavCooldown(areaIdx, now, NAV_CD_SECS);
            }
            g_iTeleportSearchBand[searchIdx]++;
            SpawnAttempts_RotatePendingTeleportClass(want);
            return false;
        }
        SpawnAttempts_CommitSpawn(
            spawnedClient, want, true, false,
            WaveSpawn_TeleportNav, spawnCallMs, pos,
            SpawnAttempts_ResolveCommitTarget(teleportTarget, bestDbg),
            minRange, maxRange, areaIdx, bestDbg);
        return true;
    }

    minRange = FloatMax(
        NAV_CANDIDATE_TEAM_EXCLUSION,
        FloatMax(gCV.fSpawnMin, gCV.fTeleportSpawnMin))
        + NAV_CANDIDATE_LANDING_MARGIN;
    maxRange = DIRECTOR_FALLBACK_MAX_TEAM_DISTANCE;
    deferred = 0;
    if (!SpawnAccel_CanUseTeamCandidates()
        && !SpawnAttempts_IsFullRetry(want, true)
        && SpawnAttempts_TryAlternateDirectedTarget(want, true, false))
    {
        SpawnAttempts_RotatePendingTeleportClass(want);
        return false;
    }
    g_TeleportRetry[searchIdx].deferTick = GetGameTickCount();
    float pt[3];
    bool usedExtendedSamples =
        (g_iTeleportSearchBand[searchIdx] > TACTICAL_BAND_STAGES);
    bool fallbackFound;
    if (usedExtendedSamples)
        fallbackFound = FallbackDirectorPos(
            want, teleportTarget, EXTENDED_DIRECTOR_TRIES, true, pt);
    else
        fallbackFound = FallbackDirectorPos(
            want, teleportTarget, DIRECTOR_BASE_API_TRIES, true, pt);
    int fallbackClient = 0;
    if (fallbackFound)
    {
        float spawnCallStart = GetEngineTime();
        fallbackClient = DoSpawnAt(pt, want, false);
        float spawnCallMs = (GetEngineTime() - spawnCallStart) * 1000.0;
        WaveSpawnMode reportMode = WaveSpawn_TeleportDirectorRange;
        if (fallbackClient > 0)
        {
            SpawnScoreDbg fallbackScore;
            SpawnAttempts_CommitSpawn(
                fallbackClient, want, true, true,
                reportMode, spawnCallMs, pt,
                teleportTarget, minRange, maxRange,
                -1, fallbackScore);
        }
        else
        {
            WaveSpawnReport_RecordFallback(
                want, 0, reportMode, spawnCallMs, pt,
                minRange, maxRange, teleportTarget);
        }
    }
    bool fallbackSpawned = (fallbackClient > 0);
    if (fallbackFound && !fallbackSpawned)
        RecordDirectorSpawnResult(pt);

    if (fallbackSpawned)
        return true;

    if (!fallbackSpawned && !usedExtendedSamples)
    {
        int cycleIdx = want - 1;
        gST.teleportFallbackCycles[cycleIdx]++;
        if (gST.teleportFallbackCycles[cycleIdx] >= EXTENDED_FALLBACK_CYCLES)
        {
            gST.teleportFallbackCycles[cycleIdx] = 0;
            g_iTeleportSearchBand[searchIdx] = TACTICAL_BAND_STAGES + 1;
            SpawnAttempts_RotatePendingTeleportClass(want);
            return false;
        }
    }

    SpawnAttempts_RotatePendingTeleportClass(want);
    if (usedExtendedSamples)
        SpawnAttempts_ScheduleFullRetry(want, true);
    Debug_Print("[TP FAIL] full range cycle=%d class=%s, rotate",
                gST.teleportFallbackCycles[want - 1], g_sInfectedClassNames[want]);
    // Preserve the progressed teleport distance band for the same reason as
    // the normal queue: a failed fallback must not restart the near search.
    return false;
}

static bool TeleportReuse_MatchesAbilityClassname(int ability, int zc)
{
    char clsName[32];
    GetEntityClassname(ability, clsName, sizeof(clsName));
    switch (zc)
    {
        case view_as<int>(SI_Smoker):  return strcmp(clsName, "ability_tongue", false) == 0;
        case view_as<int>(SI_Boomer):  return strcmp(clsName, "ability_vomit", false) == 0;
        case view_as<int>(SI_Hunter):  return strcmp(clsName, "ability_lunge", false) == 0;
        case view_as<int>(SI_Spitter): return strcmp(clsName, "ability_spit", false) == 0;
        case view_as<int>(SI_Jockey):  return strcmp(clsName, "ability_leap", false) == 0;
        case view_as<int>(SI_Charger): return strcmp(clsName, "ability_charge", false) == 0;
    }
    return false;
}

// 严格 6 项原地复用准入（任一不满足立刻返回 false 回退原 KickClient 路径）：
// 1) 存活、Team 3、非 Ghost、非 Tank(zc 1..6)、未控人、非梯子、未硬直、当前不可见；
// 2) 满血且未着火；
// 3) 引擎全 6 职业技能冷却完全就绪（m_customAbility 的 m_timestamp / m_nextActivationTimer <= now）；
// 4) 各职业活跃态防漏网校验；
// 5) 非真人玩家（IsFakeClient，绝不原地传送真人内鬼）；
// 6) 未处于系统踢出/回收状态。
bool CanReuseEntityForTeleport(int client, int zc, float now)
{
    // 5) 非真人玩家 & 基础客户端有效
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsFakeClient(client))
        return false;

    // 6) 未处于即将被系统回收状态
    if (IsClientInKickQueue(client) || SpawnAttempts_IsTransientSpawnClient(client))
        return false;

    // 1) 存活、Team 3、非 Ghost、非 Tank(1..6)、未控人、非梯子、未硬直
    if (zc < 1 || zc > SI_COUNT)
        return false;
    if (GetClientTeam(client) != TEAM_INFECTED || !IsPlayerAlive(client) || IsGhost(client))
        return false;
    if (GetInfectedClass(client) != zc)
        return false;
    if (IsPinningSomeone(client))
        return false;
    if (GetEntityMoveType(client) == MOVETYPE_LADDER)
        return false;
    if (L4D_IsPlayerStaggering(client))
        return false;

    // 2) 满血且未着火
    int maxHealth = GetEntProp(client, Prop_Data, "m_iMaxHealth");
    if (maxHealth <= 0 || GetClientHealth(client) < maxHealth)
        return false;
    if ((GetEntityFlags(client) & FL_ONFIRE) != 0)
        return false;

    // 3) 引擎全 6 职业技能冷却已完全就绪
    int ability = GetEntPropEnt(client, Prop_Send, "m_customAbility");
    if (ability <= MaxClients || !IsValidEntity(ability))
        return false;
    if (!TeleportReuse_MatchesAbilityClassname(ability, zc))
        return false;
    if (!HasEntProp(ability, Prop_Send, "m_timestamp")
        || GetEntPropFloat(ability, Prop_Send, "m_timestamp") > now)
    {
        return false;
    }
    if (HasEntProp(ability, Prop_Send, "m_nextActivationTimer")
        && GetEntPropFloat(ability, Prop_Send, "m_nextActivationTimer", 1) > now)
    {
        return false;
    }

    // 4) 职业活跃态防漏网校验
    switch (zc)
    {
        case view_as<int>(SI_Smoker):
        {
            if (!HasEntProp(ability, Prop_Send, "m_tongueState")
                || GetEntProp(ability, Prop_Send, "m_tongueState") != 0)
            {
                return false;
            }
        }
        case view_as<int>(SI_Boomer):
        {
            if (!HasEntProp(ability, Prop_Send, "m_isSpraying")
                || GetEntProp(ability, Prop_Send, "m_isSpraying") != 0)
            {
                return false;
            }
        }
        case view_as<int>(SI_Hunter):
        {
            if (!HasEntProp(ability, Prop_Send, "m_isLunging")
                || GetEntProp(ability, Prop_Send, "m_isLunging") != 0)
            {
                return false;
            }
            if (HasEntProp(client, Prop_Send, "m_isAttemptingToPounce")
                && GetEntProp(client, Prop_Send, "m_isAttemptingToPounce") != 0)
            {
                return false;
            }
        }
        case view_as<int>(SI_Spitter):
        {
            if (gST.spitterSpitTime[client] > 0.0
                && (now - gST.spitterSpitTime[client]) < SPIT_INTERVAL)
            {
                return false;
            }
            if (HasEntProp(ability, Prop_Send, "m_bHasBeenActivated")
                && GetEntProp(ability, Prop_Send, "m_bHasBeenActivated") != 0)
            {
                return false;
            }
            if (GetFeatureStatus(FeatureType_Native, "PlayerAnimState.FromPlayer") == FeatureStatus_Available
                && GetFeatureStatus(FeatureType_Native, "PlayerAnimState.m_bIsSpitting.get") == FeatureStatus_Available)
            {
                PlayerAnimState anim = PlayerAnimState.FromPlayer(client);
                if (view_as<Address>(anim) != Address_Null && anim.m_bIsSpitting)
                    return false;
            }
        }
        case view_as<int>(SI_Jockey):
        {
            if (GetEntPropEnt(client, Prop_Send, "m_jockeyVictim") > 0)
                return false;
            if (!HasEntProp(ability, Prop_Send, "m_isLeaping")
                || GetEntProp(ability, Prop_Send, "m_isLeaping") != 0)
            {
                return false;
            }
        }
        case view_as<int>(SI_Charger):
        {
            if (!HasEntProp(ability, Prop_Send, "m_isCharging")
                || GetEntProp(ability, Prop_Send, "m_isCharging") != 0)
            {
                return false;
            }
            if (L4D2_GetQueuedPummelVictim(client) > 0)
                return false;
        }
    }

    // 1 尾项) 当前不可见（放在所有 O(1) 状态校验之后，减少无谓视线射线）
    float origin[3];
    GetClientAbsOrigin(client, origin);
    Visibility_EnsureCurrentEyeSnapshot();
    if (IsPosVisibleSDK(origin, true))
        return false;

    return true;
}

void Teleport_ExecuteKickFallback(
    int client, int zc, float invisibleSecs, float now,
    bool runnerFastPath, const char[] reason)
{
    if (zc < 1 || zc > SI_COUNT)
        return;

    if (!IsInfectedBot(client) || !IsPlayerAlive(client)
        || IsGhost(client) || IsClientInKickQueue(client))
    {
        TeleportState_ClearClient(client);
        return;
    }

    TeleportQueue_Push(zc);

    if (gST.siAlive[zc - 1] > 0) gST.siAlive[zc - 1]--; else gST.siAlive[zc - 1] = 0;
    if (gST.totalSI > 0) gST.totalSI--; else gST.totalSI = 0;
    InvalidateBucketShareCache();

    float born = g_LastSpawnTime[client];
    float age = born > 0.0 ? now - born : -1.0;
    LogMsg("[TP] %N class=%s invisible for %.2f sec age=%.2f grace=%.2f%s (%s) -> teleport respawn",
           client, g_sInfectedClassNames[zc], invisibleSecs,
           age, gCV.fTeleportSpawnGrace,
           runnerFastPath ? " (runner-fast)" : "",
           reason);

    KickClient(client, "Teleport SI");
    TeleportState_ClearClient(client);
    RecalcSiCapFromAlive(false);
}

void TeleportReuse_CancelClient(int client, const char[] reason)
{
    if (client > 0 && client <= MaxClients)
    {
        gST.teleReuseQueued[client] = false;
        gST.teleReuseQueuedAt[client] = 0.0;
        TeleportReuseQueue_RemoveClient(client);
        Debug_Print("[TP REUSE] cancel client=%d reason=%s", client, reason);
    }
}

void TeleportReuse_FlushToKickFallback(const char[] reason)
{
    float now = GetGameTime();
    Visibility_EnsureCurrentEyeSnapshot();

    TeleportReuseEntry entry;
    while (TeleportReuseQueue_DropHead(entry))
    {
        int client = GetClientOfUserId(entry.userid);
        if (client <= 0 || client > MaxClients)
            continue;

        gST.teleReuseQueued[client] = false;
        gST.teleReuseQueuedAt[client] = 0.0;

        if (!IsInfectedBot(client) || !IsPlayerAlive(client)
            || IsGhost(client) || IsClientInKickQueue(client)
            || GetInfectedClass(client) != entry.zc)
        {
            SpawnTarget_ReleaseReservation(client);
            continue;
        }

        float origin[3];
        GetClientAbsOrigin(client, origin);
        bool vis = IsPosVisibleSDK(origin, true);
        TeleportEligibility eligibility = vis
            ? TeleportEligible_Reset
            : EvaluateTeleportEligibility(client, origin, now, -2, false);
        if (!vis && eligibility == TeleportEligible_Allow)
        {
            Teleport_ExecuteKickFallback(
                client, entry.zc, gST.teleInvisibleSeconds[client],
                now, false, reason);
        }
        else
        {
            gST.teleInvisibleSeconds[client] = 0.0;
            gST.teleLastSampleTime[client] = 0.0;
            Debug_Print("[TP REUSE] flush skip kick (engaged/visible) client=%d reason=%s",
                client, reason);
        }
    }

    for (int c = 1; c <= MaxClients; c++)
    {
        gST.teleReuseQueued[c] = false;
        gST.teleReuseQueuedAt[c] = 0.0;
    }
}

static void TeleportReuse_RequestPathInvalidate(int client)
{
    if (client <= 0 || client > MaxClients)
        return;
    if (GetFeatureStatus(FeatureType_Native, "AnneNextBot_InvalidatePath") != FeatureStatus_Available)
        return;

    if (AnneNextBot_InvalidatePath(client))
    {
        gST.teleReusePathInvalidateUntil[client] = 0.0;
        return;
    }

    // anne_nextbot 仅在 PathFollower::Update 回调栈内允许直接 Invalidate，
    // 这里置一次性待失效窗口，供下一次路径快照回调立刻清掉旧路径。
    gST.teleReusePathInvalidateUntil[client] = GetGameTime() + TELEPORT_REUSE_PATH_INVALIDATE_TTL;
}

void TeleportReuse_TryDeferredPathInvalidate(int client)
{
    if (client <= 0 || client > MaxClients)
        return;

    float deadline = gST.teleReusePathInvalidateUntil[client];
    if (deadline <= 0.0)
        return;

    gST.teleReusePathInvalidateUntil[client] = 0.0;
    if (GetGameTime() > deadline)
        return;
    if (!IsClientInGame(client) || !IsPlayerAlive(client))
        return;
    if (GetFeatureStatus(FeatureType_Native, "AnneNextBot_InvalidatePath") == FeatureStatus_Available)
        AnneNextBot_InvalidatePath(client);
}

static void SpawnAttempts_RotatePendingTeleportReuseClass(int zc)
{
    int remaining = TeleportReuseQueue_Length();
    TeleportReuseEntry head;
    while (remaining-- > 0 && TeleportReuseQueue_Peek(head) && head.zc == zc)
        TeleportReuseQueue_RotateHead(head);
}

static void TeleportReuse_DropHeadInvalid(int client, int userid, int zc, const char[] reason)
{
    TeleportReuseEntry dropped;
    TeleportReuseQueue_DropHead(dropped);
    if (client > 0 && client <= MaxClients)
    {
        gST.teleReuseQueued[client] = false;
        gST.teleReuseQueuedAt[client] = 0.0;
        SpawnTarget_ReleaseReservation(client);
    }
    if (zc >= 1 && zc <= SI_COUNT)
        SpawnAttempts_ResetTeleportProgressFromReuse(zc);
    Debug_Print("[TP REUSE] drop invalid/dead userid=%d client=%d class=%d reason=%s",
        userid, client, zc, reason);
}

static void TeleportReuse_AbandonHeadForCombat(int client, int zc, const char[] reason)
{
    TeleportReuseEntry dropped;
    TeleportReuseQueue_DropHead(dropped);
    if (client > 0 && client <= MaxClients)
    {
        gST.teleReuseQueued[client] = false;
        gST.teleReuseQueuedAt[client] = 0.0;
        // 仅在确实进入视野/贴近生还者时清零隐身计时；因掉血、着火、技能冷却等
        // 与交战无关的原因失去复用资格时保留已累计时间，交回巡检走 Kick 重刷。
        bool engaged = true;
        if (IsClientInGame(client) && IsPlayerAlive(client))
        {
            float origin[3];
            GetClientAbsOrigin(client, origin);
            Visibility_EnsureCurrentEyeSnapshot();
            engaged = IsPosVisibleSDK(origin, true)
                || GetClosestSurvivorDistanceFromPos(origin) < gCV.fSpawnMin;
        }
        if (engaged)
            gST.teleInvisibleSeconds[client] = 0.0;
        gST.teleLastSampleTime[client] = 0.0;
    }
    if (zc >= 1 && zc <= SI_COUNT)
        SpawnAttempts_ResetTeleportProgressFromReuse(zc);
    Debug_Print("[TP REUSE] abandon for combat client=%d class=%d reason=%s",
        client, zc, reason);
}

static void SpawnAttempts_CommitTeleportReuse(
    int client, int zc, bool fallback,
    const float requestedPos[3], int targetSurvivor,
    int areaIdx, SpawnScoreDbg score)
{
    TeleportReuseEntry dropped;
    TeleportReuseQueue_DropHead(dropped);
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return;

    gST.teleReuseQueued[client] = false;
    gST.teleReuseQueuedAt[client] = 0.0;

    static const float zeroVel[3] = { 0.0, 0.0, 0.0 };
    TeleportEntity(client, requestedPos, NULL_VECTOR, zeroVel);
    SetEntityMoveType(client, MOVETYPE_WALK);

    float now = GetGameTime();
    // 原地复用不是新刷出：不计入波次报告的刷出次数，也不触发 InfectedControl_OnSpawnCommitted。
    if (fallback)
    {
        RecordDirectorSpawnResult(requestedPos);
    }
    else
    {
        LogChosenSpawnScore(zc, score);
        if (areaIdx >= 0)
            TouchNavCooldown(areaIdx, now, NAV_CD_SECS);
    }

    float actualPos[3];
    actualPos[0] = requestedPos[0];
    actualPos[1] = requestedPos[1];
    actualPos[2] = requestedPos[2];
    GetClientAbsOrigin(client, actualPos);

    SpawnAttempts_RememberActualSpawn(client, requestedPos);
    TeleportState_StampSpawn(client, "teleport_reuse");
    g_LastSpawnOkTime = now;
    InvalidateBucketShareCache();
    SpawnSearch_InvalidateFrameCache();

    // 旧→新预留切换：清掉旧预留与旧账本受害者，再登记新目标预留，防止 SI_Target_limit 漂移。
    SpawnTarget_ReleaseReservation(client);
    if (GetFeatureStatus(FeatureType_Native, "AnneTarget_SetVictim") == FeatureStatus_Available)
        AnneTarget_SetVictim(client, 0);
    SpawnTarget_ReserveFor(client, zc, targetSurvivor);
    SpawnTarget_InvalidateCapacityCache();

    // 原地复用不改变 gST.siAlive[] 和 gST.totalSI（实体始终存活，未增未减）。
    gST.teleportFallbackCycles[zc - 1] = 0;
    g_TeleportRetry[zc - 1].Reset();
    SpawnAttempts_ResetTeleportProgressFromReuse(zc);

    TeleportReuse_RequestPathInvalidate(client);
    L4D2_StartAssault();
    TriggerAssaultBurst();

    if (g_bSiPushLib
        && GetFeatureStatus(FeatureType_Native, "SIPush_ApplyOnTeleport") == FeatureStatus_Available)
    {
        SIPush_ApplyOnTeleport(client, actualPos);
    }

    LogMsg(
        "[TP REUSE OK] %N class=%s idx=%d request=(%.1f %.1f %.1f) actual=(%.1f %.1f %.1f) delta=%.1f target=%d totalSI=%d",
        client, g_sInfectedClassNames[zc], client,
        requestedPos[0], requestedPos[1], requestedPos[2],
        actualPos[0], actualPos[1], actualPos[2],
        GetVectorDistance(requestedPos, actualPos),
        targetSurvivor, gST.totalSI);
    if (gCV.iDebugMode > 0)
    {
        CreateTimer(0.15, Timer_LogSpawnedSIState,
            GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
    }
}

static bool SpawnAttempts_RecheckAndCommitTeleportReuse(
    int client, int userid, int zc, bool fallback,
    const float pos[3], int targetSurvivor, int areaIdx, SpawnScoreDbg score)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client)
        || GetClientUserId(client) != userid || !IsPlayerAlive(client))
    {
        TeleportReuse_DropHeadInvalid(client, userid, zc, "recheck_dead");
        return false;
    }

    float now = GetGameTime();
    float curOrigin[3];
    GetClientAbsOrigin(client, curOrigin);
    if (!CanReuseEntityForTeleport(client, zc, now)
        || GetClosestSurvivorDistanceFromPos(curOrigin) < gCV.fSpawnMin)
    {
        TeleportReuse_AbandonHeadForCombat(client, zc, "recheck_ineligible");
        return false;
    }

    SpawnAttempts_CommitTeleportReuse(
        client, zc, fallback, pos, targetSurvivor, areaIdx, score);
    return true;
}

bool TryTeleportReuseOnce(bool &deferred)
{
    deferred = false;
    if (!gCV.bTeleport)
        return false;

    TeleportReuseEntry entry;
    if (!TeleportReuseQueue_Peek(entry))
        return false;

    if (!gCV.bTeleportReuseEntity)
    {
        TeleportReuse_FlushToKickFallback("cvar_disabled");
        return false;
    }

    int want = entry.zc;
    int client = GetClientOfUserId(entry.userid);
    if (want < 1 || want > SI_COUNT
        || client <= 0 || client > MaxClients
        || !IsInfectedBot(client) || !IsPlayerAlive(client)
        || IsGhost(client) || IsClientInKickQueue(client)
        || GetInfectedClass(client) != want)
    {
        TeleportReuse_DropHeadInvalid(client, entry.userid, want, "invalid_or_dead");
        return false;
    }

    float now = GetGameTime();
    float curOrigin[3];
    GetClientAbsOrigin(client, curOrigin);

    if (entry.queuedAt > 0.0 && (now - entry.queuedAt) >= TELEPORT_REUSE_WAIT_TIMEOUT)
    {
        TeleportReuseEntry dropped;
        TeleportReuseQueue_DropHead(dropped);
        gST.teleReuseQueued[client] = false;
        gST.teleReuseQueuedAt[client] = 0.0;
        SpawnAttempts_ResetTeleportProgressFromReuse(want);

        Visibility_EnsureCurrentEyeSnapshot();
        bool vis = IsPosVisibleSDK(curOrigin, true);
        TeleportEligibility eligibility = vis
            ? TeleportEligible_Reset
            : EvaluateTeleportEligibility(client, curOrigin, now, -2, false);
        if (!vis && eligibility == TeleportEligible_Allow)
        {
            Teleport_ExecuteKickFallback(
                client, want, gST.teleInvisibleSeconds[client],
                now, false, "reuse-timeout");
        }
        else
        {
            gST.teleInvisibleSeconds[client] = 0.0;
            gST.teleLastSampleTime[client] = 0.0;
            Debug_Print("[TP REUSE] timeout but engaged/visible client=%d -> let fight", client);
        }
        return false;
    }

    int searchIdx = want - 1;
    if (g_TeleportRetry[searchIdx].Deferred(want, true))
    {
        TeleportReuseQueue_RotateHead(entry);
        deferred = true;
        return false;
    }

    // 找点前先做轻量准入复检：等待期间若已进入视野/交战掉血/用技能，直接放弃并避免白跑找点。
    if (!CanReuseEntityForTeleport(client, want, now)
        || GetClosestSurvivorDistanceFromPos(curOrigin) < gCV.fSpawnMin)
    {
        TeleportReuse_AbandonHeadForCombat(client, want, "precheck_ineligible");
        return false;
    }

    int teleportTarget = SpawnAttempts_GetSearchTarget(want, true);
    if (teleportTarget <= 0)
    {
        TeleportReuseQueue_RotateHead(entry);
        deferred = true;
        return false;
    }

    float minRange;
    float maxRange;
    SpawnAttempts_AdvanceToUsableBand(want, true, g_iTeleportSearchBand[searchIdx]);
    SpawnAttempts_ApplyBandWalkTimeout(want, true, g_iTeleportSearchBand[searchIdx]);
    if (g_iTeleportSearchBand[searchIdx] < TACTICAL_BAND_STAGES)
    {
        int band = g_iTeleportSearchBand[searchIdx];
        Tactical_GetDistanceBand(want, band, true, minRange, maxRange);
        float graphScanMinRange = Tactical_GetDistanceBandScanMin(
            want, band, true);

        float pos[3];
        int areaIdx = -1;
        SpawnScoreDbg bestDbg;
        SpawnSearchResult searchResult = FindSpawnPosViaNavAreaStep(
            want, teleportTarget, minRange, maxRange,
            graphScanMinRange, true, pos, areaIdx, bestDbg);
        if (searchResult == SpawnSearch_Pending)
        {
            g_TeleportRetry[searchIdx].deferTick = GetGameTickCount();
            // 跨帧找点未完成：计为推迟，使 burst 在整队都处于 Pending 时提前让出本帧。
            SpawnAttempts_RotatePendingTeleportReuseClass(want);
            deferred = true;
            return false;
        }

        if (searchResult != SpawnSearch_Found)
        {
            g_iTeleportSearchBand[searchIdx]++;
            SpawnAttempts_RotatePendingTeleportReuseClass(want);
            return false;
        }

        return SpawnAttempts_RecheckAndCommitTeleportReuse(
            client, entry.userid, want, false,
            pos, SpawnAttempts_ResolveCommitTarget(teleportTarget, bestDbg),
            areaIdx, bestDbg);
    }

    minRange = FloatMax(
        NAV_CANDIDATE_TEAM_EXCLUSION,
        FloatMax(gCV.fSpawnMin, gCV.fTeleportSpawnMin))
        + NAV_CANDIDATE_LANDING_MARGIN;
    maxRange = DIRECTOR_FALLBACK_MAX_TEAM_DISTANCE;
    if (!SpawnAccel_CanUseTeamCandidates()
        && !SpawnAttempts_IsFullRetry(want, true)
        && SpawnAttempts_TryAlternateDirectedTarget(want, true, false))
    {
        SpawnAttempts_RotatePendingTeleportReuseClass(want);
        return false;
    }

    g_TeleportRetry[searchIdx].deferTick = GetGameTickCount();
    float pt[3];
    bool usedExtendedSamples =
        (g_iTeleportSearchBand[searchIdx] > TACTICAL_BAND_STAGES);
    bool fallbackFound = usedExtendedSamples
        ? FallbackDirectorPos(want, teleportTarget, EXTENDED_DIRECTOR_TRIES, true, pt)
        : FallbackDirectorPos(want, teleportTarget, DIRECTOR_BASE_API_TRIES, true, pt);
    if (fallbackFound)
    {
        SpawnScoreDbg fallbackScore;
        return SpawnAttempts_RecheckAndCommitTeleportReuse(
            client, entry.userid, want, true,
            pt, teleportTarget, -1, fallbackScore);
    }

    if (!usedExtendedSamples)
    {
        gST.teleportFallbackCycles[searchIdx]++;
        if (gST.teleportFallbackCycles[searchIdx] >= EXTENDED_FALLBACK_CYCLES)
        {
            gST.teleportFallbackCycles[searchIdx] = 0;
            g_iTeleportSearchBand[searchIdx] = TACTICAL_BAND_STAGES + 1;
            SpawnAttempts_RotatePendingTeleportReuseClass(want);
            return false;
        }
    }

    SpawnAttempts_RotatePendingTeleportReuseClass(want);
    if (usedExtendedSamples)
        SpawnAttempts_ScheduleFullRetry(want, true);
    Debug_Print("[TP REUSE FAIL] full range cycle=%d class=%s, rotate",
                gST.teleportFallbackCycles[searchIdx], g_sInfectedClassNames[want]);
    return false;
}

bool SpawnAttempts_ProcessTeleportReuseBurst()
{
    if (TeleportReuseQueue_Length() <= 0)
        return false;
    // 与传送巡检一致：生还者全员被控/倒地时暂停原地复用（不传送、不超时踢出）。
    if (Survivors_AllPinnedOrDown())
        return false;

    float burstStart = GetEngineTime();
    int burstAttempts = 0;
    int frameRelocations = 0;
    int deferredStreak = 0;
    bool budgetStop = false;
    // 复用找点最多占用每帧找位切片的一半，剩余切片与时间预算留给普通刷特/Kick 重刷队列，
    // 避免卡位特感跨帧找点期间饿死本波后续刷特。
    int reuseAttemptBudget = (gCV.iSpawnAttemptsPerFrame + 1) / 2;
    if (reuseAttemptBudget < 1)
        reuseAttemptBudget = 1;
    float reuseTimeBudgetMs = gCV.fSpawnFrameBudgetMs * 0.5;

    while (burstAttempts < reuseAttemptBudget
        && frameRelocations < gCV.iMaxSpawnsPerFrame
        && TeleportReuseQueue_Length() > 0)
    {
        bool deferred = false;
        bool relocated = TryTeleportReuseOnce(deferred);
        burstAttempts++;

        if (relocated)
        {
            deferredStreak = 0;
            frameRelocations++;
            if (frameRelocations >= gCV.iMaxSpawnsPerFrame)
                break;
        }
        else if (deferred)
        {
            deferredStreak++;
            if (deferredStreak >= TeleportReuseQueue_Length())
                break;
        }
        else
        {
            deferredStreak = 0;
        }

        float elapsedMs = (GetEngineTime() - burstStart) * 1000.0;
        if (elapsedMs >= reuseTimeBudgetMs)
        {
            budgetStop = (TeleportReuseQueue_Length() > 0);
            break;
        }
    }

    float totalElapsedMs = (GetEngineTime() - burstStart) * 1000.0;
    if (burstAttempts > 0)
        WaveSpawnReport_RecordFrameBurst(burstAttempts, totalElapsedMs, budgetStop);

    // 仅在本帧确实已用满“单帧实体变更”上限或整帧时间预算时独占本帧；
    // 单纯找点未完成不再阻断后续普通刷特。
    return frameRelocations >= gCV.iMaxSpawnsPerFrame
        || totalElapsedMs >= gCV.fSpawnFrameBudgetMs;
}
