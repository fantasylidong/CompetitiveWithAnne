#if defined _ai_tank3_hit_prop_included
    #endinput
#endif
#define _ai_tank3_hit_prop_included

// =========================================================================
// AnneTankHitProp：AI Tank 主动打铁战术状态机
//   1. 零 100Hz 全图扫描：通过 OnMapStart/round_start 一次性建表 +
//      OnEntityCreated/OnEntityDestroyed 维护紧凑高价值 100 血铁器表（EntRef 防复用）。
//   2. 顺路几何与可达评估（0.30s 节流）：
//      共享黑板 AnneAI_PredictTargetPos 预测目标位置 -> 铁器到目标无墙射线 ->
//      TR_ClipCurrentRayToEntity 精准求背面接触点退后 44u -> Tank Hull 防卡墙检 ->
//      anne_spawn_accel NavGraph 寻路距离顺路校验（optional 降级）。
//   3. 原生 Actions 子状态机（ActionsManager.Create + SuspendFor），100% 走原生
//      ILocomotion::Approach + 原生 IN_ATTACK -> CTankClaw::DoSwing 物理推力，绝不作弊改速。
// =========================================================================

// -------------------------------------------------------------------------
// 高价值 100 血铁器识别与缓存表
// -------------------------------------------------------------------------

bool HitProp_IsClassCandidate(const char[] classname)
{
    if (classname[0] != 'p')
        return false;
    return strncmp(classname, "prop_physics", 12, false) == 0 ||
        strcmp(classname, "physics_prop", false) == 0 ||
        strcmp(classname, "prop_car_alarm", false) == 0;
}

float HitProp_GetMass(int entity)
{
    if (GetFeatureStatus(FeatureType_Native, "L4D_GetMass") == FeatureStatus_Available)
        return L4D_GetMass(entity);
    return 0.0;
}

void HitProp_GetWorldCenter(int entity, float center[3])
{
    if (GetFeatureStatus(FeatureType_Native, "L4D_GetEntityWorldSpaceCenter") == FeatureStatus_Available)
    {
        L4D_GetEntityWorldSpaceCenter(entity, center);
        return;
    }

    float origin[3], mins[3], maxs[3];
    GetEntPropVector(entity, Prop_Send, "m_vecOrigin", origin);
    if (HasEntProp(entity, Prop_Send, "m_vecMins") && HasEntProp(entity, Prop_Send, "m_vecMaxs"))
    {
        GetEntPropVector(entity, Prop_Send, "m_vecMins", mins);
        GetEntPropVector(entity, Prop_Send, "m_vecMaxs", maxs);
        center[0] = origin[0] + (mins[0] + maxs[0]) * 0.5;
        center[1] = origin[1] + (mins[1] + maxs[1]) * 0.5;
        center[2] = origin[2] + (mins[2] + maxs[2]) * 0.5;
    }
    else
    {
        center = origin;
    }
}

// 严格匹配 m_hasTankGlow == 1 或 prop_car_alarm，且符合 Anne 100 血铁器白名单或 >=500 质量重物；
// 显式排除 Anne 中仅 8 血的 handtruck 与各类低伤碎片。
bool HitProp_IsHighValueProp(int entity, bool &isAlarmCar)
{
    isAlarmCar = false;
    if (entity <= MaxClients || !IsValidEntity(entity))
        return false;

    char classname[32];
    GetEntityClassname(entity, classname, sizeof(classname));
    if (!HitProp_IsClassCandidate(classname))
        return false;

    if (HasEntProp(entity, Prop_Send, "m_nSolidType") && GetEntProp(entity, Prop_Send, "m_nSolidType") == 0)
        return false;

    isAlarmCar = strcmp(classname, "prop_car_alarm", false) == 0;
    if (!isAlarmCar)
    {
        if (!HasEntProp(entity, Prop_Send, "m_hasTankGlow") || GetEntProp(entity, Prop_Send, "m_hasTankGlow", 1) == 0)
            return false;
    }

    char model[PLATFORM_MAX_PATH];
    GetEntPropString(entity, Prop_Data, "m_ModelName", model, sizeof(model));
    ReplaceString(model, sizeof(model), "\\", "/", false);

    // 明确排除 Anne 仅 8 血的 handtruck 与低伤碎片/非 100 血杂物
    if (StrContains(model, "handtruck.mdl", false) != -1 ||
        StrContains(model, "brickpallets_break", false) != -1 ||
        StrContains(model, "boat_smash_break", false) != -1 ||
        StrContains(model, "concretepiller01_dm01", false) != -1 ||
        StrContains(model, "ibeam_breakable01", false) != -1 ||
        StrContains(model, "forklift_brokenfork", false) != -1)
        return false;

    if (isAlarmCar)
        return true;

    // l4d2_hittable_control 高价值 100 血铁器白名单
    if (StrContains(model, "cara_", false) != -1 ||
        StrContains(model, "taxi_", false) != -1 ||
        StrContains(model, "police_car", false) != -1 ||
        StrContains(model, "utility_truck", false) != -1 ||
        StrEqual(model, "models/props_vehicles/van.mdl", false) ||
        StrEqual(model, "models/props_fairgrounds/bumpercar.mdl", false) ||
        StrContains(model, "dumpster", false) != -1 ||
        StrEqual(model, "models/props/cs_assault/forklift.mdl", false) ||
        StrContains(model, "forklift_brokenlift", false) != -1 ||
        StrEqual(model, "models/props_foliage/swamp_fallentree01_bare.mdl", false) ||
        StrEqual(model, "models/props_foliage/tree_trunk_fallen.mdl", false) ||
        StrEqual(model, "models/props_unique/haybails_single.mdl", false) ||
        StrEqual(model, "models/props_vehicles/airport_baggage_cart2.mdl", false) ||
        StrEqual(model, "models/sblitz/field_equipment_cart.mdl", false) ||
        StrEqual(model, "models/props_vehicles/generatortrailer01.mdl", false) ||
        StrEqual(model, "models/props/cs_militia/militiarock01.mdl", false) ||
        StrContains(model, "atlas_break_ball.mdl", false) != -1 ||
        StrEqual(model, "models/props_diescraper/statue_break_ball.mdl", false))
    {
        return true;
    }

    // 血腥收获结局 100 血沙发（需 targetname == hittable_chair_l4d1）
    if (StrEqual(model, "models/props_interiors/sofa_chair02.mdl", false))
    {
        char targetName[64];
        GetEntPropString(entity, Prop_Data, "m_iName", targetName, sizeof(targetName));
        if (StrEqual(targetName, "hittable_chair_l4d1", false))
            return true;
    }

    // 未列举但具备 Tank 高亮且质量 >= 500 的重型 prop_physics
    return HitProp_GetMass(entity) >= HITPROP_HEAVY_MASS_MIN;
}

void HitProp_ClearCache()
{
    if (g_hHitProps != null)
        g_hHitProps.Clear();
    g_bHitPropsBuilt = false;
}

int HitProp_FindCacheIndexByRef(int entRef)
{
    if (g_hHitProps == null || entRef == INVALID_ENT_REFERENCE)
        return -1;

    int count = g_hHitProps.Length;
    CachedHitProp entry;
    for (int i = 0; i < count; i++)
    {
        g_hHitProps.GetArray(i, entry);
        if (entry.entRef == entRef)
            return i;
    }
    return -1;
}

void HitProp_TryRegisterEntity(int entity)
{
    bool isAlarmCar;
    if (!HitProp_IsHighValueProp(entity, isAlarmCar))
        return;

    int ref = EntIndexToEntRef(entity);
    if (ref == INVALID_ENT_REFERENCE)
        return;

    if (g_hHitProps == null)
        g_hHitProps = new ArrayList(sizeof(CachedHitProp));

    if (HitProp_FindCacheIndexByRef(ref) != -1)
        return;

    CachedHitProp entry;
    entry.entRef = ref;
    entry.cooldownUntil = 0.0;
    entry.blacklistUntil = 0.0;
    entry.isAlarmCar = isAlarmCar;
    g_hHitProps.PushArray(entry);
}

void HitProp_RebuildCache()
{
    if (g_hHitProps == null)
        g_hHitProps = new ArrayList(sizeof(CachedHitProp));
    else
        g_hHitProps.Clear();

    int entity = -1;
    while ((entity = FindEntityByClassname(entity, "prop_physics*")) != -1)
        HitProp_TryRegisterEntity(entity);

    entity = -1;
    while ((entity = FindEntityByClassname(entity, "physics_prop")) != -1)
        HitProp_TryRegisterEntity(entity);

    entity = -1;
    while ((entity = FindEntityByClassname(entity, "prop_car_alarm")) != -1)
        HitProp_TryRegisterEntity(entity);

    g_bHitPropsBuilt = true;
}

void HitProp_FrameRebuildCache(any data)
{
    if (!g_bMapStarted)
        return;
    HitProp_RebuildCache();
    Inferno_RebuildCache();
}

void HitProp_OnSpawnPost(int entity)
{
    if (!g_bMapStarted || entity <= MaxClients || !IsValidEntity(entity))
        return;
    HitProp_TryRegisterEntity(entity);
}

void HitProp_RemoveEntity(int entity)
{
    if (g_hHitProps == null || entity <= MaxClients)
        return;

    int ref = EntIndexToEntRef(entity);
    CachedHitProp entry;
    for (int i = g_hHitProps.Length - 1; i >= 0; i--)
    {
        g_hHitProps.GetArray(i, entry);
        int idx = EntRefToEntIndex(entry.entRef);
        if (entry.entRef == ref || idx == INVALID_ENT_REFERENCE || idx == entity || !IsValidEntity(idx))
            g_hHitProps.Erase(i);
    }
}

void HitProp_MarkCooldown(int entRef, float duration)
{
    int idx = HitProp_FindCacheIndexByRef(entRef);
    if (idx == -1)
        return;

    CachedHitProp entry;
    g_hHitProps.GetArray(idx, entry);
    float until = GetEngineTime() + duration;
    if (until > entry.cooldownUntil)
        entry.cooldownUntil = until;
    g_hHitProps.SetArray(idx, entry);
}

void HitProp_MarkBlacklist(int entRef, float duration)
{
    int idx = HitProp_FindCacheIndexByRef(entRef);
    if (idx == -1)
        return;

    CachedHitProp entry;
    g_hHitProps.GetArray(idx, entry);
    float until = GetEngineTime() + duration;
    if (until > entry.blacklistUntil)
        entry.blacklistUntil = until;
    g_hHitProps.SetArray(idx, entry);
}

// -------------------------------------------------------------------------
// 几何射线、目标预测、背面 44u 击打点、Tank Hull 检测与 Nav 顺路评估
// -------------------------------------------------------------------------

void HitProp_PredictTargetPos(int target, float propToTargetDist, float outPos[3])
{
    float leadSec = propToTargetDist / 750.0;
    if (leadSec < 0.15)
        leadSec = 0.15;
    else if (leadSec > 0.65)
        leadSec = 0.65;

    if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY) &&
        GetFeatureStatus(FeatureType_Native, "AnneAI_PredictTargetPos") == FeatureStatus_Available &&
        AnneAI_PredictTargetPos(target, leadSec, outPos))
    {
        return;
    }

    // 黑板未加载时优雅降级取目标当前坐标
    GetClientAbsOrigin(target, outPos);
}

bool HitProp_FilterNone(int entity, int contentsMask, any data)
{
    return false;
}

bool HitProp_PathWallFilter(int entity, int contentsMask, any prop)
{
    if (entity == 0)
        return true;
    if (entity == prop || (entity >= 1 && entity <= MaxClients) || !IsValidEntity(entity))
        return false;

    char cls[32];
    GetEntityClassname(entity, cls, sizeof(cls));
    if (strcmp(cls, "infected", false) == 0 || strcmp(cls, "witch", false) == 0 ||
        strcmp(cls, "tank_rock", false) == 0 || StrContains(cls, "trigger_", false) == 0 ||
        strcmp(cls, "func_illusionary", false) == 0 || strcmp(cls, "prop_car_glass", false) == 0)
        return false;
    return true;
}

bool HitProp_GroundFilter(int entity, int contentsMask, any prop)
{
    if (entity == 0)
        return true;
    if (entity == prop || (entity >= 1 && entity <= MaxClients) || !IsValidEntity(entity))
        return false;

    char cls[32];
    GetEntityClassname(entity, cls, sizeof(cls));
    if (strcmp(cls, "infected", false) == 0 || strcmp(cls, "witch", false) == 0 ||
        StrContains(cls, "trigger_", false) == 0 || strcmp(cls, "prop_car_glass", false) == 0)
        return false;
    return true;
}

bool HitProp_HullFilter(int entity, int contentsMask, any tank)
{
    if (entity == 0)
        return true;
    if (entity == tank || !IsValidEntity(entity))
        return false;
    if (entity >= 1 && entity <= MaxClients)
        return false;

    char cls[32];
    GetEntityClassname(entity, cls, sizeof(cls));
    if (strcmp(cls, "infected", false) == 0 || strcmp(cls, "witch", false) == 0 ||
        StrContains(cls, "trigger_", false) == 0)
        return false;
    return true;
}

bool HitProp_IsPropToTargetClear(int prop, const float propCenter[3], const float targetPred[3])
{
    float targetMid[3];
    targetMid = targetPred;
    targetMid[2] += 40.0;

    Handle tr = TR_TraceRayFilterEx(propCenter, targetMid, MASK_SHOT, RayType_EndPoint, HitProp_PathWallFilter, prop);
    bool clear = !TR_DidHit(tr);
    delete tr;
    return clear;
}

bool HitProp_ComputeStrikeGeometry(int tank, int prop, const float tankPos[3], const float propCenter[3],
    const float targetPred[3], float outAimDir[3], float outBackSurface[3], float outStrikePos[3], bool checkHull = true)
{
    MakeVectorFromPoints(propCenter, targetPred, outAimDir);
    outAimDir[2] = 0.0;
    if (!AIPathMovement_NormalizeHorizontal(outAimDir))
        return false;

    // 从 propCenter - dir * 180 向 propCenter 射射线并调 TR_ClipCurrentRayToEntity 精准求背面表面接触点
    float rayStart[3];
    rayStart[0] = propCenter[0] - outAimDir[0] * HITPROP_BACK_RAY_DIST;
    rayStart[1] = propCenter[1] - outAimDir[1] * HITPROP_BACK_RAY_DIST;
    rayStart[2] = propCenter[2];

    TR_TraceRayFilter(rayStart, propCenter, MASK_ALL, RayType_EndPoint, HitProp_FilterNone, 0);
    TR_ClipCurrentRayToEntity(MASK_ALL, prop);
    if (TR_StartSolid())
    {
        // 超长货车/倒木沿长轴半长可能接近 180u，退至 240u 重试一次
        rayStart[0] = propCenter[0] - outAimDir[0] * 240.0;
        rayStart[1] = propCenter[1] - outAimDir[1] * 240.0;
        rayStart[2] = propCenter[2];
        TR_TraceRayFilter(rayStart, propCenter, MASK_ALL, RayType_EndPoint, HitProp_FilterNone, 0);
        TR_ClipCurrentRayToEntity(MASK_ALL, prop);
    }
    if (!TR_DidHit() || TR_StartSolid())
        return false;
    TR_GetEndPosition(outBackSurface);

    // 沿反方向退后 44u 得击打站位，防止触发 l4d_prop_touching_rules MovePropAway 或顶上车顶
    outStrikePos[0] = outBackSurface[0] - outAimDir[0] * HITPROP_BACK_OFFSET;
    outStrikePos[1] = outBackSurface[1] - outAimDir[1] * HITPROP_BACK_OFFSET;

    // 探测击打点下方真实地面 Z
    float gStart[3], gEnd[3];
    gStart[0] = outStrikePos[0];
    gStart[1] = outStrikePos[1];
    gStart[2] = (propCenter[2] > tankPos[2] ? propCenter[2] : tankPos[2]) + 36.0;
    gEnd[0] = outStrikePos[0];
    gEnd[1] = outStrikePos[1];
    gEnd[2] = tankPos[2] - 80.0;

    Handle gTrace = TR_TraceRayFilterEx(gStart, gEnd, MASK_PLAYERSOLID, RayType_EndPoint, HitProp_GroundFilter, prop);
    bool hitGround = TR_DidHit(gTrace) && !TR_StartSolid(gTrace);
    float groundPos[3];
    if (hitGround)
        TR_GetEndPosition(groundPos);
    delete gTrace;

    if (!hitGround || FloatAbs(groundPos[2] - tankPos[2]) > 72.0)
        return false;
    outStrikePos[2] = groundPos[2];

    if (checkHull)
    {
        float mins[3], maxs[3], hStart[3], hEnd[3];
        GetClientMins(tank, mins);
        GetClientMaxs(tank, maxs);
        hStart = outStrikePos;
        hStart[2] += 8.0;
        hEnd = hStart;
        hEnd[2] += 2.0;

        Handle hTrace = TR_TraceHullFilterEx(hStart, hEnd, mins, maxs, MASK_PLAYERSOLID, HitProp_HullFilter, tank);
        bool blocked = TR_StartSolid(hTrace) || TR_DidHit(hTrace);
        delete hTrace;
        if (blocked)
            return false;
    }

    return true;
}

bool HitProp_IsSpawnAccelReady()
{
    return LibraryExists(ANNE_SPAWN_ACCEL_LIBRARY) &&
        GetFeatureStatus(FeatureType_Native, "AnneSpawn_IsActive") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "AnneSpawn_NavGraphGetPathDistance") == FeatureStatus_Available &&
        AnneSpawn_IsActive();
}

// 复用 anne_spawn_accel（optional 降级 L4D2_NavAreaBuildPath）确认 strikePos 真实可达且顺路
bool HitProp_EvaluateNavOnRoute(int tank, int target, const float tankPos[3], const float strikePos[3],
    const float targetPred[3], float &outNavToStrike)
{
    Address tankArea = view_as<Address>(L4D_GetLastKnownArea(tank));
    Address strikeArea = view_as<Address>(L4D_GetNearestNavArea(strikePos, 96.0, false, false, true, TEAM_INFECTED));
    Address targetArea = view_as<Address>(L4D_GetLastKnownArea(target));
    if (tankArea == Address_Null || strikeArea == Address_Null || targetArea == Address_Null)
        return false;

    float straightToStrike = GetVectorDistance(tankPos, strikePos);
    float straightToTarget = GetVectorDistance(tankPos, targetPred);
    if (straightToStrike > HITPROP_MAX_NAV_DIST)
        return false;

    float maxRatioAllowed = straightToStrike * HITPROP_MAX_NAV_STRAIGHT_RATIO;
    if (maxRatioAllowed < 96.0)
        maxRatioAllowed = 96.0;
    float maxStrikePath = maxRatioAllowed < HITPROP_MAX_NAV_DIST ? maxRatioAllowed : HITPROP_MAX_NAV_DIST;

    bool accelReady = HitProp_IsSpawnAccelReady();
    int tankNavId = L4D_GetNavAreaID(tankArea);
    int strikeNavId = L4D_GetNavAreaID(strikeArea);
    int targetNavId = L4D_GetNavAreaID(targetArea);

    // 1. 计算 tank -> strikePos 真实 Nav 距离
    if (tankArea == strikeArea)
    {
        outNavToStrike = straightToStrike;
    }
    else
    {
        bool strikeKnown = false;
        if (accelReady && tankNavId > 0 && strikeNavId > 0)
        {
            float navDist = 0.0;
            int rc = AnneSpawn_NavGraphGetPathDistance(tankNavId, strikeNavId, HITPROP_MAX_NAV_DIST, TEAM_INFECTED, false, navDist);
            if (rc == 0)
                return false;
            if (rc == 1)
            {
                outNavToStrike = navDist;
                strikeKnown = true;
            }
            else if (GetFeatureStatus(FeatureType_Native, "AnneSpawn_PathExists") == FeatureStatus_Available)
            {
                int qLen = RoundToCeil(maxStrikePath / 64.0) * 64;
                if (!AnneSpawn_PathExists(strikeArea, strikeNavId, tankArea, tankNavId, maxStrikePath, qLen, TEAM_INFECTED, false, true))
                    return false;
                outNavToStrike = straightToStrike;
                strikeKnown = true;
            }
        }

        if (!strikeKnown)
        {
            if (!L4D2_NavAreaBuildPath(tankArea, strikeArea, maxStrikePath, TEAM_INFECTED, false))
                return false;
            outNavToStrike = straightToStrike;
        }
    }

    if (outNavToStrike > HITPROP_MAX_NAV_DIST)
        return false;
    if (straightToStrike > 48.0 && outNavToStrike > straightToStrike * HITPROP_MAX_NAV_STRAIGHT_RATIO)
        return false;

    // 2. 计算 tank -> target 真实 Nav 距离，校验顺路比 <= 0.75
    float navToTarget = straightToTarget;
    if (tankArea != targetArea)
    {
        bool targetKnown = false;
        if (accelReady && tankNavId > 0 && targetNavId > 0)
        {
            float d = 0.0;
            int rc = AnneSpawn_NavGraphGetPathDistance(tankNavId, targetNavId, 2000.0, TEAM_INFECTED, false, d);
            if (rc == 1 && d > 0.0)
            {
                navToTarget = d;
                targetKnown = true;
            }
        }
        if (!targetKnown && g_Tank[tank].travelUser[target] == GetClientUserId(target) && g_Tank[tank].travelRatio[target] > 1.0)
            navToTarget = straightToTarget * g_Tank[tank].travelRatio[target];
    }

    return navToTarget > 1.0 && outNavToStrike <= navToTarget * HITPROP_MAX_NAV_TARGET_RATIO;
}

void HitProp_BuildAimAngles(int tank, const float aimDir[3], const float propCenter[3], float outAngles[3], int prop = -1)
{
    float tankEye[3];
    GetClientEyePosition(tank, tankEye);

    float yaw = RadToDeg(ArcTangent2(aimDir[1], aimDir[0]));
    float dh = AIPathMovement_GetDistance2D(tankEye, propCenter);
    float dz = propCenter[2] - tankEye[2];
    float pitch = dh > 1.0 ? RadToDeg(ArcTangent2(-dz, dh)) : 0.0;
    if (pitch > HITPROP_PITCH_CLAMP)
        pitch = HITPROP_PITCH_CLAMP;
    else if (pitch < -HITPROP_PITCH_CLAMP)
        pitch = -HITPROP_PITCH_CLAMP;

    outAngles[0] = pitch;
    outAngles[1] = yaw;
    outAngles[2] = 0.0;

    // 窄铁器防擦边：若沿纯平行 aimDir 挥拳射线擦边未命中铁器，在 25° 内微调朝向铁器质心
    if (prop > MaxClients && IsValidEntity(prop))
    {
        float fwd[3], probeEnd[3];
        GetAngleVectors(outAngles, fwd, NULL_VECTOR, NULL_VECTOR);
        float reach = g_fTankSwingRange > 50.0 ? (g_fTankSwingRange + 8.0) : 80.0;
        probeEnd[0] = tankEye[0] + fwd[0] * reach;
        probeEnd[1] = tankEye[1] + fwd[1] * reach;
        probeEnd[2] = tankEye[2] + fwd[2] * reach;

        TR_TraceRayFilter(tankEye, probeEnd, MASK_ALL, RayType_EndPoint, HitProp_FilterNone, 0);
        TR_ClipCurrentRayToEntity(MASK_ALL, prop);
        if (!TR_DidHit())
        {
            float toCenter[3];
            MakeVectorFromPoints(tankEye, propCenter, toCenter);
            if (AIPathMovement_NormalizeHorizontal(toCenter))
            {
                float centerYaw = RadToDeg(ArcTangent2(toCenter[1], toCenter[0]));
                float delta = angleNormalize(centerYaw - yaw);
                if (delta > 25.0)
                    delta = 25.0;
                else if (delta < -25.0)
                    delta = -25.0;
                outAngles[1] = angleNormalize(yaw + delta);
            }
        }
    }
}

// -------------------------------------------------------------------------
// 候选评估与 AnneTankHitProp 原生子状态机创建
// -------------------------------------------------------------------------

bool HitProp_IsValidTarget(int survivor)
{
    return IsValidSurvivor(survivor) && IsPlayerAlive(survivor) &&
        !IsClientIncapped(survivor) && !IsClientHanging(survivor);
}

BehaviorAction HitProp_TryCreateAction(int tank, const float tankPos[3], float now)
{
    if (!g_cvHitProp.BoolValue || !Actions_IsAvailable() || !Actions_HasLocomotion())
        return INVALID_ACTION;
    if (now < g_TankHitProp[tank].nextEvalTime)
        return INVALID_ACTION;
    g_TankHitProp[tank].nextEvalTime = now + HITPROP_EVAL_INTERVAL;

    if (!g_bHitPropsBuilt)
        HitProp_RebuildCache();
    if (g_hHitProps == null || g_hHitProps.Length == 0)
        return INVALID_ACTION;

    // 贴脸有站立可见生还时直接平拳，不去绕铁
    float closeDist;
    if (Reflex_FindClosestVisibleSurvivor(tank, tankPos, HITPROP_CLOSE_SURVIVOR_DIST + 20.0, closeDist) > 0)
        return INVALID_ACTION;

    int target = Target_GetCurrent(tank);
    if (!HitProp_IsValidTarget(target))
        return INVALID_ACTION;

    float targetNowPos[3];
    GetClientAbsOrigin(target, targetNowPos);

    int bestRef = INVALID_ENT_REFERENCE;
    float bestScore = 1.0e9;
    float bestPropCenter[3], bestBackSurface[3], bestStrikePos[3], bestAimDir[3];

    CachedHitProp entry;
    for (int i = g_hHitProps.Length - 1; i >= 0; i--)
    {
        g_hHitProps.GetArray(i, entry);
        int prop = EntRefToEntIndex(entry.entRef);
        if (prop == INVALID_ENT_REFERENCE || !IsValidEntity(prop))
        {
            g_hHitProps.Erase(i);
            continue;
        }
        if (now < entry.cooldownUntil || now < entry.blacklistUntil)
            continue;

        // 筛选静止或低速铁器（vel < 80）
        float propVel[3];
        GetEntPropVector(prop, Prop_Data, "m_vecAbsVelocity", propVel);
        if (GetVectorLength(propVel) >= HITPROP_MAX_PROP_SPEED)
            continue;

        float propCenter[3];
        HitProp_GetWorldCenter(prop, propCenter);

        float distTankProp = GetVectorDistance(tankPos, propCenter);
        if (distTankProp > HITPROP_MAX_TANK_DIST || FloatAbs(propCenter[2] - tankPos[2]) > HITPROP_MAX_Z_DIFF)
            continue;

        float roughTargetDist = GetVectorDistance(propCenter, targetNowPos);
        if (roughTargetDist < HITPROP_MIN_TARGET_DIST * 0.7 || roughTargetDist > HITPROP_MAX_TARGET_DIST * 1.25)
            continue;

        float targetPred[3];
        HitProp_PredictTargetPos(target, roughTargetDist, targetPred);
        float propToTarget = GetVectorDistance(propCenter, targetPred);
        if (propToTarget < HITPROP_MIN_TARGET_DIST || propToTarget > HITPROP_MAX_TARGET_DIST)
            continue;

        // 1 条射线验证铁器 -> 目标无墙体阻挡
        if (!HitProp_IsPropToTargetClear(prop, propCenter, targetPred))
            continue;

        // 求背面 44u 击打点 + 1 次 Tank Hull 防卡墙检
        float aimDir[3], backSurface[3], strikePos[3];
        if (!HitProp_ComputeStrikeGeometry(tank, prop, tankPos, propCenter, targetPred, aimDir, backSurface, strikePos, true))
            continue;

        // 击打点不能踩在活体火源中
        if (g_cvEvadeFire.BoolValue && g_hActiveInfernos != null && g_hActiveInfernos.Length > 0)
        {
            float dummyFire[3], dummyDist;
            if (Inferno_FindNearestDanger(strikePos, TANK_FIRE_PROX_RADIUS, dummyFire, dummyDist))
                continue;
        }

        // Nav 可达与顺路校验
        float navToStrike;
        if (!HitProp_EvaluateNavOnRoute(tank, target, tankPos, strikePos, targetPred, navToStrike))
            continue;

        float score = navToStrike + propToTarget * 0.35;
        if (score < bestScore)
        {
            bestScore = score;
            bestRef = entry.entRef;
            bestPropCenter = propCenter;
            bestBackSurface = backSurface;
            bestStrikePos = strikePos;
            bestAimDir = aimDir;
        }
    }

    if (bestRef == INVALID_ENT_REFERENCE)
        return INVALID_ACTION;

    BehaviorAction act = ActionsManager.Create(ACT_NAME_TANK_HIT_PROP);
    if (act == INVALID_ACTION)
        return INVALID_ACTION;

    g_TankSubAction[tank] = act;
    g_TankReflex[tank].subKind = TankSub_HitProp;
    g_TankReflex[tank].subStarted = false;
    g_TankReflex[tank].subCreatedTime = now;
    g_TankReflex[tank].subDoneRequested = false;
    g_TankReflex[tank].subDoneReason[0] = '\0';
    g_TankReflex[tank].ResetWaypoint();

    g_TankHitProp[tank].phase = HitProp_Approach;
    g_TankHitProp[tank].propRef = bestRef;
    g_TankHitProp[tank].targetUserId = GetClientUserId(target);
    g_TankHitProp[tank].startTime = now;
    g_TankHitProp[tank].phaseStartTime = now;
    g_TankHitProp[tank].nextRecheckTime = now + HITPROP_RECHECK_INTERVAL;
    g_TankHitProp[tank].progressTime = now;
    g_TankHitProp[tank].progressPos = tankPos;
    g_TankHitProp[tank].damageTaken = 0.0;
    g_TankHitProp[tank].initialPropPos = bestPropCenter;
    g_TankHitProp[tank].propCenter = bestPropCenter;
    g_TankHitProp[tank].backSurface = bestBackSurface;
    g_TankHitProp[tank].strikePos = bestStrikePos;
    g_TankHitProp[tank].aimDir = bestAimDir;
    HitProp_BuildAimAngles(tank, bestAimDir, bestPropCenter, g_TankHitProp[tank].aimAngles);
    g_TankHitProp[tank].swingPressed = false;
    g_TankHitProp[tank].swingPressTime = 0.0;
    g_TankHitProp[tank].clawNextBaseline = 0.0;
    g_TankHitProp[tank].swingDone = false;

    act.OnStart = HitPropAction_OnStart;
    act.Update = HitPropAction_OnUpdate;
    act.OnEnd = HitPropAction_OnEnd;
    act.OnStuck = HitPropAction_OnStuck;
    act.OnInjured = HitPropAction_OnInjured;
    act.OnIgnite = HitPropAction_OnIgnite;
    return act;
}

void HitProp_SyncClawAttackTime(int tank)
{
    if (tank < 1 || tank > MaxClients || !IsClientInGame(tank))
        return;

    int claw = GetEntPropEnt(tank, Prop_Send, "m_hActiveWeapon");
    if (claw > 0 && IsValidEdict(claw) && HasEntProp(claw, Prop_Send, "m_flNextPrimaryAttack"))
        g_Tank[tank].nextAttackTime = GetEntPropFloat(claw, Prop_Send, "m_flNextPrimaryAttack");
    else
        g_Tank[tank].nextAttackTime = GetGameTime() + 0.1;
}

void HitProp_ClearActiveState(int tank)
{
    float keepEval = g_TankHitProp[tank].nextEvalTime;
    g_TankHitProp[tank].Reset();
    float now = GetEngineTime();
    g_TankHitProp[tank].nextEvalTime = (keepEval > now + HITPROP_RETRY_BACKOFF) ? keepEval : (now + HITPROP_RETRY_BACKOFF);

    if (g_TankReflex[tank].subKind == TankSub_HitProp)
    {
        g_TankReflex[tank].subKind = TankSub_None;
        g_TankReflex[tank].subStarted = false;
        g_TankReflex[tank].subCreatedTime = 0.0;
        g_TankReflex[tank].subDoneRequested = false;
        g_TankReflex[tank].subDoneReason[0] = '\0';
        g_TankReflex[tank].ResetWaypoint();
    }
}

bool HitProp_IsActive(int tank)
{
    return Actions_IsSubActionActive(tank, TankSub_HitProp) && g_TankHitProp[tank].phase != HitProp_None;
}

// 在 L4D_TankClaw_DoSwing_Post 中被毫秒级调用：立即标冷却 3.5s、同步 nextAttackTime 防抢视角并请求 Done() 秒回 TankAttack
bool HitProp_OnClawSwingPost(int tank)
{
    if (!HitProp_IsActive(tank))
        return false;

    HitProp_SyncClawAttackTime(tank);
    if (!g_TankHitProp[tank].swingDone)
    {
        g_TankHitProp[tank].swingDone = true;
        HitProp_MarkCooldown(g_TankHitProp[tank].propRef, HITPROP_COOLDOWN_SEC);
        Actions_RequestSubActionDone(tank, "prop swing completed");
        if (log != null)
            log.debugAll("%N hit prop swing confirmed -> cooldown %.1fs & Done", tank, HITPROP_COOLDOWN_SEC);
    }
    return true;
}

// -------------------------------------------------------------------------
// AnneTankHitProp 原生 Actions 生命周期与 5 条硬性 Fail-Safe 中断
// -------------------------------------------------------------------------

Action HitPropAction_OnStart(BehaviorAction action, int actor, BehaviorAction priorAction, ActionResult result)
{
    if (!g_cvEnable.BoolValue || !g_cvHitProp.BoolValue || !isAiTank(actor) || g_TankSubAction[actor] != action)
        return action.Done("invalid start");

    g_TankReflex[actor].subStarted = true;
    Movement_Reset(actor);
    if (log != null)
    {
        log.debugAll("%N start AnneTankHitProp (propRef=%d, strike=(%.0f,%.0f,%.0f))",
            actor, g_TankHitProp[actor].propRef,
            g_TankHitProp[actor].strikePos[0], g_TankHitProp[actor].strikePos[1], g_TankHitProp[actor].strikePos[2]);
    }
    return action.Continue();
}

Action HitPropAction_OnUpdate(BehaviorAction action, int actor, float interval, ActionResult result)
{
    if (!g_cvEnable.BoolValue || !g_cvHitProp.BoolValue || !isAiTank(actor) || g_TankSubAction[actor] != action)
        return action.Done("disabled or invalid");

    if (g_TankReflex[actor].subDoneRequested || g_TankHitProp[actor].swingDone)
        return action.Done(g_TankReflex[actor].subDoneReason[0] != '\0' ? g_TankReflex[actor].subDoneReason : "swing done");

    if (GetEntityMoveType(actor) != MOVETYPE_WALK || L4D_IsPlayerStaggering(actor))
        return action.Done("non-walk or stagger");

    float now = GetEngineTime();

    // Fail-Safe ①：总超时 2.8s
    if (now - g_TankHitProp[actor].startTime >= HITPROP_TOTAL_TIMEOUT)
        return action.Done("total timeout");

    // Fail-Safe ③：进态累计掉血 >= 600 HP 立即止损
    if (g_TankHitProp[actor].damageTaken >= HITPROP_MAX_DAMAGE_TAKEN)
        return action.Done("damage threshold");

    float pos[3];
    GetClientAbsOrigin(actor, pos);

    // Fail-Safe ④：任意站立可见生还贴脸 <= 130u 立刻回头拍人
    float closeDist;
    if (Reflex_FindClosestVisibleSurvivor(actor, pos, HITPROP_CLOSE_SURVIVOR_DIST, closeDist) > 0)
        return action.Done("close survivor");

    // Fail-Safe ⑤：铁器失效或目标死亡/失活
    int prop = EntRefToEntIndex(g_TankHitProp[actor].propRef);
    int target = GetClientOfUserId(g_TankHitProp[actor].targetUserId);
    if (prop == INVALID_ENT_REFERENCE || !IsValidEntity(prop) || !HitProp_IsValidTarget(target))
        return action.Done("prop or target invalid");

    // 阶段 1：ApproachStrikePos（上限 2.2s）
    if (g_TankHitProp[actor].phase == HitProp_Approach)
    {
        if (now - g_TankHitProp[actor].phaseStartTime >= HITPROP_APPROACH_TIMEOUT)
            return action.Done("approach timeout");

        // Fail-Safe ②：0.5s 位移 < 20u 判定卡死并拉黑该铁器 8s
        if (GetVectorDistance(pos, g_TankHitProp[actor].progressPos) >= HITPROP_STALL_DIST)
        {
            g_TankHitProp[actor].progressTime = now;
            g_TankHitProp[actor].progressPos = pos;
        }
        else if (now - g_TankHitProp[actor].progressTime >= HITPROP_STALL_TIME)
        {
            HitProp_MarkBlacklist(g_TankHitProp[actor].propRef, HITPROP_BLACKLIST_SEC);
            if (log != null)
                log.debugAll("%N hit prop stalled -> blacklisted %.1fs", actor, HITPROP_BLACKLIST_SEC);
            return action.Done("approach stalled");
        }

        // 每 0.15s 复核铁器未滚走且偏角 <= 35°
        if (now >= g_TankHitProp[actor].nextRecheckTime)
        {
            g_TankHitProp[actor].nextRecheckTime = now + HITPROP_RECHECK_INTERVAL;

            float propVel[3], propCenter[3];
            GetEntPropVector(prop, Prop_Data, "m_vecAbsVelocity", propVel);
            HitProp_GetWorldCenter(prop, propCenter);
            if (GetVectorLength(propVel) >= HITPROP_MAX_PROP_SPEED ||
                GetVectorDistance(propCenter, g_TankHitProp[actor].initialPropPos) > HITPROP_MAX_PROP_DRIFT)
                return action.Done("prop moved");

            float targetNowPos[3], targetPred[3];
            GetClientAbsOrigin(target, targetNowPos);
            HitProp_PredictTargetPos(target, GetVectorDistance(propCenter, targetNowPos), targetPred);
            float propToTarget = GetVectorDistance(propCenter, targetPred);
            if (propToTarget < HITPROP_MIN_TARGET_DIST * 0.8 || propToTarget > HITPROP_MAX_TARGET_DIST + 100.0)
                return action.Done("target out of range");
            if (!HitProp_IsPropToTargetClear(prop, propCenter, targetPred))
                return action.Done("target occluded");

            float newDir[3];
            MakeVectorFromPoints(propCenter, targetPred, newDir);
            newDir[2] = 0.0;
            if (!AIPathMovement_NormalizeHorizontal(newDir))
                return action.Done("degenerate dir");

            if (AIPathMovement_VectorAngle(g_TankHitProp[actor].aimDir, newDir, true) > HITPROP_MAX_ANGLE_DRIFT)
                return action.Done("angle drift > 35");

            float backSurface[3], strikePos[3];
            if (HitProp_ComputeStrikeGeometry(actor, prop, pos, propCenter, targetPred, newDir, backSurface, strikePos, false))
            {
                g_TankHitProp[actor].propCenter = propCenter;
                g_TankHitProp[actor].backSurface = backSurface;
                g_TankHitProp[actor].strikePos = strikePos;
                g_TankHitProp[actor].aimDir = newDir;
                HitProp_BuildAimAngles(actor, newDir, propCenter, g_TankHitProp[actor].aimAngles);
            }
        }

        // 检查是否抵达击打点：2D 到点 <= 32u + 2D 到铁器表面 <= 44+24u + 胸高点(+48)到表面 3D 宽松校验（兼容 56/75 及低矮铁器）
        float strikeDist = AIPathMovement_GetDistance2D(pos, g_TankHitProp[actor].strikePos);
        float surfaceDist2D = AIPathMovement_GetDistance2D(pos, g_TankHitProp[actor].backSurface);
        float chestPos[3];
        chestPos[0] = pos[0];
        chestPos[1] = pos[1];
        chestPos[2] = pos[2] + 48.0;
        float chestToSurface = GetVectorDistance(chestPos, g_TankHitProp[actor].backSurface);
        float swingBase = g_fTankSwingRange > 45.0 ? g_fTankSwingRange : DEFAULT_SWING_RANGE;
        float maxChestDist = swingBase + 14.0;
        if (maxChestDist > HITPROP_EYE_TO_SURFACE_MAX + 12.0)
            maxChestDist = HITPROP_EYE_TO_SURFACE_MAX + 12.0;

        if (strikeDist <= HITPROP_ARRIVE_DIST &&
            surfaceDist2D <= HITPROP_BACK_OFFSET + 24.0 &&
            chestToSurface <= maxChestDist)
        {
            g_TankHitProp[actor].phase = HitProp_AlignSwing;
            g_TankHitProp[actor].phaseStartTime = now;
            g_TankHitProp[actor].swingPressed = false;
            g_TankHitProp[actor].swingPressTime = 0.0;
            int claw = GetEntPropEnt(actor, Prop_Send, "m_hActiveWeapon");
            g_TankHitProp[actor].clawNextBaseline = (claw > 0 && IsValidEdict(claw) && HasEntProp(claw, Prop_Send, "m_flNextPrimaryAttack"))
                ? GetEntPropFloat(claw, Prop_Send, "m_flNextPrimaryAttack") : 0.0;
            HitProp_BuildAimAngles(actor, g_TankHitProp[actor].aimDir, g_TankHitProp[actor].propCenter, g_TankHitProp[actor].aimAngles, prop);
            return action.Continue();
        }

        // 带轻量 Tank Hull + 绕车侧翼 + 相邻 NavArea 路点推进，防顶墙或撞车触发 MovePropAway
        if (!Actions_ApproachWithAvoidance(actor, pos, g_TankHitProp[actor].strikePos, prop, now))
            return action.Done("locomotion failed");

        return action.Continue();
    }

    // 阶段 2：AlignAndSwing（上限 0.9s）
    if (now - g_TankHitProp[actor].phaseStartTime >= HITPROP_ALIGN_TIMEOUT)
        return action.Done("align timeout");

    // 复核铁器在起手挥拳前未被推飞
    float propVel[3], propCenter[3];
    GetEntPropVector(prop, Prop_Data, "m_vecAbsVelocity", propVel);
    HitProp_GetWorldCenter(prop, propCenter);
    if (!g_TankHitProp[actor].swingPressed && GetVectorLength(propVel) >= HITPROP_MAX_PROP_SPEED)
        return action.Done("prop moved before swing");

    // 挥拳前持续微调朝向目标预测方向；按下 IN_ATTACK 后保持稳定直到 DoSwing_Post
    if (!g_TankHitProp[actor].swingPressed)
    {
        float targetNowPos[3], targetPred[3], newDir[3];
        GetClientAbsOrigin(target, targetNowPos);
        HitProp_PredictTargetPos(target, GetVectorDistance(propCenter, targetNowPos), targetPred);
        MakeVectorFromPoints(propCenter, targetPred, newDir);
        newDir[2] = 0.0;
        if (AIPathMovement_NormalizeHorizontal(newDir) &&
            AIPathMovement_VectorAngle(g_TankHitProp[actor].aimDir, newDir, true) <= HITPROP_MAX_ANGLE_DRIFT)
        {
            g_TankHitProp[actor].aimDir = newDir;
            g_TankHitProp[actor].propCenter = propCenter;
            HitProp_BuildAimAngles(actor, newDir, propCenter, g_TankHitProp[actor].aimAngles, prop);
        }
    }

    float lookPoint[3];
    lookPoint[0] = propCenter[0] + g_TankHitProp[actor].aimDir[0] * 128.0;
    lookPoint[1] = propCenter[1] + g_TankHitProp[actor].aimDir[1] * 128.0;
    lookPoint[2] = propCenter[2];
    Actions_LocomotionFaceTowards(actor, lookPoint);

    // 兜底检测：若 DoSwing_Post 因特殊原因未回调但 claw 冷却已刷新，超时后标冷却并退出
    if (g_TankHitProp[actor].swingPressed)
    {
        int claw = GetEntPropEnt(actor, Prop_Send, "m_hActiveWeapon");
        if (claw > 0 && IsValidEdict(claw) && HasEntProp(claw, Prop_Send, "m_flNextPrimaryAttack"))
        {
            float nextPrimary = GetEntPropFloat(claw, Prop_Send, "m_flNextPrimaryAttack");
            if (nextPrimary > g_TankHitProp[actor].clawNextBaseline + 0.05 &&
                now - g_TankHitProp[actor].swingPressTime >= HITPROP_SWING_FALLBACK_DELAY)
            {
                HitProp_SyncClawAttackTime(actor);
                HitProp_MarkCooldown(g_TankHitProp[actor].propRef, HITPROP_COOLDOWN_SEC);
                g_TankHitProp[actor].swingDone = true;
                return action.Done("swing fallback confirm");
            }
        }
    }

    return action.Continue();
}

void HitPropAction_OnEnd(BehaviorAction action, int actor, BehaviorAction nextAction, ActionResult result)
{
    if (actor >= 1 && actor <= MaxClients && g_TankSubAction[actor] == action)
    {
        HitProp_SyncClawAttackTime(actor);
        g_TankSubAction[actor] = INVALID_ACTION;
        HitProp_ClearActiveState(actor);
    }
}

Action HitPropAction_OnStuck(BehaviorAction action, int actor, ActionDesiredResult result)
{
    if (actor < 1 || actor > MaxClients || g_TankSubAction[actor] != action)
        return Plugin_Continue;

    // Fail-Safe ②：Action::OnStuck 立即拉黑该铁器 8s 并退出
    HitProp_MarkBlacklist(g_TankHitProp[actor].propRef, HITPROP_BLACKLIST_SEC);
    g_TankReflex[actor].lastStuckTime = GetEngineTime();
    if (log != null)
        log.debugAll("%N hit prop OnStuck -> blacklisted %.1fs", actor, HITPROP_BLACKLIST_SEC);
    return action.TryDone(RESULT_CRITICAL, "hitprop stuck");
}

Action HitPropAction_OnInjured(BehaviorAction action, int actor, Address takedamageinfo, ActionDesiredResult result)
{
    if (actor < 1 || actor > MaxClients || g_TankSubAction[actor] != action)
        return Plugin_Continue;

    float damage;
    int dmgType;
    if (!Actions_ReadTakeDamage(takedamageinfo, damage, dmgType) || damage <= 0.0)
        return Plugin_Continue;

    if (!(dmgType & DMG_BURN))
        Reflex_RecordDamage(actor, takedamageinfo, damage, GetEngineTime());

    // Fail-Safe ③：进态累计掉血 >= 600 HP 立即止损退出
    g_TankHitProp[actor].damageTaken += damage;
    if (g_TankHitProp[actor].damageTaken >= HITPROP_MAX_DAMAGE_TAKEN)
    {
        if (log != null)
            log.debugAll("%N hit prop abort: injured %.0f HP", actor, g_TankHitProp[actor].damageTaken);
        return action.TryDone(RESULT_CRITICAL, "hitprop high damage");
    }
    return Plugin_Continue;
}

Action HitPropAction_OnIgnite(BehaviorAction action, int actor, ActionDesiredResult result)
{
    if (actor < 1 || actor > MaxClients || g_TankSubAction[actor] != action)
        return Plugin_Continue;

    // Fail-Safe ③：着火立即止损退出，交回 TankAttack 触发避火
    g_TankReflex[actor].pendingEvadeFire = true;
    if (log != null)
        log.debugAll("%N hit prop abort: OnIgnite", actor);
    return action.TryDone(RESULT_CRITICAL, "hitprop ignited");
}

// -------------------------------------------------------------------------
// OnPlayerRunCmd 协作：收速平跑 / 精确对准 / 原生 IN_ATTACK / 剥离 IN_ATTACK2
// -------------------------------------------------------------------------

bool HitProp_OnRunCmd(int tank, int &buttons, float vel[3], float angles[3], const float pos[3], float now)
{
    if (!HitProp_IsActive(tank))
        return false;

    int oldButtons = buttons;
    // 100% 兼容 l4d2_block_punch_rock 1：打铁全程剥离 IN_ATTACK2，禁止连跳和乱挥拳
    buttons &= ~(IN_ATTACK2 | IN_JUMP | IN_DUCK);

    if (g_TankHitProp[tank].phase == HitProp_Approach)
    {
        buttons &= ~IN_ATTACK;
        // 距击打点 < 100u 用纯离散反向键配合地面摩擦收速防冲过头，严禁写速度。
        float dist = AIPathMovement_GetDistance2D(pos, g_TankHitProp[tank].strikePos);
        bool braked = false;
        if (dist < HITPROP_SLOWDOWN_DIST)
            braked = Movement_LadderBrake(tank, buttons, vel, angles, IsClientOnGround(tank));
        return braked || buttons != oldButtons;
    }

    // 阶段 2 AlignAndSwing：稳步停脚、锁定目标推力方向视角、按原生 IN_ATTACK 走原生 DoSwing
    buttons &= ~(IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
    vel[0] = 0.0;
    vel[1] = 0.0;

    angles = g_TankHitProp[tank].aimAngles;
    TeleportEntity(tank, NULL_VECTOR, angles, NULL_VECTOR);

    if (!g_TankHitProp[tank].swingDone && !g_Tank[tank].throwing && Combat_IsClawReady(tank))
    {
        buttons |= IN_ATTACK;
        if (!g_TankHitProp[tank].swingPressed)
        {
            g_TankHitProp[tank].swingPressed = true;
            g_TankHitProp[tank].swingPressTime = now;
        }
    }
    return true;
}
