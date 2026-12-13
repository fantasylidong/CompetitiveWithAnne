#if defined _anne_ai_path_snapshot_included
    #endinput
#endif
#define _anne_ai_path_snapshot_included

#define AI_PATH_SNAPSHOT_STALE_TIME 0.35
#define AI_PATH_SNAPSHOT_TRACE_BUDGET 6
#define AI_PATH_SNAPSHOT_MAX_JUMP_HEIGHT 56.0
#define AI_PATH_SNAPSHOT_CENTER_HEIGHT 36.0
#define AI_PATH_DROP_APPROACH 160.0
#define AI_PATH_DROP_MAX_HEIGHT 512.0
// L4D2 非幽灵感染者 AI 的移动掩码，0x200 为 CONTENTS_IGNORE_GHOSTS。
#define AI_PATH_DROP_MASK (MASK_NPCSOLID | CONTENTS_TEAM2 | 0x200)

enum AIPathRoute
{
    AIPathRoute_Default,
    AIPathRoute_Ground,
    AIPathRoute_NativeDrop,
    AIPathRoute_Drop
}

enum struct AIPathSnapshotSegment
{
    Address navArea;
    int traverseType;
    float goal[3];
    int segmentType;
    float pathForward[3];
    float length;
    float distanceFromStart;

    void Reset()
    {
        this.navArea = Address_Null;
        this.traverseType = 0;
        this.goal = NULL_VECTOR;
        this.segmentType = view_as<int>(AnneNextBotPathSegment_OnGround);
        this.pathForward = NULL_VECTOR;
        this.length = 0.0;
        this.distanceFromStart = 0.0;
    }
}

int g_AIPathSnapshotTraceTick = -1;
int g_AIPathSnapshotTraceUsed;
bool g_AIPathDropHurt;

stock bool AIPathSnapshot_Setup()
{
    return LibraryExists(ANNE_NEXTBOT_LIBRARY) && AnneNextBot_IsActive() &&
        GetFeatureStatus(FeatureType_Native, "AnneNextBot_GetPathSnapshotInfo") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "AnneNextBot_GetPathSegment") == FeatureStatus_Available;
}

bool AIPathSnapshot_GetInfo(int client, int &count, int &currentIndex, bool &complete, float &age)
{
    count = 0;
    currentIndex = -1;
    complete = false;
    age = -1.0;
    return AnneNextBot_GetPathSnapshotInfo(client, count, currentIndex, complete, age);
}

bool AIPathSnapshot_ReadSegment(int client, int index, AIPathSnapshotSegment segment)
{
    segment.Reset();
    return AnneNextBot_GetPathSegment(
        client,
        index,
        segment.navArea,
        segment.traverseType,
        segment.goal,
        segment.segmentType,
        segment.pathForward,
        segment.length,
        segment.distanceFromStart
    );
}

stock bool AIPathSnapshot_IsReady(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client) || !IsFakeClient(client) ||
        !IsPlayerAlive(client) || GetClientTeam(client) != 3)
        return false;

    int count, currentIndex;
    bool complete;
    float age;
    return AIPathSnapshot_GetInfo(client, count, currentIndex, complete, age) &&
        count > 0 && currentIndex >= 0 && currentIndex < count && age >= 0.0 && age <= AI_PATH_SNAPSHOT_STALE_TIME;
}

int AIPathSnapshot_ClampEnd(int count, int currentIndex, int requested)
{
    int end = count;
    if (requested > 0 && currentIndex + requested < end)
        end = currentIndex + requested;
    return end;
}

// 只看原始当前目标和下一段。前瞻投影会跳过 XY 重合的下落段。
AIPathRoute AIPathSnapshot_GroundRoute(int client, AIPathSnapshotSegment edge, AIPathSnapshotSegment landing,
    float normalDrop = AI_PATH_SNAPSHOT_MAX_JUMP_HEIGHT)
{
    int count, currentIndex;
    bool complete;
    float age;
    if (!AIPathSnapshot_GetInfo(client, count, currentIndex, complete, age) ||
        currentIndex < 0 || currentIndex >= count)
        return AIPathRoute_Default;

    bool fresh = age >= 0.0 && age <= AI_PATH_SNAPSHOT_STALE_TIME;
    int end = AIPathSnapshot_ClampEnd(count, currentIndex, 2);
    for (int i = currentIndex; i < end; i++)
    {
        if (!AIPathSnapshot_ReadSegment(client, i, edge))
            return AIPathRoute_Default;
        if (edge.segmentType == view_as<int>(AnneNextBotPathSegment_OnGround))
            continue;
        if (edge.segmentType != view_as<int>(AnneNextBotPathSegment_DropDown))
            return AIPathRoute_Default;

        float pos[3];
        GetClientAbsOrigin(client, pos);
        if (AIPathSnapshot_Distance2D(pos, edge.goal) > AI_PATH_DROP_APPROACH ||
            FloatAbs(pos[2] - edge.goal[2]) > 18.0)
            return AIPathRoute_Default;

        // DropDown 是上沿，后继 OnGround 才是落点。拐角未走完或快照截断时让原生接管。
        if (i + 1 >= count || !AIPathSnapshot_ReadSegment(client, i + 1, landing) ||
            landing.segmentType != view_as<int>(AnneNextBotPathSegment_OnGround) ||
            !edge.navArea || edge.navArea != landing.navArea || edge.traverseType != landing.traverseType ||
            AIPathSnapshot_Distance2D(edge.goal, landing.goal) > 1.0)
            return AIPathRoute_NativeDrop;
        float height = edge.goal[2] - landing.goal[2];
        if (height > 0.0 && height <= normalDrop)
            return AIPathRoute_Default;
        if (!fresh || i != currentIndex || height <= 0.0 || height > AI_PATH_DROP_MAX_HEIGHT)
            return AIPathRoute_NativeDrop;
        return AIPathRoute_Drop;
    }
    return fresh ? AIPathRoute_Ground : AIPathRoute_Default;
}

float AIPathSnapshot_Distance2D(const float first[3], const float second[3])
{
    float x = first[0] - second[0];
    float y = first[1] - second[1];
    return SquareRoot(x * x + y * y);
}

void AIPathSnapshot_RefreshTraceBudget()
{
    int tick = GetGameTickCount();
    if (tick != g_AIPathSnapshotTraceTick)
    {
        g_AIPathSnapshotTraceTick = tick;
        g_AIPathSnapshotTraceUsed = 0;
    }
}

bool AIPathSnapshot_DropTrigger(int entity, any data)
{
    if (entity <= MaxClients || !IsValidEntity(entity))
        return true;
    char name[32];
    GetEntityClassname(entity, name, sizeof(name));
    if ((!StrEqual(name, "trigger_hurt") && !StrEqual(name, "trigger_hurt_ghost") && !StrEqual(name, "script_trigger_hurt")) ||
        (HasEntProp(entity, Prop_Data, "m_bDisabled") && GetEntProp(entity, Prop_Data, "m_bDisabled")) ||
        (HasEntProp(entity, Prop_Data, "m_flDamage") && GetEntPropFloat(entity, Prop_Data, "m_flDamage") <= 0.0))
        return true;

    TR_ClipCurrentRayToEntity(MASK_ALL, entity);
    g_AIPathDropHurt = TR_DidHit();
    return !g_AIPathDropHurt;
}

// 空中通道必须畅通，向下探地则必须在预期高度附近命中可站立的地面。
bool AIPathSnapshot_DropClear(int client, const float start[3], const float goal[3], Address landingArea = Address_Null)
{
    float end[3];
    end = goal;
    if (landingArea)
        end[2] -= 18.0;
    static const float mins[3] = {-16.0, -16.0, 0.0}, maxs[3] = {16.0, 16.0, 72.0};
    TR_TraceHullFilter(start, end, mins, maxs, AI_PATH_DROP_MASK, AIPathSnapshot_TraceFilter, client);
    if (TR_StartSolid() || TR_AllSolid() || TR_DidHit() != (landingArea != Address_Null))
        return false;
    if (landingArea)
    {
        float normal[3], probe[3];
        TR_GetEndPosition(end);
        TR_GetPlaneNormal(INVALID_HANDLE, normal);
        if (normal[2] < 0.7 || FloatAbs(end[2] - goal[2]) > 18.0)
            return false;
        probe = end;
        probe[2] += AI_PATH_SNAPSHOT_CENTER_HEIGHT;
        if (TR_GetPointContents(probe) & (CONTENTS_WATER | CONTENTS_SLIME))
            return false;
        probe[2] = end[2] + 2.0;
        Address area = L4D_GetNearestNavArea(probe, 48.0, false, true, true, TEAM_INFECTED);
        if (!area || L4D_NavArea_IsBlocked(area, TEAM_INFECTED, false) ||
            (area != landingArea && !L4D_NavArea_IsConnected(landingArea, area, NAV_ALL)))
            return false;
    }
    g_AIPathDropHurt = false;
    TR_EnumerateEntitiesHull(start, end, mins, maxs, PARTITION_TRIGGER_EDICTS, AIPathSnapshot_DropTrigger);
    return !g_AIPathDropHurt;
}

// 续跳从当前脚点起算。用限速后的实际水平速度验算，沿导航上沿出发，不朝生还者改向。
bool AIPathSnapshot_DropHopSafe(int client, const float pos[3], AIPathSnapshotSegment edge,
    AIPathSnapshotSegment landing, const float target[3], const float velocity[3], float gravity, float lift, float stamina)
{
    float speed = AIPathMovement_GetHorizontalSpeed(velocity);
    if (speed < 1.0 || gravity <= 0.0 || pos[2] - target[2] <= AI_PATH_SNAPSHOT_MAX_JUMP_HEIGHT)
        return false;

    float dx = velocity[0] / speed, dy = velocity[1] / speed;
    float ex = edge.goal[0] - pos[0], ey = edge.goal[1] - pos[1];
    float alongEdge = dx * ex + dy * ey;
    if (alongEdge <= 0.0 || FloatAbs(dx * ey - dy * ex) > 16.0)
        return false;

    // DoJump 自动蹲下时抬高脚点，扣掉相同的起跳高度。800 是引擎起跳常量，飞行使用实际重力。
    float vz = SquareRoot(1600.0 * (57.0 - lift)) * (1.0 - 0.00019 * stamina);
    float height = pos[2] + lift - landing.goal[2];
    if (vz <= 0.0 || height <= 0.0)
        return false;
    float time = (vz + SquareRoot(vz * vz + 2.0 * gravity * height)) / gravity;
    float reach = speed * time;
    float alongTarget = dx * (target[0] - pos[0]) + dy * (target[1] - pos[1]);
    if (reach > alongTarget || reach <= alongEdge + 16.0)
        return false;

    // 按抛物线分段扫身体，最后在预计落脚处垂直验地，避免把侧墙当成落点。
    float prev[3], next[3];
    prev = pos;
    prev[2] += lift + 1.0;
    for (int step = 1; step <= 8; step++)
    {
        float t = time * float(step) / 8.0;
        next[0] = pos[0] + velocity[0] * t;
        next[1] = pos[1] + velocity[1] * t;
        next[2] = pos[2] + lift + vz * t - 0.5 * gravity * t * t;
        if (step == 8)
            next[2] = landing.goal[2] + 20.0;
        if (!AIPathSnapshot_DropClear(client, prev, next))
            return false;
        prev = next;
    }
    next[2] = landing.goal[2];
    return AIPathSnapshot_DropClear(client, prev, next, landing.navArea);
}

bool AIPathSnapshot_WalkSafe(int client, const float pos[3], const float top[3], AIPathSnapshotSegment landing, float gravity)
{
    float start[3];
    start = pos;
    start[2] += 2.0;
    if (!AIPathSnapshot_DropClear(client, start, top))
        return false;

    // 离开边缘时仍有水平惯性。按自由落体时间额外检查半程和预计落脚处，避免越过窄平台。
    float drift[3], mid[3], above[3], foot[3];
    GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", drift);
    drift[2] = 0.0;
    float height = top[2] - 2.0 - landing.goal[2];
    ScaleVector(drift, SquareRoot(2.0 * height / gravity));
    if (GetVectorLength(drift) < 1.0)
        return true;
    AddVectors(landing.goal, drift, foot);
    above = foot;
    above[2] += 20.0;
    ScaleVector(drift, 0.5);
    AddVectors(top, drift, mid);
    mid[2] -= height * 0.25;
    return AIPathSnapshot_DropClear(client, top, mid) &&
        AIPathSnapshot_DropClear(client, mid, above) &&
        AIPathSnapshot_DropClear(client, above, foot, landing.navArea);
}

bool AIPathSnapshot_MoveDrop(int client, AIPathSnapshotSegment edge, AIPathSnapshotSegment landing,
    int &buttons, float vel[3], float angles[3], const float target[3], const float hopVelocity[3], float noVisionMaxAngle)
{
    float input = AIPathMovement_GetHorizontalSpeed(vel);
    if (input < 1.0 || AIPathMovement_IsRouteCheckThrottled(client) ||
        GetEntProp(client, Prop_Data, "m_nWaterLevel") > 1)
        return false;
    float pos[3], dir[3];
    GetClientAbsOrigin(client, pos);
    MakeVectorFromPoints(pos, edge.goal, dir);
    if (!AIPathMovement_NormalizeHorizontal(dir))
        return false;
    float top[3];
    top = edge.goal;
    top[2] += 2.0;
    if (L4D_NavArea_IsBlocked(landing.navArea, TEAM_INFECTED, false) ||
        !AIPathSnapshot_DropClear(client, top, landing.goal, landing.navArea))
    {
        AIPathMovement_MarkRouteCheckFailure(client);
        return false;
    }

    float gravityScale = GetEntityGravity(client);
    float gravity = AIPathMovement_GetGravity() * (gravityScale == 0.0 ? 1.0 : gravityScale);
    if (gravity <= 0.0)
        return false;
    if (AIPathMovement_GetHorizontalSpeed(hopVelocity) > 0.0 && !(GetClientButtons(client) & IN_JUMP))
    {
        float eye[3], facing[3];
        GetClientEyePosition(client, eye);
        float lift = eye[2] - pos[2] - 44.0;
        if (lift < 0.0) lift = 0.0;
        if (lift > 18.0) lift = 18.0;
        GetAngleVectors(angles, facing, NULL_VECTOR, NULL_VECTOR);
        if ((noVisionMaxAngle <= 0.0 || AIPathMovement_VectorAngle(facing, hopVelocity, true) <= noVisionMaxAngle) &&
            AIPathSnapshot_DropHopSafe(client, pos, edge, landing, target, hopVelocity, gravity, lift,
                GetEntPropFloat(client, Prop_Send, "m_flStamina")))
        {
            // 只提交普通连跳的水平速度，垂直起跳由引擎处理。空中不回头追已经越过的上沿。
            float launch[3];
            GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", launch);
            launch[0] = hopVelocity[0];
            launch[1] = hopVelocity[1];
            AIPathMovement_AlignFacing(launch, angles);
            buttons &= ~(IN_BACK | IN_MOVELEFT | IN_MOVERIGHT | IN_LEFT | IN_RIGHT);
            buttons |= IN_FORWARD | IN_JUMP | IN_DUCK;
            vel[0] = input;
            vel[1] = 0.0;
            TeleportEntity(client, NULL_VECTOR, angles, launch);
            AIPathMovement_MarkHopStart(client);
            return true;
        }
    }

    // 跳跃不合适时单独检查步行路线，保留原有惯性和落地连跳节奏。
    if (!AIPathSnapshot_WalkSafe(client, pos, top, landing, gravity))
    {
        AIPathMovement_MarkRouteCheckFailure(client);
        return false;
    }

    float yaw[3], fwd[3], right[3];
    yaw[1] = angles[1];
    GetAngleVectors(yaw, fwd, right, NULL_VECTOR);
    vel[0] = input * GetVectorDotProduct(dir, fwd);
    vel[1] = input * GetVectorDotProduct(dir, right);
    buttons &= ~(IN_JUMP | IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
    if (FloatAbs(vel[0]) > 0.25 * input)
        buttons |= (vel[0] > 0.0) ? IN_FORWARD : IN_BACK;
    if (FloatAbs(vel[1]) > 0.25 * input)
        buttons |= (vel[1] > 0.0) ? IN_MOVERIGHT : IN_MOVELEFT;
    return true;
}

bool AIPathSnapshot_TraceFilter(int entity, int contentsMask, any client)
{
    if (entity == 0)
        return true;
    if (entity == client || (entity >= 1 && entity <= MaxClients) || !IsValidEntity(entity))
        return false;

    char className[64];
    GetEntityClassname(entity, className, sizeof(className));
    if (strcmp(className, "infected", false) == 0 || strcmp(className, "witch", false) == 0 ||
        StrContains(className, "trigger_", false) == 0 || strcmp(className, "func_illusionary", false) == 0 ||
        strcmp(className, "func_playerclip", false) == 0 || strcmp(className, "player_infected_clip", false) == 0 ||
        strcmp(className, "func_playerinfected_clip", false) == 0)
        return false;
    return true;
}

bool AIPathSnapshot_TraceClear(int client, const float start[3], const float rawGoal[3])
{
    AIPathSnapshot_RefreshTraceBudget();
    if (g_AIPathSnapshotTraceUsed >= AI_PATH_SNAPSHOT_TRACE_BUDGET)
        return false;

    g_AIPathSnapshotTraceUsed++;
    float end[3];
    end = rawGoal;
    end[2] += AI_PATH_SNAPSHOT_CENTER_HEIGHT;
    Handle trace = TR_TraceHullFilterEx(
        start,
        end,
        {-16.0, -16.0, -16.0},
        {16.0, 16.0, 16.0},
        MASK_PLAYERSOLID,
        AIPathSnapshot_TraceFilter,
        client
    );
    bool clear = !TR_DidHit(trace);
    delete trace;
    return clear;
}

int AIPathSnapshot_FindForwardStart(int client, const float position[3], int currentIndex, int end)
{
    int index = currentIndex;
    float position2D[3];
    position2D = position;
    position2D[2] = 0.0;

    AIPathSnapshotSegment current, next;
    while (index + 1 < end)
    {
        if (!AIPathSnapshot_ReadSegment(client, index, current) ||
            !AIPathSnapshot_ReadSegment(client, index + 1, next))
            break;

        float currentGoal[3], nextGoal[3], pathVector[3], toClient[3];
        currentGoal = current.goal;
        nextGoal = next.goal;
        currentGoal[2] = 0.0;
        nextGoal[2] = 0.0;
        MakeVectorFromPoints(currentGoal, nextGoal, pathVector);
        MakeVectorFromPoints(currentGoal, position2D, toClient);
        float lengthSquared = GetVectorDotProduct(pathVector, pathVector);
        if (lengthSquared <= 0.01 || GetVectorDotProduct(pathVector, toClient) / lengthSquared >= 0.5)
        {
            index++;
            continue;
        }
        break;
    }
    return index;
}

stock bool AIPathSnapshot_GetLookAheadGoal(int client, float maxDistance, float lateralOffset, float goal[3], int maxDepth)
{
    if (GetFeatureStatus(FeatureType_Native, "AnneNextBot_GetLookAheadGoal") == FeatureStatus_Available &&
        LibraryExists(ANNE_NEXTBOT_LIBRARY) && AnneNextBot_IsActive())
    {
        return AnneNextBot_GetLookAheadGoal(client, maxDistance, lateralOffset, goal, maxDepth);
    }

    if (maxDistance <= 0.0)
        return false;

    int count, currentIndex;
    bool complete;
    float age;
    if (!AIPathSnapshot_GetInfo(client, count, currentIndex, complete, age) ||
        currentIndex < 0 || age < 0.0 || age > AI_PATH_SNAPSHOT_STALE_TIME)
        return false;

    int end = AIPathSnapshot_ClampEnd(count, currentIndex, maxDepth);
    float position[3];
    GetClientAbsOrigin(client, position);
    int startIndex = AIPathSnapshot_FindForwardStart(client, position, currentIndex, end);

    AIPathSnapshotSegment segment;
    if (!AIPathSnapshot_ReadSegment(client, startIndex, segment) ||
        segment.segmentType != view_as<int>(AnneNextBotPathSegment_OnGround))
        return false;

    int candidates[16];
    int candidateCount;
    for (int i = startIndex; i < end && candidateCount < sizeof(candidates); i++)
    {
        if (!AIPathSnapshot_ReadSegment(client, i, segment) ||
            segment.segmentType != view_as<int>(AnneNextBotPathSegment_OnGround) ||
            segment.goal[2] - position[2] > AI_PATH_SNAPSHOT_MAX_JUMP_HEIGHT)
            break;

        float distance = AIPathSnapshot_Distance2D(position, segment.goal);
        if (distance > maxDistance && candidateCount > 0)
            break;
        candidates[candidateCount++] = i;
        if (distance >= maxDistance)
            break;
    }
    if (candidateCount < 1)
        return false;

    float start[3];
    start = position;
    start[2] += AI_PATH_SNAPSHOT_CENTER_HEIGHT;
    int selected = -1;
    for (int i = candidateCount - 1; i >= 0; i--)
    {
        if (!AIPathSnapshot_ReadSegment(client, candidates[i], segment))
            continue;
        if (AIPathSnapshot_TraceClear(client, start, segment.goal))
        {
            selected = candidates[i];
            break;
        }
    }
    if (selected < 0 || !AIPathSnapshot_ReadSegment(client, selected, segment))
        return false;

    goal = segment.goal;
    if (FloatAbs(lateralOffset) <= 0.01)
        return true;

    float direction[3];
    direction = segment.pathForward;
    direction[2] = 0.0;
    if (GetVectorLength(direction) < 0.01 && selected > currentIndex)
    {
        AIPathSnapshotSegment previous;
        if (AIPathSnapshot_ReadSegment(client, selected - 1, previous))
            MakeVectorFromPoints(previous.goal, goal, direction);
    }
    direction[2] = 0.0;
    if (NormalizeVector(direction, direction) <= 0.0)
        return true;

    float offsetGoal[3];
    offsetGoal = goal;
    offsetGoal[0] += -direction[1] * lateralOffset;
    offsetGoal[1] += direction[0] * lateralOffset;
    if (AIPathSnapshot_TraceClear(client, start, offsetGoal))
        goal = offsetGoal;
    return true;
}

stock float AIPathSnapshot_GetSuggestedLateralOffset(int client, float maxOffset)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client) || maxOffset <= 0.0)
        return 0.0;

    int lane = (GetClientUserId(client) * 31 + GetEntProp(client, Prop_Send, "m_zombieClass") * 17) & 3;
    switch (lane)
    {
        case 0: return -maxOffset;
        case 1: return -maxOffset * 0.4;
        case 2: return maxOffset * 0.4;
    }
    return maxOffset;
}
