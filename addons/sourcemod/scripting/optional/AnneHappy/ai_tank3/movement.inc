#if defined _ai_tank3_movement_included
    #endinput
#endif
#define _ai_tank3_movement_included

// =========================================================================
// 移动：连跳、空中修正、梯子让行
// =========================================================================

void Movement_Reset(int tank)
{
    // 落地时记住下一跳的方向。即使需要重新助跑也只翻一次，续跳加速仍只认落地当帧。
    if (g_Tank[tank].hopMode != TankHop_None && AIPathMovement_IsLandingHop(tank))
        g_Tank[tank].lastStrafeSide = -g_Tank[tank].lastStrafeSide;
    g_Tank[tank].hopMode = TankHop_None;
    g_Tank[tank].nextAirThink = 0.0;
    g_Tank[tank].hopStrafeYaw = 0.0;
    g_Tank[tank].reverseBrakeUntil = 0.0;
    g_Tank[tank].reverseBrakeDir[0] = 0.0;
    g_Tank[tank].reverseBrakeDir[1] = 0.0;
    g_Tank[tank].reverseBrakeDir[2] = 0.0;
    g_Tank[tank].reverseBrakeDirect = false;
    AIPathMovement_Reset(tank);
}

float Movement_GetRunSpeed(int tank)
{
    float speed = GetEntPropFloat(tank, Prop_Send, "m_flMaxspeed");
    return speed > 0.0 ? speed : DEFAULT_TANK_RUN_SPEED;
}

// 空中修正能处理的最大偏角：cvar 上限，共享移动代码另外封顶 89°。超过这个角度的方向空中完全转不过来
float Movement_GetMaxAirTurn()
{
    float maxTurn = g_cvAirVecModifyMaxDegree.FloatValue;
    return maxTurn < AI_PATH_MOVEMENT_MAX_TURN_DEG ? maxTurn : AI_PATH_MOVEMENT_MAX_TURN_DEG;
}

// 梯子窗口：有路径快照时只看“路径上马上要爬的梯子”，从不相干的梯子旁边经过照常连跳；
// 快照不可用时退回按梯子实体 / nav 梯子连接判断
bool Movement_IsLadderZone(int tank, const float pos[3])
{
    if (!g_cvLadderNearbyDisable.BoolValue)
        return false;
    if (g_TankPath[tank].fresh)
        return g_TankPath[tank].ladderDist >= 0.0 && g_TankPath[tank].ladderDist <= g_cvLadderNearbyRadius.FloatValue;
    return Ladder_IsNearPhysical(tank, pos);
}

// 连跳速度冲进梯子口会越过上梯点或撞墙弹开：提前停跳并用纯离散反向键配合地面摩擦降速，严禁写实体速度。
bool Movement_LadderBrake(int tank, int &buttons, float move[3], const float angles[3], bool onGround)
{
    bool changed = false;
    if (buttons & (IN_JUMP | IN_DUCK))
    {
        buttons &= ~(IN_JUMP | IN_DUCK);
        changed = true;
    }

    if (GetEntityMoveType(tank) != MOVETYPE_WALK)
        return changed;

    float velocity[3];
    GetEntPropVector(tank, Prop_Data, "m_vecAbsVelocity", velocity);
    float runSpeed = Movement_GetRunSpeed(tank);
    float speed = AIPathMovement_GetHorizontalSpeed(velocity);
    // 地面超过 LADDER_SPEED_BLEED_RATIO 跑速、空中超过跑速时持续纯离散反向刹车，
    // 不依赖 AIPathMovement_IsPathHopActive（Movement_Reset 后仍持续减速直到落地/降至跑速）。
    float threshold = runSpeed * (onGround ? LADDER_SPEED_BLEED_RATIO : 1.0);
    if (speed <= threshold)
        return changed;

    float brakeDir[3];
    brakeDir[0] = -velocity[0];
    brakeDir[1] = -velocity[1];
    brakeDir[2] = 0.0;
    if (AIPathMovement_NormalizeHorizontal(brakeDir))
    {
        AIPathMovement_MoveInput(buttons, move, angles, brakeDir);
        changed = true;
    }
    return changed;
}

// 在梯子上把俯仰拉平、朝向对准梯面，减轻原版“爬梯时抬头看人然后掉下来”的循环
bool Movement_LockLadderLook(int tank, const float pos[3], float angles[3])
{
    float center[3];
    center = pos;
    center[2] += HULL_CENTER_HEIGHT;
    float normal[3];
    if (!Ladder_FindNearNormal(center, LADDER_LOOK_MARGIN, LADDER_LOOK_Z_TOLERANCE, normal))
        return false;

    float desiredYaw = RadToDeg(ArcTangent2(-normal[1], -normal[0]));
    float yawDelta = angles[1] - desiredYaw;
    while (yawDelta > 180.0)
        yawDelta -= 360.0;
    while (yawDelta < -180.0)
        yawDelta += 360.0;
    if (FloatAbs(angles[0]) < LADDER_LOOK_ALIGN_DEG && FloatAbs(yawDelta) < LADDER_LOOK_ALIGN_DEG)
        return false;

    angles[0] = 0.0;
    angles[1] = desiredYaw;
    angles[2] = 0.0;
    TeleportEntity(tank, NULL_VECTOR, angles, NULL_VECTOR);
    return true;
}

bool Movement_CanDirectChase(int tank, const float pos[3], const float targetPos[3], bool visible, bool hasLook, const float lookGoal[3])
{
    if (!visible || FloatAbs(targetPos[2] - pos[2]) > JUMP_HEIGHT)
        return false;
    if (!g_TankPath[tank].fresh)
        return true;
    if (!g_TankPath[tank].reachesTarget || !hasLook)
        return false;

    float toTarget[3], toLook[3];
    MakeVectorFromPoints(pos, targetPos, toTarget);
    MakeVectorFromPoints(pos, lookGoal, toLook);
    return AIPathMovement_VectorAngle(toLook, toTarget, true) <= g_cvDirectChaseMaxAngle.FloatValue;
}

void Movement_RotateHorizontal(const float input[3], float yaw, float output[3])
{
    float radians = DegToRad(yaw);
    float cosine = Cosine(radians), sine = Sine(radians);
    output[0] = input[0] * cosine - input[1] * sine;
    output[1] = input[0] * sine + input[1] * cosine;
    output[2] = input[2];
}

bool Movement_CanStrafe(int tank, float targetDist, float reach)
{
    return g_cvBhopStrafeAngle.FloatValue > 0.0 && targetDist > g_cvBhopStrafeMinDist.FloatValue &&
        g_TankPath[tank].fresh && (g_TankPath[tank].blockHopDist < 0.0 ||
        g_TankPath[tank].blockHopDist > reach + LADDER_HOP_MARGIN) &&
        (g_TankPath[tank].dropDist < 0.0 || g_TankPath[tank].dropDist > reach + LADDER_HOP_MARGIN);
}

Action Movement_Bhop(int tank, int &buttons, float move[3], float angles[3], const float pos[3], int target, const float targetPos[3], float dist, bool visible)
{
    if (!g_cvTankBhop.BoolValue || L4D_IsPlayerStaggering(tank) || GetEntProp(tank, Prop_Data, "m_nWaterLevel") > 1)
    {
        Movement_Reset(tank);
        return Plugin_Continue;
    }

    bool onGround = IsClientOnGround(tank);
    bool groundChanged = false;
    if (onGround && !(buttons & (IN_ATTACK | IN_ATTACK2)))
    {
        if (AIPathMovement_ClearStaleJump(tank, buttons))
            groundChanged = true;
        if (AIPathMovement_BoostGroundMove(buttons, move))
            groundChanged = true;
    }
    float velocity[3];
    GetEntPropVector(tank, Prop_Data, "m_vecAbsVelocity", velocity);
    float speed = AIPathMovement_GetHorizontalSpeed(velocity);
    if (speed < g_cvBhopMinSpeed.FloatValue || dist < g_cvBhopMinDist.FloatValue || dist > g_cvBhopMaxDist.FloatValue)
    {
        if (onGround)
            Movement_Reset(tank);
        return groundChanged ? Plugin_Changed : Plugin_Continue;
    }

    if (onGround)
    {
        Action result = Movement_GroundHop(tank, buttons, pos, velocity, speed, target, targetPos, visible);
        // 安全路线起跳当帧就配合转头侧移。引擎起跳会自动收腿，按跳前无需提前蹲下。
        if (result == Plugin_Changed && g_Tank[tank].hopMode != TankHop_Velocity)
        {
            buttons &= ~(IN_DUCK | IN_BACK);
            AIPathMovement_AirInput(tank, buttons, move, angles, velocity, 0.0, 0.0, true);
            buttons |= IN_JUMP;
        }
        return (result == Plugin_Continue && groundChanged) ? Plugin_Changed : result;
    }
    if (!AIPathMovement_IsPathHopActive(tank))
    {
        if (buttons & IN_JUMP)
        {
            buttons &= ~IN_JUMP;
            return Plugin_Changed;
        }
        return Plugin_Continue;
    }

    buttons &= ~IN_JUMP;
    if (g_Tank[tank].hopMode != TankHop_Velocity)
    {
        Movement_AirControl(tank, buttons, pos, velocity, targetPos, dist, visible);
        if (GetEngineTime() < g_Tank[tank].reverseBrakeUntil)
        {
            float brakeGoal[3], toGoal[3];
            if (g_Tank[tank].reverseBrakeDirect)
                brakeGoal = targetPos;
            else
                brakeGoal = g_AIPathMovementState[tank].goal;
            MakeVectorFromPoints(pos, brakeGoal, toGoal);
            toGoal[2] = 0.0;
            if (speed > Movement_GetRunSpeed(tank) &&
                AIPathMovement_GetDistance2D(pos, brakeGoal) > PATH_GOAL_TOLERANCE_DIST &&
                AIPathMovement_VectorAngle(velocity, toGoal, true) > Movement_GetMaxAirTurn() &&
                GetVectorDotProduct(g_Tank[tank].reverseBrakeDir, velocity) < 0.0)
            {
                AIPathMovement_MoveInput(buttons, move, angles, g_Tank[tank].reverseBrakeDir);
                return Plugin_Changed;
            }
            g_Tank[tank].reverseBrakeUntil = 0.0;
        }
        if (g_Tank[tank].hopStrafeYaw == 0.0)
            g_AIPathMovementState[tank].arcOffset = 0.0;
        AIPathMovement_AirInput(tank, buttons, move, angles, velocity, 0.0, 0.0, true);
    }
    return Plugin_Changed;
}

Action Movement_GroundHop(int tank, int &buttons, const float pos[3], const float velocity[3], float speed, int target, const float targetPos[3], bool visible)
{
    // 落地先结束上一跳的空中修正：这一帧不起跳时，NextBot 自己的跳跃/下落不会再被插件拽
    Movement_Reset(tank);

    if (!visible && !g_cvBhopNoVision.BoolValue)
        return Plugin_Continue;
    // 上次起跳安全检查因地形失败且仍在冷却期内时跳过，避免受阻时每帧重复整套 trace
    if (AIPathMovement_IsRouteCheckThrottled(tank))
        return Plugin_Continue;

    float airTime = AIPathMovement_GetJumpAirTime(JUMP_HEIGHT);
    float maxSpeed = g_cvBhopMaxSpeed.FloatValue;
    bool pathFresh = g_TankPath[tank].fresh;

    // 梯子入口/高攀爬/过深下落/跳跃间隙仍需让行；当前速度已超过安全起跳距离时必须停跳让位。
    if (pathFresh && g_TankPath[tank].blockHopDist >= 0.0)
    {
        float allowedReach = g_TankPath[tank].blockHopDist - LADDER_HOP_MARGIN;
        if (allowedReach < Movement_GetRunSpeed(tank) * airTime)
            return Plugin_Continue;
        float reachSpeed = allowedReach / airTime;
        if (speed > reachSpeed)
            return Plugin_Continue;
        if (maxSpeed <= 0.0 || reachSpeed < maxSpeed)
            maxSpeed = reachSpeed;
    }

    if (!AIPathMovement_CanHop(tank, speed, maxSpeed))
        return Plugin_Continue;

    float horizon = speed * airTime;
    if (horizon < PATH_LOOKAHEAD_MIN_DIST)
        horizon = PATH_LOOKAHEAD_MIN_DIST;
    float lookGoal[3];
    bool hasLook = pathFresh && Path_GetLookAhead(tank, pos, horizon, g_cvPathLookAheadMaxDepth.IntValue, lookGoal, true);

    // 直追只在“看得见、同一高度、路径本身就朝着目标”时用；目标站在高台/梯子顶上时，
    // 朝目标加速只会把 Tank 拽到平台下的墙根，偏离去梯子的路线
    bool direct = Movement_CanDirectChase(tank, pos, targetPos, visible, hasLook, lookGoal);

    float hopGoal[3], direction[3];
    TankHopMode mode;
    if (direct)
    {
        // 预测目标 1 秒后的位置（优先使用共享黑板平滑速度）
        float targetVelocity[3], predicted[3];
        Tank_GetTargetVelocity(target, targetVelocity);
        predicted[0] = targetPos[0] + targetVelocity[0];
        predicted[1] = targetPos[1] + targetVelocity[1];
        predicted[2] = pos[2];
        MakeVectorFromPoints(pos, predicted, direction);
        if (!AIPathMovement_NormalizeHorizontal(direction))
            return Plugin_Continue;
        // 目标绕到身后时先落地转身，避免沿原来的惯性继续跳远。
        if (g_cvBhopReverseHop.BoolValue && AIPathMovement_VectorAngle(velocity, direction, true) > Movement_GetMaxAirTurn())
            return Plugin_Continue;
        hopGoal = targetPos;
        mode = TankHop_Target;
    }
    else if (hasLook)
    {
        MakeVectorFromPoints(pos, lookGoal, direction);
        if (!AIPathMovement_NormalizeHorizontal(direction) || AIPathMovement_VectorAngle(velocity, direction, true) > Movement_GetMaxAirTurn())
            return Plugin_Continue;
        hopGoal = lookGoal;
        mode = TankHop_Path;
    }
    else if (!pathFresh)
    {
        direction = velocity;
        if (!AIPathMovement_NormalizeHorizontal(direction))
            return Plugin_Continue;
        hopGoal[0] = pos[0] + direction[0] * horizon;
        hopGoal[1] = pos[1] + direction[1] * horizon;
        hopGoal[2] = pos[2];
        mode = TankHop_Velocity;
        if (visible)
        {
            // 长坡直跑可能没有路径快照。仅沿当前惯性接跳，避免朝高台或梯顶直追。
            float toward[3], groundZ;
            MakeVectorFromPoints(pos, targetPos, toward);
            if (AIPathMovement_GetHorizontalSpeed(toward) < horizon || AIPathMovement_VectorAngle(direction, toward, true) > 5.0)
                return Plugin_Continue;
            if (!AIPathMovement_TryFindGround(tank, hopGoal, pos[2], true, JUMP_HEIGHT, groundZ) ||
                FloatAbs(groundZ - pos[2]) <= 10.0 || (groundZ - pos[2]) * toward[2] <= 0.0)
            {
                AIPathMovement_MarkRouteCheckFailure(tank);
                return Plugin_Continue;
            }
            hopGoal[2] = groundZ;
            mode = TankHop_Path;
        }
    }
    else
    {
        // 有路径但找不到能直飞的前瞻点，或看得见目标却不该直追：交给 NextBot 原生移动
        return Plugin_Continue;
    }

    // 拐角前速度转不过来时先跑过弯，避免冲出路线再折返。
    if (pathFresh && !Path_HopFollowsRoute(tank, pos, velocity, direction, airTime, g_cvPathLookAheadMaxDepth.IntValue,
        mode == TankHop_Target, targetPos))
        return Plugin_Continue;

    // 平地也要沿实际惯性验算整条跳跃弧线。只扫腰部会漏掉低顶，关闭侧移后仍会撞上去。
    if (!Movement_IsNoVisionAngleAllowed(tank, velocity, visible))
        return Plugin_Continue;
    if (!AIPathMovement_IsSlopeJumpSafe(tank, pos, velocity, JUMP_HEIGHT))
    {
        if (!hasLook || !Movement_IsDropHopSafe(tank, pos, velocity, visible))
        {
            AIPathMovement_MarkRouteCheckFailure(tank);
            return Plugin_Continue;
        }
        mode = TankHop_Velocity;
    }

    float strafeYaw;
    int strafeSide;
    if (mode == TankHop_Target && !(buttons & IN_BACK) && Movement_CanStrafe(tank, GetVectorDistance(pos, targetPos), speed * airTime))
    {
        strafeSide = g_Tank[tank].lastStrafeSide;
        if (strafeSide == 0)
            strafeSide = GetRandomInt(0, 1) == 0 ? -1 : 1;
        strafeYaw = g_cvBhopStrafeAngle.FloatValue * float(strafeSide);
        float lateral[3];
        Movement_RotateHorizontal(direction, strafeYaw, lateral);
        ScaleVector(lateral, speed);
        lateral[2] = velocity[2];
        // 不在起跳时突然掉头；侧跳受阻则继续尝试原来的直跳。
        if (AIPathMovement_VectorAngle(velocity, lateral, true) > g_cvDirectChaseMaxAngle.FloatValue ||
            !Movement_IsTurnRouteSafe(tank, pos, pos, lateral, airTime, true))
            strafeYaw = 0.0;
    }

    buttons &= ~(IN_DUCK | IN_BACK);
    buttons |= IN_JUMP;
    g_Tank[tank].hopMode = mode;
    float allowance = mode == TankHop_Velocity ? 0.0 :
        AIPathMovement_GetStrafeAllowance(tank, g_cvBhopImpulse.FloatValue, g_cvBhopFirstHopRatio.FloatValue);
    AIPathMovement_BeginPathHop(tank, hopGoal, speed, maxSpeed, allowance, FloatAbs(strafeYaw), float(strafeSide),
        visible ? 0.0 : g_cvBhopNoVisionMaxAng.FloatValue);
    // Tank 每次空中转向都会按剩余弧线重新验路，不沿用起跳时的一次性结论。
    g_AIPathMovementState[tank].holdCourse = false;
    g_Tank[tank].hopStrafeYaw = g_AIPathMovementState[tank].arcOffset != 0.0 ? strafeYaw : 0.0;
    if (g_Tank[tank].hopStrafeYaw != 0.0)
        g_Tank[tank].lastStrafeSide = strafeSide;
    else if (mode == TankHop_Target && g_AIPathMovementState[tank].strafe > 0.0)
    {
        // 直追的小幅摆头很快就到横速边界。中高难度多留一对换向，减少松键空滑。
        int turns = g_AIPathMovementState[tank].turnsLeft;
        if (turns >= 3 && turns < 7)
        {
            g_AIPathMovementState[tank].turnsLeft = turns + 2;
            g_AIPathMovementState[tank].sideInterval = 0.50 / float(turns + 2);
        }
    }
    g_Tank[tank].nextAirThink = GetEngineTime() + TANK_AIR_THINK_INTERVAL;
    return Plugin_Changed;
}

// 从当前高度/竖直速度估算剩余滞空时间，不拿完整一跳去检查空中转向。
float Movement_RemainingAirTime(float height, float verticalSpeed, float fullAirTime)
{
    float gravity = 8.0 * JUMP_HEIGHT / (fullAirTime * fullAirTime);
    if (height < 0.0)
        height = 0.0;
    float remaining = (verticalSpeed + SquareRoot(verticalSpeed * verticalSpeed + 2.0 * gravity * height)) / gravity;
    if (remaining < TANK_AIR_THINK_INTERVAL)
        remaining = TANK_AIR_THINK_INTERVAL;
    if (remaining > fullAirTime)
        remaining = fullAirTime;
    return remaining;
}

bool Movement_IsTurnRouteSafe(int tank, const float pos[3], const float ground[3], const float velocity[3], float remaining, bool launching = false, float maxDrop = JUMP_HEIGHT)
{
    float reach = AIPathMovement_GetHorizontalSpeed(velocity) * remaining;
    if (g_TankPath[tank].fresh && g_TankPath[tank].blockHopDist >= 0.0 &&
        reach + LADDER_HOP_MARGIN > g_TankPath[tank].blockHopDist)
        return false;

    float end[3];
    end = ground;
    end[0] += velocity[0] * remaining;
    end[1] += velocity[1] * remaining;
    float fullAirTime = AIPathMovement_GetJumpAirTime(JUMP_HEIGHT);
    float gravity = 8.0 * JUMP_HEIGHT / (fullAirTime * fullAirTime);
    float verticalSpeed = launching ? gravity * fullAirTime * 0.5 : velocity[2];
    float mins[3], maxs[3], traceStart[3], traceEnd[3];
    GetEntPropVector(tank, Prop_Send, "m_vecMins", mins);
    GetEntPropVector(tank, Prop_Send, "m_vecMaxs", maxs);
    int steps = RoundToCeil(remaining / TANK_AIR_TRACE_STEP);
    if (steps < 1)
        steps = 1;
    if (steps > TANK_AIR_TRACE_MAX_STEPS)
        steps = TANK_AIR_TRACE_MAX_STEPS;
    if (launching && (steps & 1) != 0 && steps < TANK_AIR_TRACE_MAX_STEPS)
        steps++;
    float stepTime = remaining / float(steps);
    // 抛物线在每段弦线上方；抬高 hull 顶部覆盖曲率余量，避免漏掉低顶棚/悬挑物。
    maxs[2] += gravity * stepTime * stepTime / 8.0;
    traceStart = pos;
    traceStart[2] += 1.0; // 留 1 单位接地余量，避免将预期的落地接触误判为障碍。
    for (int step = 1; step <= steps; step++)
    {
        float time = stepTime * float(step);
        traceEnd[0] = pos[0] + velocity[0] * time;
        traceEnd[1] = pos[1] + velocity[1] * time;
        traceEnd[2] = pos[2] + verticalSpeed * time - 0.5 * gravity * time * time + 1.0;
        Handle trace = TR_TraceHullFilterEx(traceStart, traceEnd, mins, maxs,
            MASK_PLAYERSOLID, AIPathMovement_TraceFilter, tank);
        bool solid = TR_StartSolid(trace);
        bool blocked = solid || TR_DidHit(trace);
        // 上坡时会提前触地。只接受下降途中遇到的可站立坡面，断层与墙面仍然拒绝。
        if (blocked && !solid && !launching && traceEnd[2] < traceStart[2])
        {
            float normal[3], landing[3];
            TR_GetPlaneNormal(trace, normal);
            TR_GetEndPosition(landing, trace);
            delete trace;
            return normal[2] >= 0.7 && landing[2] >= ground[2] && landing[2] - ground[2] <= JUMP_HEIGHT &&
                !AIPathMovement_HasPotentialGap(tank, ground, landing, maxDrop, true);
        }
        delete trace;
        if (blocked)
            return false;
        traceStart = traceEnd;
    }
    // 断层检测以脚下地面为参考，不能把当前离地高度当成地面。
    return !AIPathMovement_HasPotentialGap(tank, ground, end, maxDrop);
}

bool Movement_IsNoVisionAngleAllowed(int tank, const float velocity[3], bool visible)
{
    if (visible || g_cvBhopNoVisionMaxAng.FloatValue <= 0.0)
        return true;

    float reference[3];
    if (AIPathMovement_IsLandingHop(tank) &&
        AIPathMovement_GetHorizontalSpeed(g_AIPathMovementLastCourse[tank]) >= 45.0)
    {
        reference = g_AIPathMovementLastCourse[tank];
    }
    return AIPathMovement_IsNoVisionAngleAllowed(tank, reference, velocity, g_cvBhopNoVisionMaxAng.FloatValue);
}

// 只放开 NextBot 路径明确安排的普通下落。深落差腾空更久，必须按下方
// 地面重算实际落点，再单独验证下落弧线和落脚支撑。
bool Movement_IsDropHopSafe(int tank, const float pos[3], const float velocity[3], bool visible)
{
    if (!g_TankPath[tank].fresh || g_TankPath[tank].dropDist < 0.0)
        return false;
    if (!Movement_IsNoVisionAngleAllowed(tank, velocity, visible))
        return false;

    float drop = pos[2] - g_TankPath[tank].dropLandingZ;
    if (drop <= JUMP_HEIGHT || drop > TANK_HOP_MAX_DROP)
        return false;

    float fullAirTime = AIPathMovement_GetJumpAirTime(JUMP_HEIGHT);
    float gravity = 8.0 * JUMP_HEIGHT / (fullAirTime * fullAirTime);
    float riseSpeed = gravity * fullAirTime * 0.5;
    float horizSpeed = AIPathMovement_GetHorizontalSpeed(velocity);
    float airTime, groundZ, end[3];
    bool converged;
    for (int attempt = 0; attempt < 3; attempt++)
    {
        airTime = (riseSpeed + SquareRoot(riseSpeed * riseSpeed + 2.0 * gravity * drop)) / gravity;
        float reach = horizSpeed * airTime;
        if (reach <= g_TankPath[tank].dropDist)
            return false;
        if (g_TankPath[tank].blockHopDist >= 0.0 && reach + LADDER_HOP_MARGIN > g_TankPath[tank].blockHopDist)
            return false;
        end = pos;
        end[0] += velocity[0] * airTime;
        end[1] += velocity[1] * airTime;
        if (!AIPathMovement_TryFindGround(tank, end, pos[2], false, TANK_HOP_MAX_DROP, groundZ) ||
            FloatAbs(groundZ - g_TankPath[tank].dropLandingZ) > JUMP_HEIGHT)
            return false;
        float actualDrop = pos[2] - groundZ;
        if (actualDrop <= JUMP_HEIGHT || actualDrop > TANK_HOP_MAX_DROP)
            return false;
        if (FloatAbs(actualDrop - drop) < 0.5)
        {
            converged = true;
            break;
        }
        drop = actualDrop;
    }
    if (!converged)
        return false;

    // 落点四角也必须有地面，不能让中心射线恰好命中狭小凸起。
    float mins[3], maxs[3], sample[3], supportZ;
    GetEntPropVector(tank, Prop_Send, "m_vecMins", mins);
    GetEntPropVector(tank, Prop_Send, "m_vecMaxs", maxs);
    for (int corner = 0; corner < 4; corner++)
    {
        sample = end;
        sample[0] += (corner & 1) ? maxs[0] : mins[0];
        sample[1] += (corner & 2) ? maxs[1] : mins[1];
        if (!AIPathMovement_TryFindGround(tank, sample, groundZ, true, JUMP_HEIGHT, supportZ) ||
            FloatAbs(supportZ - groundZ) > AI_PATH_MOVEMENT_MAX_LOCAL_STEP_UP)
            return false;
    }
    return Movement_IsTurnRouteSafe(tank, pos, pos, velocity, airTime, true, TANK_HOP_MAX_DROP);
}

bool Movement_TrySafeAirCorrection(int tank, const float pos[3], const float ground[3], const float velocity[3],
    const float direction[3], float goalDist, float minAngle, float remaining, float output[3])
{
    float previousTime = g_AIPathMovementState[tank].lastCorrectionTime;
    if (!AIPathMovement_ComputeAirCorrectionToward(tank, velocity, direction, goalDist, PATH_GOAL_TOLERANCE_DIST,
        minAngle, g_cvAirVecModifyMaxDegree.FloatValue, 0.3, g_cvAirVecModifyInterval.FloatValue, 0.12, output))
        return false;
    if (Movement_IsTurnRouteSafe(tank, pos, ground, output, remaining))
        return true;
    // 被安全检查拒绝的候选没有真正转向，不占用修正时间；侧向失败后本帧还可尝试正常方向。
    g_AIPathMovementState[tank].lastCorrectionTime = previousTime;
    return false;
}

// 用预计减速检查近处落点。通过后只发反向输入，实际减速交给引擎。
bool Movement_TryReverseBrake(int tank, const float pos[3], const float ground[3], const float velocity[3],
    float remaining, float output[3])
{
    float brake = g_cvBhopReverseBrake.FloatValue;
    float runSpeed = Movement_GetRunSpeed(tank);
    float speed = AIPathMovement_GetHorizontalSpeed(velocity);
    if (brake <= 0.0 || speed <= runSpeed)
        return false;

    float braked = speed - brake * TANK_AIR_THINK_INTERVAL;
    if (braked < runSpeed)
        braked = runSpeed;
    float scale = braked / speed;
    output[0] = velocity[0] * scale;
    output[1] = velocity[1] * scale;
    output[2] = velocity[2];
    // 减速会让这一跳落得更近，按刹车后的速度重查剩余路线；落点不安全（断层、坑边）就不刹
    if (!Movement_IsTurnRouteSafe(tank, pos, ground, output, remaining))
        return false;
    output[0] = -velocity[0];
    output[1] = -velocity[1];
    output[2] = 0.0;
    return true;
}

bool Movement_UpdateAirDirection(int tank, int buttons, const float pos[3], const float velocity[3],
    const float targetPos[3], float dist, bool visible, float output[3])
{
    float ground[3], groundZ;
    if (!AIPathMovement_TryFindGround(tank, pos, pos[2], false, TANK_AIR_GROUND_SEARCH, groundZ))
        return false;
    ground = pos;
    ground[2] = groundZ;
    float fullAirTime = AIPathMovement_GetJumpAirTime(JUMP_HEIGHT);
    float remaining = Movement_RemainingAirTime(pos[2] - groundZ, velocity[2], fullAirTime);
    float horizon = AIPathMovement_GetHorizontalSpeed(velocity) * remaining;
    if (horizon < PATH_LOOKAHEAD_MIN_DIST)
        horizon = PATH_LOOKAHEAD_MIN_DIST;

    float lookGoal[3], goal[3];
    bool hasLook = g_TankPath[tank].fresh &&
        Path_GetLookAhead(tank, pos, horizon, g_cvPathLookAheadMaxDepth.IntValue, lookGoal);
    // 用脚下地面的高度判定同层，避免正常起跳到顶点时误判为追高台。
    bool direct = g_Tank[tank].hopMode == TankHop_Target && !(buttons & IN_BACK) &&
        Movement_CanDirectChase(tank, ground, targetPos, visible, hasLook, lookGoal);
    float minAngle;
    if (direct)
    {
        goal = targetPos;
        minAngle = g_cvAirVecModifyDegree.FloatValue;
    }
    else if (hasLook)
    {
        goal = lookGoal;
        minAngle = AI_PATH_MOVEMENT_MIN_TURN_DEG;
        g_Tank[tank].hopStrafeYaw = 0.0;
    }
    else
    {
        // 快照过期/没有可达点时保持惯性，不再拽向已飞过的旧点。
        return false;
    }

    AIPathMovement_UpdateGoal(tank, goal);
    float direction[3];
    MakeVectorFromPoints(pos, goal, direction);
    direction[2] = 0.0;
    float goalDist = AIPathMovement_GetDistance2D(pos, goal);
    // 沿路径已对准前瞻点时无需转向，保留本跳已检查的方向和剩余侧移。
    if (!direct && goalDist > PATH_GOAL_TOLERANCE_DIST &&
        AIPathMovement_VectorAngle(velocity, direction, true) < minAngle &&
        AIPathMovement_VectorAngle(g_AIPathMovementState[tank].course, direction, true) <= 12.0)
    {
        output = g_AIPathMovementState[tank].course;
        return true;
    }
    // 目标绕到身后时停止攒速，尝试反向键减速，落地后再由原生寻路转身。
    if (g_Tank[tank].hopMode == TankHop_Target && goalDist > PATH_GOAL_TOLERANCE_DIST &&
        AIPathMovement_VectorAngle(velocity, direction, true) > Movement_GetMaxAirTurn())
    {
        g_Tank[tank].hopStrafeYaw = 0.0;
        g_AIPathMovementState[tank].strafe = 0.0;
        g_Tank[tank].reverseBrakeDirect = direct;
        return Movement_TryReverseBrake(tank, pos, ground, velocity, remaining, output);
    }
    if (direct && g_Tank[tank].hopStrafeYaw != 0.0 && Movement_CanStrafe(tank, dist, horizon))
    {
        float lateral[3];
        Movement_RotateHorizontal(direction, g_Tank[tank].hopStrafeYaw, lateral);
        // 已沿本跳侧向方向飞行时无需修正，也不能因此误判侧向受阻。
        if (AIPathMovement_VectorAngle(velocity, lateral, true) < minAngle)
        {
            output = g_AIPathMovementState[tank].course;
            return AIPathMovement_VectorAngle(velocity, output, true) <= g_cvDirectChaseMaxAngle.FloatValue;
        }
        if (Movement_TrySafeAirCorrection(tank, pos, ground, velocity, lateral, goalDist, minAngle, remaining, output))
            return true;
        g_Tank[tank].hopStrafeYaw = 0.0;
        return Movement_TrySafeAirCorrection(tank, pos, ground, velocity, direction, goalDist, minAngle, remaining, output);
    }
    g_Tank[tank].hopStrafeYaw = 0.0;
    // 直追中还没到纠偏角度时，维持本跳已检查过的方向。路线失效或受阻仍按当前惯性飞行。
    if (direct && AIPathMovement_VectorAngle(velocity, direction, true) < minAngle &&
        AIPathMovement_VectorAngle(velocity, g_AIPathMovementState[tank].course, true) <= 12.0)
    {
        output = g_AIPathMovementState[tank].course;
        return true;
    }
    // 前一跳的横速还没收完时，不能把偏向一侧的惯性当作新的追击方向。
    // 如果已选航线仍正对目标，复核剩余弧线后继续用按键回正。
    if (direct && goalDist > PATH_GOAL_TOLERANCE_DIST &&
        AIPathMovement_VectorAngle(velocity, direction, true) <= g_cvDirectChaseMaxAngle.FloatValue &&
        AIPathMovement_VectorAngle(g_AIPathMovementState[tank].course, direction, true) < minAngle)
    {
        output = g_AIPathMovementState[tank].course;
        if (AIPathMovement_NormalizeHorizontal(output))
        {
            ScaleVector(output, AIPathMovement_GetHorizontalSpeed(velocity));
            output[2] = velocity[2];
            return Movement_IsTurnRouteSafe(tank, pos, ground, output, remaining);
        }
    }
    return Movement_TrySafeAirCorrection(tank, pos, ground, velocity, direction, goalDist, minAngle, remaining, output);
}

Action Movement_AirControl(int tank, int &buttons, const float pos[3], const float velocity[3], const float targetPos[3], float dist, bool visible)
{
    if (!AIPathMovement_IsPathHopActive(tank) || g_Tank[tank].hopMode == TankHop_Velocity)
        return Plugin_Continue;

    float now = GetEngineTime();
    if (now < g_Tank[tank].nextAirThink)
        return Plugin_Continue;

    g_Tank[tank].nextAirThink = now + TANK_AIR_THINK_INTERVAL;
    g_Tank[tank].reverseBrakeUntil = 0.0;
    // 沿坡起跳后没有新路径时，保持已验过的航向。每次都跟随侧移速度会让摆头逐渐偏向一边。
    if (g_Tank[tank].hopMode == TankHop_Path && !g_TankPath[tank].fresh && visible &&
        AIPathMovement_VectorAngle(g_AIPathMovementState[tank].course, velocity, true) <= 12.0)
        return Plugin_Continue;
    float output[3];
    if (!Movement_UpdateAirDirection(tank, buttons, pos, velocity, targetPos, dist, visible, output))
    {
        // 路线失效时停掉本跳的主动摆动，否则每轮都会绕着已经偏离的速度再摆一次。
        g_Tank[tank].hopStrafeYaw = 0.0;
        g_AIPathMovementState[tank].turnsLeft = 0;
        g_AIPathMovementState[tank].course = velocity;
        return Plugin_Continue;
    }
    if (GetVectorDotProduct(output, velocity) < 0.0)
    {
        if (AIPathMovement_NormalizeHorizontal(output))
        {
            g_Tank[tank].reverseBrakeDir = output;
            g_Tank[tank].reverseBrakeUntil = g_Tank[tank].nextAirThink;
        }
        g_AIPathMovementState[tank].course = velocity;
        return Plugin_Changed;
    }
    g_AIPathMovementState[tank].course = output;
    return Plugin_Changed;
}
