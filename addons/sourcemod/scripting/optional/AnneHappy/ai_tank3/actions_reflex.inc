#if defined _ai_tank3_actions_reflex_included
    #endinput
#endif
#define _ai_tank3_actions_reflex_included

// =========================================================================
// actions.ext 原生事件反射、ILocomotion 封装、AnneTankEvade（躲火/躲集火）
// 以及 Tank 受压主动取消扔石
// =========================================================================

// -------------------------------------------------------------------------
// actions.ext & Gamedata 生命周期与优雅降级
// -------------------------------------------------------------------------

void Actions_RefreshAvailability()
{
    g_bActionsReady =
        GetFeatureStatus(FeatureType_Native, "ActionsManager.Create") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "ActionsManager.GetAction") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "BehaviorAction.SuspendFor") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "BehaviorAction.TrySuspendFor") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "BehaviorAction.Done") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "BehaviorAction.TryDone") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "__action_setlistener") == FeatureStatus_Available &&
        GetFeatureStatus(FeatureType_Native, "__action_removelistener") == FeatureStatus_Available;
}

bool Actions_IsAvailable()
{
    return g_bActionsReady;
}

bool Actions_HasLocomotion()
{
    return g_hSdkMyNextBotPointer != null &&
        g_hSdkGetLocomotionInterface != null &&
        g_hSdkLocomotionApproach != null;
}

void Actions_InitGameData()
{
    Actions_ShutdownGameData();

    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "gamedata/%s.txt", GAMEDATA_ACTIONS);
    if (!FileExists(path))
    {
        if (log != null)
            log.error("Optional gamedata missing (%s): AnneTankHitProp / AnneTankEvade locomotion degraded", path);
        return;
    }

    GameData gd = new GameData(GAMEDATA_ACTIONS);
    if (gd == null)
    {
        if (log != null)
            log.error("Failed to load optional gamedata (%s)", GAMEDATA_ACTIONS);
        return;
    }

    // INextBot* CBaseEntity::MyNextBotPointer()
    StartPrepSDKCall(SDKCall_Entity);
    if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "CBaseEntity::MyNextBotPointer"))
    {
        PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
        g_hSdkMyNextBotPointer = EndPrepSDKCall();
    }

    // ILocomotion* INextBot::GetLocomotionInterface() const
    StartPrepSDKCall(SDKCall_Raw);
    if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "INextBot::GetLocomotionInterface"))
    {
        PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
        g_hSdkGetLocomotionInterface = EndPrepSDKCall();
    }

    // void ILocomotion::Approach(const Vector& goal, float goalWeight)
    StartPrepSDKCall(SDKCall_Raw);
    if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "ILocomotion::Approach"))
    {
        PrepSDKCall_AddParameter(SDKType_Vector, SDKPass_ByRef);
        PrepSDKCall_AddParameter(SDKType_Float, SDKPass_Plain);
        g_hSdkLocomotionApproach = EndPrepSDKCall();
    }

    // void ILocomotion::FaceTowards(const Vector& target)
    StartPrepSDKCall(SDKCall_Raw);
    if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "ILocomotion::FaceTowards"))
    {
        PrepSDKCall_AddParameter(SDKType_Vector, SDKPass_ByRef);
        g_hSdkLocomotionFaceTowards = EndPrepSDKCall();
    }

    // void CThrow::OnStunned(float duration) — 优先使用实证符号，失败回退虚表偏移
    StartPrepSDKCall(SDKCall_Entity);
    bool hasThrowStun = PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CThrow::OnStunned");
    if (!hasThrowStun)
        hasThrowStun = PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, "CThrow::OnStunned");
    if (hasThrowStun)
    {
        PrepSDKCall_AddParameter(SDKType_Float, SDKPass_Plain);
        g_hSdkThrowOnStunned = EndPrepSDKCall();
    }

    delete gd;

    if (!Actions_HasLocomotion() && log != null)
        log.error("ILocomotion SDKCalls unavailable from %s: custom actions disabled gracefully", GAMEDATA_ACTIONS);
    if (g_hSdkThrowOnStunned == null && log != null)
        log.error("CThrow::OnStunned SDKCall unavailable: rock cancel falls back to pre-throw gating only");
}

void Actions_ShutdownGameData()
{
    delete g_hSdkMyNextBotPointer;
    delete g_hSdkGetLocomotionInterface;
    delete g_hSdkLocomotionApproach;
    delete g_hSdkLocomotionFaceTowards;
    delete g_hSdkThrowOnStunned;
}

Address Actions_GetLocomotion(int tank)
{
    if (!Actions_HasLocomotion() || !isAiTank(tank))
        return Address_Null;

    Address nextBot = view_as<Address>(SDKCall(g_hSdkMyNextBotPointer, tank));
    if (nextBot == Address_Null)
        return Address_Null;

    return view_as<Address>(SDKCall(g_hSdkGetLocomotionInterface, nextBot));
}

bool Actions_LocomotionApproach(int tank, const float goal[3], float weight = 1.0)
{
    Address loco = Actions_GetLocomotion(tank);
    if (loco == Address_Null)
        return false;

    float pos[3];
    pos = goal;
    SDKCall(g_hSdkLocomotionApproach, loco, pos, weight);
    return true;
}

bool Actions_LocomotionFaceTowards(int tank, const float targetPos[3])
{
    if (g_hSdkLocomotionFaceTowards == null)
        return false;

    Address loco = Actions_GetLocomotion(tank);
    if (loco == Address_Null)
        return false;

    float pos[3];
    pos = targetPos;
    SDKCall(g_hSdkLocomotionFaceTowards, loco, pos);
    return true;
}

bool Actions_AvoidHullFilter(int entity, int contentsMask, any tank)
{
    if (entity == 0)
        return true;
    if (entity == tank || (entity >= 1 && entity <= MaxClients) || !IsValidEntity(entity))
        return false;

    char cls[32];
    GetEntityClassname(entity, cls, sizeof(cls));
    if (strcmp(cls, "infected", false) == 0 || strcmp(cls, "witch", false) == 0 ||
        StrContains(cls, "trigger_", false) == 0 || strcmp(cls, "func_illusionary", false) == 0)
        return false;
    return true;
}

bool Actions_IsHullSegmentClear(int tank, const float from[3], const float to[3], int &outHitEnt)
{
    outHitEnt = -1;
    float mins[3], maxs[3], start[3], end[3];
    GetClientMins(tank, mins);
    GetClientMaxs(tank, maxs);

    // 抬高 18u 忽略矮台阶/路缘石，避免平地误报阻挡
    start = from;
    start[2] += 18.0;
    end = to;
    end[2] += 18.0;
    if (maxs[2] > 24.0)
        maxs[2] -= 18.0;

    Handle tr = TR_TraceHullFilterEx(start, end, mins, maxs, MASK_PLAYERSOLID, Actions_AvoidHullFilter, tank);
    bool blocked = TR_StartSolid(tr) || TR_DidHit(tr);
    if (blocked)
        outHitEnt = TR_GetEntityIndex(tr);
    delete tr;
    return !blocked;
}

// 轻量绕障导航推进：
//   1. 先做 1 次 Tank Hull 直行探测，畅通则直接 Approach(finalGoal)；
//   2. 受阻时若被目标铁器本身挡住（HitProp 绕车侧到车尾），优先沿左右切线找不穿车的侧绕点；
//   3. 否则通过 L4D_NavArea_GetAdjacentAreas（可选 native 保护）+ navPrevArea 防震荡挑相邻无阻挡 NavArea 中心；
//   4. 旧版 left4dhooks 或相邻中心均受阻时降级做左右侧绕探点，避免顶墙/撞车触发 MovePropAway。
bool Actions_ApproachWithAvoidance(int tank, const float tankPos[3], const float finalGoal[3], int avoidProp, float now)
{
    int hitEnt = -1;
    if (AIPathMovement_GetDistance2D(tankPos, finalGoal) <= 40.0 ||
        Actions_IsHullSegmentClear(tank, tankPos, finalGoal, hitEnt))
    {
        g_TankReflex[tank].waypointValid = false;
        return Actions_LocomotionApproach(tank, finalGoal, 1.0);
    }

    // 跟踪当前/上一 NavArea 防止相邻两区来回震荡
    Address curArea = view_as<Address>(L4D_GetLastKnownArea(tank));
    if (curArea == Address_Null)
        curArea = view_as<Address>(L4D_GetNearestNavArea(tankPos, 128.0, false, false, true, TEAM_INFECTED));
    if (curArea != Address_Null && curArea != g_TankReflex[tank].navCurArea)
    {
        g_TankReflex[tank].navPrevArea = g_TankReflex[tank].navCurArea;
        g_TankReflex[tank].navCurArea = curArea;
        g_TankReflex[tank].waypointValid = false;
    }

    if (g_TankReflex[tank].waypointValid &&
        now < g_TankReflex[tank].waypointNextEval &&
        AIPathMovement_GetDistance2D(tankPos, g_TankReflex[tank].waypointPos) > 36.0)
    {
        return Actions_LocomotionApproach(tank, g_TankReflex[tank].waypointPos, 1.0);
    }

    bool found = false;
    float bestWaypoint[3];
    float bestScore = 1.0e9;

    // 路径 A：HitProp 贴近目标铁器绕侧，沿 Tank->铁心 切线左右挑不穿过铁器的侧翼点
    if (avoidProp > MaxClients && hitEnt == avoidProp && IsValidEntity(avoidProp))
    {
        float propCenter[3], toProp[3];
        HitProp_GetWorldCenter(avoidProp, propCenter);
        MakeVectorFromPoints(tankPos, propCenter, toProp);
        toProp[2] = 0.0;
        if (AIPathMovement_NormalizeHorizontal(toProp))
        {
            float baseYaw = RadToDeg(ArcTangent2(toProp[1], toProp[0]));
            float stepDist = AIPathMovement_GetDistance2D(tankPos, propCenter) * 0.75 + 48.0;
            if (stepDist < 96.0)
                stepDist = 96.0;
            else if (stepDist > 144.0)
                stepDist = 144.0;

            static const float sideOffsets[] = { 70.0, -70.0, 100.0, -100.0 };
            for (int i = 0; i < sizeof(sideOffsets); i++)
            {
                float rad = DegToRad(baseYaw + sideOffsets[i]);
                float cand[3];
                cand[0] = tankPos[0] + Cosine(rad) * stepDist;
                cand[1] = tankPos[1] + Sine(rad) * stepDist;
                cand[2] = tankPos[2];

                int subHit;
                if (!Actions_IsHullSegmentClear(tank, tankPos, cand, subHit))
                    continue;
                Address candArea = view_as<Address>(L4D_GetNearestNavArea(cand, 72.0, false, false, true, TEAM_INFECTED));
                if (candArea == Address_Null)
                    continue;
                float candNavCenter[3];
                L4D_GetNavAreaCenter(candArea, candNavCenter);
                if (FloatAbs(candNavCenter[2] - tankPos[2]) > 56.0)
                    continue;
                if (g_TankReflex[tank].evadeMode == TankEvade_Fire)
                {
                    float dummyFire[3], dummyDist;
                    if (Inferno_FindNearestDanger(cand, TANK_FIRE_PROX_RADIUS, dummyFire, dummyDist))
                        continue;
                }

                float score = AIPathMovement_GetDistance2D(cand, finalGoal);
                if (Actions_IsHullSegmentClear(tank, cand, finalGoal, subHit))
                    score -= 80.0;
                if (score < bestScore)
                {
                    bestScore = score;
                    bestWaypoint = cand;
                    found = true;
                }
            }
        }
    }

    // 路径 B：复用 L4D_NavArea_GetAdjacentAreas 挑相邻无阻挡 NavArea 中心点推进（防震荡）
    if (!found && curArea != Address_Null && g_hAdjNavList != null &&
        GetFeatureStatus(FeatureType_Native, "L4D_NavArea_GetAdjacentAreas") == FeatureStatus_Available)
    {
        Address goalArea = view_as<Address>(L4D_GetNearestNavArea(finalGoal, 128.0, false, false, true, TEAM_INFECTED));
        int goalNavId = goalArea != Address_Null ? L4D_GetNavAreaID(goalArea) : 0;
        bool accelReady = goalNavId > 0 && HitProp_IsSpawnAccelReady();
        bool avoidFire = g_TankReflex[tank].evadeMode == TankEvade_Fire &&
            g_hActiveInfernos != null && g_hActiveInfernos.Length > 0;

        for (int dir = 0; dir < 4; dir++)
        {
            g_hAdjNavList.Clear();
            int adjCount = L4D_NavArea_GetAdjacentAreas(curArea, dir, g_hAdjNavList);
            for (int i = 0; i < adjCount; i++)
            {
                Address adjArea = view_as<Address>(g_hAdjNavList.Get(i));
                if (adjArea == Address_Null || adjArea == curArea)
                    continue;

                float adjCenter[3];
                L4D_GetNavAreaCenter(adjArea, adjCenter);
                if (FloatAbs(adjCenter[2] - tankPos[2]) > 56.0)
                    continue;
                if (AIPathMovement_GetDistance2D(tankPos, adjCenter) < 28.0)
                    continue;
                if (avoidFire)
                {
                    float dummyFire[3], dummyDist;
                    if (Inferno_FindNearestDanger(adjCenter, TANK_FIRE_PROX_RADIUS, dummyFire, dummyDist))
                        continue;
                }

                int subHit;
                if (!Actions_IsHullSegmentClear(tank, tankPos, adjCenter, subHit))
                    continue;

                float score = GetVectorDistance(adjCenter, finalGoal);
                if (accelReady)
                {
                    int adjNavId = L4D_GetNavAreaID(adjArea);
                    if (adjNavId > 0)
                    {
                        float graphDist = 0.0;
                        if (AnneSpawn_NavGraphGetPathDistance(adjNavId, goalNavId, 1200.0, TEAM_INFECTED, false, graphDist) == 1 && graphDist > 0.0)
                            score = graphDist;
                    }
                }

                if (adjArea == g_TankReflex[tank].navPrevArea)
                    score += 600.0;
                if (Actions_IsHullSegmentClear(tank, adjCenter, finalGoal, subHit))
                    score -= 80.0;

                if (score < bestScore)
                {
                    bestScore = score;
                    bestWaypoint = adjCenter;
                    found = true;
                }
            }
        }
    }

    // 路径 C：可选 native 不可用或相邻中心均受阻时的安全侧绕降级
    if (!found)
    {
        float toGoal[3];
        MakeVectorFromPoints(tankPos, finalGoal, toGoal);
        toGoal[2] = 0.0;
        if (AIPathMovement_NormalizeHorizontal(toGoal))
        {
            float baseYaw = RadToDeg(ArcTangent2(toGoal[1], toGoal[0]));
            static const float fallbackOffsets[] = { 45.0, -45.0, 85.0, -85.0, 125.0, -125.0 };
            for (int i = 0; i < sizeof(fallbackOffsets); i++)
            {
                float rad = DegToRad(baseYaw + fallbackOffsets[i]);
                float cand[3];
                cand[0] = tankPos[0] + Cosine(rad) * 110.0;
                cand[1] = tankPos[1] + Sine(rad) * 110.0;
                cand[2] = tankPos[2];

                int subHit;
                if (!Actions_IsHullSegmentClear(tank, tankPos, cand, subHit))
                    continue;
                Address candArea = view_as<Address>(L4D_GetNearestNavArea(cand, 72.0, false, false, true, TEAM_INFECTED));
                if (candArea == Address_Null)
                    continue;
                float candNavCenter[3];
                L4D_GetNavAreaCenter(candArea, candNavCenter);
                if (FloatAbs(candNavCenter[2] - tankPos[2]) > 56.0)
                    continue;
                if (g_TankReflex[tank].evadeMode == TankEvade_Fire)
                {
                    float dummyFire[3], dummyDist;
                    if (Inferno_FindNearestDanger(cand, TANK_FIRE_PROX_RADIUS, dummyFire, dummyDist))
                        continue;
                }

                float score = AIPathMovement_GetDistance2D(cand, finalGoal);
                if (score < bestScore)
                {
                    bestScore = score;
                    bestWaypoint = cand;
                    found = true;
                }
            }
        }
    }

    if (found)
    {
        g_TankReflex[tank].waypointPos = bestWaypoint;
        g_TankReflex[tank].waypointValid = true;
        g_TankReflex[tank].waypointNextEval = now + 0.15;
        return Actions_LocomotionApproach(tank, bestWaypoint, 1.0);
    }

    g_TankReflex[tank].waypointValid = false;
    return Actions_LocomotionApproach(tank, finalGoal, 1.0);
}

bool Actions_ReadTakeDamage(Address takedamageinfo, float &damage, int &dmgType)
{
    damage = 0.0;
    dmgType = 0;
    if (takedamageinfo == Address_Null)
        return false;

    float rawDmg = view_as<float>(LoadFromAddress(takedamageinfo + view_as<Address>(TANK_TAKEDAMAGE_OFFS_DAMAGE), NumberType_Int32));
    int rawType = LoadFromAddress(takedamageinfo + view_as<Address>(TANK_TAKEDAMAGE_OFFS_TYPE), NumberType_Int32);
    if (floatIsNan(rawDmg) || rawDmg < 0.0 || rawDmg > 50000.0)
        return false;

    damage = rawDmg;
    dmgType = rawType;
    return true;
}

void Actions_ReconcilePendingSubAction(int tank, float now)
{
    if (tank < 1 || tank > MaxClients || g_TankSubAction[tank] == INVALID_ACTION)
        return;

    // 若 TrySuspendFor/SuspendFor 被引擎丢弃导致长时间未触发 OnStart，自动回收状态防死锁
    if (!g_TankReflex[tank].subStarted && now - g_TankReflex[tank].subCreatedTime > 0.35)
    {
        g_TankSubAction[tank] = INVALID_ACTION;
        Evade_ClearState(tank);
        HitProp_ClearActiveState(tank);
    }
}

bool Actions_IsSubActionActive(int tank, TankSubActionKind kind = TankSub_None)
{
    if (tank < 1 || tank > MaxClients || g_TankSubAction[tank] == INVALID_ACTION || !g_TankReflex[tank].subStarted)
        return false;
    if (kind == TankSub_None)
        return g_TankReflex[tank].subKind != TankSub_None;
    return g_TankReflex[tank].subKind == kind;
}

void Actions_RequestSubActionDone(int tank, const char[] reason)
{
    if (tank < 1 || tank > MaxClients || g_TankSubAction[tank] == INVALID_ACTION)
        return;
    g_TankReflex[tank].subDoneRequested = true;
    strcopy(g_TankReflex[tank].subDoneReason, sizeof(g_TankReflex[].subDoneReason), reason);
}

// -------------------------------------------------------------------------
// 活体 inferno 紧凑缓存（零全图扫描，EntRef 防复用）
// -------------------------------------------------------------------------

void Inferno_ClearCache()
{
    if (g_hActiveInfernos != null)
        g_hActiveInfernos.Clear();
}

void Inferno_AddEntity(int entity)
{
    if (entity <= MaxClients || !IsValidEntity(entity))
        return;
    if (g_hActiveInfernos == null)
        g_hActiveInfernos = new ArrayList();

    int ref = EntIndexToEntRef(entity);
    if (ref == INVALID_ENT_REFERENCE)
        return;
    if (g_hActiveInfernos.FindValue(ref) == -1)
        g_hActiveInfernos.Push(ref);
}

void Inferno_RebuildCache()
{
    Inferno_ClearCache();
    int entity = -1;
    while ((entity = FindEntityByClassname(entity, "inferno")) != -1)
        Inferno_AddEntity(entity);
}

void Inferno_RemoveEntity(int entity)
{
    if (g_hActiveInfernos == null || entity <= MaxClients)
        return;

    int ref = EntIndexToEntRef(entity);
    for (int i = g_hActiveInfernos.Length - 1; i >= 0; i--)
    {
        int stored = g_hActiveInfernos.Get(i);
        int idx = EntRefToEntIndex(stored);
        if (stored == ref || idx == INVALID_ENT_REFERENCE || idx == entity || !IsValidEntity(idx))
            g_hActiveInfernos.Erase(i);
    }
}

// 检查 pos 附近 radius 范围内是否存在活体火源（精确到燃烧火点 m_fireXDelta/Y/Z）
bool Inferno_FindNearestDanger(const float pos[3], float radius, float outFirePos[3], float &outDist)
{
    if (g_hActiveInfernos == null || g_hActiveInfernos.Length == 0)
        return false;

    bool found = false;
    float bestDist = radius;
    float coarseMax = radius + 360.0;

    for (int i = g_hActiveInfernos.Length - 1; i >= 0; i--)
    {
        int ent = EntRefToEntIndex(g_hActiveInfernos.Get(i));
        if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
        {
            g_hActiveInfernos.Erase(i);
            continue;
        }

        float origin[3];
        GetEntPropVector(ent, Prop_Send, "m_vecOrigin", origin);
        if (GetVectorDistance(pos, origin) > coarseMax)
            continue;

        if (HasEntProp(ent, Prop_Send, "m_fireCount"))
        {
            int count = GetEntProp(ent, Prop_Send, "m_fireCount");
            if (count <= 0)
                continue;
            if (count > 64)
                count = 64;

            bool hasBurnArray = HasEntProp(ent, Prop_Send, "m_bFireIsBurning");
            bool hasDeltaX = HasEntProp(ent, Prop_Send, "m_fireXDelta");
            if (hasDeltaX)
            {
                for (int k = 0; k < count; k++)
                {
                    if (hasBurnArray && !GetEntProp(ent, Prop_Send, "m_bFireIsBurning", 1, k))
                        continue;

                    float fp[3];
                    fp[0] = origin[0] + float(GetEntProp(ent, Prop_Send, "m_fireXDelta", 4, k));
                    fp[1] = origin[1] + float(GetEntProp(ent, Prop_Send, "m_fireYDelta", 4, k));
                    fp[2] = origin[2] + float(GetEntProp(ent, Prop_Send, "m_fireZDelta", 4, k));
                    if (FloatAbs(fp[2] - pos[2]) > 96.0)
                        continue;

                    float d = AIPathMovement_GetDistance2D(pos, fp);
                    if (d < bestDist)
                    {
                        bestDist = d;
                        outFirePos = fp;
                        found = true;
                    }
                }
                continue;
            }
        }

        if (FloatAbs(origin[2] - pos[2]) <= 96.0)
        {
            float d = AIPathMovement_GetDistance2D(pos, origin);
            if (d < bestDist)
            {
                bestDist = d;
                outFirePos = origin;
                found = true;
            }
        }
    }

    if (found)
        outDist = bestDist;
    return found;
}

// -------------------------------------------------------------------------
// 受伤 DPS 滑窗与生还威胁查询
// -------------------------------------------------------------------------

void Reflex_RecordDamage(int tank, Address takedamageinfo, float damage, float now)
{
    int tick = GetGameTickCount();
    if (takedamageinfo != Address_Null &&
        g_TankReflex[tank].lastInjuredTick == tick &&
        g_TankReflex[tank].lastInjuredAddr == takedamageinfo)
        return;

    g_TankReflex[tank].lastInjuredTick = tick;
    g_TankReflex[tank].lastInjuredAddr = takedamageinfo;

    int slot = g_TankReflex[tank].dmgCursor % TANK_DMG_WINDOW_SLOTS;
    g_TankReflex[tank].dmgTime[slot] = now;
    g_TankReflex[tank].dmgAmount[slot] = damage;
    g_TankReflex[tank].dmgCursor = (slot + 1) % TANK_DMG_WINDOW_SLOTS;
}

float Reflex_GetWindowDamage(int tank, float windowSec, float now)
{
    float total = 0.0;
    float cutoff = now - windowSec;
    for (int i = 0; i < TANK_DMG_WINDOW_SLOTS; i++)
    {
        if (g_TankReflex[tank].dmgTime[i] >= cutoff && g_TankReflex[tank].dmgAmount[i] > 0.0)
            total += g_TankReflex[tank].dmgAmount[i];
    }
    return total;
}

int Reflex_FindClosestVisibleSurvivor(int tank, const float tankPos[3], float maxDist, float &outDist)
{
    int best = -1;
    float bestDist = maxDist;
    float survPos[3];

    for (int s = 1; s <= MaxClients; s++)
    {
        if (!IsValidSurvivor(s) || !IsPlayerAlive(s) || IsClientIncapped(s) || IsClientHanging(s))
            continue;

        GetClientAbsOrigin(s, survPos);
        float d = GetVectorDistance(tankPos, survPos);
        if (d > bestDist)
            continue;
        if (!clientIsVisibleToClient(tank, s))
            continue;

        best = s;
        bestDist = d;
    }

    if (best > 0)
        outDist = bestDist;
    return best;
}

bool Reflex_HasRushingSurvivor(int tank, const float tankPos[3], float closeDist, float rushDist, float minApproachSpeed, int &outThreat)
{
    outThreat = -1;
    float bestDist = rushDist + 1.0;
    float survPos[3], survVel[3], toTank[3];

    for (int s = 1; s <= MaxClients; s++)
    {
        if (!IsValidSurvivor(s) || !IsPlayerAlive(s) || IsClientIncapped(s) || IsClientHanging(s))
            continue;

        GetClientAbsOrigin(s, survPos);
        float d = GetVectorDistance(tankPos, survPos);
        if (d > rushDist || d >= bestDist)
            continue;
        if (!clientIsVisibleToClient(tank, s))
            continue;

        if (d <= closeDist)
        {
            outThreat = s;
            bestDist = d;
            continue;
        }

        Tank_GetTargetVelocity(s, survVel);
        MakeVectorFromPoints(survPos, tankPos, toTank);
        if (AIPathMovement_NormalizeHorizontal(toTank))
        {
            float approachSpeed = survVel[0] * toTank[0] + survVel[1] * toTank[1];
            if (approachSpeed >= minApproachSpeed)
            {
                outThreat = s;
                bestDist = d;
            }
        }
    }

    return outThreat > 0;
}

// -------------------------------------------------------------------------
// 受压主动取消扔石（前置门控 + 实证 CThrow::OnStunned(0.0) 中止转平拳反打）
// -------------------------------------------------------------------------

bool Reflex_ShouldBlockThrowStart(int tank)
{
    if (!g_cvEnable.BoolValue || !g_cvCancelRockPressure.BoolValue || !isAiTank(tank))
        return false;

    // 正在执行 AnneTankHitProp / AnneTankEvade 时一律不允许原生 AI 乱起手扔石
    if (Actions_IsSubActionActive(tank))
        return true;

    // 反头顶卡 / 骑头强制投石计划不拦截
    if (g_Tank[tank].rockReason != TankRock_None)
        return false;

    float pos[3];
    GetClientAbsOrigin(tank, pos);

    int threat;
    if (Reflex_HasRushingSurvivor(tank, pos, TANK_CANCEL_ROCK_CLOSE_DIST, TANK_CANCEL_ROCK_RUSH_DIST, TANK_CANCEL_ROCK_RUSH_SPEED, threat))
        return true;

    float now = GetEngineTime();
    float recentDmg = Reflex_GetWindowDamage(tank, TANK_FOCUS_WINDOW_SEC, now);
    if (recentDmg >= TANK_CANCEL_ROCK_PRE_FOCUS_DMG)
    {
        float closeDist;
        if (Reflex_FindClosestVisibleSurvivor(tank, pos, TANK_CANCEL_ROCK_PRE_FOCUS_DIST, closeDist) > 0)
            return true;
    }

    return false;
}

public Action L4D_OnCThrowActivate(int ability)
{
    if (!g_cvEnable.BoolValue || ability <= MaxClients || !IsValidEntity(ability))
        return Plugin_Continue;

    int tank = GetEntPropEnt(ability, Prop_Data, "m_hOwnerEntity");
    if (!isAiTank(tank))
        return Plugin_Continue;

    State_EnsureOwner(tank);

    // 打铁或躲避子 Action 期间始终拦截投石起手，兼容 l4d2_block_punch_rock
    if (Actions_IsSubActionActive(tank))
        return Plugin_Handled;

    if (Reflex_ShouldBlockThrowStart(tank))
    {
        if (log != null)
            log.debugAll("%N blocked rock start under close/focus pressure", tank);
        return Plugin_Handled;
    }

    return Plugin_Continue;
}

bool Reflex_TryCancelActiveThrow(int tank, int &buttons, float angles[3], const float tankPos[3], float now)
{
    if (!g_cvCancelRockPressure.BoolValue || g_hSdkThrowOnStunned == null)
        return false;
    if (!g_Tank[tank].throwing || g_Tank[tank].rockReason != TankRock_None)
        return false;
    if (now < g_TankReflex[tank].cancelRockCooldownUntil)
        return false;

    // 仅在举石前摇阶段、石块尚未脱手且剩余时长充足时取消
    float gameNow = GetGameTime();
    float endTime = Combat_GetThrowEndTime(tank);
    if (endTime <= 0.0 || endTime - gameNow < TANK_CANCEL_ROCK_MIN_REMAIN)
        return false;

    int threat = -1;
    float threatDist = 0.0;
    threat = Reflex_FindClosestVisibleSurvivor(tank, tankPos, TANK_CANCEL_ROCK_ACTIVE_CLOSE, threatDist);
    if (threat <= 0)
    {
        float recentDmg = Reflex_GetWindowDamage(tank, 1.2, now);
        if (recentDmg >= TANK_CANCEL_ROCK_ACT_FOCUS_DMG)
            threat = Reflex_FindClosestVisibleSurvivor(tank, tankPos, TANK_CANCEL_ROCK_ACT_FOCUS_DIST, threatDist);
    }
    if (threat <= 0)
        return false;

    int ability = GetEntPropEnt(tank, Prop_Send, "m_customAbility");
    if (ability <= MaxClients || !IsValidEntity(ability))
        return false;

    char cls[32];
    GetEntityClassname(ability, cls, sizeof(cls));
    if (strcmp(cls, "ability_throw", false) != 0)
        return false;

    // 实证安全调用 CThrow::OnStunned(0.0f)：
    // 清理 4 个内部计时器与 m_bSelectingAttack，UTIL_Remove 销毁手中未脱手石块，
    // 并使 CThrow::IsActive() 立即返回 false 解锁 CTankClaw::PrimaryAttack() 反打。
    SDKCall(g_hSdkThrowOnStunned, ability, 0.0);
    Combat_EndThrowState(tank);
    g_TankReflex[tank].cancelRockCooldownUntil = now + TANK_CANCEL_ROCK_COOLDOWN;

    // 立即转向贴脸生还并剥离 ATTACK2；在射程内立刻按下 IN_ATTACK 反打平拳
    float targetPos[3], lookVec[3];
    GetClientAbsOrigin(threat, targetPos);
    MakeVectorFromPoints(tankPos, targetPos, lookVec);
    GetVectorAngles(lookVec, angles);
    angles[0] = 0.0;
    angles[2] = 0.0;
    TeleportEntity(tank, NULL_VECTOR, angles, NULL_VECTOR);

    buttons &= ~IN_ATTACK2;
    float swingReach = (g_fTankSwingRange > 0.0 ? g_fTankSwingRange : DEFAULT_SWING_RANGE) + 32.0;
    if (threatDist <= swingReach && Combat_IsClawReady(tank))
        buttons |= IN_ATTACK;

    if (log != null)
        log.debugAll("%N canceled rock under pressure (threat %N dist=%.0f) -> counter punch", tank, threat, threatDist);
    return true;
}

// -------------------------------------------------------------------------
// AnneTankEvade：躲火 / 躲集火撤掩体选点与原生 Actions 子状态机
// -------------------------------------------------------------------------

bool Evade_FindFireEscapeGoal(int tank, const float tankPos[3], const float firePos[3], float outGoal[3])
{
    Address tankArea = view_as<Address>(L4D_GetLastKnownArea(tank));
    if (tankArea == Address_Null)
        return false;

    // 计算背离火源的基准方向；若与火点重合则优先朝目标侧向撤离
    float away[3];
    MakeVectorFromPoints(firePos, tankPos, away);
    away[2] = 0.0;
    if (GetVectorLength(away) < 1.0)
    {
        float eyeAng[3];
        GetClientEyeAngles(tank, eyeAng);
        eyeAng[0] = 0.0;
        eyeAng[2] = 0.0;
        GetAngleVectors(eyeAng, away, NULL_VECTOR, NULL_VECTOR);
        ScaleVector(away, -1.0);
    }

    float baseYaw = RadToDeg(ArcTangent2(away[1], away[0]));
    static const float yawOffsets[] = { 0.0, 45.0, -45.0, 90.0, -90.0, 135.0, -135.0 };
    static const float radii[] = { 260.0, 340.0 };

    int target = Target_GetCurrent(tank);
    float targetPos[3];
    bool hasTarget = target > 0;
    if (hasTarget)
        GetClientAbsOrigin(target, targetPos);

    bool found = false;
    float bestScore = -1.0e9;

    for (int r = 0; r < sizeof(radii); r++)
    {
        for (int i = 0; i < sizeof(yawOffsets); i++)
        {
            float rad = DegToRad(baseYaw + yawOffsets[i]);
            float cand[3];
            cand[0] = tankPos[0] + Cosine(rad) * radii[r];
            cand[1] = tankPos[1] + Sine(rad) * radii[r];
            cand[2] = tankPos[2];

            Address area = view_as<Address>(L4D_GetNearestNavArea(cand, 128.0, false, false, true, TEAM_INFECTED));
            if (area == Address_Null || area == tankArea)
                continue;

            float center[3];
            L4D_GetNavAreaCenter(area, center);
            if (FloatAbs(center[2] - tankPos[2]) > 72.0)
                continue;
            if (Ladder_FindNear(center, 80.0, LADDER_Z_TOLERANCE) > 0)
                continue;

            // 候选点必须真正远离所有活体火源
            float dummyFire[3], dummyDist;
            if (Inferno_FindNearestDanger(center, TANK_FIRE_SAFE_RADIUS, dummyFire, dummyDist))
                continue;

            float straight = AIPathMovement_GetDistance2D(tankPos, center);
            if (straight < 110.0)
                continue;

            float maxPath = straight * 1.8 + 120.0;
            if (!L4D2_NavAreaBuildPath(tankArea, area, maxPath, TEAM_INFECTED, false))
                continue;

            // 偏好安全且尽量不背离目标太远的绕火点
            float score = AIPathMovement_GetDistance2D(center, firePos) - straight * 0.35;
            if (hasTarget)
                score -= AIPathMovement_GetDistance2D(center, targetPos) * 0.25;

            if (!found || score > bestScore)
            {
                found = true;
                bestScore = score;
                outGoal = center;
            }
        }
        if (found)
            break;
    }

    return found;
}

bool Evade_FindFocusCoverGoal(int tank, const float tankPos[3], float outGoal[3])
{
    Address tankArea = view_as<Address>(L4D_GetLastKnownArea(tank));
    if (tankArea == Address_Null)
        return false;

    // 合成附近站立可见生还者的威胁合力方向，取反作为撤退掩体基准角
    float threatSum[3] = { 0.0, 0.0, 0.0 };
    int threatCount = 0;
    float survPos[3], delta[3];
    for (int s = 1; s <= MaxClients; s++)
    {
        if (!IsValidSurvivor(s) || !IsPlayerAlive(s) || IsClientIncapped(s) || IsClientHanging(s))
            continue;
        GetClientAbsOrigin(s, survPos);
        float d = GetVectorDistance(tankPos, survPos);
        if (d > 1400.0 || !clientIsVisibleToClient(tank, s))
            continue;

        MakeVectorFromPoints(tankPos, survPos, delta);
        delta[2] = 0.0;
        if (AIPathMovement_NormalizeHorizontal(delta))
        {
            float w = 1.0 / (d > 100.0 ? d : 100.0);
            threatSum[0] += delta[0] * w;
            threatSum[1] += delta[1] * w;
            threatCount++;
        }
    }
    if (threatCount == 0 || !AIPathMovement_NormalizeHorizontal(threatSum))
        return false;

    // 背离枪线方向
    float awayYaw = RadToDeg(ArcTangent2(-threatSum[1], -threatSum[0]));
    static const float yawOffsets[] = { 0.0, 55.0, -55.0, 95.0, -95.0, 130.0, -130.0 };
    static const float radii[] = { 240.0, 360.0 };

    bool foundHidden = false;
    bool foundFallback = false;
    float bestHiddenDist = 1.0e9;
    float bestFallbackGoal[3];
    float bestFallbackScore = -1.0e9;

    for (int r = 0; r < sizeof(radii); r++)
    {
        for (int i = 0; i < sizeof(yawOffsets); i++)
        {
            float rad = DegToRad(awayYaw + yawOffsets[i]);
            float cand[3];
            cand[0] = tankPos[0] + Cosine(rad) * radii[r];
            cand[1] = tankPos[1] + Sine(rad) * radii[r];
            cand[2] = tankPos[2];

            Address area = view_as<Address>(L4D_GetNearestNavArea(cand, 128.0, false, false, true, TEAM_INFECTED));
            if (area == Address_Null || area == tankArea)
                continue;

            float center[3];
            L4D_GetNavAreaCenter(area, center);
            if (FloatAbs(center[2] - tankPos[2]) > 72.0)
                continue;
            if (Ladder_FindNear(center, 96.0, LADDER_Z_TOLERANCE) > 0)
                continue;

            float dummyFire[3], dummyDist;
            if (Inferno_FindNearestDanger(center, TANK_FIRE_PROX_RADIUS, dummyFire, dummyDist))
                continue;

            float straight = AIPathMovement_GetDistance2D(tankPos, center);
            if (straight < 120.0)
                continue;

            if (!L4D2_NavAreaBuildPath(tankArea, area, straight * 1.8 + 120.0, TEAM_INFECTED, false))
                continue;

            // 检测该候选点站立眼高是否脱离站立生还者视线（真掩体）
            float eyeCheck[3];
            eyeCheck = center;
            eyeCheck[2] += PLAYER_CHEST;

            int visibleBy = 0;
            for (int s = 1; s <= MaxClients; s++)
            {
                if (!IsValidSurvivor(s) || !IsPlayerAlive(s) || IsClientIncapped(s) || IsClientHanging(s))
                    continue;
                if (L4D2_IsVisibleToPlayer(s, TEAM_SURVIVOR, 7, view_as<int>(area), eyeCheck))
                    visibleBy++;
            }

            if (visibleBy == 0)
            {
                if (straight < bestHiddenDist)
                {
                    bestHiddenDist = straight;
                    outGoal = center;
                    foundHidden = true;
                }
            }
            else if (!foundHidden)
            {
                float score = -float(visibleBy) * 200.0 + straight * 0.4;
                if (!foundFallback || score > bestFallbackScore)
                {
                    foundFallback = true;
                    bestFallbackScore = score;
                    bestFallbackGoal = center;
                }
            }
        }
        if (foundHidden)
            break;
    }

    if (foundHidden)
        return true;
    if (foundFallback)
    {
        outGoal = bestFallbackGoal;
        return true;
    }
    return false;
}

BehaviorAction Evade_CreateAction(int tank, TankEvadeMode mode, const float goal[3], float now)
{
    if (!Actions_IsAvailable() || !Actions_HasLocomotion())
        return INVALID_ACTION;
    if (g_TankSubAction[tank] != INVALID_ACTION)
        return INVALID_ACTION;

    BehaviorAction evade = ActionsManager.Create(ACT_NAME_TANK_EVADE);
    if (evade == INVALID_ACTION)
        return INVALID_ACTION;

    float pos[3];
    GetClientAbsOrigin(tank, pos);

    g_TankSubAction[tank] = evade;
    g_TankReflex[tank].subKind = TankSub_Evade;
    g_TankReflex[tank].subStarted = false;
    g_TankReflex[tank].subCreatedTime = now;
    g_TankReflex[tank].subDoneRequested = false;
    g_TankReflex[tank].subDoneReason[0] = '\0';
    g_TankReflex[tank].evadeMode = mode;
    g_TankReflex[tank].evadeGoal = goal;
    g_TankReflex[tank].evadeStartTime = now;
    g_TankReflex[tank].evadeDeadline = now + (mode == TankEvade_Fire ? TANK_EVADE_FIRE_TIMEOUT : TANK_EVADE_FOCUS_TIMEOUT);
    g_TankReflex[tank].evadeProgressTime = now;
    g_TankReflex[tank].evadeProgressPos = pos;
    g_TankReflex[tank].pendingEvadeFire = false;
    g_TankReflex[tank].ResetWaypoint();

    if (mode == TankEvade_Fire)
        g_TankReflex[tank].evadeFireCooldownUntil = now + TANK_FIRE_EVADE_COOLDOWN;
    else if (mode == TankEvade_Focus)
        g_TankReflex[tank].evadeFocusCooldownUntil = now + TANK_FOCUS_EVADE_COOLDOWN;

    evade.OnStart = EvadeAction_OnStart;
    evade.Update = EvadeAction_OnUpdate;
    evade.OnEnd = EvadeAction_OnEnd;
    evade.OnStuck = EvadeAction_OnStuck;
    evade.OnInjured = EvadeAction_OnInjured;
    return evade;
}

void Evade_ClearState(int tank)
{
    if (g_TankReflex[tank].subKind == TankSub_Evade)
    {
        g_TankReflex[tank].subKind = TankSub_None;
        g_TankReflex[tank].subStarted = false;
        g_TankReflex[tank].subCreatedTime = 0.0;
        g_TankReflex[tank].subDoneRequested = false;
        g_TankReflex[tank].subDoneReason[0] = '\0';
    }
    g_TankReflex[tank].evadeMode = TankEvade_None;
    g_TankReflex[tank].evadeGoal = NULL_VECTOR;
    g_TankReflex[tank].evadeStartTime = 0.0;
    g_TankReflex[tank].evadeDeadline = 0.0;
    g_TankReflex[tank].evadeProgressTime = 0.0;
    g_TankReflex[tank].evadeProgressPos = NULL_VECTOR;
    g_TankReflex[tank].ResetWaypoint();
}

Action EvadeAction_OnStart(BehaviorAction action, int actor, BehaviorAction priorAction, ActionResult result)
{
    if (!g_cvEnable.BoolValue || !isAiTank(actor) || g_TankSubAction[actor] != action)
        return action.Done("invalid actor");

    g_TankReflex[actor].subStarted = true;
    Movement_Reset(actor);
    if (log != null)
    {
        log.debugAll("%N start AnneTankEvade (mode=%d) -> (%.0f, %.0f, %.0f)",
            actor, view_as<int>(g_TankReflex[actor].evadeMode),
            g_TankReflex[actor].evadeGoal[0], g_TankReflex[actor].evadeGoal[1], g_TankReflex[actor].evadeGoal[2]);
    }
    return action.Continue();
}

Action EvadeAction_OnUpdate(BehaviorAction action, int actor, float interval, ActionResult result)
{
    if (!g_cvEnable.BoolValue || !isAiTank(actor) || g_TankSubAction[actor] != action)
        return action.Done("invalid state");

    if (g_TankReflex[actor].subDoneRequested)
        return action.Done(g_TankReflex[actor].subDoneReason[0] != '\0' ? g_TankReflex[actor].subDoneReason : "requested");

    TankEvadeMode mode = g_TankReflex[actor].evadeMode;
    if ((mode == TankEvade_Fire && !g_cvEvadeFire.BoolValue) ||
        (mode == TankEvade_Focus && !g_cvEvadeFocus.BoolValue) ||
        mode == TankEvade_None)
        return action.Done("cvar disabled");

    if (GetEntityMoveType(actor) != MOVETYPE_WALK || L4D_IsPlayerStaggering(actor))
        return action.Done("non-walk or stagger");

    float now = GetEngineTime();
    if (now >= g_TankReflex[actor].evadeDeadline)
        return action.Done("timeout");

    float pos[3];
    GetClientAbsOrigin(actor, pos);

    // 贴脸生还者立即终止躲避回头拍人
    float closeLimit = (mode == TankEvade_Fire) ? TANK_EVADE_FIRE_CLOSE_DIST : TANK_EVADE_FOCUS_CLOSE_DIST;
    float closeDist;
    if (Reflex_FindClosestVisibleSurvivor(actor, pos, closeLimit, closeDist) > 0)
        return action.Done("close survivor");

    // 抵达避险/掩体目标
    float goalDist = AIPathMovement_GetDistance2D(pos, g_TankReflex[actor].evadeGoal);
    if (goalDist <= TANK_EVADE_ARRIVE_DIST)
    {
        if (mode == TankEvade_Focus)
            g_TankReflex[actor].coverRockUntil = now + TANK_EVADE_COVER_ROCK_WINDOW;
        return action.Done(mode == TankEvade_Focus ? "cover reached" : "fire cleared");
    }

    // 停滞检测防卡死
    if (GetVectorDistance(pos, g_TankReflex[actor].evadeProgressPos) >= TANK_EVADE_STALL_DIST)
    {
        g_TankReflex[actor].evadeProgressTime = now;
        g_TankReflex[actor].evadeProgressPos = pos;
    }
    else if (now - g_TankReflex[actor].evadeProgressTime >= TANK_EVADE_STALL_TIME)
    {
        return action.Done("evade stalled");
    }

    // 驱动原生 ILocomotion::Approach（带轻量 Tank Hull + 相邻 NavArea 绕障路点），100% 原版物理速度
    if (!Actions_ApproachWithAvoidance(actor, pos, g_TankReflex[actor].evadeGoal, -1, now))
        return action.Done("locomotion unavailable");

    return action.Continue();
}

void EvadeAction_OnEnd(BehaviorAction action, int actor, BehaviorAction nextAction, ActionResult result)
{
    if (actor >= 1 && actor <= MaxClients && g_TankSubAction[actor] == action)
    {
        g_TankSubAction[actor] = INVALID_ACTION;
        Evade_ClearState(actor);
    }
}

Action EvadeAction_OnStuck(BehaviorAction action, int actor, ActionDesiredResult result)
{
    if (actor < 1 || actor > MaxClients || g_TankSubAction[actor] != action)
        return Plugin_Continue;
    g_TankReflex[actor].lastStuckTime = GetEngineTime();
    return action.TryDone(RESULT_IMPORTANT, "evade stuck");
}

Action EvadeAction_OnInjured(BehaviorAction action, int actor, Address takedamageinfo, ActionDesiredResult result)
{
    if (actor < 1 || actor > MaxClients || !isAiTank(actor))
        return Plugin_Continue;

    float dmg;
    int dmgType;
    if (Actions_ReadTakeDamage(takedamageinfo, dmg, dmgType) && dmg > 0.0 && !(dmgType & DMG_BURN))
        Reflex_RecordDamage(actor, takedamageinfo, dmg, GetEngineTime());

    return Plugin_Continue;
}

// -------------------------------------------------------------------------
// TankAttack 原生 Action 挂钩与事件反射（0 轮询）
// -------------------------------------------------------------------------

void Actions_HookTankAttack(int tank, BehaviorAction action)
{
    if (!Actions_IsAvailable() || action == INVALID_ACTION || !isAiTank(tank))
        return;
    if (g_TankAttackAction[tank] == action)
        return;

    State_EnsureOwner(tank);
    g_TankAttackAction[tank] = action;

    action.Update = TankAttack_OnUpdate;
    action.OnIgnite = TankAttack_OnIgnite;
    action.OnInjured = TankAttack_OnInjured;
    action.OnStuck = TankAttack_OnStuck;
    action.OnMoveToFailure = TankAttack_OnMoveToFailure;
    action.OnEnd = TankAttack_OnEnd;
}

void Actions_HookExistingTanks()
{
    if (!Actions_IsAvailable())
        return;

    for (int client = 1; client <= MaxClients; client++)
    {
        if (!isAiTank(client))
            continue;
        BehaviorAction act = ActionsManager.GetAction(client, ACT_NAME_TANK_ATTACK);
        if (act != INVALID_ACTION)
            Actions_HookTankAttack(client, act);
    }
}

void Actions_UnhookTankAttack(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    BehaviorAction act = g_TankAttackAction[client];
    g_TankAttackAction[client] = INVALID_ACTION;
    if (act == INVALID_ACTION || !Actions_IsAvailable())
        return;

    __action_removelistener(act, __action_processor_Update, TankAttack_OnUpdate, false);
    __action_removelistener(act, __action_processor_OnIgnite, TankAttack_OnIgnite, false);
    __action_removelistener(act, __action_processor_OnInjured, TankAttack_OnInjured, false);
    __action_removelistener(act, __action_processor_OnStuck, TankAttack_OnStuck, false);
    __action_removelistener(act, __action_processor_OnMoveToFailure, TankAttack_OnMoveToFailure, false);
    __action_removelistener(act, __action_processor_OnEnd, TankAttack_OnEnd, false);
}

public void OnActionCreated(BehaviorAction action, int actor, const char[] name)
{
    if (!g_cvEnable.BoolValue || !Actions_IsAvailable())
        return;
    if (action == INVALID_ACTION || actor < 1 || actor > MaxClients || !isAiTank(actor))
        return;

    if (strcmp(name, ACT_NAME_TANK_ATTACK, false) == 0)
        Actions_HookTankAttack(actor, action);
}

public void OnActionDestroyed(BehaviorAction action, int actor, const char[] name)
{
    if (action == INVALID_ACTION)
        return;

    if (actor >= 1 && actor <= MaxClients)
    {
        if (g_TankAttackAction[actor] == action)
            g_TankAttackAction[actor] = INVALID_ACTION;
        if (g_TankSubAction[actor] == action)
        {
            g_TankSubAction[actor] = INVALID_ACTION;
            Evade_ClearState(actor);
            HitProp_ClearActiveState(actor);
        }
        return;
    }

    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_TankAttackAction[i] == action)
            g_TankAttackAction[i] = INVALID_ACTION;
        if (g_TankSubAction[i] == action)
        {
            g_TankSubAction[i] = INVALID_ACTION;
            Evade_ClearState(i);
            HitProp_ClearActiveState(i);
        }
    }
}

void TankAttack_OnEnd(BehaviorAction action, int actor, BehaviorAction nextAction, ActionResult result)
{
    if (actor >= 1 && actor <= MaxClients && g_TankAttackAction[actor] == action)
        g_TankAttackAction[actor] = INVALID_ACTION;
}

bool TankAttack_CanSuspendForSubAction(int tank)
{
    if (!g_cvEnable.BoolValue || !Actions_IsAvailable() || !Actions_HasLocomotion())
        return false;
    if (!isAiTank(tank))
        return false;
    Actions_ReconcilePendingSubAction(tank, GetEngineTime());
    if (g_TankSubAction[tank] != INVALID_ACTION)
        return false;
    if (GetEntityMoveType(tank) != MOVETYPE_WALK || L4D_IsPlayerStaggering(tank))
        return false;
    if (g_Tank[tank].throwing || g_Tank[tank].moveActive || g_Tank[tank].rockReason != TankRock_None)
        return false;
    if (g_Tank[tank].ridingUser != 0)
        return false;
    return true;
}

Action TankAttack_OnUpdate(BehaviorAction action, int actor, float interval, ActionResult result)
{
    if (!TankAttack_CanSuspendForSubAction(actor))
        return Plugin_Continue;

    State_EnsureOwner(actor);
    float now = GetEngineTime();
    float pos[3];
    GetClientAbsOrigin(actor, pos);

    // 梯子口不挂起子 Action，防止打断上梯
    if (Movement_IsLadderZone(actor, pos))
        return Plugin_Continue;

    // 1. 活体火源踩火/近火规避（仅场上存在活体 inferno 或刚由打铁/OnIgnite 登记时检查，平常 0 开销）
    if (g_cvEvadeFire.BoolValue && now >= g_TankReflex[actor].evadeFireCooldownUntil &&
        (g_TankReflex[actor].pendingEvadeFire ||
        (g_hActiveInfernos != null && g_hActiveInfernos.Length > 0 && now >= g_TankReflex[actor].nextFireScanTime)))
    {
        g_TankReflex[actor].nextFireScanTime = now + TANK_FIRE_SCAN_INTERVAL;
        g_TankReflex[actor].pendingEvadeFire = false;

        float firePos[3], fireDist;
        if (Inferno_FindNearestDanger(pos, TANK_FIRE_PROX_RADIUS, firePos, fireDist))
        {
            float closeDist;
            if (Reflex_FindClosestVisibleSurvivor(actor, pos, TANK_EVADE_FIRE_CLOSE_DIST, closeDist) <= 0)
            {
                float escapeGoal[3];
                if (Evade_FindFireEscapeGoal(actor, pos, firePos, escapeGoal))
                {
                    BehaviorAction evade = Evade_CreateAction(actor, TankEvade_Fire, escapeGoal, now);
                    if (evade != INVALID_ACTION)
                        return action.SuspendFor(evade, "AnneTankEvade:FireProx");
                }
            }
        }
    }

    // 2. 主动打铁战术评估（内部已做 0.30s 节流）
    if (g_cvHitProp.BoolValue)
    {
        BehaviorAction hitProp = HitProp_TryCreateAction(actor, pos, now);
        if (hitProp != INVALID_ACTION)
            return action.SuspendFor(hitProp, "AnneTankHitProp");
    }

    return Plugin_Continue;
}

Action TankAttack_OnIgnite(BehaviorAction action, int actor, ActionDesiredResult result)
{
    if (!g_cvEnable.BoolValue || !g_cvEvadeFire.BoolValue || !TankAttack_CanSuspendForSubAction(actor))
        return Plugin_Continue;

    State_EnsureOwner(actor);
    float now = GetEngineTime();
    if (now < g_TankReflex[actor].evadeFireCooldownUntil)
        return Plugin_Continue;

    float pos[3];
    GetClientAbsOrigin(actor, pos);
    if (Movement_IsLadderZone(actor, pos))
        return Plugin_Continue;

    float closeDist;
    if (Reflex_FindClosestVisibleSurvivor(actor, pos, TANK_EVADE_FIRE_CLOSE_DIST, closeDist) > 0)
        return Plugin_Continue;

    // 优先绕开附近活体 inferno；若为火焰弹瞬间点燃则以最近攻击者方向做短距避险并设长冷却防死循环
    float firePos[3], fireDist;
    bool hasInferno = Inferno_FindNearestDanger(pos, 280.0, firePos, fireDist);
    float escapeGoal[3];
    bool foundGoal = false;
    if (hasInferno)
    {
        foundGoal = Evade_FindFireEscapeGoal(actor, pos, firePos, escapeGoal);
    }
    else
    {
        foundGoal = Evade_FindFocusCoverGoal(actor, pos, escapeGoal);
        if (foundGoal)
            g_TankReflex[actor].evadeFireCooldownUntil = now + 8.0;
    }

    if (!foundGoal)
        return Plugin_Continue;

    BehaviorAction evade = Evade_CreateAction(actor, TankEvade_Fire, escapeGoal, now);
    if (evade == INVALID_ACTION)
        return Plugin_Continue;

    if (!hasInferno)
        g_TankReflex[actor].evadeFireCooldownUntil = now + 8.0;

    return action.TrySuspendFor(evade, RESULT_IMPORTANT, "AnneTankEvade:OnIgnite");
}

Action TankAttack_OnInjured(BehaviorAction action, int actor, Address takedamageinfo, ActionDesiredResult result)
{
    if (!g_cvEnable.BoolValue || actor < 1 || actor > MaxClients || !isAiTank(actor))
        return Plugin_Continue;

    State_EnsureOwner(actor);
    float now = GetEngineTime();
    Actions_ReconcilePendingSubAction(actor, now);

    // 顶层子 Action 活跃时事件已由子 Action 处理，防止事件冒泡双计伤害
    if (g_TankSubAction[actor] != INVALID_ACTION)
        return Plugin_Continue;

    float damage;
    int dmgType;
    if (!Actions_ReadTakeDamage(takedamageinfo, damage, dmgType) || damage <= 0.0)
        return Plugin_Continue;

    // 火伤不计入枪线集火 DPS；若踩在活体火源上则按躲火处理
    if (dmgType & DMG_BURN)
    {
        if (g_cvEvadeFire.BoolValue && now >= g_TankReflex[actor].evadeFireCooldownUntil &&
            g_hActiveInfernos != null && g_hActiveInfernos.Length > 0 &&
            TankAttack_CanSuspendForSubAction(actor))
        {
            float pos[3], firePos[3], fireDist;
            GetClientAbsOrigin(actor, pos);
            if (!Movement_IsLadderZone(actor, pos) &&
                Inferno_FindNearestDanger(pos, TANK_FIRE_PROX_RADIUS, firePos, fireDist))
            {
                float closeDist;
                if (Reflex_FindClosestVisibleSurvivor(actor, pos, TANK_EVADE_FIRE_CLOSE_DIST, closeDist) <= 0)
                {
                    float escapeGoal[3];
                    if (Evade_FindFireEscapeGoal(actor, pos, firePos, escapeGoal))
                    {
                        BehaviorAction evade = Evade_CreateAction(actor, TankEvade_Fire, escapeGoal, now);
                        if (evade != INVALID_ACTION)
                            return action.TrySuspendFor(evade, RESULT_IMPORTANT, "AnneTankEvade:BurnFloor");
                    }
                }
            }
        }
        return Plugin_Continue;
    }

    Reflex_RecordDamage(actor, takedamageinfo, damage, now);

    // 高集火撤掩体判定
    if (!g_cvEvadeFocus.BoolValue || now < g_TankReflex[actor].evadeFocusCooldownUntil)
        return Plugin_Continue;
    if (!TankAttack_CanSuspendForSubAction(actor))
        return Plugin_Continue;

    float windowDmg = Reflex_GetWindowDamage(actor, TANK_FOCUS_WINDOW_SEC, now);
    if (windowDmg < TANK_FOCUS_EVADE_DMG)
        return Plugin_Continue;

    float pos[3];
    GetClientAbsOrigin(actor, pos);
    if (Movement_IsLadderZone(actor, pos))
        return Plugin_Continue;

    // 近距离能直接拍人时不撤掩体
    float closeDist;
    if (Reflex_FindClosestVisibleSurvivor(actor, pos, TANK_FOCUS_EVADE_MIN_DIST, closeDist) > 0)
        return Plugin_Continue;

    float coverGoal[3];
    if (!Evade_FindFocusCoverGoal(actor, pos, coverGoal))
    {
        g_TankReflex[actor].evadeFocusCooldownUntil = now + 2.0;
        return Plugin_Continue;
    }

    BehaviorAction evade = Evade_CreateAction(actor, TankEvade_Focus, coverGoal, now);
    if (evade == INVALID_ACTION)
        return Plugin_Continue;

    return action.TrySuspendFor(evade, RESULT_IMPORTANT, "AnneTankEvade:FocusFire");
}

Action TankAttack_OnStuck(BehaviorAction action, int actor, ActionDesiredResult result)
{
    if (!g_cvEnable.BoolValue || actor < 1 || actor > MaxClients || !isAiTank(actor))
        return Plugin_Continue;

    float now = GetEngineTime();
    g_TankReflex[actor].lastStuckTime = now;
    Movement_Reset(actor);
    // 刚卡住时短暂推迟打铁，优先让引擎原生脱困
    if (g_TankHitProp[actor].nextEvalTime < now + HITPROP_RETRY_BACKOFF)
        g_TankHitProp[actor].nextEvalTime = now + HITPROP_RETRY_BACKOFF;
    return Plugin_Continue;
}

Action TankAttack_OnMoveToFailure(BehaviorAction action, int actor, Address path, any type, ActionDesiredResult result)
{
    if (!g_cvEnable.BoolValue || actor < 1 || actor > MaxClients || !isAiTank(actor))
        return Plugin_Continue;

    float now = GetEngineTime();
    g_TankReflex[actor].lastMoveFailTime = now;
    Movement_Reset(actor);
    if (g_TankHitProp[actor].nextEvalTime < now + 0.8)
        g_TankHitProp[actor].nextEvalTime = now + 0.8;
    return Plugin_Continue;
}

// -------------------------------------------------------------------------
// OnPlayerRunCmd 协作入口（掩体投石 & 子 Action 输入控制让权）
// -------------------------------------------------------------------------

bool Reflex_TryCoverRock(int tank, int &buttons, const float tankPos[3], bool onGround, bool ladderZone, float now)
{
    if (!g_cvEvadeFocus.BoolValue || g_TankReflex[tank].coverRockUntil <= now)
        return false;
    if (!onGround || ladderZone || g_Tank[tank].throwing || g_Tank[tank].moveActive || g_Tank[tank].rockReason != TankRock_None)
        return false;
    if (Actions_IsSubActionActive(tank))
        return false;

    // 撤到掩体后，若近处无人贴脸且有可投石目标，优先发出一发掩体投石
    float closeDist;
    if (Reflex_FindClosestVisibleSurvivor(tank, tankPos, TANK_CANCEL_ROCK_CLOSE_DIST, closeDist) > 0)
    {
        g_TankReflex[tank].coverRockUntil = 0.0;
        return false;
    }

    int aimTarget = Combat_SelectNormalRockTarget(tank, false);
    if (aimTarget <= 0)
        return false;

    float targetPos[3];
    GetClientAbsOrigin(aimTarget, targetPos);
    float dist = GetVectorDistance(tankPos, targetPos);
    float maxRange = g_cvThrowMaxDist.FloatValue;
    if (maxRange < 750.0)
        maxRange = 750.0;
    if (dist < g_cvThrowMinDist.FloatValue || dist > maxRange)
        return false;

    g_TankReflex[tank].coverRockUntil = 0.0;
    buttons |= IN_ATTACK2;
    g_Tank[tank].rockAimUser = GetClientUserId(aimTarget);
    g_Tank[tank].rockPendingUntil = now + ROCK_PENDING_HOLD_TIME;
    if (log != null)
        log.debugAll("%N cover rock at %N (dist=%.0f)", tank, aimTarget, dist);
    return true;
}

bool Actions_HandleSubActionRunCmd(int tank, int &buttons, float vel[3], float angles[3], const float pos[3], float now, Action &result)
{
    Actions_ReconcilePendingSubAction(tank, now);
    if (!Actions_IsSubActionActive(tank))
        return false;

    if (g_TankReflex[tank].subKind == TankSub_HitProp)
    {
        if (HitProp_OnRunCmd(tank, buttons, vel, angles, pos, now))
            result = Plugin_Changed;
        return true;
    }

    if (g_TankReflex[tank].subKind == TankSub_Evade)
    {
        int oldButtons = buttons;
        buttons &= ~(IN_ATTACK2 | IN_JUMP | IN_DUCK);
        if (buttons != oldButtons)
            result = Plugin_Changed;
        return true;
    }

    return false;
}
