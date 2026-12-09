#if defined _ai_tank3_combat_included
    #endinput
#endif
#define _ai_tank3_combat_included

// =========================================================================
// 挥拳、通背拳、投石
// =========================================================================

bool Combat_IsClawReady(int tank)
{
    int claw = GetEntPropEnt(tank, Prop_Send, "m_hActiveWeapon");
    if (claw <= 0 || !IsValidEdict(claw) || !HasEntProp(claw, Prop_Send, "m_flNextPrimaryAttack"))
        return false;
    return GetEntPropFloat(claw, Prop_Send, "m_flNextPrimaryAttack") <= GetGameTime();
}

void Combat_PunchLockVision(int tank, const float pos[3], const float targetPos[3])
{
    if (!g_cvPunchLockVision.BoolValue)
        return;

    int claw = GetEntPropEnt(tank, Prop_Send, "m_hActiveWeapon");
    if (claw <= 0 || !IsValidEdict(claw) || !HasEntProp(claw, Prop_Send, "m_flNextPrimaryAttack"))
        return;

    // m_flNextPrimaryAttack 属于 GameTime 时钟域；挥拳刚开始的那一帧把视角对准目标
    float now = GetGameTime();
    float nextAttack = GetEntPropFloat(claw, Prop_Send, "m_flNextPrimaryAttack");
    if (g_Tank[tank].nextAttackTime < now && nextAttack > now)
    {
        float lookAt[3], angles[3];
        MakeVectorFromPoints(pos, targetPos, lookAt);
        GetVectorAngles(lookAt, angles);
        TeleportEntity(tank, NULL_VECTOR, angles, NULL_VECTOR);
    }
    g_Tank[tank].nextAttackTime = nextAttack;
}

bool Combat_LimitThrowDistance(int tank, int &buttons)
{
    if (!(buttons & IN_ATTACK2) || g_Tank[tank].throwing || g_Tank[tank].rockPendingUntil > GetEngineTime())
        return false;

    // 用实际投石候选判断时机，不能拿寻路选出的追人目标距离代替。
    // 可另选范围内的可见目标；没有合适目标就继续追，不额外催促原生 AI 出手。
    if (Combat_SelectNormalRockTarget(tank) > 0)
        return false;

    buttons &= ~IN_ATTACK2;
    return true;
}

void Combat_SweepFist(int claw, const float start[3], const float end[3])
{
    if (g_hSdkTankClawSweepFist == null)
        return;

    float from[3], to[3];
    from = start;
    to = end;
    SDKCall(g_hSdkTankClawSweepFist, claw, from, to);
}

bool Combat_IsBackFistAllowed(int tank)
{
    if (!IsClientOnGround(tank) || GetEntityMoveType(tank) == MOVETYPE_LADDER)
        return false;
    float expire = g_Tank[tank].backFistExpire;
    return expire > 0.0 && GetEngineTime() <= expire;
}

public void L4D_TankClaw_DoSwing_Post(int tank, int claw)
{
    if (!g_cvEnable.BoolValue || !isAiTank(tank) || claw <= 0 || !IsValidEdict(claw))
        return;
    if (GetEntityMoveType(tank) == MOVETYPE_LADDER)
        return;

    // AnneTankHitProp 主动打铁期间明确让权：跳过骑头上挥与通背拳，并毫秒标冷却切回 TankAttack
    if (HitProp_OnClawSwingPost(tank))
        return;

    float tankEye[3];
    GetClientEyePosition(tank, tankEye);

    // 骑头者额外向上扫一拳
    bool upSwing = g_cvHeadBlockEnable.BoolValue && g_cvHeadBlockUpSwing.BoolValue && g_cvHeadBlockRideEnable.BoolValue;
    if (upSwing)
    {
        for (int survivor = 1; survivor <= MaxClients; survivor++)
        {
            if (!Riding_IsRiding(tank, survivor) || !Riding_CanPunch(tank, survivor))
                continue;

            float riderChest[3];
            GetClientAbsOrigin(survivor, riderChest);
            riderChest[2] += PLAYER_CHEST;
            Combat_SweepFist(claw, tankEye, riderChest);
            if (log != null)
                log.debugAll("%N up-swing at rider %N", tank, survivor);
        }
    }

    // 通背拳：爪击命中后的窗口内、几乎静止时，顺带扫到身后近处的人
    if (!g_cvBackFist.BoolValue)
        return;

    float velocity[3];
    GetEntPropVector(tank, Prop_Data, "m_vecAbsVelocity", velocity);
    if (AIPathMovement_GetHorizontalSpeed(velocity) > g_cvBackFistAllowMaxSpd.FloatValue || !Combat_IsBackFistAllowed(tank))
        return;

    float fistRange = g_cvBackFistRange.FloatValue >= 0.0 ? g_cvBackFistRange.FloatValue : g_fTankSwingRange;
    float reach[MAXPLAYERS + 1][3];
    bool down[MAXPLAYERS + 1];
    int reachCount;
    bool hasStanding;
    for (int survivor = 1; survivor <= MaxClients; survivor++)
    {
        if (!IsValidSurvivor(survivor) || !IsPlayerAlive(survivor))
            continue;
        if (upSwing && Riding_IsRiding(tank, survivor) && Riding_CanPunch(tank, survivor))
            continue;

        float survivorEye[3];
        GetClientEyePosition(survivor, survivorEye);
        if (GetVectorDistance(tankEye, survivorEye) > fistRange || !clientIsVisibleToClient(tank, survivor))
            continue;

        down[reachCount] = IsClientIncapped(survivor) || IsClientHanging(survivor);
        if (!down[reachCount])
            hasStanding = true;
        reach[reachCount] = survivorEye;
        reachCount++;
    }

    // 通背拳是插件额外补的拳，范围内还有人站着时就不补刀倒地/挂边的人：
    // 否则 Tank 站着打一个人，脚边倒地的队友每一拳都白挨一次，几拳就被打死。周围全倒了才照常扫。
    for (int i = 0; i < reachCount; i++)
    {
        if (hasStanding && down[i])
            continue;
        Combat_SweepFist(claw, reach[i], reach[i]);
    }
}

// 爪击命中刷新通背拳窗口（石头命中不算）
void Event_PlayerHurt(Event event, const char[] name, bool dontBroadcast)
{
    int victim = GetClientOfUserId(event.GetInt("userid"));
    int attacker = GetClientOfUserId(event.GetInt("attacker"));
    if (!IsValidSurvivor(victim) || !isAiTank(attacker))
        return;

    char weapon[64];
    event.GetString("weapon", weapon, sizeof(weapon));
    if (StrEqual(weapon, "tank_rock", false))
        return;

    bool isClaw = StrEqual(weapon, "tank_claw", false) || StrEqual(weapon, "tank", false);
    if (!isClaw)
    {
        int claw = GetEntPropEnt(attacker, Prop_Send, "m_hActiveWeapon");
        if (claw > 0 && IsValidEdict(claw))
        {
            char className[64];
            GetEntityClassname(claw, className, sizeof(className));
            isClaw = StrEqual(className, "weapon_tank_claw", false);
        }
    }
    if (!isClaw)
        return;

    State_EnsureOwner(attacker);
    g_Tank[attacker].backFistExpire = GetEngineTime() + g_cvBackFistWindow.FloatValue;
}

// =========================================================================
// 投石动画：识别投石状态
// =========================================================================

void Anim_EnsureHook(int tank)
{
    if (!g_bAnimHooked[tank])
        g_bAnimHooked[tank] = AnimHookEnable(tank, INVALID_FUNCTION, Anim_TankPost);
}

void Anim_RemoveHook(int client)
{
    if (!g_bAnimHooked[client])
        return;

    g_bAnimHooked[client] = false;
    if (IsClientInGame(client))
        AnimHookDisable(client, INVALID_FUNCTION, Anim_TankPost);
}

void Frame_RemoveAnimHook(any client)
{
    if (client > 0 && client <= MaxClients && !g_bAnimHooked[client] && IsClientInGame(client))
        AnimHookDisable(client, INVALID_FUNCTION, Anim_TankPost);
}

// 读取 CThrow::m_throwTimer 的精确结束时刻（GameTime），不可用时返回 -1.0
float Combat_GetThrowEndTime(int tank)
{
    static int s_iOffsThrowTimer = -2;
    if (s_iOffsThrowTimer == -2)
    {
        int baseOffs = FindSendPropInfo("CThrow", "m_hasBeenUsed");
        s_iOffsThrowTimer = (baseOffs > 0) ? (baseOffs + 4) : -1;
    }
    if (s_iOffsThrowTimer <= 0)
        return -1.0;

    int ability = GetEntPropEnt(tank, Prop_Send, "m_customAbility");
    if (ability <= MaxClients || !IsValidEdict(ability) || !HasEntProp(ability, Prop_Send, "m_hasBeenUsed"))
        return -1.0;

    Address abilityAddr = GetEntityAddress(ability);
    if (abilityAddr == Address_Null)
        return -1.0;

    CountdownTimer throwTimer = view_as<CountdownTimer>(abilityAddr + view_as<Address>(s_iOffsThrowTimer));
    return CTimer_GetTimestamp(throwTimer);
}

void Combat_EndThrowState(int tank)
{
    g_Tank[tank].throwing = false;
    g_Tank[tank].throwTimerArmed = false;
    g_Tank[tank].throwEndTime = 0.0;
    g_Tank[tank].rockAimUser = 0;
    g_Tank[tank].rockPendingUntil = 0.0;
}

// 仅在 throwing 为 true 时执行：结合 CThrow::m_throwTimer 与投石动画序列（48..51）精确帧级收尾，
// 避免同帧 CThrow::m_throwTimer 到期瞬间在 L4D_TankRock_OnRelease 前提前清零 rockAimUser/rockPendingUntil。
void Combat_UpdateThrowState(int tank)
{
    if (!g_Tank[tank].throwing)
        return;

    float gameNow = GetGameTime();
    float endTime = Combat_GetThrowEndTime(tank);
    if (endTime > gameNow)
    {
        g_Tank[tank].throwTimerArmed = true;
        g_Tank[tank].throwEndTime = endTime;
        return;
    }

    int sequence = GetEntProp(tank, Prop_Data, "m_nSequence");
    if (sequence < TANK_THROW_SEQUENCE_MIN || sequence > TANK_THROW_SEQUENCE_MAX)
    {
        Combat_EndThrowState(tank);
        return;
    }

    float fallbackDeadline = g_Tank[tank].throwTimerArmed
        ? (g_Tank[tank].throwEndTime + 1.5)
        : g_Tank[tank].throwEndTime;
    if (fallbackDeadline > 0.0 && gameNow >= fallbackDeadline)
    {
        Combat_EndThrowState(tank);
    }
}

Action Anim_TankPost(int tank, int &sequence)
{
    if (!isAiTank(tank))
    {
        // 不在钩子自己的回调里摘钩，下一帧再摘
        if (tank > 0 && tank <= MaxClients && g_bAnimHooked[tank])
        {
            g_bAnimHooked[tank] = false;
            RequestFrame(Frame_RemoveAnimHook, tank);
        }
        return Plugin_Continue;
    }

    if (sequence < TANK_THROW_SEQUENCE_MIN || sequence > TANK_THROW_SEQUENCE_MAX || g_Tank[tank].throwing)
        return Plugin_Continue;

    g_Tank[tank].throwing = true;
    float gameNow = GetGameTime();
    float endTime = Combat_GetThrowEndTime(tank);
    if (endTime > gameNow)
    {
        g_Tank[tank].throwTimerArmed = true;
        g_Tank[tank].throwEndTime = endTime;
    }
    else
    {
        g_Tank[tank].throwTimerArmed = false;
        g_Tank[tank].throwEndTime = gameNow + THROW_FALLBACK_DURATION;
    }
    // 出手已经开始：结束投石计划，瞄准目标留给 OnRelease；残留的撤离命令由看门狗下一帧 RESET
    if (g_Tank[tank].rockReason != TankRock_None)
        RockPlan_Clear(tank, true);
    return Plugin_Continue;
}

public void L4D_TankRock_OnRelease_Post(int tank, int rock, const float vecPos[3], const float vecAng[3], const float vecVel[3], const float vecRot[3])
{
    if (!g_cvEnable.BoolValue || !isAiTank(tank))
        return;

    State_EnsureOwner(tank);
    float gameNow = GetGameTime();
    float endTime = Combat_GetThrowEndTime(tank);
    if (endTime > gameNow)
    {
        g_Tank[tank].throwing = true;
        g_Tank[tank].throwTimerArmed = true;
        g_Tank[tank].throwEndTime = endTime;
        return;
    }

    int sequence = GetEntProp(tank, Prop_Data, "m_nSequence");
    if (sequence < TANK_THROW_SEQUENCE_MIN || sequence > TANK_THROW_SEQUENCE_MAX)
    {
        Combat_EndThrowState(tank);
        return;
    }

    g_Tank[tank].throwing = true;
    g_Tank[tank].throwTimerArmed = true;
    g_Tank[tank].throwEndTime = gameNow;
}

// =========================================================================
// 投石出手：瞄准、仰角、提前量
// =========================================================================

bool Combat_SolveThrowPitch(const float from[3], const float to[3], float speed, float gravity, float &pitch)
{
    float dx = AIPathMovement_GetDistance2D(from, to);
    float dz = to[2] - from[2];
    if (dx < 1.0 || speed <= 0.0 || gravity <= 0.0)
        return false;

    float speedSquared = speed * speed;
    float delta = speedSquared * speedSquared - gravity * (gravity * dx * dx + 2.0 * dz * speedSquared);
    if (delta < 0.0)
    {
        if (log != null)
            log.debugAll("rock unreachable: dist=%.1f dh=%.1f v=%.1f g=%.1f", dx, dz, speed, gravity);
        return false;
    }

    // 取低抛解
    pitch = RadToDeg(ArcTangent((speedSquared - SquareRoot(delta)) / (gravity * dx)));
    return pitch > -89.0 && pitch < 89.0;
}

bool Combat_RockArcTraceFilter(int entity, int contentsMask, any tank)
{
    if (entity == 0)
        return true;
    if (entity == tank || (entity >= 1 && entity <= MaxClients) || !IsValidEntity(entity))
        return false;

    char className[32];
    GetEntityClassname(entity, className, sizeof(className));
    if (strcmp(className, "infected", false) == 0 || strcmp(className, "witch", false) == 0 ||
        strcmp(className, "tank_rock", false) == 0 || StrContains(className, "trigger_", false) == 0 ||
        strcmp(className, "func_illusionary", false) == 0)
        return false;
    return true;
}

// 投石抛物线防撞顶/门框射线检测：沿石块飞行轨迹做多段 Hull 扫描，避开低天花板与门梁自毁
bool Combat_IsRockArcClear(int tank, const float from[3], const float velocity[3], float gravity, float flightTime)
{
    float checkTime = flightTime * 0.90;
    if (checkTime > 1.5)
        checkTime = 1.5;
    if (checkTime <= 0.05)
        return true;

    static const float mins[3] = {-10.0, -10.0, -10.0};
    static const float maxs[3] = { 10.0,  10.0,  10.0};

    float startT = 0.04;
    if (startT >= checkTime)
        startT = 0.0;

    float prev[3], curr[3];
    prev[0] = from[0] + velocity[0] * startT;
    prev[1] = from[1] + velocity[1] * startT;
    prev[2] = from[2] + velocity[2] * startT - 0.5 * gravity * startT * startT;

    float span = checkTime - startT;
    for (int step = 1; step <= ROCK_ARC_TRACE_STEPS; step++)
    {
        float t = startT + span * (float(step) / float(ROCK_ARC_TRACE_STEPS));
        curr[0] = from[0] + velocity[0] * t;
        curr[1] = from[1] + velocity[1] * t;
        curr[2] = from[2] + velocity[2] * t - 0.5 * gravity * t * t;

        Handle tr = TR_TraceHullFilterEx(prev, curr, mins, maxs, MASK_PLAYERSOLID, Combat_RockArcTraceFilter, tank);
        bool blocked = TR_StartSolid(tr) || TR_DidHit(tr);
        delete tr;
        if (blocked)
            return false;
        prev = curr;
    }
    return true;
}

void Combat_BuildThrowVelocity(const float from[3], const float to[3], float pitch, float throwSpeed, float outVel[3], float &outFlightTime)
{
    float aimAngles[3], direction[3];
    aimAngles[0] = -pitch;
    aimAngles[1] = RadToDeg(ArcTangent2(to[1] - from[1], to[0] - from[0]));
    aimAngles[2] = 0.0;
    GetAngleVectors(aimAngles, direction, NULL_VECTOR, NULL_VECTOR);
    NormalizeVector(direction, direction);
    ScaleVector(direction, throwSpeed);
    outVel = direction;

    float horizontalSpeed = throwSpeed * Cosine(DegToRad(pitch));
    outFlightTime = horizontalSpeed > 1.0 ? AIPathMovement_GetDistance2D(from, to) / horizontalSpeed : 0.0;
}

bool Combat_IsNormalRockTarget(int survivor)
{
    return IsValidSurvivor(survivor) && IsPlayerAlive(survivor) && !IsClientIncapped(survivor) &&
        !IsClientHanging(survivor) && !isPinnedByHunterOrCharger(survivor);
}

int Combat_SelectNormalRockTarget(int tank, bool limitDistance = true)
{
    static ConVar throwForce, svGravity;
    if (throwForce == null)
        throwForce = FindConVar("z_tank_throw_force");
    if (svGravity == null)
        svGravity = FindConVar("sv_gravity");

    float throwSpeed = throwForce == null ? DEFAULT_THROW_FORCE : throwForce.FloatValue;
    float gravity = svGravity == null ? DEFAULT_SV_GRAVITY : svGravity.FloatValue;

    float tankPos[3], launchPos[3];
    GetClientAbsOrigin(tank, tankPos);
    launchPos[0] = tankPos[0];
    launchPos[1] = tankPos[1];
    launchPos[2] = tankPos[2] + ROCK_RELEASE_HEIGHT;

    int current = Target_GetCurrent(tank);
    int best = -1;
    float bestDist = 0.0;
    for (int survivor = 1; survivor <= MaxClients; survivor++)
    {
        if (!g_cvRockTargetAdjust.BoolValue && survivor != current)
            continue;
        if (!Combat_IsNormalRockTarget(survivor))
            continue;
        if (!clientIsVisibleToClient(tank, survivor))
            continue;

        float survivorPos[3];
        GetClientAbsOrigin(survivor, survivorPos);
        float dist = GetVectorDistance(tankPos, survivorPos);
        if (limitDistance && (dist < g_cvThrowMinDist.FloatValue || dist > g_cvThrowMaxDist.FloatValue))
            continue;
        if (best != -1 && dist >= bestDist)
            continue;

        if (limitDistance)
        {
            float chestPos[3];
            chestPos[0] = survivorPos[0];
            chestPos[1] = survivorPos[1];
            chestPos[2] = survivorPos[2] + PLAYER_CHEST;
            float estPitch;
            if (Combat_SolveThrowPitch(launchPos, chestPos, throwSpeed, gravity, estPitch))
            {
                float estVel[3], estFlight;
                Combat_BuildThrowVelocity(launchPos, chestPos, estPitch, throwSpeed, estVel, estFlight);
                if (!Combat_IsRockArcClear(tank, launchPos, estVel, gravity, estFlight))
                    continue;
            }
        }

        best = survivor;
        bestDist = dist;
    }
    return best;
}

public Action L4D_TankRock_OnRelease(int tank, int rock, float vecPos[3], float vecAng[3], float vecVel[3], float vecRot[3])
{
    if (!g_cvEnable.BoolValue || !isAiTank(tank) || !IsValidEntity(rock) || !HasEntProp(rock, Prop_Data, "m_flGravity"))
        return Plugin_Continue;

    // 强制投石计划指定的目标优先，否则按目标调整规则选
    int aimTarget = 0;
    if (g_Tank[tank].rockPendingUntil > GetEngineTime())
        aimTarget = GetClientOfUserId(g_Tank[tank].rockAimUser);
    g_Tank[tank].rockAimUser = 0;
    g_Tank[tank].rockPendingUntil = 0.0;

    if (!IsValidSurvivor(aimTarget) || !IsPlayerAlive(aimTarget))
    {
        // 出手仍优先选范围内目标；已起手后距离变化不能让预判与弹道修正失效。
        aimTarget = Combat_SelectNormalRockTarget(tank);
        if (aimTarget <= 0)
            aimTarget = Combat_SelectNormalRockTarget(tank, false);
        if (aimTarget <= 0)
            return Plugin_Continue;
    }
    if (!IsValidSurvivor(aimTarget) || !IsPlayerAlive(aimTarget))
        return Plugin_Continue;

    static ConVar throwForce, svGravity;
    if (throwForce == null)
        throwForce = FindConVar("z_tank_throw_force");
    if (svGravity == null)
        svGravity = FindConVar("sv_gravity");

    float throwSpeed = throwForce == null ? DEFAULT_THROW_FORCE : throwForce.FloatValue;
    float gravityScale = GetEntPropFloat(rock, Prop_Data, "m_flGravity");
    if (gravityScale <= 0.0)
        gravityScale = 1.0;
    float gravity = (svGravity == null ? DEFAULT_SV_GRAVITY : svGravity.FloatValue) * gravityScale;

    float targetPos[3], targetVelocity[3];
    GetClientAbsOrigin(aimTarget, targetPos);
    targetPos[2] += PLAYER_CHEST;
    Tank_GetTargetVelocity(aimTarget, targetVelocity);

    float basePitch;
    if (!Combat_SolveThrowPitch(vecPos, targetPos, throwSpeed, gravity, basePitch))
    {
        // 水平距离几乎为 0（骑头原地投）时弹道公式会除零，直接瞄准目标
        if (AIPathMovement_GetDistance2D(vecPos, targetPos) >= 1.0)
            return Plugin_Continue;

        float direct[3];
        MakeVectorFromPoints(vecPos, targetPos, direct);
        if (NormalizeVector(direct, direct) <= 0.0)
            return Plugin_Continue;
        ScaleVector(direct, throwSpeed);
        vecVel = direct;
        return Plugin_Changed;
    }

    // 以出手点为起点按飞行时间给水平提前量，再对提前点重解一次仰角
    float horizontalSpeed = throwSpeed * Cosine(DegToRad(basePitch));
    float flightTime = horizontalSpeed > 1.0 ? AIPathMovement_GetDistance2D(vecPos, targetPos) / horizontalSpeed : 0.0;
    float predicted[3];
    predicted[0] = targetPos[0] + targetVelocity[0] * flightTime;
    predicted[1] = targetPos[1] + targetVelocity[1] * flightTime;
    predicted[2] = targetPos[2];

    float pitch = basePitch;
    bool usedLead = false;
    float predictedPitch;
    if (Combat_SolveThrowPitch(vecPos, predicted, throwSpeed, gravity, predictedPitch))
    {
        pitch = predictedPitch;
        usedLead = true;
    }
    else
    {
        predicted = targetPos;
    }

    float direction[3], actualFlight;
    Combat_BuildThrowVelocity(vecPos, predicted, pitch, throwSpeed, direction, actualFlight);

    // 抛物线撞顶/门框回退：先尝试不带提前量的原目标抛物线，若仍撞顶则尝试贴平直线低弧钻过门框
    if (!Combat_IsRockArcClear(tank, vecPos, direction, gravity, actualFlight))
    {
        bool foundClear = false;
        if (usedLead)
        {
            float baseVel[3], baseFlight;
            Combat_BuildThrowVelocity(vecPos, targetPos, basePitch, throwSpeed, baseVel, baseFlight);
            if (Combat_IsRockArcClear(tank, vecPos, baseVel, gravity, baseFlight))
            {
                direction = baseVel;
                foundClear = true;
            }
        }
        if (!foundClear)
        {
            float flatDir[3];
            MakeVectorFromPoints(vecPos, targetPos, flatDir);
            float directDist = NormalizeVector(flatDir, flatDir);
            if (directDist > 1.0)
            {
                ScaleVector(flatDir, throwSpeed);
                float flatFlight = directDist / throwSpeed;
                if (Combat_IsRockArcClear(tank, vecPos, flatDir, gravity, flatFlight))
                    direction = flatDir;
            }
        }
    }

    vecVel = direction;
    return Plugin_Changed;
}
