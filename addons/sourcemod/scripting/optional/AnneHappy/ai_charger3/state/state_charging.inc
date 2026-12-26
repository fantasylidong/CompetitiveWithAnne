#if defined _state_charging_included_
    #endinput
#endif
#define _state_charging_included_

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <left4dhooks>

#include "../setup.inc"
#include "../stocks.inc"
#include "./state.inc"

#define STATE_CHARGING_NAME                     "STATE_CHARGING"
#define PREDICT_MAX_LATERAL_OFFSET              45.0    // 冲锋位置横向预测最大值
#define PREDICT_MAX_TIME                        0.5     // charger 冲锋时预测目标位置的最大预测时间
#define CHARGE_DIST_TOLERANCE                   10.0    // 开始冲锋距离容差, 500 速度冲锋目标无法躲避距离大概是 36 左右, 有点小, 导致 charger 一直连跳无法冲锋, 增加一点容差

#define CHARGE_COMMIT_MIN_DIST                   36.0   // 按照 500 速度冲锋时, 允许冲锋的最小距离
#define CHARGE_COMMIT_MAX_DIST                   95.0   // 近战目标运动学模型允许冲锋的最大距离; 持枪目标另用保命中下限
#define CHARGE_GUARANTEED_MAX_DIST              110.0   // 持枪保命中下限上限, 避免 bhop_min_dist 被调大后在 200+ 开冲
#define CHARGE_GUARANTEED_SIDE_MAX              150.0   // 横向速度超过该值时不再抬保命中下限, 避免侧移目标被 100 距离硬撞落空
#define CHARGE_HIT_WIDTH                         16.0   // 冲锋命中宽度, 目标左右水平移动不超过这个范围可以被冲锋命中
#define CHARGE_SIDE_SPEED_MIN                    80.0   // 生还者横向移动速度假设的最小值 (由于计算 commitDist 时需要使用横向速度做除法, 防止除零异常, 设置一个最小值)
#define CHARGE_SPEED_EFFECTIVE_FACTOR            0.75   // 计算有效冲锋速度的因子 effective charge speed = max charge speed * factor
#define CHARGE_DIR_EPSILON                       50.0   // XY 距离小于该值时认为水平冲锋方向退化
#define CHARGE_COMMIT_GRACE_DIST                 10.0   // 最后一跳后落在 (commit range + 这个值) 的范围内时, 允许冲锋, 避免因为落在 commit range 外一点然后下一帧直接退回 Approach
#define CHARGE_FINAL_HOP_GRACE_TIME              0.50   // 最后一跳预计落地时间后的额外等待时间, 然后再判断 dist > commit range
#define CHARGE_FINAL_HOP_LAUNCH_GRACE            0.15   // 发出最后一跳后仍站在地上超过这个时间, 视为引擎拒跳 (头顶太矮 / 被推 / 能力冲突), 不再干等落地窗口
#define CHARGE_RUN_IN_DIRECT_TIME                1.5    // 朝目标直线起跑的最长时间, 超时多半是被小障碍顶住, 改回原生寻路绕行
#define CHARGING_LOST_SIGHT_GRACE                3.0    // 连续丢失目标视野超过该时间才退出 Charging

enum struct ChargeMotion {
    float m_flDist;                     // Charger 到目标的水平距离
    float m_vecForward[3];              // Charger -> target 的方向向量
    float m_vecSide[3];                 // 根据 vecForward 计算的水平侧向向量, 用于计算目标横向移动向量
    float m_vecTargetVel2D[3];          // 目标的水平速度, z 轴分量清零
    float m_flTargetSpeed;              // 目标水平速度大小
    float m_flForwardSpeed;             // 目标速度在冲锋方向上的投影分量, >0 表示目标正在远离 Charger, <0 表示正在靠近 Charger
    float m_flSideSpeed;                // 目标速度在横向方向上的投影分量, 有符号, 表示左右
    float m_flAbsSideSpeed;             // 横向速度绝对值, 只关心目标横向位移大小
    float m_flEffectiveChargeSpeed;     // 有效冲锋速度
    float m_flClosingSpeed;             // Charger 与目标沿冲锋方向的相对接近速度
    float m_flTimeToImpact;             // 按当前距离和接近速度估计的命中时间

    void init() {
        this.m_flDist = 0.0;
        ZeroVector(this.m_vecForward);
        ZeroVector(this.m_vecSide);
        ZeroVector(this.m_vecTargetVel2D);
        this.m_flTargetSpeed = 0.0;
        this.m_flForwardSpeed = 0.0;
        this.m_flSideSpeed = 0.0;
        this.m_flAbsSideSpeed = 0.0;
        this.m_flEffectiveChargeSpeed = 0.0;
        this.m_flClosingSpeed = 0.0;
        this.m_flTimeToImpact = 0.0;
    }
}

// =========================================================================
// State Charging 冲锋状态, Charger 以 500 速度冲锋目标无法躲避的距离大概在 36.0 左右
// 但是连跳到这个距离之内再冲撞是十分困难的, 大多时候都是在空中达到这个距离, 由于目标
// 持续的移动, Charger 落地时可能已经大于这个距离, 因此无法 100% 冲锋命中, 建议安装 air_ability patch
// =========================================================================

// ============================================================
// OnEnter 函数
// ============================================================
stock void StateCharging_OnEnter(int client) {
    g_AiChargers[client].m_flLastVisibleTime = GetGameTime();
    stateLog.debugAll("\n========== Charger (%N) State Charging On Enter ===========", client);
    // 确保每次进入冲锋决策逻辑时, 都有机会执行一次最后的连跳
    g_AiChargers[client].m_bBhopBeforeCharge = false;
    g_AiChargers[client].m_flFinalBhopStartTime = 0.0;
}

// ============================================================
// OnUpdate 函数
// ============================================================
stock Action StateCharging_OnUpdate(int client, int& buttons, float vel[3], float ang[3]) {
    #pragma unused vel
    if (!isAiCharger(client))
        return Plugin_Continue;
    
    static int target, betterTarget;
    target = getChargerTarget(client);
    betterTarget = GetClientOfUserId(g_AiChargers[client].m_iBetterTarget);
    // 检查更好的目标是否有效且未被目标上限拦截
    if (IsValidSurvivor(betterTarget) && IsPlayerAlive(betterTarget)
        && (betterTarget == target || !SITL_TargetCapBlocks(client, betterTarget)))
    {
        target = betterTarget;
    }
    else if (g_AiChargers[client].m_iBetterTarget != 0)
    {
        g_AiChargers[client].m_iBetterTarget = 0;
    }
    if (!IsValidSurvivor(target) || !IsPlayerAlive(target)) {
        stateLog.debugAll("(%s) Charger (%N)'s target %d is invalid, transition to APPROACH STATE", STATE_CHARGING_NAME, client, target);
        g_ChargerStateContext[client].transitionTo(CH_STATE_APPROACH);
        return Plugin_Continue;
    }

    // 获取当前速度
    static float vVel[3], speed;
    GetEntPropVector(client, Prop_Data, "m_vecVelocity", vVel);
    speed = getVectorLength2D(vVel);
    GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", vVel);
    // 是否在地上
    static bool isOnGround;
    isOnGround = IsClientOnGround(client);
    // 计算 charger 当前到目标的距离
    static float pos[3], eyePos[3], targetPos[3], targetEyePos[3], dist;
    L4D_GetEntityWorldSpaceCenter(client, pos);
    L4D_GetEntityWorldSpaceCenter(target, targetPos);
    GetClientEyePosition(client, eyePos);
    GetClientEyePosition(target, targetEyePos);
    dist = getVectorDistance2D(pos, targetPos);
    // 是否可视目标
    static bool visible;
    visible = isSurvivorVisibleToCharger(client, target, targetEyePos);
    if (visible) {
        g_AiChargers[client].m_flLastVisibleTime = GetGameTime();
    }
    static bool recentlyVisible;
    recentlyVisible = visible || GetGameTime() - g_AiChargers[client].m_flLastVisibleTime < CHARGING_LOST_SIGHT_GRACE;
    // 目标威胁类型
    static TargetThreatType threatType;
    threatType = getTargetThreatType(client, target);
    // 是否正在冲锋
    static bool isCharging, isPinning;
    isCharging = isChargerCharging(client);
    isPinning = (IsValidSurvivor(L4D2_GetQueuedPummelVictim(client)) || IsValidSurvivor(L4D_GetVictimCharger(client)) || IsValidSurvivor(L4D_GetVictimCarry(client)));

    // ============================================================
    // 冲锋中或者正在控人, 不处理后续逻辑
    // ============================================================
    if (isCharging || isPinning)
        return Plugin_Continue;

    /*
    * Charging 空中阶段不做状态退出;
    * 音理档 (ai_charger3_air_charge 1) 满足起冲条件时直接预测瞄准并主动空中起冲;
    * 其余情况剥离离地攻击键并执行空中速度修正, 避免飞到目标背后时过早切回 Approach
    */
    if (!isOnGround) {
        if (g_AiChargers[client].m_bBhopBeforeCharge) {
            g_AiChargers[client].m_bFinalBhopAirborne = true;
        }
        if (tryLaunchAirCharge(client, target, pos, targetPos, dist, visible, threatType, buttons, ang)) {
            return Plugin_Changed;
        }
        bool clearedAirAttack = (buttons & (IN_ATTACK | IN_ATTACK2)) != 0;
        buttons &= ~(IN_ATTACK | IN_ATTACK2);
        /*
        * 是否允许进行空中速度方向修正
        * 有时候 Charger 飞到目标背后会导致 visible=false, 但二者之间其实没有障碍, 因此 visible 不是硬条件
        * 只要冲锋路径没有被阻挡就可以进行速度方向修正
        */
        static bool canPreserveAirLine;
        canPreserveAirLine = (
            visible ||
            !isChargePathBlocked(client, target)
        );

        if (canPreserveAirLine &&
            preserveAirChargeLine(client, target, true, buttons, vel, ang)
        ) {
            return Plugin_Changed;
        }

        return clearedAirAttack ? Plugin_Changed : Plugin_Continue;
    }

    // ============================================================
    // 检查是否需要切换到其他状态
    // ============================================================
    if (shouldExitChargingState(client, target, dist, visible, threatType)) {
        g_ChargerStateContext[client].transitionTo(CH_STATE_APPROACH);
        return Plugin_Continue;
    }

    // 处理冲锋结束或控人结束时的能力未就绪的情况, 切换到其他状态
    if (!isChargeAbilityReady(client)) {
        handleAbilityNotReady(client, target, dist, threatType);
        return Plugin_Continue;
    }

    // ============================================================
    // 能力准备就绪, 发起冲锋
    // ============================================================

    // 获取目标当前平滑速度（优先共享黑板，无黑板时回退本地采样）
    static float chargeSpeed, targetAbsVel[3];
    chargeSpeed = !cvChargeSpeed ? DEFAULT_CHARGE_SPEED : cvChargeSpeed.FloatValue;
    getChargerTargetVelocity(target, targetAbsVel, false);

    /*
    * 计算 Charging 状态下真正允许冲锋的距离阈值
    * 如果阈值无法计算返回 false, 推迟冲锋, 暂时不切回 Approach 状态, 避免状态抖动
    */
    static float commitDist;
    if (!resolveChargeCommitDist(pos, targetPos, targetAbsVel, chargeSpeed, threatType, dist, commitDist)) {
        stateLog.debugAll("Charger (%N) failed to calculate reliable charge commit distance for target (%N), wait in CHARGING STATE", client, target);
        buttons &= ~IN_ATTACK;
        buttons &= ~IN_ATTACK2;
        setChargerAbilityCooldown(client, 1.0);
        return Plugin_Changed;
    }

    /*
    * 最后一跳已经发出后, 不要因为和 commit range 只差几个单位距离的预测误差立刻退回 Approach, 放弃这次冲锋
    * 这段逻辑只处理最后一跳后的短暂待决窗口:
    * 1. 已经接近 commit range, 直接冲锋
    * 2. 仍在最后一跳预计落地窗口内, 继续保持 Charging, 等待下一帧/落地后的距离更新
    * 3. 超过窗口仍然没有进入 commit range, 才退回 Approach 重新接近
    */
    static bool forceChargeNow;
    forceChargeNow = false;

    if (g_AiChargers[client].m_bBhopBeforeCharge) {
        static float now, finalHopWaitTime;
        now = GetGameTime();
        finalHopWaitTime = getJumpAirTime() + CHARGE_FINAL_HOP_GRACE_TIME;

        if (dist <= commitDist + CHARGE_COMMIT_GRACE_DIST) {
            // 最后一跳已经落在 commitDist + grace range 之内了, 可以直接冲锋
            g_AiChargers[client].m_bBhopBeforeCharge = false;
            g_AiChargers[client].m_flFinalBhopStartTime = 0.0;
            forceChargeNow = true;
        } else if (now - g_AiChargers[client].m_flFinalBhopStartTime <= finalHopWaitTime) {
            /*
            * 最后一跳刚发出的下一帧, 还没到落地结算查看 dist > commit dist 的时候, 应该继续保持 Charging 状态, 等待落地后查看是否进入 commit range
            * 在空中时禁止打拳和冲锋
            */
            buttons &= ~IN_ATTACK;
            buttons &= ~IN_ATTACK2;

            // 引擎拒跳: 跳键按出去后从没离开过地面, 这一跳不会落进 commit range, 干等只会在原地发呆。
            // 已经离地再落地属于正常落地, 继续在等待窗口内等距离更新
            if (!isOnGround)
                g_AiChargers[client].m_bFinalBhopAirborne = true;
            if (isOnGround && !g_AiChargers[client].m_bFinalBhopAirborne
                && now - g_AiChargers[client].m_flFinalBhopStartTime > CHARGE_FINAL_HOP_LAUNCH_GRACE) {
                stateLog.debugAndInfo("Charger (%N) final bhop was refused by the engine, dist %.2f, commitDist %.2f, abandon wait",
                    client, dist, commitDist);
                g_AiChargers[client].m_bBhopBeforeCharge = false;
                g_AiChargers[client].m_flFinalBhopStartTime = 0.0;
                g_AiChargers[client].m_iBetterTarget = 0;
                leaveChargingAfterFailedHop(client, dist);
                return Plugin_Continue;
            }

            stateLog.debugAll("Charger (%N) waiting final bhop commit window, dist %.2f, commitDist %.2f, grace %.2f",
                client, dist, commitDist, CHARGE_COMMIT_GRACE_DIST);

            return Plugin_Changed;
        } else {
            // 最后一跳的 grace time 窗口已经结束, 但是仍然没有进入 (commit range + grace range), 说明最后一跳真的失败, 只能返回 Approach 重新接近目标
            stateLog.debugAll("Charger (%N) final bhop commit window expired, dist %.2f > commitDist %.2f, transition to APPROACH STATE",
                client, dist, commitDist
            );

            g_AiChargers[client].m_bBhopBeforeCharge = false;
            g_AiChargers[client].m_flFinalBhopStartTime = 0.0;
            g_AiChargers[client].m_iBetterTarget = 0;
            leaveChargingAfterFailedHop(client, dist);
            return Plugin_Continue;
        }
    }

    /*
    * 如果 Charger 已经进入 commit range, 那么可以直接冲锋 (dist < commit range + grace range) 时 forceChargeNow 为 true
    * 未进入 commit range 时, 只有当最后一跳可以进入 commit range 时才执行最后一跳
    * 如果最后一跳都无法进入 commit range, 近处直接跑进去, 离得远才退回 Approach 重新接近目标
    */
    if (!forceChargeNow && dist > commitDist) {
        static Action finalBhopRes;
        // 起跳返回 Plugin_Changed 并立即结束这一帧; 朝目标的速度已经够了返回 Plugin_Handled; 这一帧跳不了返回 Plugin_Continue
        finalBhopRes = performFinalBhopBeforeCharge(client, pos, targetPos, targetAbsVel, dist, commitDist, speed, recentlyVisible, buttons, vel, ang);
        if (finalBhopRes == Plugin_Changed)
            return finalBhopRes;

        // 仍在 Bait 的进入范围内时不能退回 Approach, 否则会立刻切回 Bait/Locked/Charging, 每帧来回切。
        // 留在 Charging 跑进 commit range 再冲。近战目标超时后仍交回 Bait 重新博弈, 不一直顶着刀跑。
        static bool runIn, directRun;
        runIn = (finalBhopRes == Plugin_Handled);
        directRun = GetGameTime() - g_ChargerStateContext[client].startTime < CHARGE_RUN_IN_DIRECT_TIME;
        if (!runIn && (directRun || threatType != Threat_Melee) &&
            willApproachReenterBait(client, target, dist, visible, threatType)
        ) {
            runIn = true;
            // 刚后撤或横移过来时朝目标的速度不够。这条直线刚由 shouldExitChargingState 验过没有阻挡和断层, 直接起跑。
            if (directRun) {
                float toward[3];
                MakeVectorFromPoints(pos, targetPos, toward);
                AIPathMovement_MoveInput(buttons, vel, ang, toward);
            }
        }
        if (runIn) {
            buttons &= ~IN_ATTACK;
            buttons &= ~IN_ATTACK2;
            AIPathMovement_BoostGroundMove(buttons, vel);
            return Plugin_Changed;
        }

        stateLog.debugAll("Charger (%N) cannot enter charge commit range in one final bhop, dist %.2f > commitDist %.2f, transition to APPROACH STATE",
            client, dist, commitDist);
        
        g_AiChargers[client].m_iBetterTarget = 0;
        g_AiChargers[client].m_bBhopBeforeCharge = false;
        g_AiChargers[client].m_flFinalBhopStartTime = 0.0;
        g_ChargerStateContext[client].transitionTo(CH_STATE_APPROACH);
        return Plugin_Continue;
    }

    if (!isCharging && !isPinning) {
        // 冲锋前规避生还者无敌帧，短暂延后冲锋等待无敌帧结束
        if (isChargerTargetInvulnerable(target)) {
            buttons &= ~IN_ATTACK;
            setChargerAbilityCooldown(client, 0.35);
            return Plugin_Changed;
        }

        if (!launchChargerCharge(client, target, pos, targetPos, targetAbsVel, chargeSpeed, dist, commitDist, false, buttons, ang)) {
            stateLog.debugAll("Charger (%N) aimPos and targetPos blocked by obstacle, abort charge launch", client);
            buttons &= ~IN_ATTACK;
            setChargerAbilityCooldown(client, 0.5);
            g_ChargerStateContext[client].transitionTo(CH_STATE_APPROACH);
            return Plugin_Changed;
        }

        return Plugin_Changed;
    }
    return Plugin_Continue;
}

/**
* 地面与音理档空中冲锋共用的瞄准、防撞柱与按键发起逻辑。
* @return bool, 瞄准点未全部被阻挡并已写入起冲输入时返回 true
**/
bool launchChargerCharge(int client, int target, const float pos[3], const float targetPos[3],
    const float targetAbsVel[3], float chargeSpeed, float dist, float commitDist,
    bool isAirCharge, int& buttons, float ang[3]
) {
    static float aimPos[3];
    if (!calculateChargeAimPosition(pos, targetPos, targetAbsVel, chargeSpeed, aimPos))
        aimPos = targetPos;

    // 对预测瞄点 aimPos 做 IsChargeBlocked 防撞柱检测，避免侧向提前量把冲锋线带向柱子/门框
    if (isChargePosBlocked(client, aimPos)) {
        static float midAim[3];
        midAim[0] = (targetPos[0] + aimPos[0]) * 0.5;
        midAim[1] = (targetPos[1] + aimPos[1]) * 0.5;
        midAim[2] = targetPos[2];
        if (!isChargePosBlocked(client, midAim)) {
            aimPos = midAim;
        } else if (!isChargePosBlocked(client, targetPos)) {
            aimPos = targetPos;
        } else {
            return false;
        }
    }

    // 设置视角方向
    static float dir[3];
    MakeVectorFromPoints(pos, aimPos, dir);
    dir[2] = 0.0;

    // 设置立即冲锋（同步写入 usercmd 视角 ang，防止引擎用旧 usercmd 角度覆写 TeleportEntity 朝向）
    setChargerAbilityCooldown(client, -1.0);
    if (NormalizeVector(dir, dir) > 0.0) {
        GetVectorAngles(dir, ang);
        ang[2] = 0.0;
        TeleportEntity(client, NULL_VECTOR, ang, NULL_VECTOR);
    }

    // 发起冲锋（空中只按 IN_ATTACK，避免未开引擎空中补丁时对空气挥拳）
    if (isAirCharge)
        buttons &= ~IN_ATTACK2;
    else
        buttons |= IN_ATTACK2;
    buttons |= IN_ATTACK;

    stateLog.debugAll("Charger (%N) initiated %s charge towards target (%N), dist %.2f, commitDist %.2f",
        client, isAirCharge ? "air" : "ground", target, dist, commitDist);
    return true;
}

/**
* 音理档 (ai_charger3_air_charge 1) 冲锋态离地起冲：满足视野、高度、无敌帧、commitDist 与防撞柱条件时直接解除人为冷却并起冲。
**/
bool tryLaunchAirCharge(int client, int target, const float pos[3], const float targetPos[3],
    float dist, bool visible, TargetThreatType threatType, int& buttons, float ang[3]
) {
    if (!g_cvAirCharge.BoolValue || GetEntityMoveType(client) == MOVETYPE_LADDER)
        return false;
    if (!visible || !isChargeAbilityReady(client))
        return false;
    if (IsClientIncapped(target) || IsClientHanging(target))
        return false;
    if (!isChargeTargetHeightReachable(client, target) || isChargerTargetInvulnerable(target))
        return false;

    static float chargeSpeed, targetAbsVel[3], commitDist;
    chargeSpeed = !cvChargeSpeed ? DEFAULT_CHARGE_SPEED : cvChargeSpeed.FloatValue;
    getChargerTargetVelocity(target, targetAbsVel, false);
    if (!resolveChargeCommitDist(pos, targetPos, targetAbsVel, chargeSpeed, threatType, dist, commitDist))
        return false;

    static float airCommitDist;
    airCommitDist = g_AiChargers[client].m_bBhopBeforeCharge
        ? (commitDist + CHARGE_COMMIT_GRACE_DIST)
        : commitDist;
    if (dist > airCommitDist)
        return false;

    if (!launchChargerCharge(client, target, pos, targetPos, targetAbsVel, chargeSpeed, dist, commitDist, true, buttons, ang))
        return false;

    g_AiChargers[client].m_bBhopBeforeCharge = false;
    g_AiChargers[client].m_flFinalBhopStartTime = 0.0;
    g_AiChargers[client].m_bFinalBhopAirborne = false;
    return true;
}

/**
* 现在退回 Approach 会不会在下一帧又被切进 Bait。条件与 StateApproach_OnUpdate 进入 Bait 的判断一致。
**/
stock bool willApproachReenterBait(int client, int target, float dist, bool visible, TargetThreatType threatType) {
    if (!visible || !isChargeTargetHeightReachable(client, target))
        return false;

    float reenterDist = g_cvBhopMinDist.FloatValue;
    if (threatType == Threat_Melee) {
        float baitZoneMax = (!cvMeleeRange ? DEFAULT_MELEE_RANGE : cvMeleeRange.FloatValue) + g_cvMeleeBaitZoneMaxRange.FloatValue;
        if (baitZoneMax > reenterDist)
            reenterDist = baitZoneMax;
    }
    return dist <= reenterDist;
}

/**
* 最后一跳失败后的去向: 已经很近时回 Bait (挥爪/博弈), 否则回 Approach 重新接近。
* 近距离一律回 Approach 会出现 "Approach -> Charging -> 最后一跳失败 -> Approach" 的循环。
**/
stock void leaveChargingAfterFailedHop(int client, float dist) {
    if (dist <= g_cvBhopMinDist.FloatValue + STATE_TOLERANCE_DIST)
        g_ChargerStateContext[client].transitionTo(CH_STATE_BAIT);
    else
        g_ChargerStateContext[client].transitionTo(CH_STATE_APPROACH);
}

bool shouldExitChargingState(int client, int target, float dist, bool visible, TargetThreatType threatType) {
    if (!isAiCharger(client) || !IsValidSurvivor(target) || !IsPlayerAlive(target))
        return true;
    if (IsClientIncapped(target) || IsClientHanging(target))
        return true;

    /*
    * 最后一跳待决期间只忽略软退出条件, 目标状态、阻挡和 Gap 仍然立即生效。
    * 非最后一跳先判定无 Trace 的软退出，避免已确定退出时继续扫描整段地面。
    */
    static bool finalHopPending;
    finalHopPending = (
        g_AiChargers[client].m_bBhopBeforeCharge &&
        g_AiChargers[client].m_flFinalBhopStartTime > 0.0 &&
        GetGameTime() - g_AiChargers[client].m_flFinalBhopStartTime <= getJumpAirTime() + CHARGE_FINAL_HOP_GRACE_TIME
    );

    if (!finalHopPending) {
        static float minDist;
        minDist = g_cvBhopMinDist.FloatValue + STATE_TOLERANCE_DIST;

        if (!visible && GetGameTime() - g_AiChargers[client].m_flLastVisibleTime >= CHARGING_LOST_SIGHT_GRACE) {
            stateLog.debugAll("Charger (%N) lost sight of target (%N) for %.1f seconds, transition to APPROACH STATE", client, target, CHARGING_LOST_SIGHT_GRACE);
            return true;
        }
        if (threatType != Threat_Melee && dist > minDist) {
            stateLog.debugAll("Charger (%N), target (%N), distance %.2f > min dist %.2f, transition to APPROACH STATE", client, target, dist, minDist);
            return true;
        }

        static float meleeRange;
        meleeRange = !cvMeleeRange ? DEFAULT_MELEE_RANGE : cvMeleeRange.FloatValue;
        minDist = meleeRange + g_cvMeleeBaitZoneMaxRange.FloatValue + STATE_TOLERANCE_DIST;
        if (threatType == Threat_Melee && dist > minDist) {
            stateLog.debugAll("Charger (%N), target (%N) holding melee, dist %.2f > baitZoneMax %.2f, transition to APPROACH STATE", client, target, dist, minDist);
            return true;
        }
    }

    static float pos[3], targetPos[3];
    GetClientAbsOrigin(client, pos);
    GetClientAbsOrigin(target, targetPos);

    if (isChargePathBlocked(client, target)) {
        stateLog.debugAll("Charger (%N), charge path to target (%N) is blocked, transition to APPROACH STATE", client, target);
        return true;
    }

    if (hasPotentialGap2(client, pos, targetPos, JUMP_HEIGHT)) {
        stateLog.debugAll("Charger (%N), route to target (%N) has a gap, transition to APPROACH STATE", client, target);
        return true;
    }
    return false;
}

/**
* 处理冲锋后能力未就绪时的状态转换
* @param client 客户端索引
* @param target 目标索引
* @param dist 到目标距离
* @param threatType 目标威胁类型
* @return void
**/
void handleAbilityNotReady(int client, int target, float dist, TargetThreatType threatType) {
    static float meleeRange, baitZoneMax;
    meleeRange = !cvMeleeRange ? DEFAULT_MELEE_RANGE : cvMeleeRange.FloatValue;
    baitZoneMax = meleeRange + g_cvMeleeBaitZoneMaxRange.FloatValue;

    if (threatType == Threat_Melee) {
        if (dist <= baitZoneMax) {
            stateLog.debugAll("Charger (%N) ability not ready, melee threat (%N), dist %.2f < baitZoneMax %.2f, transition to BAIT STATE", client, target, dist, baitZoneMax);
            g_ChargerStateContext[client].transitionTo(CH_STATE_BAIT);
        } else if (dist > baitZoneMax + STATE_TOLERANCE_DIST) {
            stateLog.debugAll("Charger (%N) ability not ready, melee threat (%N), dist %.2f > baitZoneMax + tolerance, transition to APPROACH STATE", client, target, dist);
            g_ChargerStateContext[client].transitionTo(CH_STATE_APPROACH);
        }
    } else {
        if (dist <= g_cvBhopMinDist.FloatValue) {
            stateLog.debugAll("Charger (%N) ability not ready, non melee threat (%N), dist %.2f < bhopMinDist, transition to BAIT STATE", client, target, dist);
            g_ChargerStateContext[client].transitionTo(CH_STATE_BAIT);
        } else if (dist > g_cvBhopMinDist.FloatValue + STATE_TOLERANCE_DIST) {
            stateLog.debugAll("Charger (%N) ability not ready, non melee threat (%N), dist %.2f > bhopMinDist + tolerance, transition to APPROACH STATE", client, target, dist);
            g_ChargerStateContext[client].transitionTo(CH_STATE_APPROACH);
        }
    }
}

/**
* 构造目标运动学模型
* @param pos Charger 位置
* @param targetPos 目标位置
* @param targetVel 目标速度
* @param chargeSpeed 冲锋速度
* @param motion 返回的冲锋运动学模型
* @return 运动学模型构建成功返回 true
    1. 当前 Charger 和 target 距离过近, 小于 CHARGE_DIR_EPSILON, 表示冲锋方向退化, 直接判断高度差满足允许冲锋
    2. 目标水平速度已经超过了当前最大冲锋速度, 并且目标正在横向移动或者逃逸, 说明这次冲锋大概率无法命中, 返回 false, 模型构建失败
    3. Charger 冲锋时接近目标的相对速度太小, 小于 120.0, 大概率无法命中, 返回 false, 模型构建失败
* @error 
**/
stock bool buildChargeMotion(const float pos[3], const float targetPos[3], const float targetVel[3], float chargeSpeed, ChargeMotion motion) {
    motion.init();

    /*
    * 计算 Charger -> target 冲锋的水平方向
    * 如果方向向量长度小于 CHARGE_DIR_EPSILON, 不代表不能冲锋, 而是代表 Charger 和 target 过于近了, 说明 forward 方向退化
    * 但是如果满足高度差范围的话, 还是能够直接冲锋的
    */
    MakeVectorFromPoints(pos, targetPos, motion.m_vecForward);
    motion.m_vecForward[2] = 0.0;

    motion.m_flDist = NormalizeVector(motion.m_vecForward, motion.m_vecForward);
    if (motion.m_flDist <= CHARGE_DIR_EPSILON)
        return false;

    // 计算沿着冲锋方向的侧向方向向量
    GetVectorCrossProduct(motion.m_vecForward, {0.0, 0.0, 1.0}, motion.m_vecSide);
    NormalizeVector(motion.m_vecSide, motion.m_vecSide);

    // 提取目标的水平速度
    motion.m_vecTargetVel2D[0] = targetVel[0];
    motion.m_vecTargetVel2D[1] = targetVel[1];
    motion.m_vecTargetVel2D[2] = 0.0;

    motion.m_flTargetSpeed = getVectorLength2D(motion.m_vecTargetVel2D);

    // 目标水平速度已经超过当前最大冲锋速度时, 认为这次冲锋大概率无法命中, 不允许冲锋
    if (motion.m_flTargetSpeed > chargeSpeed)
        return false;

    /*
    * 分解目标当前速度
    * m_flForwardSpeed 表示目标沿着冲锋方向的速度分量, >0 说明目标远离 Charger, <0 说明目标靠近 Charger
    * m_flSideSpeed 表示目标沿着冲锋方向的侧向速度分量, >0 说明目标向右移动, <0 说明目标向左移动
    * m_flAbsSideSpeed 表示目标横向速度绝对值大小, 用于 getCommitDist, 因为 getCommitDist 只需要计算目标多久能够离开命中宽度
    */
    motion.m_flForwardSpeed = GetVectorDotProduct(motion.m_vecTargetVel2D, motion.m_vecForward);
    motion.m_flSideSpeed = GetVectorDotProduct(motion.m_vecTargetVel2D, motion.m_vecSide);
    motion.m_flAbsSideSpeed = FloatAbs(motion.m_flSideSpeed);

    /*
    * 计算有效冲锋速度和接近速度
    * 考虑到 Charger 冲锋的启动时间, 不是直接从 runTopSpeed 直接到 max charge speed 的, 但是不知道启动时间是多少
    * 因此保守估计 max charge speed, 宁愿慢一些, 也不要过早冲锋
    */
    motion.m_flEffectiveChargeSpeed = chargeSpeed * CHARGE_SPEED_EFFECTIVE_FACTOR;
    motion.m_flClosingSpeed = motion.m_flEffectiveChargeSpeed - motion.m_flForwardSpeed;

    if (motion.m_flClosingSpeed < 120.0)
        return false;

    // 估计冲锋命中时间
    motion.m_flTimeToImpact = motion.m_flDist / motion.m_flClosingSpeed;
    return true;
}

/**
* 动态计算 Charger 冲锋目标无法躲避冲锋的距离, 尤其是考虑了目标横向位移, 如果目标横向位移大, 那么允许冲锋距离 commit dist 就要小一点, 否则可以大一点
* @param pos Charger 位置
* @param targetPos 目标位置
* @param targetVel 目标速度
* @param chargeSpeed 冲锋速度
* @param commitDist 返回冲锋允许的最小距离
* @return bool, 返回 true 表示最小冲锋允许距离预测成功
* @error 
**/
stock bool getChargeCommitDist(const float pos[3], const float targetPos[3], const float targetVel[3], float chargeSpeed, float& commitDist) {
    commitDist = CHARGE_COMMIT_MIN_DIST;

    static ChargeMotion motion;
    if (!buildChargeMotion(pos, targetPos, targetVel, chargeSpeed, motion)) {
        /*
        * XY 基本重合时方向退化, 但高度可达就可以用最小 charge commit 距离来进行冲锋, 只要 charger 到达最小 charge commit 距离, 那么允许冲锋
        * 如果不是方向退化, buildChargeMotion 失败代表目标速度或接近速度不可靠, 不允许冲锋, 维持 Charging 状态等待一个合适的冲锋时机
        */
        if (motion.m_flDist <= CHARGE_DIR_EPSILON)
            return isChargeHeightReachable(pos, targetPos);

        return false;
    }

    static float sideSpeed;
    sideSpeed = motion.m_flAbsSideSpeed;

    /*
    * 即使目标当前纯直线后退, 也给横向逃逸一个最小估计值
    * 这是为了防止 commitDist 被除法放大到过远, 让 Charger 太早冲锋
    */
    if (sideSpeed < CHARGE_SIDE_SPEED_MIN)
        sideSpeed = CHARGE_SIDE_SPEED_MIN;

    /*
    * timeToHit = dist / closingSpeed
    * sideEscape = sideSpeed * timeToHit
    * 命中条件: sideEscape <= hitWidth
    * 推导: sideSpeed * (dist / closingSpeed) <= hitWidth
    * 所以: dist <= (hitWidth * closingSpeed) / sideSpeed
    */
    commitDist = (CHARGE_HIT_WIDTH * motion.m_flClosingSpeed) / sideSpeed;
    commitDist += CHARGE_DIST_TOLERANCE;

    if (commitDist < CHARGE_COMMIT_MIN_DIST) {
        commitDist = CHARGE_COMMIT_MIN_DIST;
    } else if (commitDist > CHARGE_COMMIT_MAX_DIST) {
        commitDist = CHARGE_COMMIT_MAX_DIST;
    }

    return true;
}

stock bool resolveChargeCommitDist(const float pos[3], const float targetPos[3], const float targetVel[3],
    float chargeSpeed, TargetThreatType threatType, float dist, float& commitDist)
{
    static bool motionOk;
    motionOk = getChargeCommitDist(pos, targetPos, targetVel, chargeSpeed, commitDist);
    if (threatType == Threat_Melee)
        return motionOk;

    /*
    * 持枪/霰弹贴脸后, 运动学模型常把 commit 压到 36-85, 而 Bait 在 bhop_min_dist 就锁定,
    * 两边标准不一致会反复退回 Approach。只在横向逃逸不快时抬下限;
    * 高速侧移仍走模型距离, 避免 100 单位硬撞落空。
    */
    static float guaranteedDist, absSideSpeed;
    guaranteedDist = g_cvBhopMinDist.FloatValue;
    if (guaranteedDist > CHARGE_GUARANTEED_MAX_DIST)
        guaranteedDist = CHARGE_GUARANTEED_MAX_DIST;

    if (motionOk) {
        absSideSpeed = getChargeAbsSideSpeed(pos, targetPos, targetVel);
        if (commitDist < guaranteedDist && absSideSpeed < CHARGE_GUARANTEED_SIDE_MAX)
            commitDist = guaranteedDist;
        return true;
    }

    // 运动学失败且几乎贴脸时才兜底, 目标正在高速逃逸时不要硬冲
    if (dist <= CHARGE_DIR_EPSILON && isChargeHeightReachable(pos, targetPos)) {
        commitDist = CHARGE_COMMIT_MIN_DIST;
        return true;
    }
    return false;
}

stock float getChargeAbsSideSpeed(const float pos[3], const float targetPos[3], const float targetVel[3]) {
    static float forwardDir[3], sideDir[3];
    MakeVectorFromPoints(pos, targetPos, forwardDir);
    forwardDir[2] = 0.0;
    if (NormalizeVector(forwardDir, forwardDir) <= 0.0)
        return 0.0;

    GetVectorCrossProduct(forwardDir, {0.0, 0.0, 1.0}, sideDir);
    NormalizeVector(sideDir, sideDir);
    return FloatAbs(targetVel[0] * sideDir[0] + targetVel[1] * sideDir[1]);
}

/**
* 计算 Charger 冲锋前瞄准的位置, 通过 build charge motion 中分解的目标速度, 预测目标在 timeToImpact 时间后的位置
* @param pos Charger 位置
* @param targetPos 目标位置
* @param targetVel 目标速度
* @param chargeSpeed 冲锋速度
* @param aimPos 瞄准位置
* @return bool, 返回 true 表示位置预测成功
* @error 
**/
stock bool calculateChargeAimPosition(const float pos[3], const float targetPos[3], const float targetVel[3], float chargeSpeed, float aimPos[3]) {
    // 运动学模型构建失败, 不进行冲锋位置预测
    static ChargeMotion motion;
    if (!buildChargeMotion(pos, targetPos, targetVel, chargeSpeed, motion))
        return false;

    // 如果冲锋时间太长, 那么就限制到最大预测 PREDICT_MAX_TIME
    static float predictTime;
    predictTime = motion.m_flTimeToImpact;
    if (predictTime > PREDICT_MAX_TIME)
        predictTime = PREDICT_MAX_TIME;

    static float offsetFwd, offsetSide;
    offsetFwd = motion.m_flForwardSpeed * predictTime;
    offsetSide = motion.m_flSideSpeed * predictTime;

    // 限制侧向偏移, 侧向偏移太多会导致 Charger 撞空
    if (offsetSide > PREDICT_MAX_LATERAL_OFFSET) {
        offsetSide = PREDICT_MAX_LATERAL_OFFSET;
    } else if (offsetSide < -PREDICT_MAX_LATERAL_OFFSET) {
        offsetSide = -PREDICT_MAX_LATERAL_OFFSET;
    }

    aimPos[0] = targetPos[0] + (motion.m_vecForward[0] * offsetFwd) + (motion.m_vecSide[0] * offsetSide);
    aimPos[1] = targetPos[1] + (motion.m_vecForward[1] * offsetFwd) + (motion.m_vecSide[1] * offsetSide);
    aimPos[2] = targetPos[2];

    return true;
}

stock Action performFinalBhopBeforeCharge(int client, const float pos[3], const float targetPos[3], const float targetVel[3],
    float dist, float commitDist, float speed, bool visible, int& buttons, float vel[3], float ang[3]
) {
    if (!visible || !allowToBhop(client))
        return Plugin_Continue;

    // 距离已经到 commit dist 之内了, 直接冲锋
    if (dist <= commitDist)
        return Plugin_Continue;

    static float airTime;
    airTime = getJumpAirTime();
    if (airTime <= 0.0)
        return Plugin_Continue;

    static float targetVel2D[3];
    targetVel2D = targetVel;
    targetVel2D[2] = 0.0;
    
    static float predictPos[3];
    predictPos[0] = targetPos[0] + (targetVel2D[0] * airTime);
    predictPos[1] = targetPos[1] + (targetVel2D[1] * airTime);
    predictPos[2] = targetPos[2];

    static float dir[3], predictDist;
    MakeVectorFromPoints(pos, predictPos, dir);
    dir[2] = 0.0;

    predictDist = NormalizeVector(dir, dir);
    if (predictDist <= commitDist) {
        return Plugin_Continue;
    }

    static float desiredRemainDist;
    desiredRemainDist = commitDist * 0.60;

    // Charger 实际需要从当前位置一次连跳到 commitDist * 0.60 的距离
    static float travelDist;
    travelDist = predictDist - desiredRemainDist;

    if (travelDist <= 0.0)
        return Plugin_Continue;

    static float requiredSpeed;
    requiredSpeed = travelDist / airTime;
    if (requiredSpeed <= 0.0)
        return Plugin_Continue;

    // 为了精确落到 commit 距离而把速度压低, 等于冲锋前主动刹车, 给目标反应时间;
    // 朝目标方向的速度已经够了就不跳最后一跳, 返回 Plugin_Handled 让调用方留在 Charging 继续跑近。
    // 只看朝目标的分量: 横移或后退时速度再大也不算 "够了", 仍按原逻辑尝试最后一跳。
    static float curVel[3], closingSpeed;
    GetEntPropVector(client, Prop_Data, "m_vecVelocity", curVel);
    curVel[2] = 0.0;
    closingSpeed = GetVectorDotProduct(curVel, dir);
    if (requiredSpeed < closingSpeed)
        return Plugin_Handled;

    // 只在真实前向惯性足以进入冲锋范围时跳，不按所差距离补速或瞬间转身。
    if (closingSpeed * airTime < predictDist - commitDist ||
        AIPathMovement_IsRouteCheckThrottled(client) ||
        !AIPathMovement_CanHop(client, speed, g_cvBhopMaxSpeed.FloatValue))
        return Plugin_Continue;
    if (!nextTickPosCheck(client, curVel, visible)) {
        AIPathMovement_MarkRouteCheckFailure(client);
        return Plugin_Continue;
    }

    buttons &= ~(IN_ATTACK | IN_ATTACK2 | IN_DUCK | IN_BACK);
    AIPathMovement_BeginPathHop(client, predictPos, speed, g_cvBhopMaxSpeed.FloatValue, 0.0);
    AIPathMovement_MoveInput(buttons, vel, ang, curVel);
    buttons |= IN_JUMP;
    g_AiChargers[client].m_bBhopBeforeCharge = true;
    g_AiChargers[client].m_flFinalBhopStartTime = GetGameTime();
    g_AiChargers[client].m_bFinalBhopAirborne = false;
    g_AiChargers[client].m_flLastHopSpeed = speed;
    g_AiChargers[client].m_flLastAirVecModifyTime = GetEngineTime();
    stateLog.debugAll("Charger (%N) final hop: dist %.2f, commit %.2f, closing %.2f", client, dist, commitDist, closingSpeed);

    return Plugin_Changed;
}

// ============================================================
// OnExit 函数
// ============================================================
stock void StateCharging_OnExit(int client) {
    stateLog.debugAll("\n========== Charger (%N) State Charging On Exit ===========", client);
    // 不在此处盲清 m_bChargeDelayed：若因未起冲而中止 Charging，保留延迟标记与 m_timestamp 一致；
    // 若已真实起冲，setChargerAbilityCooldown(-1.0)、ability_use 与原生运动态会自动清零。
    g_AiChargers[client].m_bBhopBeforeCharge = false;
    g_AiChargers[client].m_flFinalBhopStartTime = 0.0;
    g_AiChargers[client].m_iBetterTarget = 0;
}
