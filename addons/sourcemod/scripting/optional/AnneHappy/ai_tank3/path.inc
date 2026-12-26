#if defined _ai_tank3_path_included
    #endinput
#endif
#define _ai_tank3_path_included

// =========================================================================
// 路径快照
// 移动决策先看 NextBot 自己打算怎么走：前面有没有梯子、攀爬、下落、跳跃间隙，路径终点能不能走到目标。
// 快照不可用时才退回“附近有没有梯子实体”的物理检测。
// =========================================================================

bool Path_IsExtensionReady()
{
    return LibraryExists(ANNE_NEXTBOT_LIBRARY) &&
        GetFeatureStatus(FeatureType_Native, "AnneNextBot_IsActive") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "AnneNextBot_SetPathConsumer") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "AnneNextBot_GetPathSnapshotInfo") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "AnneNextBot_GetPathSegment") == FeatureStatus_Available &&
        AnneNextBot_IsActive();
}

void Path_EnableConsumer()
{
    if (g_bPathConsumerEnabled)
        return;

    g_bPathConsumerEnabled = Path_IsExtensionReady() && AnneNextBot_SetPathConsumer(AnneNextBotPathConsumer_Tank, true);
    if (!g_bPathConsumerEnabled && log != null)
        log.error("anne_nextbot path snapshots unavailable: path bhop disabled, ladder checks fall back to entities");
}

void Path_DisableConsumer()
{
    if (g_bPathConsumerEnabled && Path_IsExtensionReady())
        AnneNextBot_SetPathConsumer(AnneNextBotPathConsumer_Tank, false);
    g_bPathConsumerEnabled = false;
}

bool Path_ReadSegment(int client, int index, float goal[3], int &segmentType, Address &navArea)
{
    int traverseType;
    float pathForward[3], length, distanceFromStart;
    return AnneNextBot_GetPathSegment(client, index, navArea, traverseType, goal, segmentType, pathForward, length, distanceFromStart);
}

void Path_MarkBlockHop(int client, float dist, float tailDist, bool usesFirst)
{
    if (g_TankPath[client].blockHopDist < 0.0 || dist < g_TankPath[client].blockHopDist)
    {
        g_TankPath[client].blockHopDist = dist;
        g_TankPath[client].blockHopTailDist = tailDist;
        g_TankPath[client].blockHopUsesFirst = usesFirst;
    }
}

public void AnneNextBot_OnTankPathSnapshotUpdated(int client)
{
    if (!g_cvEnable.BoolValue || !isAiTank(client))
        return;

    State_EnsureOwner(client);
    g_TankPath[client].snapshotDirty = true;
    g_TankPath[client].snapshotTime = GetGameTime();
}

bool Path_ComputeReachesTargetCached(int client, const float pos[3], int target, const float targetPos[3])
{
    // 快照被截断时看不到终点，按走得到处理，不因此关闭直追
    if (!g_TankPath[client].complete || !g_TankPath[client].hasLastSegment)
        return true;

    Address targetArea = view_as<Address>(L4D_GetLastKnownArea(target));
    if (targetArea != Address_Null && g_TankPath[client].lastArea == targetArea)
        return true;

    float allowed = AIPathMovement_GetDistance2D(pos, targetPos) * PATH_REACH_TARGET_RATIO;
    if (allowed < PATH_REACH_TARGET_MIN_2D)
        allowed = PATH_REACH_TARGET_MIN_2D;
    return AIPathMovement_GetDistance2D(g_TankPath[client].lastGoal, targetPos) <= allowed &&
        FloatAbs(g_TankPath[client].lastGoal[2] - targetPos[2]) <= PATH_REACH_TARGET_Z;
}

void Path_RefreshDynamicSummary(int client, const float pos[3], int target, const float targetPos[3])
{
    float firstDist = g_TankPath[client].hasFirstGoal
        ? AIPathMovement_GetDistance2D(pos, g_TankPath[client].firstGoal)
        : 0.0;

    if (g_TankPath[client].ladderTailDist >= 0.0)
        g_TankPath[client].ladderDist = g_TankPath[client].ladderUsesFirst
            ? (firstDist + g_TankPath[client].ladderTailDist)
            : g_TankPath[client].ladderTailDist;

    if (g_TankPath[client].blockHopTailDist >= 0.0)
        g_TankPath[client].blockHopDist = g_TankPath[client].blockHopUsesFirst
            ? (firstDist + g_TankPath[client].blockHopTailDist)
            : g_TankPath[client].blockHopTailDist;

    if (g_TankPath[client].dropTailDist >= 0.0)
        g_TankPath[client].dropDist = g_TankPath[client].dropUsesFirst
            ? (firstDist + g_TankPath[client].dropTailDist)
            : g_TankPath[client].dropTailDist;

    g_TankPath[client].reachesTarget = target > 0
        ? Path_ComputeReachesTargetCached(client, pos, target, targetPos)
        : false;
}

// 由 AnneNextBot_OnTankPathSnapshotUpdated 事件驱动解析；中间帧零 Native 增量更新距离，并保留过期/未通知兜底
void Path_Update(int client, const float pos[3], int target, const float targetPos[3])
{
    int tick = GetGameTickCount();
    if (g_TankPath[client].tick == tick && !g_TankPath[client].snapshotDirty)
        return;

    float now = GetGameTime();
    if (!g_bPathConsumerEnabled)
    {
        if (g_TankPath[client].fresh)
            g_TankPath[client].Reset();
        g_TankPath[client].tick = tick;
        g_TankPath[client].time = now;
        return;
    }

    bool needParse = g_TankPath[client].snapshotDirty;
    if (!needParse)
    {
        if (g_TankPath[client].fresh)
        {
            float age = now - g_TankPath[client].snapshotTime;
            if (age >= 0.0 && age <= PATH_STALE_TIME)
            {
                g_TankPath[client].tick = tick;
                g_TankPath[client].time = now;
                Path_RefreshDynamicSummary(client, pos, target, targetPos);
                return;
            }
            needParse = true;
        }
        else
        {
            if (now - g_TankPath[client].lastPollTime < PATH_FALLBACK_POLL_INTERVAL)
            {
                g_TankPath[client].tick = tick;
                g_TankPath[client].time = now;
                return;
            }
            needParse = true;
        }
    }

    g_TankPath[client].Reset();
    g_TankPath[client].tick = tick;
    g_TankPath[client].time = now;
    g_TankPath[client].lastPollTime = now;

    int count, currentIndex;
    bool complete;
    float age;
    if (!AnneNextBot_GetPathSnapshotInfo(client, count, currentIndex, complete, age))
        return;
    if (count < 1 || currentIndex < 0 || currentIndex >= count || age < 0.0 || age > PATH_STALE_TIME)
        return;

    g_TankPath[client].fresh = true;
    g_TankPath[client].snapshotTime = now - age;
    g_TankPath[client].count = count;
    g_TankPath[client].currentIndex = currentIndex;
    g_TankPath[client].complete = complete;

    int end = currentIndex + PATH_SCAN_MAX_SEGMENTS;
    if (end > count)
        end = count;

    float previousGoal[3], goal[3];
    previousGoal = pos;
    float reachDist = 0.0;
    float reachTail = 0.0;
    int segmentType;
    Address navArea;
    for (int index = currentIndex; index < end; index++)
    {
        if (!Path_ReadSegment(client, index, goal, segmentType, navArea))
            break;

        // 段类型描述的是“怎么从上一个目标点走到这一段的目标点”：
        // 梯子段的目标点就是上/下梯入口；攀爬、下落、跳跃间隙从上一个目标点开始
        float segDist = AIPathMovement_GetDistance2D(previousGoal, goal);
        float startDist, startTail;
        bool startUsesFirst;
        if (index == currentIndex)
        {
            g_TankPath[client].hasFirstGoal = true;
            g_TankPath[client].firstGoal = goal;
            startDist = 0.0;
            startTail = 0.0;
            startUsesFirst = false;
            reachDist = segDist;
            reachTail = 0.0;
        }
        else
        {
            startDist = reachDist;
            startTail = reachTail;
            startUsesFirst = true;
            reachDist += segDist;
            reachTail += segDist;
        }
        float rise = goal[2] - previousGoal[2];

        AnneNextBotPathSegmentType type = view_as<AnneNextBotPathSegmentType>(segmentType);
        switch (type)
        {
            case AnneNextBotPathSegment_LadderUp, AnneNextBotPathSegment_LadderDown:
            {
                if (g_TankPath[client].ladderDist < 0.0)
                {
                    g_TankPath[client].ladderDist = reachDist;
                    g_TankPath[client].ladderTailDist = reachTail;
                    g_TankPath[client].ladderUsesFirst = true;
                }
                Path_MarkBlockHop(client, reachDist, reachTail, true);
                if (type == AnneNextBotPathSegment_LadderUp)
                    g_TankPath[client].routeUp = true;
            }
            case AnneNextBotPathSegment_ClimbUp:
            {
                g_TankPath[client].routeUp = true;
                if (rise > JUMP_HEIGHT)
                    Path_MarkBlockHop(client, startDist, startTail, startUsesFirst);
            }
            case AnneNextBotPathSegment_DropDown:
            {
                if (-rise > JUMP_HEIGHT && g_TankPath[client].dropDist < 0.0)
                {
                    g_TankPath[client].dropDist = startDist;
                    g_TankPath[client].dropTailDist = startTail;
                    g_TankPath[client].dropUsesFirst = startUsesFirst;
                    g_TankPath[client].dropLandingZ = goal[2];
                }
                // 普通落差不再预先限速；是否能跳下交给完整飞行路线和落点检查。
                if (-rise > TANK_HOP_MAX_DROP)
                    Path_MarkBlockHop(client, startDist, startTail, startUsesFirst);
            }
            case AnneNextBotPathSegment_JumpGap:
            {
                Path_MarkBlockHop(client, startDist, startTail, startUsesFirst);
            }
        }

        if (complete && index == count - 1)
        {
            g_TankPath[client].hasLastSegment = true;
            g_TankPath[client].lastGoal = goal;
            g_TankPath[client].lastArea = navArea;
        }
        previousGoal = goal;
    }

    if (complete && !g_TankPath[client].hasLastSegment)
    {
        float lastGoal[3];
        Address lastArea;
        if (Path_ReadSegment(client, count - 1, lastGoal, segmentType, lastArea))
        {
            g_TankPath[client].hasLastSegment = true;
            g_TankPath[client].lastGoal = lastGoal;
            g_TankPath[client].lastArea = lastArea;
        }
    }

    if (target > 0)
        g_TankPath[client].reachesTarget = Path_ComputeReachesTargetCached(client, pos, target, targetPos);
}

bool Path_AcquireTraceBudget(int client)
{
    int tick = GetGameTickCount();
    if (tick != g_iPathTraceTick[client])
    {
        g_iPathTraceTick[client] = tick;
        g_iPathTraceUsed[client] = 0;
    }
    if (g_iPathTraceUsed[client] >= PATH_LOOKAHEAD_TRACE_BUDGET)
        return false;
    g_iPathTraceUsed[client]++;
    return true;
}

// 已经走过当前段一半以上时从下一段开始，避免把身后的点当成前方路线。读不到路线返回 -1
int Path_FirstAheadIndex(int client, const float pos[3], int end, int maxDepth)
{
    int start = g_TankPath[client].currentIndex;
    float currentGoal[3], nextGoal[3];
    int segmentType;
    Address navArea;
    if (!Path_ReadSegment(client, start, currentGoal, segmentType, navArea))
        return -1;
    for (int depth = 0; depth < maxDepth && start + 1 < end; depth++)
    {
        if (!Path_ReadSegment(client, start + 1, nextGoal, segmentType, navArea))
            break;

        float segmentX = nextGoal[0] - currentGoal[0];
        float segmentY = nextGoal[1] - currentGoal[1];
        float lengthSquared = segmentX * segmentX + segmentY * segmentY;
        if (lengthSquared > 0.01 &&
            (segmentX * (pos[0] - currentGoal[0]) + segmentY * (pos[1] - currentGoal[1])) / lengthSquared < 0.5)
            break;
        start++;
        currentGoal = nextGoal;
    }
    return start;
}

// 空中只能小幅转向，拐角前按惯性起跳会冲过头再折返。沿路线量出预计落点偏离多远，
// 偏离过大时返回 false，先跑过拐角再起跳。直追时路线几乎是直的，或到目标的直线没有障碍，
// 偏离只是导航点抖动或路线跟不上移动目标，不算拐角。
bool Path_HopFollowsRoute(int client, const float pos[3], const float velocity[3], const float heading[3], float airTime, int maxDepth,
    bool direct, const float targetPos[3])
{
    int end = g_TankPath[client].currentIndex + PATH_SCAN_MAX_SEGMENTS;
    if (end > g_TankPath[client].count)
        end = g_TankPath[client].count;
    int start = Path_FirstAheadIndex(client, pos, end, maxDepth);
    if (start < 0)
        return true;

    float turn = AIPathMovement_VectorAngle(velocity, heading, true);
    if (turn > PATH_CORNER_TURN_DEG)
        turn = PATH_CORNER_TURN_DEG;
    if (velocity[0] * heading[1] - velocity[1] * heading[0] < 0.0)
        turn = -turn;
    float cosine = Cosine(DegToRad(turn)), sine = Sine(DegToRad(turn));
    float landingX = pos[0] + (velocity[0] * cosine - velocity[1] * sine) * airTime;
    float landingY = pos[1] + (velocity[0] * sine + velocity[1] * cosine) * airTime;
    float checkDist = AIPathMovement_GetHorizontalSpeed(velocity) * airTime + PATH_CORNER_MAX_MISS;

    float previous[3], goal[3];
    previous = pos;
    float travelled = 0.0;
    int segmentType;
    Address navArea;
    for (int index = start; index < end; index++)
    {
        if (!Path_ReadSegment(client, index, goal, segmentType, navArea))
            break;

        float dx = goal[0] - previous[0], dy = goal[1] - previous[1];
        float lengthSquared = dx * dx + dy * dy;
        if (lengthSquared > 0.01)
        {
            if (travelled <= checkDist)
            {
                // 路线终点之后按最后一段的方向延长，跳过终点不算拐角。
                float along = ((landingX - previous[0]) * dx + (landingY - previous[1]) * dy) / lengthSquared;
                if (along < 0.0)
                    along = 0.0;
                else if (along > 1.0 && index < end - 1)
                    along = 1.0;
                float missX = landingX - previous[0] - dx * along, missY = landingY - previous[1] - dy * along;
                if (missX * missX + missY * missY <= PATH_CORNER_MAX_MISS * PATH_CORNER_MAX_MISS)
                    return true;
            }
            else if (!direct)
            {
                return false;
            }
            travelled += SquareRoot(lengthSquared);
        }
        previous = goal;
    }
    return direct && (travelled <= AIPathMovement_GetDistance2D(pos, previous) * PATH_DIRECT_MAX_DETOUR ||
        Path_IsStraightRunClear(client, pos, targetPos));
}

bool Path_IsStraightRunClear(int client, const float pos[3], const float targetPos[3])
{
    float traceStart[3], traceEnd[3];
    traceStart = pos;
    traceEnd = targetPos;
    traceStart[2] += HULL_CENTER_HEIGHT;
    traceEnd[2] += HULL_CENTER_HEIGHT;
    Handle trace = TR_TraceHullFilterEx(traceStart, traceEnd, {-16.0, -16.0, -16.0}, {16.0, 16.0, 16.0}, MASK_PLAYERSOLID, AIPathMovement_TraceFilter, client);
    bool clear = !TR_DidHit(trace);
    delete trace;
    return clear;
}

// 深下落候选仅供地面起跳验证使用；空中前瞻仍保持原来的小落差限制。
bool Path_GetLookAhead(int client, const float pos[3], float maxDist, int maxDepth, float out[3], bool allowDrop = false)
{
    if (!g_TankPath[client].fresh)
        return false;

    if (maxDepth < 1)
        maxDepth = 1;
    int end = g_TankPath[client].currentIndex + maxDepth * 2 + 1;
    if (end > g_TankPath[client].count)
        end = g_TankPath[client].count;

    int start = Path_FirstAheadIndex(client, pos, end, maxDepth);
    if (start < 0)
        return false;
    int segmentType;
    Address navArea;

    int candidates[PATH_LOOKAHEAD_MAX_CANDIDATES];
    int candidateCount;
    float previousGoal[3], goal[3];
    previousGoal = pos;
    for (int index = start; index < end && candidateCount < PATH_LOOKAHEAD_MAX_CANDIDATES; index++)
    {
        if (!Path_ReadSegment(client, index, goal, segmentType, navArea))
            break;

        AnneNextBotPathSegmentType type = view_as<AnneNextBotPathSegmentType>(segmentType);
        float rise = goal[2] - previousGoal[2];
        bool hopable = type == AnneNextBotPathSegment_OnGround ||
            ((type == AnneNextBotPathSegment_DropDown || type == AnneNextBotPathSegment_ClimbUp) && FloatAbs(rise) <= JUMP_HEIGHT) ||
            (allowDrop && type == AnneNextBotPathSegment_DropDown && rise < 0.0 && -rise <= TANK_HOP_MAX_DROP);
        if (!hopable || goal[2] - pos[2] > JUMP_HEIGHT || (allowDrop && pos[2] - goal[2] > TANK_HOP_MAX_DROP))
            break;

        float dist = AIPathMovement_GetDistance2D(pos, goal);
        // 刚越过导航点时，它可能过近或已在侧后方。也检查第一个跨过前瞻距离的普通地面点，
        // 仍从近到远做可达性检查，遇到遮挡就停，不跨过特殊路径段。
        if (dist > maxDist && index > start && type != AnneNextBotPathSegment_OnGround)
            break;
        if (dist >= PATH_LOOKAHEAD_MIN_GOAL_DIST)
            candidates[candidateCount++] = index;
        previousGoal = goal;
        if (dist >= maxDist)
            break;
    }

    float traceStart[3];
    traceStart = pos;
    traceStart[2] += HULL_CENTER_HEIGHT;
    // 先检查近处，遇到遮挡或预算耗尽时仍保留已确认可达的点，避免远处弯道吃光预算。
    bool found;
    for (int i = 0; i < candidateCount; i++)
    {
        if (!Path_ReadSegment(client, candidates[i], goal, segmentType, navArea))
            continue;
        if (!Path_AcquireTraceBudget(client))
            break;

        float traceEnd[3];
        traceEnd = goal;
        traceEnd[2] += HULL_CENTER_HEIGHT;
        // 直接斜着 trace 到低处会穿过脚下的平台。这里只确认水平出口，
        // 真正的下落抛物线和落地支撑由 Movement_IsDropHopSafe 完整验证。
        if (allowDrop && pos[2] - goal[2] > JUMP_HEIGHT)
            traceEnd[2] = traceStart[2];
        Handle trace = TR_TraceHullFilterEx(traceStart, traceEnd, {-16.0, -16.0, -16.0}, {16.0, 16.0, 16.0}, MASK_PLAYERSOLID, AIPathMovement_TraceFilter, client);
        bool blocked = TR_DidHit(trace);
        delete trace;
        if (blocked)
            break;
        out = goal;
        found = true;
    }
    return found;
}

// =========================================================================
// 梯子实体
// 路径快照不可用时的兜底检测，以及锁视角时确认 Tank 贴着的是哪一架梯子。
// 距离按到梯子包围盒而不是包围盒中心算：长梯子的中心在半空，两架梯子背靠背时中心距离也分不清。
// =========================================================================

float Ladder_AxisGap(float value, float minValue, float maxValue)
{
    if (value < minValue)
        return minValue - value;
    if (value > maxValue)
        return value - maxValue;
    return 0.0;
}

void Ladder_ClearCache()
{
    if (g_hMapLadders != null)
        g_hMapLadders.Clear();
    g_bMapLaddersBuilt = false;
}

void Ladder_RebuildCache()
{
    if (g_hMapLadders == null)
        g_hMapLadders = new ArrayList(sizeof(CachedLadder));
    else
        g_hMapLadders.Clear();

    int entity = -1;
    while ((entity = FindEntityByClassname(entity, "func_simpleladder")) != -1)
    {
        if (!IsValidEntity(entity) || !HasEntProp(entity, Prop_Send, "m_vecMins"))
            continue;

        CachedLadder entry;
        entry.entRef = EntIndexToEntRef(entity);

        float origin[3], mins[3], maxs[3];
        GetEntPropVector(entity, Prop_Send, "m_vecOrigin", origin);
        GetEntPropVector(entity, Prop_Send, "m_vecMins", mins);
        GetEntPropVector(entity, Prop_Send, "m_vecMaxs", maxs);
        entry.minPos[0] = origin[0] + mins[0];
        entry.minPos[1] = origin[1] + mins[1];
        entry.minPos[2] = origin[2] + mins[2];
        entry.maxPos[0] = origin[0] + maxs[0];
        entry.maxPos[1] = origin[1] + maxs[1];
        entry.maxPos[2] = origin[2] + maxs[2];

        entry.hasNormal = HasEntProp(entity, Prop_Send, "m_climbableNormal");
        if (entry.hasNormal)
        {
            GetEntPropVector(entity, Prop_Send, "m_climbableNormal", entry.normal);
            if (GetVectorLength(entry.normal) <= 0.01)
                entry.hasNormal = false;
        }
        else
        {
            entry.normal = NULL_VECTOR;
        }
        g_hMapLadders.PushArray(entry);
    }
    g_bMapLaddersBuilt = true;
}

int Ladder_FindNearCached(const float pos[3], float radius, float zTolerance, CachedLadder bestEntry)
{
    if (radius <= 0.0)
        return -1;
    if (!g_bMapLaddersBuilt || g_hMapLadders == null)
        Ladder_RebuildCache();

    int count = g_hMapLadders.Length;
    int best = -1;
    float bestDist = radius;
    CachedLadder entry;
    for (int i = 0; i < count; i++)
    {
        g_hMapLadders.GetArray(i, entry);
        float zGap = Ladder_AxisGap(pos[2], entry.minPos[2], entry.maxPos[2]);
        if (zGap > zTolerance)
            continue;

        float dx = Ladder_AxisGap(pos[0], entry.minPos[0], entry.maxPos[0]);
        float dy = Ladder_AxisGap(pos[1], entry.minPos[1], entry.maxPos[1]);
        float dist = SquareRoot(dx * dx + dy * dy);
        if (dist > bestDist)
            continue;

        int entity = EntRefToEntIndex(entry.entRef);
        if (entity == INVALID_ENT_REFERENCE || !IsValidEntity(entity))
            continue;

        best = entity;
        bestDist = dist;
        bestEntry = entry;
    }
    return best;
}

// 返回水平方向离 pos 最近、且高度对得上的梯子，找不到返回 -1
int Ladder_FindNear(const float pos[3], float radius, float zTolerance)
{
    CachedLadder unused;
    return Ladder_FindNearCached(pos, radius, zTolerance, unused);
}

bool Ladder_FindNearNormal(const float pos[3], float radius, float zTolerance, float normal[3])
{
    CachedLadder entry;
    if (Ladder_FindNearCached(pos, radius, zTolerance, entry) <= 0 || !entry.hasNormal)
        return false;
    normal = entry.normal;
    return true;
}

bool Ladder_NavAreaHasLadder(const float pos[3])
{
    if (GetFeatureStatus(FeatureType_Native, "L4D_NavArea_GetLadder") != FeatureStatus_Available)
        return false;

    Address area = view_as<Address>(L4D_GetNearestNavArea(pos, LADDER_NAV_SEARCH_DIST, false, false, false, TEAM_INFECTED));
    if (area == Address_Null)
        return false;

    if (g_hLadderNavList == null)
        g_hLadderNavList = new ArrayList();
    g_hLadderNavList.Clear();
    return L4D_NavArea_GetLadder(area, g_hLadderNavList) > 0;
}

bool Ladder_IsNearPhysical(int client, const float pos[3])
{
    float now = GetEngineTime();
    float cacheTime = g_cvLadderNearbyCacheTime.FloatValue;
    if (cacheTime <= 0.0)
        cacheTime = LADDER_CACHE_DEFAULT;
    if (now - g_Tank[client].ladderCheckTime < cacheTime)
        return g_Tank[client].ladderNear;

    g_Tank[client].ladderCheckTime = now;
    g_Tank[client].ladderNear = Ladder_FindNear(pos, g_cvLadderNearbyRadius.FloatValue, LADDER_Z_TOLERANCE) > 0 ||
        Ladder_NavAreaHasLadder(pos);
    return g_Tank[client].ladderNear;
}
