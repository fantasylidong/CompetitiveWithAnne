#if defined _ai_tank3_setup_included
    #endinput
#endif
#define _ai_tank3_setup_included

// =========================================================================
// 常量
// =========================================================================
#define CVAR_FLAGS                      FCVAR_NONE
#define PLUGIN_PREFIX                   "Ai-Tank3"
#define GAMEDATA                        "l4d2_ai_tank3"
#define GAMEDATA_ACTIONS                "anne_ai_tank_actions"

#define ACT_NAME_TANK_ATTACK            "TankAttack"
#define ACT_NAME_TANK_EVADE             "AnneTankEvade"
#define ACT_NAME_TANK_HIT_PROP          "AnneTankHitProp"

// Actions 反射 / 躲火 / 躲集火 / 受压取消投石
#define TANK_DMG_WINDOW_SLOTS           8
#define TANK_FOCUS_WINDOW_SEC           1.5
#define TANK_FOCUS_EVADE_DMG            550.0
#define TANK_FOCUS_EVADE_MIN_DIST       300.0
#define TANK_FOCUS_EVADE_COOLDOWN       6.0
#define TANK_EVADE_FOCUS_TIMEOUT        2.4
#define TANK_EVADE_FIRE_TIMEOUT         2.2
#define TANK_EVADE_ARRIVE_DIST          48.0
#define TANK_EVADE_STALL_TIME           0.6
#define TANK_EVADE_STALL_DIST           24.0
#define TANK_EVADE_FOCUS_CLOSE_DIST     200.0
#define TANK_EVADE_FIRE_CLOSE_DIST      135.0
#define TANK_EVADE_COVER_ROCK_WINDOW    2.5
#define TANK_FIRE_EVADE_COOLDOWN        4.5
#define TANK_FIRE_PROX_RADIUS           175.0
#define TANK_FIRE_SAFE_RADIUS           240.0
#define TANK_FIRE_SCAN_INTERVAL         0.30
#define TANK_TAKEDAMAGE_OFFS_DAMAGE     0x3C    // Linux/Windows CTakeDamageInfo::m_flDamage
#define TANK_TAKEDAMAGE_OFFS_TYPE       0x48    // Linux/Windows CTakeDamageInfo::m_bitsDamageType

#define TANK_CANCEL_ROCK_CLOSE_DIST     190.0
#define TANK_CANCEL_ROCK_RUSH_DIST      260.0
#define TANK_CANCEL_ROCK_RUSH_SPEED     130.0
#define TANK_CANCEL_ROCK_ACTIVE_CLOSE   145.0
#define TANK_CANCEL_ROCK_PRE_FOCUS_DMG  650.0
#define TANK_CANCEL_ROCK_PRE_FOCUS_DIST 320.0
#define TANK_CANCEL_ROCK_ACT_FOCUS_DMG  750.0
#define TANK_CANCEL_ROCK_ACT_FOCUS_DIST 240.0
#define TANK_CANCEL_ROCK_MIN_REMAIN     0.30
#define TANK_CANCEL_ROCK_COOLDOWN       3.0

// AnneTankHitProp 主动打铁
#define HITPROP_EVAL_INTERVAL           0.30
#define HITPROP_RETRY_BACKOFF           0.60
#define HITPROP_COOLDOWN_SEC            3.5
#define HITPROP_BLACKLIST_SEC           8.0
#define HITPROP_MAX_PROP_SPEED          80.0
#define HITPROP_MAX_PROP_DRIFT          48.0
#define HITPROP_MAX_TANK_DIST           380.0
#define HITPROP_MAX_Z_DIFF              110.0
#define HITPROP_MIN_TARGET_DIST         120.0
#define HITPROP_MAX_TARGET_DIST         850.0
#define HITPROP_BACK_RAY_DIST           180.0
#define HITPROP_BACK_OFFSET             44.0
#define HITPROP_MAX_NAV_DIST            450.0
#define HITPROP_MAX_NAV_STRAIGHT_RATIO  1.4
#define HITPROP_MAX_NAV_TARGET_RATIO    0.75
#define HITPROP_APPROACH_TIMEOUT        2.2
#define HITPROP_ALIGN_TIMEOUT           0.9
#define HITPROP_TOTAL_TIMEOUT           2.8
#define HITPROP_RECHECK_INTERVAL        0.15
#define HITPROP_MAX_ANGLE_DRIFT         35.0
#define HITPROP_SLOWDOWN_DIST           100.0
#define HITPROP_ARRIVE_DIST             32.0
#define HITPROP_EYE_TO_SURFACE_MAX      70.0
#define HITPROP_PITCH_CLAMP             10.0
#define HITPROP_STALL_TIME              0.5
#define HITPROP_STALL_DIST              20.0
#define HITPROP_MAX_DAMAGE_TAKEN        600.0
#define HITPROP_CLOSE_SURVIVOR_DIST     130.0
#define HITPROP_HEAVY_MASS_MIN          500.0
#define HITPROP_SWING_FALLBACK_DELAY    0.35

#define DEFAULT_THROW_FORCE             800.0
#define DEFAULT_SV_GRAVITY              800.0
#define DEFAULT_SWING_RANGE             56.0
#define DEFAULT_TANK_RUN_SPEED          210.0

#define PLAYER_CHEST                    52.0
#define TANK_HEIGHT                     84.0
#define ROCK_RELEASE_HEIGHT             72.0
#define ROCK_ARC_TRACE_STEPS            4
#define JUMP_HEIGHT                     56.0
#define HULL_CENTER_HEIGHT              36.0
#define TANK_AIR_THINK_INTERVAL          0.05
#define TANK_AIR_GROUND_SEARCH           128.0
#define TANK_AIR_TRACE_STEP              0.20
#define TANK_AIR_TRACE_MAX_STEPS         4
#define TANK_HOP_MAX_DROP                256.0  // 路径明确且完整落点检查通过时，可连续跳下的普通落差

// 路径快照（anne_nextbot）
#define PATH_STALE_TIME                 0.35    // 快照超过这个年龄视为过期，回退到实体梯子检测
#define PATH_FALLBACK_POLL_INTERVAL     0.15    // 未收到事件通知时的安全兜底轮询间隔
#define PATH_SCAN_MAX_SEGMENTS          32      // 每 tick 最多向前扫描的路径段数
#define PATH_GOAL_TOLERANCE_DIST        25.0
#define PATH_LOOKAHEAD_MIN_DIST         150.0
#define PATH_LOOKAHEAD_MIN_GOAL_DIST    32.0    // 前瞻点太近时方向不可靠，不拿来当连跳方向
#define PATH_LOOKAHEAD_MAX_CANDIDATES   16
#define PATH_LOOKAHEAD_TRACE_BUDGET     3       // 每 tick 每只 Tank 独立的前瞻 hull trace 次数
#define PATH_REACH_TARGET_MIN_2D        150.0   // 路径终点离目标多近算“路径走得到目标”
#define PATH_REACH_TARGET_RATIO         0.35    // 远距离按直线距离比例放宽，ChasePath 会给移动目标带提前量
#define PATH_REACH_TARGET_Z             72.0

// 梯子
#define LADDER_CACHE_DEFAULT            0.20
#define LADDER_Z_TOLERANCE              72.0    // 实体梯子检测：高度超出梯子包围盒上下这么多不算附近
#define LADDER_NAV_SEARCH_DIST          64.0
#define LADDER_LOOK_MARGIN              48.0    // 锁视角时必须贴在这架梯子包围盒这么近的范围内
#define LADDER_LOOK_Z_TOLERANCE         16.0
#define LADDER_LOOK_ALIGN_DEG           8.0     // 爬梯朝向已足够接近时不再改视角
#define LADDER_SPEED_BLEED_RATIO        1.10    // 梯子窗口内水平速度超过跑速的这个倍数就压回跑速
#define LADDER_HOP_MARGIN               64.0    // 连跳落点至少停在特殊路径段起点前这么远
#define LADDER_VICTIM_FREEZE            0.75    // 梯子窗口内冻结换目标的续期

// 目标
#define VISIBILITY_CACHE_TIME           0.10
#define TARGET_TRAVEL_CACHE_TIME        0.5     // 走得到的人，绕路系数隔这么久重算一次
#define TARGET_TRAVEL_UNREACHABLE_RETRY 1.0     // 走不到/没有 nav 的人结果很少变化，重算间隔放长
#define TARGET_TRAVEL_UNKNOWN           -2.0
#define TARGET_TRAVEL_UNREACHABLE       -1.0
#define TARGET_TRAVEL_MAX_SEARCH        3000.0  // 分档寻路估距的封顶长度，超过按走不到计分
// 分档命中后在“上一档走不通、这一档走得通”的区间里二分，直到区间不宽于这个值（最多 REFINE_STEPS 次），取中点。
// 单人误差不超过它的一半，两人得分之差的误差不超过它本身，所以 ai_tank3_target_switch_gain 要比它大，估距噪声才不会自己触发换目标
#define TARGET_TRAVEL_PRECISION         64.0
#define TARGET_TRAVEL_REFINE_STEPS      4
#define TARGET_TRAVEL_STEPS_PER_TICK    2       // 跨 tick 增量推进 A* 步数，消除单帧 11 步同步尖峰
#define TARGET_UNREACHABLE_PENALTY      1500.0
#define TARGET_VOMIT_SCORE_MULT         2.0     // 对应 target_override 的 order 2：被喷的人排在正常生还者后面，倍率越大越靠后
#define TARGET_PINNED_MASK_DEFAULT      14      // target_override 未加载时的默认口径：忽略被猎人/猴子/牛控的人
#define TARGET_INCAP_MODE_DEFAULT       0

#define TARGET_TIER_NONE                0
#define TARGET_TIER_REGULAR             1
#define TARGET_TIER_FALLBACK            2

// 头顶卡 / 骑头
#define HEAD_BLOCK_PROGRESS_DIST        32.0    // 停滞窗口内移动超过该距离视为仍在正常寻路
#define HEAD_BLOCK_ROUTE_UP_MULT        3.0     // 路径能经梯子/攀爬走到目标时，停滞判定时间放大倍数
#define RIDE_CHECK_CACHE                0.10
#define RIDE_AABB_SLACK                 8.0

// 强制投石 / 撤离
#define FORCE_ROCK_RETREAT_MARGIN       48.0
#define FORCE_ROCK_MIN_HORIZONTAL       96.0    // 水平距离太近时原地上抛无效
#define ROCK_PENDING_HOLD_TIME          1.5     // 按下攻击2后等待出手的最长时间
#define RETREAT_MAX_ATTEMPTS            3
#define RETREAT_RETRY_INTERVAL          1.0
#define RETREAT_MIN_TIMEOUT             0.5
#define RETREAT_STALL_TIME              1.5
#define RETREAT_STALL_DIST              16.0
#define RETREAT_NAV_SEARCH_DIST         160.0
#define RETREAT_MAX_Z_DIFF              72.0
#define RETREAT_LADDER_CLEARANCE        96.0
#define RETREAT_TRAVEL_RATIO            2.5

// 投石序列（post 动画钩子给的是模型 m_nSequence，L4D2 Tank 投石固定为 48-51）
#define TANK_THROW_SEQUENCE_MIN         48
#define TANK_THROW_SEQUENCE_MAX         51
#define THROW_FALLBACK_DURATION         3.0     // 无法读取 CThrow::m_throwTimer 时的最长兜底时长

float g_fRetreatYawOffsets[] = {0.0, 40.0, -40.0, 80.0, -80.0};
float g_fTravelBucketRatios[] = {1.15, 1.5, 2.25, 3.5, 6.0, 10.0};

// =========================================================================
// ConVar
// =========================================================================
ConVar
    g_cvPluginName,
    g_cvLogLevel,
    g_cvEnable,
    // 连跳
    g_cvTankBhop,
    g_cvBhopMinDist,
    g_cvBhopMaxDist,
    g_cvBhopMinSpeed,
    g_cvBhopMaxSpeed,
    g_cvBhopImpulse,
    g_cvBhopFirstHopRatio,
    g_cvBhopNoVision,
    g_cvBhopNoVisionMaxAng,
    g_cvPathLookAheadMaxDepth,
    g_cvDirectChaseMaxAngle,
    g_cvBhopStrafeAngle,
    g_cvBhopStrafeMinDist,
    g_cvBhopReverseHop,
    g_cvBhopReverseBrake,
    // 空中修正
    g_cvAirVecModifyDegree,
    g_cvAirVecModifyMaxDegree,
    g_cvAirVecModifyInterval,
    // 投石 / 挥拳
    g_cvThrowMinDist,
    g_cvThrowMaxDist,
    g_cvRockTargetAdjust,
    g_cvBackFist,
    g_cvBackFistRange,
    g_cvBackFistAllowMaxSpd,
    g_cvBackFistWindow,
    g_cvPunchLockVision,
    // 目标选择
    g_cvTargetSelect,
    g_cvTargetSwitchRatio,
    g_cvTargetSwitchGain,
    // 反头顶卡 / 骑头 / 强制投石
    g_cvHeadBlockEnable,
    g_cvHeadBlockTime,
    g_cvHeadBlockVertical,
    g_cvHeadBlockHorizontal,
    g_cvHeadBlockIgnoreTime,
    g_cvHeadBlockForceRockTime,
    g_cvHeadBlockForceRockRange,
    g_cvHeadBlockForceRockReleaseHoriz,
    g_cvHeadBlockForceRockReleaseVert,
    g_cvHeadBlockRideEnable,
    g_cvHeadBlockRideHorizontal,
    g_cvHeadBlockRideVerticalMin,
    g_cvHeadBlockRideVerticalMax,
    g_cvHeadBlockRideRockTime,
    g_cvHeadBlockUpSwing,
    g_cvRetreatTimeout,
    // 梯子
    g_cvLadderLookLock,
    g_cvLadderNearbyDisable,
    g_cvLadderNearbyRadius,
    g_cvLadderNearbyCacheTime,
    // Actions 原生反射 / 躲避 / 打铁
    g_cvEvadeFire,
    g_cvEvadeFocus,
    g_cvCancelRockPressure,
    g_cvHitProp;

ConVar g_cvTankSwingRange;

// =========================================================================
// 结构体
// =========================================================================
enum TankHopMode
{
    TankHop_None,
    TankHop_Target,     // 有视野、同一高度、路径方向与目标一致：朝目标预测点连跳
    TankHop_Path,       // 沿 NextBot 路径前瞻点连跳
    TankHop_Velocity    // 无视野且没有路径快照：沿当前速度方向连跳（旧行为兜底）
}

enum TankRockReason
{
    TankRock_None,
    TankRock_HeadBlock, // 够不着的高台停滞：拉开距离后投石
    TankRock_Riding     // 骑头且拳打不到：原地投石
}

enum TravelJobStage
{
    TravelJob_Idle = 0,
    TravelJob_Buckets,
    TravelJob_Refine
}

// 地图 func_simpleladder 静态缓存，淘汰 100Hz 全图 FindEntityByClassname
enum struct CachedLadder
{
    int   entRef;
    float minPos[3];
    float maxPos[3];
    bool  hasNormal;
    float normal[3];
}

enum TankSubActionKind
{
    TankSub_None = 0,
    TankSub_Evade,
    TankSub_HitProp
}

enum TankEvadeMode
{
    TankEvade_None = 0,
    TankEvade_Fire,
    TankEvade_Focus
}

enum HitPropPhase
{
    HitProp_None = 0,
    HitProp_Approach,
    HitProp_AlignSwing
}

// 地图高价值 100 血铁器紧凑缓存表（EntRef 防实体槽位复用）
enum struct CachedHitProp
{
    int   entRef;
    float cooldownUntil;
    float blacklistUntil;
    bool  isAlarmCar;
}

// Actions 原生反射与 AnneTankEvade 状态
enum struct TankReflexState
{
    TankSubActionKind subKind;
    bool  subStarted;
    float subCreatedTime;
    bool  subDoneRequested;
    char  subDoneReason[48];

    // 受伤 DPS 环形滑窗（非纯火伤）与冒泡去重
    int     dmgCursor;
    float   dmgTime[TANK_DMG_WINDOW_SLOTS];
    float   dmgAmount[TANK_DMG_WINDOW_SLOTS];
    int     lastInjuredTick;
    Address lastInjuredAddr;

    // 躲火 / 躲集火撤掩体
    TankEvadeMode evadeMode;
    float evadeGoal[3];
    float evadeStartTime;
    float evadeDeadline;
    float evadeProgressTime;
    float evadeProgressPos[3];
    float evadeFireCooldownUntil;
    float evadeFocusCooldownUntil;
    float nextFireScanTime;
    bool  pendingEvadeFire;
    float coverRockUntil;

    // 子状态机绕障中间路点与防震荡 NavArea 追踪
    Address navCurArea;
    Address navPrevArea;
    float   waypointPos[3];
    bool    waypointValid;
    float   waypointNextEval;

    // 受压取消投石 / 卡死与寻路失败记录
    float cancelRockCooldownUntil;
    float lastStuckTime;
    float lastMoveFailTime;

    void ResetWaypoint()
    {
        this.navCurArea = Address_Null;
        this.navPrevArea = Address_Null;
        this.waypointPos = NULL_VECTOR;
        this.waypointValid = false;
        this.waypointNextEval = 0.0;
    }

    void Reset()
    {
        this.subKind = TankSub_None;
        this.subStarted = false;
        this.subCreatedTime = 0.0;
        this.subDoneRequested = false;
        this.subDoneReason[0] = '\0';
        this.dmgCursor = 0;
        for (int i = 0; i < TANK_DMG_WINDOW_SLOTS; i++)
        {
            this.dmgTime[i] = 0.0;
            this.dmgAmount[i] = 0.0;
        }
        this.lastInjuredTick = -1;
        this.lastInjuredAddr = Address_Null;
        this.evadeMode = TankEvade_None;
        this.evadeGoal = NULL_VECTOR;
        this.evadeStartTime = 0.0;
        this.evadeDeadline = 0.0;
        this.evadeProgressTime = 0.0;
        this.evadeProgressPos = NULL_VECTOR;
        this.evadeFireCooldownUntil = 0.0;
        this.evadeFocusCooldownUntil = 0.0;
        this.nextFireScanTime = 0.0;
        this.pendingEvadeFire = false;
        this.coverRockUntil = 0.0;
        this.ResetWaypoint();
        this.cancelRockCooldownUntil = 0.0;
        this.lastStuckTime = 0.0;
        this.lastMoveFailTime = 0.0;
    }
}

// AnneTankHitProp 主动打铁子状态机数据
enum struct TankHitPropState
{
    HitPropPhase phase;
    int   propRef;
    int   targetUserId;
    float startTime;
    float phaseStartTime;
    float nextRecheckTime;
    float nextEvalTime;
    float progressTime;
    float progressPos[3];
    float damageTaken;
    float initialPropPos[3];
    float propCenter[3];
    float backSurface[3];
    float strikePos[3];
    float aimDir[3];
    float aimAngles[3];
    bool  swingPressed;
    float swingPressTime;
    float clawNextBaseline;
    bool  swingDone;

    void Reset()
    {
        this.phase = HitProp_None;
        this.propRef = INVALID_ENT_REFERENCE;
        this.targetUserId = 0;
        this.startTime = 0.0;
        this.phaseStartTime = 0.0;
        this.nextRecheckTime = 0.0;
        this.nextEvalTime = 0.0;
        this.progressTime = 0.0;
        this.progressPos = NULL_VECTOR;
        this.damageTaken = 0.0;
        this.initialPropPos = NULL_VECTOR;
        this.propCenter = NULL_VECTOR;
        this.backSurface = NULL_VECTOR;
        this.strikePos = NULL_VECTOR;
        this.aimDir = NULL_VECTOR;
        this.aimAngles = NULL_VECTOR;
        this.swingPressed = false;
        this.swingPressTime = 0.0;
        this.clawNextBaseline = 0.0;
        this.swingDone = false;
    }
}

// 路径快照摘要：由 AnneNextBot_OnTankPathSnapshotUpdated 事件驱动刷新，中间帧零 Native 增量更新距离
enum struct TankPathInfo
{
    int   tick;
    float time;
    bool  fresh;            // 快照可用且未过期
    bool  snapshotDirty;    // 收到事件通知，待下一次 Path_Update 解析
    float snapshotTime;     // 快照在引擎侧生成的 GameTime（now - age）
    float lastPollTime;     // 上次兜底查询 AnneNextBot_GetPathSnapshotInfo 的时间
    int   count;
    int   currentIndex;
    bool  complete;
    bool  hasFirstGoal;
    float firstGoal[3];
    float ladderDist;       // 沿路径到最近梯子段入口的距离，-1 = 扫描范围内没有
    float ladderTailDist;
    bool  ladderUsesFirst;
    float blockHopDist;     // 沿路径到最近“不能被连跳越过”的特殊段起点的距离，-1 = 没有
    float blockHopTailDist;
    bool  blockHopUsesFirst;
    float dropDist;         // 最近深下落段入口，用于落点验证及禁止边沿蛇形
    float dropTailDist;
    bool  dropUsesFirst;
    float dropLandingZ;
    bool  routeUp;          // 扫描范围内有向上的梯子/攀爬段
    bool  hasLastSegment;
    float lastGoal[3];
    Address lastArea;
    bool  reachesTarget;    // 路径终点接近当前目标

    void Reset()
    {
        this.tick = -1;
        this.time = 0.0;
        this.fresh = false;
        this.snapshotDirty = false;
        this.snapshotTime = 0.0;
        this.lastPollTime = 0.0;
        this.count = 0;
        this.currentIndex = -1;
        this.complete = false;
        this.hasFirstGoal = false;
        this.firstGoal = NULL_VECTOR;
        this.ladderDist = -1.0;
        this.ladderTailDist = -1.0;
        this.ladderUsesFirst = false;
        this.blockHopDist = -1.0;
        this.blockHopTailDist = -1.0;
        this.blockHopUsesFirst = false;
        this.dropDist = -1.0;
        this.dropTailDist = -1.0;
        this.dropUsesFirst = false;
        this.dropLandingZ = 0.0;
        this.routeUp = false;
        this.hasLastSegment = false;
        this.lastGoal = NULL_VECTOR;
        this.lastArea = Address_Null;
        this.reachesTarget = false;
    }
}

enum struct TankState
{
    int   userId;               // 状态所属 Tank 的 userid，换人时整体重置

    // 目标
    int   victim;               // 插件视角的当前目标(userid)
    float victimFreezeUntil;    // 梯子/攀爬期间冻结换目标
    int   travelUser[MAXPLAYERS + 1];
    float travelRatio[MAXPLAYERS + 1];   // 寻路距离 / 直线距离，或 TARGET_TRAVEL_UNKNOWN / UNREACHABLE
    float travelTime[MAXPLAYERS + 1];
    // 跨 tick 增量 A* 估距状态机
    TravelJobStage travelJobStage;
    int   travelJobSurvivor;
    int   travelJobUserId;
    float travelJobStraight;
    float travelJobLower;
    float travelJobUpper;
    int   travelJobBucketIndex;
    int   travelJobRefineStep;
    int   ignoreUser[MAXPLAYERS + 1];
    float ignoreUntil[MAXPLAYERS + 1];
    int   visUser;
    float visTime;
    bool  visResult;

    // 移动
    TankHopMode hopMode;
    float nextAirThink;
    float hopStrafeYaw;         // 本跳的侧向偏角，空中不随机翻转
    int   lastStrafeSide;       // 确认落地后的下一跳才换边
    float ladderCheckTime;
    bool  ladderNear;

    // 头顶卡
    int   headBlockUser;
    float headBlockStart;
    float headBlockOrigin[3];

    // 骑头
    int   ridingUser;
    float ridingStart;
    int   rideCheckUser[MAXPLAYERS + 1];
    float rideCheckTime[MAXPLAYERS + 1];
    bool  rideCheckResult[MAXPLAYERS + 1];

    // 强制投石
    TankRockReason rockReason;
    int   rockUser;
    float rockUntil;
    int   rockAimUser;          // 出手时用来瞄准的目标(userid)
    float rockPendingUntil;     // 插件按下攻击2后等待出手的截止时间
    int   retreatAttempts;
    float retreatLastIssue;

    // 撤离命令（BOT_CMD_MOVE）
    bool  moveActive;
    float moveDeadline;
    float moveProgressTime;
    float moveProgressPos[3];

    // 挥拳 / 投石
    float nextAttackTime;
    float backFistExpire;
    bool  throwing;
    bool  throwTimerArmed;
    float throwEndTime;

    void Reset(int userId)
    {
        this.userId = userId;
        this.victim = 0;
        this.victimFreezeUntil = 0.0;
        for (int i = 0; i <= MAXPLAYERS; i++)
        {
            this.travelUser[i] = 0;
            this.travelRatio[i] = TARGET_TRAVEL_UNKNOWN;
            this.travelTime[i] = 0.0;
            this.ignoreUser[i] = 0;
            this.ignoreUntil[i] = 0.0;
            this.rideCheckUser[i] = 0;
            this.rideCheckTime[i] = 0.0;
            this.rideCheckResult[i] = false;
        }
        this.travelJobStage = TravelJob_Idle;
        this.travelJobSurvivor = 0;
        this.travelJobUserId = 0;
        this.travelJobStraight = 0.0;
        this.travelJobLower = 0.0;
        this.travelJobUpper = 0.0;
        this.travelJobBucketIndex = 0;
        this.travelJobRefineStep = 0;
        this.visUser = 0;
        this.visTime = 0.0;
        this.visResult = false;
        this.hopMode = TankHop_None;
        this.nextAirThink = 0.0;
        this.hopStrafeYaw = 0.0;
        this.lastStrafeSide = 0;
        this.ladderCheckTime = 0.0;
        this.ladderNear = false;
        this.headBlockUser = 0;
        this.headBlockStart = 0.0;
        this.headBlockOrigin = NULL_VECTOR;
        this.ridingUser = 0;
        this.ridingStart = 0.0;
        this.rockReason = TankRock_None;
        this.rockUser = 0;
        this.rockUntil = 0.0;
        this.rockAimUser = 0;
        this.rockPendingUntil = 0.0;
        this.retreatAttempts = 0;
        this.retreatLastIssue = 0.0;
        this.moveActive = false;
        this.moveDeadline = 0.0;
        this.moveProgressTime = 0.0;
        this.moveProgressPos = NULL_VECTOR;
        this.nextAttackTime = 0.0;
        this.backFistExpire = 0.0;
        this.throwing = false;
        this.throwTimerArmed = false;
        this.throwEndTime = 0.0;
    }
}

// =========================================================================
// 全局状态
// =========================================================================
TankState        g_Tank[MAXPLAYERS + 1];
TankPathInfo     g_TankPath[MAXPLAYERS + 1];
TankReflexState  g_TankReflex[MAXPLAYERS + 1];
TankHitPropState g_TankHitProp[MAXPLAYERS + 1];
bool             g_bAnimHooked[MAXPLAYERS + 1];
BehaviorAction   g_TankAttackAction[MAXPLAYERS + 1];
BehaviorAction   g_TankSubAction[MAXPLAYERS + 1];

Logger    log;
Handle    g_hSdkTankClawSweepFist;
Handle    g_hSdkMyNextBotPointer;
Handle    g_hSdkGetLocomotionInterface;
Handle    g_hSdkLocomotionApproach;
Handle    g_hSdkLocomotionFaceTowards;
Handle    g_hSdkThrowOnStunned;
ArrayList g_hLadderNavList;
ArrayList g_hMapLadders;
bool      g_bMapLaddersBuilt;
ArrayList g_hHitProps;
bool      g_bHitPropsBuilt;
ArrayList g_hActiveInfernos;
ArrayList g_hAdjNavList;
bool      g_bMapStarted;
bool      g_bLateLoad;
bool      g_bActionsReady;
float     g_fTankSwingRange = DEFAULT_SWING_RANGE;
bool      g_bPathConsumerEnabled;
int       g_iTravelBudgetTick = -1;
int       g_iPathTraceTick[MAXPLAYERS + 1];
int       g_iPathTraceUsed[MAXPLAYERS + 1];

void State_ResetClient(int client, int userId)
{
    g_Tank[client].Reset(userId);
    g_TankPath[client].Reset();
    g_TankReflex[client].Reset();
    g_TankHitProp[client].Reset();
    g_TankAttackAction[client] = INVALID_ACTION;
    g_TankSubAction[client] = INVALID_ACTION;
    g_iPathTraceTick[client] = -1;
    g_iPathTraceUsed[client] = 0;
    AIPathMovement_Reset(client);
    AIPathMovement_ResetHopChain(client);
}

// 同一个客户端槽位换了 Tank（新 Bot 接管、换图、回合重开）时整体清掉旧状态，不依赖事件顺序
void State_EnsureOwner(int client)
{
    int userId = GetClientUserId(client);
    if (g_Tank[client].userId != userId)
        State_ResetClient(client, userId);
}

// 优先从共享黑板读取目标平滑速度，黑板未加载时回退引擎瞬时速度
void Tank_GetTargetVelocity(int target, float vel[3])
{
    if (LibraryExists(ANNE_AI_BLACKBOARD_LIBRARY)
        && GetFeatureStatus(FeatureType_Native, "AnneAI_GetTargetVelocity") == FeatureStatus_Available
        && AnneAI_GetTargetVelocity(target, vel))
    {
        return;
    }
    GetEntPropVector(target, Prop_Data, "m_vecAbsVelocity", vel);
}
