#if defined _ai_tank3_actions_reflex_included
    #endinput
#endif
#define _ai_tank3_actions_reflex_included

// =========================================================================
// actions.ext 原生事件反射、ILocomotion 封装、AnneTankEvade（躲火）与投石起手判断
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

    delete gd;

    if (!Actions_HasLocomotion() && log != null)
        log.error("ILocomotion SDKCalls unavailable from %s: custom actions disabled gracefully", GAMEDATA_ACTIONS);
}

void Actions_ShutdownGameData()
{
    delete g_hSdkMyNextBotPointer;
    delete g_hSdkGetLocomotionInterface;
    delete g_hSdkLocomotionApproach;
    delete g_hSdkLocomotionFaceTowards;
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
                if (g_TankReflex[tank].subKind == TankSub_Evade)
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
        bool avoidFire = g_TankReflex[tank].subKind == TankSub_Evade &&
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
                if (g_TankReflex[tank].subKind == TankSub_Evade)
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

            // L4D2 DT_Inferno 仅暴露 m_fireCount 与 m_fireX/Y/ZDelta（紧凑活火点数组，无 CS:GO 的 m_bFireIsBurning）
            if (HasEntProp(ent, Prop_Send, "m_fireXDelta"))
            {
                for (int k = 0; k < count; k++)
                {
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

    // 同一时间桶累加，避免高频命中挤掉仍在起手判断窗口内的伤害。
    int bucket = RoundToFloor(now * TANK_DMG_BUCKETS_PER_SEC);
    int slot = bucket % TANK_DMG_WINDOW_SLOTS;
    if (RoundToFloor(g_TankReflex[tank].dmgTime[slot] * TANK_DMG_BUCKETS_PER_SEC) != bucket)
        g_TankReflex[tank].dmgAmount[slot] = 0.0;
    g_TankReflex[tank].dmgTime[slot] = now;
    g_TankReflex[tank].dmgAmount[slot] += damage;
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
// 受压时拦截普通投石起手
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

// -------------------------------------------------------------------------
// AnneTankEvade：躲火选点与原生 Actions 子状态机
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

BehaviorAction Evade_CreateAction(int tank, const float goal[3], float now)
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
    g_TankReflex[tank].evadeGoal = goal;
    g_TankReflex[tank].evadeDeadline = now + TANK_EVADE_FIRE_TIMEOUT;
    g_TankReflex[tank].evadeProgressTime = now;
    g_TankReflex[tank].evadeProgressPos = pos;
    g_TankReflex[tank].pendingEvadeFire = false;
    g_TankReflex[tank].ResetWaypoint();

    g_TankReflex[tank].evadeFireCooldownUntil = now + TANK_FIRE_EVADE_COOLDOWN;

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
    g_TankReflex[tank].evadeGoal = NULL_VECTOR;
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
        log.debugAll("%N start AnneTankEvade -> (%.0f, %.0f, %.0f)", actor,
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

    if (!g_cvEvadeFire.BoolValue)
        return action.Done("cvar disabled");

    if (GetEntityMoveType(actor) != MOVETYPE_WALK || L4D_IsPlayerStaggering(actor))
        return action.Done("non-walk or stagger");

    float now = GetEngineTime();
    if (now >= g_TankReflex[actor].evadeDeadline)
        return action.Done("timeout");

    float pos[3];
    GetClientAbsOrigin(actor, pos);

    // 贴脸生还者立即终止躲避回头拍人
    float closeDist;
    if (Reflex_FindClosestVisibleSurvivor(actor, pos, TANK_EVADE_FIRE_CLOSE_DIST, closeDist) > 0)
        return action.Done("close survivor");

    if (AIPathMovement_GetDistance2D(pos, g_TankReflex[actor].evadeGoal) <= TANK_EVADE_ARRIVE_DIST)
        return action.Done("fire cleared");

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
                    BehaviorAction evade = Evade_CreateAction(actor, escapeGoal, now);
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

    // 只有附近确有地面火源才需要绕行。
    float firePos[3], fireDist, escapeGoal[3];
    if (!Inferno_FindNearestDanger(pos, 280.0, firePos, fireDist) ||
        !Evade_FindFireEscapeGoal(actor, pos, firePos, escapeGoal))
        return Plugin_Continue;

    BehaviorAction evade = Evade_CreateAction(actor, escapeGoal, now);
    if (evade == INVALID_ACTION)
        return Plugin_Continue;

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
                        BehaviorAction evade = Evade_CreateAction(actor, escapeGoal, now);
                        if (evade != INVALID_ACTION)
                            return action.TrySuspendFor(evade, RESULT_IMPORTANT, "AnneTankEvade:BurnFloor");
                    }
                }
            }
        }
        return Plugin_Continue;
    }

    Reflex_RecordDamage(actor, takedamageinfo, damage, now);
    return Plugin_Continue;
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
// OnPlayerRunCmd 协作入口（子 Action 输入控制让权）
// -------------------------------------------------------------------------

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
