#if defined _anne_ai_path_movement_included
    #endinput
#endif
#define _anne_ai_path_movement_included

#define AI_PATH_MOVEMENT_AIR_STEP_INTERVAL 0.05
#define AI_PATH_MOVEMENT_MAX_TURN_DEG 89.0
#define AI_PATH_MOVEMENT_MIN_TURN_DEG 1.0
#define AI_PATH_MOVEMENT_GROUND_SAMPLE_STEP 50.0
#define AI_PATH_MOVEMENT_MAX_LOCAL_STEP_UP 56.0
#define AI_PATH_MOVEMENT_GROUND_TRACE_MARGIN 10.0
#define AI_PATH_MOVEMENT_MIN_GROUND_NORMAL_Z 0.20
#define AI_PATH_MOVEMENT_ROUTE_FAIL_RETRY 0.1
#define AI_PATH_MOVEMENT_MIN_HOP_AIR_TIME 0.1
#define AI_PATH_MOVEMENT_MIN_CONFIRMED_AIR_TIME 0.04
#define AI_PATH_MOVEMENT_LANDING_WINDOW 0.10
#define AI_PATH_MOVEMENT_KEY_SPEED 450.0
#define AI_PATH_MOVEMENT_SECTOR_TAN 0.41421356237
#define AI_PATH_MOVEMENT_COAST_TURN_DEG 15.0
// m_hasVisibleThreats 约 0.5 秒刷新一次，落地后 NextBot 把视角转回目标最多约 0.3 秒，两段相加。
#define AI_PATH_MOVEMENT_VIEW_SWING_GRACE 0.8
#define AI_PATH_MOVEMENT_HOP_SIGHT_TTL 0.05
// 引擎 IsVisibleToPlayer 的 VMT_DISREGARD_FOV：只查遮挡，不查视野角度。
#define AI_PATH_MOVEMENT_VIS_DISREGARD_FOV 1

enum struct AIPathMovementState
{
    bool active;
    bool holdCourse;    // 起跳时已判定转向目标不安全，本跳保持惯性
    float goal[3];
    float course[3];
    float arcOrigin[3];
    float arcAxis[3];
    float arcOffset;
    float strafe;
    float side;
    int turnsLeft;
    float sideInterval;
    float sync;
    float sideUntil;
    float maxSpeed;
    float standingSpeed;
    float lastCorrectionTime;
    float yawRate;

    void Reset()
    {
        this.active = false;
        this.holdCourse = false;
        this.goal = NULL_VECTOR;
        this.course = NULL_VECTOR;
        this.arcOffset = 0.0;
        this.strafe = 0.0;
        this.side = 0.0;
        this.turnsLeft = 0;
        this.sideInterval = 0.0;
        this.sync = 0.0;
        this.sideUntil = 0.0;
        this.maxSpeed = 0.0;
        this.standingSpeed = 0.0;
        this.lastCorrectionTime = 0.0;
        this.yawRate = 0.0;
    }
}

AIPathMovementState g_AIPathMovementState[MAXPLAYERS + 1];
float g_AIPathMovementRouteFailTime[MAXPLAYERS + 1];
float g_AIPathMovementLastGroundTime[MAXPLAYERS + 1];
float g_AIPathMovementLandingTime[MAXPLAYERS + 1];
float g_AIPathMovementLastArc[MAXPLAYERS + 1];
bool g_AIPathMovementJumpRequested[MAXPLAYERS + 1];
bool g_AIPathMovementJumpConfirmed[MAXPLAYERS + 1];
float g_AIPathMovementLastStrafeYaw[MAXPLAYERS + 1];
float g_AIPathMovementLastAirTime[MAXPLAYERS + 1];
float g_AIPathMovementLastCourse[MAXPLAYERS + 1][3];
ConVar g_AIPathMovementGravityCvar;
ConVar g_AIPathMovementAirAccel;

// 只把真实落地后的紧接一跳算作续跳。首跳比例限制空中增速，梯顶过渡和引擎拒跳不续链。
stock void AIPathMovement_ResetHopChain(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    g_AIPathMovementLastGroundTime[client] = 0.0;
    g_AIPathMovementLastArc[client] = 0.0;
    g_AIPathMovementLandingTime[client] = 0.0;
    g_AIPathMovementJumpRequested[client] = false;
    g_AIPathMovementJumpConfirmed[client] = false;
    g_AIPathMovementLastStrafeYaw[client] = 0.0;
    g_AIPathMovementLastAirTime[client] = 0.0;
    g_AIPathMovementLastCourse[client][0] = 0.0;
    g_AIPathMovementLastCourse[client][1] = 0.0;
    g_AIPathMovementLastCourse[client][2] = 0.0;
}

stock void AIPathMovement_OnPlayerJump(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    if (g_AIPathMovementJumpRequested[client])
        g_AIPathMovementJumpConfirmed[client] = true;
}

stock void AIPathMovement_MarkHopStart(int client, float arc = 0.0)
{
    if (client < 1 || client > MaxClients)
        return;

    // 同一次落地不能使用两次。只有主动按跳且真正离地才可续跳。
    g_AIPathMovementLandingTime[client] = 0.0;
    g_AIPathMovementLastArc[client] = arc > 0.0 ? 1.0 : (arc < 0.0 ? -1.0 : 0.0);
    g_AIPathMovementJumpRequested[client] = true;
    g_AIPathMovementJumpConfirmed[client] = false;
}

stock void AIPathMovement_NotifyGrounded(int client, bool onLadder = false)
{
    if (client < 1 || client > MaxClients)
        return;

    float now = GetGameTime();
    float lastGround = g_AIPathMovementLastGroundTime[client];
    bool requested = g_AIPathMovementJumpRequested[client];
    bool confirmed = g_AIPathMovementJumpConfirmed[client];
    g_AIPathMovementLastGroundTime[client] = now;
    g_AIPathMovementJumpRequested[client] = false;
    g_AIPathMovementJumpConfirmed[client] = false;

    if (onLadder)
    {
        g_AIPathMovementLandingTime[client] = 0.0;
        return;
    }

    if (g_AIPathMovementLandingTime[client] > now)
        g_AIPathMovementLandingTime[client] = 0.0;

    // 自然下落、上梯、引擎拒跳和换图回卷都不续链。
    // 已由 player_jump 确认起跳时允许更短的上坡/台阶滞空续链；未挂事件时退回常规滞空下限。
    float minAirTime = confirmed ? AI_PATH_MOVEMENT_MIN_CONFIRMED_AIR_TIME : AI_PATH_MOVEMENT_MIN_HOP_AIR_TIME;
    if ((requested || confirmed) && lastGround > 0.0 && now >= lastGround && now - lastGround >= minAirTime)
    {
        g_AIPathMovementLandingTime[client] = now;
        return;
    }

    // 同一次落地仍在续跳窗内且未被 MarkHopStart 消费时保留，超窗后自动失效。
    if (g_AIPathMovementLandingTime[client] > 0.0 &&
        now - g_AIPathMovementLandingTime[client] > AI_PATH_MOVEMENT_LANDING_WINDOW)
    {
        g_AIPathMovementLandingTime[client] = 0.0;
    }
}

stock bool AIPathMovement_IsLandingHop(int client)
{
    if (client < 1 || client > MaxClients)
        return false;

    float landing = g_AIPathMovementLandingTime[client];
    float now = GetGameTime();
    if (landing <= 0.0)
        return false;
    if (landing > now)
    {
        g_AIPathMovementLandingTime[client] = 0.0;
        return false;
    }
    return now - landing <= AI_PATH_MOVEMENT_LANDING_WINDOW;
}

// 旧推力参数只限制本跳可通过侧移积累的速度，不给实体加速。
stock float AIPathMovement_GetStrafeAllowance(int client, float impulse, float firstHopRatio = 0.0)
{
    if (impulse <= 0.0)
        return 0.0;
    if (AIPathMovement_IsLandingHop(client))
        return impulse;
    if (firstHopRatio <= 0.0)
        return 0.0;
    if (firstHopRatio > 1.0)
        firstHopRatio = 1.0;
    return impulse * firstHopRatio;
}

/**
* 起跳路线安全检查的失败节流。
* 地形导致的检查失败（撞墙/断层/落点危险）在极短时间内不会自行消失，
* 每帧重试只会重复烧掉相同的 hull/ray trace。失败后在冷却时间内跳过重试，
* 即可把受阻状态下的射线开销压到 1/N，而重试延迟最多 AI_PATH_MOVEMENT_ROUTE_FAIL_RETRY 秒。
*/
stock void AIPathMovement_MarkRouteCheckFailure(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    g_AIPathMovementRouteFailTime[client] = GetGameTime();
}

stock bool AIPathMovement_IsRouteCheckThrottled(int client, float cooldown = AI_PATH_MOVEMENT_ROUTE_FAIL_RETRY)
{
    if (client < 1 || client > MaxClients)
        return false;

    float now = GetGameTime();
    float failTime = g_AIPathMovementRouteFailTime[client];
    // 换图后 GameTime 回卷，旧时间戳会比当前时间大，直接清掉避免长时间误节流
    if (failTime > now)
    {
        g_AIPathMovementRouteFailTime[client] = 0.0;
        return false;
    }
    return now - failTime < cooldown;
}

stock void AIPathMovement_Reset(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    g_AIPathMovementState[client].Reset();
}

stock float AIPathMovement_NormalizeYaw(float yaw)
{
    while (yaw > 180.0)
        yaw -= 360.0;
    while (yaw < -180.0)
        yaw += 360.0;
    return yaw;
}

// 空中或引擎旧按键残留 IN_JUMP 时主动松开，防止 m_nOldButtons 吞掉 1-tick 续跳。
stock bool AIPathMovement_ClearStaleJump(int client, int &buttons)
{
    if (client < 1 || client > MaxClients)
        return false;

    if ((buttons & IN_JUMP) && (GetEntProp(client, Prop_Data, "m_nOldButtons") & IN_JUMP))
    {
        buttons &= ~IN_JUMP;
        return true;
    }
    return false;
}

// 不再因超过 maxSpeed 拒跳（强迫落地会触发 WalkMove 速度硬钳归零）；超速后允许起跳并在空中等速控速。
// 非续跳首跳等到地面助跑达到 >= 0.97×m_flMaxspeed 再起跳，以 7-9 帧地面加速换取整条连跳链更高的初速起点；
// 续跳保持 0.70×m_flMaxspeed 防止轻擦墙断链。
stock bool AIPathMovement_CanHop(int client, float speed, float maxSpeed)
{
    float minRatio = AIPathMovement_IsLandingHop(client) ? 0.70 : 0.97;
    float minSpeed = minRatio * GetEntPropFloat(client, Prop_Send, "m_flMaxspeed");
    if (maxSpeed > 0.0 && minSpeed > maxSpeed)
        minSpeed = maxSpeed;
    return speed >= minSpeed &&
        !(GetClientButtons(client) & IN_JUMP) &&
        !(GetEntProp(client, Prop_Data, "m_nOldButtons") & IN_JUMP) &&
        GetEntityMoveType(client) == MOVETYPE_WALK &&
        GetEntProp(client, Prop_Data, "m_nWaterLevel") <= 1 && !L4D_IsPlayerStaggering(client);
}

stock int AIPathMovement_GetDifficultyLevel()
{
    // 难度插件可能晚于本插件加载，找到后缓存句柄，避免每跳都按名字查找。
    static ConVar current, enabled;
    if (current == null)
        current = FindConVar("ah_ai_dynamic_current_level");
    if (enabled == null)
        enabled = FindConVar("ah_ai_dynamic_enable");
    if (current == null || enabled == null || !enabled.BoolValue ||
        !LibraryExists("annehappy_dynamic_ai_difficulty"))
        return 0;

    int level = current.IntValue;
    if (level <= 0)
        return 0;
    if (level <= 2)
        return 2;
    if (level == 3)
        return 3;
    if (level <= 5)
        return 4;
    return 6;
}

// 每跳只抽一次。读已经生效的难度（2=普通，3=困难，4=专家，6=音理），未定档时按普通处理。
stock int AIPathMovement_HopTurns()
{
    int level = AIPathMovement_GetDifficultyLevel();
    if (level >= 6)
        return GetRandomInt(7, 8);
    if (level == 4)
        return GetRandomInt(5, 6);
    if (level == 3)
        return GetRandomInt(2, 3);
    return GetRandomInt(1, 2);
}

// 人类拟真视角转向速度上限（deg/s）：按 普通(L2)/困难(L3)/专家(L4)/音理(L6) 动态难度平滑分级，杜绝瞬转甩头。
stock float AIPathMovement_GetYawRate()
{
    int level = AIPathMovement_GetDifficultyLevel();
    if (level >= 6)
        return 1140.0;
    if (level == 4)
        return 1020.0;
    if (level == 3)
        return 620.0;
    if (level == 2)
        return 380.0;
    // 未启用动态难度插件（level == 0）时使用专家+ 默认转角速度上限。
    return 900.0;
}

// 真实空中按键加速获取效率（相对黄金投影 30 - push 的鼠标领跑精准度）：
// 全档位 100% 不断链、零空滑发呆，仅靠自然偏离最优投影与拟真转角速度拉出 普通/困难/专家/音理 清晰梯度。
stock float AIPathMovement_GetAirGainScale()
{
    int level = AIPathMovement_GetDifficultyLevel();
    if (level >= 6)
        return 1.00;
    if (level == 4)
        return 0.90;
    if (level == 3)
        return 0.72;
    if (level == 2)
        return 0.48;
    // 未启用动态难度插件（level == 0）时使用专家默认效率。
    return 0.90;
}

// 无视野起跳夹角校验：已有有效速度时优先比对速度/航线朝向，避免受眼角瞬时抖动自噬。
stock bool AIPathMovement_IsNoVisionAngleAllowed(int client, const float reference[3], const float candidate[3], float noVisionMaxAngle)
{
    if (noVisionMaxAngle <= 0.0)
        return true;
    if (AIPathMovement_GetHorizontalSpeed(reference) >= 45.0)
        return AIPathMovement_VectorAngle(reference, candidate, true) <= noVisionMaxAngle;

    float eye[3], eyeDir[3];
    GetClientEyeAngles(client, eye);
    GetAngleVectors(eye, eyeDir, NULL_VECTOR, NULL_VECTOR);
    return AIPathMovement_VectorAngle(eyeDir, candidate, true) <= noVisionMaxAngle;
}

// 先定落点再定方向。高速时缩小偏角，换边不会叠加横向推力。
stock bool AIPathMovement_PlanArc(int client, const float start[3], const float axis[3], float distance,
    float speed, float angle, float side, float launch[3])
{
    bool continuing = AIPathMovement_IsLandingHop(client) && g_AIPathMovementLastArc[client] != 0.0;
    float reach = speed * AIPathMovement_GetJumpAirTime(56.0);
    if (angle <= 0.0 || distance < reach + 80.0 ||
        AIPathMovement_VectorAngle(g_AIPathMovementState[client].course, axis) > (continuing ? 35.0 : 20.0))
        return false;

    // 狭窄路段不向外摆。额外检查落点之后一步，留出收回横速的空间。
    float from[3], to[3];
    from = start;
    from[2] += 44.0;
    to[0] = from[0] + axis[0] * (reach + 48.0);
    to[1] = from[1] + axis[1] * (reach + 48.0);
    to[2] = from[2] + (g_AIPathMovementState[client].goal[2] - start[2]) * (reach + 48.0) / distance;
    TR_TraceHullFilter(from, to, {-60.0, -60.0, -18.0}, {60.0, 60.0, 70.0},
        MASK_PLAYERSOLID, AIPathMovement_TraceFilter, client);
    if (TR_StartSolid() || TR_DidHit())
        return false;
    if (side == 0.0)
        side = continuing ? -g_AIPathMovementLastArc[client] : (GetRandomInt(0, 1) == 0 ? -1.0 : 1.0);

    float width = (continuing ? 44.0 : 32.0) * g_AIPathMovementState[client].sync;
    float sine = Sine(DegToRad(angle));
    if (sine * reach > width)
        sine = width / reach;
    sine *= side;
    float cosine = SquareRoot(1.0 - sine * sine);
    launch[0] = speed * (axis[0] * cosine - axis[1] * sine);
    launch[1] = speed * (axis[1] * cosine + axis[0] * sine);
    if (!AIPathMovement_IsSlopeJumpSafe(client, start, launch, 56.0, sine))
        return false;

    g_AIPathMovementState[client].arcOrigin = start;
    g_AIPathMovementState[client].arcAxis = axis;
    g_AIPathMovementState[client].arcOffset = sine * reach;
    return true;
}

// 不增速时一跳只能转过有限角度，飞不到完整的目标方向。按实际够得到的偏转验算落点。
stock bool AIPathMovement_IsCoastTurnSafe(int client, const float start[3], const float velocity[3], const float axis[3], float turn)
{
    float angle = turn < AI_PATH_MOVEMENT_COAST_TURN_DEG ? turn : AI_PATH_MOVEMENT_COAST_TURN_DEG;
    if (velocity[0] * axis[1] - velocity[1] * axis[0] < 0.0)
        angle = -angle;
    float c = Cosine(DegToRad(angle)), s = Sine(DegToRad(angle));
    float turned[3];
    turned[0] = velocity[0] * c - velocity[1] * s;
    turned[1] = velocity[0] * s + velocity[1] * c;
    turned[2] = velocity[2];
    return AIPathMovement_IsSlopeJumpSafe(client, start, turned, 56.0);
}

// 起跳沿用实体惯性。额外验算的是空中侧移可能到达的路线，结果仅供按键控制使用。
stock void AIPathMovement_BeginPathHop(int client, const float goal[3], float speed, float maxSpeed, float allowance,
    float arcAngle = 20.0, float arcSide = 0.0, float noVisionMaxAngle = 0.0, float maxTurn = 60.0)
{
    float start[3], axis[3], launch[3], initialVel[3];
    GetClientAbsOrigin(client, start);
    MakeVectorFromPoints(start, goal, axis);
    axis[2] = 0.0;
    float distance = NormalizeVector(axis, axis);
    GetEntPropVector(client, Prop_Data, "m_vecVelocity", launch);
    initialVel = launch;
    g_AIPathMovementState[client].active = true;
    g_AIPathMovementState[client].goal = goal;
    g_AIPathMovementState[client].course = launch;
    g_AIPathMovementState[client].arcOffset = 0.0;
    g_AIPathMovementState[client].strafe = allowance;
    g_AIPathMovementState[client].side = 0.0;
    int turns = AIPathMovement_HopTurns();
    int level = AIPathMovement_GetDifficultyLevel();
    g_AIPathMovementState[client].turnsLeft = turns;
    g_AIPathMovementState[client].sideInterval = turns < 3 ? 0.19 : 0.62 / float(turns);
    float sync;
    if (turns >= 7 || level >= 6)
        sync = 1.0;
    else if (turns >= 5 || level == 4)
        sync = 0.90;
    else
        sync = 0.60 + 0.055 * float(turns);
    g_AIPathMovementState[client].sync = sync;
    g_AIPathMovementState[client].sideUntil = 0.0;
    g_AIPathMovementState[client].lastCorrectionTime = GetEngineTime();
    g_AIPathMovementState[client].yawRate = AIPathMovement_GetYawRate();

    int flags = GetEntityFlags(client);
    float currentMax = GetEntPropFloat(client, Prop_Send, "m_flMaxspeed");
    if ((flags & FL_ONGROUND) && !(flags & FL_DUCKING) && currentMax > 0.0)
        g_AIPathMovementState[client].standingSpeed = currentMax;

    float ceiling = speed + allowance;
    if (maxSpeed > 0.0)
    {
        if (speed >= maxSpeed)
            ceiling = maxSpeed;
        else if (ceiling > maxSpeed)
            ceiling = maxSpeed;
    }
    g_AIPathMovementState[client].maxSpeed = ceiling;
    // 按每帧水平速度平方最多增加 30² 估算落点外沿；超速巡航时按实际当前速度验算落点安全。
    float possible = SquareRoot(speed * speed + 900.0 * AIPathMovement_GetJumpAirTime(56.0) / GetTickInterval());
    float reachSpeed = possible < ceiling ? possible : ceiling;
    if (reachSpeed < speed)
        reachSpeed = speed;
    bool safe = false;
    bool planned = speed > 1.0 && distance > 1.0 && (allowance > 0.0 || (maxSpeed > 0.0 && speed >= maxSpeed));
    float turn = AIPathMovement_VectorAngle(initialVel, axis, true);
    if (planned && turn <= maxTurn)
    {
        safe = AIPathMovement_PlanArc(client, start, axis, distance, reachSpeed, arcAngle, arcSide, launch);
        if (!safe)
        {
            launch[0] = axis[0] * reachSpeed;
            launch[1] = axis[1] * reachSpeed;
            safe = AIPathMovement_IsSlopeJumpSafe(client, start, launch, 56.0);
        }
        if (safe && noVisionMaxAngle > 0.0)
        {
            float nvRef[3];
            if (AIPathMovement_IsLandingHop(client))
                nvRef = initialVel;
            safe = AIPathMovement_IsNoVisionAngleAllowed(client, nvRef, launch, noVisionMaxAngle);
        }
    }
    if (safe)
    {
        g_AIPathMovementState[client].holdCourse = false;
        g_AIPathMovementState[client].course = launch;
    }
    else
    {
        g_AIPathMovementState[client].arcOffset = 0.0;
        g_AIPathMovementState[client].strafe = 0.0;
        // 调用方只验过当前惯性的路线。目标一侧也安全才允许空中慢慢转过去，否则整跳保持惯性。
        g_AIPathMovementState[client].holdCourse = turn > 1.0
            ? !AIPathMovement_IsCoastTurnSafe(client, start, initialVel, axis, turn) : planned;
    }
    g_AIPathMovementLastCourse[client] = g_AIPathMovementState[client].course;
    AIPathMovement_MarkHopStart(client, g_AIPathMovementState[client].arcOffset);
}

// 严格 PC 键鼠 8 方向离散输入：各轴仅输出 -450 / 0 / +450，与 WASD 按键位完全对应。
stock void AIPathMovement_SetInput(int &buttons, float move[3], float ahead, float right)
{
    buttons &= ~(IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
    float absAhead = FloatAbs(ahead);
    float absRight = FloatAbs(right);
    if (absAhead < 0.01 && absRight < 0.01)
    {
        move[0] = 0.0;
        move[1] = 0.0;
        return;
    }

    if (absAhead >= absRight * AI_PATH_MOVEMENT_SECTOR_TAN)
    {
        move[0] = ahead > 0.0 ? AI_PATH_MOVEMENT_KEY_SPEED : -AI_PATH_MOVEMENT_KEY_SPEED;
        buttons |= ahead > 0.0 ? IN_FORWARD : IN_BACK;
    }
    else
    {
        move[0] = 0.0;
    }

    if (absRight >= absAhead * AI_PATH_MOVEMENT_SECTOR_TAN)
    {
        move[1] = right > 0.0 ? AI_PATH_MOVEMENT_KEY_SPEED : -AI_PATH_MOVEMENT_KEY_SPEED;
        buttons |= right > 0.0 ? IN_MOVERIGHT : IN_MOVELEFT;
    }
    else
    {
        move[1] = 0.0;
    }
}

// Source 的右向量在 yaw=0 时指向 -Y。
stock void AIPathMovement_MoveInput(int &buttons, float move[3], const float angles[3], const float direction[3])
{
    float yaw = DegToRad(angles[1]);
    float x = Cosine(yaw), y = Sine(yaw);
    AIPathMovement_SetInput(buttons, move, direction[0] * x + direction[1] * y, direction[0] * y - direction[1] * x);
}

// 将地面移动指令规范化并拉满为 PC 键鼠离散 ±450，消除 NextBot 默认 230 对 Charger(250)/Jockey(275) 跑速的截断。
stock bool AIPathMovement_BoostGroundMove(int &buttons, float move[3])
{
    float ahead = 0.0;
    float right = 0.0;
    if ((buttons & IN_FORWARD) || move[0] > 1.0)
        ahead += 1.0;
    if ((buttons & IN_BACK) || move[0] < -1.0)
        ahead -= 1.0;
    if ((buttons & IN_MOVERIGHT) || move[1] > 1.0)
        right += 1.0;
    if ((buttons & IN_MOVELEFT) || move[1] < -1.0)
        right -= 1.0;
    if (ahead == 0.0 && right == 0.0)
        return false;

    if (FloatAbs(move[0]) > 1.0 || FloatAbs(move[1]) > 1.0)
    {
        ahead = move[0];
        right = move[1];
    }
    int prevButtons = buttons;
    float prev0 = move[0];
    float prev1 = move[1];
    AIPathMovement_SetInput(buttons, move, ahead, right);
    return prevButtons != buttons || FloatAbs(move[0] - prev0) > 0.5 || FloatAbs(move[1] - prev1) > 0.5;
}

// 只按纯 A/D（move[0]=0, move[1]=±450）。侧移键的世界方向与视角垂直，按人类拟真转角速度平滑逼近最优侧移 yaw。
// NextBotPlayer 每帧在 OnPlayerRunCmd 前调用 PlayerBody::Upkeep()->SnapEyeAngles() 将 pl.fixangle 置为 FIXANGLE_ABSOLUTE，
// 导致 CPlayerMove::RunCommand 跳过 pl.v_angle = ucmd->viewangles；同步写入 Prop_Data "v_angle" 驱动服务端 EyeAngles、
// 网络广播的 m_angEyeAngles 与骨骼动画 m_PlayerAnimState 随空中侧移真实左右甩头，不调用 TeleportEntity 干扰物理或 IK。
stock void AIPathMovement_AirInput(int client, int &buttons, float move[3], float angles[3],
    const float velocity[3], float turn = 0.0, float budget = 0.0, bool fullSync = false)
{
    buttons &= ~IN_JUMP;
    if (buttons & (IN_ATTACK | IN_ATTACK2))
        return;
    buttons &= ~(IN_LEFT | IN_RIGHT);
    AIPathMovement_SetInput(buttons, move, 0.0, 0.0);
    float speed = AIPathMovement_GetHorizontalSpeed(velocity);
    float course[3];
    course = g_AIPathMovementState[client].course;
    if (speed < 45.0 || !AIPathMovement_NormalizeHorizontal(course) ||
        velocity[0] * course[0] + velocity[1] * course[1] <= 0.0)
        return;

    float cross = velocity[0] * course[1] - velocity[1] * course[0];
    float target = g_AIPathMovementState[client].arcOffset;
    float sync = g_AIPathMovementState[client].sync;
    if (sync <= 0.0)
        sync = 1.0;
    bool recovering = velocity[2] <= -150.0;
    if (target != 0.0)
    {
        float axis[3], pos[3], travel[3];
        axis = g_AIPathMovementState[client].arcAxis;
        if (GetVectorDotProduct(axis, course) < 0.866 || g_AIPathMovementState[client].strafe <= 0.0)
            target = g_AIPathMovementState[client].arcOffset = 0.0;
        else
        {
            GetClientAbsOrigin(client, pos);
            MakeVectorFromPoints(g_AIPathMovementState[client].arcOrigin, pos, travel);
            float offset = axis[0] * travel[1] - axis[1] * travel[0];
            float lateral = axis[0] * velocity[1] - axis[1] * velocity[0];
            // 下降末段将目标横向速度收归零，同时保持连续窄带纯 A/D 吃满落前满速窗。
            float desired = 0.0;
            if (!recovering)
            {
                float remaining = (velocity[2] + 245.0) / AIPathMovement_GetGravity() - 0.06;
                if (remaining < 0.08) remaining = 0.08;
                desired = (target - offset) / remaining;
                float bound = speed * 0.32 * sync;
                if (desired > bound) desired = bound;
                if (desired < -bound) desired = -bound;
            }
            cross = desired - lateral;
        }
    }

    if (g_AIPathMovementAirAccel == null)
        g_AIPathMovementAirAccel = FindConVar("sv_airaccelerate");
    float accel = g_AIPathMovementAirAccel == null ? 10.0 : g_AIPathMovementAirAccel.FloatValue;
    float dt = GetTickInterval();
    float wishSpeed = GetEntPropFloat(client, Prop_Send, "m_flMaxspeed");
    int flags = GetEntityFlags(client);
    // 全职业统一启用 1 帧蹲起延迟补偿：自动蹲起切换的下一帧 m_flMaxspeed 滞后更新，按真实站立跑速求解最优角。
    static ConVar crouchSpeed;
    if (crouchSpeed == null)
        crouchSpeed = FindConVar("z_crouch_speed");
    if ((flags & FL_ONGROUND) && !(flags & FL_DUCKING) && !(buttons & IN_DUCK) && wishSpeed > 0.0)
        g_AIPathMovementState[client].standingSpeed = wishSpeed;
    if (crouchSpeed != null)
    {
        float crouchVal = crouchSpeed.FloatValue;
        if ((flags & FL_DUCKING) || (buttons & IN_DUCK))
            wishSpeed = crouchVal;
        else if (FloatAbs(wishSpeed - crouchVal) < 0.5 && g_AIPathMovementState[client].standingSpeed > wishSpeed)
            wishSpeed = g_AIPathMovementState[client].standingSpeed;
    }

    float push = accel * dt * wishSpeed;
    // 离地上升且垂直速度处于 (0, 140] 时，引擎按 0.25x 摩擦折减空中加速；地面起跳帧不折减。
    if (!(flags & FL_ONGROUND) && velocity[2] > 0.0 && velocity[2] <= 140.0)
        push *= 0.25;
    if (push <= 0.0)
        return;
    if (push > 30.0)
        push = 30.0;

    float limit = g_AIPathMovementState[client].maxSpeed;
    // 按当前难度真实空中加速获取效率计算目标投影与单帧速度平方增量；达到软顶后改走等速弧线转弯 (-0.5*push)。
    float gainScale = AIPathMovement_GetAirGainScale();
    float gainProj = (30.0 - push) * gainScale;
    float reserve = push * (2.0 * gainProj + push);
    bool gain = g_AIPathMovementState[client].strafe > 0.0 &&
        (limit <= 0.0 || speed * speed + reserve < limit * limit);
    float now = GetGameTime();
    float previous = g_AIPathMovementState[client].side;
    float side = cross < 0.0 ? -1.0 : 1.0;
    int turns = g_AIPathMovementState[client].turnsLeft;
    // 6 职业统一连续窄带纯 A/D 闭环；仅当路线安全校验显式清空 turnsLeft 时退出 weave 收敛。
    bool weave = gain && turns > 0;
    float swingRatio = target == 0.0 ? (fullSync ? 0.10 : 0.11) : 0.17;
    float swing = speed * swingRatio * sync;
    // 下降末段收窄摆幅以收回横速：中段保留平滑换边节奏，临落地将横速收敛在半步至一步内。
    if (weave && recovering)
        swing = push * (velocity[2] < -190.0 ? 0.70 : 1.9);
    if (weave && previous != 0.0 && now < g_AIPathMovementState[client].sideUntil &&
        (budget <= 0.0 || budget - previous * turn > 8.0))
    {
        if (FloatAbs(cross) < swing)
            side = previous;
    }
    float room = budget - side * turn;
    float lastAir = g_AIPathMovementLastAirTime[client];
    bool hasContinuousYaw = lastAir > 0.0 && now >= lastAir &&
        ((g_AIPathMovementState[client].active && now - lastAir <= AI_PATH_MOVEMENT_LANDING_WINDOW) ||
         now - lastAir <= dt * 2.5);
    // 非加速保线阶段若误差不足一次侧移的一半则自然滑行，同时维持连贯侧移视角避免恢复时跳变。
    if ((!weave && FloatAbs(cross) < 1.0 + push * 0.55) ||
        (budget > 0.0 && (room <= 0.0 || (room < 90.0 && speed * Sine(DegToRad(room)) < 30.0))))
    {
        if (hasContinuousYaw)
        {
            angles[1] = g_AIPathMovementLastStrafeYaw[client];
            SetEntPropVector(client, Prop_Data, "v_angle", angles);
            g_AIPathMovementLastAirTime[client] = now;
        }
        return;
    }

    // 同步最新已验证航线到跨 Reset 连跳状态；若调用方写入的是单位向量则按当前速率放大保留，确保落地无视野校验不退回眼角。
    g_AIPathMovementLastCourse[client][0] = course[0] * speed;
    g_AIPathMovementLastCourse[client][1] = course[1] * speed;
    g_AIPathMovementLastCourse[client][2] = 0.0;

    float projection = gain ? gainProj : (-0.5 * push);
    float ratio = projection / speed;
    if (ratio > 0.999)
        ratio = 0.999;
    else if (ratio < -0.999)
        ratio = -0.999;
    float velYaw = RadToDeg(ArcTangent2(velocity[1], velocity[0]));
    float targetYaw = AIPathMovement_NormalizeYaw(velYaw - side * RadToDeg(ArcSine(ratio)));

    float curYaw = hasContinuousYaw ? g_AIPathMovementLastStrafeYaw[client] : angles[1];
    curYaw = AIPathMovement_NormalizeYaw(curYaw);

    float yawRate = g_AIPathMovementState[client].yawRate;
    if (yawRate <= 0.0)
        yawRate = AIPathMovement_GetYawRate();
    float step = yawRate * dt;
    float delta = AIPathMovement_NormalizeYaw(targetYaw - curYaw);
    float clamped = delta > step ? step : (delta < -step ? -step : delta);
    float newYaw = AIPathMovement_NormalizeYaw(curYaw + clamped);
    angles[1] = newYaw;
    SetEntPropVector(client, Prop_Data, "v_angle", angles);
    g_AIPathMovementLastStrafeYaw[client] = newYaw;
    g_AIPathMovementLastAirTime[client] = now;

    // 取消 |delta|>60° 整跳死锁：大偏角期间保持平滑转向不按刹车键；
    // 强制校验前半球（Cosine(yawDiffRad) > 0），杜绝后半球逼近 180° 时因 sin 对称引发的反侧推偏。
    float yawDiffRad = DegToRad(AIPathMovement_NormalizeYaw(velYaw - newYaw));
    float actualProj = side * speed * Sine(yawDiffRad);
    bool frontHemisphere = Cosine(yawDiffRad) > 0.0;
    bool shouldPress = frontHemisphere && (gain
        ? (actualProj < 29.95 && actualProj > -0.45 * push)
        : (actualProj < 29.5 && FloatAbs(actualProj - projection) <= push * 0.65));
    if (!shouldPress)
        return;

    if (side != previous)
    {
        g_AIPathMovementState[client].side = side;
        g_AIPathMovementState[client].sideUntil = now +
            g_AIPathMovementState[client].sideInterval * (previous == 0.0 ? 0.5 : 1.0);
    }
    AIPathMovement_SetInput(buttons, move, 0.0, -side);
}

// AirInput 会把真实视角带到飞行方向，此时按视野角度判断可见会漏掉侧面的目标。
// 返回 L4D2_IsVisibleToPlayer 第 3 参：视角刚被侧移带开时只查遮挡，其余时候保持原生视野判定。
stock int AIPathMovement_GetSightModifiers(int client)
{
    if (client < 1 || client > MaxClients)
        return 0;

    float lastAir = g_AIPathMovementLastAirTime[client];
    float now = GetGameTime();
    return lastAir > 0.0 && now >= lastAir && now - lastAir <= AI_PATH_MOVEMENT_VIEW_SWING_GRACE
        ? AI_PATH_MOVEMENT_VIS_DISREGARD_FOV : 0;
}

// m_hasVisibleThreats 为假时的补充判定：仅在视角刚被侧移带开时，按遮挡确认目标是否仍可见。
stock bool AIPathMovement_HasHopSight(int client, int target)
{
    if (AIPathMovement_GetSightModifiers(client) == 0 || target < 1 || target > MaxClients ||
        !IsClientInGame(target) || !IsPlayerAlive(target))
        return false;

    static int cachedTarget[MAXPLAYERS + 1];
    static float cachedTime[MAXPLAYERS + 1];
    static bool cachedResult[MAXPLAYERS + 1];
    float now = GetGameTime();
    int userId = GetClientUserId(target);
    if (cachedTarget[client] == userId && now >= cachedTime[client] &&
        now - cachedTime[client] < AI_PATH_MOVEMENT_HOP_SIGHT_TTL)
        return cachedResult[client];

    float eye[3];
    GetClientEyePosition(target, eye);
    cachedTarget[client] = userId;
    cachedTime[client] = now;
    cachedResult[client] = L4D2_IsVisibleToPlayer(client, GetClientTeam(client), AI_PATH_MOVEMENT_VIS_DISREGARD_FOV, 0, eye);
    return cachedResult[client];
}

stock void AIPathMovement_UpdateGoal(int client, const float goal[3])
{
    if (client < 1 || client > MaxClients || !g_AIPathMovementState[client].active)
        return;

    g_AIPathMovementState[client].goal = goal;
    if (g_AIPathMovementState[client].arcOffset != 0.0)
    {
        float path[3];
        MakeVectorFromPoints(g_AIPathMovementState[client].arcOrigin, goal, path);
        // 距离很近的导航点会因为分流偏移落在侧面，仍由实际航向变化决定是否收弧。
        if (AIPathMovement_GetHorizontalSpeed(path) >= 100.0 &&
            AIPathMovement_VectorAngle(g_AIPathMovementState[client].arcAxis, path) > 30.0)
            g_AIPathMovementState[client].arcOffset = 0.0;
    }
}

stock bool AIPathMovement_IsPathHopActive(int client)
{
    return client >= 1 && client <= MaxClients && g_AIPathMovementState[client].active;
}

stock float AIPathMovement_GetHorizontalSpeed(const float velocity[3])
{
    return SquareRoot(velocity[0] * velocity[0] + velocity[1] * velocity[1]);
}

/**
* 只保留水平分量并归一化。水平分量为零时（目标正上/正下方、视角俯仰 ±90）
* 归一化会除零，Valve 的 VectorNormalize 退化成 (0,0,1)，等于把特感直接推上天。
* 这种情况输出零向量并返回 false，由调用方跳过本次推力。
*/
stock bool AIPathMovement_NormalizeHorizontal(float velocity[3])
{
    velocity[2] = 0.0;
    if (AIPathMovement_GetHorizontalSpeed(velocity) <= 0.0)
    {
        velocity[0] = 0.0;
        velocity[1] = 0.0;
        return false;
    }

    NormalizeVector(velocity, velocity);
    velocity[2] = 0.0;
    return true;
}

stock float AIPathMovement_GetDistance2D(const float first[3], const float second[3])
{
    float dx = first[0] - second[0];
    float dy = first[1] - second[1];
    return SquareRoot(dx * dx + dy * dy);
}

stock float AIPathMovement_GetGravity()
{
    if (g_AIPathMovementGravityCvar == null)
        g_AIPathMovementGravityCvar = FindConVar("sv_gravity");
    float gravity = g_AIPathMovementGravityCvar == null ? 800.0 : g_AIPathMovementGravityCvar.FloatValue;
    return gravity > 0.0 ? gravity : 800.0;
}

stock float AIPathMovement_GetJumpAirTime(float jumpHeight = 56.0)
{
    float gravity = AIPathMovement_GetGravity();
    if (jumpHeight <= 0.0)
        jumpHeight = 56.0;

    return SquareRoot((2.0 * jumpHeight) / gravity) * 2.0;
}

stock float AIPathMovement_VectorAngle(const float first[3], const float second[3], bool ignoreZ = true)
{
    float firstCopy[3], secondCopy[3];
    firstCopy = first;
    secondCopy = second;
    if (ignoreZ)
    {
        firstCopy[2] = 0.0;
        secondCopy[2] = 0.0;
    }

    if (NormalizeVector(firstCopy, firstCopy) <= 0.0 || NormalizeVector(secondCopy, secondCopy) <= 0.0)
        return 0.0;

    float dot = GetVectorDotProduct(firstCopy, secondCopy);
    if (dot > 1.0)
        dot = 1.0;
    else if (dot < -1.0)
        dot = -1.0;
    return RadToDeg(ArcCosine(dot));
}

stock bool AIPathMovement_TraceFilter(int entity, int contentsMask, any client)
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

    if (strcmp(className, "func_breakable", false) == 0 && HasEntProp(entity, Prop_Data, "m_nSolidType") &&
        GetEntProp(entity, Prop_Data, "m_nSolidType") == 1)
        return false;
    if (HasEntProp(entity, Prop_Send, "m_fEffects") && (GetEntProp(entity, Prop_Send, "m_fEffects") & 32))
        return false;
    return true;
}

stock bool AIPathMovement_TryFindGround(
    int client,
    const float samplePosition[3],
    float referenceGroundZ,
    bool hasPreviousGround,
    float maxLocalDrop,
    float &groundZ,
    float minNormalZ = AI_PATH_MOVEMENT_MIN_GROUND_NORMAL_Z
)
{
    float traceStart[3], traceEnd[3];
    traceStart[0] = traceEnd[0] = samplePosition[0];
    traceStart[1] = traceEnd[1] = samplePosition[1];
    traceStart[2] = referenceGroundZ + (hasPreviousGround
        ? AI_PATH_MOVEMENT_MAX_LOCAL_STEP_UP + AI_PATH_MOVEMENT_GROUND_TRACE_MARGIN
        : AI_PATH_MOVEMENT_GROUND_TRACE_MARGIN);
    traceEnd[2] = referenceGroundZ - maxLocalDrop;

    Handle trace = TR_TraceRayFilterEx(
        traceStart,
        traceEnd,
        MASK_PLAYERSOLID,
        RayType_EndPoint,
        AIPathMovement_TraceFilter,
        client
    );
    if (!TR_DidHit(trace) || TR_StartSolid(trace))
    {
        delete trace;
        return false;
    }

    float groundPosition[3], groundNormal[3];
    TR_GetEndPosition(groundPosition, trace);
    TR_GetPlaneNormal(trace, groundNormal);
    delete trace;
    if (groundNormal[2] < minNormalZ)
        return false;

    groundZ = groundPosition[2];
    return true;
}

stock bool AIPathMovement_HasPotentialGap(int client, const float start[3], const float end[3], float maxLocalDrop,
    bool slope = false)
{
    if (maxLocalDrop <= 0.0)
        return true;

    float routeDirection[3];
    MakeVectorFromPoints(start, end, routeDirection);
    routeDirection[2] = 0.0;
    float routeDistance = NormalizeVector(routeDirection, routeDirection);
    if (routeDistance <= 0.0)
        return false;

    int sampleCount = RoundToCeil(routeDistance / AI_PATH_MOVEMENT_GROUND_SAMPLE_STEP);
    if (sampleCount < 1)
        sampleCount = 1;

    float previousGroundZ = start[2];
    bool hasPreviousGround = false;
    for (int sampleIndex = 0; sampleIndex <= sampleCount; sampleIndex++)
    {
        float fraction = float(sampleIndex) / float(sampleCount);
        float samplePosition[3];
        samplePosition[0] = start[0] + routeDirection[0] * routeDistance * fraction;
        samplePosition[1] = start[1] + routeDirection[1] * routeDistance * fraction;
        samplePosition[2] = start[2];

        float referenceGroundZ = hasPreviousGround ? previousGroundZ : start[2];
        float currentGroundZ;
        if (!AIPathMovement_TryFindGround(
            client,
            samplePosition,
            referenceGroundZ,
            hasPreviousGround,
            maxLocalDrop,
            currentGroundZ,
            slope ? 0.7 : AI_PATH_MOVEMENT_MIN_GROUND_NORMAL_Z
        ))
            return true;

        if (hasPreviousGround)
        {
            // 坡道模式只收紧可站立法线。单级台阶和路沿沿用平地的上台阶/下落上限，
            // 超出 maxLocalDrop 的断层已在 TryFindGround 失败时拒绝。
            float deltaZ = currentGroundZ - previousGroundZ;
            if (deltaZ > AI_PATH_MOVEMENT_MAX_LOCAL_STEP_UP + 1.0 || deltaZ < -maxLocalDrop - 1.0)
                return true;
        }

        previousGroundZ = currentGroundZ;
        hasPreviousGround = true;
    }
    return false;
}

// 水平扫掠会把上坡当墙，也可能漏掉下坡的后半段。沿引擎起跳弧线检查到首次接地，
// 只有下降时的可站立面、连续地面才算普通坡道，断层继续走独立的高台判断。
stock bool AIPathMovement_IsSlopeJumpSafe(int client, const float start[3], const float velocity[3], float maxLocalDrop, float sine = 0.0)
{
    float gravityScale = GetEntityGravity(client);
    float gravity = AIPathMovement_GetGravity() * (gravityScale == 0.0 ? 1.0 : gravityScale);
    float eye[3];
    GetClientEyePosition(client, eye);
    float lift = eye[2] - start[2] - 44.0;
    if (lift < 0.0) lift = 0.0;
    if (lift > 18.0) lift = 18.0;
    float vz = SquareRoot(1600.0 * (57.0 - lift)) * (1.0 - 0.00019 * GetEntPropFloat(client, Prop_Send, "m_flStamina"));
    if (gravity <= 0.0 || vz <= 0.0 || maxLocalDrop <= 0.0)
        return false;

    float duration = (vz + SquareRoot(vz * vz + 2.0 * gravity * (lift + maxLocalDrop))) / gravity;
    float mins[3], maxs[3];
    GetEntPropVector(client, Prop_Send, "m_vecMins", mins);
    GetEntPropVector(client, Prop_Send, "m_vecMaxs", maxs);
    if (maxs[0] <= mins[0] || maxs[1] <= mins[1] || maxs[2] <= mins[2])
    {
        mins[0] = -16.0;
        mins[1] = -16.0;
        mins[2] = 0.0;
        maxs[0] = 16.0;
        maxs[1] = 16.0;
        maxs[2] = 72.0;
    }
    float stepTime = duration / 6.0;
    // 抛物线在每段弦线上方；抬高 hull 顶部覆盖曲率余量，避免漏掉低顶棚/悬挑物。
    maxs[2] += gravity * stepTime * stepTime / 8.0;
    float from[3], to[3];
    from = start;
    from[2] += 1.0;
    for (int step = 1; step <= 6; step++)
    {
        float t = stepTime * float(step);
        to[0] = start[0] + velocity[0] * t;
        to[1] = start[1] + velocity[1] * t;
        to[2] = start[2] + lift + vz * t - 0.5 * gravity * t * t;
        TR_TraceHullFilter(from, to, mins, maxs,
            MASK_PLAYERSOLID, AIPathMovement_TraceFilter, client);
        if (TR_StartSolid() || TR_AllSolid())
            return false;
        if (TR_DidHit())
        {
            float normal[3], landing[3];
            TR_GetPlaneNormal(INVALID_HANDLE, normal);
            TR_GetEndPosition(landing);
            if (normal[2] < 0.7 || to[2] >= from[2] || start[2] - landing[2] > maxLocalDrop)
                return false;
            if (AIPathMovement_HasPotentialGap(client, start, landing, maxLocalDrop, true))
                return false;
            if (sine != 0.0)
            {
                // 下落时最多提前约 0.22 秒收横速，内侧落脚区也要有地面支撑。
                float innerZ;
                landing[0] += 0.22 * velocity[1] * sine;
                landing[1] -= 0.22 * velocity[0] * sine;
                if (!AIPathMovement_TryFindGround(client, landing, landing[2], true, maxLocalDrop, innerZ, 0.7))
                    return false;
            }
            return true;
        }
        from = to;
    }
    return false;
}

stock bool AIPathMovement_IsJumpRouteSafe(
    int client,
    const float velocity[3],
    float airTime,
    float maxLocalDrop,
    bool visible,
    float noVisionMaxAngle
)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
        return false;
    if (airTime <= 0.0)
        airTime = AIPathMovement_GetJumpAirTime(maxLocalDrop);

    // 无视野角度拒绝不需要任何 trace，放在最前面可让被拒绝的尝试零射线开销。
    // 连续落地续跳时读取跨 Reset 保留的 g_AIPathMovementLastCourse，避免地面 Reset 清零后退回眼角导致自噬。
    if (!visible && noVisionMaxAngle > 0.0)
    {
        float reference[3];
        if (AIPathMovement_IsLandingHop(client) &&
            AIPathMovement_GetHorizontalSpeed(g_AIPathMovementLastCourse[client]) >= 45.0)
        {
            reference = g_AIPathMovementLastCourse[client];
        }
        if (!AIPathMovement_IsNoVisionAngleAllowed(client, reference, velocity, noVisionMaxAngle))
            return false;
    }

    float start[3], routeEnd[3];
    GetClientAbsOrigin(client, start);
    routeEnd = start;
    routeEnd[0] += velocity[0] * airTime;
    routeEnd[1] += velocity[1] * airTime;

    // 平路保留原生批量检查。坡道在进入两种水平检测之前统一处理。
    float groundZ;
    if (!AIPathMovement_TryFindGround(client, routeEnd, start[2], true, maxLocalDrop, groundZ) ||
        FloatAbs(groundZ - start[2]) > 10.0)
        return AIPathMovement_IsSlopeJumpSafe(client, start, velocity, maxLocalDrop);

#if defined _anne_nextbot_included
    if (GetFeatureStatus(FeatureType_Native, "AnneNextBot_IsJumpRouteSafe") == FeatureStatus_Available &&
        LibraryExists(ANNE_NEXTBOT_LIBRARY) && AnneNextBot_IsActive())
    {
        // 前置已完成无视野夹角校验，不再透传眼角阈值给 C++ 侧重复用眼角拒跳。
        return AnneNextBot_IsJumpRouteSafe(client, velocity, airTime, maxLocalDrop, true, 0.0);
    }
#endif

    float centerStart[3], centerEnd[3];
    centerStart = start;
    centerStart[2] += 36.0;
    centerEnd = routeEnd;
    centerEnd[2] += 36.0;
    Handle trace = TR_TraceHullFilterEx(
        centerStart,
        centerEnd,
        {-16.0, -16.0, -16.0},
        {16.0, 16.0, 16.0},
        MASK_PLAYERSOLID,
        AIPathMovement_TraceFilter,
        client
    );
    bool blocked = TR_StartSolid(trace);
    if (!blocked && TR_DidHit(trace))
    {
        float hitNormal[3], direction[3];
        TR_GetPlaneNormal(trace, hitNormal);
        direction = velocity;
        direction[2] = 0.0;
        NormalizeVector(hitNormal, hitNormal);
        NormalizeVector(direction, direction);
        blocked = AIPathMovement_VectorAngle(hitNormal, direction, true) > 165.0;
    }
    delete trace;
    if (blocked)
        return false;

    return !AIPathMovement_HasPotentialGap(client, start, routeEnd, maxLocalDrop);
}

stock bool AIPathMovement_PrepareAirCorrection(int client, float baseLerp, float responseTime, float &smoothLerp, float &now)
{
    now = GetEngineTime();
    if (client < 1 || client > MaxClients || !g_AIPathMovementState[client].active)
        return false;
    if (now - g_AIPathMovementState[client].lastCorrectionTime < AI_PATH_MOVEMENT_AIR_STEP_INTERVAL)
        return false;
    if (baseLerp <= 0.0)
        return false;
    if (baseLerp > 1.0)
        baseLerp = 1.0;
    if (responseTime < AI_PATH_MOVEMENT_AIR_STEP_INTERVAL)
        responseTime = AI_PATH_MOVEMENT_AIR_STEP_INTERVAL;

    float stepRatio = AI_PATH_MOVEMENT_AIR_STEP_INTERVAL / responseTime;
    smoothLerp = 1.0 - Pow(1.0 - baseLerp, stepRatio);
    return smoothLerp > 0.0;
}

stock void AIPathMovement_BuildAirCorrectionVelocity(
    const float currentVelocity[3],
    const float desiredDirection[3],
    float lerp,
    float finalSpeed,
    float speedLossFactor,
    float outputVelocity[3]
)
{
    float currentDirection[3], desired[3];
    currentDirection = currentVelocity;
    desired = desiredDirection;
    currentDirection[2] = 0.0;
    desired[2] = 0.0;
    NormalizeVector(currentDirection, currentDirection);
    NormalizeVector(desired, desired);

    if (lerp < 0.0)
        lerp = 0.0;
    else if (lerp > 1.0)
        lerp = 1.0;

    outputVelocity[0] = currentDirection[0] + (desired[0] - currentDirection[0]) * lerp;
    outputVelocity[1] = currentDirection[1] + (desired[1] - currentDirection[1]) * lerp;
    outputVelocity[2] = 0.0;
    NormalizeVector(outputVelocity, outputVelocity);

    float actualTurnAngle = AIPathMovement_VectorAngle(currentDirection, outputVelocity, true);
    float speedLoss = speedLossFactor * (actualTurnAngle / 90.0);
    if (speedLoss < 0.0)
        speedLoss = 0.0;
    else if (speedLoss > 0.5)
        speedLoss = 0.5;
    finalSpeed *= 1.0 - speedLoss;

    ScaleVector(outputVelocity, finalSpeed);
    outputVelocity[2] = currentVelocity[2];
}

stock bool AIPathMovement_ComputeAirCorrectionToward(
    int client,
    const float currentVelocity[3],
    const float desiredDirection[3],
    float goalDistance,
    float goalTolerance,
    float minTurnDegree,
    float maxTurnDegree,
    float baseLerp,
    float responseTime,
    float speedLossFactor,
    float outputVelocity[3]
)
{
    if (!AIPathMovement_IsPathHopActive(client) || g_AIPathMovementState[client].holdCourse || goalDistance <= goalTolerance)
        return false;

    if (minTurnDegree < AI_PATH_MOVEMENT_MIN_TURN_DEG)
        minTurnDegree = AI_PATH_MOVEMENT_MIN_TURN_DEG;
    if (maxTurnDegree > AI_PATH_MOVEMENT_MAX_TURN_DEG)
        maxTurnDegree = AI_PATH_MOVEMENT_MAX_TURN_DEG;

    float turnAngle = AIPathMovement_VectorAngle(currentVelocity, desiredDirection, true);
    if (turnAngle < minTurnDegree || turnAngle > maxTurnDegree)
        return false;

    float smoothLerp, now;
    if (!AIPathMovement_PrepareAirCorrection(client, baseLerp, responseTime, smoothLerp, now))
        return false;

    float speed = AIPathMovement_GetHorizontalSpeed(currentVelocity);
    // 小幅摇头围绕上一条航线修正，不能反复把左右摆动当成新的前进方向。
    // 撞偏或急转时改用当前惯性，水平速度和垂直分量始终取实测值。
    float heading[3];
    heading = g_AIPathMovementState[client].course;
    if (AIPathMovement_GetHorizontalSpeed(heading) < 0.01 ||
        AIPathMovement_VectorAngle(currentVelocity, heading, true) > 12.0 ||
        AIPathMovement_VectorAngle(heading, desiredDirection, true) > maxTurnDegree)
        heading = currentVelocity;
    heading[2] = currentVelocity[2];
    AIPathMovement_BuildAirCorrectionVelocity(
        heading,
        desiredDirection,
        smoothLerp,
        speed,
        speedLossFactor,
        outputVelocity
    );
    g_AIPathMovementState[client].lastCorrectionTime = now;
    return true;
}

stock bool AIPathMovement_ComputePathAirCorrection(
    int client,
    const float currentVelocity[3],
    float goalTolerance,
    float minTurnDegree,
    float maxTurnDegree,
    float baseLerp,
    float responseTime,
    float speedLossFactor,
    float outputVelocity[3]
)
{
    if (!AIPathMovement_IsPathHopActive(client))
        return false;

    float position[3], direction[3];
    GetClientAbsOrigin(client, position);
    MakeVectorFromPoints(position, g_AIPathMovementState[client].goal, direction);
    direction[2] = 0.0;
    float goalDistance = AIPathMovement_GetDistance2D(position, g_AIPathMovementState[client].goal);
    return AIPathMovement_ComputeAirCorrectionToward(
        client,
        currentVelocity,
        direction,
        goalDistance,
        goalTolerance,
        minTurnDegree,
        maxTurnDegree,
        baseLerp,
        responseTime,
        speedLossFactor,
        outputVelocity
    );
}

stock bool AIPathMovement_AlignFacing(const float movement[3], float angles[3])
{
    float direction[3];
    direction = movement;
    direction[2] = 0.0;
    if (NormalizeVector(direction, direction) <= 0.0)
        return false;

    GetVectorAngles(direction, angles);
    angles[0] = 0.0;
    angles[2] = 0.0;
    return true;
}
