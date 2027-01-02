#if defined _infected_control_elevator_ride_included
    #endinput
#endif
#define _infected_control_elevator_ride_included

// 乘梯运行态识别与方案 A 控制（26-08 保底版本）：
// 1. 通过 m_hGroundEntity -> m_hMoveParent 链追踪生还者脚下的电梯载体，并用载体局部相对坐标
//    覆盖轿厢内原地起跳窗口（不依赖可能偏置在世界原点的 BSP 刷子包围盒）。
// 2. 过半存活生还者位于运动中的电梯上时：清空尚未刷出的积攒队列、冻结波次与 Anti-Bait 时钟，
//    并静默踢除被甩在旧楼层且未控人的残余 AI 特感（不记死亡 CD、不回填传送队列）。

#define ELEVATOR_POLL_INTERVAL          0.10
#define ELEVATOR_STOP_CONFIRM_SECS      0.35
#define ELEVATOR_PARENT_CHAIN_MAX       4
#define ELEVATOR_FUNC_MIN_SPEED_SQ      1.0
#define ELEVATOR_VERTICAL_MIN_SPEED     4.0
#define ELEVATOR_JUMP_REL_XY_MAX        180.0
#define ELEVATOR_JUMP_REL_Z_MIN        -32.0
#define ELEVATOR_JUMP_REL_Z_MAX         96.0
#define ELEVATOR_CULL_HEIGHT_GAP        220.0

static bool  g_bElevatorRideActive = false;
static float g_fElevatorNextPollAt = 0.0;
static float g_fElevatorStopCandidateSince = 0.0;
static int   g_iActiveElevatorRef = INVALID_ENT_REFERENCE;
static float g_fActiveElevatorSurvivorZ = 0.0;

static int   g_iClientElevatorRef[MAXPLAYERS + 1];
static float g_fClientElevatorRelPos[MAXPLAYERS + 1][3];

void ElevatorRide_ClearClient(int client)
{
    if (client <= 0 || client > MaxClients)
        return;

    g_iClientElevatorRef[client] = INVALID_ENT_REFERENCE;
    g_fClientElevatorRelPos[client][0] = 0.0;
    g_fClientElevatorRelPos[client][1] = 0.0;
    g_fClientElevatorRelPos[client][2] = 0.0;
}

void ElevatorRide_Reset()
{
    g_bElevatorRideActive = false;
    g_fElevatorNextPollAt = 0.0;
    g_fElevatorStopCandidateSince = 0.0;
    g_iActiveElevatorRef = INVALID_ENT_REFERENCE;
    g_fActiveElevatorSurvivorZ = 0.0;

    for (int i = 1; i <= MaxClients; i++)
        ElevatorRide_ClearClient(i);
}

bool ElevatorRide_IsActive()
{
    return g_bElevatorRideActive;
}

static float ElevatorRide_GetClosestSurvivorDistFromPos(const float pos[3])
{
    float bestSq = -1.0;
    float s[3];
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsValidSurvivor(i) || !IsPlayerAlive(i))
            continue;
        GetClientAbsOrigin(i, s);
        float dSq = GetVectorDistance(pos, s, true);
        if (bestSq < 0.0 || dSq < bestSq)
            bestSq = dSq;
    }
    return (bestSq >= 0.0) ? SquareRoot(bestSq) : 999999.0;
}

static bool ElevatorRide_IsElevatorCarrierClass(const char[] cls, bool &requireVerticalMotion)
{
    if (strcmp(cls, "func_elevator") == 0)
    {
        requireVerticalMotion = false;
        return true;
    }

    if (strcmp(cls, "func_tracktrain") == 0
        || strcmp(cls, "func_movelinear") == 0
        || strcmp(cls, "func_door") == 0)
    {
        requireVerticalMotion = true;
        return true;
    }

    requireVerticalMotion = false;
    return false;
}

static void ElevatorRide_GetEntityOrigin(int entity, float origin[3])
{
    GetEntPropVector(entity, Prop_Data, "m_vecAbsOrigin", origin);
}

static bool ElevatorRide_IsCarrierMoving(int entity)
{
    if (entity <= MaxClients || !IsValidEntity(entity))
        return false;

    char cls[32];
    if (!GetEntityClassname(entity, cls, sizeof(cls)))
        return false;

    bool requireVertical = false;
    if (!ElevatorRide_IsElevatorCarrierClass(cls, requireVertical))
        return false;

    float vel[3];
    GetEntPropVector(entity, Prop_Data, "m_vecAbsVelocity", vel);
    if (!requireVertical)
    {
        float speedSq = vel[0] * vel[0] + vel[1] * vel[1] + vel[2] * vel[2];
        return speedSq > ELEVATOR_FUNC_MIN_SPEED_SQ;
    }

    float absVz = FloatAbs(vel[2]);
    return absVz > ELEVATOR_VERTICAL_MIN_SPEED
        && absVz >= FloatAbs(vel[0])
        && absVz >= FloatAbs(vel[1]);
}

// 沿着脚下承载实体的 m_hMoveParent 链查找电梯载体（覆盖绑在电梯上的 prop_dynamic / func_brush 地板）。
static int ElevatorRide_ResolveCarrierFromGround(int ground)
{
    int cur = ground;
    int matched = -1;

    for (int depth = 0; depth < ELEVATOR_PARENT_CHAIN_MAX && cur > MaxClients && IsValidEntity(cur); depth++)
    {
        char cls[32];
        if (GetEntityClassname(cur, cls, sizeof(cls)))
        {
            bool requireVertical = false;
            if (ElevatorRide_IsElevatorCarrierClass(cls, requireVertical))
                matched = cur;
        }

        int parent = GetEntPropEnt(cur, Prop_Data, "m_hMoveParent");
        if (parent <= MaxClients || parent == cur)
            break;
        cur = parent;
    }

    return matched;
}

static int ElevatorRide_ResolveClientMovingElevator(int client, const float clientPos[3])
{
    int ground = GetEntPropEnt(client, Prop_Send, "m_hGroundEntity");
    if (ground > MaxClients)
    {
        int carrier = ElevatorRide_ResolveCarrierFromGround(ground);
        if (carrier > MaxClients)
        {
            float carrierOrigin[3];
            ElevatorRide_GetEntityOrigin(carrier, carrierOrigin);
            g_iClientElevatorRef[client] = EntIndexToEntRef(carrier);
            g_fClientElevatorRelPos[client][0] = clientPos[0] - carrierOrigin[0];
            g_fClientElevatorRelPos[client][1] = clientPos[1] - carrierOrigin[1];
            g_fClientElevatorRelPos[client][2] = clientPos[2] - carrierOrigin[2];
            return ElevatorRide_IsCarrierMoving(carrier) ? carrier : -1;
        }

        ElevatorRide_ClearClient(client);
        return -1;
    }

    if (ground != -1)
    {
        ElevatorRide_ClearClient(client);
        return -1;
    }

    int cachedCarrier = EntRefToEntIndex(g_iClientElevatorRef[client]);
    if (cachedCarrier <= MaxClients || !ElevatorRide_IsCarrierMoving(cachedCarrier))
    {
        if (cachedCarrier <= MaxClients)
            ElevatorRide_ClearClient(client);
        return -1;
    }

    float carrierOrigin[3];
    ElevatorRide_GetEntityOrigin(cachedCarrier, carrierOrigin);
    float dx = (clientPos[0] - carrierOrigin[0]) - g_fClientElevatorRelPos[client][0];
    float dy = (clientPos[1] - carrierOrigin[1]) - g_fClientElevatorRelPos[client][1];
    float dz = (clientPos[2] - carrierOrigin[2]) - g_fClientElevatorRelPos[client][2];
    if ((dx * dx + dy * dy) <= (ELEVATOR_JUMP_REL_XY_MAX * ELEVATOR_JUMP_REL_XY_MAX)
        && dz >= ELEVATOR_JUMP_REL_Z_MIN
        && dz <= ELEVATOR_JUMP_REL_Z_MAX)
    {
        return cachedCarrier;
    }

    ElevatorRide_ClearClient(client);
    return -1;
}

static bool ElevatorRide_IsInfectedOnElevator(int client, int elevatorEntity,
                                              const float pos[3], float closestDist)
{
    if (elevatorEntity <= MaxClients)
        return false;

    int ground = GetEntPropEnt(client, Prop_Send, "m_hGroundEntity");
    if (ground > MaxClients && ElevatorRide_ResolveCarrierFromGround(ground) == elevatorEntity)
        return true;

    if (ground == -1 && FloatAbs(pos[2] - g_fActiveElevatorSurvivorZ) < 120.0
        && closestDist < gCV.fSpawnMin)
    {
        return true;
    }

    return false;
}

void ElevatorRide_CullLeftBehindSpecials(float now)
{
    #pragma unused now
    int activeElevator = EntRefToEntIndex(g_iActiveElevatorRef);
    Visibility_EnsureCurrentEyeSnapshot();

    int culled = 0;
    for (int c = 1; c <= MaxClients; c++)
    {
        if (!IsInfectedBot(c) || !IsPlayerAlive(c) || IsGhost(c) || IsClientInKickQueue(c))
            continue;

        int zc = GetInfectedClass(c);
        if (zc < 1 || zc > SI_COUNT)
            continue;

        if (IsPinningSomeone(c))
            continue;

        float origin[3];
        GetClientAbsOrigin(c, origin);
        float closestDist = ElevatorRide_GetClosestSurvivorDistFromPos(origin);
        if (ElevatorRide_IsInfectedOnElevator(c, activeElevator, origin, closestDist))
            continue;

        float zDiff = FloatAbs(origin[2] - g_fActiveElevatorSurvivorZ);
        bool visible = IsPosVisibleSDK(origin, true);

        bool leftBehind = (closestDist >= gCV.fSpawnMin && (!visible || zDiff >= ELEVATOR_CULL_HEIGHT_GAP));
        if (!leftBehind)
            continue;

        if (AntiBait_IsLureClient(c))
            AntiBait_ClearLureClient(c, false);

        if (gST.siAlive[zc - 1] > 0)
            gST.siAlive[zc - 1]--;
        else
            gST.siAlive[zc - 1] = 0;

        if (gST.totalSI > 0)
            gST.totalSI--;
        else
            gST.totalSI = 0;

        InvalidateBucketShareCache();
        LogMsg("[ELEVATOR] cull residual %N class=%s dist=%.1f zDiff=%.1f vis=%d (totalSI=%d)",
            c, g_sInfectedClassNames[zc], closestDist, zDiff, visible ? 1 : 0, gST.totalSI);

        KickClient(c, "Elevator residual SI cleanup");
        TeleportState_ClearClient(c);
        culled++;
    }

    if (culled > 0)
        RecalcSiCapFromAlive(false);
}

static void ElevatorRide_DiscardPendingQueues()
{
    int droppedSpawn = SpawnQueue_Length();
    int droppedBudget = gST.siQueueCount;
    int droppedTeleport = TeleportQueue_Length();

    if (gQ.spawn != null)
        gQ.spawn.Clear();
    if (gQ.teleport != null)
        gQ.teleport.Clear();
    gST.siQueueCount = 0;
    TeleportMonitor_ResetAllInvisibleTime();
    Queue_SyncSizes();
    SpawnAttempts_ResetSearchProgress();

    if (droppedSpawn > 0 || droppedBudget > 0 || droppedTeleport > 0)
    {
        LogMsg("[ELEVATOR] cleared pending queues on enter (budget=%d spawnQ=%d tpQ=%d)",
            droppedBudget, droppedSpawn, droppedTeleport);
    }
}

static bool ElevatorRide_SampleTeamState(int &outElevatorEnt, float &outAvgRiderZ,
                                         int &outRidingCount, int &outAliveCount)
{
    outElevatorEnt = -1;
    outAvgRiderZ = 0.0;
    outRidingCount = 0;
    outAliveCount = 0;

    int carrierEntities[MAX_SURVIVOR_SLOTS];
    int carrierCounts[MAX_SURVIVOR_SLOTS];
    float carrierZSum[MAX_SURVIVOR_SLOTS];
    int carrierKinds = 0;

    float pos[3];
    for (int client = 1; client <= MaxClients; client++)
    {
        if (!IsValidSurvivor(client) || !IsPlayerAlive(client))
        {
            ElevatorRide_ClearClient(client);
            continue;
        }

        outAliveCount++;
        GetClientAbsOrigin(client, pos);
        int elevator = ElevatorRide_ResolveClientMovingElevator(client, pos);
        if (elevator <= MaxClients)
            continue;

        int slot = -1;
        for (int k = 0; k < carrierKinds; k++)
        {
            if (carrierEntities[k] == elevator)
            {
                slot = k;
                break;
            }
        }
        if (slot == -1 && carrierKinds < sizeof(carrierEntities))
        {
            slot = carrierKinds++;
            carrierEntities[slot] = elevator;
            carrierCounts[slot] = 0;
            carrierZSum[slot] = 0.0;
        }
        if (slot >= 0)
        {
            carrierCounts[slot]++;
            carrierZSum[slot] += pos[2];
        }
    }

    if (outAliveCount <= 0 || carrierKinds <= 0)
        return false;

    int bestSlot = 0;
    for (int k = 1; k < carrierKinds; k++)
    {
        if (carrierCounts[k] > carrierCounts[bestSlot])
            bestSlot = k;
    }

    outElevatorEnt = carrierEntities[bestSlot];
    outRidingCount = carrierCounts[bestSlot];
    outAvgRiderZ = carrierZSum[bestSlot] / float(outRidingCount);
    return (outRidingCount * 2) >= outAliveCount;
}

void ElevatorRide_Update(float now, bool forceSample = false)
{
    if (!gST.bLate)
    {
        if (g_bElevatorRideActive)
            ElevatorRide_Reset();
        return;
    }

    if (g_bPauseLib && IsInPause())
        return;

    if (!forceSample && now < g_fElevatorNextPollAt)
        return;
    g_fElevatorNextPollAt = now + ELEVATOR_POLL_INTERVAL;

    int elevatorEnt = -1;
    float avgRiderZ = 0.0;
    int ridingCount = 0;
    int aliveCount = 0;
    bool teamRiding = ElevatorRide_SampleTeamState(
        elevatorEnt, avgRiderZ, ridingCount, aliveCount);

    if (teamRiding)
    {
        g_fElevatorStopCandidateSince = 0.0;
        g_iActiveElevatorRef = EntIndexToEntRef(elevatorEnt);
        g_fActiveElevatorSurvivorZ = avgRiderZ;

        if (!g_bElevatorRideActive)
        {
            g_bElevatorRideActive = true;
            LogMsg("[ELEVATOR] enter ride state ent=%d riders=%d/%d z=%.1f wave=%d",
                elevatorEnt, ridingCount, aliveCount, avgRiderZ, gST.waveIndex);

            ElevatorRide_DiscardPendingQueues();
            AntiBait_OnElevatorEnter(now);
            WaveDecider_OnElevatorEnter(now);
            PauseSpawnTimer();
            ElevatorRide_CullLeftBehindSpecials(now);
        }
        return;
    }

    if (!g_bElevatorRideActive)
        return;

    if (g_fElevatorStopCandidateSince <= 0.0)
    {
        g_fElevatorStopCandidateSince = now;
        return;
    }

    if ((now - g_fElevatorStopCandidateSince) < ELEVATOR_STOP_CONFIRM_SECS)
        return;

    float exitZSum = 0.0;
    int exitAlive = 0;
    float sPos[3];
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsValidSurvivor(i) || !IsPlayerAlive(i))
            continue;
        GetClientAbsOrigin(i, sPos);
        exitZSum += sPos[2];
        exitAlive++;
    }
    if (exitAlive > 0)
        g_fActiveElevatorSurvivorZ = exitZSum / float(exitAlive);

    ElevatorRide_CullLeftBehindSpecials(now);

    g_bElevatorRideActive = false;
    g_fElevatorStopCandidateSince = 0.0;
    g_iActiveElevatorRef = INVALID_ENT_REFERENCE;

    AntiBait_OnElevatorExit(now);
    WaveDecider_OnElevatorExit(now);
    if (gST.bPausedSpawnTimer)
    {
        float delay = (gST.unpauseDelay > ELEVATOR_EXIT_MIN_WAVE_DELAY)
            ? gST.unpauseDelay : ELEVATOR_EXIT_MIN_WAVE_DELAY;
        UnpauseSpawnTimer(delay);
    }

    LogMsg("[ELEVATOR] exit ride state wave=%d eta=%.1f",
        gST.waveIndex, WaveDecider_GetReleaseEta());
}
