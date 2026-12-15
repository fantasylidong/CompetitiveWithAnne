#if defined _infected_control_visibility_included
    #endinput
#endif
#define _infected_control_visibility_included

#define MASK_ZOMBIESOLID_IC (MASK_NPCSOLID | 0x200)
#define MASK_L4D_VISION_IC  (CONTENTS_SOLID | CONTENTS_MOVEABLE | 0x40 | CONTENTS_MONSTER | CONTENTS_IGNORE_NODRAW_OPAQUE)
// VMT_DISREGARD_FOV (0x1) | VMT_DISREGARD_LIGHT (0x2) | VMT_DISREGARD_OBSCURED (0x4)
#define VIS_MODIFIERS_IC    7
// TerrorNavArea::FindRandomSpot 仅抬高 +10u；落差超过该阈值可能落入下方另一块 NavArea，
// 视线检测不得继续拿落前 areaAddr 做 Nav PVS 短路。
#define MAX_SAME_AREA_DROP_Z 24.0
// 单次 DropToGround 落差上限：超过 36u 往往意味着候选点穿透单面地形 displacement
// 落到地图底板（如 c14m1_junkyard 触发 c14_kill_cheaters 或地形下方卡死），直接拒点。
#define MAX_SPAWN_LANDING_DROP_Z 36.0
#define MASK_DEEP_LIQUID_IC (CONTENTS_WATER | CONTENTS_SLIME)

// 生还者眼位和左右视点每帧只采集一次，候选扫描期间复用固定数组。
static int g_VisibilitySnapshotClients[MAXPLAYERS + 1];
static bool g_VisibilitySnapshotIncap[MAXPLAYERS + 1];
static float g_VisibilitySnapshotEyes[MAXPLAYERS + 1][3];
static float g_VisibilitySnapshotEyesL[MAXPLAYERS + 1][3];
static float g_VisibilitySnapshotEyesR[MAXPLAYERS + 1][3];
static float g_VisibilitySnapshotEyesFlat[(MAXPLAYERS + 1) * 3];
static float g_VisibilitySnapshotEyesLFlat[(MAXPLAYERS + 1) * 3];
static float g_VisibilitySnapshotEyesRFlat[(MAXPLAYERS + 1) * 3];
static float g_VisibilitySnapshotForward[MAXPLAYERS + 1][2];
static float g_VisibilitySnapshotFogEndSq[MAXPLAYERS + 1];
static int g_VisibilitySnapshotCount;
static int g_VisibilitySnapshotRayMode;
static int g_VisibilitySnapshotTick = -1;
static bool g_VisibilitySnapshotReady;
static bool g_VisibilitySnapshotHasIncap;
static bool g_bFogOffsetsResolved;
static int g_iFogEnableOffset = -1;
static int g_iFogEndOffset = -1;
static int g_iPlayerFogCtrlOffset = -1;
static int g_iCtrlFogEnableOffset = -1;
static int g_iCtrlFogEndOffset = -1;

static void Visibility_EnsureFogOffsetsResolved()
{
    if (g_bFogOffsetsResolved)
        return;
    g_bFogOffsetsResolved = true;

    int enableOff = FindSendPropInfo("CTerrorPlayer", "m_fog.enable");
    int endOff = FindSendPropInfo("CTerrorPlayer", "m_fog.end");
    if (enableOff > 0 && endOff > 0)
    {
        g_iFogEnableOffset = enableOff;
        g_iFogEndOffset = endOff;
    }

    int ctrlOff = FindSendPropInfo("CTerrorPlayer", "m_PlayerFog.m_hCtrl");
    int ctrlEnableOff = FindSendPropInfo("CFogController", "m_fog.enable");
    int ctrlEndOff = FindSendPropInfo("CFogController", "m_fog.end");
    if (ctrlOff > 0 && ctrlEnableOff > 0 && ctrlEndOff > 0)
    {
        g_iPlayerFogCtrlOffset = ctrlOff;
        g_iCtrlFogEnableOffset = ctrlEnableOff;
        g_iCtrlFogEndOffset = ctrlEndOff;
    }
}

static float Visibility_ReadFogEndSqFromFields(int entity, int enableOff, int endOff)
{
    if (entity <= 0 || !IsValidEntity(entity) || enableOff <= 0 || endOff <= 0)
        return 0.0;
    if (GetEntData(entity, enableOff, 1) == 0)
        return 0.0;
    float fogEnd = GetEntDataFloat(entity, endOff);
    if (fogEnd <= 0.0)
        return 0.0;
    return fogEnd * fogEnd;
}

static float Visibility_ReadSurvivorFogEndSq(int client)
{
    Visibility_EnsureFogOffsetsResolved();
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return 0.0;

    float fogEndSq = Visibility_ReadFogEndSqFromFields(
        client, g_iFogEnableOffset, g_iFogEndOffset);
    if (fogEndSq > 0.0)
        return fogEndSq;

    if (g_iPlayerFogCtrlOffset > 0
        && g_iCtrlFogEnableOffset > 0
        && g_iCtrlFogEndOffset > 0)
    {
        int ctrl = GetEntDataEnt2(client, g_iPlayerFogCtrlOffset);
        if (ctrl > MaxClients && IsValidEntity(ctrl))
        {
            static char cls[32];
            GetEntityClassname(ctrl, cls, sizeof(cls));
            if (strcmp(cls, "env_fog_controller") == 0)
            {
                fogEndSq = Visibility_ReadFogEndSqFromFields(
                    ctrl, g_iCtrlFogEnableOffset, g_iCtrlFogEndOffset);
                if (fogEndSq > 0.0)
                    return fogEndSq;
            }
        }
    }

    return 0.0;
}

stock bool Visibility_HasCurrentEyeSnapshot()
{
    return g_VisibilitySnapshotReady
        && g_VisibilitySnapshotTick == GetGameTickCount();
}

stock void Visibility_ClearEyeSnapshot()
{
    if (g_bSpawnAccel)
        AnneSpawn_ClearSurvivorSnapshot();

    g_VisibilitySnapshotCount = 0;
    g_VisibilitySnapshotRayMode = 0;
    g_VisibilitySnapshotTick = -1;
    g_VisibilitySnapshotReady = false;
    g_VisibilitySnapshotHasIncap = false;
}

stock void Visibility_RefreshEyeSnapshot()
{
    const float SIDE = 16.0;
    g_VisibilitySnapshotReady = false;
    g_VisibilitySnapshotCount = 0;
    g_VisibilitySnapshotHasIncap = false;

    for (int client = 1; client <= MaxClients; client++)
    {
        if (!IsClientInGame(client) || GetClientTeam(client) != TEAM_SURVIVOR || !IsPlayerAlive(client))
            continue;

        int slot = g_VisibilitySnapshotCount++;
        g_VisibilitySnapshotClients[slot] = client;
        bool incap = L4D_IsPlayerIncapacitated(client);
        g_VisibilitySnapshotIncap[slot] = incap;
        if (incap)
            g_VisibilitySnapshotHasIncap = true;
        GetClientEyePosition(client, g_VisibilitySnapshotEyes[slot]);
        g_VisibilitySnapshotFogEndSq[slot] = Visibility_ReadSurvivorFogEndSq(client);

        // 搜索会话可能跨帧并保留旧 ray mode，因此左右眼位始终同步刷新。
        float ang[3], fwd[3], right[3], up[3];
        GetClientEyeAngles(client, ang);
        GetAngleVectors(ang, fwd, right, up);
        g_VisibilitySnapshotForward[slot][0] = fwd[0];
        g_VisibilitySnapshotForward[slot][1] = fwd[1];

        g_VisibilitySnapshotEyesL[slot][0] = g_VisibilitySnapshotEyes[slot][0] - right[0] * SIDE;
        g_VisibilitySnapshotEyesL[slot][1] = g_VisibilitySnapshotEyes[slot][1] - right[1] * SIDE;
        g_VisibilitySnapshotEyesL[slot][2] = g_VisibilitySnapshotEyes[slot][2] - right[2] * SIDE;
        g_VisibilitySnapshotEyesR[slot][0] = g_VisibilitySnapshotEyes[slot][0] + right[0] * SIDE;
        g_VisibilitySnapshotEyesR[slot][1] = g_VisibilitySnapshotEyes[slot][1] + right[1] * SIDE;
        g_VisibilitySnapshotEyesR[slot][2] = g_VisibilitySnapshotEyes[slot][2] + right[2] * SIDE;

        for (int axis = 0; axis < 3; axis++)
        {
            int flatIndex = slot * 3 + axis;
            g_VisibilitySnapshotEyesFlat[flatIndex] = g_VisibilitySnapshotEyes[slot][axis];
            g_VisibilitySnapshotEyesLFlat[flatIndex] = g_VisibilitySnapshotEyesL[slot][axis];
            g_VisibilitySnapshotEyesRFlat[flatIndex] = g_VisibilitySnapshotEyesR[slot][axis];
        }
    }

    g_VisibilitySnapshotRayMode = gCV.iVisRayMode;
    if (g_VisibilitySnapshotRayMode == 2)
        g_VisibilitySnapshotRayMode = (g_VisibilitySnapshotCount > 4) ? 0 : 1;

    if (g_bSpawnAccel)
    {
        AnneSpawn_SetSurvivorSnapshot(
            g_VisibilitySnapshotClients,
            g_VisibilitySnapshotIncap,
            g_VisibilitySnapshotEyesFlat,
            g_VisibilitySnapshotEyesLFlat,
            g_VisibilitySnapshotEyesRFlat,
            g_VisibilitySnapshotCount
        );
    }

    g_VisibilitySnapshotTick = GetGameTickCount();
    g_VisibilitySnapshotReady = true;
}

stock void Visibility_EnsureCurrentEyeSnapshot()
{
    if (!Visibility_HasCurrentEyeSnapshot())
        Visibility_RefreshEyeSnapshot();
}

stock int Visibility_GetEyeSnapshotCount()
{
    return Visibility_HasCurrentEyeSnapshot() ? g_VisibilitySnapshotCount : 0;
}

stock bool Visibility_GetEyeSnapshot(int slot, int &client, float eyes[3], float viewDir[2])
{
    if (!Visibility_HasCurrentEyeSnapshot() || slot < 0 || slot >= g_VisibilitySnapshotCount)
        return false;

    client = g_VisibilitySnapshotClients[slot];
    eyes[0] = g_VisibilitySnapshotEyes[slot][0];
    eyes[1] = g_VisibilitySnapshotEyes[slot][1];
    eyes[2] = g_VisibilitySnapshotEyes[slot][2];
    viewDir[0] = g_VisibilitySnapshotForward[slot][0];
    viewDir[1] = g_VisibilitySnapshotForward[slot][1];
    return true;
}

stock bool Visibility_GetClientEyeSnapshot(int wantedClient, float eyes[3])
{
    if (!Visibility_HasCurrentEyeSnapshot())
        return false;

    for (int slot = 0; slot < g_VisibilitySnapshotCount; slot++)
    {
        if (g_VisibilitySnapshotClients[slot] != wantedClient)
            continue;
        eyes[0] = g_VisibilitySnapshotEyes[slot][0];
        eyes[1] = g_VisibilitySnapshotEyes[slot][1];
        eyes[2] = g_VisibilitySnapshotEyes[slot][2];
        return true;
    }
    return false;
}

bool RayClear(const float src[3], const float dst[3], int mask)
{
    // Trace filter 回调不得嵌套发起 Trace；这里使用同步全局结果避免热路径 Handle 分配。
    TR_TraceRayFilter(src, dst, mask, RayType_EndPoint, TraceFilter);
    return !TR_DidHit() || TR_GetFraction() >= 0.99;
}

int GetEffectiveVisibilityRayMode()
{
    if (Visibility_HasCurrentEyeSnapshot())
        return g_VisibilitySnapshotRayMode;

    int mode = gCV.iVisRayMode;
    if (mode == 2)
        mode = (CountAliveSurvivors() > 4) ? 0 : 1;
    return mode;
}

bool IsPosVisibleSDKWithMode(
    const float pos[3], bool teleportMode, int effectiveRayMode,
    Address navArea = Address_Null)
{
    float head[3];
    head[0] = pos[0]; head[1] = pos[1]; head[2] = pos[2] + 62.0;

    float chest[3];
    chest[0] = pos[0]; chest[1] = pos[1]; chest[2] = pos[2] + 32.0;

    const float SIDE = 16.0;
    int areaFlags = view_as<int>(navArea);

    if (Visibility_HasCurrentEyeSnapshot())
    {
        for (int slot = 0; slot < g_VisibilitySnapshotCount; slot++)
        {
            if (teleportMode && g_VisibilitySnapshotIncap[slot] && gCV.bIgnoreIncapSight)
                continue;

            int client = g_VisibilitySnapshotClients[slot];
            // 传入已知 navArea 与 VIS_MODIFIERS_IC(0x7)：引擎直接走
            // CTraceFilterNoNPCsOrPlayer + MASK_L4D_VISION + 雾效，不触发 GetNearestNavArea。
            if (L4D2_IsVisibleToPlayer(client, TEAM_SURVIVOR, VIS_MODIFIERS_IC, areaFlags, head))
                return true;

            if (L4D2_IsVisibleToPlayer(client, TEAM_SURVIVOR, VIS_MODIFIERS_IC, areaFlags, chest))
                return true;

            if (effectiveRayMode == 1)
            {
                float fogEndSq = g_VisibilitySnapshotFogEndSq[slot];
                if (fogEndSq <= 0.0
                    || GetVectorDistance(g_VisibilitySnapshotEyes[slot], head, true) < fogEndSq)
                {
                    if (RayClear(g_VisibilitySnapshotEyesL[slot], head, MASK_L4D_VISION_IC)
                        || RayClear(g_VisibilitySnapshotEyesR[slot], head, MASK_L4D_VISION_IC))
                    {
                        return true;
                    }
                }
            }
        }
        return false;
    }

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i))
            continue;
        if (teleportMode && L4D_IsPlayerIncapacitated(i) && gCV.bIgnoreIncapSight)
            continue;

        if (L4D2_IsVisibleToPlayer(i, TEAM_SURVIVOR, VIS_MODIFIERS_IC, areaFlags, head))
            return true;

        if (L4D2_IsVisibleToPlayer(i, TEAM_SURVIVOR, VIS_MODIFIERS_IC, areaFlags, chest))
            return true;

        if (effectiveRayMode == 1)
        {
            float eyes[3];
            GetClientEyePosition(i, eyes);

            float fogEndSq = Visibility_ReadSurvivorFogEndSq(i);
            if (fogEndSq <= 0.0 || GetVectorDistance(eyes, head, true) < fogEndSq)
            {
                float ang[3], fwd[3], right[3], up[3];
                GetClientEyeAngles(i, ang);
                GetAngleVectors(ang, fwd, right, up);

                float eyesL[3];
                eyesL[0] = eyes[0] - right[0] * SIDE;
                eyesL[1] = eyes[1] - right[1] * SIDE;
                eyesL[2] = eyes[2] - right[2] * SIDE;

                float eyesR[3];
                eyesR[0] = eyes[0] + right[0] * SIDE;
                eyesR[1] = eyes[1] + right[1] * SIDE;
                eyesR[2] = eyes[2] + right[2] * SIDE;

                if (RayClear(eyesL, head, MASK_L4D_VISION_IC)
                    || RayClear(eyesR, head, MASK_L4D_VISION_IC))
                {
                    return true;
                }
            }
        }
    }

    return false;
}

bool IsPosVisibleSDK(const float pos[3], bool teleportMode)
{
    return IsPosVisibleSDKWithMode(pos, teleportMode, GetEffectiveVisibilityRayMode());
}

// 复刻引擎 CTerrorGameRules::GetPlayerSpawnSpot -> DropToGround 并限制落差上限：
// 单次向下 36u 的 MASK_ZOMBIESOLID Hull 扫描同时判定卡体、过滤穿透单面地形
// displacement 落入地图底板/深水区，并拿到精确落地坐标。
bool Visibility_ResolveSpawnLandingDirect(const float pos[3], float outLanding[3])
{
    static const float mins[3] = { -16.0, -16.0, 0.0 };
    static const float maxs[3] = {  16.0,  16.0, 71.0 };
    float endPos[3];
    endPos[0] = pos[0];
    endPos[1] = pos[1];
    endPos[2] = pos[2] - MAX_SPAWN_LANDING_DROP_Z;
    TR_TraceHullFilter(pos, endPos, mins, maxs, MASK_ZOMBIESOLID_IC, TraceFilter_Stuck);
    if (TR_StartSolid() || TR_AllSolid() || TR_GetFraction() >= 1.0)
        return false;
    TR_GetEndPosition(outLanding);
    float head[3];
    head[0] = outLanding[0];
    head[1] = outLanding[1];
    head[2] = outLanding[2] + 62.0;
    if ((TR_GetPointContents(head) & MASK_DEEP_LIQUID_IC) != 0)
        return false;
    return true;
}

stock AnneSpawnSafetyResult Visibility_TestPointSafetyDirect(
    const float pos[3], bool teleportMode, int effectiveRayMode)
{
    Visibility_EnsureCurrentEyeSnapshot();
    if (WillStuck(pos))
        return AnneSpawnSafety_Stuck;
    if (IsPosVisibleSDKWithMode(pos, teleportMode, effectiveRayMode))
        return AnneSpawnSafety_Visible;
    return AnneSpawnSafety_Safe;
}

AnneSpawnSafetyResult Visibility_TestPointSafetyDirectEx(
    const float pos[3], Address navArea, bool teleportMode,
    int effectiveRayMode, float outLanding[3])
{
    Visibility_EnsureCurrentEyeSnapshot();
    outLanding[0] = pos[0];
    outLanding[1] = pos[1];
    outLanding[2] = pos[2];
    if (!Visibility_ResolveSpawnLandingDirect(pos, outLanding))
        return AnneSpawnSafety_Stuck;
    Address visArea = (pos[2] - outLanding[2] > MAX_SAME_AREA_DROP_Z)
        ? Address_Null : navArea;
    if (IsPosVisibleSDKWithMode(outLanding, teleportMode, effectiveRayMode, visArea))
        return AnneSpawnSafety_Visible;
    return AnneSpawnSafety_Safe;
}

stock bool IsPredictedSpawnLandingVisible(
    const float pos[3], bool teleportMode, int effectiveRayMode)
{
    float landing[3];
    if (!Visibility_ResolveSpawnLandingDirect(pos, landing))
        return false;
    return IsPosVisibleSDKWithMode(landing, teleportMode, effectiveRayMode);
}

// 高台在生还者眼位以上时，不能只靠高度凑够刷点安全距离。
bool Visibility_PassesLandingDistance(const float landing[3], float exclusion)
{
    float minSq = exclusion * exclusion;
    for (int slot = 0; slot < g_VisibilitySnapshotCount; slot++)
    {
        float dx = landing[0] - g_VisibilitySnapshotEyes[slot][0];
        float dy = landing[1] - g_VisibilitySnapshotEyes[slot][1];
        float dz = FloatMin(0.0, landing[2] - g_VisibilitySnapshotEyes[slot][2]);
        if (dx * dx + dy * dy + dz * dz < minSq)
            return false;
    }
    return g_VisibilitySnapshotCount > 0;
}

// Hull 边缘能挂在窄檐或碰撞裁剪面上。脚下中心还得在一步高度内踩到可站立的实体表面。
bool Visibility_HasLandingSupport(const float landing[3])
{
    float start[3], end[3], normal[3];
    start = landing;
    end = landing;
    start[2] += 2.0;
    end[2] -= 18.0;
    TR_TraceRayFilter(start, end, MASK_SOLID, RayType_EndPoint, TraceFilter_Landing);
    if (!TR_DidHit() || TR_StartSolid() || TR_AllSolid())
        return false;
    TR_GetPlaneNormal(INVALID_HANDLE, normal);
    return normal[2] >= 0.7;
}

static bool TraceFilter_Landing(int entity, int contentsMask)
{
    return TraceFilter_Stuck(entity, contentsMask) && TraceFilter(entity, contentsMask);
}

stock AnneSpawnSafetyResult Visibility_TestPointSafety(
    const float pos[3], bool teleportMode, int effectiveRayMode)
{
    Visibility_EnsureCurrentEyeSnapshot();

    if (SpawnAccel_CanUseNativeSafety())
    {
        return AnneSpawn_TestPointSafety(
            pos, teleportMode, gCV.bIgnoreIncapSight, effectiveRayMode);
    }

    return Visibility_TestPointSafetyDirect(
        pos, teleportMode, effectiveRayMode);
}

AnneSpawnSafetyResult Visibility_TestPointSafetyEx(
    const float pos[3], Address navArea, bool teleportMode,
    int effectiveRayMode, float outLanding[3])
{
    Visibility_EnsureCurrentEyeSnapshot();
    outLanding[0] = pos[0];
    outLanding[1] = pos[1];
    outLanding[2] = pos[2];

    if (SpawnAccel_CanUseNativeSafetyEx())
    {
        return AnneSpawn_TestPointSafetyEx(
            pos, navArea, teleportMode, gCV.bIgnoreIncapSight,
            effectiveRayMode, outLanding);
    }

    if (SpawnAccel_CanUseNativeSafety())
    {
        // 兼容旧版扩展：旧版仅提供 AnneSpawn_TestPointSafety。
        AnneSpawnSafetyResult res = AnneSpawn_TestPointSafety(
            pos, teleportMode, gCV.bIgnoreIncapSight, effectiveRayMode);
        if (res != AnneSpawnSafety_Safe)
            return res;
        if (!Visibility_ResolveSpawnLandingDirect(pos, outLanding))
            return AnneSpawnSafety_Stuck;
        Address visArea = (pos[2] - outLanding[2] > MAX_SAME_AREA_DROP_Z)
            ? Address_Null : navArea;
        if (IsPosVisibleSDKWithMode(outLanding, teleportMode, effectiveRayMode, visArea))
            return AnneSpawnSafety_Visible;
        return AnneSpawnSafety_Safe;
    }

    return Visibility_TestPointSafetyDirectEx(
        pos, navArea, teleportMode, effectiveRayMode, outLanding);
}

// 区域级 O(1) 引擎 m_completeSurvivorVisibility 预剪枝（雾效安全）。
// 传送模式若忽略倒地视线且场上有倒地生还者，跳过预剪枝交由逐点可见性精判。
stock bool Visibility_IsAreaCompletelyVisibleFast(Address areaAddr, bool teleportMode)
{
    if (areaAddr == Address_Null || !SpawnAccel_CanUseAreaCompleteVis())
        return false;
    if (teleportMode && gCV.bIgnoreIncapSight && g_VisibilitySnapshotHasIncap)
        return false;
    return AnneSpawn_IsAreaCompletelyVisible(areaAddr);
}

stock bool TraceFilter_Stuck(int entity, int contentsMask)
{
    if (entity <= MaxClients || !IsValidEntity(entity))
        return false;

    static char sClassName[24];
    GetEntityClassname(entity, sClassName, sizeof(sClassName));
    if ((strcmp(sClassName, "env_physics_blocker") == 0
        || strcmp(sClassName, "env_player_blocker") == 0)
        && !EnvBlockType(entity))
    {
        return false;
    }

    return true;
}

stock bool EnvBlockType(int entity)
{
    int BlockType = GetEntProp(entity, Prop_Data, "m_nBlockType");
    return !(BlockType == 1 || BlockType == 2);
}

bool WillStuck(const float at[3])
{
    static const float mins[3] = { -16.0, -16.0, 0.0 };
    static const float maxs[3] = {  16.0,  16.0, 71.0 };
    TR_TraceHullFilter(at, at, mins, maxs, MASK_ZOMBIESOLID_IC, TraceFilter_Stuck);
    return TR_DidHit();
}

#define HURT_TRIGGER_CACHE_MAX 256

enum struct HurtTriggerCacheEntry
{
    int entRef;
    bool dynamic;
    bool hasDisabledProp;
    float worldMin[3];
    float worldMax[3];
}

static HurtTriggerCacheEntry g_HurtTriggers[HURT_TRIGGER_CACHE_MAX];
static int g_iHurtTriggerCount;
static ArrayList g_HurtTriggerOverflow;
static bool g_bHurtTriggersLoaded;
static float g_fNextHurtTriggerRefresh;

void Visibility_ResetHurtTriggers()
{
    g_iHurtTriggerCount = 0;
    delete g_HurtTriggerOverflow;
    g_HurtTriggerOverflow = null;
    g_bHurtTriggersLoaded = false;
    g_fNextHurtTriggerRefresh = 0.0;
}

static bool Visibility_IsDynamicHurtTrigger(int entity)
{
    if (HasEntProp(entity, Prop_Data, "m_hMoveParent")
        && GetEntPropEnt(entity, Prop_Data, "m_hMoveParent") > 0)
    {
        return true;
    }
    if (HasEntProp(entity, Prop_Send, "moveparent")
        && GetEntPropEnt(entity, Prop_Send, "moveparent") > 0)
    {
        return true;
    }
    if (GetEntityMoveType(entity) != MOVETYPE_NONE)
        return true;
    return false;
}

static void Visibility_AddHurtTriggerClass(const char[] classname)
{
    int entity = -1;
    while ((entity = FindEntityByClassname(entity, classname)) != -1)
    {
        if (entity <= MaxClients || !IsValidEntity(entity))
            continue;

        HurtTriggerCacheEntry entry;
        entry.entRef = EntIndexToEntRef(entity);
        entry.dynamic = Visibility_IsDynamicHurtTrigger(entity);
        entry.hasDisabledProp = HasEntProp(entity, Prop_Data, "m_bDisabled");

        if (!entry.dynamic)
        {
            float origin[3];
            float mins[3];
            float maxs[3];
            GetEntPropVector(entity, Prop_Data, "m_vecAbsOrigin", origin);
            GetEntPropVector(entity, Prop_Send, "m_vecMins", mins);
            GetEntPropVector(entity, Prop_Send, "m_vecMaxs", maxs);
            for (int axis = 0; axis < 3; axis++)
            {
                entry.worldMin[axis] = origin[axis] + mins[axis];
                entry.worldMax[axis] = origin[axis] + maxs[axis];
            }
        }

        if (g_iHurtTriggerCount < HURT_TRIGGER_CACHE_MAX)
        {
            g_HurtTriggers[g_iHurtTriggerCount] = entry;
            g_iHurtTriggerCount++;
        }
        else
        {
            if (g_HurtTriggerOverflow == null)
                g_HurtTriggerOverflow = new ArrayList(sizeof(HurtTriggerCacheEntry));
            g_HurtTriggerOverflow.PushArray(entry);
        }
    }
}

static void Visibility_RefreshHurtTriggers()
{
    float now = GetGameTime();
    if (g_bHurtTriggersLoaded && now < g_fNextHurtTriggerRefresh)
        return;

    g_iHurtTriggerCount = 0;
    if (g_HurtTriggerOverflow != null)
        g_HurtTriggerOverflow.Clear();

    Visibility_AddHurtTriggerClass("trigger_hurt");
    Visibility_AddHurtTriggerClass("trigger_hurt_ghost");
    g_bHurtTriggersLoaded = true;
    g_fNextHurtTriggerRefresh = now + 1.0;
}

static bool Visibility_TestHurtTriggerEntry(
    const HurtTriggerCacheEntry entry,
    const float at[3],
    float pMin0, float pMin1, float pMin2,
    float pMax0, float pMax1, float pMax2)
{
    if (!entry.dynamic)
    {
        // 静态无 parent 的 trigger_hurt：热路径直接按预缓存世界坐标 AABB 剪枝，
        // 仅在实际相交时再校验实体存活与 m_bDisabled，避免无谓的 EntProp 读取。
        if (pMax0 < entry.worldMin[0] || pMin0 > entry.worldMax[0]
            || pMax1 < entry.worldMin[1] || pMin1 > entry.worldMax[1]
            || pMax2 < entry.worldMin[2] || pMin2 > entry.worldMax[2])
        {
            return false;
        }

        int entity = EntRefToEntIndex(entry.entRef);
        if (entity <= MaxClients || !IsValidEntity(entity))
            return false;
        if (entry.hasDisabledProp && GetEntProp(entity, Prop_Data, "m_bDisabled") != 0)
            return false;

        Debug_Print("[SPAWN BLOCK] hurtTrigger=%d pos=(%.1f %.1f %.1f) bounds=(%.1f %.1f %.1f)-(%.1f %.1f %.1f)",
                    entity, at[0], at[1], at[2],
                    entry.worldMin[0], entry.worldMin[1], entry.worldMin[2],
                    entry.worldMax[0], entry.worldMax[1], entry.worldMax[2]);
        return true;
    }

    // 动态或挂有 parent 的 trigger_hurt：回退实时读 EntProp，避免误判移动触发器。
    int entity = EntRefToEntIndex(entry.entRef);
    if (entity <= MaxClients || !IsValidEntity(entity))
        return false;
    if (entry.hasDisabledProp && GetEntProp(entity, Prop_Data, "m_bDisabled") != 0)
        return false;

    float origin[3];
    float triggerMin[3];
    float triggerMax[3];
    GetEntPropVector(entity, Prop_Data, "m_vecAbsOrigin", origin);
    GetEntPropVector(entity, Prop_Send, "m_vecMins", triggerMin);
    GetEntPropVector(entity, Prop_Send, "m_vecMaxs", triggerMax);
    triggerMin[0] += origin[0];
    triggerMax[0] += origin[0];
    if (pMax0 < triggerMin[0] || pMin0 > triggerMax[0])
        return false;
    triggerMin[1] += origin[1];
    triggerMax[1] += origin[1];
    if (pMax1 < triggerMin[1] || pMin1 > triggerMax[1])
        return false;
    triggerMin[2] += origin[2];
    triggerMax[2] += origin[2];
    if (pMax2 < triggerMin[2] || pMin2 > triggerMax[2])
        return false;

    Debug_Print("[SPAWN BLOCK] hurtTrigger=%d pos=(%.1f %.1f %.1f) bounds=(%.1f %.1f %.1f)-(%.1f %.1f %.1f)",
                entity, at[0], at[1], at[2],
                triggerMin[0], triggerMin[1], triggerMin[2],
                triggerMax[0], triggerMax[1], triggerMax[2]);
    return true;
}

bool IsSpawnPointInHurtTrigger(const float at[3])
{
    Visibility_RefreshHurtTriggers();
    int overflowCount = (g_HurtTriggerOverflow != null) ? g_HurtTriggerOverflow.Length : 0;
    if (g_iHurtTriggerCount <= 0 && overflowCount <= 0)
        return false;

    float pMin0 = at[0] - 16.0;
    float pMin1 = at[1] - 16.0;
    float pMin2 = at[2];
    float pMax0 = at[0] + 16.0;
    float pMax1 = at[1] + 16.0;
    float pMax2 = at[2] + 71.0;

    for (int i = 0; i < g_iHurtTriggerCount; i++)
    {
        if (Visibility_TestHurtTriggerEntry(
                g_HurtTriggers[i], at,
                pMin0, pMin1, pMin2, pMax0, pMax1, pMax2))
        {
            return true;
        }
    }

    if (overflowCount > 0)
    {
        HurtTriggerCacheEntry entry;
        for (int i = 0; i < overflowCount; i++)
        {
            g_HurtTriggerOverflow.GetArray(i, entry);
            if (Visibility_TestHurtTriggerEntry(
                    entry, at,
                    pMin0, pMin1, pMin2, pMax0, pMax1, pMax2))
            {
                return true;
            }
        }
    }
    return false;
}

stock bool IsPredictedSpawnLandingInHurtTrigger(const float at[3])
{
    if (IsSpawnPointInHurtTrigger(at))
        return true;

    // ZombieManager can snap the requested origin down by more than the usual
    // 10u. Probe the whole landing window so a point just above trigger_hurt is
    // rejected before the synchronous spawn call.
    float landing[3];
    landing = at;
    landing[2] -= HURT_TRIGGER_LANDING_MARGIN;
    return IsSpawnPointInHurtTrigger(landing);
}

stock bool TraceFilter(int entity, int contentsMask)
{
    if (entity <= MaxClients || !IsValidEntity(entity))
        return false;

    static char sClassName[32];
    GetEntityClassname(entity, sClassName, sizeof(sClassName));
    if (strcmp(sClassName, "infected") == 0 || strcmp(sClassName, "witch") == 0)
        return false;

    return true;
}
