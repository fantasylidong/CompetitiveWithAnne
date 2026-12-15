#if defined _infected_control_spawn_core_included
    #endinput
#endif
#define _infected_control_spawn_core_included

enum struct SpawnFilterStats
{
    int cooldown;
    int flags;
    int flow;
    int behindFlow;
    int distance;
    int separation;
    int stuck;
    int visibility;
    int path;
    int position;
    int score;
    int bucket;
    int ownerInvalid;
    int ownerCapacity;
    int behindBudget;

    void Reset()
    {
        this.cooldown = 0;
        this.flags = 0;
        this.flow = 0;
        this.behindFlow = 0;
        this.distance = 0;
        this.separation = 0;
        this.stuck = 0;
        this.visibility = 0;
        this.path = 0;
        this.position = 0;
        this.score = 0;
        this.bucket = 0;
        this.ownerInvalid = 0;
        this.ownerCapacity = 0;
        this.behindBudget = 0;
    }
}

// 刷点核心分两层：
// - FindSpawnPosViaNavArea：准备生还者/Flow/扇区上下文，只消费有向图候选。
// - SpawnCore_EvaluateNavCandidate：评估单个 NavArea，按“便宜过滤 -> 昂贵精判 -> 评分”的顺序执行。
//
// 修改性能或刷点质量时优先阅读 README_SPAWN_ARCHITECTURE.md。这里的过滤顺序不是随意排列：
// 先做 area/flags/progress/cooldown 这类区域级轻量判断，再取随机点，再做距离/stuck/visibility/path。
// IsPosVisibleSDK 和 L4D2_NavAreaBuildPath 是最贵的热点，新增过滤器应尽量放在它们之前。

static void SpawnCore_CopyPos(float dest[3], const float src[3])
{
    dest[0] = src[0];
    dest[1] = src[1];
    dest[2] = src[2];
}

// 通过 areaIdx 反查分桶：优先使用缓存，其次使用 Flow 百分比。
stock bool TryGetBucketByAreaIdx(int areaIdx, int &outBucket)
{
    outBucket = -1;
    if (areaIdx < 0) return false;

    if (g_AreaPct != null && areaIdx < g_AreaPct.Length)
    {
        int bucket = view_as<int>(g_AreaPct.Get(areaIdx));
        if (bucket >= 0 && bucket <= 100)
        {
            outBucket = bucket;
            return true;
        }
    }

    if (g_AllNavAreasCache != null && areaIdx < g_NavAreasCacheCount)
    {
        Address areaAddr = g_AllNavAreasCache.Get(areaIdx);
        if (areaAddr != Address_Null)
        {
            NavArea area = view_as<NavArea>(areaAddr);
            if (area)
            {
                float flow = area.GetFlow();
                float maxFlow = L4D2Direct_GetMapMaxFlowDistance();
                if (flow >= 0.0 && flow <= maxFlow)
                {
                    outBucket = ClampInt(FlowDistanceToPercent(flow), 0, 100);
                    return true;
                }
            }
        }
    }
    return false;
}

// 目标进度优先取脚下实际 NavArea 的 raw/mapped bucket。若脚下 Area 存在但
// 无法映射，保持 unknown，避免多层地图用几何最近的另一层伪造目标进度。
static bool SpawnCore_TryGetTargetBucket(int client, int &outBucket)
{
    outBucket = -1;
    if (!IsValidSurvivor(client) || !IsPlayerAlive(client))
        return false;

    float pos[3];
    GetClientAbsOrigin(client, pos);
    Address current = L4D2Direct_GetTerrorNavArea(pos);
    if (current != Address_Null)
    {
        int areaIdx = GetAreaIndexByNavID_Int(L4D_GetNavAreaID(current));
        return TryGetBucketByAreaIdx(areaIdx, outBucket);
    }

    return TryGetClientFlowPercentSafe(client, outBucket);
}

static bool SpawnCore_EvaluateNavCandidate(int zc,
                                           int targetSurvivor,
                                           const float targetPoint[3],
                                           float minRange,
                                           float searchRange,
                                           bool teleportMode,
                                           bool fullRetry,
                                           int areaIdx,
                                           float navDistance,
                                           float navRankDistance,
                                           int knownBucket,
                                           bool rejectBadFlow,
                                           float mapMaxFlowDist,
                                           bool finaleArea,
                                           int centerBucket,
                                           float refEyeZ,
                                           float targetFootZ,
                                           Address navStart,
                                           int visibilityRayMode,
                                           float minScore,
                                           float now,
                                           SpawnScoreDbg candDbg,
                                           SpawnFilterStats stats,
                                           bool &usedExpensive)
{
    usedExpensive = false;
    // 0) 防御性检查：areaIdx 必须先验证，避免无效 index 进入 NavArea native。
    if (areaIdx < 0 || areaIdx >= g_NavAreasCacheCount)
    {
        stats.position++;
        SpawnPerf_RecordFilterByPosition();
        return false;
    }

    Address areaAddr = g_AllNavAreasCache.Get(areaIdx);
    NavArea area = view_as<NavArea>(areaAddr);

    if (!area)
    {
        stats.position++;
        SpawnPerf_RecordFilterByPosition();
        return false;
    }

    // 1) NavArea flags 是区域级过滤，不需要随机点。安全屋/救援等区域在这里直接跳过。
    if (!IsValidFlags(area.SpawnAttributes, finaleArea))
    {
        stats.flags++;
        SpawnPerf_RecordFilterByFlags();
        return false;
    }

    // 1.5) 引擎预计算的 m_completeSurvivorVisibility 区域级 O(1) 剪枝：
    //      在 GetRandomPoint 和 usedExpensive 预算之前直接剔除整块完全暴露的区域。
    if (Visibility_IsAreaCompletelyVisibleFast(areaAddr, teleportMode))
    {
        stats.visibility++;
        SpawnPerf_RecordFilterByVisibility();
        return false;
    }

    int candidateBucket = knownBucket;
    float flow = 0.0;
    bool flowLoaded = false;
    bool rawBadFlow = false;
    bool candidateBucketKnown = candidateBucket >= 0;

    // 2) 图候选已携带 areaIdx 对应的进度 bucket，避免每个候选都读取 Flow。
    //    全图 fallback 或需要拒绝 badflow 时才加载 area.GetFlow()。
    if (candidateBucket < 0 || rejectBadFlow)
    {
        flow = area.GetFlow();
        flowLoaded = true;
        rawBadFlow = IsFlowAbnormal(flow, mapMaxFlowDist);

        if (rejectBadFlow && rawBadFlow)
        {
            stats.flow++;
            SpawnPerf_RecordFilterByFlow();
            return false;
        }

        if (candidateBucket < 0 && !rawBadFlow)
        {
            candidateBucket = FlowDistanceToPercent(flow);
            candidateBucketKnown = true;
        }
    }
    // 完全无法映射的 badflow 不得伪装成 0% 并触发后点硬拒绝；它继续接受
    // rawBadFlow 分项扣分，Flow 相对位置按中性处理。
    if (!candidateBucketKnown)
        candidateBucket = centerBucket >= 0 ? centerBucket : 50;
    candidateBucket = ClampInt(candidateBucket, 0, 100);
    int scoringCenterBucket = centerBucket >= 0 ? centerBucket : candidateBucket;

    // 3) 常规搜索限制后方进度差，尾段或完整失败后的重试按预算评估后点。
    if (candidateBucketKnown
        && SpawnScore_ShouldRejectBehindFlow(candidateBucket, scoringCenterBucket, zc, fullRetry))
    {
        stats.behindFlow++;
        SpawnPerf_RecordFilterByBehindFlow();
        return false;
    }

    // 4) 冷却和同桶上限都是区域/桶级判断，放在 GetRandomPoint 之前节省点位级成本。
    if (IsNavOnCooldown(areaIdx, now))
    {
        stats.cooldown++;
        SpawnPerf_RecordFilterByCooldown();
        return false;
    }

    if (candidateBucketKnown && !PassBucketShareLimit(candidateBucket))
    {
        stats.bucket++;
        SpawnPerf_RecordFilterByBucket();
        return false;
    }

    // 5) 从这里开始才进入点位级成本。一个 NavArea 内可能同时跨过距离带边界；
    //    若随机点只在廉价检查阶段失败，少量重采样比丢掉整个区域后继续扫图更划算。
    float pos[3];
    float ringEff = searchRange;
    float dminEyeSq = 0.0;
    float directExclusion = FloatMax(
        NAV_CANDIDATE_TEAM_EXCLUSION, gCV.fSpawnMin);
    if (teleportMode)
        directExclusion = FloatMax(directExclusion, gCV.fTeleportSpawnMin);
    float requestExclusion = directExclusion + NAV_CANDIDATE_LANDING_MARGIN;
    float directExclusionSq = requestExclusion * requestExclusion;
    bool haveCheapCandidate = false;
    bool geometryReady = false;
    float dTargetEye = 0.0;
    float navDistanceEffective = navDistance;
    float navHighGroundComp = 0.0;
    int discardSector = 0;
    float targetEye[3];
    if (!Visibility_GetClientEyeSnapshot(targetSurvivor, targetEye))
        SpawnCore_CopyPos(targetEye, targetPoint);

    for (int sample = 0; sample < NAV_RANDOM_POINT_TRIES; sample++)
    {
        area.GetRandomPoint(pos);

        // 6) 最近刷点分散是纯内存距离检查，比距离/trace/path 都便宜。
        if (!PassMinSeparation(pos))
        {
            stats.separation++;
            SpawnPerf_RecordFilterBySeparation();
            continue;
        }

        // 7) 当前职业范围是硬边界；Smoker/Hunter 的正高度差只折减 Nav
        //    上限判定，原始距离和全队三维安全距离保持不变。
        //
        //    这个 native 的第 2/3 参数（center、sectors）和第 7 个出参（sector）
        //    只服务已删除的扇区分散轴，本插件不再消费。为了不改扩展的公共签名
        //    （改了就得两个平台重编 .so/.dll 并强制同步部署），这里传占位值：
        //    center 复用 targetEye，sectors 传 1（扩展内部有 max(1,sectors) 兜底，
        //    结果恒为 0）。我们真正要的 dminEyeSq 来自生还者快照、dTargetEye 来自
        //    targetEye，两者都与 center/sectors 无关。改这里前先看 extension.cpp
        //    的 ComputeGeometry。
        geometryReady = g_bSpawnAccel
            && AnneSpawn_ComputePointGeometry(pos, targetEye, 1, targetEye,
                                               dminEyeSq, dTargetEye, discardSector);
        if (!geometryReady)
        {
            dminEyeSq = GetMinEyeDistSquaredToAnySurvivor(pos);
            dTargetEye = GetVectorDistance(pos, targetEye);
        }
        navHighGroundComp = Tactical_GetHighGroundNavCompensation(
            zc, pos[2], targetEye[2]);
        navDistanceEffective = navDistance >= 0.0
            ? FloatMax(minRange, navDistance - navHighGroundComp)
            : -1.0;
        // 无完整图时 direct 只作为路径上限的下界：直线都超上限可直接拒绝；
        // 最小/最大职业路径边界稍后在同一帧用 candidate -> survivor BuildPath 精判。
        float fallbackPathMax = ringEff + navHighGroundComp
            + NAV_CANDIDATE_RANGE_SLACK;
        bool outsideRange = navDistance >= 0.0
            ? (navDistance < minRange || navDistanceEffective > ringEff)
            : (dTargetEye > fallbackPathMax);
        if (dminEyeSq < directExclusionSq || outsideRange)
        {
            stats.distance++;
            SpawnPerf_RecordFilterByDist();
            continue;
        }

        haveCheapCandidate = true;
        break;
    }

    if (!haveCheapCandidate)
        return false;

    // 8) 有向图已经按 candidate -> survivor 路径距离筛出连通候选。
    //    Flow 已在廉价阶段过滤；重试也必须通过后续所有安全检查。
    //    卡壳、可见性、路径都是昂贵检查，必须排在轻量过滤之后。
    //    单次 DropToGround Hull 扫描同时返回精确落地坐标 landingPos，避免重复
    //    的 SourcePawn 多高度可见性探测。
    usedExpensive = true;
    float landingPos[3];
    AnneSpawnSafetyResult safety = Visibility_TestPointSafetyEx(
        pos, areaAddr, teleportMode, visibilityRayMode, landingPos);

    if (safety == AnneSpawnSafety_Visible)
    {
        stats.visibility++;
        SpawnPerf_RecordFilterByVisibility();
        return false;
    }
    if (safety != AnneSpawnSafety_Safe || !Visibility_HasLandingSupport(landingPos))
    {
        stats.stuck++;
        SpawnPerf_RecordFilterByStuck();
        return false;
    }
    float landingMin = pos[2] - landingPos[2] > MAX_SAME_AREA_DROP_Z
        ? requestExclusion : directExclusion;
    navHighGroundComp = Tactical_GetHighGroundNavCompensation(zc, landingPos[2], targetEye[2]);
    if (navDistance >= 0.0)
        navDistanceEffective = FloatMax(minRange, navDistance - navHighGroundComp);
    if (!Visibility_PassesLandingDistance(landingPos, landingMin) || navDistanceEffective > ringEff)
    {
        stats.distance++;
        SpawnPerf_RecordFilterByDist();
        return false;
    }
    if (!PassMinSeparation(landingPos))
    {
        stats.separation++;
        SpawnPerf_RecordFilterBySeparation();
        return false;
    }
    if (IsSpawnPointInHurtTrigger(landingPos))
    {
        stats.position++;
        SpawnPerf_RecordFilterByPosition();
        return false;
    }
    // 评分、生成和原地复用都使用安全检查确认的同一个坐标。
    SpawnCore_CopyPos(pos, landingPos);
    dTargetEye = GetVectorDistance(pos, targetEye);
    float minPathRange = navDistance < 0.0 && dTargetEye < minRange
        ? minRange : 0.0;
    if (PathPenalty_NoBuildFromStart(
            landingPos, navStart, searchRange + navHighGroundComp,
            gCV.fSpawnMax, finaleArea, minPathRange) != 0.0)
    {
        stats.path++;
        SpawnPerf_RecordFilterByPath();
        return false;
    }

    // 9) 只有通过所有硬过滤的候选才需要 rawBadFlow 和评分。
    //     这能让图候选路径中大量失败候选完全不读 area.GetFlow()。
    if (!flowLoaded)
    {
        flow = area.GetFlow();
        flowLoaded = true;
        rawBadFlow = IsFlowAbnormal(flow, mapMaxFlowDist);
    }

    float tacticalQuality = Tactical_GetCandidateQuality(
        zc, pos, targetSurvivor, targetPoint);
    float kernelProximity = SpawnMemory_GetKernelProximity(pos);
    SpawnPerf_RecordFullEvaluation();
    float scoreMinRange = minRange;
    float scoreMaxRange = ringEff;
    if (!SpawnScore_BuildCandidate(
                                   zc, pos, dTargetEye, navDistance,
                                   navDistanceEffective, navHighGroundComp,
                                   scoreMinRange, scoreMaxRange,
                                   candidateBucket, scoringCenterBucket, rawBadFlow,
                                   candidateBucketKnown,
                                   refEyeZ, targetFootZ, areaIdx,
                                   tacticalQuality, kernelProximity, candDbg,
                                   true, landingPos, fullRetry))
    {
        stats.flow++;
        SpawnPerf_RecordFilterByFlow();
        return false;
    }
    candDbg.navRankDistance = navRankDistance;
    candDbg.navHighSortScale = (zc >= 1 && zc <= SI_COUNT)
        ? gCV.fNavHighSortScale[zc] : 1.0;
    candDbg.ownerClient = targetSurvivor;

    // 公式结果低于 0 时最终分钳制为 0；0 分候选不具备生成资格。
    // 正数 floor 仍作为额外实验门槛，等于 floor 的候选允许参与选择。
    if (candDbg.total <= 0.0
        || (minScore > 0.0 && candDbg.total < minScore))
    {
        stats.score++;
        SpawnPerf_RecordFilterByScore();
        return false;
    }

    return true;
}

enum SpawnSearchResult
{
    SpawnSearch_Pending = 0,
    SpawnSearch_Found,
    SpawnSearch_Exhausted
}

enum SpawnCandidateSource
{
    SpawnCandidate_None = 0,
    SpawnCandidate_Graph
}

enum SpawnCandidateReadResult
{
    SpawnCandidateRead_Pending = 0,
    SpawnCandidateRead_Found,
    SpawnCandidateRead_Exhausted
}

// 评估上下文每次调用都从当前 tick 重建。候选点、目标位置、路径起点和评分
// 不得跨帧保存，否则会把旧 Flow/Nav 上下文和新眼位快照混在一次判定中。
enum struct SpawnFrameContext
{
    float mapMaxFlowDist;
    bool finaleArea;
    float center[3];
    float allMaxZ;
    int centerBucket;
    int positionCheckBucket;
    float targetPoint[3];
    float refEyeZ;
    float targetFootZ;
    Address navStart;
    int navStartClient;
    int navStartId;
    int visibilityRayMode;
    int candidateBudget;
    bool firstFit;
    float minScore;
    float firstFitScore;
}

// 跨 tick 只保留候选源游标和诊断计数。一个候选从安全检查到评分、刷出
// 必须在同一 tick 完成，不保存历史 best candidate。
enum struct SpawnSearchCursor
{
    bool active;
    int zc;
    int targetSurvivor;
    int targetUserid;
    float minRange;
    float maxRange;
    float graphScanMinRange;
    bool teleportMode;
    SpawnCandidateSource source;
    int graphTargetClient;
    int graphTargetNavId;
    bool graphTeamMode;
    bool graphMaxInclusive;
    int teamTargetCount;
    int teamTargetClients[TEAM_NAV_TARGET_MAX];
    int teamTargetNavIds[TEAM_NAV_TARGET_MAX];
    int teamFingerprint;
    // 已达目标上限、在 collect 阶段被排除出“最近目标”计算的成员。排除集合
    // 变化只重新分页，不重建扩展快照。
    int teamExcludedCount;
    int teamExcludedClients[TEAM_NAV_TARGET_MAX];
    int teamExclusionKey;
    int behindBudgetUsed;
    float graphPathLimit;
    float graphMinNavDistance;
    float graphMaxNavDistance;
    float graphHighSortMinHeight;
    float graphHighSortScale;
    int graphFetchOffset;
    int graphTotalInRange;
    int graphPage[NAV_CANDIDATE_PAGE_SIZE];
    float graphPageNavDistance[NAV_CANDIDATE_PAGE_SIZE];
    float graphPageRankDistance[NAV_CANDIDATE_PAGE_SIZE];
    int graphPageOwner[NAV_CANDIDATE_PAGE_SIZE];
    int graphPageTertile[NAV_CANDIDATE_PAGE_SIZE];
    bool tertileActive;
    int graphPageLen;
    int graphPageRow;
    int inspected;
    float elapsedMs;
    SpawnFilterStats stats;
}

static SpawnSearchCursor g_NormalSpawnSearchCursors[SI_COUNT];
static SpawnSearchCursor g_TeleportSpawnSearchCursors[SI_COUNT];

static void SpawnSearch_ResetCursor(SpawnSearchCursor cursor)
{
    cursor.active = false;
    cursor.source = SpawnCandidate_None;
    cursor.graphTargetClient = -1;
    cursor.graphTargetNavId = -1;
    cursor.graphTeamMode = false;
    cursor.graphMaxInclusive = true;
    cursor.teamTargetCount = 0;
    cursor.teamFingerprint = 0;
    cursor.teamExcludedCount = 0;
    cursor.teamExclusionKey = 0;
    cursor.behindBudgetUsed = 0;
    cursor.graphPathLimit = 0.0;
    cursor.graphScanMinRange = 0.0;
    cursor.graphMinNavDistance = 0.0;
    cursor.graphMaxNavDistance = 0.0;
    cursor.graphHighSortMinHeight = 0.0;
    cursor.graphHighSortScale = 1.0;
    cursor.graphFetchOffset = 0;
    cursor.graphTotalInRange = -1;
    cursor.graphPageLen = 0;
    cursor.graphPageRow = 0;
    cursor.tertileActive = false;
    cursor.inspected = 0;
    cursor.elapsedMs = 0.0;
    cursor.stats.Reset();
}

static int g_iFrameSharedCacheTick = -1;
static bool g_bFrameSharedCacheValid = false;
static float g_fFrameSharedMapMaxFlow = 0.0;
static bool g_bFrameSharedFinaleArea = false;
static float g_fFrameSharedAllMaxZ = -1.0e9;
static int g_iFrameSharedFallbackBucket = -1;
static int g_iFrameSharedCandidateBudget = 0;
static bool g_bFrameSharedFirstFit = false;
static float g_fFrameSharedMinScore = 0.0;
static float g_fFrameSharedFirstFitScore = 0.0;

static int g_iFrameTargetCacheTick = -1;
static int g_iFrameTargetCacheClient = -1;
static bool g_bFrameTargetCacheValid = false;
static SpawnFrameContext g_CachedSpawnFrame;

void SpawnSearch_InvalidateFrameCache()
{
    g_iFrameSharedCacheTick = -1;
    g_bFrameSharedCacheValid = false;
    g_iFrameTargetCacheTick = -1;
    g_iFrameTargetCacheClient = -1;
    g_bFrameTargetCacheValid = false;
}

static void SpawnFrame_Copy(SpawnFrameContext dest, const SpawnFrameContext src)
{
    dest.mapMaxFlowDist = src.mapMaxFlowDist;
    dest.finaleArea = src.finaleArea;
    SpawnCore_CopyPos(dest.center, src.center);
    dest.allMaxZ = src.allMaxZ;
    dest.centerBucket = src.centerBucket;
    dest.positionCheckBucket = src.positionCheckBucket;
    SpawnCore_CopyPos(dest.targetPoint, src.targetPoint);
    dest.refEyeZ = src.refEyeZ;
    dest.targetFootZ = src.targetFootZ;
    dest.navStart = src.navStart;
    dest.navStartClient = src.navStartClient;
    dest.navStartId = src.navStartId;
    dest.visibilityRayMode = src.visibilityRayMode;
    dest.candidateBudget = src.candidateBudget;
    dest.firstFit = src.firstFit;
    dest.minScore = src.minScore;
    dest.firstFitScore = src.firstFitScore;
}

void SpawnSearch_Reset()
{
    SpawnSearch_InvalidateFrameCache();
    for (int i = 0; i < SI_COUNT; i++)
    {
        SpawnSearch_ResetCursor(g_NormalSpawnSearchCursors[i]);
        SpawnSearch_ResetCursor(g_TeleportSpawnSearchCursors[i]);
    }
}

void SpawnSearch_ResetClass(int zc, bool teleportMode)
{
    int idx = zc - 1;
    if (idx < 0 || idx >= SI_COUNT)
        return;

    if (teleportMode)
        SpawnSearch_ResetCursor(g_TeleportSpawnSearchCursors[idx]);
    else
        SpawnSearch_ResetCursor(g_NormalSpawnSearchCursors[idx]);
}

static bool SpawnSearch_Matches(SpawnSearchCursor cursor,
                                int zc, int targetSurvivor, float minRange,
                                float maxRange, float graphScanMinRange,
                                bool teleportMode, bool teamMode,
                                int teamFingerprint, bool maxInclusive)
{
    if (!cursor.active || cursor.zc != zc
        || cursor.minRange != minRange || cursor.maxRange != maxRange
        || cursor.graphScanMinRange != graphScanMinRange
        || cursor.teleportMode != teleportMode
        || cursor.graphTeamMode != teamMode)
    {
        return false;
    }
    if (teamMode)
    {
        return cursor.teamFingerprint == teamFingerprint
            && cursor.graphMaxInclusive == maxInclusive;
    }

    if (cursor.targetSurvivor != targetSurvivor)
        return false;
    int userid = (targetSurvivor >= 1 && targetSurvivor <= MaxClients
        && IsClientInGame(targetSurvivor)) ? GetClientUserId(targetSurvivor) : 0;
    return userid == cursor.targetUserid;
}

static bool SpawnSearch_BuildFrameContext(
    int targetSurvivor, SpawnFrameContext frame)
{
    float buildStart = GetEngineTime();
    int tick = GetGameTickCount();

    if (g_iFrameTargetCacheTick == tick
        && g_iFrameTargetCacheClient == targetSurvivor
        && g_AllNavAreasCache != null && g_NavAreasCacheCount > 0
        && Visibility_HasCurrentEyeSnapshot())
    {
        if (!g_bFrameTargetCacheValid)
        {
            SpawnPerf_RecordCandidateBuild((GetEngineTime() - buildStart) * 1000.0);
            return false;
        }
        SpawnFrame_Copy(frame, g_CachedSpawnFrame);
        SpawnPerf_RecordCandidateBuild((GetEngineTime() - buildStart) * 1000.0);
        return true;
    }

    Visibility_EnsureCurrentEyeSnapshot();
    CleanupLastSpawnsOncePerTick(GetGameTime());

    if (g_iFrameSharedCacheTick != tick)
    {
        g_iFrameSharedCacheTick = tick;
        g_bFrameSharedCacheValid = false;
        g_iFrameTargetCacheTick = -1;
        g_bFrameTargetCacheValid = false;

        if (!GetSurPosData())
        {
            SpawnPerf_RecordCandidateBuild((GetEngineTime() - buildStart) * 1000.0);
            Debug_Print("[FIND FAIL] no survivor data");
            return false;
        }

        EnsureNavAreasCache();
        if (g_AllNavAreasCache == null || g_NavAreasCacheCount <= 0)
        {
            SpawnPerf_RecordCandidateBuild((GetEngineTime() - buildStart) * 1000.0);
            return false;
        }
        EnsureNavCooldownSlots();
        SpawnMemory_RefreshKernelSnapshot();

        g_fFrameSharedMapMaxFlow = L4D2Direct_GetMapMaxFlowDistance();
        g_bFrameSharedFinaleArea = L4D_IsMissionFinalMap()
            && L4D2_GetCurrentFinaleStage() < FINALE_STAGE_ESCAPE;
        g_fFrameSharedAllMaxZ = -1.0e9;
        float bestFlow = -1.0;
        SurPosData data;
        for (int i = 0; i < g_iSurPosDataLen; i++)
        {
            g_aSurPosData.GetArray(i, data);
            if (data.fPos[2] > g_fFrameSharedAllMaxZ)
                g_fFrameSharedAllMaxZ = data.fPos[2];
            if (data.fFlow > bestFlow)
                bestFlow = data.fFlow;
        }
        g_iFrameSharedFallbackBucket = (bestFlow >= 0.0)
            ? FlowDistanceToPercent(bestFlow) : -1;

        g_iFrameSharedCandidateBudget = DifficultyStrategy_GetCandidateBudget();
        // 安全检查实现不应改变刷特节奏。统一限制评分样本，同时保留完整 Nav
        // 候选源和跨帧游标；找不到足够样本时仍会继续扫描后续区域。
        if (g_iFrameSharedCandidateBudget > NAV_SCAN_SCORE_BUDGET_CAP)
            g_iFrameSharedCandidateBudget = NAV_SCAN_SCORE_BUDGET_CAP;
        g_bFrameSharedFirstFit = gCV.bNavBucketFirstFit;
        g_fFrameSharedMinScore = gCV.fSpawnScoreFloor;
        g_fFrameSharedFirstFitScore = FloatMax(ComputeFFThreshold(), g_fFrameSharedMinScore);
        g_bFrameSharedCacheValid = true;
    }
    else if (!g_bFrameSharedCacheValid
        || g_AllNavAreasCache == null || g_NavAreasCacheCount <= 0)
    {
        SpawnPerf_RecordCandidateBuild((GetEngineTime() - buildStart) * 1000.0);
        return false;
    }

    frame.mapMaxFlowDist = g_fFrameSharedMapMaxFlow;
    frame.finaleArea = g_bFrameSharedFinaleArea;
    frame.allMaxZ = g_fFrameSharedAllMaxZ;
    GetTargetAnchorPos(frame.center, targetSurvivor);

    frame.positionCheckBucket = -1;
    bool targetUsable = IsValidSurvivor(targetSurvivor)
        && IsPlayerAlive(targetSurvivor)
        && !L4D_IsPlayerIncapacitated(targetSurvivor);
    if (targetUsable)
    {
        SpawnCore_TryGetTargetBucket(targetSurvivor, frame.positionCheckBucket);
    }
    if (frame.positionCheckBucket < 0 && !targetUsable)
    {
        frame.positionCheckBucket = g_iFrameSharedFallbackBucket;
    }
    frame.centerBucket = frame.positionCheckBucket;

    SpawnCore_CopyPos(frame.targetPoint, frame.center);
    frame.refEyeZ = frame.allMaxZ;
    frame.targetFootZ = frame.center[2];
    if (targetUsable)
    {
        GetClientEyePosition(targetSurvivor, frame.targetPoint);
        frame.refEyeZ = frame.targetPoint[2];

        // 同一 tick 内其他插件可能在本插件抓完快照后传送生还者。图起点已经
        // 使用实时位置，此处同步校验目标眼位，避免路径距离与直线/可视判断
        // 分别基于传送后的 Nav 和传送前的眼位。
        float snapshotTarget[3];
        if (!Visibility_GetClientEyeSnapshot(targetSurvivor, snapshotTarget)
            || GetVectorDistance(snapshotTarget, frame.targetPoint) > 8.0)
        {
            Debug_Print("[VIS SNAPSHOT] target drifted within tick; refreshing target=%d drift=%.1f",
                targetSurvivor,
                Visibility_GetClientEyeSnapshot(targetSurvivor, snapshotTarget)
                    ? GetVectorDistance(snapshotTarget, frame.targetPoint) : -1.0);
            Visibility_RefreshEyeSnapshot();
        }

        float targetOrigin[3];
        GetClientAbsOrigin(targetSurvivor, targetOrigin);
        frame.targetFootZ = targetOrigin[2];
    }
    frame.navStart = Address_Null;
    frame.navStartClient = -1;
    frame.navStartId = -1;
    int pathTarget = targetSurvivor;
    if (!IsValidSurvivor(pathTarget) || !IsPlayerAlive(pathTarget)
        || L4D_IsPlayerIncapacitated(pathTarget))
    {
        pathTarget = (g_iSurCount > 0) ? g_iSurvivors[0] : -1;
    }
    if (IsValidSurvivor(pathTarget) && IsPlayerAlive(pathTarget))
    {
        frame.navStartClient = pathTarget;
        float survivorPos[3];
        GetClientAbsOrigin(pathTarget, survivorPos);
        frame.navStart = L4D2Direct_GetTerrorNavArea(survivorPos);
        if (frame.navStart == Address_Null)
        {
            frame.navStart = L4D_GetNearestNavArea(
                survivorPos, 120.0, false, false, false, TEAM_INFECTED);
        }
    }
    if (frame.navStart == Address_Null)
    {
        g_iFrameTargetCacheTick = tick;
        g_iFrameTargetCacheClient = targetSurvivor;
        g_bFrameTargetCacheValid = false;
        SpawnPerf_RecordCandidateBuild((GetEngineTime() - buildStart) * 1000.0);
        return false;
    }
    frame.navStartId = L4D_GetNavAreaID(frame.navStart);

    frame.candidateBudget = g_iFrameSharedCandidateBudget;
    frame.visibilityRayMode = GetEffectiveVisibilityRayMode();
    frame.firstFit = g_bFrameSharedFirstFit;
    frame.minScore = g_fFrameSharedMinScore;
    frame.firstFitScore = g_fFrameSharedFirstFitScore;

    g_iFrameTargetCacheTick = tick;
    g_iFrameTargetCacheClient = targetSurvivor;
    g_bFrameTargetCacheValid = true;
    SpawnFrame_Copy(g_CachedSpawnFrame, frame);

    SpawnPerf_RecordCandidateBuild((GetEngineTime() - buildStart) * 1000.0);
    return true;
}

// Smoker/Hunter 走 ranked 有向候选：范围仍按原始路径距离取，只有排序
// 会把足够高于目标的候选前置，让高点进入有限的评分名额。
static float SpawnSearch_WantedHighSortScale(int zc)
{
    if (!SpawnAccel_CanUseRankedCandidates())
        return 1.0;
    if (zc < 1 || zc > SI_COUNT)
        return 1.0;
    return ClampFloat(gCV.fNavHighSortScale[zc], 0.50, 1.0);
}

static void SpawnSearch_CopyTeamTargets(SpawnSearchCursor cursor,
                                        const int[] clients, const int[] navIds,
                                        int count)
{
    cursor.teamTargetCount = count;
    for (int i = 0; i < count; i++)
    {
        cursor.teamTargetClients[i] = clients[i];
        cursor.teamTargetNavIds[i] = navIds[i];
    }
}

static void SpawnSearch_ConfigureCursor(
    SpawnSearchCursor cursor, int zc, int targetSurvivor,
    float minRange, float maxRange, float graphScanMinRange,
    bool teleportMode,
    int graphTargetClient, int graphTargetNavId,
    bool teamMode, const int[] teamClients, const int[] teamNavIds,
    int teamCount, bool maxInclusive)
{
    SpawnSearch_ResetCursor(cursor);
    cursor.zc = zc;
    cursor.targetSurvivor = targetSurvivor;
    cursor.targetUserid = (targetSurvivor >= 1 && targetSurvivor <= MaxClients
        && IsClientInGame(targetSurvivor)) ? GetClientUserId(targetSurvivor) : 0;
    cursor.minRange = minRange;
    cursor.maxRange = maxRange;
    cursor.graphScanMinRange = graphScanMinRange;
    cursor.teleportMode = teleportMode;
    cursor.graphTeamMode = teamMode;
    cursor.graphMaxInclusive = maxInclusive;
    cursor.graphTargetClient = graphTargetClient;
    cursor.graphTargetNavId = graphTargetNavId;
    if (teamMode)
    {
        SpawnSearch_CopyTeamTargets(cursor, teamClients, teamNavIds, teamCount);
        cursor.teamFingerprint = SpawnAccel_TeamTargetFingerprint(
            teamClients, teamNavIds, teamCount);
    }
    cursor.graphPathLimit = SpawnAccel_GetCandidatePathLimit();
    if (teamMode)
    {
        cursor.graphMinNavDistance = minRange;
        cursor.graphMaxNavDistance = maxRange;
    }
    else
    {
        cursor.graphMinNavDistance = graphScanMinRange > minRange
            ? graphScanMinRange
            : FloatMax(0.0, minRange - NAV_CANDIDATE_RANGE_SLACK);
        cursor.graphMaxNavDistance = maxRange + NAV_CANDIDATE_RANGE_SLACK
            + Tactical_GetMaxHighGroundNavCompensation(zc);
    }
    cursor.graphHighSortMinHeight = gCV.fNavHighSortMinHeight;
    cursor.graphHighSortScale = teamMode ? 1.0 : SpawnSearch_WantedHighSortScale(zc);
    bool haveGraphTarget = teamMode
        ? (teamCount > 0)
        : (graphTargetClient > 0 && graphTargetNavId > 0);
    cursor.source = (haveGraphTarget && SpawnAccel_CanUseGraphCandidates())
        ? SpawnCandidate_Graph : SpawnCandidate_None;
    cursor.active = true;
}

static int g_iTeamExclusionApplied = 0;

// 排除集合变化：同一份扩展快照下重新分页即可（扩展按剩余成员重算每行的最近
// 目标），不需要重建快照，也不重置档位/统计。
static void SpawnSearch_ApplyTeamExclusions(
    SpawnSearchCursor cursor, const int[] excluded, int excludedCount, int key)
{
    if (cursor.teamExclusionKey == key && cursor.teamExcludedCount == excludedCount)
        return;

    cursor.teamExcludedCount = excludedCount;
    for (int i = 0; i < excludedCount; i++)
        cursor.teamExcludedClients[i] = excluded[i];
    cursor.teamExclusionKey = key;
    cursor.graphFetchOffset = 0;
    cursor.graphTotalInRange = -1;
    cursor.graphPageLen = 0;
    cursor.graphPageRow = 0;
    cursor.tertileActive = false;

    // 扩展 1.5.0 下被排除 owner 的候选会在 native 里改归属，热循环的
    // ownerCapacity 永远是 0；这里单独记一笔，否则线上看不出排除是否发生过。
    if (excludedCount > 0)
    {
        g_iTeamExclusionApplied++;
        Debug_Print("[TEAM EXCLUDE] class=%s excluded=%d first=%d total=%d",
            (cursor.zc >= 1 && cursor.zc <= SI_COUNT) ? g_sInfectedClassNames[cursor.zc] : "?",
            excludedCount, excluded[0], g_iTeamExclusionApplied);
    }
}

static bool SpawnSearch_IsOwnerExcluded(SpawnSearchCursor cursor, int ownerClient)
{
    return SpawnAccel_IsTeamExcluded(
        cursor.teamExcludedClients, cursor.teamExcludedCount, ownerClient);
}

// 搜索还没进候选循环就返回 Exhausted 的早退路径以前完全没有日志，只能靠
// PerfStats 的失败次数减 [FIND FAIL] 条数反推。这里按秒节流打一条，并记进
// 总计数，方便矩阵/线上直接看到“为什么连搜都没搜就去了 Director”。
static int g_iSpawnSearchEarlyExhausted = 0;
static float g_fSpawnSearchEarlyExhaustedLogAt = 0.0;

static void SpawnSearch_LogEarlyExhausted(int zc, const char[] reason)
{
    g_iSpawnSearchEarlyExhausted++;
    float now = GetGameTime();
    if (now < g_fSpawnSearchEarlyExhaustedLogAt)
        return;
    g_fSpawnSearchEarlyExhaustedLogAt = now + 1.0;
    Debug_Print("[FIND EARLY-EXHAUSTED] class=%s reason=%s total=%d",
        (zc >= 1 && zc <= SI_COUNT) ? g_sInfectedClassNames[zc] : "?",
        reason, g_iSpawnSearchEarlyExhausted);
}

static void SpawnSearch_EnsureCursor(
    SpawnSearchCursor cursor, int zc, int targetSurvivor,
    float minRange, float maxRange, float graphScanMinRange,
    bool teleportMode,
    int graphTargetClient, int graphTargetNavId)
{
    int teamClients[TEAM_NAV_TARGET_MAX];
    int teamNavIds[TEAM_NAV_TARGET_MAX];
    int teamExcluded[TEAM_NAV_TARGET_MAX];
    int teamCount = 0;
    int teamExcludedCount = 0;
    int teamExclusionKey = 0;
    bool teamMode = SpawnAccel_CanUseTeamCandidates();
    bool maxInclusive = true;
    if (teamMode)
    {
        teamCount = SpawnAccel_CollectEligibleTeamTargets(
            teamClients, teamNavIds, sizeof(teamClients));
        teamExcludedCount = SpawnAccel_CollectTeamExclusions(
            teamClients, teamCount, teamExcluded, sizeof(teamExcluded));
        teamExclusionKey = SpawnAccel_TeamExclusionKey(teamExcluded, teamExcludedCount);
        maxInclusive = maxRange + 0.01 >= Tactical_GetClassPathCap(zc);
    }
    int teamFingerprint = teamMode
        ? SpawnAccel_TeamTargetFingerprint(teamClients, teamNavIds, teamCount)
        : 0;
    bool matches = SpawnSearch_Matches(
        cursor, zc, targetSurvivor, minRange, maxRange,
        graphScanMinRange, teleportMode, teamMode, teamFingerprint,
        maxInclusive);
    SpawnCandidateSource wantedSource;
    if (teamMode)
        wantedSource = (teamCount > 0 && SpawnAccel_CanUseGraphCandidates())
            ? SpawnCandidate_Graph : SpawnCandidate_None;
    else
        wantedSource = graphTargetClient > 0 && graphTargetNavId > 0
            && SpawnAccel_CanUseGraphCandidates()
            ? SpawnCandidate_Graph : SpawnCandidate_None;
    bool graphTargetMoved = !teamMode && wantedSource == SpawnCandidate_Graph
        && (cursor.graphTargetClient != graphTargetClient
            || cursor.graphTargetNavId != graphTargetNavId);
    bool rankedParamsChanged = !teamMode && wantedSource == SpawnCandidate_Graph
        && (cursor.graphHighSortScale != SpawnSearch_WantedHighSortScale(zc)
            || cursor.graphHighSortMinHeight != gCV.fNavHighSortMinHeight);
    if (!matches
        || cursor.source != wantedSource || graphTargetMoved
        || rankedParamsChanged)
    {
        SpawnSearch_ConfigureCursor(
            cursor, zc, targetSurvivor, minRange, maxRange,
            graphScanMinRange, teleportMode,
            graphTargetClient, graphTargetNavId,
            teamMode, teamClients, teamNavIds, teamCount,
            maxInclusive);
    }
    if (teamMode)
        SpawnSearch_ApplyTeamExclusions(
            cursor, teamExcluded, teamExcludedCount, teamExclusionKey);
}

#define SPAWN_TERTILE_NEAR 0
#define SPAWN_TERTILE_MID  1
#define SPAWN_TERTILE_FAR  2

static bool SpawnSearch_TertileEnabled()
{
    return gCV.iSpawnBudgetNear > 0
        || gCV.iSpawnBudgetMid > 0
        || gCV.iSpawnBudgetFar > 0;
}

static int SpawnSearch_TertileBudget(int tertile, int totalBudget)
{
    if (!SpawnSearch_TertileEnabled())
        return totalBudget;
    int cap = 0;
    if (tertile == SPAWN_TERTILE_NEAR)
        cap = gCV.iSpawnBudgetNear;
    else if (tertile == SPAWN_TERTILE_MID)
        cap = gCV.iSpawnBudgetMid;
    else
        cap = gCV.iSpawnBudgetFar;
    if (cap < 0)
        cap = 0;
    if (cap > totalBudget)
        cap = totalBudget;
    return cap;
}

static int SpawnSearch_TertileOfDistance(float navDistance, float lo, float hi)
{
    if (navDistance < 0.0 || hi - lo < 8.0)
        return SPAWN_TERTILE_NEAR;
    float t = (navDistance - lo) / (hi - lo);
    if (t < 0.33333334)
        return SPAWN_TERTILE_NEAR;
    if (t < 0.66666669)
        return SPAWN_TERTILE_MID;
    return SPAWN_TERTILE_FAR;
}

static void SpawnSearch_CountUnreadTertiles(SpawnSearchCursor cursor, int unread[3])
{
    unread[0] = unread[1] = unread[2] = 0;
    for (int row = cursor.graphPageRow; row < cursor.graphPageLen; row++)
    {
        int tertile = cursor.graphPageTertile[row];
        if (tertile < 0 || tertile > 2)
            tertile = SPAWN_TERTILE_NEAR;
        unread[tertile]++;
    }
}

static bool SpawnSearch_TertileCanTake(
    int tertile, int accepted[3], int unread[3],
    int totalBudget, int acceptedHits)
{
    if (acceptedHits >= totalBudget)
        return false;
    if (tertile < 0 || tertile > 2)
        tertile = SPAWN_TERTILE_NEAR;
    int cap = SpawnSearch_TertileBudget(tertile, totalBudget);
    if (accepted[tertile] < cap)
        return true;
    for (int other = 0; other < 3; other++)
    {
        if (other == tertile)
            continue;
        if (accepted[other] < SpawnSearch_TertileBudget(other, totalBudget)
            && unread[other] > 0)
        {
            return false;
        }
    }
    return true;
}

static void SpawnSearch_ShuffleIndexRange(int indices[NAV_CANDIDATE_PAGE_SIZE], int start, int len)
{
    if (len <= 2)
        return;
    int last = start + len - 1;
    for (int row = last; row > start; row--)
    {
        int swap = GetRandomInt(start, row);
        if (swap == row)
            continue;
        int tmp = indices[row];
        indices[row] = indices[swap];
        indices[swap] = tmp;
    }
}

static void SpawnSearch_PreparePageOrder(SpawnSearchCursor cursor, bool ranked)
{
    int count = cursor.graphPageLen;
    for (int row = 0; row < count; row++)
        cursor.graphPageTertile[row] = SPAWN_TERTILE_NEAR;
    cursor.tertileActive = false;
    if (cursor.graphTeamMode || count <= 2)
        return;

    // 近/中/远按当前档搜索环切，所以档数越多单环越窄。10 档下扩圈环只有
    // ~200u，再切三段没有距离含义（2026-08-13 那次 10 档回滚就是踩了这个
    // 坑）。窄环直接退化为单池：整档评分名额一起用，顺序仍由洗牌打散。
    float ringLo = cursor.graphScanMinRange > cursor.minRange
        ? cursor.graphScanMinRange
        : cursor.minRange;
    float ringHi = cursor.maxRange;
    bool wideEnoughRing =
        (ringHi - ringLo) >= NAV_TERTILE_MIN_RING_WIDTH;

    bool tertileOn = SpawnSearch_TertileEnabled() && wideEnoughRing;
    if (!tertileOn)
    {
        if (gCV.bCandidateShuffle && !ranked)
        {
            for (int row = count - 1; row > 0; row--)
            {
                int swap = GetRandomInt(0, row);
                if (swap == row)
                    continue;
                int tmpArea = cursor.graphPage[row];
                cursor.graphPage[row] = cursor.graphPage[swap];
                cursor.graphPage[swap] = tmpArea;
                float tmpNav = cursor.graphPageNavDistance[row];
                cursor.graphPageNavDistance[row] = cursor.graphPageNavDistance[swap];
                cursor.graphPageNavDistance[swap] = tmpNav;
                float tmpRank = cursor.graphPageRankDistance[row];
                cursor.graphPageRankDistance[row] = cursor.graphPageRankDistance[swap];
                cursor.graphPageRankDistance[swap] = tmpRank;
            }
        }
        return;
    }

    // 近/中/远按当前档搜索环切，不用页内 min/max：否则第一页若只覆盖
    // 环的近端，三分位会缩成“近端里再切近中远”，和档位脱节。
    float lo = ringLo;
    float hi = ringHi;
    if (hi < lo)
    {
        float swapRange = lo;
        lo = hi;
        hi = swapRange;
    }

    cursor.tertileActive = true;

    int binIdx[NAV_CANDIDATE_PAGE_SIZE];
    int binLen[3];
    binLen[0] = binLen[1] = binLen[2] = 0;
    for (int row = 0; row < count; row++)
    {
        int tertile = (hi >= lo)
            ? SpawnSearch_TertileOfDistance(cursor.graphPageNavDistance[row], lo, hi)
            : SPAWN_TERTILE_NEAR;
        cursor.graphPageTertile[row] = tertile;
        binLen[tertile]++;
    }
    int binStart[3];
    binStart[0] = 0;
    binStart[1] = binLen[0];
    binStart[2] = binLen[0] + binLen[1];
    int binFill[3];
    binFill[0] = binStart[0];
    binFill[1] = binStart[1];
    binFill[2] = binStart[2];
    for (int row = 0; row < count; row++)
    {
        int tertile = cursor.graphPageTertile[row];
        binIdx[binFill[tertile]++] = row;
    }
    if (gCV.bCandidateShuffle && !ranked)
    {
        SpawnSearch_ShuffleIndexRange(binIdx, binStart[0], binLen[0]);
        SpawnSearch_ShuffleIndexRange(binIdx, binStart[1], binLen[1]);
        SpawnSearch_ShuffleIndexRange(binIdx, binStart[2], binLen[2]);
    }

    int takeN[3];
    takeN[0] = 3;
    takeN[1] = 3;
    takeN[2] = 1;
    int binCursor[3];
    binCursor[0] = binStart[0];
    binCursor[1] = binStart[1];
    binCursor[2] = binStart[2];
    int binEnd[3];
    binEnd[0] = binStart[0] + binLen[0];
    binEnd[1] = binStart[1] + binLen[1];
    binEnd[2] = binStart[2] + binLen[2];

    int order[NAV_CANDIDATE_PAGE_SIZE];
    int outRow = 0;
    int guard = 0;
    while (outRow < count && guard++ < NAV_CANDIDATE_PAGE_SIZE * 4)
    {
        bool progressed = false;
        for (int tertile = 0; tertile < 3; tertile++)
        {
            int remain = takeN[tertile];
            while (remain-- > 0 && binCursor[tertile] < binEnd[tertile] && outRow < count)
            {
                order[outRow++] = binIdx[binCursor[tertile]++];
                progressed = true;
            }
        }
        if (!progressed)
            break;
    }
    for (int tertile = 0; tertile < 3 && outRow < count; tertile++)
    {
        while (binCursor[tertile] < binEnd[tertile] && outRow < count)
            order[outRow++] = binIdx[binCursor[tertile]++];
    }

    int newArea[NAV_CANDIDATE_PAGE_SIZE];
    float newNav[NAV_CANDIDATE_PAGE_SIZE];
    float newRank[NAV_CANDIDATE_PAGE_SIZE];
    int newTertile[NAV_CANDIDATE_PAGE_SIZE];
    for (int row = 0; row < count; row++)
    {
        int src = order[row];
        newArea[row] = cursor.graphPage[src];
        newNav[row] = cursor.graphPageNavDistance[src];
        newRank[row] = cursor.graphPageRankDistance[src];
        newTertile[row] = cursor.graphPageTertile[src];
    }
    for (int row = 0; row < count; row++)
    {
        cursor.graphPage[row] = newArea[row];
        cursor.graphPageNavDistance[row] = newNav[row];
        cursor.graphPageRankDistance[row] = newRank[row];
        cursor.graphPageTertile[row] = newTertile[row];
    }
}

static SpawnCandidateReadResult SpawnSearch_NextCandidate(
    SpawnSearchCursor cursor, int &areaIdx, int &candidateBucket,
    float &navDistance, float &navRankDistance, int &candidateTertile,
    bool &rejectBadFlow, int &ownerClient)
{
    candidateBucket = -1;
    navDistance = -1.0;
    navRankDistance = -1.0;
    candidateTertile = SPAWN_TERTILE_NEAR;
    rejectBadFlow = false;
    ownerClient = cursor.targetSurvivor;
    while (cursor.source != SpawnCandidate_None)
    {
        if (cursor.source == SpawnCandidate_Graph)
        {
            if (cursor.graphPageRow < cursor.graphPageLen)
            {
                int pageRow = cursor.graphPageRow++;
                areaIdx = cursor.graphPage[pageRow];
                navDistance = cursor.graphPageNavDistance[pageRow];
                navRankDistance = cursor.graphPageRankDistance[pageRow];
                candidateTertile = cursor.graphPageTertile[pageRow];
                ownerClient = cursor.graphTeamMode
                    ? cursor.graphPageOwner[pageRow] : cursor.targetSurvivor;
                if (candidateTertile < SPAWN_TERTILE_NEAR || candidateTertile > SPAWN_TERTILE_FAR)
                    candidateTertile = SPAWN_TERTILE_NEAR;
                TryGetBucketByAreaIdx(areaIdx, candidateBucket);
                return SpawnCandidateRead_Found;
            }

            // 本地页已经复制完整，必须消费完才请求下一页。扩展快照的
            // TTL 只限制 native collect 时的结果新鲜度，不得丢弃已重排的未读行。
            cursor.graphPageLen = 0;
            cursor.graphPageRow = 0;
            if (cursor.graphTotalInRange >= 0
                && cursor.graphFetchOffset >= cursor.graphTotalInRange)
            {
                return SpawnCandidateRead_Exhausted;
            }

            bool teamMode = cursor.graphTeamMode && SpawnAccel_CanUseTeamCandidates();
            bool ranked = !teamMode && cursor.graphHighSortScale < 0.999
                && SpawnAccel_CanUseRankedCandidates();
            int prepareStatus;
            if (teamMode)
            {
                if (cursor.teamTargetCount <= 0)
                    return SpawnCandidateRead_Exhausted;
                prepareStatus = SpawnAccel_PrepareTeamCandidates(
                    cursor.teamTargetClients, cursor.teamTargetNavIds,
                    cursor.teamTargetCount, NAV_CANDIDATE_RESULT_TTL);
            }
            else
            {
                prepareStatus = ranked
                    ? SpawnAccel_PrepareTargetCandidatesRanked(
                        cursor.graphTargetClient, NAV_CANDIDATE_RESULT_TTL,
                        cursor.graphHighSortMinHeight, cursor.graphHighSortScale)
                    : SpawnAccel_PrepareTargetCandidates(
                        cursor.graphTargetClient, NAV_CANDIDATE_RESULT_TTL);
            }
            if (prepareStatus == ANNE_SPAWN_NAV_CANDIDATE_UNAVAILABLE)
            {
                if (SpawnAccel_IsDynamicGraphPending())
                    return SpawnCandidateRead_Pending;
                g_bSpawnAccelGraphCandidatesAvailable = false;
                cursor.source = SpawnCandidate_None;
                Debug_Print("[SPAWN ACCEL] directed candidates unavailable during search; all-Nav fallback disabled");
                return SpawnCandidateRead_Exhausted;
            }
            if (prepareStatus <= 0)
                return SpawnCandidateRead_Pending;

            float resultAgeMs;
            int totalInRange;
            int page[NAV_CANDIDATE_PAGE_SIZE];
            float pageNavDistance[NAV_CANDIDATE_PAGE_SIZE];
            float pageRankDistance[NAV_CANDIDATE_PAGE_SIZE];
            int pageOwner[NAV_CANDIDATE_PAGE_SIZE];
            int count;
            if (teamMode)
            {
                count = SpawnAccel_CollectTeamCandidatesPage(
                    cursor.teamTargetClients,
                    cursor.teamTargetNavIds,
                    cursor.teamTargetCount,
                    cursor.graphMinNavDistance,
                    cursor.graphMaxNavDistance,
                    cursor.graphMaxInclusive,
                    cursor.graphFetchOffset,
                    page,
                    pageNavDistance,
                    pageOwner,
                    NAV_CANDIDATE_PAGE_SIZE,
                    resultAgeMs,
                    totalInRange,
                    cursor.teamExcludedClients,
                    cursor.teamExcludedCount);
                for (int row = 0; row < count; row++)
                    pageRankDistance[row] = pageNavDistance[row];
            }
            else if (ranked)
            {
                count = AnneSpawn_NavCandidatesCollectRanked(
                    cursor.graphTargetClient,
                    cursor.graphTargetNavId,
                    cursor.graphMinNavDistance,
                    cursor.graphMaxNavDistance,
                    cursor.graphPathLimit,
                    FloatMax(NAV_CANDIDATE_TEAM_EXCLUSION, gCV.fSpawnMin),
                    NAV_CANDIDATE_RESULT_TTL,
                    cursor.graphHighSortMinHeight,
                    cursor.graphHighSortScale,
                    cursor.graphFetchOffset,
                    page,
                    pageNavDistance,
                    pageRankDistance,
                    NAV_CANDIDATE_PAGE_SIZE,
                    resultAgeMs,
                    totalInRange);
            }
            else
            {
                count = AnneSpawn_NavCandidatesCollect(
                    cursor.graphTargetClient,
                    cursor.graphTargetNavId,
                    cursor.graphMinNavDistance,
                    cursor.graphMaxNavDistance,
                    cursor.graphPathLimit,
                    FloatMax(NAV_CANDIDATE_TEAM_EXCLUSION, gCV.fSpawnMin),
                    NAV_CANDIDATE_RESULT_TTL,
                    cursor.graphFetchOffset,
                    page,
                    pageNavDistance,
                    NAV_CANDIDATE_PAGE_SIZE,
                    resultAgeMs,
                    totalInRange);
                for (int row = 0; row < count; row++)
                    pageRankDistance[row] = pageNavDistance[row];
            }
            if (count == ANNE_SPAWN_NAV_CANDIDATE_UNAVAILABLE)
            {
                if (SpawnAccel_IsDynamicGraphPending())
                    return SpawnCandidateRead_Pending;
                g_bSpawnAccelGraphCandidatesAvailable = false;
                cursor.source = SpawnCandidate_None;
                Debug_Print("[SPAWN ACCEL] directed candidate collect unavailable; all-Nav fallback disabled");
                return SpawnCandidateRead_Exhausted;
            }
            if (count == ANNE_SPAWN_NAV_CANDIDATE_PENDING)
                return SpawnCandidateRead_Pending;

            cursor.graphTotalInRange = totalInRange;
            if (count == 0 && totalInRange == 0 && cursor.graphFetchOffset == 0)
            {
                Debug_Print("[SPAWN ACCEL] directed range exhausted target=%d nav=%d range=%.1f..%.1f; widening directed range",
                    cursor.graphTargetClient, cursor.graphTargetNavId,
                    cursor.graphMinNavDistance, cursor.graphMaxNavDistance);
                return SpawnCandidateRead_Exhausted;
            }
            if (count <= 0)
                return SpawnCandidateRead_Exhausted;

            cursor.graphFetchOffset += count;
            cursor.graphPageLen = count;
            for (int row = 0; row < count; row++)
            {
                cursor.graphPage[row] = page[row];
                cursor.graphPageNavDistance[row] = pageNavDistance[row];
                cursor.graphPageRankDistance[row] = pageRankDistance[row];
                cursor.graphPageOwner[row] = teamMode
                    ? pageOwner[row] : cursor.targetSurvivor;
                cursor.graphPageTertile[row] = SPAWN_TERTILE_NEAR;
            }
            // 按当前档搜索环的路径距离三分位交错消费：近:中:远 = 3:3:1，
            // 评分名额默认 6/5/1。非 ranked 时三分位内部仍可洗牌；
            // ranked 高点通道只做三分位交错，组内保序。
            SpawnSearch_PreparePageOrder(cursor, ranked);
            continue;
        }

        return SpawnCandidateRead_Exhausted;
    }
    return SpawnCandidateRead_Exhausted;
}

static bool SpawnSearch_BindOwnerFrame(int owner, SpawnFrameContext frame)
{
    if (!IsEligibleSpawnTarget(owner))
        return false;

    GetClientEyePosition(owner, frame.targetPoint);
    frame.refEyeZ = frame.targetPoint[2];
    float origin[3];
    GetClientAbsOrigin(owner, origin);
    frame.targetFootZ = origin[2];
    frame.navStartClient = owner;
    frame.navStart = L4D2Direct_GetTerrorNavArea(origin);
    if (frame.navStart == Address_Null)
    {
        frame.navStart = L4D_GetNearestNavArea(
            origin, 120.0, false, false, false, TEAM_INFECTED);
    }
    if (frame.navStart == Address_Null)
        return false;
    frame.navStartId = L4D_GetNavAreaID(frame.navStart);
    SpawnCore_TryGetTargetBucket(owner, frame.centerBucket);
    frame.positionCheckBucket = frame.centerBucket;
    GetTargetAnchorPos(frame.center, owner);
    return true;
}

static SpawnSearchResult FindSpawnPosViaNavAreaStepForCursor(
    SpawnSearchCursor cursor,
    int zc, int targetSurvivor, float minRange, float maxRange,
    float graphScanMinRange, bool teleportMode,
    float outPos[3], int &outAreaIdx, SpawnScoreDbg dbgOut)
{
    outAreaIdx = -1;
    if (SpawnAccel_ShouldWaitForGraph())
        return SpawnSearch_Pending;

    if (SpawnAccel_CanUseTeamCandidates())
    {
        int teamClients[TEAM_NAV_TARGET_MAX];
        int teamNavIds[TEAM_NAV_TARGET_MAX];
        if (SpawnAccel_CollectEligibleTeamTargets(
                teamClients, teamNavIds, sizeof(teamClients)) <= 0)
        {
            SpawnSearch_LogEarlyExhausted(zc, "team owner set empty (no alive/mobile survivor)");
            SpawnSearch_ResetCursor(cursor);
            SpawnPerf_RecordAttempt(0.0, false);
            return SpawnSearch_Exhausted;
        }
    }

    SpawnFrameContext frame;
    if (!SpawnSearch_BuildFrameContext(targetSurvivor, frame))
    {
        SpawnSearch_LogEarlyExhausted(zc, "frame context unavailable");
        SpawnSearch_ResetCursor(cursor);
        SpawnPerf_RecordAttempt(0.0, false);
        return SpawnSearch_Exhausted;
    }
    SpawnSearch_EnsureCursor(
        cursor, zc, targetSurvivor, minRange, maxRange, graphScanMinRange,
        teleportMode, frame.navStartClient, frame.navStartId);
    if (cursor.graphTeamMode && cursor.teamTargetCount <= 0)
    {
        SpawnSearch_LogEarlyExhausted(zc, "cursor has no team targets");
        SpawnSearch_ResetCursor(cursor);
        SpawnPerf_RecordAttempt(0.0, false);
        return SpawnSearch_Exhausted;
    }

    float sliceStart = GetEngineTime();
    int sliceInspected = 0;
    int sliceExpensive = 0;
    int acceptedHits = 0;
    int boundOwner = -1;
    int tertileAccepted[3];
    tertileAccepted[0] = tertileAccepted[1] = tertileAccepted[2] = 0;
    bool exhausted = false;
    bool foundThisTick = false;
    bool fullRetry = SpawnAttempts_IsFullRetry(zc, teleportMode);
    float bestScore = -1.0e9;
    float bestQuality = -1.0e9;
    float now = GetGameTime();
    SpawnScoreDbg bestDbg;
    while (sliceInspected < gCV.iSpawnNavCandidatesPerSlice
        && sliceExpensive < gCV.iSpawnNavExpensivePerSlice
        && acceptedHits < frame.candidateBudget
        && (GetEngineTime() - sliceStart) * 1000.0 < gCV.fSpawnNavSliceBudgetMs)
    {
        int areaIdx;
        int candidateBucket;
        float navDistance;
        float navRankDistance;
        int candidateTertile;
        bool rejectBadFlow;
        int ownerClient;
        SpawnCandidateReadResult readResult = SpawnSearch_NextCandidate(
            cursor, areaIdx, candidateBucket, navDistance,
            navRankDistance, candidateTertile, rejectBadFlow, ownerClient);
        if (readResult == SpawnCandidateRead_Pending)
            break;
        if (readResult == SpawnCandidateRead_Exhausted)
        {
            exhausted = true;
            break;
        }

        sliceInspected++;
        cursor.inspected++;

        int evalTarget = targetSurvivor;
        if (cursor.graphTeamMode)
        {
            if (!IsEligibleSpawnTarget(ownerClient))
            {
                cursor.stats.ownerInvalid++;
                SpawnPerf_RecordFilterByOwnerInvalid();
                continue;
            }
            // 只跳过被本游标显式排除（已满且队伍里还有没满的人）的 owner。
            // 不能直接看 IsAtCapacity：全员都满时排除列表为空，此时必须继续
            // 围着队伍找点，由 target_override 在选目标阶段分流，而不是把所有
            // 候选丢掉后退到 Director。
            if (SpawnSearch_IsOwnerExcluded(cursor, ownerClient))
            {
                cursor.stats.ownerCapacity++;
                SpawnPerf_RecordFilterByOwnerCapacity();
                continue;
            }
            // 连续候选常属于同一 owner；只有 owner 变化时才重绑评估帧，
            // 避免每行重复做眼位/NavArea/扇区中心查询。
            if (ownerClient != boundOwner)
            {
                if (!SpawnSearch_BindOwnerFrame(ownerClient, frame))
                {
                    boundOwner = -1;
                    continue;
                }
                boundOwner = ownerClient;
            }
            evalTarget = ownerClient;
        }

        // 放宽后会有大量后方候选涌入评估管线，每个都要做昂贵的可见性
        // 检查，把 Director 兜底拖到永远轮不上。每个距离层只评估有限个
        // "本应被后方硬拒绝"的候选，超出预算直接跳过。
        if (gCV.iSpawnBehindEvalBudget > 0
            && SpawnScore_IsBehindSoftened(frame.centerBucket, fullRetry)
            && SpawnScore_IsBehindBeyondGap(candidateBucket, frame.centerBucket, zc))
        {
            if (cursor.behindBudgetUsed >= gCV.iSpawnBehindEvalBudget)
            {
                cursor.stats.behindBudget++;
                SpawnPerf_RecordFilterByBehindBudget();
                continue;
            }
            cursor.behindBudgetUsed++;
        }

        if (cursor.tertileActive)
        {
            int unread[3];
            SpawnSearch_CountUnreadTertiles(cursor, unread);
            if (!SpawnSearch_TertileCanTake(
                    candidateTertile, tertileAccepted, unread,
                    frame.candidateBudget, acceptedHits))
            {
                continue;
            }
        }
        bool usedExpensive;
        SpawnScoreDbg candDbg;
        bool accepted = SpawnCore_EvaluateNavCandidate(
            zc, evalTarget,
            frame.targetPoint, minRange,
            maxRange, teleportMode, fullRetry,
            areaIdx, navDistance, navRankDistance,
            candidateBucket, rejectBadFlow,
            frame.mapMaxFlowDist, frame.finaleArea,
            frame.centerBucket, frame.refEyeZ, frame.targetFootZ,
            frame.navStart, frame.visibilityRayMode,
            frame.minScore, now, candDbg,
            cursor.stats, usedExpensive);
        if (usedExpensive)
            sliceExpensive++;
        if (!accepted)
            continue;

        acceptedHits++;
        if (candidateTertile < 0 || candidateTertile > 2)
            candidateTertile = SPAWN_TERTILE_NEAR;
        tertileAccepted[candidateTertile]++;
        // 最终分会被钳到 100，高点候选很容易并列满分。严格 `>` 会退化成
        // “ranked 顺序里第一个撞顶的点获胜”，让距离/Flow/分散/战术分全部
        // 失效。并列时改用未加高点奖励的加权质量分决胜。
        bool better;
        if (!foundThisTick)
            better = true;
        else if (candDbg.total > bestScore + SPAWN_SCORE_TIE_EPSILON)
            better = true;
        else if (candDbg.total >= bestScore - SPAWN_SCORE_TIE_EPSILON
            && candDbg.weightedQuality > bestQuality + SPAWN_SCORE_TIE_EPSILON)
            better = true;
        else
            better = false;

        if (better)
        {
            foundThisTick = true;
            bestScore = candDbg.total;
            bestQuality = candDbg.weightedQuality;
            SpawnScore_CopyDbg(bestDbg, candDbg);
        }
        if (frame.firstFit && candDbg.total >= frame.firstFitScore)
            break;
    }

    float sliceMs = (GetEngineTime() - sliceStart) * 1000.0;
    cursor.elapsedMs += sliceMs;
    SpawnPerf_RecordSlice(sliceMs);

    if (foundThisTick)
    {
        Debug_Print("[SCORE BUDGET] near=%d/%d mid=%d/%d far=%d/%d accepted=%d budget=%d inspected=%d expensive=%d",
            tertileAccepted[0], SpawnSearch_TertileBudget(SPAWN_TERTILE_NEAR, frame.candidateBudget),
            tertileAccepted[1], SpawnSearch_TertileBudget(SPAWN_TERTILE_MID, frame.candidateBudget),
            tertileAccepted[2], SpawnSearch_TertileBudget(SPAWN_TERTILE_FAR, frame.candidateBudget),
            acceptedHits, frame.candidateBudget, sliceInspected, sliceExpensive);
        SpawnScore_CopyDbg(dbgOut, bestDbg);
        SpawnCore_CopyPos(outPos, bestDbg.pos);
        outAreaIdx = bestDbg.areaIdx;
        SpawnPerf_RecordAttempt(cursor.elapsedMs, true);
        SpawnSearch_ResetCursor(cursor);
        return SpawnSearch_Found;
    }
    if (!exhausted)
        return SpawnSearch_Pending;

    Debug_Print("[FIND FAIL] navRange=%.1f..%.1f graphScanMin=%.1f inspected=%d. Filters: cd=%d,flag=%d,flow=%d,behindFlow=%d,dist=%d,sep=%d,stuck=%d,vis=%d,path=%d,pos=%d,score=%d,bkt=%d,ownerInvalid=%d,ownerCapacity=%d,behindBudget=%d",
                cursor.minRange, cursor.maxRange, cursor.graphScanMinRange,
                cursor.inspected,
                cursor.stats.cooldown, cursor.stats.flags,
                cursor.stats.flow, cursor.stats.behindFlow,
                cursor.stats.distance,
                cursor.stats.separation,
                cursor.stats.stuck,
                cursor.stats.visibility, cursor.stats.path,
                cursor.stats.position, cursor.stats.score,
                cursor.stats.bucket, cursor.stats.ownerInvalid,
                cursor.stats.ownerCapacity, cursor.stats.behindBudget);
    SpawnPerf_RecordAttempt(cursor.elapsedMs, false);
    SpawnSearch_ResetCursor(cursor);
    return SpawnSearch_Exhausted;
}

SpawnSearchResult FindSpawnPosViaNavAreaStep(
    int zc, int targetSurvivor, float minRange, float maxRange,
    float graphScanMinRange, bool teleportMode,
    float outPos[3], int &outAreaIdx, SpawnScoreDbg dbgOut)
{
    int idx = zc - 1;
    if (idx < 0 || idx >= SI_COUNT)
        return SpawnSearch_Exhausted;

    if (teleportMode)
    {
        return FindSpawnPosViaNavAreaStepForCursor(
            g_TeleportSpawnSearchCursors[idx], zc, targetSurvivor,
            minRange, maxRange, graphScanMinRange, true,
            outPos, outAreaIdx, dbgOut);
    }

    return FindSpawnPosViaNavAreaStepForCursor(
        g_NormalSpawnSearchCursors[idx], zc, targetSurvivor,
        minRange, maxRange, graphScanMinRange, false,
        outPos, outAreaIdx, dbgOut);
}

// 计算到任意幸存者“眼睛”的最小距离，用于刷出硬下限判定。
float GetMinEyeDistSquaredToAnySurvivor(const float pos[3])
{
    float best = 1.0e20;
    int snapshotCount = Visibility_GetEyeSnapshotCount();
    if (snapshotCount > 0)
    {
        for (int slot = 0; slot < snapshotCount; slot++)
        {
            int client;
            float eyes[3], viewDir[2];
            if (!Visibility_GetEyeSnapshot(slot, client, eyes, viewDir))
                continue;
            float distanceSq = GetVectorDistance(pos, eyes, true);
            if (distanceSq < best)
                best = distanceSq;
        }
        return best;
    }

    return GetMinLiveEyeDistSquaredToAnySurvivor(pos);
}

// 低频最终验证/日志使用实时眼位，不复用候选扫描快照。除了让日志距离可独立
// 核验，也避免同 tick 内其他插件传送生还者时记录到传送前的旧眼位。
float GetMinLiveEyeDistSquaredToAnySurvivor(const float pos[3])
{
    float best = 1.0e20;
    float eyes[3];
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsValidSurvivor(i) || !IsPlayerAlive(i))
            continue;

        GetClientEyePosition(i, eyes);
        float distanceSq = GetVectorDistance(pos, eyes, true);
        if (distanceSq < best)
            best = distanceSq;
    }
    return best;
}

stock float GetMinEyeDistToAnySurvivor(const float pos[3])
{
    return SquareRoot(GetMinEyeDistSquaredToAnySurvivor(pos));
}
