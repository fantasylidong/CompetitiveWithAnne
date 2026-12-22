#pragma semicolon 1
#pragma newdecls required

// ===== 头文件 =====
#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <left4dhooks>
#include <treeutil>
#undef REQUIRE_PLUGIN
#include <si_target_limit>
#include <anne_ai_blackboard>
#define REQUIRE_PLUGIN
#undef REQUIRE_EXTENSIONS
#include <sourcescramble>
#include <actions>
#define REQUIRE_EXTENSIONS
#include "ai_target_velocity.inc"
#include "ai_hunter_intercept.inc"

// ===== 兼容常量（若环境里已有则不会重复定义）=====
#if !defined TEAM_SURVIVOR
    #define TEAM_SURVIVOR 2
#endif
#if !defined TEAM_INFECTED
    #define TEAM_INFECTED 3
#endif

// ===== 插件信息 =====
public Plugin myinfo =
{
    name        = "Ai Hunter 2.0 (fixed)",
    author      = "夜羽真白, patch by ChatGPT",
    description = "Ai Hunter 增强（修正若干编译/运行问题与健壮性）",
    version     = "2026-12-06",
    url         = "https://steamcommunity.com/id/saku_ra/"
};

// ===== 宏&常量 =====
#define CVAR_FLAG               FCVAR_NONE
#define LUNGE_LEFT              45.0
#define LUNGE_RIGHT             315.0
#define INVALID_CLIENT          -1
#define INVALID_NAV_AREA        0
#define HURT_CHECK_INTERVAL     0.2
#define CROUCH_HEIGHT           20.0
#define POUNCE_LEFT_IDX         0     // FIX: 拼写统一
#define POUNCE_RIGHT_IDX        1
#define DEBUG                   0
// 起扑向量允许被改写的“离地宽限”：只有刚从地面蹬出去的飞扑才算数。
// 超过这个时间还在空中就是飞行途中的二次起扑，必须放行给引擎，不能重算向量。
#define GROUND_LUNGE_GRACE      0.25
// 弹道反解：最长允许飞行时间（秒）。超过这个时长的弧实战里基本不兑现。
#define INTERCEPT_MAX_FLIGHT    1.2
// 瞄点高度：从目标 origin（脚底）抬到躯干中部，脚底瞄点会把弧压进地面。
#define INTERCEPT_AIM_HEIGHT    36.0
// 目标比 Hunter 高出这么多才算"在上方"，才允许反解写入朝上的起扑方向
#define INTERCEPT_UPHILL_RISE   48.0
// 目标不在上方时，反解写入方向允许的最大仰角（度）
#define INTERCEPT_FLAT_MAX_PITCH 0.0
// 中高台（50~399u）下扑允许的最大俯角（度），防止与向上仰角同口径被截断到 -7° 导致越顶空扑
#define POUNCE_MAX_DOWNWARD_ANGLE 45.0
// 共享黑板防抖视线驻留时长与跨特感协同响应窗口
#define POUNCE_WATCH_DEBOUNCE   0.08
#define POUNCE_COOP_WINDOW      2.5
#define POUNCE_COOP_RADIUS      450.0
// 飞扑弧线防撞顶梁校验采样步数与最大前探时间
#define CEILING_CHECK_STEPS     3
#define CEILING_CHECK_MAX_TIME  0.45
// AI Hunter 扑中对齐修复 Gamedata（经现役 Linux server_srv.so 实证并带 verify 字节）
#define HUNTER_ALIGN_GAMEDATA   "anne_ai_hunter_align"
#define HUNTER_ALIGN_PATCH      "CTerrorPlayer::UpdatePounce::SkipZeroVelocity"
// 原生 Actions OnShoved/OnStuck 反射窗口
#define HUNTER_SHOVE_ARM_TTL    2.2
#define HUNTER_SHOVE_EVADE_TIME 0.45
#define HUNTER_STUCK_EVADE_TIME 0.45
// 外围放声诱敌参数
#define HUNTER_LURE_ATTACK_DIST    240.0
#define HUNTER_LURE_INNER_DIST     420.0
#define HUNTER_LURE_OUTER_DIST     850.0
#define HUNTER_LURE_SOUND_INTERVAL 2.4
#define HUNTER_LURE_SIDE_INTERVAL  1.8

// ===== 基本 cvar =====
ConVar
    g_hFastPounceDistance,
    g_hPounceVerticalAngle,
    g_hPounceAngleMean,
    g_hPounceAngleStd,
    g_hStraightPounceDistance,
    g_hAimOffset,
    g_hNoSightPounceRange,          // FIX: 正名 no_sight
    g_hNoSightPounceRangeLegacy,    // 兼容旧名 no_sign
    g_hBackVision,
    g_hMeleeFirst,
    g_hHighPounceHeight,
    g_hWallDetectDistance,
    g_hAnglePounceCount,
    g_hInterceptEnable,
    g_hInterceptSideOffset,
    g_hPounceAlign,
    g_hActionReflex;

// ===== Actions.ext 原生反射状态（可选，缺失时自动降级）=====
bool
    g_bActionsExtReady,
    g_bHunterShoveArmed[MAXPLAYERS + 1];
int
    g_iHunterLastShovedTick[MAXPLAYERS + 1] = { -1, ... },
    g_iHunterLastStuckTick[MAXPLAYERS + 1] = { -1, ... },
    g_iHunterShoveSide[MAXPLAYERS + 1] = { 1, ... },
    g_iHunterStuckSide[MAXPLAYERS + 1] = { 1, ... };
float
    g_fHunterShovedTime[MAXPLAYERS + 1],
    g_fHunterShoveArmExpire[MAXPLAYERS + 1],
    g_fHunterShoveEvadeUntil[MAXPLAYERS + 1],
    g_fHunterStuckEvadeUntil[MAXPLAYERS + 1],
    g_fHunterStuckLastJump[MAXPLAYERS + 1],
    g_vecHunterShoveAway[MAXPLAYERS + 1][3];

// ===== 其他 cvar（只读/外部）=====
ConVar
    g_hLungeInterval,
    g_hPounceReadyRange,
    g_hPounceLoftAngle,
    g_hPounceGiveUpRange,
    g_hCommitAttackRange,
    g_hLungePower,
    g_hLungeUp,
    g_hGravity,
    g_hHunterPatchConvertLeap,
    g_hHunterPatchCrouchPounce;

// ===== 扑中对齐修复资源（可选，缺失 Gamedata/SourceScramble 时安全停用不崩服）=====
Handle
    g_hSdkSetAbsOrigin,
    g_hSdkSetAbsVelocity;
MemoryPatch
    g_hPatchPounceVel;
bool
    g_bPounceAlignReady,
    g_bPounceAlignPatched,
    g_bPounceAlignHooked[MAXPLAYERS + 1];

// ===== 运行时状态 =====
bool
    ignoreCrouch,
    hasQueuedLunge[MAXPLAYERS + 1],
    canBackVision[MAXPLAYERS + 1][2]; // [0]=已抽签, [1]=是否背视

float
    canLungeTime[MAXPLAYERS + 1],
    lastGroundTime[MAXPLAYERS + 1],
    meleeMinRange,
    meleeMaxRange,
    noSightPounceRange,
    noSightPounceHeight;

int
    anglePounceCount[MAXPLAYERS + 1][2],
    hunterCurrentTarget[MAXPLAYERS + 1],
    g_iHunterLureSide[MAXPLAYERS + 1] = { 1, ... },
    g_iHunterLureSoundToggle[MAXPLAYERS + 1];

float
    g_fHunterLureNextSound[MAXPLAYERS + 1],
    g_fHunterLureNextSideFlip[MAXPLAYERS + 1];

bool
    g_bHunterLureSoundsPrecached;

// ===== 安全获取 CVar 的工具函数 =====
static float CvarFloat(ConVar c, float defVal)
{
    return (c != null) ? c.FloatValue : defVal;
}
static int CvarInt(ConVar c, int defVal)
{
    return (c != null) ? c.IntValue : defVal;
}
static void CvarSetFloatSafe(ConVar c, float v)
{
    if (c != null) c.SetFloat(v);
}
static void CvarRestoreSafe(ConVar c)
{
    if (c != null) c.RestoreDefault();
}
static float getHunterLungeSpeed()
{
    // 引擎 CLunge::ActivateAbility 仅使用 z_lunge_power（默认 600）；
    // hunter_pounce_air_speed 在 server_srv.so 中未被读取，不可用于缩放 m_queuedLunge。
    float power = CvarFloat(g_hLungePower, 600.0);
    return (power > 0.0) ? power : 600.0;
}

// ===== 生命周期 =====
public void OnPluginStart()
{
    // ---- 定义本插件的 CVar（修正 min/max）----
    g_hFastPounceDistance   = CreateConVar("ai_hunter_fast_pounce_distance", "1000.0",
        "hunter 开始进行快速突袭的距离", CVAR_FLAG, true, 0.0); // FIX: 去掉 hasMax 1.0
    g_hPounceVerticalAngle  = CreateConVar("ai_hunter_vertical_angle", "7.0",
        "hunter 突袭的垂直角度不会超过这个大小（度）", CVAR_FLAG, true, 0.0);
    g_hPounceAngleMean      = CreateConVar("ai_hunter_angle_mean", "10.0",
        "由随机数生成的基本角度", CVAR_FLAG, true, 0.0);
    g_hPounceAngleStd       = CreateConVar("ai_hunter_angle_std", "20.0",
        "与基本角度允许的偏差范围", CVAR_FLAG, true, 0.0);
    g_hStraightPounceDistance = CreateConVar("ai_hunter_straight_pounce_distance", "200.0",
        "hunter 允许直扑的范围", CVAR_FLAG, true, 0.0);
    g_hAimOffset            = CreateConVar("ai_hunter_aim_offset", "75.0",
        "与目标水平角度在这一范围内且在直扑范围外，ht 不会直扑", CVAR_FLAG, true, 0.0, true, 360.0);

    // 正名：no_sight；同时创建空默认值的旧名兼容旧 cfg
    g_hNoSightPounceRange   = CreateConVar("ai_hunter_no_sight_pounce_range", "300.0,250.0",
        "不可见目标允许飞扑的范围（水平,垂直；0 代表该维度禁用）", CVAR_FLAG);
    g_hNoSightPounceRangeLegacy = CreateConVar("ai_hunter_no_sign_pounce_range", "",
        "兼容旧名（非空时覆盖 ai_hunter_no_sight_pounce_range）", CVAR_FLAG);

    g_hBackVision           = CreateConVar("ai_hunter_back_vision", "0",
        "hunter 在空中背对生还者视角的概率(%)，0=禁用", CVAR_FLAG, true, 0.0, true, 100.0);

    g_hMeleeFirst           = CreateConVar("ai_hunter_melee_first", "300.0,1000.0",
        "每次准备突袭时是否先按右键（最小,最大距离；0=禁用）", CVAR_FLAG);

    g_hHighPounceHeight     = CreateConVar("ai_hunter_high_pounce", "400",
        "高度差超过该值时可直接高扑（单位：Hammer 坐标 Z）", CVAR_FLAG, true, 0.0);

    // FIX: 允许 -1 关闭，不设 min/max，避免默认被夹成 0
    g_hWallDetectDistance   = CreateConVar("ai_hunter_wall_detect_distance", "-1.0",
        "视线前方墙体检测的射线长度；-1 关闭", CVAR_FLAG);

    g_hAnglePounceCount     = CreateConVar("ai_hunter_angle_diff", "3",
        "随机侧飞时左右累计次数差的上限", CVAR_FLAG, true, 0.0);

    g_hInterceptEnable      = CreateConVar("ai_hunter_intercept", "1",
        "1=按弹道反解起扑方向（算提前量、重力和高度差），0=沿用旧的直线+随机转角", CVAR_FLAG, true, 0.0, true, 1.0);
    g_hInterceptSideOffset  = CreateConVar("ai_hunter_intercept_side", "20.0",
        "开启反解时侧飞改为瞄目标身侧的最大横向偏移（单位），0=不侧飞", CVAR_FLAG, true, 0.0, true, 64.0);
    g_hPounceAlign          = CreateConVar("ai_hunter_pounce_align", "1",
        "1=启用扑中对齐修复（跳过 UpdatePounce 速度归零并仅在扑中期间同步位置/速度，不闪烁发光），0=关闭", CVAR_FLAG, true, 0.0, true, 1.0);
    g_hActionReflex         = CreateConVar("ai_hunter_action_reflex", "1",
        "启用原生 Actions OnShoved/OnStuck 事件反射（被推拉距变向与受卡脱困，无 actions.ext 自动降级）", CVAR_FLAG, true, 0.0, true, 1.0);

    // ---- 监听变动 ----
    g_hMeleeFirst.AddChangeHook(meleeFirstRangeChangedHandler);
    g_hNoSightPounceRange.AddChangeHook(noSightPounceRangeChangedHandler);
    if (g_hNoSightPounceRangeLegacy != null)
        g_hNoSightPounceRangeLegacy.AddChangeHook(noSightPounceRangeChangedHandler);
    g_hPounceAlign.AddChangeHook(pounceAlignChangedHandler);

    // ---- 读取外部 CVar ----
    g_hLungeInterval       = FindConVar("z_lunge_interval");
    g_hPounceReadyRange    = FindConVar("hunter_pounce_ready_range");
    g_hPounceLoftAngle     = FindConVar("hunter_pounce_max_loft_angle");
    g_hPounceGiveUpRange   = FindConVar("hunter_leap_away_give_up_range");
    g_hCommitAttackRange   = FindConVar("hunter_committed_attack_range");
    g_hLungePower          = FindConVar("z_lunge_power");
    g_hLungeUp             = FindConVar("z_lunge_up");
    g_hGravity             = FindConVar("sv_gravity");

    // ---- 事件 ----
    HookEvent("player_spawn", playerSpawnHandler);
    HookEvent("player_death", playerDeathOrTeamHandler);
    HookEvent("player_team", playerDeathOrTeamHandler);
    HookEvent("ability_use", abilityUseHandler);
    HookEvent("lunge_pounce", lungePounceHandler);
    HookEvent("pounce_end", pounceEndHandler);
    HookEvent("round_start", roundResetHandler, EventHookMode_PostNoCopy);
    HookEvent("round_end", roundEndHandler);
    HookEvent("player_shoved", playerShovedHandler);

    // ---- 初始化运行参数 ----
    getHunterMeleeFirstRange();
    getNoSightPounceRange();
    setCvarValue(true);
    initHunterPounceAlignment();
    refreshHunterActionsAvailability();
}

public void OnPluginEnd()
{
    shutdownHunterPounceAlignment();
    setCvarValue(false);
}

public void OnMapStart()
{
    g_bHunterLureSoundsPrecached = false;
    ensureHunterLureSoundsPrecached();
}

public void OnMapEnd()
{
    g_bHunterLureSoundsPrecached = false;
    unhookAllHunterPounceAlign();
    resetCanLungeTime();
    AITargetVel_ResetAll();
}

public void OnClientDisconnect(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    unhookHunterPounceAlign(client);
    resetHunterClientState(client);
    AITargetVel_Reset(client);
}

public void OnGameFrame()
{
    // 共享黑板在线时复用 O(S) 集中采样，仅在黑板离线时启用本地回退采样
    if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
        || GetFeatureStatus(FeatureType_Native, "AnneAI_GetTargetVelocity") != FeatureStatus_Available)
        AITargetVel_Tick();
}

public void OnAllPluginsLoaded()
{
    refreshHunterActionsAvailability();
    // 兼容 hunter_patch，并监听动态难度运行时切换。
    g_hHunterPatchConvertLeap = FindConVar("l4d2_hunter_patch_convert_leap");
    g_hHunterPatchCrouchPounce = FindConVar("l4d2_hunter_patch_crouch_pounce");

    if (g_hHunterPatchConvertLeap != null)
        g_hHunterPatchConvertLeap.AddChangeHook(hunterPatchChangedHandler);

    if (g_hHunterPatchCrouchPounce != null)
        g_hHunterPatchCrouchPounce.AddChangeHook(hunterPatchChangedHandler);

    updateHunterPatchCompatibility();
}

void hunterPatchChangedHandler(ConVar convar, const char[] oldValue, const char[] newValue)
{
    updateHunterPatchCompatibility();
}

void updateHunterPatchCompatibility()
{
    ignoreCrouch = g_hHunterPatchConvertLeap != null
        && g_hHunterPatchConvertLeap.IntValue == 1
        && g_hHunterPatchCrouchPounce != null
        && g_hHunterPatchCrouchPounce.IntValue == 2;

    if (ignoreCrouch)
    {
        if (g_hPounceReadyRange) g_hPounceReadyRange.FloatValue = 0.0;
        ConVar c = FindConVar("z_pounce_crouch_delay");
        if (c) c.FloatValue = 0.0;
        c = FindConVar("hunter_committed_attack_range");
        if (c) c.FloatValue = 0.0;
    }
    else
    {
        if (g_hPounceReadyRange) g_hPounceReadyRange.FloatValue = 3000.0;
        ConVar c = FindConVar("z_pounce_crouch_delay");
        if (c) c.RestoreDefault();
        c = FindConVar("hunter_committed_attack_range");
        if (c) c.FloatValue = 3000.0;
    }
}

// 统一设置/还原几个外部 CVar
void setCvarValue(bool set)
{
    if (set)
    {
        CvarSetFloatSafe(g_hPounceLoftAngle,     0.0);
        CvarSetFloatSafe(g_hPounceGiveUpRange,   0.0);
        return;
    }
    CvarRestoreSafe(g_hPounceReadyRange);
    CvarRestoreSafe(g_hPounceLoftAngle);
    CvarRestoreSafe(g_hPounceGiveUpRange);
    CvarRestoreSafe(g_hCommitAttackRange);
}

// ===== 主逻辑 =====
public Action OnPlayerRunCmd(int hunter, int& buttons, int& impulse, float vel[3], float angles[3], int& weapon, int& subtype, int& cmdnum, int& tickcount, int& seed, int mouse[2])
{
    if (!isValidHunter(hunter)) return Plugin_Continue;
    if (GetEntProp(hunter, Prop_Send, "m_isGhost") != 0 || IsPinningSurvivor(hunter) || L4D_IsPlayerStaggering(hunter))
    {
        hasQueuedLunge[hunter] = false;
        return Plugin_Continue;
    }

    // 梯子上禁止跳/蹲/扑，并清空排队（避免爬梯或下梯瞬间起扑）
    if (GetEntityMoveType(hunter) == MOVETYPE_LADDER)
    {
        hasQueuedLunge[hunter] = false;
        canBackVision[hunter][0] = false;
        int blocked = IN_ATTACK | IN_JUMP | IN_DUCK;
        if (buttons & blocked)
        {
            buttons &= ~blocked;
            return Plugin_Changed;
        }
        return Plugin_Continue;
    }

    // FIX: 无条件记录离地时间, 不能受下面的目标/ability 校验影响,
    //      否则 hunter 还没选到目标时这个时间戳会一直是旧值。
    if (isOnGround(hunter)) lastGroundTime[hunter] = GetGameTime();

    int target = AnneTarget_GetVictimOrDefault(hunter, hunterCurrentTarget[hunter]);
    int ability = GetEntPropEnt(hunter, Prop_Send, "m_customAbility");
    if (!IsValidEntity(ability) || !IsValidEdict(ability) || !IsValidSurvivor(target))
        return Plugin_Continue;

    // 时间与向量
    float timestamp = GetEntPropFloat(ability, Prop_Send, "m_timestamp");
    float gametime  = GetGameTime();

    bool hasSight   = view_as<bool>(GetEntProp(hunter, Prop_Send, "m_hasVisibleThreats"));
    bool isDucking  = view_as<bool>(GetEntProp(hunter, Prop_Send, "m_bDucked"));
    bool isLunging  = view_as<bool>(GetEntProp(ability, Prop_Send, "m_isLunging"));

    float selfPos[3], targetPos[3];
    GetClientAbsOrigin(hunter, selfPos);
    GetEntPropVector(target,  Prop_Send, "m_vecOrigin", targetPos);
    float targetDistance = GetVectorDistance(selfPos, targetPos);

    // 空中：一次性决定是否背对
    if (isLunging)
    {
        // FIX: 飞扑途中禁止再次起扑。z_lunge_interval / z_lunge_cooldown 在高难度被设为 0,
        //      不拦的话 AI 会在半空中逐 tick 重新起扑, 引擎用新向量覆盖当前速度,
        //      表现为 hunter 凭空转向（“踩着空气转弯”）。
        buttons &= ~IN_ATTACK;

        if (!canBackVision[hunter][0])
        {
            float backVisionChance = GetRandomFloat(0.0, 100.0); // FIX: 函数名
            canBackVision[hunter][1] = (backVisionChance <= CvarFloat(g_hBackVision, 0.0));
            canBackVision[hunter][0] = true;
        }
        if (canBackVision[hunter][1] && CvarFloat(g_hBackVision, 0.0) > 0.0)
        {
            // 背对“目标方向”而非“飞扑方向”，视觉表现更稳定
            float lungeVectorNegate[3];
            MakeVectorFromPoints(selfPos, targetPos, lungeVectorNegate);
            NegateVector(lungeVectorNegate);
            NormalizeVector(lungeVectorNegate, lungeVectorNegate);
            GetVectorAngles(lungeVectorNegate, lungeVectorNegate);
            TeleportEntity(hunter, NULL_VECTOR, lungeVectorNegate, NULL_VECTOR);
            return Plugin_Changed;
        }
        return Plugin_Changed;
    }

    if (!isOnGround(hunter)) return Plugin_Continue;
    canBackVision[hunter][0] = false;

    // 原生 Actions OnShoved / OnStuck 反射：被推硬直刚结束立即拉距变向，受卡时短时脱困绕障
    if (g_bHunterShoveArmed[hunter])
    {
        g_bHunterShoveArmed[hunter] = false;
        if (gametime <= g_fHunterShoveArmExpire[hunter] && isHunterActionReflexEnabled())
        {
            g_fHunterShoveEvadeUntil[hunter] = gametime + HUNTER_SHOVE_EVADE_TIME;
        }
    }
    if (applyHunterShoveEvadeCmd(hunter, gametime, buttons, vel, angles))
    {
        // 被推背身撤退全程禁扑，防止 0.22s~0.45s 期间在背对生还者逃离姿态下直接起扑
        buttons &= ~IN_ATTACK;
        hasQueuedLunge[hunter] = false;
        return Plugin_Changed;
    }
    if (applyHunterStuckEvadeCmd(hunter, gametime, buttons, vel, angles))
    {
        hasQueuedLunge[hunter] = false;
        return Plugin_Changed;
    }

    // ===== 外围放声诱敌模式（由 infected_control + 共享黑板下发）=====
    if (AnneAI_IsLureActiveSafe(hunter))
    {
        // 生还主动逼近至近身且可见时允许反扑，扑中将立即结束诱敌并放行主力波
        if (!(hasSight && targetDistance <= HUNTER_LURE_ATTACK_DIST))
        {
            applyHunterLureRoamCmd(hunter, gametime, selfPos, targetPos, targetDistance, buttons, vel, angles);
            hasQueuedLunge[hunter] = false;
            return Plugin_Changed;
        }
    }

    // ===== 无视野：允许“排队起扑”与“近身右键” =====
    if (!hasSight && IsValidSurvivor(target))
    {
        // FIX: crouch_pounce=2 时 hunter 根本不会蹲, 这里原本会把无视野起扑逻辑整个卡死。
        if (!ignoreCrouch && !isDucking) return Plugin_Changed;

        if (g_hMeleeFirst.BoolValue &&
            ((gametime > timestamp - 0.1) && (gametime < timestamp)) &&
            ((targetDistance < meleeMaxRange) && (targetDistance > meleeMinRange)))
        {
            buttons |= IN_ATTACK2;
        }
        else if (gametime > timestamp)
        {
            // 高度/距离阈值（0 代表该维度禁用）
            if (noSightPounceRange  > 0.0 && targetDistance > noSightPounceRange)  return Plugin_Continue;
            if (noSightPounceHeight > 0.0 && FloatAbs(selfPos[2] - targetPos[2]) > noSightPounceHeight) return Plugin_Continue;

            if (!hasQueuedLunge[hunter])
            {
                hasQueuedLunge[hunter] = true;
                canLungeTime[hunter]   = gametime + CvarFloat(g_hLungeInterval, 0.1); // SAFE 默认
            }
            else if (gametime > canLungeTime[hunter])
            {
                faceHunterTowardTarget(selfPos, targetPos, angles);
                buttons |= IN_ATTACK;
                hasQueuedLunge[hunter] = false;
            }
        }
        return Plugin_Changed;
    }

    // ===== 有视野：飞扑前按右键（挠） =====
    if ((ignoreCrouch || isDucking) && g_hMeleeFirst.BoolValue && // FIX: 同上, 不蹲也要能挠
        ((gametime > timestamp - 0.1) && (gametime < timestamp)) &&
        ((targetDistance < meleeMaxRange) && (targetDistance > meleeMinRange)))
    {
        buttons |= IN_ATTACK2;
    }

    // 距离门限内，开始“排队起扑”
    if (!isOnGround(hunter) || targetDistance > CvarFloat(g_hFastPounceDistance, 1000.0))
        return Plugin_Continue;

    buttons &= ~IN_ATTACK;

    if (!hasQueuedLunge[hunter])
    {
        float lungeDelay = CvarFloat(g_hLungeInterval, 0.1);
        if (isHunterCoopWindowActive(target, targetPos))
            lungeDelay *= 0.5;
        hasQueuedLunge[hunter] = true;
        canLungeTime[hunter]   = gametime + lungeDelay; // SAFE
    }
    else if (canLungeTime[hunter] < gametime)
    {
        faceHunterTowardTarget(selfPos, targetPos, angles);
        buttons |= IN_ATTACK;
        hasQueuedLunge[hunter] = false;
    }

    return Plugin_Changed;
}

// ===== 事件 =====
public void playerSpawnHandler(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client < 1 || client > MaxClients) return;
    unhookHunterPounceAlign(client);
    if (!isValidHunter(client)) return;

    resetHunterClientState(client);
}

public void playerDeathOrTeamHandler(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client < 1 || client > MaxClients) return;

    unhookHunterPounceAlign(client);
    resetHunterClientState(client);
}

public void lungePounceHandler(Event event, const char[] name, bool dontBroadcast)
{
    int hunter = GetClientOfUserId(event.GetInt("userid"));
    if (hunter < 1 || hunter > MaxClients || !IsClientInGame(hunter) || !IsPlayerAlive(hunter))
        return;

    if (g_bPounceAlignReady && g_hPounceAlign != null && g_hPounceAlign.BoolValue && g_bPounceAlignPatched)
        hookHunterPounceAlign(hunter);
}

public void pounceEndHandler(Event event, const char[] name, bool dontBroadcast)
{
    int hunter = GetClientOfUserId(event.GetInt("userid"));
    if (hunter >= 1 && hunter <= MaxClients)
        unhookHunterPounceAlign(hunter);
}

public void roundResetHandler(Event event, const char[] name, bool dontBroadcast)
{
    unhookAllHunterPounceAlign();
    resetCanLungeTime();
    AITargetVel_ResetAll();
}

public void abilityUseHandler(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (!isValidHunter(client)) return;

    char ability[32];
    event.GetString("ability", ability, sizeof(ability));
    if (strcmp(ability, "ability_lunge") == 0)
    {
        hunterOnPounce(client);
    }
}

public void roundEndHandler(Event event, const char[] name, bool dontBroadcast)
{
    unhookAllHunterPounceAlign();
    resetCanLungeTime();
}

// ===== 飞扑起点：决定是否侧飞&修正角度 =====
public void hunterOnPounce(int hunter)
{
    if (!isValidHunter(hunter)) return;

    // FIX: 只有刚从地面蹬出去的飞扑才允许改写 m_queuedLunge。
    // angleLunge() 是按“当前位置 -> 目标当前位置”整条重算的, 一旦在飞行途中被触发,
    // hunter 会在半空中重新瞄准并拿到一条全新满速向量, 也就是“踩着空气转弯”。
    if (!isOnGround(hunter) && (GetGameTime() - lastGroundTime[hunter]) > GROUND_LUNGE_GRACE)
        return;

    int lungeEntity = GetEntPropEnt(hunter, Prop_Send, "m_customAbility");

    float selfPos[3], selfEyeAngle[3];
    GetClientAbsOrigin(hunter, selfPos);
    GetClientEyeAngles(hunter, selfEyeAngle);

    // 前方墙体检测（-1 关闭）
    if (CvarFloat(g_hWallDetectDistance, -1.0) > -1.0)
    {
        float start[3], fwd[3], endpos[3];
        start = selfPos;
        start[2] += CROUCH_HEIGHT;

        GetAngleVectors(selfEyeAngle, fwd, NULL_VECTOR, NULL_VECTOR);
        NormalizeVector(fwd, fwd);

        endpos[0] = start[0] + fwd[0] * CvarFloat(g_hWallDetectDistance, 0.0);
        endpos[1] = start[1] + fwd[1] * CvarFloat(g_hWallDetectDistance, 0.0);
        endpos[2] = start[2] + fwd[2] * CvarFloat(g_hWallDetectDistance, 0.0);

        Handle ray = TR_TraceHullFilterEx(start, endpos,
            view_as<float>({-16.0, -16.0, 0.0}),
            view_as<float>({ 16.0,  16.0, 33.0}),
            MASK_NPCSOLID_BRUSHONLY, traceRayFilter, hunter);

        if (TR_DidHit(ray))
        {
            float normal[3]; TR_GetPlaneNormal(ray, normal);
            float ang = RadToDeg(ArcCosine(GetVectorDotProduct(fwd, normal)));
            if (ang > 165.0)
            {
                #if DEBUG
                    float hitpos[3]; TR_GetEndPosition(hitpos, ray); // FIX: 正确打印命中点距离
                    PrintToConsoleAll("[Ai-Hunter] 前方 %.1f 处检测到墙体，改为侧飞", GetVectorDistance(start, hitpos));
                #endif
                delete ray;
                angleLunge(INVALID_CLIENT, INVALID_CLIENT, lungeEntity, GetRandomInt(0, 1) ? LUNGE_LEFT : LUNGE_RIGHT); // FIX: 函数名
                syncHunterAnglesToQueuedLunge(hunter, lungeEntity);
                return;
            }
        }
        delete ray;
    }

    int target = AnneTarget_GetVictimOrDefault(hunter, hunterCurrentTarget[hunter]);
    if (!IsValidSurvivor(target)) return;

    float targetPos[3];
    GetClientAbsOrigin(target, targetPos);

    bool coopActive = isHunterCoopWindowActive(target, targetPos);
    bool canSide =
        !coopActive &&
        isWatchingBy(hunter, target, CvarFloat(g_hAimOffset, 75.0)) &&
        GetClientDistance(hunter, target) > g_hStraightPounceDistance.IntValue &&
        FloatAbs(targetPos[2] - selfPos[2]) < CvarFloat(g_hHighPounceHeight, 400.0);

    // 弹道反解：算提前量、重力、高度差与耐力折减，侧飞改为瞄目标身侧一小段横向偏移。
    // 反解失败（够不着 / 时间超限 / 低顶遮挡）时退回下面的旧逻辑。
    if (g_hInterceptEnable.BoolValue && interceptLunge(hunter, target, lungeEntity, canSide))
        return;

    if (canSide)
    {
        #if DEBUG
            PrintToConsoleAll("[Ai-Hunter] 与目标 %N 距离 %d, 高差 %.1f, 选择侧飞",
                target, GetClientDistance(hunter, target), FloatAbs(targetPos[2] - selfPos[2]));
        #endif

        int angle = xorShiftGetRandomInt( -CvarInt(g_hPounceAngleMean, 10) - CvarInt(g_hPounceAngleStd, 20),
                                           CvarInt(g_hPounceAngleMean, 10) + CvarInt(g_hPounceAngleStd, 20),
                                           CvarInt(g_hPounceAngleStd, 20));

        // 左右平衡限制：若差值超过阈值，翻转方向（FIX: -angle）
        if ( (angle > 0 && (anglePounceCount[hunter][POUNCE_LEFT_IDX]  - anglePounceCount[hunter][POUNCE_RIGHT_IDX]) > g_hAnglePounceCount.IntValue) ||
             (angle < 0 && (anglePounceCount[hunter][POUNCE_RIGHT_IDX] - anglePounceCount[hunter][POUNCE_LEFT_IDX])  > g_hAnglePounceCount.IntValue) )
        {
            angle = -angle; // FIX
        }

        if (angle > 0) anglePounceCount[hunter][POUNCE_LEFT_IDX]++;
        else           anglePounceCount[hunter][POUNCE_RIGHT_IDX]++;

        angleLunge(hunter, target, lungeEntity, float(angle));
        limitLungeVerticality(lungeEntity);
        enforceLungeCeilingClearance(hunter, selfPos, lungeEntity);
        syncHunterAnglesToQueuedLunge(hunter, lungeEntity);

        #if DEBUG
            PrintToConsoleAll("[Ai-Hunter] 最终侧飞角度: %d°", angle);
        #endif
    }
    else
    {
        // 直扑/回退路径也做一次顶梁防撞校验，避免低天花板起扑撞顶打断
        enforceLungeCeilingClearance(hunter, selfPos, lungeEntity);
        syncHunterAnglesToQueuedLunge(hunter, lungeEntity);
    }
}

// ===== 射线过滤：不穿透自己/玩家/部分实体 =====
stock bool traceRayFilter(int entity, int contentsMask, any data)
{
    if (entity == data || (entity > 0 && entity <= MaxClients))
        return false;

    char className[64];
    GetEntityClassname(entity, className, sizeof(className));
    if (className[0] == 'i' || className[0] == 'p' || className[0] == 't' || className[0] == 'w')
    {
        if (strcmp(className, "infected") == 0 ||
            strcmp(className, "witch") == 0 ||
            strcmp(className, "prop_dynamic") == 0 ||
            strcmp(className, "prop_physics") == 0 ||
            strcmp(className, "tank_rock") == 0)
        {
            return false;
        }
    }
    return true;
}

// ===== 选择目标：若当前不可见，则换最近可见目标 =====
// 注意：你的环境若使用 3 参签名，请改为带 distance 的版本
public Action L4D2_OnChooseVictim(int specialInfected, int &curTarget)
{
    if (!isValidHunter(specialInfected) || !IsValidSurvivor(curTarget) || !IsPlayerAlive(curTarget) || L4D_IsPlayerIncapacitated(curTarget))
        return Plugin_Continue;

    float targetPos[3];
    GetEntPropVector(curTarget, Prop_Send, "m_vecOrigin", targetPos);

    if (!L4D2_IsVisibleToPlayer(specialInfected, TEAM_INFECTED, 0, INVALID_NAV_AREA, targetPos))
    {
        int newTarget = getClosestSurvivor(specialInfected);
        // 新目标已达到控制类锁定上限时不换靶，保持引擎/底层分配结果
        if (!IsValidSurvivor(newTarget) || SITL_TargetCapBlocks(specialInfected, newTarget))
        {
            hunterCurrentTarget[specialInfected] = curTarget;
            return Plugin_Continue;
        }
        hunterCurrentTarget[specialInfected] = newTarget;
        curTarget = newTarget;
        SITL_CommitVictim(specialInfected, newTarget);
        return Plugin_Changed;
    }

    hunterCurrentTarget[specialInfected] = curTarget;
    return Plugin_Continue;
}

// ===== 工具函数 =====
bool isValidHunter(int client)
{
    return (client >= 1 && client <= MaxClients &&
            IsClientInGame(client) &&
            GetClientTeam(client) == TEAM_INFECTED &&
            IsPlayerAlive(client) &&
            GetInfectedClass(client) == ZC_HUNTER &&
            IsFakeClient(client));
}


// 选最近“可见且未被控”的生还者
static int getClosestSurvivor(int client)
{
    if (!isValidHunter(client)) return INVALID_CLIENT;

    float selfPos[3];
    GetClientAbsOrigin(client, selfPos);

    int best = INVALID_CLIENT;
    float bestDist = 999999.0;

    float targetPos[3];
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsValidSurvivor(i) || !IsPlayerAlive(i) || L4D_IsPlayerIncapacitated(i)) continue;
        // 若你的环境没有 IsClientPinned，可去掉或替换为你自己的判断
        if (IsClientPinned(i)) continue;

        GetEntPropVector(i, Prop_Send, "m_vecOrigin", targetPos);
        if (!L4D2_IsVisibleToPlayer(client, TEAM_INFECTED, 0, INVALID_NAV_AREA, targetPos))
            continue;

        float d = GetVectorDistance(selfPos, targetPos);
        if (d < bestDist)
        {
            bestDist = d;
            best     = i;
        }
    }
    return best;
}

// 目标是否“看着” hunter（优先走共享黑板防抖视线判定，黑板未加载时回退原有本地角度判定）
bool isWatchingBy(int hunter, int target, float offset)
{
    if (!isValidHunter(hunter) || !IsValidSurvivor(target) || !IsPlayerAlive(target))
        return false;
    if (offset <= 0.0)
        return false;
    if (offset >= 180.0)
        return true;

    if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
        && GetFeatureStatus(FeatureType_Native, "AnneAI_IsSurvivorWatchingClient") == FeatureStatus_Available)
    {
        return AnneAI_IsSurvivorWatchingClient(target, hunter, offset, POUNCE_WATCH_DEBOUNCE);
    }

    return (getPlayerAimingOffset(hunter, target) <= offset);
}

// 计算目标视线与 hunter 方位的夹角
float getPlayerAimingOffset(int hunter, int target)
{
    float look[3], selfPos[3], targetPos[3];

    GetClientEyeAngles(target, look);
    look[0] = look[2] = 0.0;
    GetAngleVectors(look, look, NULL_VECTOR, NULL_VECTOR);
    NormalizeVector(look, look);

    GetClientAbsOrigin(hunter, selfPos);
    GetClientAbsOrigin(target, targetPos);
    selfPos[2] = targetPos[2] = 0.0;

    float toSelf[3];
    MakeVectorFromPoints(targetPos, selfPos, toSelf);
    NormalizeVector(toSelf, toSelf);

    return RadToDeg(ArcCosine(GetVectorDotProduct(look, toSelf)));
}

// 仅限制飞扑的向上“仰角”，放开合理向下俯角（-45°），修复中高台（50~399u）下扑被截断到 -7° 越顶空扑
void limitLungeVerticality(int ability)
{
    if (!IsValidEntity(ability) || !IsValidEdict(ability)) return;

    float v[3];
    GetEntPropVector(ability, Prop_Send, "m_queuedLunge", v);

    float upRad   = DegToRad(CvarFloat(g_hPounceVerticalAngle, 7.0));
    float cxUp    = Cosine(upRad), sxUp = Sine(upRad);
    float tanUp   = (cxUp != 0.0) ? (sxUp / cxUp) : 9999.0;

    float downRad = DegToRad(POUNCE_MAX_DOWNWARD_ANGLE);
    float cxDn    = Cosine(downRad), sxDn = Sine(downRad);
    float tanDn   = (cxDn != 0.0) ? (sxDn / cxDn) : 1.0;

    float h       = SquareRoot(v[0]*v[0] + v[1]*v[1]);
    float maxUpZ  = h * tanUp;
    float maxDnZ  = h * tanDn;

    if (maxUpZ > 0.0 && v[2] > maxUpZ)
        v[2] = maxUpZ;
    if (maxDnZ > 0.0 && v[2] < -maxDnZ)
        v[2] = -maxDnZ;

    SetEntPropVector(ability, Prop_Send, "m_queuedLunge", v);
}

// 弹道反解起扑：瞄目标躯干的预测位置，侧飞时按配置给瞄点加横向偏移。
// 引擎在触发 ability_use 之前已写好 m_queuedLunge，这里覆写后由本次 DoJump 消费；
// DoJump 会再加 z_lunge_up 并乘耐力折减 k，反解已经把这两项算进去，所以只写 forward × power。
bool interceptLunge(int hunter, int target, int lungeEntity, bool canSide)
{
    if (!IsValidEntity(lungeEntity) || !IsValidEdict(lungeEntity)) return false;

    float power = getHunterLungeSpeed();
    float up    = CvarFloat(g_hLungeUp, 200.0);
    float g     = CvarFloat(g_hGravity, 800.0);

    float from[3], aimFoot[3], aimVel[3];
    GetClientAbsOrigin(hunter, from);
    GetClientAbsOrigin(target, aimFoot);
    getHunterTargetVelocity(target, aimVel, true);

    float side = 0.0;
    float maxSide = CvarFloat(g_hInterceptSideOffset, 20.0);
    if (canSide && maxSide > 0.0)
    {
        float dx = aimFoot[0] - from[0], dy = aimFoot[1] - from[1];
        float h = SquareRoot(dx * dx + dy * dy);
        if (h > 1.0)
        {
            // 左右平衡：差值超过阈值时强制换边
            int diff = anglePounceCount[hunter][POUNCE_LEFT_IDX] - anglePounceCount[hunter][POUNCE_RIGHT_IDX];
            int limit = g_hAnglePounceCount.IntValue;
            bool left = GetRandomInt(0, 1) == 1;
            if (diff > limit) left = false;
            else if (-diff > limit) left = true;

            side = GetRandomFloat(0.5, 1.0) * maxSide * (left ? 1.0 : -1.0);
            aimFoot[0] += -dy / h * side;
            aimFoot[1] +=  dx / h * side;
        }
    }

    float dir[3], flight;
    float k = HunterIntercept_GetZScale(hunter);
    float targetRise = aimFoot[2] - from[2];
    bool solved = false;
    bool flatSolved = false;

    // 目标不在高处时先试 0° 纯水平反解（落在躯干高度窗口内即可命中且带提前量，绝不抬高弧）
    if (targetRise < INTERCEPT_UPHILL_RISE)
    {
        flatSolved = HunterIntercept_SolveFlat(from, aimFoot, aimVel, k, power, up, g,
            0.0, INTERCEPT_AIM_HEIGHT, INTERCEPT_MAX_FLIGHT, dir, flight);
        solved = flatSolved;
    }

    if (!solved)
    {
        float aim[3];
        aim[0] = aimFoot[0];
        aim[1] = aimFoot[1];
        aim[2] = aimFoot[2] + INTERCEPT_AIM_HEIGHT;
        if (!HunterIntercept_Solve(from, aim, aimVel, k, power, up, g, INTERCEPT_MAX_FLIGHT, dir, flight))
            return false;

        // 仅限制向上仰角（不超过 ai_hunter_vertical_angle / 平地 0°），放开向下俯角至 -45°，
        // 避免中高台（50~399u）下扑被错误判超限回退成平扑越顶空扑。
        float pitchDeg = RadToDeg(ArcSine(dir[2]));
        float pitchLimit = CvarFloat(g_hPounceVerticalAngle, 7.0);
        if (targetRise < INTERCEPT_UPHILL_RISE && pitchLimit > INTERCEPT_FLAT_MAX_PITCH)
            pitchLimit = INTERCEPT_FLAT_MAX_PITCH;
        if (pitchDeg > pitchLimit || pitchDeg < -POUNCE_MAX_DOWNWARD_ANGLE)
        {
            #if DEBUG
                PrintToConsoleAll("[Ai-Hunter] 反解仰角 %.1f° 超限，回退旧逻辑", pitchDeg);
            #endif
            return false;
        }
    }

    float queuedVec[3];
    queuedVec = dir;
    ScaleVector(queuedVec, power);

    // 飞扑弧线防撞顶梁射线校验：若原弧线在低天花板/门框处撞顶，尝试压低俯角抵消 z_lunge_up 贴低钻过
    if (!isLungeArcCeilingClear(hunter, from, queuedVec, k, up, g, flight))
    {
        float lowVec[3];
        if (!buildLowCeilingLungeVec(hunter, from, queuedVec, power, k, up, g, flight, lowVec))
        {
            #if DEBUG
                PrintToServer("[Ai-Hunter] Intercept arc ceiling blocked, fallback");
            #endif
            return false;
        }
        queuedVec = lowVec;
    }

    SetEntPropVector(lungeEntity, Prop_Send, "m_queuedLunge", queuedVec);
    alignHunterAnglesToLunge(hunter, queuedVec);
    if (side != 0.0)
        anglePounceCount[hunter][side > 0.0 ? POUNCE_LEFT_IDX : POUNCE_RIGHT_IDX]++;

    #if DEBUG
        PrintToConsoleAll("[Ai-Hunter] 反解起扑(%s) 目标 %N 飞行 %.2fs k=%.2f 侧偏 %.1f", flatSolved ? "flat" : "3d", target, flight, k, side);
    #endif
    return true;
}

// 增加水平角度；若给定 hunter/target，则先将向量对准目标（优先走共享黑板平滑预测坐标）再旋转
void angleLunge(int hunter, int target, int lungeEntity, float turnAngle)
{
    if (!IsValidEntity(lungeEntity) || !IsValidEdict(lungeEntity)) return;

    float lungeVec[3];
    GetEntPropVector(lungeEntity, Prop_Send, "m_queuedLunge", lungeVec);

    if (isValidHunter(hunter) && IsValidSurvivor(target) && IsPlayerAlive(target))
    {
        float selfPos[3], targetPos[3];
        GetClientAbsOrigin(hunter, selfPos);
        GetEntPropVector(target, Prop_Send, "m_vecOrigin", targetPos);

        float power = getHunterLungeSpeed();
        float leadT = GetVectorDistance(selfPos, targetPos) / power;
        if (leadT > 0.35)
            leadT = 0.35;

        float predPos[3];
        if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
            && GetFeatureStatus(FeatureType_Native, "AnneAI_PredictTargetPos") == FeatureStatus_Available
            && AnneAI_PredictTargetPos(target, leadT, predPos))
        {
            // 水平取共享黑板平滑预测，高度保留目标当前高度防止跳跃抖动带偏仰角
            targetPos[0] = predPos[0];
            targetPos[1] = predPos[1];
        }
        else
        {
            float targetVel[3];
            AITargetVel_Get(target, targetVel, true);
            targetPos[0] += targetVel[0] * leadT;
            targetPos[1] += targetVel[1] * leadT;
        }

        SubtractVectors(targetPos, selfPos, lungeVec);
        NormalizeVector(lungeVec, lungeVec);
        ScaleVector(lungeVec, power);
    }

    float r = DegToRad(turnAngle);
    float result[3];
    result[0] = lungeVec[0] * Cosine(r) - lungeVec[1] * Sine(r);
    result[1] = lungeVec[0] * Sine(r)   + lungeVec[1] * Cosine(r);
    result[2] = lungeVec[2];

    SetEntPropVector(lungeEntity, Prop_Send, "m_queuedLunge", result);
    if (isValidHunter(hunter))
        alignHunterAnglesToLunge(hunter, result);
}

void faceHunterTowardTarget(const float selfPos[3], const float targetPos[3], float angles[3])
{
    if (CvarFloat(g_hBackVision, 0.0) > 0.0)
        return;

    float aimVec[3];
    aimVec[0] = targetPos[0] - selfPos[0];
    aimVec[1] = targetPos[1] - selfPos[1];
    aimVec[2] = (targetPos[2] + INTERCEPT_AIM_HEIGHT) - (selfPos[2] + CROUCH_HEIGHT);
    if (aimVec[0] * aimVec[0] + aimVec[1] * aimVec[1] <= 1.0)
        return;

    GetVectorAngles(aimVec, angles);
    angles[2] = 0.0;
}

void alignHunterAnglesToLunge(int hunter, const float lungeVec[3])
{
    if (!isValidHunter(hunter) || CvarFloat(g_hBackVision, 0.0) > 0.0)
        return;
    if (lungeVec[0] * lungeVec[0] + lungeVec[1] * lungeVec[1] <= 1.0)
        return;

    float ang[3];
    GetVectorAngles(lungeVec, ang);
    ang[2] = 0.0;
    TeleportEntity(hunter, NULL_VECTOR, ang, NULL_VECTOR);
}

void syncHunterAnglesToQueuedLunge(int hunter, int lungeEntity)
{
    if (!isValidHunter(hunter) || !IsValidEntity(lungeEntity) || !IsValidEdict(lungeEntity))
        return;

    float queued[3];
    GetEntPropVector(lungeEntity, Prop_Send, "m_queuedLunge", queued);
    alignHunterAnglesToLunge(hunter, queued);
}

// 改写后的随机函数：避免使用不存在的 Abs，并确保不会除以 0
static int xorShiftGetRandomInt(int min, int max, int std)
{
    if (max < min) return min;

    static int x = 123456789, y = 362436069, z = 521288629, w = 88675123;
    int t = x ^ (x << 11);
    x = y; y = z; z = w;
    w ^= (w >> 19) ^ (t ^ (t >> 8));

    int range = (max - min + 1);
    if (range <= 0) range = 1; // 保险（理论上不会发生）
    int ww = w;
    if (ww < 0) ww = -ww;      // 手动取绝对值，避免 Abs
    int base = min + (ww % range);

    // 50% 概率 +std / -std
    int off = GetRandomInt(0, 1) ? std : -std;
    int val = base + off;

    if (val < min) val = min;
    if (val > max) val = max;
    return val;
}

bool isOnGround(int client)
{
    if (!isValidHunter(client)) return false;
    return GetEntPropEnt(client, Prop_Send, "m_hGroundEntity") != -1;
}

// 解析 meleeFirst 距离范围
void getHunterMeleeFirstRange()
{
    char cvarStr[64];
    g_hMeleeFirst.GetString(cvarStr, sizeof(cvarStr));
    if (IsNullString(cvarStr))
    {
        meleeMinRange = 400.0;
        meleeMaxRange = 1000.0;
        return;
    }

    char tempStr[2][16];
    ExplodeString(cvarStr, ",", tempStr, 2, sizeof(tempStr[]));
    meleeMinRange = StringToFloat(tempStr[0]);
    meleeMaxRange = StringToFloat(tempStr[1]);
}

// 解析“无视野允许飞扑”的高度/距离
void getNoSightPounceRange()
{
    char cvarStr[64];
    cvarStr[0] = '\0';

    // IsNullString 只认 NULL_STRING，本地空串必须看首字符，否则空的旧名会覆盖正名
    if (g_hNoSightPounceRangeLegacy != null)
        g_hNoSightPounceRangeLegacy.GetString(cvarStr, sizeof(cvarStr));
    TrimString(cvarStr);
    if (cvarStr[0] == '\0')
    {
        g_hNoSightPounceRange.GetString(cvarStr, sizeof(cvarStr));
        TrimString(cvarStr);
    }

    if (cvarStr[0] == '\0')
    {
        noSightPounceRange  = 300.0;
        noSightPounceHeight = 250.0;
        return;
    }

    char tempStr[2][16];
    ExplodeString(cvarStr, ",", tempStr, 2, sizeof(tempStr[]));
    noSightPounceRange  = StringToFloat(tempStr[0]);
    noSightPounceHeight = StringToFloat(tempStr[1]);
}

stock bool isVisibleTo(int hunter, int target, float offset) // 保留原 API，内部仍旧仅角度
{
    return isWatchingBy(hunter, target, offset);
}

void resetHunterClientState(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    canLungeTime[client] = 0.0;
    lastGroundTime[client] = 0.0;
    anglePounceCount[client][POUNCE_LEFT_IDX]  = 0;
    anglePounceCount[client][POUNCE_RIGHT_IDX] = 0;
    hunterCurrentTarget[client] = 0;
    hasQueuedLunge[client] = false;
    canBackVision[client][0] = canBackVision[client][1] = false;
    g_bHunterShoveArmed[client] = false;
    g_iHunterLastShovedTick[client] = -1;
    g_iHunterLastStuckTick[client] = -1;
    g_fHunterShovedTime[client] = 0.0;
    g_fHunterShoveArmExpire[client] = 0.0;
    g_fHunterShoveEvadeUntil[client] = 0.0;
    g_fHunterStuckEvadeUntil[client] = 0.0;
    g_fHunterStuckLastJump[client] = 0.0;
    g_vecHunterShoveAway[client][0] = 0.0;
    g_vecHunterShoveAway[client][1] = 0.0;
    g_vecHunterShoveAway[client][2] = 0.0;
    g_fHunterLureNextSound[client] = 0.0;
    g_fHunterLureNextSideFlip[client] = 0.0;
    g_iHunterLureSide[client] = (GetRandomInt(0, 1) == 0) ? -1 : 1;
    g_iHunterLureSoundToggle[client] = 0;
}

void ensureHunterLureSoundsPrecached()
{
    if (g_bHunterLureSoundsPrecached)
        return;

    PrecacheScriptSound("HunterZombie.Stalk");
    PrecacheScriptSound("HunterZombie.Recognize");
    g_bHunterLureSoundsPrecached = true;
}

void applyHunterLureRoamCmd(int hunter, float now, const float selfPos[3], const float targetPos[3],
    float targetDist, int &buttons, float vel[3], const float angles[3])
{
    buttons &= ~(IN_ATTACK | IN_ATTACK2 | IN_JUMP);

    if (now >= g_fHunterLureNextSound[hunter])
    {
        ensureHunterLureSoundsPrecached();
        if ((g_iHunterLureSoundToggle[hunter] & 1) == 0)
            EmitGameSoundToAll("HunterZombie.Stalk", hunter);
        else
            EmitGameSoundToAll("HunterZombie.Recognize", hunter);
        g_iHunterLureSoundToggle[hunter]++;
        g_fHunterLureNextSound[hunter] = now + HUNTER_LURE_SOUND_INTERVAL;
    }

    if (now >= g_fHunterLureNextSideFlip[hunter])
    {
        g_iHunterLureSide[hunter] = (g_iHunterLureSide[hunter] >= 0) ? -1 : 1;
        g_fHunterLureNextSideFlip[hunter] = now + HUNTER_LURE_SIDE_INTERVAL;
    }

    if (targetDist > HUNTER_LURE_OUTER_DIST)
        return;

    float toTarget[3];
    toTarget[0] = targetPos[0] - selfPos[0];
    toTarget[1] = targetPos[1] - selfPos[1];
    toTarget[2] = 0.0;
    if (!normalizeHunterHoriz(toTarget))
        return;

    float sideSign = float(g_iHunterLureSide[hunter]);
    float sideX = -toTarget[1] * sideSign;
    float sideY =  toTarget[0] * sideSign;
    float moveDir[3];
    moveDir[2] = 0.0;

    if (targetDist < HUNTER_LURE_INNER_DIST)
    {
        moveDir[0] = -toTarget[0] * 0.55 + sideX * 0.80;
        moveDir[1] = -toTarget[1] * 0.55 + sideY * 0.80;
        buttons &= ~IN_DUCK;
    }
    else
    {
        moveDir[0] = sideX;
        moveDir[1] = sideY;
        // 外围游走期间间歇蹲伏，配合默认 z_pounce_silence_range 触发原生蹲伏低吼声
        if (FloatAbs(g_fHunterLureNextSideFlip[hunter] - now) <= (HUNTER_LURE_SIDE_INTERVAL * 0.5))
            buttons |= IN_DUCK;
        else
            buttons &= ~IN_DUCK;
    }

    if (normalizeHunterHoriz(moveDir))
        applyHunterWorldSteerCmd(moveDir, angles, buttons, vel);
}

void resetCanLungeTime()
{
    for (int i = 1; i <= MaxClients; i++)
        resetHunterClientState(i);
}

// ===== 共享黑板辅助（平滑速度 / 跨特感协同信号）=====
void getHunterTargetVelocity(int target, float vel[3], bool horizontalOnly = true)
{
    if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
        && GetFeatureStatus(FeatureType_Native, "AnneAI_GetTargetVelocity") == FeatureStatus_Available
        && AnneAI_GetTargetVelocity(target, vel))
    {
        if (horizontalOnly)
            vel[2] = 0.0;
        return;
    }
    AITargetVel_Get(target, vel, horizontalOnly);
}

bool isHunterCoopWindowActive(int target, const float targetPos[3])
{
    if (!LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
        || GetFeatureStatus(FeatureType_Native, "AnneAI_GetRecentTeamAttack") != FeatureStatus_Available)
    {
        return false;
    }

    float ageSec, attackPos[3];
    int victim;
    if (!AnneAI_GetRecentTeamAttack(ageSec, attackPos, victim))
        return false;
    if (ageSec < 0.0 || ageSec > POUNCE_COOP_WINDOW)
        return false;
    if (victim == target)
        return true;
    return GetVectorDistance(targetPos, attackPos) <= POUNCE_COOP_RADIUS;
}

// ===== 飞扑弧线防撞顶梁射线校验 =====
bool isLungeArcCeilingClear(int hunter, const float from[3], const float queuedLunge[3],
    float k, float up, float gravity, float flightTime)
{
    float checkT = flightTime;
    if (checkT <= 0.05)
        checkT = 0.30;
    if (checkT > CEILING_CHECK_MAX_TIME)
        checkT = CEILING_CHECK_MAX_TIME;

    float vz = (queuedLunge[2] + up) * k;
    static const float mins[3] = {-14.0, -14.0, 0.0};
    static const float maxs[3] = { 14.0,  14.0, 44.0};

    float prev[3], curr[3];
    prev = from;
    prev[2] += 2.0;

    for (int step = 1; step <= CEILING_CHECK_STEPS; step++)
    {
        float t = checkT * (float(step) / float(CEILING_CHECK_STEPS));
        curr[0] = from[0] + queuedLunge[0] * t;
        curr[1] = from[1] + queuedLunge[1] * t;
        curr[2] = from[2] + vz * t - 0.5 * gravity * t * t + 2.0;

        Handle tr = TR_TraceHullFilterEx(prev, curr, mins, maxs, MASK_NPCSOLID_BRUSHONLY, traceRayFilter, hunter);
        bool blocked = TR_StartSolid(tr) || TR_DidHit(tr);
        if (blocked && !TR_StartSolid(tr))
        {
            // 仅判定撞到顶棚/门梁/斜顶（法线朝下 normal.z < -0.30）；忽略脚底落坡
            float normal[3];
            TR_GetPlaneNormal(tr, normal);
            blocked = (normal[2] < -0.30);
        }
        delete tr;
        if (blocked)
            return false;
        prev = curr;
    }
    return true;
}

bool buildLowCeilingLungeVec(int hunter, const float from[3], const float origQueued[3],
    float power, float k, float up, float gravity, float flightTime, float outQueued[3])
{
    float hLen = SquareRoot(origQueued[0] * origQueued[0] + origQueued[1] * origQueued[1]);
    if (hLen <= 1.0)
        return false;

    // 抵消 DoJump 附加的 z_lunge_up，令实际竖直初速度趋近 0（平贴低天花板钻过）
    float targetZ = -up;
    float maxDown = power * Sine(DegToRad(POUNCE_MAX_DOWNWARD_ANGLE));
    if (targetZ < -maxDown)
        targetZ = -maxDown;
    if (origQueued[2] < targetZ)
        targetZ = origQueued[2];

    float remSq = power * power - targetZ * targetZ;
    if (remSq <= 1.0)
        return false;
    float newH = SquareRoot(remSq);
    outQueued[0] = (origQueued[0] / hLen) * newH;
    outQueued[1] = (origQueued[1] / hLen) * newH;
    outQueued[2] = targetZ;

    return isLungeArcCeilingClear(hunter, from, outQueued, k, up, gravity, flightTime);
}

void enforceLungeCeilingClearance(int hunter, const float from[3], int lungeEntity)
{
    if (!IsValidEntity(lungeEntity) || !IsValidEdict(lungeEntity))
        return;

    float queued[3];
    GetEntPropVector(lungeEntity, Prop_Send, "m_queuedLunge", queued);
    float power = getHunterLungeSpeed();
    float up = CvarFloat(g_hLungeUp, 200.0);
    float g = CvarFloat(g_hGravity, 800.0);
    float k = HunterIntercept_GetZScale(hunter);

    if (isLungeArcCeilingClear(hunter, from, queued, k, up, g, 0.35))
        return;

    float lowVec[3];
    if (buildLowCeilingLungeVec(hunter, from, queued, power, k, up, g, 0.35, lowVec))
        SetEntPropVector(lungeEntity, Prop_Send, "m_queuedLunge", lowVec);
}

// ===== 魔改 AI 版 Hunter Pounce Alignment Fix（动态按需挂/卸 SDKHook_PostThink）=====
public void OnLibraryRemoved(const char[] name)
{
    if (strcmp(name, "sourcescramble") == 0 && g_hPatchPounceVel != null)
    {
        g_hPatchPounceVel = null;
        shutdownHunterPounceAlignment();
    }
}

void initHunterPounceAlignment()
{
    g_bPounceAlignReady = false;
    g_bPounceAlignPatched = false;

    if (GetFeatureStatus(FeatureType_Native, "MemoryPatch.CreateFromConf") != FeatureStatus_Available)
        return;

    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "gamedata/%s.txt", HUNTER_ALIGN_GAMEDATA);
    if (!FileExists(path))
        return;

    GameData gd = new GameData(HUNTER_ALIGN_GAMEDATA);
    if (gd == null)
        return;

    if (gd.GetMemSig("CTerrorPlayer::UpdatePounce") == Address_Null)
    {
        delete gd;
        return;
    }

    StartPrepSDKCall(SDKCall_Entity);
    if (PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CBaseEntity::SetAbsOrigin"))
    {
        PrepSDKCall_AddParameter(SDKType_Vector, SDKPass_Pointer);
        g_hSdkSetAbsOrigin = EndPrepSDKCall();
    }

    StartPrepSDKCall(SDKCall_Entity);
    if (PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CBaseEntity::SetAbsVelocity"))
    {
        PrepSDKCall_AddParameter(SDKType_Vector, SDKPass_Pointer);
        g_hSdkSetAbsVelocity = EndPrepSDKCall();
    }

    g_hPatchPounceVel = MemoryPatch.CreateFromConf(gd, HUNTER_ALIGN_PATCH);
    delete gd;

    if (g_hSdkSetAbsOrigin == null || g_hSdkSetAbsVelocity == null || g_hPatchPounceVel == null || !g_hPatchPounceVel.Validate())
    {
        LogError("[ai_hunter_2] Pounce alignment gamedata/patch verify failed; feature disabled safely.");
        shutdownHunterPounceAlignment();
        return;
    }

    g_bPounceAlignReady = true;
    syncHunterPounceAlignmentPatch();
}

void syncHunterPounceAlignmentPatch()
{
    if (!g_bPounceAlignReady || g_hPatchPounceVel == null)
        return;

    bool wantEnable = (g_hPounceAlign != null && g_hPounceAlign.BoolValue);
    if (wantEnable && !g_bPounceAlignPatched)
    {
        if (g_hPatchPounceVel.Enable())
            g_bPounceAlignPatched = true;
    }
    else if (!wantEnable && g_bPounceAlignPatched)
    {
        unhookAllHunterPounceAlign();
        g_hPatchPounceVel.Disable();
        g_bPounceAlignPatched = false;
    }
}

void shutdownHunterPounceAlignment()
{
    unhookAllHunterPounceAlign();
    if (g_hPatchPounceVel != null)
    {
        if (g_bPounceAlignPatched)
            g_hPatchPounceVel.Disable();
        delete g_hPatchPounceVel;
        g_hPatchPounceVel = null;
    }
    g_bPounceAlignPatched = false;
    g_bPounceAlignReady = false;
    delete g_hSdkSetAbsOrigin;
    g_hSdkSetAbsOrigin = null;
    delete g_hSdkSetAbsVelocity;
    g_hSdkSetAbsVelocity = null;
}

void hookHunterPounceAlign(int hunter)
{
    if (hunter < 1 || hunter > MaxClients || g_bPounceAlignHooked[hunter] || !IsClientInGame(hunter))
        return;

    SDKHook(hunter, SDKHook_PostThink, OnHunterPouncePostThink);
    g_bPounceAlignHooked[hunter] = true;
}

void unhookHunterPounceAlign(int client)
{
    if (client < 1 || client > MaxClients || !g_bPounceAlignHooked[client])
        return;

    g_bPounceAlignHooked[client] = false;
    if (IsClientInGame(client))
        SDKUnhook(client, SDKHook_PostThink, OnHunterPouncePostThink);
}

void unhookAllHunterPounceAlign()
{
    for (int i = 1; i <= MaxClients; i++)
        unhookHunterPounceAlign(i);
}

void Frame_UnhookHunterPounceAlign(any userId)
{
    int client = GetClientOfUserId(userId);
    if (client >= 1 && client <= MaxClients && !g_bPounceAlignHooked[client] && IsClientInGame(client))
        SDKUnhook(client, SDKHook_PostThink, OnHunterPouncePostThink);
}

public void OnHunterPouncePostThink(int hunter)
{
    if (!g_bPounceAlignReady || !g_bPounceAlignPatched
        || !IsClientInGame(hunter) || !IsPlayerAlive(hunter) || GetClientTeam(hunter) != TEAM_INFECTED)
    {
        g_bPounceAlignHooked[hunter] = false;
        RequestFrame(Frame_UnhookHunterPounceAlign, GetClientUserId(hunter));
        return;
    }

    int victim = GetEntPropEnt(hunter, Prop_Send, "m_pounceVictim");
    if (victim < 1 || victim > MaxClients || !IsClientInGame(victim) || !IsPlayerAlive(victim)
        || GetEntPropEnt(victim, Prop_Send, "m_pounceAttacker") != hunter)
    {
        g_bPounceAlignHooked[hunter] = false;
        RequestFrame(Frame_UnhookHunterPounceAlign, GetClientUserId(hunter));
        return;
    }

    // 通过引擎 SetAbsOrigin / SetAbsVelocity 同步受害者世界坐标与速度，避免 TeleportEntity 触发轮廓闪烁
    float vecPos[3], vecVel[3];
    GetEntPropVector(victim, Prop_Data, "m_vecAbsOrigin", vecPos);
    GetEntPropVector(victim, Prop_Data, "m_vecAbsVelocity", vecVel);
    SDKCall(g_hSdkSetAbsOrigin, hunter, vecPos);
    SDKCall(g_hSdkSetAbsVelocity, hunter, vecVel);
}

// ===== CVar 变动处理 =====
void meleeFirstRangeChangedHandler(ConVar convar, const char[] oldValue, const char[] newValue)
{
    getHunterMeleeFirstRange();
}
void noSightPounceRangeChangedHandler(ConVar convar, const char[] oldValue, const char[] newValue)
{
    getNoSightPounceRange();
}
void pounceAlignChangedHandler(ConVar convar, const char[] oldValue, const char[] newValue)
{
    syncHunterPounceAlignmentPatch();
}

// ===== Actions.ext 原生反射 (OnShoved / OnStuck，无 actions.ext 时自动降级) =====
void refreshHunterActionsAvailability()
{
    g_bActionsExtReady =
        GetFeatureStatus(FeatureType_Native, "__action_setlistener") == FeatureStatus_Available;
}

bool isHunterActionReflexEnabled()
{
    return g_hActionReflex != null && g_hActionReflex.BoolValue;
}

bool normalizeHunterHoriz(float vec[3])
{
    vec[2] = 0.0;
    float len = SquareRoot(vec[0] * vec[0] + vec[1] * vec[1]);
    if (len <= 0.001)
    {
        vec[0] = vec[1] = 0.0;
        return false;
    }
    vec[0] /= len;
    vec[1] /= len;
    return true;
}

void recordHunterShoved(int hunter, int shover)
{
    int tick = GetGameTickCount();
    if (g_iHunterLastShovedTick[hunter] == tick)
        return;
    g_iHunterLastShovedTick[hunter] = tick;

    float now = GetGameTime();
    g_fHunterShovedTime[hunter] = now;
    hasQueuedLunge[hunter] = false;
    if (!isHunterActionReflexEnabled())
        return;

    float away[3] = { 0.0, 0.0, 0.0 };
    if (shover >= 1 && shover <= MaxClients && IsClientInGame(shover))
    {
        float selfPos[3], shoverPos[3];
        GetClientAbsOrigin(hunter, selfPos);
        GetClientAbsOrigin(shover, shoverPos);
        SubtractVectors(selfPos, shoverPos, away);
    }
    else
    {
        float eyeAng[3];
        GetClientEyeAngles(hunter, eyeAng);
        eyeAng[0] = 0.0;
        eyeAng[1] += 180.0;
        eyeAng[2] = 0.0;
        GetAngleVectors(eyeAng, away, NULL_VECTOR, NULL_VECTOR);
    }

    if (normalizeHunterHoriz(away))
    {
        g_vecHunterShoveAway[hunter] = away;
        int diff = anglePounceCount[hunter][POUNCE_LEFT_IDX] - anglePounceCount[hunter][POUNCE_RIGHT_IDX];
        if (diff > 0)
            g_iHunterShoveSide[hunter] = -1;
        else if (diff < 0)
            g_iHunterShoveSide[hunter] = 1;
        else
            g_iHunterShoveSide[hunter] = (GetRandomInt(0, 1) == 0) ? -1 : 1;
        g_bHunterShoveArmed[hunter] = true;
        g_fHunterShoveArmExpire[hunter] = now + HUNTER_SHOVE_ARM_TTL;
    }
}

void recordHunterStuck(int hunter)
{
    int tick = GetGameTickCount();
    if (g_iHunterLastStuckTick[hunter] == tick)
        return;
    g_iHunterLastStuckTick[hunter] = tick;

    hasQueuedLunge[hunter] = false;
    if (!isHunterActionReflexEnabled())
        return;

    g_iHunterStuckSide[hunter] = (g_iHunterStuckSide[hunter] >= 0) ? -1 : 1;
    g_fHunterStuckEvadeUntil[hunter] = GetGameTime() + HUNTER_STUCK_EVADE_TIME;
}

void applyHunterWorldSteerCmd(const float worldDir[3], const float angles[3], int &buttons, float vel[3])
{
    float flatAng[3], fwd[3], right[3];
    flatAng[0] = 0.0;
    flatAng[1] = angles[1];
    flatAng[2] = 0.0;
    GetAngleVectors(flatAng, fwd, right, NULL_VECTOR);

    float fwdProj = worldDir[0] * fwd[0] + worldDir[1] * fwd[1];
    float rightProj = worldDir[0] * right[0] + worldDir[1] * right[1];
    vel[0] = fwdProj * 450.0;
    vel[1] = rightProj * 450.0;
    buttons &= ~(IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
    if (fwdProj > 0.25)
        buttons |= IN_FORWARD;
    else if (fwdProj < -0.25)
        buttons |= IN_BACK;
    if (rightProj > 0.25)
        buttons |= IN_MOVERIGHT;
    else if (rightProj < -0.25)
        buttons |= IN_MOVELEFT;
}

bool applyHunterShoveEvadeCmd(int hunter, float now, int &buttons, float vel[3], const float angles[3])
{
    if (!isHunterActionReflexEnabled() || now >= g_fHunterShoveEvadeUntil[hunter])
        return false;

    float away[3];
    away = g_vecHunterShoveAway[hunter];
    if (!normalizeHunterHoriz(away))
        return false;

    float sideSign = float(g_iHunterShoveSide[hunter]);
    float moveDir[3];
    moveDir[0] = away[0] * 0.60 + (-away[1] * sideSign) * 0.80;
    moveDir[1] = away[1] * 0.60 + (away[0] * sideSign) * 0.80;
    moveDir[2] = 0.0;
    if (!normalizeHunterHoriz(moveDir))
        return false;

    applyHunterWorldSteerCmd(moveDir, angles, buttons, vel);
    buttons &= ~IN_DUCK;
    return true;
}

bool applyHunterStuckEvadeCmd(int hunter, float now, int &buttons, float vel[3], const float angles[3])
{
    if (!isHunterActionReflexEnabled() || now >= g_fHunterStuckEvadeUntil[hunter])
        return false;

    float flatAng[3], fwd[3], right[3], moveDir[3];
    flatAng[0] = 0.0;
    flatAng[1] = angles[1];
    flatAng[2] = 0.0;
    GetAngleVectors(flatAng, fwd, right, NULL_VECTOR);

    float sideSign = float(g_iHunterStuckSide[hunter]);
    moveDir[0] = right[0] * sideSign * 0.85 - fwd[0] * 0.35;
    moveDir[1] = right[1] * sideSign * 0.85 - fwd[1] * 0.35;
    moveDir[2] = 0.0;
    if (!normalizeHunterHoriz(moveDir))
        return false;

    applyHunterWorldSteerCmd(moveDir, angles, buttons, vel);
    buttons &= ~IN_DUCK;
    float curVel[3];
    GetEntPropVector(hunter, Prop_Data, "m_vecVelocity", curVel);
    if (SquareRoot(curVel[0] * curVel[0] + curVel[1] * curVel[1]) < 35.0
        && now - g_fHunterStuckLastJump[hunter] >= 0.35)
    {
        g_fHunterStuckLastJump[hunter] = now;
        buttons |= IN_JUMP;
    }
    return true;
}

public void playerShovedHandler(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    int attacker = GetClientOfUserId(event.GetInt("attacker"));
    if (isValidHunter(client))
        recordHunterShoved(client, attacker);
}

public void OnActionCreated(BehaviorAction action, int actor, const char[] name)
{
    if (!g_bActionsExtReady || action == INVALID_ACTION || !isValidHunter(actor))
        return;

    if (strcmp(name, "HunterBehavior", false) == 0
        || strcmp(name, "HunterAttack", false) == 0
        || strcmp(name, "HunterAssault", false) == 0
        || strcmp(name, "HunterLeapToCover", false) == 0)
    {
        action.OnShoved = onHunterNativeShoved;
        action.OnStuck = onHunterNativeStuck;
    }
    else if (strcmp(name, "HunterLungeAtVictim", false) == 0)
    {
        action.OnShoved = onHunterNativeShoved;
    }
}

Action onHunterNativeShoved(BehaviorAction action, int actor, int entity, ActionDesiredResult result)
{
    if (isValidHunter(actor))
        recordHunterShoved(actor, entity);
    return Plugin_Continue;
}

Action onHunterNativeStuck(BehaviorAction action, int actor, ActionDesiredResult result)
{
    if (isValidHunter(actor))
        recordHunterStuck(actor);
    return Plugin_Continue;
}
