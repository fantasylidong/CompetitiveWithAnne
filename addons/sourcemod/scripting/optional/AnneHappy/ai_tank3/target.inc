#if defined _ai_tank3_target_included
    #endinput
#endif
#define _ai_tank3_target_included

// =========================================================================
// 目标选择
// l4d_target_override 的前置 detour 会替游戏给 Tank 选目标：候选是 PVS 里的生还者，按到 Tank 眼睛的直线距离排序，
// Tank 条目 wait 为 0、dist 为 150，150 单位外每次调用都重新比一次。高台/梯子附近直线最近的人往往要绕梯子才走得到，
// 站位稍一变目标就在两个人之间来回跳，ChasePath 每换一次就重算路线，Tank 就在梯子口原地转圈。
// left4dhooks 的 L4D2_OnChooseVictim 是 post detour，在 target_override 之后执行，这里拿最终决定权：
// 过滤口径沿用 target_override 的 pinned / incap / safe，排序改成寻路距离，并加换目标粘滞与爬梯冻结。
// =========================================================================

public Action L4D2_OnChooseVictim(int specialInfected, int &curTarget)
{
    if (!g_cvEnable.BoolValue || !isAiTank(specialInfected))
        return Plugin_Continue;

    int tank = specialInfected;
    State_EnsureOwner(tank);

    int chosen = g_cvTargetSelect.BoolValue ? Target_Choose(tank) : Target_ChooseInsteadOfIgnored(tank, curTarget);
    if (chosen <= 0)
    {
        if (IsValidSurvivor(curTarget) && IsPlayerAlive(curTarget))
            g_Tank[tank].victim = GetClientUserId(curTarget);
        return Plugin_Continue;
    }

    g_Tank[tank].victim = GetClientUserId(chosen);
    if (chosen == curTarget)
        return Plugin_Continue;

    curTarget = chosen;
    SITL_CommitVictim(tank, chosen);
    return Plugin_Changed;
}

int Target_GetCurrent(int tank)
{
    int victim = GetClientOfUserId(g_Tank[tank].victim);
    if (!IsValidSurvivor(victim) || !IsPlayerAlive(victim))
        return 0;
    return victim;
}

bool Target_IsIgnored(int tank, int survivor)
{
    if (!g_cvHeadBlockEnable.BoolValue || survivor < 1 || survivor > MaxClients || !IsClientInGame(survivor))
        return false;
    return g_Tank[tank].ignoreUser[survivor] == GetClientUserId(survivor) && g_Tank[tank].ignoreUntil[survivor] > GetEngineTime();
}

void Target_Ignore(int tank, int survivor, float until)
{
    g_Tank[tank].ignoreUser[survivor] = GetClientUserId(survivor);
    g_Tank[tank].ignoreUntil[survivor] = until;
}

void Target_FreezeVictim(int tank, float now)
{
    g_Tank[tank].victimFreezeUntil = now + LADDER_VICTIM_FREEZE;
}

void Target_ReadOverrideOptions(int &pinnedMask, int &incapMode, bool &skipSaferoom)
{
    pinnedMask = TARGET_PINNED_MASK_DEFAULT;
    incapMode = TARGET_INCAP_MODE_DEFAULT;
    skipSaferoom = true;
    if (GetFeatureStatus(FeatureType_Native, "AnneTarget_GetRule") != FeatureStatus_Available)
        return;

    pinnedMask = view_as<int>(AnneTarget_GetRule(ZC_TANK, AnneTargetRule_Pinned));
    incapMode = view_as<int>(AnneTarget_GetRule(ZC_TANK, AnneTargetRule_Incap));
    skipSaferoom = view_as<int>(AnneTarget_GetRule(ZC_TANK, AnneTargetRule_Safe)) != 0;
}

// pinned 位：1=舌头 2=猎人 4=猴子 8=牛，与 target_override 一致
bool Target_IsPinnedByMask(int survivor, int mask)
{
    if ((mask & 1) && GetEntPropEnt(survivor, Prop_Send, "m_tongueOwner") > 0)
        return true;
    if ((mask & 2) && GetEntPropEnt(survivor, Prop_Send, "m_pounceAttacker") > 0)
        return true;
    if ((mask & 4) && GetEntPropEnt(survivor, Prop_Send, "m_jockeyAttacker") > 0)
        return true;
    if ((mask & 8) && (GetEntPropEnt(survivor, Prop_Send, "m_carryAttacker") > 0 || GetEntPropEnt(survivor, Prop_Send, "m_pummelAttacker") > 0))
        return true;
    return false;
}

bool Target_IsVomited(int survivor)
{
    static ConVar fadeDuration;
    if (fadeDuration == null)
        fadeDuration = FindConVar("z_vomit_fade_duration");

    if (GetEntProp(survivor, Prop_Send, "m_glowColorOverride") == -4713783)
        return true;
    float fadeStart = GetEntPropFloat(survivor, Prop_Send, "m_vomitFadeStart");
    return fadeStart != 0.0 && fadeDuration != null && fadeStart + fadeDuration.FloatValue > GetGameTime();
}

int Target_Classify(int tank, int survivor, int pinnedMask, int incapMode, bool skipSaferoom)
{
    if (!IsValidSurvivor(survivor) || !IsPlayerAlive(survivor) || IsClientHanging(survivor) || Target_IsIgnored(tank, survivor))
        return TARGET_TIER_NONE;
    if (skipSaferoom && (L4D_IsInLastCheckpoint(survivor) || L4D_IsInFirstCheckpoint(survivor)))
        return TARGET_TIER_NONE;
    if (pinnedMask != 0 && Target_IsPinnedByMask(survivor, pinnedMask))
        return TARGET_TIER_NONE;
    if (!IsClientIncapped(survivor))
        return TARGET_TIER_REGULAR;
    if (incapMode == 1 || (incapMode == 2 && Target_IsVomited(survivor)))
        return TARGET_TIER_REGULAR;
    // incap 0/3：倒地的人只在没有站着的候选时兜底，避免 Tank 没有目标原地发呆
    return TARGET_TIER_FALLBACK;
}

bool Target_AcquireTravelBudget()
{
    int tick = GetGameTickCount();
    if (g_iTravelBudgetTick == tick)
        return false;
    g_iTravelBudgetTick = tick;
    return true;
}

void Target_ResetTravelJob(int tank)
{
    g_Tank[tank].travelJobStage = TravelJob_Idle;
    g_Tank[tank].travelJobSurvivor = 0;
    g_Tank[tank].travelJobUserId = 0;
    g_Tank[tank].travelJobStraight = 0.0;
    g_Tank[tank].travelJobLower = 0.0;
    g_Tank[tank].travelJobUpper = 0.0;
    g_Tank[tank].travelJobBucketIndex = 0;
    g_Tank[tank].travelJobRefineStep = 0;
}

void Target_CommitTravelRatio(int tank, int survivor, int userId, float ratio, float now)
{
    g_Tank[tank].travelRatio[survivor] = ratio;
    g_Tank[tank].travelUser[survivor] = userId;
    g_Tank[tank].travelTime[survivor] = now;
    Target_ResetTravelJob(tank);
}

// 跨 tick 增量推进当前生还者的分档 + 二分 A* 估距（每 tick 最多推进 TARGET_TRAVEL_STEPS_PER_TICK 步，
// 消除原先单帧最多 11 次同步 L4D2_NavAreaBuildPath 卡顿尖峰；不跨帧缓存 NavArea 指针）。
void Target_StepTravelJob(int tank, float now)
{
    int survivor = g_Tank[tank].travelJobSurvivor;
    int userId = g_Tank[tank].travelJobUserId;
    if (survivor < 1 || survivor > MaxClients || !IsValidSurvivor(survivor) || !IsPlayerAlive(survivor) ||
        IsClientHanging(survivor) || GetClientUserId(survivor) != userId)
    {
        Target_ResetTravelJob(tank);
        return;
    }

    Address tankArea = view_as<Address>(L4D_GetLastKnownArea(tank));
    Address survivorArea = view_as<Address>(L4D_GetLastKnownArea(survivor));
    if (tankArea == Address_Null || survivorArea == Address_Null)
    {
        Target_CommitTravelRatio(tank, survivor, userId, TARGET_TRAVEL_UNKNOWN, now);
        return;
    }

    float straight = g_Tank[tank].travelJobStraight;
    if (tankArea == survivorArea || straight < 1.0)
    {
        Target_CommitTravelRatio(tank, survivor, userId, 1.0, now);
        return;
    }

    int buckets = sizeof(g_fTravelBucketRatios);
    int stepsDone = 0;
    while (stepsDone < TARGET_TRAVEL_STEPS_PER_TICK && g_Tank[tank].travelJobStage != TravelJob_Idle)
    {
        if (g_Tank[tank].travelJobStage == TravelJob_Buckets)
        {
            float limit = 0.0;
            bool hasBucket = false;
            while (g_Tank[tank].travelJobBucketIndex <= buckets)
            {
                int idx = g_Tank[tank].travelJobBucketIndex++;
                limit = idx < buckets ? straight * g_fTravelBucketRatios[idx] : TARGET_TRAVEL_MAX_SEARCH;
                if (limit > TARGET_TRAVEL_MAX_SEARCH)
                    limit = TARGET_TRAVEL_MAX_SEARCH;
                if (limit > g_Tank[tank].travelJobLower)
                {
                    hasBucket = true;
                    break;
                }
            }
            if (!hasBucket)
            {
                Target_CommitTravelRatio(tank, survivor, userId, TARGET_TRAVEL_UNREACHABLE, now);
                return;
            }

            stepsDone++;
            if (L4D2_NavAreaBuildPath(tankArea, survivorArea, limit, TEAM_INFECTED, false))
            {
                g_Tank[tank].travelJobUpper = limit;
                g_Tank[tank].travelJobRefineStep = 0;
                if (g_Tank[tank].travelJobUpper - g_Tank[tank].travelJobLower <= TARGET_TRAVEL_PRECISION)
                {
                    float ratio = ((g_Tank[tank].travelJobLower + g_Tank[tank].travelJobUpper) * 0.5) / straight;
                    Target_CommitTravelRatio(tank, survivor, userId, ratio, now);
                    return;
                }
                g_Tank[tank].travelJobStage = TravelJob_Refine;
            }
            else
            {
                g_Tank[tank].travelJobLower = limit;
                if (g_Tank[tank].travelJobBucketIndex > buckets || limit >= TARGET_TRAVEL_MAX_SEARCH)
                {
                    Target_CommitTravelRatio(tank, survivor, userId, TARGET_TRAVEL_UNREACHABLE, now);
                    return;
                }
            }
        }
        else if (g_Tank[tank].travelJobStage == TravelJob_Refine)
        {
            if (g_Tank[tank].travelJobRefineStep >= TARGET_TRAVEL_REFINE_STEPS ||
                g_Tank[tank].travelJobUpper - g_Tank[tank].travelJobLower <= TARGET_TRAVEL_PRECISION)
            {
                float ratio = ((g_Tank[tank].travelJobLower + g_Tank[tank].travelJobUpper) * 0.5) / straight;
                Target_CommitTravelRatio(tank, survivor, userId, ratio, now);
                return;
            }

            float mid = (g_Tank[tank].travelJobLower + g_Tank[tank].travelJobUpper) * 0.5;
            g_Tank[tank].travelJobRefineStep++;
            stepsDone++;
            if (L4D2_NavAreaBuildPath(tankArea, survivorArea, mid, TEAM_INFECTED, false))
                g_Tank[tank].travelJobUpper = mid;
            else
                g_Tank[tank].travelJobLower = mid;

            if (g_Tank[tank].travelJobRefineStep >= TARGET_TRAVEL_REFINE_STEPS ||
                g_Tank[tank].travelJobUpper - g_Tank[tank].travelJobLower <= TARGET_TRAVEL_PRECISION)
            {
                float ratio = ((g_Tank[tank].travelJobLower + g_Tank[tank].travelJobUpper) * 0.5) / straight;
                Target_CommitTravelRatio(tank, survivor, userId, ratio, now);
                return;
            }
        }
        else
        {
            Target_ResetTravelJob(tank);
            return;
        }
    }
}

// 每 tick 由 OnPlayerRunCmd 调用：若有进行中的跨 tick 估距任务则继续推进 2 步，
// 否则给这只 Tank 最久没更新的一个生还者建立新任务；全插件每 tick 最多消耗 1 次预算（<=2 步 A*）。
// 人在空中/梯子上时最后所在的 nav 不代表现在的位置，跳过，保留上一次结果
void Target_RefreshTravel(int tank, const float tankPos[3])
{
    float now = GetEngineTime();
    if (g_Tank[tank].travelJobStage != TravelJob_Idle)
    {
        int jobSurvivor = g_Tank[tank].travelJobSurvivor;
        if (jobSurvivor < 1 || jobSurvivor > MaxClients || !IsValidSurvivor(jobSurvivor) ||
            !IsPlayerAlive(jobSurvivor) || IsClientHanging(jobSurvivor) ||
            GetClientUserId(jobSurvivor) != g_Tank[tank].travelJobUserId)
        {
            Target_ResetTravelJob(tank);
        }
        else
        {
            if (!Target_AcquireTravelBudget())
                return;
            Target_StepTravelJob(tank, now);
            return;
        }
    }

    int stalest = 0;
    float stalestAge = 0.0;
    for (int survivor = 1; survivor <= MaxClients; survivor++)
    {
        if (!IsValidSurvivor(survivor) || !IsPlayerAlive(survivor) || IsClientHanging(survivor))
            continue;
        if (!IsClientOnGround(survivor) || GetEntityMoveType(survivor) == MOVETYPE_LADDER)
            continue;

        float age = 1.0e9;
        if (g_Tank[tank].travelUser[survivor] == GetClientUserId(survivor))
        {
            age = now - g_Tank[tank].travelTime[survivor];
            float interval = g_Tank[tank].travelRatio[survivor] < 0.0 ? TARGET_TRAVEL_UNREACHABLE_RETRY : TARGET_TRAVEL_CACHE_TIME;
            if (age < interval)
                continue;
        }
        if (stalest == 0 || age > stalestAge)
        {
            stalest = survivor;
            stalestAge = age;
        }
    }
    if (stalest == 0 || !Target_AcquireTravelBudget())
        return;

    int userId = GetClientUserId(stalest);
    Address tankArea = view_as<Address>(L4D_GetLastKnownArea(tank));
    Address survivorArea = view_as<Address>(L4D_GetLastKnownArea(stalest));
    if (tankArea == Address_Null || survivorArea == Address_Null)
    {
        Target_CommitTravelRatio(tank, stalest, userId, TARGET_TRAVEL_UNKNOWN, now);
        return;
    }

    float survivorPos[3];
    GetClientAbsOrigin(stalest, survivorPos);
    float straight = GetVectorDistance(tankPos, survivorPos);
    if (tankArea == survivorArea || straight < 1.0)
    {
        Target_CommitTravelRatio(tank, stalest, userId, 1.0, now);
        return;
    }

    g_Tank[tank].travelJobStage = TravelJob_Buckets;
    g_Tank[tank].travelJobSurvivor = stalest;
    g_Tank[tank].travelJobUserId = userId;
    g_Tank[tank].travelJobStraight = straight;
    g_Tank[tank].travelJobLower = straight;
    g_Tank[tank].travelJobUpper = 0.0;
    g_Tank[tank].travelJobBucketIndex = 0;
    g_Tank[tank].travelJobRefineStep = 0;
    Target_StepTravelJob(tank, now);
}

// 得分 = 当前直线距离 × 绕路系数。绕路系数反映路线弯不弯，隔 0.5 秒重算；两次重算之间得分跟着直线距离实时变化，
// 不会拿旧距离去比。还没有估距结果时按直线距离，走不到的人加罚分
float Target_GetScore(int tank, int survivor, const float tankPos[3])
{
    float survivorPos[3];
    GetClientAbsOrigin(survivor, survivorPos);
    float straight = GetVectorDistance(tankPos, survivorPos);

    float score = straight;
    if (g_Tank[tank].travelUser[survivor] == GetClientUserId(survivor))
    {
        float ratio = g_Tank[tank].travelRatio[survivor];
        if (ratio == TARGET_TRAVEL_UNREACHABLE)
            score = straight + TARGET_UNREACHABLE_PENALTY;
        else if (ratio > 1.0)
            score = straight * ratio;
    }
    // 估距相近时直线近的优先
    score += straight * 0.01;
    if (Target_IsVomited(survivor))
        score *= TARGET_VOMIT_SCORE_MULT;
    return score;
}

int Target_Choose(int tank)
{
    int pinnedMask, incapMode;
    bool skipSaferoom;
    Target_ReadOverrideOptions(pinnedMask, incapMode, skipSaferoom);

    float tankPos[3];
    GetClientAbsOrigin(tank, tankPos);
    float now = GetEngineTime();

    int current = Target_GetCurrent(tank);
    int currentTier = TARGET_TIER_NONE;
    float currentScore = 0.0;
    int best = -1;
    int bestTier = TARGET_TIER_NONE;
    float bestScore = 0.0;
    for (int survivor = 1; survivor <= MaxClients; survivor++)
    {
        int tier = Target_Classify(tank, survivor, pinnedMask, incapMode, skipSaferoom);
        if (tier == TARGET_TIER_NONE)
            continue;

        float score = Target_GetScore(tank, survivor, tankPos);
        if (survivor == current)
        {
            currentTier = tier;
            currentScore = score;
        }
        if (best == -1 || tier < bestTier || (tier == bestTier && score < bestScore))
        {
            best = survivor;
            bestTier = tier;
            bestScore = score;
        }
    }

    if (best == -1)
        return -1;

    // 当前目标仍然有效且与最优候选同一层时才考虑粘滞；当前目标失效或降为倒地兜底层时立即换
    if (currentTier != TARGET_TIER_NONE && currentTier == bestTier)
    {
        if (current == best || now < g_Tank[tank].victimFreezeUntil)
            return current;
        if (bestScore > currentScore * g_cvTargetSwitchRatio.FloatValue || currentScore - bestScore < g_cvTargetSwitchGain.FloatValue)
            return current;
    }

    if (best != current)
    {
        if (log != null)
            log.debugAll("%N victim -> %N (score %.0f, previous %.0f, tier %d)", tank, best, bestScore, currentScore, bestTier);
    }
    return best;
}

// ai_tank3_target_select 0：排序交给 target_override/原生，只保证被反头顶卡屏蔽的人会被换掉
int Target_ChooseInsteadOfIgnored(int tank, int gameChoice)
{
    if (!IsValidSurvivor(gameChoice) || !IsPlayerAlive(gameChoice) || !Target_IsIgnored(tank, gameChoice))
        return -1;

    int pinnedMask, incapMode;
    bool skipSaferoom;
    Target_ReadOverrideOptions(pinnedMask, incapMode, skipSaferoom);

    float tankPos[3];
    GetClientAbsOrigin(tank, tankPos);
    int best = -1;
    int bestTier = TARGET_TIER_NONE;
    float bestDist = 0.0;
    for (int survivor = 1; survivor <= MaxClients; survivor++)
    {
        int tier = Target_Classify(tank, survivor, pinnedMask, incapMode, skipSaferoom);
        if (tier == TARGET_TIER_NONE)
            continue;

        float survivorPos[3];
        GetClientAbsOrigin(survivor, survivorPos);
        float dist = GetVectorDistance(tankPos, survivorPos);
        if (best == -1 || tier < bestTier || (tier == bestTier && dist < bestDist))
        {
            best = survivor;
            bestTier = tier;
            bestDist = dist;
        }
    }
    return best;
}

bool Target_HasAlternative(int tank, int blocked)
{
    int pinnedMask, incapMode;
    bool skipSaferoom;
    Target_ReadOverrideOptions(pinnedMask, incapMode, skipSaferoom);
    for (int survivor = 1; survivor <= MaxClients; survivor++)
    {
        if (survivor != blocked && Target_Classify(tank, survivor, pinnedMask, incapMode, skipSaferoom) != TARGET_TIER_NONE)
            return true;
    }
    return false;
}

bool Target_IsVisible(int tank, int target, const float targetPos[3])
{
    float now = GetEngineTime();
    int userId = GetClientUserId(target);
    if (g_Tank[tank].visUser == userId && now - g_Tank[tank].visTime < VISIBILITY_CACHE_TIME)
        return g_Tank[tank].visResult;

    float point[3];
    point = targetPos;
    // 连跳侧移会把视角带离目标，这段时间只查遮挡，否则目标绕到侧面就会停止直追和反向刹车。
    bool visible = L4D2_IsVisibleToPlayer(tank, TEAM_INFECTED, AIPathMovement_GetSightModifiers(tank), 0, point);
    g_Tank[tank].visUser = userId;
    g_Tank[tank].visTime = now;
    g_Tank[tank].visResult = visible;
    return visible;
}
