#include "extension.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <string>

SH_DECL_HOOK1_void(IServerGameDLL, GameFrame, SH_NOATTRIB, 0, bool);
SH_DECL_HOOK0_void(IServerGameDLL, LevelShutdown, SH_NOATTRIB, 0);
SH_DECL_HOOK6(IServerGameDLL, LevelInit, SH_NOATTRIB, 0, bool,
              char const *, char const *, char const *, char const *, bool, bool);

namespace
{
constexpr int kMaxNextBots = 2048;
constexpr int kMaxClients = 64;
constexpr int kNpcClassCount = 10;
constexpr int kCommonClass = 0;
constexpr int kSmokerClass = 1;
constexpr int kBoomerClass = 2;
constexpr int kHunterClass = 3;
constexpr int kSpitterClass = 4;
constexpr int kJockeyClass = 5;
constexpr int kChargerClass = 6;
constexpr int kWitchClass = 7;
constexpr int kTankClass = 8;

constexpr int kBotIdOffset = 8;
constexpr int kScheduledOffset = 12;
constexpr int kLastUpdateTickOffset = 16;

constexpr int kPathConsumerTank = 1 << 0;
constexpr int kPathConsumerCharger = 1 << 1;
constexpr int kPathConsumerBoomer = 1 << 2;
constexpr int kPathConsumerSpitter = 1 << 3;
constexpr int kPathConsumerSmoker = 1 << 4;
constexpr int kPathConsumerHunter = 1 << 5;
constexpr int kPathConsumerJockey = 1 << 6;
constexpr int kPathConsumerMask =
    kPathConsumerTank | kPathConsumerCharger | kPathConsumerBoomer | kPathConsumerSpitter |
    kPathConsumerSmoker | kPathConsumerHunter | kPathConsumerJockey;

constexpr int kMaxPathSegments = 512;
constexpr int kPathSegmentNavAreaOffset = 0;
constexpr int kPathSegmentTraverseTypeOffset = 4;
constexpr int kPathSegmentGoalOffset = 8;
constexpr int kPathSegmentTypeOffset = 24;
constexpr int kPathSegmentForwardOffset = 28;
constexpr int kPathSegmentLengthOffset = 40;
constexpr int kPathSegmentDistanceFromStartOffset = 44;

constexpr int kPathSegmentOnGround = 0;
constexpr float kPathSnapshotStaleTime = 0.35f;
constexpr int kPathSnapshotTraceBudgetPerClient = 6;
constexpr float kPathSnapshotMaxJumpHeight = 56.0f;
constexpr float kPathSnapshotCenterHeight = 36.0f;

constexpr float kJumpRouteGroundSampleStep = 50.0f;
constexpr float kJumpRouteMaxLocalStepUp = 56.0f;
constexpr float kJumpRouteGroundTraceMargin = 10.0f;
constexpr float kJumpRouteMinGroundNormalZ = 0.20f;
constexpr float kJumpRouteWallBlockAngleDeg = 165.0f;
constexpr float kDefaultGravity = 800.0f;
constexpr float kDefaultJumpHeight = 56.0f;
constexpr int kEfNodraw = 32;
constexpr double kPi = 3.14159265358979323846;

constexpr double kServerDetailsThrottleSeconds = 1.5;

struct BotCacheEntry
{
    void *bot = nullptr;
    int entity = -1;
    int zombieClass = -1;
};

struct PathFollowerStats
{
    std::uint64_t matched = 0;
    std::uint64_t forwarded = 0;
    std::uint64_t invalid = 0;
    std::uint64_t errors = 0;
    int lastClient = -1;
    int lastTick = -1;
};

struct PathSegmentSnapshot
{
    void *nativeSegment = nullptr;
    std::uint32_t navArea = 0;
    int traverseType = 0;
    float goal[3] = {};
    int segmentType = 0;
    float forward[3] = {};
    float length = 0.0f;
    float distanceFromStart = 0.0f;
};

struct ClientPathSnapshot
{
    std::array<PathSegmentSnapshot, kMaxPathSegments> segments;
    int count = 0;
    int currentIndex = -1;
    int updateTick = -1;
    bool complete = false;
};

struct NextBotStats
{
    std::uint64_t shouldUpdateCalls = 0;
    std::uint64_t shouldUpdateEligible = 0;
    std::uint64_t shouldUpdateThrottled = 0;
    std::uint64_t shouldUpdatePassthrough = 0;
    std::uint64_t registerCalls = 0;
    std::uint64_t unregisterCalls = 0;
    std::uint64_t pathFollowerCalls = 0;

    std::uint64_t isReachableCalls = 0;
    std::uint64_t isReachableNullBlocked = 0;

    std::uint64_t serverDetailsCalls = 0;
    std::uint64_t serverDetailsPassed = 0;
    std::uint64_t serverDetailsThrottled = 0;
    std::uint64_t serverDetailsFlushed = 0;

    std::uint64_t clientActiveCalls = 0;
    std::uint64_t botPostClientActiveSkipped = 0;

    std::uint64_t lookAheadCalls = 0;
    std::uint64_t lookAheadHits = 0;
    std::uint64_t jumpRouteCalls = 0;
    std::uint64_t jumpRouteSafe = 0;
    std::uint64_t jumpRouteRejected = 0;

    PathFollowerStats tank;
    PathFollowerStats charger;
    PathFollowerStats boomer;
    PathFollowerStats spitter;
    PathFollowerStats smoker;
    PathFollowerStats hunter;
    PathFollowerStats jockey;
};

std::array<BotCacheEntry, kMaxNextBots> g_BotCache;
std::array<ClientPathSnapshot, kMaxClients + 1> g_PathSnapshots;
std::array<int, kMaxClients + 1> g_LookAheadTraceTick{};
std::array<int, kMaxClients + 1> g_LookAheadTraceUsed{};
std::array<int, kNpcClassCount> g_UpdateTicks = {1, 1, 1, 1, 1, 1, 1, 1, 1, 1};
int g_GlobalUpdateTicks = 1;

int g_GetEntityVtableIndex = -1;
int g_PathGetCurrentGoalVtableIndex = -1;
int g_PathInvalidateVtableIndex = -1;
int g_PathNextSegmentVtableIndex = -1;
int g_PathPriorSegmentVtableIndex = -1;
int g_PathLastSegmentVtableIndex = -1;
int g_PathGoalOffset = -1;
int g_EyeAnglesVtableIndex = -1;
int g_ZombieClassOffset = -1;
int g_EffectsOffset = -1;

bool g_SchedulerEnabled = false;
bool g_PathBrokerEnabled = false;
int g_PathConsumers = 0;
bool g_ShouldUpdateDetourEnabled = false;
bool g_RegisterDetourEnabled = false;
bool g_UnregisterDetourEnabled = false;
bool g_PathFollowerUpdateDetourEnabled = false;

bool g_IsReachableDetourEnabled = false;
bool g_IsReachablePendingEnable = false;

bool g_SendUpdatedServerDetailsDetourEnabled = false;
bool g_ServerDetailsDirty = false;
bool g_ServerDetailsForceNext = true;
bool g_FlushingServerDetails = false;
void *g_LastSteam3ServerPtr = nullptr;
void *g_SendUpdatedServerDetailsAddr = nullptr;
double g_LastServerDetailsTime = -1.0;
int g_LastServerDetailsHumanCount = -1;
std::string g_LastServerDetailsMap;

bool g_ClientActiveDetourEnabled = false;
bool g_EndRestoreDetourEnabled = false;
bool g_MapRanPostClientActive = false;
int g_ClientActiveDepth = 0;
bool g_SkipPostClientActivePending = false;
bool g_PostClientActiveLoadTypeOverridden = false;

bool g_StatusCommandRegistered = false;
bool g_IsReachableCvarRegistered = false;
bool g_ThrottleServerDetailsCvarRegistered = false;
bool g_SkipBotPostClientActiveCvarRegistered = false;
bool g_GameFrameHooked = false;
bool g_LevelShutdownHooked = false;
bool g_LevelInitHooked = false;
bool g_ClientListenerRegistered = false;

NextBotStats g_Stats;

IGameConfig *g_GameConfig = nullptr;
IEngineTrace *g_EngineTrace = nullptr;
IStaticPropMgrServer *g_StaticPropMgr = nullptr;
ConVar *g_SvGravityCvar = nullptr;

CDetour *g_ShouldUpdateDetour = nullptr;
CDetour *g_RegisterDetour = nullptr;
CDetour *g_UnregisterDetour = nullptr;
CDetour *g_PathFollowerUpdateDetour = nullptr;
CDetour *g_IsReachableDetour = nullptr;
CDetour *g_SendUpdatedServerDetailsDetour = nullptr;
CDetour *g_ClientActiveDetour = nullptr;
CDetour *g_EndRestoreDetour = nullptr;

IForward *g_TankPathForward = nullptr;
IForward *g_ChargerPathForward = nullptr;
IForward *g_LegacyTankPathForward = nullptr;
IForward *g_LegacyChargerPathForward = nullptr;
IForward *g_BoomerPathForward = nullptr;
IForward *g_SpitterPathForward = nullptr;
IForward *g_SmokerPathForward = nullptr;
IForward *g_HunterPathForward = nullptr;
IForward *g_JockeyPathForward = nullptr;

int g_ActivePathClient = -1;
void *g_ActivePathFollower = nullptr;

void OnIsReachableFixChanged(IConVar *var, const char *oldValue, float flOldValue);
void OnThrottleServerDetailsChanged(IConVar *var, const char *oldValue, float flOldValue);
void OnSkipBotPostClientActiveChanged(IConVar *var, const char *oldValue, float flOldValue);

ConVar g_CvarIsReachableFix(
    "anne_nextbot_isreachable_fix",
    "1",
    FCVAR_NONE,
    "Guard SurvivorBot::IsReachable(CBaseEntity*) against null entity pointers in C++.",
    true,
    0.0f,
    true,
    1.0f,
    OnIsReachableFixChanged);

ConVar g_CvarThrottleServerDetails(
    "anne_nextbot_throttle_server_details",
    "1",
    FCVAR_NONE,
    "Coalesce redundant CSteam3Server::SendUpdatedServerDetails calls during bot churn while passing human/map changes immediately.",
    true,
    0.0f,
    true,
    1.0f,
    OnThrottleServerDetailsChanged);

ConVar g_CvarSkipBotPostClientActive(
    "anne_nextbot_skip_bot_postclientactive",
    "1",
    FCVAR_NONE,
    "Skip redundant full-entity PostClientActive scans for confirmed FakeClients after the map has primed once.",
    true,
    0.0f,
    true,
    1.0f,
    OnSkipBotPostClientActiveChanged);

template <typename T>
T ReadField(const void *base, int offset)
{
    T value{};
    std::memcpy(&value, static_cast<const std::uint8_t *>(base) + offset, sizeof(value));
    return value;
}

template <typename T>
void WriteField(void *base, int offset, T value)
{
    std::memcpy(static_cast<std::uint8_t *>(base) + offset, &value, sizeof(value));
}

template <typename Return, typename... Args>
Return CallVirtual(void *object, int index, Args... args)
{
    void **vtable = object ? *reinterpret_cast<void ***>(object) : nullptr;
    if (!vtable || index < 0)
        return Return{};

#if defined _WIN32
    using Function = Return(__thiscall *)(void *, Args...);
#else
    using Function = Return(*)(void *, Args...);
#endif
    return reinterpret_cast<Function>(vtable[index])(object, args...);
}

void CallVirtualVoid(void *object, int index)
{
    void **vtable = object ? *reinterpret_cast<void ***>(object) : nullptr;
    if (!vtable || index < 0)
        return;

#if defined _WIN32
    using Function = void(__thiscall *)(void *);
#else
    using Function = void(*)(void *);
#endif
    reinterpret_cast<Function>(vtable[index])(object);
}

void CallSendUpdatedServerDetails(void *steam3Server)
{
    if (!steam3Server || !g_SendUpdatedServerDetailsAddr)
        return;

#if defined _WIN32
    using Function = void(__thiscall *)(void *);
#else
    using Function = void(*)(void *);
#endif
    reinterpret_cast<Function>(g_SendUpdatedServerDetailsAddr)(steam3Server);
}

bool CaseInsensitiveEquals(const char *lhs, const char *rhs)
{
    if (!lhs || !rhs)
        return false;
    while (*lhs && *rhs)
    {
        if (std::tolower(static_cast<unsigned char>(*lhs)) !=
            std::tolower(static_cast<unsigned char>(*rhs)))
        {
            return false;
        }
        ++lhs;
        ++rhs;
    }
    return *lhs == '\0' && *rhs == '\0';
}

bool CaseInsensitiveStartsWith(const char *str, const char *prefix)
{
    if (!str || !prefix)
        return false;
    while (*prefix)
    {
        if (!*str ||
            std::tolower(static_cast<unsigned char>(*str)) !=
                std::tolower(static_cast<unsigned char>(*prefix)))
        {
            return false;
        }
        ++str;
        ++prefix;
    }
    return true;
}

bool GetCells(IPluginContext *context, cell_t localAddress, cell_t *&cells)
{
    return context->LocalToPhysAddr(localAddress, &cells) == SP_ERROR_NONE && cells;
}

int GetEntityIndex(CBaseEntity *entity)
{
    if (!entity)
        return -1;
    cell_t reference = gamehelpers->EntityToBCompatRef(entity);
    return gamehelpers->ReferenceToIndex(reference);
}

int GetBotId(void *bot)
{
    return bot ? ReadField<int>(bot, kBotIdOffset) : -1;
}

CBaseEntity *GetBotEntity(void *bot)
{
    if (!bot || g_GetEntityVtableIndex < 0)
        return nullptr;

    void **vtable = *reinterpret_cast<void ***>(bot);
    if (!vtable)
        return nullptr;

#if defined _WIN32
    using GetEntityFn = CBaseEntity *(__thiscall *)(void *);
#else
    using GetEntityFn = CBaseEntity *(*)(void *);
#endif
    return reinterpret_cast<GetEntityFn>(vtable[g_GetEntityVtableIndex])(bot);
}

int ClassifyEntity(CBaseEntity *entity, int &entityIndex)
{
    entityIndex = -1;
    if (!entity)
        return -1;

    entityIndex = GetEntityIndex(entity);
    if (entityIndex <= 0 || !gpGlobals || entityIndex >= gpGlobals->maxEntities)
        return -1;

    if (entityIndex <= gpGlobals->maxClients)
    {
        if (g_ZombieClassOffset < 0)
            return -1;

        int zombieClass = ReadField<int>(entity, g_ZombieClassOffset);
        return zombieClass >= 0 && zombieClass < kNpcClassCount ? zombieClass : -1;
    }

    edict_t *edict = gamehelpers->EdictOfIndex(entityIndex);
    if (!edict || edict->IsFree())
        return -1;

    const char *classname = edict->GetClassName();
    if (!classname)
        return -1;
    if (std::strcmp(classname, "infected") == 0)
        return kCommonClass;
    if (std::strcmp(classname, "witch") == 0)
        return kWitchClass;
    return -1;
}

BotCacheEntry &CacheBot(void *bot)
{
    static BotCacheEntry invalid;
    int id = GetBotId(bot);
    if (id < 0 || id >= kMaxNextBots)
        return invalid;

    BotCacheEntry &entry = g_BotCache[id];
    if (entry.bot == bot && entry.zombieClass >= 0)
        return entry;

    entry = {};
    entry.bot = bot;
    entry.entity = -1;
    entry.zombieClass = ClassifyEntity(GetBotEntity(bot), entry.entity);
    return entry;
}

void RegisterBot(int id, void *bot)
{
    if (!bot || id < 0 || id >= kMaxNextBots)
        return;

    g_BotCache[id] = {};
    g_BotCache[id].bot = bot;
}

void ClearBot(int id, void *bot)
{
    if (id < 0 || id >= kMaxNextBots)
        return;

    if (g_BotCache[id].bot == bot)
    {
        int client = g_BotCache[id].entity;
        if (client > 0 && client <= kMaxClients)
            g_PathSnapshots[client] = {};
        g_BotCache[id] = {};
    }
}

void ReadPathSegment(void *nativeSegment, PathSegmentSnapshot &segment)
{
    segment = {};
    segment.nativeSegment = nativeSegment;
    segment.navArea = ReadField<std::uint32_t>(nativeSegment, kPathSegmentNavAreaOffset);
    segment.traverseType = ReadField<int>(nativeSegment, kPathSegmentTraverseTypeOffset);
    for (int axis = 0; axis < 3; ++axis)
    {
        segment.goal[axis] = ReadField<float>(nativeSegment, kPathSegmentGoalOffset + axis * 4);
        segment.forward[axis] = ReadField<float>(nativeSegment, kPathSegmentForwardOffset + axis * 4);
    }
    segment.segmentType = ReadField<int>(nativeSegment, kPathSegmentTypeOffset);
    segment.length = ReadField<float>(nativeSegment, kPathSegmentLengthOffset);
    segment.distanceFromStart = ReadField<float>(nativeSegment, kPathSegmentDistanceFromStartOffset);
}

void *GetCurrentGoal(void *pathFollower)
{
    return CallVirtual<void *>(pathFollower, g_PathGetCurrentGoalVtableIndex);
}

void *GetNextSegment(void *pathFollower, void *segment)
{
    return CallVirtual<void *>(pathFollower, g_PathNextSegmentVtableIndex, segment);
}

void *GetPriorSegment(void *pathFollower, void *segment)
{
    return CallVirtual<void *>(pathFollower, g_PathPriorSegmentVtableIndex, segment);
}

void *GetLastSegment(void *pathFollower)
{
    return CallVirtual<void *>(pathFollower, g_PathLastSegmentVtableIndex);
}

bool CapturePathSnapshot(int client, void *pathFollower)
{
    if (client <= 0 || client > kMaxClients || !pathFollower)
        return false;

    ClientPathSnapshot &snapshot = g_PathSnapshots[client];
    snapshot = {};
    snapshot.updateTick = gpGlobals ? gpGlobals->tickcount : -1;

    void *current = GetCurrentGoal(pathFollower);
    if (!current)
        return false;

    std::array<void *, kMaxPathSegments> priorSegments{};
    int priorCount = 0;
    void *segment = current;
    void *previous = nullptr;
    while (segment && priorCount < kMaxPathSegments)
    {
        priorSegments[priorCount++] = segment;
        void *prior = GetPriorSegment(pathFollower, segment);
        if (!prior || prior == segment || prior == previous)
            break;
        previous = segment;
        segment = prior;
    }

    void *last = GetLastSegment(pathFollower);
    segment = priorSegments[priorCount - 1];
    previous = nullptr;
    while (segment && snapshot.count < kMaxPathSegments)
    {
        int index = snapshot.count++;
        ReadPathSegment(segment, snapshot.segments[index]);
        if (segment == current)
            snapshot.currentIndex = index;
        if (segment == last)
        {
            snapshot.complete = true;
            break;
        }

        void *next = GetNextSegment(pathFollower, segment);
        if (!next)
        {
            snapshot.complete = last == nullptr;
            break;
        }
        if (next == segment || next == previous)
            break;
        previous = segment;
        segment = next;
    }

    return snapshot.count > 0 && snapshot.currentIndex >= 0;
}

enum class PathForwardResult
{
    Invalid,
    Forwarded,
    Error,
};

PathForwardResult RunPathForward(IForward *forward, int client)
{
    if (!forward || client <= 0)
        return PathForwardResult::Invalid;

    forward->PushCell(client);
    return forward->Execute(nullptr) == SP_ERROR_NONE ? PathForwardResult::Forwarded : PathForwardResult::Error;
}

PathForwardResult RunLegacyPathForward(IForward *forward, int client, void *pathFollower)
{
    if (!forward || client <= 0 || !pathFollower)
        return PathForwardResult::Invalid;

    forward->PushCell(client);
    forward->PushCell(static_cast<cell_t>(reinterpret_cast<std::uintptr_t>(pathFollower)));
    return forward->Execute(nullptr) == SP_ERROR_NONE ? PathForwardResult::Forwarded : PathForwardResult::Error;
}

void ClearNativeSegmentReferences(int client)
{
    if (client <= 0 || client > kMaxClients)
        return;

    ClientPathSnapshot &snapshot = g_PathSnapshots[client];
    for (int index = 0; index < snapshot.count; ++index)
        snapshot.segments[index].nativeSegment = nullptr;
}

void RecordPathForward(
    PathFollowerStats &stats,
    IForward *forward,
    int client,
    void *pathFollower,
    IForward *legacyForward = nullptr)
{
    ++stats.matched;
    bool hasSnapshotListeners = forward && forward->GetFunctionCount() > 0;
    bool hasLegacyListeners = legacyForward && legacyForward->GetFunctionCount() > 0;

    PathForwardResult result = PathForwardResult::Forwarded;
    if (hasSnapshotListeners || !hasLegacyListeners)
    {
        if (!CapturePathSnapshot(client, pathFollower))
            ++stats.invalid;

        g_ActivePathClient = client;
        g_ActivePathFollower = pathFollower;
        result = RunPathForward(forward, client);
        g_ActivePathFollower = nullptr;
        g_ActivePathClient = -1;
        ClearNativeSegmentReferences(client);
    }

    if (hasLegacyListeners && result == PathForwardResult::Forwarded)
    {
        PathForwardResult legacyResult = RunLegacyPathForward(legacyForward, client, pathFollower);
        if (legacyResult == PathForwardResult::Invalid)
        {
            ++stats.invalid;
            return;
        }
        result = legacyResult;
    }

    if (result == PathForwardResult::Invalid || result == PathForwardResult::Error)
    {
        ++stats.errors;
        return;
    }

    ++stats.forwarded;
    stats.lastClient = client;
    stats.lastTick = gpGlobals ? gpGlobals->tickcount : -1;
}

void SetDetourEnabled(CDetour *detour, bool enabled, bool &current)
{
    if (!detour || enabled == current)
        return;

    if (enabled)
        detour->EnableDetour();
    else
        detour->DisableDetour();
    current = enabled;
}

int CountConnectedHumans()
{
    if (!playerhelpers || !gpGlobals)
        return 0;

    int maxClients = std::min(gpGlobals->maxClients, kMaxClients);
    int humans = 0;
    for (int client = 1; client <= maxClients; ++client)
    {
        IGamePlayer *player = playerhelpers->GetGamePlayer(client);
        if (player && player->IsConnected() && !player->IsFakeClient())
            ++humans;
    }
    return humans;
}

const char *GetCurrentMapName()
{
    if (!gpGlobals || gpGlobals->mapname == NULL_STRING)
        return "";
    const char *name = STRING(gpGlobals->mapname);
    return name ? name : "";
}

void RecordServerDetailsSent()
{
    g_LastServerDetailsTime = gpGlobals ? static_cast<double>(gpGlobals->realtime) : -1.0;
    g_LastServerDetailsHumanCount = CountConnectedHumans();
    g_LastServerDetailsMap = GetCurrentMapName();
    g_ServerDetailsDirty = false;
    g_ServerDetailsForceNext = false;
}

void FlushPendingServerDetails()
{
    if (!g_ServerDetailsDirty || !g_LastSteam3ServerPtr || !g_SendUpdatedServerDetailsAddr ||
        g_FlushingServerDetails)
    {
        return;
    }

    g_ServerDetailsDirty = false;
    g_FlushingServerDetails = true;
    CallSendUpdatedServerDetails(g_LastSteam3ServerPtr);
    g_FlushingServerDetails = false;
    ++g_Stats.serverDetailsFlushed;
}

bool IsConfirmedFakeClient(edict_t *edict)
{
    if (!edict || !gpGlobals || !playerhelpers || !engine)
        return false;

    int clientIndex = gamehelpers->IndexOfEdict(edict);
    if (clientIndex < 1 || clientIndex > gpGlobals->maxClients || clientIndex > kMaxClients)
        return false;

    IGamePlayer *player = playerhelpers->GetGamePlayer(clientIndex);
    if (!player || !player->IsFakeClient() || player->IsSourceTV() || player->IsReplay())
        return false;

    return engine->GetPlayerNetInfo(clientIndex) == nullptr;
}

class AnneClientListener final : public IClientListener
{
public:
    void OnClientConnected(int client) override
    {
        if (!playerhelpers || client < 1 || client > kMaxClients)
            return;
        IGamePlayer *player = playerhelpers->GetGamePlayer(client);
        if (player && !player->IsFakeClient())
            g_ServerDetailsForceNext = true;
    }

    void OnClientDisconnected(int client) override
    {
        if (client >= 1 && client <= kMaxClients)
            g_PathSnapshots[client] = {};

        if (!playerhelpers || client < 1 || client > kMaxClients)
            return;
        IGamePlayer *player = playerhelpers->GetGamePlayer(client);
        if (player && !player->IsFakeClient())
            g_ServerDetailsForceNext = true;
    }
};

AnneClientListener g_ClientListener;

void OnGameFrame(bool /*simulating*/)
{
    if (g_IsReachablePendingEnable)
    {
        g_IsReachablePendingEnable = false;
        if (g_CvarIsReachableFix.GetBool() && g_IsReachableDetour)
            SetDetourEnabled(g_IsReachableDetour, true, g_IsReachableDetourEnabled);
    }

    if (g_ServerDetailsDirty && g_LastSteam3ServerPtr && g_SendUpdatedServerDetailsAddr)
    {
        double now = gpGlobals ? static_cast<double>(gpGlobals->realtime) : -1.0;
        bool timeElapsed = g_LastServerDetailsTime < 0.0 || now < g_LastServerDetailsTime ||
                           (now - g_LastServerDetailsTime) >= kServerDetailsThrottleSeconds;
        bool humanChanged = CountConnectedHumans() != g_LastServerDetailsHumanCount;
        bool mapChanged = g_LastServerDetailsMap != GetCurrentMapName();
        if (g_ServerDetailsForceNext || timeElapsed || humanChanged || mapChanged)
            FlushPendingServerDetails();
    }
}

void ResetPerMapState()
{
    g_MapRanPostClientActive = false;
    g_ClientActiveDepth = 0;
    g_SkipPostClientActivePending = false;
    g_PostClientActiveLoadTypeOverridden = false;
    g_ActivePathClient = -1;
    g_ActivePathFollower = nullptr;
    g_ServerDetailsForceNext = true;
    g_BotCache.fill(BotCacheEntry{});
    g_PathSnapshots.fill(ClientPathSnapshot{});
    g_LookAheadTraceTick.fill(-1);
    g_LookAheadTraceUsed.fill(0);
}

void OnLevelShutdown()
{
    ResetPerMapState();
    RETURN_META(MRES_IGNORED);
}

bool OnLevelInit(char const *, char const *, char const *, char const *, bool, bool)
{
    ResetPerMapState();
    RETURN_META_VALUE(MRES_IGNORED, true);
}

void OnIsReachableFixChanged(IConVar *, const char *, float)
{
    if (!g_IsReachableDetour)
        return;

    if (g_CvarIsReachableFix.GetBool())
    {
        // Delay C++ re-enable by one frame so IsReachable_Detour.sp can synchronously
        // remove its DHooks detour first, preventing overlapping trampoline patches.
        if (!g_IsReachableDetourEnabled)
            g_IsReachablePendingEnable = true;
    }
    else
    {
        g_IsReachablePendingEnable = false;
        SetDetourEnabled(g_IsReachableDetour, false, g_IsReachableDetourEnabled);
    }
}

void OnThrottleServerDetailsChanged(IConVar *, const char *, float)
{
    if (!g_SendUpdatedServerDetailsDetour)
        return;

    if (g_CvarThrottleServerDetails.GetBool())
    {
        g_ServerDetailsForceNext = true;
        SetDetourEnabled(g_SendUpdatedServerDetailsDetour, true, g_SendUpdatedServerDetailsDetourEnabled);
    }
    else
    {
        FlushPendingServerDetails();
        g_ServerDetailsDirty = false;
        SetDetourEnabled(g_SendUpdatedServerDetailsDetour, false, g_SendUpdatedServerDetailsDetourEnabled);
    }
}

void OnSkipBotPostClientActiveChanged(IConVar *, const char *, float)
{
    if (!g_ClientActiveDetour || !g_EndRestoreDetour)
        return;

    bool enabled = g_CvarSkipBotPostClientActive.GetBool();
    SetDetourEnabled(g_ClientActiveDetour, enabled, g_ClientActiveDetourEnabled);
    SetDetourEnabled(g_EndRestoreDetour, enabled, g_EndRestoreDetourEnabled);
}

class AnnePathTraceFilter final : public CTraceFilter
{
public:
    AnnePathTraceFilter(int ignoreClient, bool checkBreakableAndNodraw)
        : ignoreClient_(ignoreClient), checkBreakableAndNodraw_(checkBreakableAndNodraw) {}

    bool ShouldHitEntity(IHandleEntity *handle, int) override
    {
        if (!handle)
            return true;

        if (g_StaticPropMgr && g_StaticPropMgr->IsStaticProp(handle))
            return true;

        IServerUnknown *unknown = static_cast<IServerUnknown *>(handle);
        CBaseEntity *entity = unknown ? unknown->GetBaseEntity() : nullptr;
        if (!entity)
            return true;

        int index = GetEntityIndex(entity);
        if (index == 0)
            return true;
        if (index < 0 || !gpGlobals || index >= gpGlobals->maxEntities)
            return false;
        if (index == ignoreClient_ || (index >= 1 && index <= gpGlobals->maxClients))
            return false;

        const char *classname = gamehelpers->GetEntityClassname(entity);
        if (!classname || !classname[0])
            return false;

        char first = static_cast<char>(std::tolower(static_cast<unsigned char>(classname[0])));
        if (first == 'i' && CaseInsensitiveEquals(classname, "infected"))
            return false;
        if (first == 'w' && CaseInsensitiveEquals(classname, "witch"))
            return false;
        if (first == 't' && CaseInsensitiveStartsWith(classname, "trigger_"))
            return false;
        if (first == 'p' && CaseInsensitiveEquals(classname, "player_infected_clip"))
            return false;
        if (first == 'f')
        {
            if (CaseInsensitiveEquals(classname, "func_illusionary") ||
                CaseInsensitiveEquals(classname, "func_playerclip") ||
                CaseInsensitiveEquals(classname, "func_playerinfected_clip"))
            {
                return false;
            }
            if (checkBreakableAndNodraw_ && CaseInsensitiveEquals(classname, "func_breakable"))
            {
                ICollideable *collideable = unknown->GetCollideable();
                if (collideable && collideable->GetSolid() == SOLID_BSP)
                    return false;
            }
        }

        if (checkBreakableAndNodraw_ && g_EffectsOffset >= 0)
        {
            int effects = ReadField<int>(entity, g_EffectsOffset);
            if ((effects & kEfNodraw) != 0)
                return false;
        }
        return true;
    }

private:
    int ignoreClient_;
    bool checkBreakableAndNodraw_;
};

float Distance2D(const float a[3], const float b[3])
{
    float dx = a[0] - b[0];
    float dy = a[1] - b[1];
    return std::sqrt(dx * dx + dy * dy);
}

float NormalizeVec3(float v[3])
{
    float len = std::sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
    if (len > 0.0f)
    {
        float inv = 1.0f / len;
        v[0] *= inv;
        v[1] *= inv;
        v[2] *= inv;
    }
    return len;
}

float VectorAngle2D(const float first[3], const float second[3])
{
    float a[3] = {first[0], first[1], 0.0f};
    float b[3] = {second[0], second[1], 0.0f};
    if (NormalizeVec3(a) <= 0.0f || NormalizeVec3(b) <= 0.0f)
        return 0.0f;

    float dot = a[0] * b[0] + a[1] * b[1];
    if (dot > 1.0f)
        dot = 1.0f;
    else if (dot < -1.0f)
        dot = -1.0f;
    return static_cast<float>(std::acos(static_cast<double>(dot)) * (180.0 / kPi));
}

bool GetClientOriginAndEntity(int client, bool requireAlive, Vector &origin, CBaseEntity *&entity, IPlayerInfo *&playerInfo)
{
    entity = nullptr;
    playerInfo = nullptr;
    if (!gpGlobals || !playerhelpers || client < 1 || client > kMaxClients || client > gpGlobals->maxClients)
        return false;

    IGamePlayer *player = playerhelpers->GetGamePlayer(client);
    if (!player || !player->IsInGame())
        return false;

    playerInfo = player->GetPlayerInfo();
    if (!playerInfo)
        return false;
    if (requireAlive && playerInfo->IsDead())
        return false;

    edict_t *edict = player->GetEdict();
    if (!edict || edict->IsFree())
        return false;
    IServerUnknown *unknown = edict->GetUnknown();
    entity = unknown ? unknown->GetBaseEntity() : nullptr;
    if (!entity)
        return false;

    origin = playerInfo->GetAbsOrigin();
    return true;
}

QAngle GetClientEyeAnglesNative(CBaseEntity *entity, IPlayerInfo *playerInfo)
{
    if (entity && g_EyeAnglesVtableIndex >= 0)
    {
        const QAngle *angles = CallVirtual<const QAngle *>(entity, g_EyeAnglesVtableIndex);
        if (angles)
            return *angles;
    }
    return playerInfo ? playerInfo->GetAbsAngles() : QAngle(0.0f, 0.0f, 0.0f);
}

bool TraceLookAheadClear(int client, const Vector &start, const float rawGoal[3])
{
    if (!g_EngineTrace || !gpGlobals)
        return false;

    int tick = gpGlobals->tickcount;
    if (g_LookAheadTraceTick[client] != tick)
    {
        g_LookAheadTraceTick[client] = tick;
        g_LookAheadTraceUsed[client] = 0;
    }
    if (g_LookAheadTraceUsed[client] >= kPathSnapshotTraceBudgetPerClient)
        return false;

    ++g_LookAheadTraceUsed[client];

    Vector end(rawGoal[0], rawGoal[1], rawGoal[2] + kPathSnapshotCenterHeight);
    Ray_t ray;
    ray.Init(start, end, Vector(-16.0f, -16.0f, -16.0f), Vector(16.0f, 16.0f, 16.0f));

    AnnePathTraceFilter filter(client, false);
    trace_t trace;
    g_EngineTrace->TraceRay(ray, MASK_PLAYERSOLID, &filter, &trace);
    return !trace.DidHit();
}

int FindForwardStartIndex(const ClientPathSnapshot &snapshot, const float position[3], int currentIndex, int end)
{
    int index = currentIndex;
    while (index + 1 < end)
    {
        const PathSegmentSnapshot &current = snapshot.segments[index];
        const PathSegmentSnapshot &next = snapshot.segments[index + 1];

        float pathX = next.goal[0] - current.goal[0];
        float pathY = next.goal[1] - current.goal[1];
        float toClientX = position[0] - current.goal[0];
        float toClientY = position[1] - current.goal[1];
        float lengthSquared = pathX * pathX + pathY * pathY;
        if (lengthSquared <= 0.01f || (pathX * toClientX + pathY * toClientY) / lengthSquared >= 0.5f)
        {
            ++index;
            continue;
        }
        break;
    }
    return index;
}

bool ComputeLookAheadGoalNative(int client, float maxDistance, float lateralOffset, float outGoal[3], int maxDepth)
{
    ++g_Stats.lookAheadCalls;
    if (maxDistance <= 0.0f || !g_EngineTrace || !gpGlobals)
        return false;

    Vector origin;
    CBaseEntity *entity = nullptr;
    IPlayerInfo *playerInfo = nullptr;
    if (!GetClientOriginAndEntity(client, false, origin, entity, playerInfo))
        return false;

    const ClientPathSnapshot &snapshot = g_PathSnapshots[client];
    if (snapshot.count <= 0 || snapshot.currentIndex < 0 || snapshot.currentIndex >= snapshot.count)
        return false;
    if (snapshot.updateTick < 0 || gpGlobals->tickcount < snapshot.updateTick)
        return false;

    float age = static_cast<float>(gpGlobals->tickcount - snapshot.updateTick) * gpGlobals->interval_per_tick;
    if (age < 0.0f || age > kPathSnapshotStaleTime)
        return false;

    int end = snapshot.count;
    if (maxDepth > 0 && snapshot.currentIndex + maxDepth < end)
        end = snapshot.currentIndex + maxDepth;

    float position[3] = {origin.x, origin.y, origin.z};
    int startIndex = FindForwardStartIndex(snapshot, position, snapshot.currentIndex, end);
    if (startIndex < 0 || startIndex >= snapshot.count ||
        snapshot.segments[startIndex].segmentType != kPathSegmentOnGround)
    {
        return false;
    }

    int candidates[16];
    int candidateCount = 0;
    for (int i = startIndex; i < end && candidateCount < 16; ++i)
    {
        const PathSegmentSnapshot &seg = snapshot.segments[i];
        if (seg.segmentType != kPathSegmentOnGround ||
            (seg.goal[2] - position[2]) > kPathSnapshotMaxJumpHeight)
        {
            break;
        }

        float dist = Distance2D(position, seg.goal);
        if (dist > maxDistance && candidateCount > 0)
            break;
        candidates[candidateCount++] = i;
        if (dist >= maxDistance)
            break;
    }
    if (candidateCount < 1)
        return false;

    Vector start(origin.x, origin.y, origin.z + kPathSnapshotCenterHeight);
    int selected = -1;
    for (int i = candidateCount - 1; i >= 0; --i)
    {
        const PathSegmentSnapshot &seg = snapshot.segments[candidates[i]];
        if (TraceLookAheadClear(client, start, seg.goal))
        {
            selected = candidates[i];
            break;
        }
    }
    if (selected < 0)
        return false;

    const PathSegmentSnapshot &selectedSeg = snapshot.segments[selected];
    outGoal[0] = selectedSeg.goal[0];
    outGoal[1] = selectedSeg.goal[1];
    outGoal[2] = selectedSeg.goal[2];

    if (std::fabs(lateralOffset) > 0.01f)
    {
        float dir[3] = {selectedSeg.forward[0], selectedSeg.forward[1], 0.0f};
        if (std::sqrt(dir[0] * dir[0] + dir[1] * dir[1]) < 0.01f && selected > snapshot.currentIndex)
        {
            const PathSegmentSnapshot &prev = snapshot.segments[selected - 1];
            dir[0] = outGoal[0] - prev.goal[0];
            dir[1] = outGoal[1] - prev.goal[1];
            dir[2] = 0.0f;
        }
        if (NormalizeVec3(dir) > 0.0f)
        {
            float offsetGoal[3] = {
                outGoal[0] + (-dir[1]) * lateralOffset,
                outGoal[1] + dir[0] * lateralOffset,
                outGoal[2],
            };
            if (TraceLookAheadClear(client, start, offsetGoal))
            {
                outGoal[0] = offsetGoal[0];
                outGoal[1] = offsetGoal[1];
                outGoal[2] = offsetGoal[2];
            }
        }
    }

    ++g_Stats.lookAheadHits;
    return true;
}

float GetJumpAirTimeNative(float jumpHeight)
{
    if (!g_SvGravityCvar && g_pCVar)
        g_SvGravityCvar = g_pCVar->FindVar("sv_gravity");

    float gravity = g_SvGravityCvar ? g_SvGravityCvar->GetFloat() : kDefaultGravity;
    if (gravity <= 0.0f)
        gravity = kDefaultGravity;
    if (jumpHeight <= 0.0f)
        jumpHeight = kDefaultJumpHeight;

    return std::sqrt((2.0f * jumpHeight) / gravity) * 2.0f;
}

bool TryFindGroundNative(
    AnnePathTraceFilter &filter,
    float sampleX,
    float sampleY,
    float referenceGroundZ,
    bool hasPreviousGround,
    float maxLocalDrop,
    float &groundZ)
{
    float startZ = referenceGroundZ + (hasPreviousGround
        ? (kJumpRouteMaxLocalStepUp + kJumpRouteGroundTraceMargin)
        : kJumpRouteGroundTraceMargin);
    float endZ = referenceGroundZ - maxLocalDrop;

    Ray_t ray;
    ray.Init(Vector(sampleX, sampleY, startZ), Vector(sampleX, sampleY, endZ));

    trace_t trace;
    g_EngineTrace->TraceRay(ray, MASK_PLAYERSOLID, &filter, &trace);
    if (!trace.DidHit() || trace.startsolid)
        return false;
    if (trace.plane.normal.z < kJumpRouteMinGroundNormalZ)
        return false;

    groundZ = trace.endpos.z;
    return true;
}

bool HasPotentialGapNative(
    AnnePathTraceFilter &filter,
    const Vector &start,
    const Vector &end,
    float maxLocalDrop)
{
    if (maxLocalDrop <= 0.0f)
        return true;

    float dir[3] = {end.x - start.x, end.y - start.y, 0.0f};
    float routeDistance = NormalizeVec3(dir);
    if (!std::isfinite(routeDistance) || routeDistance <= 0.0f)
        return false;

    // Bound the per-call trace budget: a bogus velocity/airTime from a plugin must not
    // turn one native call into thousands of TraceRay calls.
    constexpr int kMaxJumpRouteGroundSamples = 64;
    int sampleCount = static_cast<int>(std::ceil(routeDistance / kJumpRouteGroundSampleStep));
    if (sampleCount < 1)
        sampleCount = 1;
    if (sampleCount > kMaxJumpRouteGroundSamples)
        sampleCount = kMaxJumpRouteGroundSamples;

    float previousGroundZ = start.z;
    bool hasPreviousGround = false;
    for (int sampleIndex = 0; sampleIndex <= sampleCount; ++sampleIndex)
    {
        float fraction = static_cast<float>(sampleIndex) / static_cast<float>(sampleCount);
        float sampleX = start.x + dir[0] * routeDistance * fraction;
        float sampleY = start.y + dir[1] * routeDistance * fraction;

        float referenceGroundZ = hasPreviousGround ? previousGroundZ : start.z;
        float currentGroundZ = 0.0f;
        if (!TryFindGroundNative(
                filter,
                sampleX,
                sampleY,
                referenceGroundZ,
                hasPreviousGround,
                maxLocalDrop,
                currentGroundZ))
        {
            return true;
        }

        if (hasPreviousGround)
        {
            float deltaZ = currentGroundZ - previousGroundZ;
            if (deltaZ > (kJumpRouteMaxLocalStepUp + 1.0f) || deltaZ < (-maxLocalDrop - 1.0f))
                return true;
        }

        previousGroundZ = currentGroundZ;
        hasPreviousGround = true;
    }

    return false;
}

bool ComputeIsJumpRouteSafeNative(
    int client,
    const float velocity[3],
    float airTime,
    float maxLocalDrop,
    bool visible,
    float noVisionMaxAngle)
{
    ++g_Stats.jumpRouteCalls;
    if (!g_EngineTrace)
    {
        ++g_Stats.jumpRouteRejected;
        return false;
    }

    Vector start;
    CBaseEntity *entity = nullptr;
    IPlayerInfo *playerInfo = nullptr;
    if (!GetClientOriginAndEntity(client, true, start, entity, playerInfo))
    {
        ++g_Stats.jumpRouteRejected;
        return false;
    }

    if (airTime <= 0.0f)
        airTime = GetJumpAirTimeNative(maxLocalDrop);

    if (!visible && noVisionMaxAngle > 0.0f)
    {
        QAngle eyeAngles = GetClientEyeAnglesNative(entity, playerInfo);
        double pitchRad = static_cast<double>(eyeAngles.x) * (kPi / 180.0);
        double yawRad = static_cast<double>(eyeAngles.y) * (kPi / 180.0);
        double cp = std::cos(pitchRad);
        float eyeDir[3] = {
            static_cast<float>(cp * std::cos(yawRad)),
            static_cast<float>(cp * std::sin(yawRad)),
            static_cast<float>(-std::sin(pitchRad)),
        };
        if (VectorAngle2D(eyeDir, velocity) > noVisionMaxAngle)
        {
            ++g_Stats.jumpRouteRejected;
            return false;
        }
    }

    Vector routeEnd(start.x + velocity[0] * airTime, start.y + velocity[1] * airTime, start.z);
    Vector centerStart(start.x, start.y, start.z + kPathSnapshotCenterHeight);
    Vector centerEnd(routeEnd.x, routeEnd.y, routeEnd.z + kPathSnapshotCenterHeight);

    AnnePathTraceFilter filter(client, true);
    Ray_t hullRay;
    hullRay.Init(centerStart, centerEnd, Vector(-16.0f, -16.0f, -16.0f), Vector(16.0f, 16.0f, 16.0f));

    trace_t hullTrace;
    g_EngineTrace->TraceRay(hullRay, MASK_PLAYERSOLID, &filter, &hullTrace);

    bool blocked = hullTrace.startsolid;
    if (!blocked && hullTrace.DidHit())
    {
        float hitNormal[3] = {hullTrace.plane.normal.x, hullTrace.plane.normal.y, hullTrace.plane.normal.z};
        float dir[3] = {velocity[0], velocity[1], 0.0f};
        NormalizeVec3(hitNormal);
        NormalizeVec3(dir);
        blocked = VectorAngle2D(hitNormal, dir) > kJumpRouteWallBlockAngleDeg;
    }
    if (blocked)
    {
        ++g_Stats.jumpRouteRejected;
        return false;
    }

    bool safe = !HasPotentialGapNative(filter, start, routeEnd, maxLocalDrop);
    if (safe)
        ++g_Stats.jumpRouteSafe;
    else
        ++g_Stats.jumpRouteRejected;
    return safe;
}
} // namespace

DETOUR_DECL_MEMBER1(Anne_ShouldUpdate, bool, void *, bot)
{
    ++g_Stats.shouldUpdateCalls;
    if (!g_SchedulerEnabled || !bot || !gpGlobals)
    {
        ++g_Stats.shouldUpdatePassthrough;
        return DETOUR_MEMBER_CALL(Anne_ShouldUpdate)(bot);
    }

    BotCacheEntry &entry = CacheBot(bot);
    if (entry.bot != bot || entry.zombieClass < 0 || entry.zombieClass >= kNpcClassCount)
    {
        ++g_Stats.shouldUpdatePassthrough;
        return DETOUR_MEMBER_CALL(Anne_ShouldUpdate)(bot);
    }

    int currentTick = gpGlobals->tickcount;
    int lastTick = ReadField<int>(bot, kLastUpdateTickOffset);
    int updateTicks = g_UpdateTicks[entry.zombieClass];
    if (currentTick < lastTick + updateTicks)
    {
        ++g_Stats.shouldUpdateThrottled;
        return false;
    }

    WriteField<bool>(bot, kScheduledOffset, true);
    if (updateTicks < g_GlobalUpdateTicks)
        WriteField<int>(bot, kLastUpdateTickOffset, lastTick + updateTicks - g_GlobalUpdateTicks);

    ++g_Stats.shouldUpdateEligible;
    return DETOUR_MEMBER_CALL(Anne_ShouldUpdate)(bot);
}

DETOUR_DECL_MEMBER1(Anne_Register, int, void *, bot)
{
    int result = DETOUR_MEMBER_CALL(Anne_Register)(bot);
    ++g_Stats.registerCalls;
    RegisterBot(result, bot);
    return result;
}

DETOUR_DECL_MEMBER1(Anne_Unregister, void, void *, bot)
{
    int id = GetBotId(bot);
    DETOUR_MEMBER_CALL(Anne_Unregister)(bot);
    ++g_Stats.unregisterCalls;
    ClearBot(id, bot);
}

DETOUR_DECL_MEMBER1(Anne_PathFollowerUpdate, void, void *, bot)
{
    ++g_Stats.pathFollowerCalls;
    if (g_PathBrokerEnabled && bot)
    {
        BotCacheEntry &entry = CacheBot(bot);
        switch (entry.zombieClass)
        {
            case kTankClass:
                if ((g_PathConsumers & kPathConsumerTank) != 0)
                    RecordPathForward(g_Stats.tank, g_TankPathForward, entry.entity, this, g_LegacyTankPathForward);
                break;
            case kChargerClass:
                if ((g_PathConsumers & kPathConsumerCharger) != 0)
                    RecordPathForward(g_Stats.charger, g_ChargerPathForward, entry.entity, this, g_LegacyChargerPathForward);
                break;
            case kBoomerClass:
                if ((g_PathConsumers & kPathConsumerBoomer) != 0)
                    RecordPathForward(g_Stats.boomer, g_BoomerPathForward, entry.entity, this);
                break;
            case kSpitterClass:
                if ((g_PathConsumers & kPathConsumerSpitter) != 0)
                    RecordPathForward(g_Stats.spitter, g_SpitterPathForward, entry.entity, this);
                break;
            case kSmokerClass:
                if ((g_PathConsumers & kPathConsumerSmoker) != 0)
                    RecordPathForward(g_Stats.smoker, g_SmokerPathForward, entry.entity, this);
                break;
            case kHunterClass:
                if ((g_PathConsumers & kPathConsumerHunter) != 0)
                    RecordPathForward(g_Stats.hunter, g_HunterPathForward, entry.entity, this);
                break;
            case kJockeyClass:
                if ((g_PathConsumers & kPathConsumerJockey) != 0)
                    RecordPathForward(g_Stats.jockey, g_JockeyPathForward, entry.entity, this);
                break;
            default:
                break;
        }
    }

    DETOUR_MEMBER_CALL(Anne_PathFollowerUpdate)(bot);
}

DETOUR_DECL_MEMBER1(Anne_SurvivorBotIsReachable, bool, CBaseEntity *, entity)
{
    ++g_Stats.isReachableCalls;
    if (g_CvarIsReachableFix.GetBool() && !entity)
    {
        ++g_Stats.isReachableNullBlocked;
        return false;
    }

    return DETOUR_MEMBER_CALL(Anne_SurvivorBotIsReachable)(entity);
}

DETOUR_DECL_MEMBER0(Anne_SendUpdatedServerDetails, void)
{
    g_LastSteam3ServerPtr = this;

    if (g_FlushingServerDetails)
    {
        DETOUR_MEMBER_CALL(Anne_SendUpdatedServerDetails)();
        RecordServerDetailsSent();
        return;
    }

    ++g_Stats.serverDetailsCalls;
    if (!g_CvarThrottleServerDetails.GetBool())
    {
        ++g_Stats.serverDetailsPassed;
        DETOUR_MEMBER_CALL(Anne_SendUpdatedServerDetails)();
        RecordServerDetailsSent();
        return;
    }

    double now = gpGlobals ? static_cast<double>(gpGlobals->realtime) : -1.0;
    int humans = CountConnectedHumans();
    const char *mapName = GetCurrentMapName();
    bool timeElapsed = g_LastServerDetailsTime < 0.0 || now < g_LastServerDetailsTime ||
                       (now - g_LastServerDetailsTime) >= kServerDetailsThrottleSeconds;
    bool stateChanged = g_ServerDetailsForceNext ||
                        humans != g_LastServerDetailsHumanCount ||
                        g_LastServerDetailsMap != mapName;

    if (timeElapsed || stateChanged)
    {
        ++g_Stats.serverDetailsPassed;
        DETOUR_MEMBER_CALL(Anne_SendUpdatedServerDetails)();
        RecordServerDetailsSent();
        return;
    }

    g_ServerDetailsDirty = true;
    ++g_Stats.serverDetailsThrottled;
}

DETOUR_DECL_STATIC0(Anne_EndRestoreEntities, void)
{
    DETOUR_STATIC_CALL(Anne_EndRestoreEntities)();

    if (g_SkipPostClientActivePending && gpGlobals && gpGlobals->eLoadType != MapLoad_LoadGame)
    {
        gpGlobals->eLoadType = MapLoad_LoadGame;
        g_PostClientActiveLoadTypeOverridden = true;
        ++g_Stats.botPostClientActiveSkipped;
    }
}

DETOUR_DECL_MEMBER2(Anne_ServerGameClientsClientActive, void, edict_t *, edict, bool, loadGame)
{
    ++g_Stats.clientActiveCalls;
    ++g_ClientActiveDepth;

    MapLoadType_t savedLoadType = gpGlobals ? gpGlobals->eLoadType : MapLoad_NewGame;
    bool armedSkip = false;
    if (g_CvarSkipBotPostClientActive.GetBool() &&
        g_EndRestoreDetourEnabled &&
        g_ClientActiveDepth == 1 &&
        !loadGame &&
        gpGlobals &&
        gpGlobals->eLoadType != MapLoad_LoadGame &&
        g_MapRanPostClientActive &&
        IsConfirmedFakeClient(edict))
    {
        armedSkip = true;
        g_SkipPostClientActivePending = true;
        g_PostClientActiveLoadTypeOverridden = false;
    }

    struct ClientActiveGuard
    {
        MapLoadType_t saved;
        bool armed;
        ~ClientActiveGuard()
        {
            if (armed)
            {
                if (g_PostClientActiveLoadTypeOverridden && gpGlobals)
                    gpGlobals->eLoadType = saved;
                g_PostClientActiveLoadTypeOverridden = false;
                g_SkipPostClientActivePending = false;
            }
            --g_ClientActiveDepth;
        }
    } guard{savedLoadType, armedSkip};

    DETOUR_MEMBER_CALL(Anne_ServerGameClientsClientActive)(edict, loadGame);

    if (!armedSkip && !loadGame && gpGlobals && gpGlobals->eLoadType != MapLoad_LoadGame)
        g_MapRanPostClientActive = true;
}

namespace
{
int CountCachedBots(bool classifiedOnly)
{
    int count = 0;
    for (const BotCacheEntry &entry : g_BotCache)
    {
        if (entry.bot && (!classifiedOnly || entry.zombieClass >= 0))
            ++count;
    }
    return count;
}

double GetLastAgeSeconds(const PathFollowerStats &stats)
{
    if (!gpGlobals || stats.lastTick < 0 || gpGlobals->tickcount < stats.lastTick)
        return -1.0;
    return static_cast<double>(gpGlobals->tickcount - stats.lastTick) * gpGlobals->interval_per_tick;
}

unsigned int CountPathListeners(IForward *forward, IForward *legacyForward = nullptr)
{
    unsigned int listeners = forward ? forward->GetFunctionCount() : 0;
    if (legacyForward)
        listeners += legacyForward->GetFunctionCount();
    return listeners;
}

const char *GetPathState(bool requested, unsigned int listeners, const PathFollowerStats &stats)
{
    if (!requested)
        return "not-requested";
    if (!g_PathBrokerEnabled)
        return "broker-off";
    if (listeners == 0)
        return "no-listener";
    if (stats.errors > 0 && stats.forwarded == 0)
        return "forward-error";
    if (stats.forwarded == 0)
        return "waiting";

    double age = GetLastAgeSeconds(stats);
    return age >= 0.0 && age <= 10.0 ? "active" : "idle";
}

void PrintPathStatus(
    const char *name,
    int consumer,
    IForward *forward,
    const PathFollowerStats &stats,
    IForward *legacyForward = nullptr)
{
    bool requested = (g_PathConsumers & consumer) != 0;
    unsigned int listeners = CountPathListeners(forward, legacyForward);
    double age = GetLastAgeSeconds(stats);
    if (age < 0.0)
    {
        g_SMAPI->ConPrintf(
            "[Anne NextBot] %s requested=%s listeners=%u matched=%llu forwarded=%llu invalid=%llu errors=%llu last=never state=%s\n",
            name,
            requested ? "yes" : "no",
            listeners,
            static_cast<unsigned long long>(stats.matched),
            static_cast<unsigned long long>(stats.forwarded),
            static_cast<unsigned long long>(stats.invalid),
            static_cast<unsigned long long>(stats.errors),
            GetPathState(requested, listeners, stats));
        return;
    }

    g_SMAPI->ConPrintf(
        "[Anne NextBot] %s requested=%s listeners=%u matched=%llu forwarded=%llu invalid=%llu errors=%llu lastClient=%d lastAge=%.2fs state=%s\n",
        name,
        requested ? "yes" : "no",
        listeners,
        static_cast<unsigned long long>(stats.matched),
        static_cast<unsigned long long>(stats.forwarded),
        static_cast<unsigned long long>(stats.invalid),
        static_cast<unsigned long long>(stats.errors),
        stats.lastClient,
        age,
        GetPathState(requested, listeners, stats));
}

void Command_NextBotStatus(const CCommand &)
{
    g_SMAPI->ConPrintf(
        "[Anne NextBot] version=%s scheduler=%s pathBroker=%s consumers=0x%x cached=%d classified=%d tick=%d\n",
        SMEXT_CONF_VERSION,
        g_SchedulerEnabled ? "on" : "off",
        g_PathBrokerEnabled ? "on" : "off",
        g_PathConsumers,
        CountCachedBots(false),
        CountCachedBots(true),
        gpGlobals ? gpGlobals->tickcount : -1);
    g_SMAPI->ConPrintf(
        "[Anne NextBot] scheduler calls=%llu eligible=%llu throttled=%llu passthrough=%llu register=%llu unregister=%llu ticks(global=%d charger=%d tank=%d)\n",
        static_cast<unsigned long long>(g_Stats.shouldUpdateCalls),
        static_cast<unsigned long long>(g_Stats.shouldUpdateEligible),
        static_cast<unsigned long long>(g_Stats.shouldUpdateThrottled),
        static_cast<unsigned long long>(g_Stats.shouldUpdatePassthrough),
        static_cast<unsigned long long>(g_Stats.registerCalls),
        static_cast<unsigned long long>(g_Stats.unregisterCalls),
        g_GlobalUpdateTicks,
        g_UpdateTicks[kChargerClass],
        g_UpdateTicks[kTankClass]);
    g_SMAPI->ConPrintf(
        "[Anne NextBot] pathFollower detourCalls=%llu\n",
        static_cast<unsigned long long>(g_Stats.pathFollowerCalls));
    PrintPathStatus("ai_tank", kPathConsumerTank, g_TankPathForward, g_Stats.tank, g_LegacyTankPathForward);
    PrintPathStatus("ai_charger", kPathConsumerCharger, g_ChargerPathForward, g_Stats.charger, g_LegacyChargerPathForward);
    PrintPathStatus("ai_boomer", kPathConsumerBoomer, g_BoomerPathForward, g_Stats.boomer);
    PrintPathStatus("ai_spitter", kPathConsumerSpitter, g_SpitterPathForward, g_Stats.spitter);
    PrintPathStatus("ai_smoker", kPathConsumerSmoker, g_SmokerPathForward, g_Stats.smoker);
    PrintPathStatus("ai_hunter", kPathConsumerHunter, g_HunterPathForward, g_Stats.hunter);
    PrintPathStatus("ai_jockey", kPathConsumerJockey, g_JockeyPathForward, g_Stats.jockey);

    g_SMAPI->ConPrintf(
        "[Anne NextBot] isReachableFix available=%s enabled=%s active=%s calls=%llu nullBlocked=%llu\n",
        g_IsReachableDetour ? "yes" : "no",
        g_CvarIsReachableFix.GetBool() ? "on" : "off",
        (g_IsReachableDetourEnabled && g_CvarIsReachableFix.GetBool()) ? "yes" : "no",
        static_cast<unsigned long long>(g_Stats.isReachableCalls),
        static_cast<unsigned long long>(g_Stats.isReachableNullBlocked));
    g_SMAPI->ConPrintf(
        "[Anne NextBot] serverDetailsThrottle available=%s enabled=%s active=%s dirty=%s calls=%llu passed=%llu throttled=%llu flushed=%llu\n",
        g_SendUpdatedServerDetailsDetour ? "yes" : "no",
        g_CvarThrottleServerDetails.GetBool() ? "on" : "off",
        (g_SendUpdatedServerDetailsDetourEnabled && g_CvarThrottleServerDetails.GetBool()) ? "yes" : "no",
        g_ServerDetailsDirty ? "yes" : "no",
        static_cast<unsigned long long>(g_Stats.serverDetailsCalls),
        static_cast<unsigned long long>(g_Stats.serverDetailsPassed),
        static_cast<unsigned long long>(g_Stats.serverDetailsThrottled),
        static_cast<unsigned long long>(g_Stats.serverDetailsFlushed));
    g_SMAPI->ConPrintf(
        "[Anne NextBot] botPostClientActiveSkip available=%s enabled=%s active=%s mapPrimed=%s calls=%llu skipped=%llu\n",
        (g_ClientActiveDetour && g_EndRestoreDetour) ? "yes" : "no",
        g_CvarSkipBotPostClientActive.GetBool() ? "on" : "off",
        (g_ClientActiveDetourEnabled && g_EndRestoreDetourEnabled && g_CvarSkipBotPostClientActive.GetBool()) ? "yes" : "no",
        g_MapRanPostClientActive ? "yes" : "no",
        static_cast<unsigned long long>(g_Stats.clientActiveCalls),
        static_cast<unsigned long long>(g_Stats.botPostClientActiveSkipped));
    g_SMAPI->ConPrintf(
        "[Anne NextBot] nativePathQueries trace=%s lookAheadCalls=%llu lookAheadHits=%llu jumpRouteCalls=%llu jumpRouteSafe=%llu jumpRouteRejected=%llu\n",
        g_EngineTrace ? "ready" : "missing",
        static_cast<unsigned long long>(g_Stats.lookAheadCalls),
        static_cast<unsigned long long>(g_Stats.lookAheadHits),
        static_cast<unsigned long long>(g_Stats.jumpRouteCalls),
        static_cast<unsigned long long>(g_Stats.jumpRouteSafe),
        static_cast<unsigned long long>(g_Stats.jumpRouteRejected));
}

ConCommand g_NextBotStatusCommand(
    "sm_anne_nextbot_status",
    Command_NextBotStatus,
    "Show Anne NextBot scheduler, path snapshot, path trace, and engine guard status.",
    FCVAR_NONE);

void RefreshDetours()
{
    bool pathNeeded = g_PathConsumers != 0;
    bool cacheNeeded = g_SchedulerEnabled || pathNeeded;

    // Register/UnRegister must already be active before a hot detour starts using the cache.
    if (cacheNeeded)
    {
        SetDetourEnabled(g_RegisterDetour, true, g_RegisterDetourEnabled);
        SetDetourEnabled(g_UnregisterDetour, true, g_UnregisterDetourEnabled);
    }

    SetDetourEnabled(g_ShouldUpdateDetour, g_SchedulerEnabled, g_ShouldUpdateDetourEnabled);
    SetDetourEnabled(g_PathFollowerUpdateDetour, pathNeeded, g_PathFollowerUpdateDetourEnabled);
    g_PathBrokerEnabled = g_PathFollowerUpdateDetourEnabled;

    if (!cacheNeeded)
    {
        SetDetourEnabled(g_UnregisterDetour, false, g_UnregisterDetourEnabled);
        SetDetourEnabled(g_RegisterDetour, false, g_RegisterDetourEnabled);
        g_BotCache.fill(BotCacheEntry{});
    }
}

cell_t Native_IsActive(IPluginContext *, const cell_t *)
{
    return 1;
}

cell_t Native_IsPathBrokerActive(IPluginContext *, const cell_t *)
{
    return g_PathBrokerEnabled ? 1 : 0;
}

cell_t Native_IsReachableFixActive(IPluginContext *, const cell_t *)
{
    bool active = g_IsReachableDetour != nullptr &&
                  g_CvarIsReachableFix.GetBool() &&
                  (g_IsReachableDetourEnabled || g_IsReachablePendingEnable);
    return active ? 1 : 0;
}

cell_t Native_SetPathConsumer(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 2)
        return context->ThrowNativeError("AnneNextBot_SetPathConsumer expects 2 parameters, got %d", params[0]);

    int consumer = params[1];
    if (consumer <= 0 || (consumer & ~kPathConsumerMask) != 0)
        return context->ThrowNativeError("Invalid Anne NextBot path consumer mask %d", consumer);

    if (params[2] != 0)
        g_PathConsumers |= consumer;
    else
        g_PathConsumers &= ~consumer;
    RefreshDetours();
    return g_PathBrokerEnabled ? 1 : 0;
}

cell_t Native_GetPathSnapshotInfo(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 5)
        return context->ThrowNativeError("AnneNextBot_GetPathSnapshotInfo expects 5 parameters, got %d", params[0]);

    int client = params[1];
    if (client <= 0 || client > kMaxClients)
        return 0;

    cell_t *count = nullptr;
    cell_t *currentIndex = nullptr;
    cell_t *complete = nullptr;
    cell_t *age = nullptr;
    if (!GetCells(context, params[2], count) || !GetCells(context, params[3], currentIndex) ||
        !GetCells(context, params[4], complete) || !GetCells(context, params[5], age))
    {
        return context->ThrowNativeError("Invalid Anne NextBot path snapshot output reference");
    }

    const ClientPathSnapshot &snapshot = g_PathSnapshots[client];
    float ageSeconds = -1.0f;
    if (gpGlobals && snapshot.updateTick >= 0 && gpGlobals->tickcount >= snapshot.updateTick)
        ageSeconds = static_cast<float>(gpGlobals->tickcount - snapshot.updateTick) * gpGlobals->interval_per_tick;

    *count = snapshot.count;
    *currentIndex = snapshot.currentIndex;
    *complete = snapshot.complete ? 1 : 0;
    *age = sp_ftoc(ageSeconds);
    return snapshot.count > 0 && snapshot.currentIndex >= 0 ? 1 : 0;
}

cell_t Native_GetPathSegment(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 9)
        return context->ThrowNativeError("AnneNextBot_GetPathSegment expects 9 parameters, got %d", params[0]);

    int client = params[1];
    int index = params[2];
    if (client <= 0 || client > kMaxClients || index < 0 || index >= g_PathSnapshots[client].count)
        return 0;

    cell_t *navArea = nullptr;
    cell_t *traverseType = nullptr;
    cell_t *goal = nullptr;
    cell_t *segmentType = nullptr;
    cell_t *forward = nullptr;
    cell_t *length = nullptr;
    cell_t *distanceFromStart = nullptr;
    if (!GetCells(context, params[3], navArea) || !GetCells(context, params[4], traverseType) ||
        !GetCells(context, params[5], goal) || !GetCells(context, params[6], segmentType) ||
        !GetCells(context, params[7], forward) || !GetCells(context, params[8], length) ||
        !GetCells(context, params[9], distanceFromStart))
    {
        return context->ThrowNativeError("Invalid Anne NextBot path segment output reference");
    }

    const PathSegmentSnapshot &segment = g_PathSnapshots[client].segments[index];
    *navArea = static_cast<cell_t>(segment.navArea);
    *traverseType = segment.traverseType;
    *segmentType = segment.segmentType;
    *length = sp_ftoc(segment.length);
    *distanceFromStart = sp_ftoc(segment.distanceFromStart);
    for (int axis = 0; axis < 3; ++axis)
    {
        goal[axis] = sp_ftoc(segment.goal[axis]);
        forward[axis] = sp_ftoc(segment.forward[axis]);
    }
    return 1;
}

cell_t Native_SetPathGoal(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 2)
        return context->ThrowNativeError("AnneNextBot_SetPathGoal expects 2 parameters, got %d", params[0]);

    int client = params[1];
    int index = params[2];
    if (client != g_ActivePathClient || !g_ActivePathFollower || g_PathGoalOffset < 0 ||
        client <= 0 || client > kMaxClients || index < 0 || index >= g_PathSnapshots[client].count)
    {
        return 0;
    }

    void *nativeSegment = g_PathSnapshots[client].segments[index].nativeSegment;
    if (!nativeSegment)
        return 0;

    WriteField<void *>(g_ActivePathFollower, g_PathGoalOffset, nativeSegment);
    return CapturePathSnapshot(client, g_ActivePathFollower) ? 1 : 0;
}

cell_t Native_InvalidatePath(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 1)
        return context->ThrowNativeError("AnneNextBot_InvalidatePath expects 1 parameter, got %d", params[0]);

    int client = params[1];
    if (client != g_ActivePathClient || !g_ActivePathFollower || g_PathInvalidateVtableIndex < 0)
        return 0;

    CallVirtualVoid(g_ActivePathFollower, g_PathInvalidateVtableIndex);
    if (client > 0 && client <= kMaxClients)
        g_PathSnapshots[client] = {};
    return 1;
}

cell_t Native_Configure(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 12)
        return context->ThrowNativeError("AnneNextBot_Configure expects 12 parameters, got %d", params[0]);

    g_SchedulerEnabled = params[1] != 0;
    g_GlobalUpdateTicks = std::max(1, static_cast<int>(params[2]));
    for (int i = 0; i < kNpcClassCount; ++i)
        g_UpdateTicks[i] = std::max(1, static_cast<int>(params[i + 3]));
    RefreshDetours();
    return 1;
}

cell_t Native_GetLookAheadGoal(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 5)
        return context->ThrowNativeError("AnneNextBot_GetLookAheadGoal expects 5 parameters, got %d", params[0]);

    int client = params[1];
    float maxDistance = sp_ctof(params[2]);
    float lateralOffset = sp_ctof(params[3]);
    cell_t *goalCells = nullptr;
    if (!GetCells(context, params[4], goalCells))
        return context->ThrowNativeError("Invalid Anne NextBot look-ahead goal output array");
    int maxDepth = params[5];

    float goal[3] = {};
    if (!ComputeLookAheadGoalNative(client, maxDistance, lateralOffset, goal, maxDepth))
        return 0;

    for (int axis = 0; axis < 3; ++axis)
        goalCells[axis] = sp_ftoc(goal[axis]);
    return 1;
}

cell_t Native_IsJumpRouteSafe(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 6)
        return context->ThrowNativeError("AnneNextBot_IsJumpRouteSafe expects 6 parameters, got %d", params[0]);

    int client = params[1];
    cell_t *velCells = nullptr;
    if (!GetCells(context, params[2], velCells))
        return context->ThrowNativeError("Invalid Anne NextBot velocity array");

    float velocity[3] = {
        sp_ctof(velCells[0]),
        sp_ctof(velCells[1]),
        sp_ctof(velCells[2]),
    };
    float airTime = sp_ctof(params[3]);
    float maxLocalDrop = sp_ctof(params[4]);
    bool visible = params[5] != 0;
    float noVisionMaxAngle = sp_ctof(params[6]);

    if (!std::isfinite(velocity[0]) || !std::isfinite(velocity[1]) || !std::isfinite(velocity[2])
        || !std::isfinite(airTime) || !std::isfinite(maxLocalDrop) || !std::isfinite(noVisionMaxAngle))
    {
        return 0;
    }
    // Clamp to sane gameplay ranges (sv_maxvelocity-scale speeds, a few seconds of air time).
    for (float &component : velocity)
        component = std::clamp(component, -3500.0f, 3500.0f);
    airTime = std::clamp(airTime, 0.0f, 3.0f);

    return ComputeIsJumpRouteSafeNative(client, velocity, airTime, maxLocalDrop, visible, noVisionMaxAngle) ? 1 : 0;
}

sp_nativeinfo_t g_Natives[] = {
    {"AnneNextBot_IsActive", Native_IsActive},
    {"AnneNextBot_IsPathBrokerActive", Native_IsPathBrokerActive},
    {"AnneNextBot_IsReachableFixActive", Native_IsReachableFixActive},
    {"AnneNextBot_SetPathConsumer", Native_SetPathConsumer},
    {"AnneNextBot_GetPathSnapshotInfo", Native_GetPathSnapshotInfo},
    {"AnneNextBot_GetPathSegment", Native_GetPathSegment},
    {"AnneNextBot_SetPathGoal", Native_SetPathGoal},
    {"AnneNextBot_InvalidatePath", Native_InvalidatePath},
    {"AnneNextBot_Configure", Native_Configure},
    {"AnneNextBot_GetLookAheadGoal", Native_GetLookAheadGoal},
    {"AnneNextBot_IsJumpRouteSafe", Native_IsJumpRouteSafe},
    {nullptr, nullptr},
};

void DestroyDetour(CDetour *&detour)
{
    if (!detour)
        return;
    detour->Destroy();
    detour = nullptr;
}

void ReleaseForwardPtr(IForward *&forward)
{
    if (!forward)
        return;
    forwards->ReleaseForward(forward);
    forward = nullptr;
}

bool CreateDetours(char *error, size_t maxlength)
{
    g_ShouldUpdateDetour = DETOUR_CREATE_MEMBER(Anne_ShouldUpdate, "NextBotManager::ShouldUpdate");
    g_RegisterDetour = DETOUR_CREATE_MEMBER(Anne_Register, "NextBotManager::Register");
    g_UnregisterDetour = DETOUR_CREATE_MEMBER(Anne_Unregister, "NextBotManager::UnRegister");
    g_PathFollowerUpdateDetour = DETOUR_CREATE_MEMBER(Anne_PathFollowerUpdate, "PathFollower::Update");

    if (!g_ShouldUpdateDetour || !g_RegisterDetour || !g_UnregisterDetour || !g_PathFollowerUpdateDetour)
    {
        std::snprintf(error, maxlength, "Failed to create one or more NextBot detours");
        return false;
    }

    // Optional engine/server guard detours: degrade gracefully if a signature is absent on another platform.
    void *sigAddr = nullptr;
    if (g_GameConfig->GetMemSig("SurvivorBot::IsReachable", &sigAddr) && sigAddr)
    {
        g_IsReachableDetour = DETOUR_CREATE_MEMBER(Anne_SurvivorBotIsReachable, "SurvivorBot::IsReachable");
        if (!g_IsReachableDetour)
            smutils->LogError(myself, "Failed to create SurvivorBot::IsReachable detour; SP fallback remains active");
    }

    sigAddr = nullptr;
    if (g_GameConfig->GetMemSig("CSteam3Server::SendUpdatedServerDetails", &sigAddr) && sigAddr)
    {
        g_SendUpdatedServerDetailsAddr = sigAddr;
        g_SendUpdatedServerDetailsDetour =
            DETOUR_CREATE_MEMBER(Anne_SendUpdatedServerDetails, "CSteam3Server::SendUpdatedServerDetails");
        if (!g_SendUpdatedServerDetailsDetour)
        {
            g_SendUpdatedServerDetailsAddr = nullptr;
            smutils->LogError(myself, "Failed to create CSteam3Server::SendUpdatedServerDetails detour");
        }
    }

    void *clientActiveAddr = nullptr;
    void *endRestoreAddr = nullptr;
    if (g_GameConfig->GetMemSig("CServerGameClients::ClientActive", &clientActiveAddr) && clientActiveAddr &&
        g_GameConfig->GetMemSig("EndRestoreEntities", &endRestoreAddr) && endRestoreAddr)
    {
        g_ClientActiveDetour = DETOUR_CREATE_MEMBER(Anne_ServerGameClientsClientActive, "CServerGameClients::ClientActive");
        g_EndRestoreDetour = DETOUR_CREATE_STATIC(Anne_EndRestoreEntities, "EndRestoreEntities");
        if (!g_ClientActiveDetour || !g_EndRestoreDetour)
        {
            DestroyDetour(g_EndRestoreDetour);
            DestroyDetour(g_ClientActiveDetour);
            smutils->LogError(myself, "Failed to create ClientActive/EndRestoreEntities detours");
        }
    }

    return true;
}
} // namespace

AnneNextBotExtension g_AnneNextBot;
CGlobalVars *gpGlobals = nullptr;
SMEXT_LINK(&g_AnneNextBot);

bool AnneNextBotExtension::SDK_OnMetamodLoad(ISmmAPI *ismm, char *error, size_t maxlen, bool)
{
    gpGlobals = ismm->GetCGlobals();
    GET_V_IFACE_CURRENT(GetEngineFactory, g_pCVar, ICvar, CVAR_INTERFACE_VERSION);
    GET_V_IFACE_ANY(GetEngineFactory, g_EngineTrace, IEngineTrace, INTERFACEVERSION_ENGINETRACE_SERVER);
    GET_V_IFACE_ANY(GetEngineFactory, g_StaticPropMgr, IStaticPropMgrServer,
                    INTERFACEVERSION_STATICPROPMGR_SERVER);
    if (!gpGlobals || !g_pCVar || !g_EngineTrace || !g_StaticPropMgr)
    {
        std::snprintf(error, maxlen, "Could not resolve CGlobalVars, ICvar, IEngineTrace, or IStaticPropMgrServer");
        return false;
    }
    return true;
}

bool AnneNextBotExtension::SDK_OnLoad(char *error, size_t maxlength, bool late)
{
    if (late)
    {
        std::snprintf(error, maxlength, "Anne NextBot must be loaded during server startup; restart the server after installing it");
        return false;
    }

    if (std::strcmp(g_pSM->GetGameFolderName(), "left4dead2") != 0)
    {
        std::snprintf(error, maxlength, "Anne NextBot only supports Left 4 Dead 2");
        return false;
    }

    char configError[256] = "";
    if (!gameconfs->LoadGameConfigFile("anne_nextbot.games", &g_GameConfig, configError, sizeof(configError)))
    {
        std::snprintf(error, maxlength, "Could not load anne_nextbot.games: %s", configError);
        return false;
    }

    sm_sendprop_info_t zombieClassInfo;
    if (!g_GameConfig->GetOffset("INextBot::GetEntity", &g_GetEntityVtableIndex) ||
        !g_GameConfig->GetOffset("Path::GetCurrentGoal", &g_PathGetCurrentGoalVtableIndex) ||
        !g_GameConfig->GetOffset("Path::Invalidate", &g_PathInvalidateVtableIndex) ||
        !g_GameConfig->GetOffset("Path::NextSegment", &g_PathNextSegmentVtableIndex) ||
        !g_GameConfig->GetOffset("Path::PriorSegment", &g_PathPriorSegmentVtableIndex) ||
        !g_GameConfig->GetOffset("Path::LastSegment", &g_PathLastSegmentVtableIndex) ||
        !g_GameConfig->GetOffset("PathFollower::m_goal", &g_PathGoalOffset) ||
        !gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_zombieClass", &zombieClassInfo))
    {
        std::snprintf(error, maxlength, "Could not resolve NextBot path offsets or CTerrorPlayer::m_zombieClass");
        SDK_OnUnload();
        return false;
    }
    g_ZombieClassOffset = zombieClassInfo.actual_offset;

    g_EyeAnglesVtableIndex = -1;
    if (!g_GameConfig->GetOffset("CBaseEntity::EyeAngles", &g_EyeAnglesVtableIndex) || g_EyeAnglesVtableIndex < 0)
        g_EyeAnglesVtableIndex = -1;

    sm_sendprop_info_t effectsInfo;
    g_EffectsOffset = gamehelpers->FindSendPropInfo("CBaseEntity", "m_fEffects", &effectsInfo)
        ? effectsInfo.actual_offset
        : -1;

    CDetourManager::Init(g_pSM->GetScriptingEngine(), g_GameConfig);
    if (!CreateDetours(error, maxlength))
    {
        SDK_OnUnload();
        return false;
    }

    g_TankPathForward = forwards->CreateForward(
        "AnneNextBot_OnTankPathSnapshotUpdated", ET_Ignore, 1, nullptr, Param_Cell);
    g_ChargerPathForward = forwards->CreateForward(
        "AnneNextBot_OnChargerPathSnapshotUpdated", ET_Ignore, 1, nullptr, Param_Cell);
    g_LegacyTankPathForward = forwards->CreateForward(
        "AnneNextBot_OnTankPathFollowerUpdate", ET_Ignore, 2, nullptr, Param_Cell, Param_Cell);
    g_LegacyChargerPathForward = forwards->CreateForward(
        "AICharger3_OnPathFollowerUpdate", ET_Ignore, 2, nullptr, Param_Cell, Param_Cell);
    g_BoomerPathForward = forwards->CreateForward(
        "AnneNextBot_OnBoomerPathSnapshotUpdated", ET_Ignore, 1, nullptr, Param_Cell);
    g_SpitterPathForward = forwards->CreateForward(
        "AnneNextBot_OnSpitterPathSnapshotUpdated", ET_Ignore, 1, nullptr, Param_Cell);
    g_SmokerPathForward = forwards->CreateForward(
        "AnneNextBot_OnSmokerPathSnapshotUpdated", ET_Ignore, 1, nullptr, Param_Cell);
    g_HunterPathForward = forwards->CreateForward(
        "AnneNextBot_OnHunterPathSnapshotUpdated", ET_Ignore, 1, nullptr, Param_Cell);
    g_JockeyPathForward = forwards->CreateForward(
        "AnneNextBot_OnJockeyPathSnapshotUpdated", ET_Ignore, 1, nullptr, Param_Cell);
    if (!g_TankPathForward || !g_ChargerPathForward || !g_LegacyTankPathForward || !g_LegacyChargerPathForward ||
        !g_BoomerPathForward || !g_SpitterPathForward || !g_SmokerPathForward || !g_HunterPathForward ||
        !g_JockeyPathForward)
    {
        std::snprintf(error, maxlength, "Could not create PathFollower forwards");
        SDK_OnUnload();
        return false;
    }

    sharesys->AddNatives(myself, g_Natives);
    sharesys->RegisterLibrary(myself, "anne_nextbot");

    if (!g_SMAPI->RegisterConCommandBase(g_PLAPI, &g_NextBotStatusCommand))
    {
        std::snprintf(error, maxlength, "Could not register sm_anne_nextbot_status");
        SDK_OnUnload();
        return false;
    }
    g_StatusCommandRegistered = true;

    if (!g_SMAPI->RegisterConCommandBase(g_PLAPI, &g_CvarIsReachableFix))
    {
        std::snprintf(error, maxlength, "Could not register anne_nextbot_isreachable_fix");
        SDK_OnUnload();
        return false;
    }
    g_IsReachableCvarRegistered = true;

    if (!g_SMAPI->RegisterConCommandBase(g_PLAPI, &g_CvarThrottleServerDetails))
    {
        std::snprintf(error, maxlength, "Could not register anne_nextbot_throttle_server_details");
        SDK_OnUnload();
        return false;
    }
    g_ThrottleServerDetailsCvarRegistered = true;

    if (!g_SMAPI->RegisterConCommandBase(g_PLAPI, &g_CvarSkipBotPostClientActive))
    {
        std::snprintf(error, maxlength, "Could not register anne_nextbot_skip_bot_postclientactive");
        SDK_OnUnload();
        return false;
    }
    g_SkipBotPostClientActiveCvarRegistered = true;

    if (gamedll)
    {
        SH_ADD_HOOK(IServerGameDLL, GameFrame, gamedll, SH_STATIC(OnGameFrame), true);
        g_GameFrameHooked = true;
        SH_ADD_HOOK(IServerGameDLL, LevelShutdown, gamedll, SH_STATIC(OnLevelShutdown), false);
        g_LevelShutdownHooked = true;
        SH_ADD_HOOK(IServerGameDLL, LevelInit, gamedll, SH_STATIC(OnLevelInit), false);
        g_LevelInitHooked = true;
    }

    if (playerhelpers)
    {
        playerhelpers->AddClientListener(&g_ClientListener);
        g_ClientListenerRegistered = true;
    }

    g_LookAheadTraceTick.fill(-1);
    g_LookAheadTraceUsed.fill(0);

    // Enable optional engine/server guard detours according to their default ConVar state.
    if (g_IsReachableDetour && g_CvarIsReachableFix.GetBool())
        SetDetourEnabled(g_IsReachableDetour, true, g_IsReachableDetourEnabled);

    if (g_SendUpdatedServerDetailsDetour && g_CvarThrottleServerDetails.GetBool())
        SetDetourEnabled(g_SendUpdatedServerDetailsDetour, true, g_SendUpdatedServerDetailsDetourEnabled);

    if (g_ClientActiveDetour && g_EndRestoreDetour && g_CvarSkipBotPostClientActive.GetBool())
    {
        SetDetourEnabled(g_ClientActiveDetour, true, g_ClientActiveDetourEnabled);
        SetDetourEnabled(g_EndRestoreDetour, true, g_EndRestoreDetourEnabled);
    }

    return true;
}

void AnneNextBotExtension::SDK_OnUnload()
{
    if (g_ClientListenerRegistered && playerhelpers)
    {
        playerhelpers->RemoveClientListener(&g_ClientListener);
        g_ClientListenerRegistered = false;
    }

    if (g_LevelInitHooked && gamedll)
    {
        SH_REMOVE_HOOK(IServerGameDLL, LevelInit, gamedll, SH_STATIC(OnLevelInit), false);
        g_LevelInitHooked = false;
    }

    if (g_LevelShutdownHooked && gamedll)
    {
        SH_REMOVE_HOOK(IServerGameDLL, LevelShutdown, gamedll, SH_STATIC(OnLevelShutdown), false);
        g_LevelShutdownHooked = false;
    }

    if (g_GameFrameHooked && gamedll)
    {
        SH_REMOVE_HOOK(IServerGameDLL, GameFrame, gamedll, SH_STATIC(OnGameFrame), true);
        g_GameFrameHooked = false;
    }

    if (g_SkipBotPostClientActiveCvarRegistered)
    {
        g_SMAPI->UnregisterConCommandBase(g_PLAPI, &g_CvarSkipBotPostClientActive);
        g_SkipBotPostClientActiveCvarRegistered = false;
    }

    if (g_ThrottleServerDetailsCvarRegistered)
    {
        g_SMAPI->UnregisterConCommandBase(g_PLAPI, &g_CvarThrottleServerDetails);
        g_ThrottleServerDetailsCvarRegistered = false;
    }

    if (g_IsReachableCvarRegistered)
    {
        g_SMAPI->UnregisterConCommandBase(g_PLAPI, &g_CvarIsReachableFix);
        g_IsReachableCvarRegistered = false;
    }

    if (g_StatusCommandRegistered)
    {
        g_SMAPI->UnregisterConCommandBase(g_PLAPI, &g_NextBotStatusCommand);
        g_StatusCommandRegistered = false;
    }

    g_SchedulerEnabled = false;
    g_PathBrokerEnabled = false;
    g_PathConsumers = 0;
    g_ActivePathClient = -1;
    g_ActivePathFollower = nullptr;
    g_IsReachablePendingEnable = false;
    g_ServerDetailsDirty = false;
    g_ServerDetailsForceNext = true;
    g_FlushingServerDetails = false;
    g_LastSteam3ServerPtr = nullptr;
    g_SendUpdatedServerDetailsAddr = nullptr;
    g_LastServerDetailsTime = -1.0;
    g_LastServerDetailsHumanCount = -1;
    g_LastServerDetailsMap.clear();
    g_MapRanPostClientActive = false;
    g_ClientActiveDepth = 0;
    g_SkipPostClientActivePending = false;
    g_PostClientActiveLoadTypeOverridden = false;
    g_SvGravityCvar = nullptr;

    SetDetourEnabled(g_EndRestoreDetour, false, g_EndRestoreDetourEnabled);
    SetDetourEnabled(g_ClientActiveDetour, false, g_ClientActiveDetourEnabled);
    SetDetourEnabled(g_SendUpdatedServerDetailsDetour, false, g_SendUpdatedServerDetailsDetourEnabled);
    SetDetourEnabled(g_IsReachableDetour, false, g_IsReachableDetourEnabled);
    SetDetourEnabled(g_PathFollowerUpdateDetour, false, g_PathFollowerUpdateDetourEnabled);
    SetDetourEnabled(g_ShouldUpdateDetour, false, g_ShouldUpdateDetourEnabled);
    SetDetourEnabled(g_UnregisterDetour, false, g_UnregisterDetourEnabled);
    SetDetourEnabled(g_RegisterDetour, false, g_RegisterDetourEnabled);

    DestroyDetour(g_EndRestoreDetour);
    DestroyDetour(g_ClientActiveDetour);
    DestroyDetour(g_SendUpdatedServerDetailsDetour);
    DestroyDetour(g_IsReachableDetour);
    DestroyDetour(g_PathFollowerUpdateDetour);
    DestroyDetour(g_UnregisterDetour);
    DestroyDetour(g_RegisterDetour);
    DestroyDetour(g_ShouldUpdateDetour);

    ReleaseForwardPtr(g_JockeyPathForward);
    ReleaseForwardPtr(g_HunterPathForward);
    ReleaseForwardPtr(g_SmokerPathForward);
    ReleaseForwardPtr(g_SpitterPathForward);
    ReleaseForwardPtr(g_BoomerPathForward);
    ReleaseForwardPtr(g_LegacyChargerPathForward);
    ReleaseForwardPtr(g_LegacyTankPathForward);
    ReleaseForwardPtr(g_ChargerPathForward);
    ReleaseForwardPtr(g_TankPathForward);

    if (g_GameConfig)
    {
        gameconfs->CloseGameConfigFile(g_GameConfig);
        g_GameConfig = nullptr;
    }

    g_BotCache.fill(BotCacheEntry{});
    g_PathSnapshots.fill(ClientPathSnapshot{});
    g_LookAheadTraceTick.fill(-1);
    g_LookAheadTraceUsed.fill(0);
    g_EngineTrace = nullptr;
    g_StaticPropMgr = nullptr;
    g_EffectsOffset = -1;
    g_EyeAnglesVtableIndex = -1;
}
