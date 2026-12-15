#if defined _infected_control_path_cache_included
    #endinput
#endif
#define _infected_control_path_cache_included

#define PATH_NO_BUILD_PENALTY     1999.0

static StringMap g_PathCacheMinPass = null;  // "idG|idS" -> float min passed limit
static StringMap g_PathCacheMaxFail = null;  // "idG|idS" -> float max failed limit
static float g_fFallbackPathCacheExpiresAt = 0.0;

void PathCache_Init()
{
    if (g_PathCacheMinPass == null)
        g_PathCacheMinPass = new StringMap();
    if (g_PathCacheMaxFail == null)
        g_PathCacheMaxFail = new StringMap();
    g_fFallbackPathCacheExpiresAt = 0.0;
}

// 仅按 (idG, idS) 建键，配合单调上下界 [maxFail, minPass] 实现零量化误差缓存。
static void PathCache_BuildKey(Address navGoal, Address navStart, char[] outKey, int maxlen)
{
    int idG = (navGoal  != Address_Null) ? L4D_GetNavAreaID(navGoal)  : -1;
    int idS = (navStart != Address_Null) ? L4D_GetNavAreaID(navStart) : -1;
    Format(outKey, maxlen, "%d|%d", idG, idS);
}

static bool PathCache_TryGetMonotonic(const char[] key, float limitCost, bool &okOut)
{
    if (limitCost <= 0.0)
        return false;
    float bound;
    if (g_PathCacheMinPass != null && g_PathCacheMinPass.GetValue(key, bound) && limitCost >= bound)
    {
        okOut = true;
        return true;
    }
    if (g_PathCacheMaxFail != null && g_PathCacheMaxFail.GetValue(key, bound) && limitCost <= bound)
    {
        okOut = false;
        return true;
    }
    return false;
}

static void PathCache_PutMonotonic(const char[] key, float limitCost, bool ok)
{
    if (limitCost <= 0.0)
        return;
    if (ok)
    {
        if (g_PathCacheMinPass == null) return;
        float existing;
        if (!g_PathCacheMinPass.GetValue(key, existing) || limitCost < existing)
            g_PathCacheMinPass.SetValue(key, limitCost);
    }
    else
    {
        if (g_PathCacheMaxFail == null) return;
        float existing;
        if (!g_PathCacheMaxFail.GetValue(key, existing) || limitCost > existing)
            g_PathCacheMaxFail.SetValue(key, limitCost);
    }
}

// 仅清结果表。
void ClearPathCache()
{
    if (g_bSpawnAccel)
        AnneSpawn_ClearPathCache();
    if (g_PathCacheMinPass != null) g_PathCacheMinPass.Clear();
    if (g_PathCacheMaxFail != null) g_PathCacheMaxFail.Clear();
    g_fFallbackPathCacheExpiresAt = 0.0;
}

static bool PathCache_PathExists(Address navGoal, Address navStart, float limitCost)
{
    if (g_bSpawnAccel)
    {
        int idGoal = L4D_GetNavAreaID(navGoal);
        int idStart = L4D_GetNavAreaID(navStart);
        int quantizedLength = 0;
        if (gCV.bPathCacheEnable)
            quantizedLength = RoundToNearest(limitCost / gCV.fPathCacheQuantize);

        return AnneSpawn_PathExists(navGoal, idGoal, navStart, idStart,
                                    limitCost, quantizedLength,
                                    TEAM_INFECTED, false,
                                    gCV.bPathCacheEnable);
    }

    if (gCV.bPathCacheEnable)
    {
        // SourcePawn 无法读取扩展的 blocker epoch；按扩展同样的 1 秒粒度
        // 淘汰 fallback 结果，避免动态 blocker 长时间沿用旧可达性。
        float now = GetGameTime();
        if (now >= g_fFallbackPathCacheExpiresAt)
        {
            if (g_PathCacheMinPass != null)
                g_PathCacheMinPass.Clear();
            if (g_PathCacheMaxFail != null)
                g_PathCacheMaxFail.Clear();
            g_fFallbackPathCacheExpiresAt = now + 1.0;
        }
        char key[32];
        PathCache_BuildKey(navGoal, navStart, key, sizeof key);
        bool okCached;
        if (PathCache_TryGetMonotonic(key, limitCost, okCached))
            return okCached;

        bool ok = L4D2_NavAreaBuildPath(
            navGoal, navStart, limitCost, TEAM_INFECTED, false);
        PathCache_PutMonotonic(key, limitCost, ok);
        return ok;
    }

    return L4D2_NavAreaBuildPath(
        navGoal, navStart, limitCost, TEAM_INFECTED, false);
}

// 使用搜索会话缓存的生还者 Nav 起点。minRing 只在图不可用且 direct
// 距离无法证明满足下限时启用，形成有向路径的 [min,max] 布尔区间判定。
stock float PathPenalty_NoBuildFromStart(const float candPos[3], Address navStart,
                                         float ring, float spawnmax,
                                         bool finaleArea,
                                         float minRing = 0.0)
{
    if (navStart == Address_Null)
        return PATH_NO_BUILD_PENALTY;

    // 贴地后只能匹配脚下同层的 Nav，避免隔墙或隔层借到另一条路径。
    float queryPos[3];
    queryPos[0] = candPos[0];
    queryPos[1] = candPos[1];
    queryPos[2] = candPos[2] + 2.0;
    Address navGoal = L4D2Direct_GetTerrorNavArea(queryPos, 48.0);
    if (navGoal == Address_Null)
        navGoal = L4D_GetNearestNavArea(queryPos, 48.0, false, true, true, TEAM_INFECTED);
    if (navGoal == Address_Null
        || FloatAbs(L4D_NavArea_GetZ(navGoal, queryPos) - candPos[2]) > MAX_SAME_AREA_DROP_Z
        || L4D_NavArea_IsBlocked(navGoal, TEAM_INFECTED, false)
        || !IsValidFlags(L4D_GetNavArea_SpawnAttributes(navGoal), finaleArea))
        return PATH_NO_BUILD_PENALTY;

    // ring 已经是有向 Nav 距离上限，只留少量边界余量给最终随机点反查 Nav。
    float limitCost = FloatMin(
        ring + NAV_CANDIDATE_RANGE_SLACK,
        spawnmax * NAV_PATH_DISTANCE_SCALE + NAV_CANDIDATE_RANGE_SLACK
            + NAV_HIGH_GROUND_MAX_COMP);

    if (!PathCache_PathExists(navGoal, navStart, limitCost))
        return PATH_NO_BUILD_PENALTY;

    // 若在职业下限内已经可达，真实有向路径距离过近，拒绝该点。
    if (minRing > 0.0 && PathCache_PathExists(navGoal, navStart, minRing))
        return PATH_NO_BUILD_PENALTY;
    return 0.0;
}

// 兼容调试和非会话调用：先解析一次目标生还者，再走同一套路径判定。
stock float PathPenalty_NoBuild(const float candPos[3], int targetSur, float ring, float spawnmax)
{
    // 选目标幸存者：优先 targetSur，其次任意存活
    int surv = -1;
    if (IsValidSurvivor(targetSur) && IsPlayerAlive(targetSur) && !L4D_IsPlayerIncapacitated(targetSur))
    {
        surv = targetSur;
    }
    else
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsValidSurvivor(i) && IsPlayerAlive(i) && !L4D_IsPlayerIncapacitated(i))
            { surv = i; break; }
        }
    }
    if (surv == -1) return PATH_NO_BUILD_PENALTY; // 没有可用幸存者，按“不可达”

    // 生还者位置（与你 SpawnInfected 的口径一致）
    float survPos[3];
    GetClientAbsOrigin(surv, survPos);

    // 必须用最终随机坐标重新找最近 NavArea。
    // 只信任扫描中的 areaAddr 会放过边缘/重叠/断层上的坏落点。
    Address navStart = L4D2Direct_GetTerrorNavArea(survPos);
    if (navStart == Address_Null)
        navStart = L4D_GetNearestNavArea(survPos, 120.0, false, false, false, TEAM_INFECTED);
    bool finaleArea = L4D_IsMissionFinalMap() && L4D2_GetCurrentFinaleStage() < FINALE_STAGE_ESCAPE;
    return PathPenalty_NoBuildFromStart(candPos, navStart, ring, spawnmax, finaleArea);
}
