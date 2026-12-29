#include "extension.h"
#include "nav_blocked.h"
#include "nav_graph.h"
#include "worker_pool.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <iterator>
#include <limits>
#include <memory>
#include <mutex>
#include <numeric>
#include <string>
#include <sys/stat.h>
#include <unordered_map>
#include <utility>
#include <vector>

SH_DECL_HOOK0_void(IServerGameDLL, LevelShutdown, SH_NOATTRIB, 0);
SH_DECL_HOOK6(IServerGameDLL, LevelInit, SH_NOATTRIB, 0, bool,
              char const *, char const *, char const *, char const *, bool, bool);

namespace
{
// 1.6.0 started dropping crouch/jump/Tank-only/mob-only areas from the spawn
// candidates. Archived Anne versions that predate it (26-08) turn this off.
ConVar g_CvarNavAttrFilter(
    "anne_spawn_accel_nav_attr_filter",
    "1",
    FCVAR_NONE,
    "Exclude crouch, jump, Tank-only and mob-only Nav areas from spawn candidates (0 = pre-1.6.0 candidate pool).",
    true,
    0.0f,
    true,
    1.0f);
bool g_NavAttrFilterCvarRegistered = false;

constexpr int kMaxSnapshotClients = 64;
constexpr int kMaxGeometryBatch = 128;
constexpr int kMaxTopKCandidates = 4096;
constexpr int kMaxSpatialPoints = 100000;
constexpr int kTeamSurvivor = 2;
constexpr int kTeamInfected = 3;
constexpr int kSafetySafe = 0;
constexpr int kSafetyStuck = 1;
constexpr int kSafetyVisible = 2;
constexpr int kNavGraphIdle = 0;
constexpr int kNavGraphLoading = 1;
constexpr int kNavGraphBuilding = 2;
constexpr int kNavGraphReady = 3;
constexpr int kNavGraphFailed = 4;
constexpr int kNavGraphNeedBuild = 5;
constexpr int kNavGraphReadyPending = 6;
constexpr int kNavGraphDynamicWait = 7;
constexpr std::size_t kGraphWorkerCount = 2;
constexpr std::size_t kGraphWorkerQueueLimit = 32;
constexpr int kNavSnapshotBatchAreas = 512;
constexpr std::size_t kTopologyPollBatchAreas = 1024;
constexpr int kMaxFloorConnections = 4096;
constexpr int kMaxLadderConnections = 256;
constexpr float kBlockerSnapshotSeconds = 1.0f;
constexpr std::size_t kBlockedSnapshotSanityMinAreas = 128;
constexpr float kCandidateSpatialQuantum = 32.0f;
constexpr float kCandidateRankHeightQuantum = 8.0f;
constexpr std::size_t kCandidateCacheLimit = 8;
constexpr std::size_t kMaxTeamTargets = 16;
// Upper bound for the CollectTeamEx exclusion list (any client index may be passed).
constexpr int kMaxExcludedTeamClients = 64;
constexpr std::size_t kCandidatePerfSampleCap = 256;
constexpr int kCandidatePending = -1;
constexpr int kCandidateUnavailable = -2;
constexpr int kNavDiagComplete = 1 << 0;
constexpr int kNavDiagCacheHit = 1 << 1;
constexpr int kNavDiagUnknownArea = 1 << 2;
constexpr int kNavDiagInvalidFloorStorage = 1 << 3;
constexpr int kNavDiagInvalidLadderStorage = 1 << 4;
constexpr int kNavDiagDynamicElevator = 1 << 5;
constexpr int kNavDiagUnresolvedDynamicElevator = 1 << 6;
constexpr std::size_t kUnknownAreaSampleCap = 8;
constexpr std::uint32_t kNavMeshElevator = 0x40000000u;
constexpr double kDynamicNavWarmPollSeconds = 0.1;
constexpr double kDynamicNavIdlePollSeconds = 1.0;
constexpr double kDynamicNavStableSeconds = 0.2;
constexpr int kMaxAreaHidingSpots = 64;
constexpr double kSurvivorFieldRefreshSeconds = 0.2;
constexpr double kSurvivorFieldMaxAgeSeconds = 2.0;
constexpr float kSurvivorFieldMaxDistance = 12000.0f;
constexpr int kMaxTacticalFireHazards = 64;
constexpr std::size_t kMaxSurvivorFieldTargets = 32;

enum class NavUnknownConnectionKind : std::uint8_t
{
    Floor,
    LadderTopForward,
    LadderTopLeft,
    LadderTopRight,
    LadderBottom,
};

struct NavUnknownAreaSample
{
    std::uint32_t sourceIndex = 0;
    std::uint32_t sourceNavId = 0;
    std::uintptr_t targetPointer = 0;
    NavUnknownConnectionKind kind = NavUnknownConnectionKind::Floor;
    int direction = -1;
    int slot = -1;
};

struct DynamicElevatorWatch
{
    std::uintptr_t pointer = 0;
    int entityReference = -1;
    int originOffset = -1;
    int velocityOffset = -1;
    int toggleStateOffset = -1;
    std::vector<std::uint32_t> areaIndices;
};

struct DynamicNavStateSample
{
    std::uint64_t fingerprint = 0;
    std::uint64_t floorConnections = 0;
    std::uint64_t ladderConnections = 0;
    std::uint64_t entityFingerprint = 0;
    std::uint32_t areaCount = 0;
    std::vector<std::uint64_t> areaFingerprints;
    bool moving = false;
    bool entitiesResolved = true;
    bool areaListValid = true;
    bool topologyReadable = true;
};

struct DynamicNavMonitor
{
    bool watching = false;
    bool hasDynamicAreas = false;
    bool dirty = false;
    bool moving = false;
    bool entitiesResolved = true;
    bool areaListValid = true;
    bool topologyReadable = true;
    double nextPollAt = 0.0;
    double lastChangeAt = 0.0;
    std::uint64_t rawFingerprint = 0;
    std::uint64_t capturedFingerprint = 0;
    std::uint64_t epoch = 0;
    std::uint64_t changes = 0;
    std::uint64_t rebuilds = 0;
    std::uint64_t cacheLoads = 0;
    std::uint64_t pollSamples = 0;
    std::uint64_t floorConnections = 0;
    std::uint64_t ladderConnections = 0;
    std::uint64_t entityFingerprint = 0;
    std::uint32_t areaCount = 0;
    std::size_t topologyPollCursor = 0;
    float pollLastMs = 0.0f;
    float pollMaxMs = 0.0f;
    std::vector<std::uint32_t> dynamicAreaIndices;
    std::vector<std::uint64_t> areaFingerprints;
    std::vector<DynamicElevatorWatch> elevators;
    std::unordered_map<std::uintptr_t, std::uint32_t> pointerToIndex;
};

struct NavGraphCapture
{
    std::shared_ptr<AnneNavGraphMetadata> metadata;
    std::unordered_map<std::uintptr_t, std::uint32_t> pointerToIndex;
    std::vector<AnneNavGraphInputEdge> edges;
    std::size_t cursor = 0;
    bool complete = true;
    bool forceRebuild = false;
    std::uint32_t topologyIssues = AnneNavTopologyIssue_None;
    std::uint64_t unknownAreaCount = 0;
    std::vector<NavUnknownAreaSample> unknownAreaSamples;
    std::vector<std::uint8_t> dynamicAreaMask;
    std::vector<std::uint32_t> dynamicAreaIndices;
    std::vector<DynamicElevatorWatch> elevators;
    DynamicNavStateSample dynamicStateAtStart;
};

struct ReachabilityResult
{
    std::uint64_t generation = 0;
    std::uint64_t serial = 0;
    std::uint32_t targetId = 0;
    float maxDistance = 0.0f;
    int team = 0;
    bool ignoreNavBlockers = false;
    int blockedEpoch = -1;
    bool reachablePopulated = false;
    std::vector<float> distances;
    std::vector<std::uint8_t> usesSpecialEdge;
    std::vector<std::uint32_t> reachable;
};

struct ReachabilityRequest
{
    std::uint64_t serial = 0;
    std::uint32_t targetId = 0;
    float maxDistance = 0.0f;
    int team = 0;
    bool ignoreNavBlockers = false;
    int blockedEpoch = -1;
};

struct NavCandidateResult
{
    std::uint64_t generation = 0;
    std::uint64_t serial = 0;
    std::uint64_t survivorSpatialKey = 0;
    int targetClient = 0;
    std::uint32_t targetId = 0;
    std::vector<int> targetClients;
    std::vector<std::uint32_t> targetNavIds;
    float maxPathDistance = 0.0f;
    float minSurvivorDistance = 0.0f;
    float targetEyeZ = 0.0f;
    float highGroundMinHeight = 0.0f;
    float highGroundDistanceScale = 1.0f;
    bool teamSnapshot = false;
    bool navAttrFilter = true;
    int blockedEpoch = -1;
    double completedAt = 0.0;
    float buildMs = 0.0f;
    std::vector<std::uint32_t> areaIndices;
    std::vector<float> pathDistances;
    std::vector<float> rankDistances;
    std::vector<int> ownerClients;
    std::vector<std::uint32_t> flowOrder;
    // Team snapshots only: row-major [row * targetClients.size() + t] directed
    // distance from the candidate to each target; +inf when unreachable.
    std::vector<float> perTargetDistances;
    // Per-target full reverse reachability layers already computed during
    // snapshot build; published into g_ReachabilityCache for zero-cost PathExists.
    std::vector<std::shared_ptr<ReachabilityResult>> derivedReachability;
};

struct NavCandidateRequest
{
    std::uint64_t serial = 0;
    std::uint64_t generation = 0;
    std::uint64_t survivorSpatialKey = 0;
    int targetClient = 0;
    std::uint32_t targetId = 0;
    std::vector<int> targetClients;
    std::vector<std::uint32_t> targetNavIds;
    float maxPathDistance = 0.0f;
    float minSurvivorDistance = 0.0f;
    float targetEyeZ = 0.0f;
    float highGroundMinHeight = 0.0f;
    float highGroundDistanceScale = 1.0f;
    bool teamSnapshot = false;
    bool navAttrFilter = true;
    int blockedEpoch = -1;
};

struct NavCandidatePerf
{
    std::array<float, kCandidatePerfSampleCap> buildMs{};
    std::array<float, kCandidatePerfSampleCap> resultAgeMs{};
    std::size_t buildWrite = 0;
    std::size_t buildCount = 0;
    std::size_t ageWrite = 0;
    std::size_t ageCount = 0;
    std::uint64_t queued = 0;
    std::uint64_t published = 0;
    std::uint64_t cacheHits = 0;
    std::uint64_t coalesced = 0;
    std::uint64_t staleDrops = 0;
    std::uint64_t collectHits = 0;
    std::uint64_t collectPending = 0;
    std::uint64_t collectUnavailable = 0;
    int lastCandidateCount = 0;
    int lastRangeCandidateCount = 0;
};

struct SurvivorSnapshot
{
    int client = 0;
    bool incapacitated = false;
    Vector eyes;
    Vector eyesLeft;
    Vector eyesRight;
    float fogEndSq = 0.0f;
};

struct PathCacheKey
{
    std::uint32_t goalId;
    std::uint32_t startId;
    std::int32_t blockedEpoch;
    std::int16_t team;
    bool ignoreNavBlockers;

    bool operator==(const PathCacheKey &other) const
    {
        return goalId == other.goalId && startId == other.startId &&
               blockedEpoch == other.blockedEpoch && team == other.team &&
               ignoreNavBlockers == other.ignoreNavBlockers;
    }
};

struct PathCacheBounds
{
    float minPassedLength = std::numeric_limits<float>::infinity();
    float maxFailedLength = -1.0f;
};

struct PathCacheKeyHash
{
    std::size_t operator()(const PathCacheKey &key) const
    {
        std::size_t value = static_cast<std::size_t>(key.goalId);
        value = value * 16777619u ^ static_cast<std::size_t>(key.startId);
        value = value * 16777619u ^ static_cast<std::uint32_t>(key.blockedEpoch);
        value = value * 16777619u ^ static_cast<std::uint16_t>(key.team);
        return value * 16777619u ^ static_cast<std::size_t>(key.ignoreNavBlockers);
    }
};

using IsVisibleToPlayerFn = bool (*)(const Vector &, CBaseEntity *, int, int, float,
                                     const CBaseEntity *, void **, bool *);
using NavAreaBuildPathFn = bool (*)(void *, void *, const Vector *, const Vector *, void *,
                                    void **, float, int, bool);

IEngineTrace *g_EngineTrace = nullptr;
IStaticPropMgrServer *g_StaticPropMgr = nullptr;
IGameConfig *g_GameConfig = nullptr;
IsVisibleToPlayerFn g_IsVisibleToPlayer = nullptr;
NavAreaBuildPathFn g_NavAreaBuildPath = nullptr;
void *g_TheNavAreas = nullptr;
std::array<SurvivorSnapshot, kMaxSnapshotClients> g_Survivors{};
std::size_t g_SurvivorCount = 0;
std::uint64_t g_SurvivorSpatialKey = 0;
float g_MinSurvivorFogEndSq = 0.0f;
std::unordered_map<PathCacheKey, PathCacheBounds, PathCacheKeyHash> g_PathCache;
int g_PathCacheEpoch = -1;
int g_PhysicsBlockTypeOffset = -1;
int g_FogEnableOffset = -1;
int g_FogEndOffset = -1;
int g_PlayerFogCtrlOffset = -1;
int g_CtrlFogEnableOffset = -1;
int g_CtrlFogEndOffset = -1;
bool g_FogOffsetsResolved = false;
int g_NavAreaIdOffset = -1;
int g_NavAreaCenterOffset = -1;
int g_NavAreaFlowOffset = -1;
int g_NavAreaBlockedBitsOffset = -1;
int g_NavAreaCompleteVisOffset = -1;
int g_NavAreaAttributesOffset = -1;
int g_NavAreaConnectionsOffset = -1;
int g_NavAreaLaddersOffset = -1;
int g_NavAreaElevatorOffset = -1;
int g_NavAreasCountOffset = -1;
int g_LadderTopForwardOffset = -1;
int g_LadderTopLeftOffset = -1;
int g_LadderTopRightOffset = -1;
int g_LadderBottomOffset = -1;
int g_NavAreaHidingSpotsOffset = -1;
int g_HidingSpotPosOffset = -1;
int g_HidingSpotFlagsOffset = -1;
int g_GetLastKnownAreaVtableIndex = -1;
int g_EyeAnglePitchOffset = -1;
int g_EyeAngleYawOffset = -1;
int g_ViewOffsetZOffset = -1;
bool g_PlayerLookOffsetsResolved = false;
bool g_GameFrameHookAdded = false;
bool g_LevelShutdownHooked = false;
bool g_LevelInitHooked = false;

bool IsNavMetadataLive(const AnneNavGraphMetadata &metadata);

AnneWorkerPool g_Workers;
std::atomic<int> g_NavGraphState{kNavGraphIdle};
std::atomic<std::uint64_t> g_NavGraphGeneration{0};
std::atomic<std::uint64_t> g_ReachabilitySerial{0};
std::atomic<std::uint64_t> g_NavCandidateSerial{0};
std::mutex g_GraphMutex;
std::shared_ptr<AnneNavGraphMetadata> g_NavMetadata;
std::shared_ptr<AnneNavGraph> g_NavGraph;
// Main-thread mirror of g_NavGraph.get() for zero-lock O(1) read queries.
const AnneNavGraph *g_MainThreadNavGraph = nullptr;
std::shared_ptr<AnneNavGraph> g_PendingNavGraph;
std::unique_ptr<NavGraphCapture> g_NavCapture;
// Double-buffered per-survivor reverse Dijkstra distance field:
// worker writes into (1 - active) while main-thread natives read active lock-free.
AnneSurvivorNavField g_SurvivorFieldSlots[2];
std::atomic<int> g_SurvivorFieldActive{-1};
std::atomic<bool> g_SurvivorFieldInFlight{false};
double g_SurvivorFieldLastTriggerAt = 0.0;
std::atomic<std::uint64_t> g_SurvivorFieldRebuilds{0};
std::atomic<float> g_SurvivorFieldLastBuildMs{0.0f};
std::uint64_t g_SurvivorFieldHits = 0;
std::uint64_t g_SurvivorFieldMisses = 0;
std::vector<std::shared_ptr<ReachabilityResult>> g_ReachabilityCache;
std::vector<std::shared_ptr<ReachabilityResult>> g_PendingReachability;
std::vector<ReachabilityRequest> g_ReachabilityInFlight;
std::vector<std::shared_ptr<NavCandidateResult>> g_NavCandidateCache;
std::vector<std::shared_ptr<NavCandidateResult>> g_PendingNavCandidates;
std::vector<NavCandidateRequest> g_NavCandidateInFlight;
NavCandidatePerf g_NavCandidatePerf;
std::string g_NavGraphError;
std::vector<std::uint8_t> g_BlockedSnapshot;
float g_BlockedSnapshotTime = -1000.0f;
std::uint64_t g_BlockedSnapshotGeneration = 0;
int g_BlockedStateVersion = 0;
bool g_BlockedSnapshotIgnoreNavBlockers = false;
bool g_BlockedSnapshotValid = false;
int g_BlockedSnapshotTeam = -1;
std::size_t g_BlockedSnapshotBlockedCount = 0;
bool g_NavGraphForceRebuild = false;
bool g_NavGraphCacheHit = false;
std::uint64_t g_NavUnknownAreaCount = 0;
std::vector<NavUnknownAreaSample> g_NavUnknownAreaSamples;
DynamicNavMonitor g_DynamicNav;

template <typename T>
T ReadField(const void *base, int offset)
{
    T value{};
    std::memcpy(&value, static_cast<const std::uint8_t *>(base) + offset, sizeof(value));
    return value;
}

template <typename Return, typename... Args>
Return CallVirtual(void *object, int index, Args... args)
{
    void **vtable = object ? *reinterpret_cast<void ***>(object) : nullptr;
    if (!vtable || index < 0)
        return Return{};

#if defined(_WIN32)
    using Function = Return(__thiscall *)(void *, Args...);
#else
    using Function = Return(*)(void *, Args...);
#endif
    return reinterpret_cast<Function>(vtable[index])(object, args...);
}

bool GetCells(IPluginContext *context, cell_t localAddress, cell_t *&cells)
{
    return context->LocalToPhysAddr(localAddress, &cells) == SP_ERROR_NONE && cells;
}

Vector ReadVector(const cell_t *cells, int offset = 0)
{
    return Vector(sp_ctof(cells[offset]), sp_ctof(cells[offset + 1]), sp_ctof(cells[offset + 2]));
}

bool IsFiniteVector(const Vector &value)
{
    return std::isfinite(value.x) && std::isfinite(value.y) && std::isfinite(value.z);
}

void *CellToPointer(cell_t value)
{
    return reinterpret_cast<void *>(
        static_cast<std::uintptr_t>(static_cast<std::uint32_t>(value)));
}

void SetGraphError(const std::string &error)
{
    std::lock_guard<std::mutex> lock(g_GraphMutex);
    g_NavGraphError = error;
}

void HashBytes(std::uint64_t &hash, const void *data, std::size_t size)
{
    constexpr std::uint64_t fnvPrime = 1099511628211ull;
    const auto *bytes = static_cast<const std::uint8_t *>(data);
    for (std::size_t i = 0; i < size; ++i)
    {
        hash ^= bytes[i];
        hash *= fnvPrime;
    }
}

double SteadySeconds()
{
    return std::chrono::duration<double>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}

std::uint64_t ComputeSurvivorSpatialKey()
{
    std::uint64_t hash = 1469598103934665603ull;
    HashBytes(hash, &g_SurvivorCount, sizeof(g_SurvivorCount));
    for (std::size_t i = 0; i < g_SurvivorCount; ++i)
    {
        const SurvivorSnapshot &snapshot = g_Survivors[i];
        std::int32_t quantized[3] = {
            static_cast<std::int32_t>(std::floor(snapshot.eyes.x / kCandidateSpatialQuantum)),
            static_cast<std::int32_t>(std::floor(snapshot.eyes.y / kCandidateSpatialQuantum)),
            static_cast<std::int32_t>(std::floor(snapshot.eyes.z / kCandidateSpatialQuantum)),
        };
        HashBytes(hash, &snapshot.client, sizeof(snapshot.client));
        HashBytes(hash, &snapshot.incapacitated, sizeof(snapshot.incapacitated));
        HashBytes(hash, quantized, sizeof(quantized));
    }
    return hash;
}

bool GetCandidateTargetEyeZ(int targetClient, float highGroundDistanceScale,
                            float &targetEyeZ)
{
    if (highGroundDistanceScale >= 0.9999f)
    {
        targetEyeZ = 0.0f;
        return true;
    }
    for (std::size_t i = 0; i < g_SurvivorCount; ++i)
    {
        if (g_Survivors[i].client != targetClient)
            continue;
        targetEyeZ = std::floor(
            g_Survivors[i].eyes.z / kCandidateRankHeightQuantum)
            * kCandidateRankHeightQuantum;
        return true;
    }
    return false;
}

float TeamCandidateFlow(const AnneNavGraph &graph, std::uint32_t index)
{
    if (index < graph.resolvedFlowDistances.size())
        return graph.resolvedFlowDistances[index];
    if (index < graph.flowDistances.size())
        return graph.flowDistances[index];
    return -1.0f;
}

bool CanonicalizeTeamTargets(std::vector<int> &clients,
                             std::vector<std::uint32_t> &navIds)
{
    if (clients.size() != navIds.size() || clients.empty() ||
        clients.size() > kMaxTeamTargets)
    {
        return false;
    }
    std::vector<std::size_t> order(clients.size());
    std::iota(order.begin(), order.end(), 0);
    std::sort(order.begin(), order.end(), [&](std::size_t left, std::size_t right) {
        if (clients[left] != clients[right])
            return clients[left] < clients[right];
        return navIds[left] < navIds[right];
    });
    std::vector<int> sortedClients;
    std::vector<std::uint32_t> sortedNavIds;
    sortedClients.reserve(clients.size());
    sortedNavIds.reserve(navIds.size());
    for (std::size_t row : order)
    {
        if (clients[row] <= 0 || navIds[row] == 0)
            return false;
        sortedClients.push_back(clients[row]);
        sortedNavIds.push_back(navIds[row]);
    }
    clients.swap(sortedClients);
    navIds.swap(sortedNavIds);
    return true;
}

bool TeamTargetsEqual(const std::vector<int> &leftClients,
                      const std::vector<std::uint32_t> &leftNavIds,
                      const std::vector<int> &rightClients,
                      const std::vector<std::uint32_t> &rightNavIds)
{
    return leftClients == rightClients && leftNavIds == rightNavIds;
}

// Main thread only: workers receive the value through NavCandidateRequest.
bool NavAttrFilterEnabled()
{
    return g_CvarNavAttrFilter.GetBool();
}

bool NavCandidateMatches(const NavCandidateResult &result,
                         const std::vector<int> &targetClients,
                         const std::vector<std::uint32_t> &targetNavIds,
                         float maxPathDistance, float minSurvivorDistance,
                         float targetEyeZ, float highGroundMinHeight,
                         float highGroundDistanceScale, bool teamSnapshot,
                         std::uint64_t survivorSpatialKey, int blockedEpoch)
{
    return result.generation == g_NavGraphGeneration.load() &&
           result.teamSnapshot == teamSnapshot &&
           result.navAttrFilter == NavAttrFilterEnabled() &&
           TeamTargetsEqual(result.targetClients, result.targetNavIds,
                            targetClients, targetNavIds) &&
           result.maxPathDistance + 0.01f >= maxPathDistance &&
           std::fabs(result.minSurvivorDistance - minSurvivorDistance) <= 0.01f &&
           std::fabs(result.targetEyeZ - targetEyeZ) <= 0.01f &&
           std::fabs(result.highGroundMinHeight - highGroundMinHeight) <= 0.01f &&
           std::fabs(result.highGroundDistanceScale - highGroundDistanceScale) <= 0.0001f &&
           result.survivorSpatialKey == survivorSpatialKey &&
           result.blockedEpoch == blockedEpoch;
}

bool NavCandidateMatches(const NavCandidateResult &result,
                         int targetClient, std::uint32_t targetId,
                         float maxPathDistance, float minSurvivorDistance,
                         float targetEyeZ, float highGroundMinHeight,
                         float highGroundDistanceScale,
                         std::uint64_t survivorSpatialKey, int blockedEpoch)
{
    return NavCandidateMatches(result, {targetClient}, {targetId},
                               maxPathDistance, minSurvivorDistance, targetEyeZ,
                               highGroundMinHeight, highGroundDistanceScale,
                               false, survivorSpatialKey, blockedEpoch);
}

bool NavCandidateRequestMatches(const NavCandidateRequest &request,
                                const std::vector<int> &targetClients,
                                const std::vector<std::uint32_t> &targetNavIds,
                                float maxPathDistance, float minSurvivorDistance,
                                float targetEyeZ, float highGroundMinHeight,
                                float highGroundDistanceScale, bool teamSnapshot,
                                std::uint64_t survivorSpatialKey, int blockedEpoch)
{
    return request.generation == g_NavGraphGeneration.load() &&
           request.teamSnapshot == teamSnapshot &&
           request.navAttrFilter == NavAttrFilterEnabled() &&
           TeamTargetsEqual(request.targetClients, request.targetNavIds,
                            targetClients, targetNavIds) &&
           request.maxPathDistance + 0.01f >= maxPathDistance &&
           std::fabs(request.minSurvivorDistance - minSurvivorDistance) <= 0.01f &&
           std::fabs(request.targetEyeZ - targetEyeZ) <= 0.01f &&
           std::fabs(request.highGroundMinHeight - highGroundMinHeight) <= 0.01f &&
           std::fabs(request.highGroundDistanceScale - highGroundDistanceScale) <= 0.0001f &&
           request.survivorSpatialKey == survivorSpatialKey &&
           request.blockedEpoch == blockedEpoch;
}

bool NavCandidateRequestMatches(const NavCandidateRequest &request,
                                int targetClient, std::uint32_t targetId,
                                float maxPathDistance, float minSurvivorDistance,
                                float targetEyeZ, float highGroundMinHeight,
                                float highGroundDistanceScale,
                                std::uint64_t survivorSpatialKey, int blockedEpoch)
{
    return NavCandidateRequestMatches(
        request, {targetClient}, {targetId}, maxPathDistance, minSurvivorDistance,
        targetEyeZ, highGroundMinHeight, highGroundDistanceScale, false,
        survivorSpatialKey, blockedEpoch);
}

std::shared_ptr<NavCandidateResult> FindNavCandidateLocked(
    const std::vector<int> &targetClients,
    const std::vector<std::uint32_t> &targetNavIds,
    float maxPathDistance, float minSurvivorDistance,
    float targetEyeZ, float highGroundMinHeight,
    float highGroundDistanceScale, bool teamSnapshot,
    std::uint64_t survivorSpatialKey, int blockedEpoch)
{
    for (auto iterator = g_NavCandidateCache.rbegin();
         iterator != g_NavCandidateCache.rend(); ++iterator)
    {
        if (NavCandidateMatches(**iterator, targetClients, targetNavIds,
                                maxPathDistance, minSurvivorDistance,
                                targetEyeZ, highGroundMinHeight,
                                highGroundDistanceScale, teamSnapshot,
                                survivorSpatialKey, blockedEpoch))
        {
            return *iterator;
        }
    }
    return nullptr;
}

std::shared_ptr<NavCandidateResult> FindNavCandidateLocked(
    int targetClient, std::uint32_t targetId,
    float maxPathDistance, float minSurvivorDistance,
    float targetEyeZ, float highGroundMinHeight,
    float highGroundDistanceScale,
    std::uint64_t survivorSpatialKey, int blockedEpoch)
{
    return FindNavCandidateLocked(
        {targetClient}, {targetId}, maxPathDistance, minSurvivorDistance,
        targetEyeZ, highGroundMinHeight, highGroundDistanceScale, false,
        survivorSpatialKey, blockedEpoch);
}

template <std::size_t Size>
void RecordCandidatePerfSample(std::array<float, Size> &samples,
                               std::size_t &write, std::size_t &count,
                               float value)
{
    samples[write] = std::max(0.0f, value);
    write = (write + 1) % Size;
    if (count < Size)
        ++count;
}

void ResetNavCandidatePerfLocked()
{
    g_NavCandidatePerf = NavCandidatePerf{};
}

template <std::size_t Size>
float CandidatePerfPercentile(const std::array<float, Size> &samples,
                              std::size_t count, float percentile)
{
    if (count == 0)
        return 0.0f;
    std::vector<float> sorted(samples.begin(), samples.begin() + count);
    std::sort(sorted.begin(), sorted.end());
    std::size_t index = static_cast<std::size_t>(
        std::ceil(static_cast<float>(count) * percentile));
    if (index > 0)
        --index;
    if (index >= sorted.size())
        index = sorted.size() - 1;
    return sorted[index];
}

void HashLooseMapFile(std::uint64_t &hash, const char *gameDirectory,
                      const char *mapName, const char *extension)
{
    char path[1024];
    std::snprintf(path, sizeof(path), "%s/maps/%s.%s",
                  gameDirectory, mapName, extension);
#if defined(_WIN32)
    struct _stat64 info{};
    if (_stat64(path, &info) != 0)
        return;
#else
    struct stat info{};
    if (stat(path, &info) != 0)
        return;
#endif
    std::uint64_t fileSize = static_cast<std::uint64_t>(info.st_size);
    std::int64_t modified = static_cast<std::int64_t>(info.st_mtime);
    HashBytes(hash, extension, std::strlen(extension));
    HashBytes(hash, &fileSize, sizeof(fileSize));
    HashBytes(hash, &modified, sizeof(modified));
}

std::shared_ptr<AnneNavGraphMetadata> CaptureNavMetadata(
    const char *mapName, const char *cachePath, float maxFlowDistance,
    std::string &error)
{
    if (!g_TheNavAreas || !mapName || !cachePath)
    {
        error = "TheNavAreas or graph path is unavailable";
        return nullptr;
    }

    void *areaList = ReadField<void *>(g_TheNavAreas, 0);
    int areaCount = ReadField<int>(g_TheNavAreas, g_NavAreasCountOffset);
    if (!areaList || areaCount <= 0 || areaCount > kMaxSpatialPoints)
    {
        error = "invalid TheNavAreas vector";
        return nullptr;
    }

    auto metadata = std::make_shared<AnneNavGraphMetadata>();
    metadata->mapName = mapName;
    metadata->baseCachePath = cachePath;
    metadata->cachePath = cachePath;
    metadata->navIds.reserve(areaCount);
    metadata->centers.reserve(static_cast<std::size_t>(areaCount) * 3);
    metadata->flowDistances.reserve(areaCount);
    metadata->areaAttributes.reserve(areaCount);
    metadata->maxFlowDistance = maxFlowDistance;
    metadata->navAreasListPointer = reinterpret_cast<std::uintptr_t>(areaList);
    metadata->areaPointers.reserve(areaCount);

    std::uint64_t fingerprint = 1469598103934665603ull;
    HashBytes(fingerprint, mapName, std::strlen(mapName));
    HashBytes(fingerprint, &areaCount, sizeof(areaCount));
    char gameDirectory[1024] = "";
    engine->GetGameDir(gameDirectory, sizeof(gameDirectory));
    HashLooseMapFile(fingerprint, gameDirectory, mapName, "bsp");
    HashLooseMapFile(fingerprint, gameDirectory, mapName, "nav");
    for (int i = 0; i < areaCount; ++i)
    {
        void *area = ReadField<void *>(areaList, i * static_cast<int>(sizeof(void *)));
        if (!area)
        {
            error = "TheNavAreas contains a null area";
            return nullptr;
        }

        std::uint32_t id = ReadField<std::uint32_t>(area, g_NavAreaIdOffset);
        Vector center(
            ReadField<float>(area, g_NavAreaCenterOffset),
            ReadField<float>(area, g_NavAreaCenterOffset + 4),
            ReadField<float>(area, g_NavAreaCenterOffset + 8));
        std::uint32_t attributes = ReadField<std::uint32_t>(area, g_NavAreaAttributesOffset);
        metadata->navIds.push_back(id);
        metadata->centers.push_back(center.x);
        metadata->centers.push_back(center.y);
        metadata->centers.push_back(center.z);
        metadata->flowDistances.push_back(ReadField<float>(area, g_NavAreaFlowOffset));
        metadata->areaAttributes.push_back(attributes);
        metadata->areaPointers.push_back(reinterpret_cast<std::uintptr_t>(area));
        HashBytes(fingerprint, &id, sizeof(id));
        HashBytes(fingerprint, &center, sizeof(center));
        HashBytes(fingerprint, &attributes, sizeof(attributes));
    }
    metadata->fingerprint = fingerprint;
    return metadata;
}

void ResolveDynamicElevatorEntity(DynamicElevatorWatch &watch)
{
    if (!watch.pointer || !gamehelpers || !gpGlobals)
        return;

    CBaseEntity *resolved = nullptr;
    for (int index = gpGlobals->maxClients + 1; index < gpGlobals->maxEntities; ++index)
    {
        CBaseEntity *entity = gamehelpers->ReferenceToEntity(index);
        if (reinterpret_cast<std::uintptr_t>(entity) != watch.pointer)
            continue;
        const char *classname = gamehelpers->GetEntityClassname(entity);
        if (!classname || std::strcmp(classname, "func_elevator") != 0)
            return;
        resolved = entity;
        break;
    }
    if (!resolved)
        return;

    watch.entityReference = gamehelpers->EntityToBCompatRef(resolved);
    datamap_t *map = gamehelpers->GetDataMap(resolved);
    if (!map)
        return;

    auto resolveOffset = [map](const char *name) {
        sm_datatable_info_t info{};
        return gamehelpers->FindDataMapInfo(map, name, &info)
            ? info.actual_offset : -1;
    };
    watch.originOffset = resolveOffset("m_vecAbsOrigin");
    watch.velocityOffset = resolveOffset("m_vecAbsVelocity");
    watch.toggleStateOffset = resolveOffset("m_toggle_state");
}

void DiscoverDynamicNavState(NavGraphCapture &capture)
{
    std::size_t areaCount = capture.metadata->areaPointers.size();
    capture.dynamicAreaMask.assign(areaCount, 0);
    std::unordered_map<std::uintptr_t, std::size_t> elevatorToWatch;

    for (std::uint32_t index = 0; index < areaCount; ++index)
    {
        void *area = reinterpret_cast<void *>(capture.metadata->areaPointers[index]);
        std::uint32_t attributes = ReadField<std::uint32_t>(
            area, g_NavAreaAttributesOffset);
        void *elevator = ReadField<void *>(area, g_NavAreaElevatorOffset);
        if ((attributes & kNavMeshElevator) == 0 && !elevator)
            continue;

        capture.dynamicAreaMask[index] = 1;
        capture.dynamicAreaIndices.push_back(index);
        capture.topologyIssues |= AnneNavTopologyIssue_DynamicElevator;
        if (!elevator)
        {
            // NAV_MESH_ELEVATOR may be present while the engine does not expose
            // an elevator object for this stable state. The live directed
            // connections remain authoritative and are still watched.
            capture.topologyIssues |= AnneNavTopologyIssue_UnresolvedDynamicElevator;
            continue;
        }

        std::uintptr_t pointer = reinterpret_cast<std::uintptr_t>(elevator);
        auto inserted = elevatorToWatch.emplace(pointer, capture.elevators.size());
        if (inserted.second)
        {
            DynamicElevatorWatch watch;
            watch.pointer = pointer;
            capture.elevators.push_back(std::move(watch));
        }
        capture.elevators[inserted.first->second].areaIndices.push_back(index);
    }

    std::sort(capture.elevators.begin(), capture.elevators.end(),
              [&capture](const DynamicElevatorWatch &left,
                         const DynamicElevatorWatch &right) {
        std::uint32_t leftId = capture.metadata->navIds[left.areaIndices.front()];
        std::uint32_t rightId = capture.metadata->navIds[right.areaIndices.front()];
        return leftId < rightId;
    });
    for (DynamicElevatorWatch &watch : capture.elevators)
    {
        std::sort(watch.areaIndices.begin(), watch.areaIndices.end(),
                  [&capture](std::uint32_t left, std::uint32_t right) {
            return capture.metadata->navIds[left] < capture.metadata->navIds[right];
        });
        ResolveDynamicElevatorEntity(watch);
    }
}

std::uint32_t DynamicElevatorGroupKey(
    const AnneNavGraphMetadata &metadata,
    const std::vector<DynamicElevatorWatch> &watches,
    std::uintptr_t pointer)
{
    for (const DynamicElevatorWatch &watch : watches)
    {
        if (watch.pointer == pointer && !watch.areaIndices.empty())
            return metadata.navIds[watch.areaIndices.front()];
    }
    return std::numeric_limits<std::uint32_t>::max();
}

void HashLiveNavTarget(
    std::uint64_t &hash, void *target,
    const AnneNavGraphMetadata &metadata,
    const std::unordered_map<std::uintptr_t, std::uint32_t> &pointerToIndex)
{
    std::uintptr_t targetPointer = reinterpret_cast<std::uintptr_t>(target);
    std::uint32_t targetId = 0;
    if (target)
    {
        auto found = pointerToIndex.find(targetPointer);
        if (found != pointerToIndex.end())
        {
            targetId = metadata.navIds[found->second];
        }
        else
        {
            // Keep different unknown pointers distinguishable until the full
            // capture records the fatal unknown-area diagnostic.
            targetId = std::numeric_limits<std::uint32_t>::max();
            HashBytes(hash, &targetPointer, sizeof(targetPointer));
        }
    }
    HashBytes(hash, &targetId, sizeof(targetId));
}

void HashLiveFloorConnections(
    DynamicNavStateSample &sample, std::uint64_t &hash, void *area,
    const AnneNavGraphMetadata &metadata,
    const std::unordered_map<std::uintptr_t, std::uint32_t> &pointerToIndex)
{
    constexpr std::uint32_t floorKind = 0;
    for (int direction = 0; direction < 4; ++direction)
    {
        void *storage = ReadField<void *>(
            area, g_NavAreaConnectionsOffset + direction * 4);
        int count = storage ? ReadField<int>(storage, 0) : 0;
        HashBytes(hash, &floorKind, sizeof(floorKind));
        HashBytes(hash, &direction, sizeof(direction));
        HashBytes(hash, &count, sizeof(count));
        if (count < 0 || count > kMaxFloorConnections)
        {
            sample.topologyReadable = false;
            continue;
        }
        for (int slot = 0; slot < count; ++slot)
        {
            void *target = ReadField<void *>(storage, 4 + slot * 8);
            if (target)
                ++sample.floorConnections;
            HashLiveNavTarget(hash, target, metadata, pointerToIndex);
        }
    }
}

void HashLiveLadderConnections(
    DynamicNavStateSample &sample, std::uint64_t &hash, void *area,
    const AnneNavGraphMetadata &metadata,
    const std::unordered_map<std::uintptr_t, std::uint32_t> &pointerToIndex)
{
    constexpr std::uint32_t ladderKind = 1;
    for (int goingUp = 0; goingUp < 2; ++goingUp)
    {
        void *storage = ReadField<void *>(
            area, g_NavAreaLaddersOffset + (goingUp ? 0 : 4));
        int count = storage ? ReadField<int>(storage, 0) : 0;
        HashBytes(hash, &ladderKind, sizeof(ladderKind));
        HashBytes(hash, &goingUp, sizeof(goingUp));
        HashBytes(hash, &count, sizeof(count));
        if (count < 0 || count > kMaxLadderConnections)
        {
            sample.topologyReadable = false;
            continue;
        }
        for (int slot = 0; slot < count; ++slot)
        {
            void *ladder = ReadField<void *>(
                storage, 4 + slot * static_cast<int>(sizeof(void *)));
            bool validLadder = ladder != nullptr;
            HashBytes(hash, &validLadder, sizeof(validLadder));
            if (!validLadder)
            {
                sample.topologyReadable = false;
                continue;
            }

            if (goingUp)
            {
                const int endpointOffsets[] = {
                    g_LadderTopForwardOffset,
                    g_LadderTopLeftOffset,
                    g_LadderTopRightOffset,
                };
                for (int endpoint = 0; endpoint < 3; ++endpoint)
                {
                    HashBytes(hash, &endpoint, sizeof(endpoint));
                    void *target = ReadField<void *>(ladder, endpointOffsets[endpoint]);
                    if (target)
                        ++sample.ladderConnections;
                    HashLiveNavTarget(hash, target, metadata, pointerToIndex);
                }
            }
            else
            {
                constexpr int endpoint = 3;
                HashBytes(hash, &endpoint, sizeof(endpoint));
                void *target = ReadField<void *>(ladder, g_LadderBottomOffset);
                if (target)
                    ++sample.ladderConnections;
                HashLiveNavTarget(hash, target, metadata, pointerToIndex);
            }
        }
    }
}

std::uint64_t HashLiveAreaTopology(
    DynamicNavStateSample &sample, void *area, std::uint32_t row,
    const AnneNavGraphMetadata &metadata,
    const std::vector<DynamicElevatorWatch> &watches,
    const std::unordered_map<std::uintptr_t, std::uint32_t> &pointerToIndex)
{
    std::uint64_t hash = 1469598103934665603ull;
    std::uint32_t attributes = ReadField<std::uint32_t>(
        area, g_NavAreaAttributesOffset);
    void *elevator = ReadField<void *>(area, g_NavAreaElevatorOffset);
    std::uint32_t navId = metadata.navIds[row];
    HashBytes(hash, &navId, sizeof(navId));
    HashLiveFloorConnections(sample, hash, area, metadata, pointerToIndex);
    HashLiveLadderConnections(sample, hash, area, metadata, pointerToIndex);

    bool dynamicArea = (attributes & kNavMeshElevator) != 0 || elevator;
    HashBytes(hash, &dynamicArea, sizeof(dynamicArea));
    if (dynamicArea)
    {
        std::uint32_t elevatorBit = attributes & kNavMeshElevator;
        std::uint32_t groupKey = DynamicElevatorGroupKey(
            metadata, watches, reinterpret_cast<std::uintptr_t>(elevator));
        HashBytes(hash, &elevatorBit, sizeof(elevatorBit));
        HashBytes(hash, &groupKey, sizeof(groupKey));
    }
    return hash;
}

void HashDynamicEntities(
    DynamicNavStateSample &sample, const AnneNavGraphMetadata &metadata,
    const std::vector<DynamicElevatorWatch> &watches)
{
    std::uint64_t hash = 1469598103934665603ull;
    for (const DynamicElevatorWatch &watch : watches)
    {
        std::uint32_t memberCount = static_cast<std::uint32_t>(watch.areaIndices.size());
        HashBytes(hash, &memberCount, sizeof(memberCount));
        for (std::uint32_t index : watch.areaIndices)
        {
            std::uint32_t navId = metadata.navIds[index];
            HashBytes(hash, &navId, sizeof(navId));
        }

        CBaseEntity *entity = watch.entityReference >= 0
            ? gamehelpers->ReferenceToEntity(watch.entityReference) : nullptr;
        bool resolved = entity && watch.originOffset >= 0 &&
            reinterpret_cast<std::uintptr_t>(entity) == watch.pointer;
        sample.entitiesResolved = sample.entitiesResolved && resolved;
        HashBytes(hash, &resolved, sizeof(resolved));
        if (!resolved)
            continue;

        Vector origin(
            ReadField<float>(entity, watch.originOffset),
            ReadField<float>(entity, watch.originOffset + 4),
            ReadField<float>(entity, watch.originOffset + 8));
        std::int32_t quantizedOrigin[3] = {
            static_cast<std::int32_t>(std::lround(origin.x)),
            static_cast<std::int32_t>(std::lround(origin.y)),
            static_cast<std::int32_t>(std::lround(origin.z)),
        };
        HashBytes(hash, quantizedOrigin, sizeof(quantizedOrigin));
        if (watch.velocityOffset >= 0)
        {
            Vector velocity(
                ReadField<float>(entity, watch.velocityOffset),
                ReadField<float>(entity, watch.velocityOffset + 4),
                ReadField<float>(entity, watch.velocityOffset + 8));
            bool moving = velocity.LengthSqr() > 1.0f;
            sample.moving = sample.moving || moving;
            HashBytes(hash, &moving, sizeof(moving));
        }
        if (watch.toggleStateOffset >= 0)
        {
            int toggleState = ReadField<int>(entity, watch.toggleStateOffset);
            HashBytes(hash, &toggleState, sizeof(toggleState));
        }
    }
    sample.entityFingerprint = hash;
}

DynamicNavStateSample ComputeDynamicNavState(
    const AnneNavGraphMetadata &metadata,
    const std::vector<DynamicElevatorWatch> &watches,
    const std::unordered_map<std::uintptr_t, std::uint32_t> &pointerToIndex)
{
    DynamicNavStateSample sample;
    sample.fingerprint = 1469598103934665603ull;
    if (!g_TheNavAreas)
    {
        sample.areaListValid = false;
        return sample;
    }

    void *areaList = ReadField<void *>(g_TheNavAreas, 0);
    int areaCount = ReadField<int>(g_TheNavAreas, g_NavAreasCountOffset);
    sample.areaListValid = areaList && areaCount > 0 &&
        static_cast<std::size_t>(areaCount) == metadata.areaPointers.size() &&
        reinterpret_cast<std::uintptr_t>(areaList) == metadata.navAreasListPointer;
    sample.areaCount = areaCount > 0 ? static_cast<std::uint32_t>(areaCount) : 0;
    HashBytes(sample.fingerprint, &areaCount, sizeof(areaCount));
    if (!sample.areaListValid)
    {
        std::uintptr_t listPointer = reinterpret_cast<std::uintptr_t>(areaList);
        HashBytes(sample.fingerprint, &listPointer, sizeof(listPointer));
        return sample;
    }

    sample.areaFingerprints.resize(static_cast<std::size_t>(areaCount));
    for (int row = 0; row < areaCount; ++row)
    {
        void *area = ReadField<void *>(
            areaList, row * static_cast<int>(sizeof(void *)));
        if (reinterpret_cast<std::uintptr_t>(area) != metadata.areaPointers[row])
        {
            sample.areaListValid = false;
            HashBytes(sample.fingerprint, &row, sizeof(row));
            return sample;
        }
        std::uint64_t areaFingerprint = HashLiveAreaTopology(
            sample, area, static_cast<std::uint32_t>(row), metadata,
            watches, pointerToIndex);
        sample.areaFingerprints[row] = areaFingerprint;
        HashBytes(sample.fingerprint, &areaFingerprint, sizeof(areaFingerprint));
    }
    HashDynamicEntities(sample, metadata, watches);
    HashBytes(sample.fingerprint, &sample.entityFingerprint,
              sizeof(sample.entityFingerprint));
    return sample;
}

const char *UnknownConnectionKindName(NavUnknownConnectionKind kind)
{
    switch (kind)
    {
        case NavUnknownConnectionKind::Floor: return "floor";
        case NavUnknownConnectionKind::LadderTopForward: return "ladder_top_forward";
        case NavUnknownConnectionKind::LadderTopLeft: return "ladder_top_left";
        case NavUnknownConnectionKind::LadderTopRight: return "ladder_top_right";
        case NavUnknownConnectionKind::LadderBottom: return "ladder_bottom";
    }
    return "unknown";
}

void RecordUnknownArea(NavGraphCapture &capture, std::uint32_t from,
                       void *target, NavUnknownConnectionKind kind,
                       int direction, int slot)
{
    ++capture.unknownAreaCount;
    if (capture.unknownAreaSamples.size() >= kUnknownAreaSampleCap)
        return;

    NavUnknownAreaSample sample;
    sample.sourceIndex = from;
    if (from < capture.metadata->navIds.size())
        sample.sourceNavId = capture.metadata->navIds[from];
    sample.targetPointer = reinterpret_cast<std::uintptr_t>(target);
    sample.kind = kind;
    sample.direction = direction;
    sample.slot = slot;
    capture.unknownAreaSamples.push_back(sample);
}

bool AppendTopologyEdge(NavGraphCapture &capture, std::uint32_t from,
                        void *target, AnneNavEdgeType type,
                        NavUnknownConnectionKind kind, int direction, int slot)
{
    if (!target)
        return true;
    auto found = capture.pointerToIndex.find(reinterpret_cast<std::uintptr_t>(target));
    if (found == capture.pointerToIndex.end())
    {
        capture.complete = false;
        capture.topologyIssues |= AnneNavTopologyIssue_UnknownArea;
        RecordUnknownArea(capture, from, target, kind, direction, slot);
        return false;
    }
    if (found->second != from)
        capture.edges.push_back({from, found->second, type});
    return true;
}

void CaptureConnectionStorage(NavGraphCapture &capture, std::uint32_t from,
                              void *storage, int stride, int maxCount,
                              AnneNavEdgeType type, int direction)
{
    if (!storage)
        return;
    int count = ReadField<int>(storage, 0);
    if (count < 0 || count > maxCount)
    {
        capture.complete = false;
        capture.topologyIssues |= type == AnneNavEdgeType::Ladder
            ? AnneNavTopologyIssue_InvalidLadderStorage
            : AnneNavTopologyIssue_InvalidFloorStorage;
        return;
    }
    for (int i = 0; i < count; ++i)
    {
        void *target = ReadField<void *>(storage, 4 + i * stride);
        AppendTopologyEdge(capture, from, target, type,
                           NavUnknownConnectionKind::Floor, direction, i);
    }
}

void CaptureLadderStorage(NavGraphCapture &capture, std::uint32_t from,
                          void *storage, bool goingUp)
{
    if (!storage)
        return;
    int count = ReadField<int>(storage, 0);
    if (count < 0 || count > kMaxLadderConnections)
    {
        capture.complete = false;
        capture.topologyIssues |= AnneNavTopologyIssue_InvalidLadderStorage;
        return;
    }
    for (int i = 0; i < count; ++i)
    {
        void *ladder = ReadField<void *>(storage, 4 + i * static_cast<int>(sizeof(void *)));
        if (!ladder)
        {
            capture.complete = false;
            capture.topologyIssues |= AnneNavTopologyIssue_InvalidLadderStorage;
            continue;
        }
        if (goingUp)
        {
            AppendTopologyEdge(capture, from,
                               ReadField<void *>(ladder, g_LadderTopForwardOffset),
                               AnneNavEdgeType::Ladder,
                               NavUnknownConnectionKind::LadderTopForward, -1, i);
            AppendTopologyEdge(capture, from,
                               ReadField<void *>(ladder, g_LadderTopLeftOffset),
                               AnneNavEdgeType::Ladder,
                               NavUnknownConnectionKind::LadderTopLeft, -1, i);
            AppendTopologyEdge(capture, from,
                               ReadField<void *>(ladder, g_LadderTopRightOffset),
                               AnneNavEdgeType::Ladder,
                               NavUnknownConnectionKind::LadderTopRight, -1, i);
        }
        else
        {
            AppendTopologyEdge(capture, from,
                               ReadField<void *>(ladder, g_LadderBottomOffset),
                               AnneNavEdgeType::Ladder,
                               NavUnknownConnectionKind::LadderBottom, -1, i);
        }
    }
}

void CaptureAreaHidingSpots(NavGraphCapture &capture, std::uint32_t index, void *area)
{
    if (g_NavAreaHidingSpotsOffset < 0 || g_HidingSpotPosOffset < 0 ||
        g_HidingSpotFlagsOffset < 0 || !area)
    {
        return;
    }

    void *storage = ReadField<void *>(area, g_NavAreaHidingSpotsOffset);
    if (!storage)
        return;

    int count = ReadField<int>(storage, 0);
    if (count <= 0 || count > kMaxAreaHidingSpots)
        return;

    const float cx = capture.metadata->centers[static_cast<std::size_t>(index) * 3];
    const float cy = capture.metadata->centers[static_cast<std::size_t>(index) * 3 + 1];
    const float cz = capture.metadata->centers[static_cast<std::size_t>(index) * 3 + 2];

    for (int i = 0; i < count; ++i)
    {
        void *spot = ReadField<void *>(
            storage, 4 + i * static_cast<int>(sizeof(void *)));
        if (!spot)
            continue;
        float sx = ReadField<float>(spot, g_HidingSpotPosOffset);
        float sy = ReadField<float>(spot, g_HidingSpotPosOffset + 4);
        float sz = ReadField<float>(spot, g_HidingSpotPosOffset + 8);
        if (!std::isfinite(sx) || !std::isfinite(sy) || !std::isfinite(sz))
            continue;
        float dx = sx - cx;
        float dy = sy - cy;
        float dz = sz - cz;
        if (dx * dx + dy * dy + dz * dz > 4096.0f * 4096.0f)
            continue;
        std::uint8_t flags = ReadField<std::uint8_t>(spot, g_HidingSpotFlagsOffset);
        capture.metadata->hidingSpots.push_back({index, sx, sy, sz, flags});
    }
}

void CaptureAreaTopology(NavGraphCapture &capture, std::uint32_t index)
{
    void *area = reinterpret_cast<void *>(capture.metadata->areaPointers[index]);
    for (int direction = 0; direction < 4; ++direction)
    {
        CaptureConnectionStorage(
            capture, index,
            ReadField<void *>(area, g_NavAreaConnectionsOffset + direction * 4),
            8, kMaxFloorConnections, AnneNavEdgeType::Floor, direction);
    }
    CaptureLadderStorage(capture, index,
                         ReadField<void *>(area, g_NavAreaLaddersOffset), true);
    CaptureLadderStorage(capture, index,
                         ReadField<void *>(area, g_NavAreaLaddersOffset + 4), false);
    CaptureAreaHidingSpots(capture, index, area);

    if ((ReadField<std::uint32_t>(area, g_NavAreaAttributesOffset)
            & kNavMeshElevator) != 0
        || ReadField<void *>(area, g_NavAreaElevatorOffset))
    {
        // Stable elevator states use their live directed floor connections. The
        // issue bit keeps monitoring/variant diagnostics active without making
        // an otherwise valid snapshot incomplete.
        capture.topologyIssues |= AnneNavTopologyIssue_DynamicElevator;
    }
}

void ClearReachabilityState()
{
    g_ReachabilityCache.clear();
    g_PendingReachability.clear();
    g_ReachabilityInFlight.clear();
    g_NavCandidateCache.clear();
    g_PendingNavCandidates.clear();
    g_NavCandidateInFlight.clear();
    g_BlockedSnapshot.clear();
    g_BlockedSnapshotTime = -1000.0f;
    g_BlockedSnapshotGeneration = 0;
    g_BlockedSnapshotIgnoreNavBlockers = false;
    g_BlockedSnapshotValid = false;
    g_BlockedSnapshotTeam = -1;
    g_BlockedSnapshotBlockedCount = 0;
    ++g_BlockedStateVersion;
}

void InstallDynamicNavMonitor(
    NavGraphCapture &capture,
    const DynamicNavStateSample &sample,
    bool dirty)
{
    g_DynamicNav.watching = true;
    g_DynamicNav.hasDynamicAreas = !capture.dynamicAreaIndices.empty();
    g_DynamicNav.dirty = dirty;
    g_DynamicNav.moving = sample.moving;
    g_DynamicNav.entitiesResolved = sample.entitiesResolved;
    g_DynamicNav.areaListValid = sample.areaListValid;
    g_DynamicNav.topologyReadable = sample.topologyReadable;
    g_DynamicNav.areaCount = sample.areaCount;
    g_DynamicNav.floorConnections = sample.floorConnections;
    g_DynamicNav.ladderConnections = sample.ladderConnections;
    g_DynamicNav.entityFingerprint = sample.entityFingerprint;
    g_DynamicNav.topologyPollCursor = 0;
    g_DynamicNav.areaFingerprints = sample.areaFingerprints;
    g_DynamicNav.rawFingerprint = sample.fingerprint;
    if (!dirty)
        g_DynamicNav.capturedFingerprint = sample.fingerprint;
    g_DynamicNav.lastChangeAt = SteadySeconds();
    g_DynamicNav.nextPollAt = g_DynamicNav.lastChangeAt +
        (dirty ? kDynamicNavWarmPollSeconds : kDynamicNavIdlePollSeconds);
    g_DynamicNav.dynamicAreaIndices = std::move(capture.dynamicAreaIndices);
    g_DynamicNav.elevators = std::move(capture.elevators);
    g_DynamicNav.pointerToIndex = std::move(capture.pointerToIndex);
}

void InvalidateDynamicNavGraph(const DynamicNavStateSample &sample, double now)
{
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        g_NavGraphGeneration.fetch_add(1, std::memory_order_acq_rel);
        g_MainThreadNavGraph = nullptr;
        g_NavGraph.reset();
        g_PendingNavGraph.reset();
        g_NavCapture.reset();
        ClearReachabilityState();
        g_NavGraphCacheHit = false;
        g_NavGraphError = "directed Nav topology changed; waiting for a stable state";
        g_DynamicNav.dirty = true;
        g_DynamicNav.rawFingerprint = sample.fingerprint;
        g_DynamicNav.moving = sample.moving;
        g_DynamicNav.entitiesResolved = sample.entitiesResolved;
        g_DynamicNav.areaListValid = sample.areaListValid;
        g_DynamicNav.topologyReadable = sample.topologyReadable;
        g_DynamicNav.areaCount = sample.areaCount;
        g_DynamicNav.floorConnections = sample.floorConnections;
        g_DynamicNav.ladderConnections = sample.ladderConnections;
        g_DynamicNav.entityFingerprint = sample.entityFingerprint;
        g_DynamicNav.lastChangeAt = now;
        ++g_DynamicNav.epoch;
        ++g_DynamicNav.changes;
    }
    g_Workers.ClearPending();
    g_PathCache.clear();
    g_PathCacheEpoch = -1;
    g_NavGraphState.store(kNavGraphDynamicWait);
}

void StartDynamicNavRebuild(double now)
{
    std::shared_ptr<AnneNavGraphMetadata> previous;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        previous = g_NavMetadata;
    }
    if (!previous)
        return;

    std::string error;
    std::shared_ptr<AnneNavGraphMetadata> metadata = CaptureNavMetadata(
        previous->mapName.c_str(), previous->baseCachePath.c_str(),
        previous->maxFlowDistance, error);
    if (!metadata)
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        g_NavGraphError = "dynamic Nav metadata recapture failed: " + error;
        g_DynamicNav.lastChangeAt = now;
        return;
    }

    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        g_NavMetadata = std::move(metadata);
        g_NavGraphForceRebuild = false;
        g_NavUnknownAreaCount = 0;
        g_NavUnknownAreaSamples.clear();
        ++g_DynamicNav.rebuilds;
    }
    g_NavGraphState.store(kNavGraphNeedBuild);
}

void PollDynamicNavState(bool warm)
{
    int state = g_NavGraphState.load();
    if (!g_DynamicNav.watching ||
        (state != kNavGraphReady && state != kNavGraphReadyPending &&
         state != kNavGraphDynamicWait))
    {
        return;
    }

    double now = SteadySeconds();
    if (now < g_DynamicNav.nextPollAt)
        return;
    double interval = g_DynamicNav.dirty || warm
        ? kDynamicNavWarmPollSeconds : kDynamicNavIdlePollSeconds;
    g_DynamicNav.nextPollAt = now + interval;

    std::shared_ptr<AnneNavGraphMetadata> metadata;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        metadata = g_NavMetadata;
    }
    if (!metadata)
        return;

    double pollStart = SteadySeconds();
    DynamicNavStateSample sample;
    sample.fingerprint = g_DynamicNav.rawFingerprint;
    sample.areaCount = g_DynamicNav.areaCount;
    sample.floorConnections = g_DynamicNav.floorConnections;
    sample.ladderConnections = g_DynamicNav.ladderConnections;
    sample.topologyReadable = g_DynamicNav.topologyReadable;
    HashDynamicEntities(sample, *metadata, g_DynamicNav.elevators);

    void *areaList = g_TheNavAreas ? ReadField<void *>(g_TheNavAreas, 0) : nullptr;
    int areaCount = g_TheNavAreas
        ? ReadField<int>(g_TheNavAreas, g_NavAreasCountOffset) : 0;
    bool areaListShapeValid = areaList && areaCount > 0 &&
        static_cast<std::size_t>(areaCount) == metadata->areaPointers.size() &&
        static_cast<std::size_t>(areaCount) == g_DynamicNav.areaFingerprints.size() &&
        reinterpret_cast<std::uintptr_t>(areaList) == metadata->navAreasListPointer;
    sample.areaListValid = g_DynamicNav.areaListValid && areaListShapeValid;

    bool topologyChanged = false;
    // Elevator transitions may rewrite live connection storage. The entity
    // state already keeps the graph invalid while moving; inspect edges only
    // after the mechanism stops so no transient engine pointer is dereferenced.
    if (sample.areaListValid && !sample.moving)
    {
        std::size_t count = static_cast<std::size_t>(areaCount);
        std::size_t batch = std::min(kTopologyPollBatchAreas, count);
        std::size_t cursor = g_DynamicNav.topologyPollCursor % count;
        for (std::size_t scanned = 0; scanned < batch; ++scanned)
        {
            std::size_t row = (cursor + scanned) % count;
            void *area = ReadField<void *>(
                areaList, static_cast<int>(row * sizeof(void *)));
            if (reinterpret_cast<std::uintptr_t>(area) != metadata->areaPointers[row])
            {
                sample.areaListValid = false;
                topologyChanged = true;
                break;
            }

            DynamicNavStateSample areaSample;
            std::uint64_t areaFingerprint = HashLiveAreaTopology(
                areaSample, area, static_cast<std::uint32_t>(row), *metadata,
                g_DynamicNav.elevators, g_DynamicNav.pointerToIndex);
            if (!areaSample.topologyReadable)
                sample.topologyReadable = false;
            if (areaFingerprint == g_DynamicNav.areaFingerprints[row])
                continue;

            g_DynamicNav.areaFingerprints[row] = areaFingerprint;
            HashBytes(sample.fingerprint, &row, sizeof(row));
            HashBytes(sample.fingerprint, &areaFingerprint, sizeof(areaFingerprint));
            topologyChanged = true;
        }
        g_DynamicNav.topologyPollCursor = (cursor + batch) % count;
    }
    else if (g_DynamicNav.areaListValid && !areaListShapeValid)
    {
        sample.fingerprint = 1469598103934665603ull;
        topologyChanged = true;
        std::uintptr_t listPointer = reinterpret_cast<std::uintptr_t>(areaList);
        HashBytes(sample.fingerprint, &listPointer, sizeof(listPointer));
        HashBytes(sample.fingerprint, &areaCount, sizeof(areaCount));
    }

    bool entityChanged = sample.entityFingerprint != g_DynamicNav.entityFingerprint;
    if (entityChanged)
        HashBytes(sample.fingerprint, &sample.entityFingerprint,
                  sizeof(sample.entityFingerprint));
    float pollMs = static_cast<float>((SteadySeconds() - pollStart) * 1000.0);
    g_DynamicNav.pollLastMs = pollMs;
    g_DynamicNav.pollMaxMs = std::max(g_DynamicNav.pollMaxMs, pollMs);
    ++g_DynamicNav.pollSamples;
    g_DynamicNav.areaCount = sample.areaCount;
    g_DynamicNav.floorConnections = sample.floorConnections;
    g_DynamicNav.ladderConnections = sample.ladderConnections;

    bool changed = topologyChanged || entityChanged ||
        sample.fingerprint != g_DynamicNav.rawFingerprint ||
        sample.moving != g_DynamicNav.moving ||
        sample.entitiesResolved != g_DynamicNav.entitiesResolved ||
        sample.areaListValid != g_DynamicNav.areaListValid ||
        sample.topologyReadable != g_DynamicNav.topologyReadable;
    if (changed)
    {
        g_DynamicNav.rawFingerprint = sample.fingerprint;
        g_DynamicNav.moving = sample.moving;
        g_DynamicNav.entitiesResolved = sample.entitiesResolved;
        g_DynamicNav.areaListValid = sample.areaListValid;
        g_DynamicNav.topologyReadable = sample.topologyReadable;
        g_DynamicNav.entityFingerprint = sample.entityFingerprint;
        g_DynamicNav.lastChangeAt = now;
        if (!g_DynamicNav.dirty)
            InvalidateDynamicNavGraph(sample, now);
    }

    if (g_DynamicNav.dirty && !sample.moving &&
        now - g_DynamicNav.lastChangeAt >= kDynamicNavStableSeconds)
    {
        StartDynamicNavRebuild(now);
    }
}

void PublishPendingResults()
{
    std::lock_guard<std::mutex> lock(g_GraphMutex);
    if (g_PendingNavGraph)
    {
        g_NavGraph = std::move(g_PendingNavGraph);
        g_MainThreadNavGraph = g_NavGraph.get();
        g_SurvivorFieldLastTriggerAt = 0.0;
        ClearReachabilityState();
        g_PathCache.clear();
        g_NavGraphState.store(kNavGraphReady, std::memory_order_release);
    }
    for (std::shared_ptr<ReachabilityResult> &result : g_PendingReachability)
    {
        g_ReachabilityInFlight.erase(
            std::remove_if(g_ReachabilityInFlight.begin(), g_ReachabilityInFlight.end(),
                           [&result](const ReachabilityRequest &request) {
                               return request.serial == result->serial;
                           }),
            g_ReachabilityInFlight.end());
        g_ReachabilityCache.erase(
            std::remove_if(g_ReachabilityCache.begin(), g_ReachabilityCache.end(),
                           [&result](const std::shared_ptr<ReachabilityResult> &cached) {
                               return cached->targetId == result->targetId &&
                                      cached->team == result->team &&
                                      cached->ignoreNavBlockers == result->ignoreNavBlockers &&
                                      cached->blockedEpoch == result->blockedEpoch &&
                                      cached->maxDistance <= result->maxDistance;
                           }),
            g_ReachabilityCache.end());
        g_ReachabilityCache.push_back(std::move(result));
    }
    g_PendingReachability.clear();
    while (g_ReachabilityCache.size() > 16)
        g_ReachabilityCache.erase(g_ReachabilityCache.begin());

    for (std::shared_ptr<NavCandidateResult> &result : g_PendingNavCandidates)
    {
        g_NavCandidateInFlight.erase(
            std::remove_if(g_NavCandidateInFlight.begin(), g_NavCandidateInFlight.end(),
                           [&result](const NavCandidateRequest &request) {
                               return request.serial == result->serial;
                           }),
            g_NavCandidateInFlight.end());

        bool stale = result->generation != g_NavGraphGeneration.load() ||
                     result->survivorSpatialKey != g_SurvivorSpatialKey ||
                     result->navAttrFilter != NavAttrFilterEnabled() ||
                     result->blockedEpoch != g_BlockedStateVersion;
        if (stale)
        {
            ++g_NavCandidatePerf.staleDrops;
            continue;
        }

        for (std::shared_ptr<ReachabilityResult> &derived : result->derivedReachability)
        {
            if (!derived || derived->generation != g_NavGraphGeneration.load() ||
                derived->blockedEpoch != g_BlockedStateVersion)
                continue;
            bool coveredByPopulated = false;
            for (const std::shared_ptr<ReachabilityResult> &cached : g_ReachabilityCache)
            {
                if (cached->generation == derived->generation &&
                    cached->targetId == derived->targetId &&
                    cached->team == derived->team &&
                    cached->ignoreNavBlockers == derived->ignoreNavBlockers &&
                    cached->blockedEpoch == derived->blockedEpoch &&
                    cached->maxDistance + 0.01f >= derived->maxDistance &&
                    cached->reachablePopulated)
                {
                    coveredByPopulated = true;
                    break;
                }
            }
            if (coveredByPopulated)
                continue;
            g_ReachabilityCache.erase(
                std::remove_if(
                    g_ReachabilityCache.begin(), g_ReachabilityCache.end(),
                    [&derived](const std::shared_ptr<ReachabilityResult> &cached) {
                        return cached->targetId == derived->targetId &&
                               cached->team == derived->team &&
                               cached->ignoreNavBlockers == derived->ignoreNavBlockers &&
                               cached->blockedEpoch == derived->blockedEpoch &&
                               cached->maxDistance <= derived->maxDistance;
                    }),
                g_ReachabilityCache.end());
            g_ReachabilityCache.push_back(std::move(derived));
        }
        result->derivedReachability.clear();
        while (g_ReachabilityCache.size() > 16)
            g_ReachabilityCache.erase(g_ReachabilityCache.begin());

        g_NavCandidateCache.erase(
            std::remove_if(g_NavCandidateCache.begin(), g_NavCandidateCache.end(),
                           [&result](const std::shared_ptr<NavCandidateResult> &cached) {
                               return cached->teamSnapshot == result->teamSnapshot &&
                                      TeamTargetsEqual(cached->targetClients,
                                                       cached->targetNavIds,
                                                       result->targetClients,
                                                       result->targetNavIds) &&
                                      cached->survivorSpatialKey == result->survivorSpatialKey &&
                                      cached->blockedEpoch == result->blockedEpoch &&
                                      cached->minSurvivorDistance == result->minSurvivorDistance &&
                                      cached->targetEyeZ == result->targetEyeZ &&
                                      cached->highGroundMinHeight == result->highGroundMinHeight &&
                                      cached->highGroundDistanceScale == result->highGroundDistanceScale &&
                                      cached->maxPathDistance <= result->maxPathDistance;
                           }),
            g_NavCandidateCache.end());
        RecordCandidatePerfSample(
            g_NavCandidatePerf.buildMs, g_NavCandidatePerf.buildWrite,
            g_NavCandidatePerf.buildCount, result->buildMs);
        ++g_NavCandidatePerf.published;
        g_NavCandidatePerf.lastCandidateCount =
            static_cast<int>(result->areaIndices.size());
        g_NavCandidateCache.push_back(std::move(result));
    }
    g_PendingNavCandidates.clear();
    while (g_NavCandidateCache.size() > kCandidateCacheLimit)
        g_NavCandidateCache.erase(g_NavCandidateCache.begin());
}

void QueueGraphLoadOrBuild(std::shared_ptr<AnneNavGraphMetadata> metadata,
                           std::vector<AnneNavGraphInputEdge> edges,
                           bool complete, bool forceRebuild,
                           std::uint64_t generation)
{
    bool queued = g_Workers.Enqueue(
        [metadata = std::move(metadata), edges = std::move(edges), complete,
         forceRebuild, generation]() mutable {
            if (g_NavGraphGeneration.load() != generation)
                return;

            std::uint64_t fingerprint = AnneComputeNavTopologyFingerprint(
                metadata->fingerprint, edges, metadata->topologyIssues,
                metadata->dynamicStateFingerprint);
            const std::string &basePath = metadata->baseCachePath.empty()
                ? metadata->cachePath : metadata->baseCachePath;
            std::string cachePath = AnneNavGraphVariantCachePath(
                basePath, fingerprint);
            {
                std::lock_guard<std::mutex> lock(g_GraphMutex);
                if (g_NavGraphGeneration.load() != generation)
                    return;
                metadata->fingerprint = fingerprint;
                metadata->cachePath = std::move(cachePath);
            }
            std::string error;
            std::shared_ptr<AnneNavGraph> graph;
            bool cacheHit = false;
            if (!forceRebuild)
            {
                graph = AnneLoadNavGraph(*metadata, error);
                cacheHit = graph != nullptr;
            }
            if (!graph)
            {
                error.clear();
                graph = AnneBuildNavGraph(
                    *metadata, std::move(edges), complete, error);
            }
            if (!graph)
            {
                {
                    std::lock_guard<std::mutex> lock(g_GraphMutex);
                    if (g_NavGraphGeneration.load() != generation)
                        return;
                    g_NavGraphError = error;
                    g_NavGraphState.store(kNavGraphFailed);
                }
                return;
            }
            if (g_NavGraphGeneration.load() != generation)
                return;

            std::string saveError;
            std::string temporaryPath;
            bool staged = false;
            if (!cacheHit)
            {
                staged = AnneStageNavGraphCache(
                    *graph, metadata->cachePath, temporaryPath, saveError);
                if (g_NavGraphGeneration.load() != generation)
                {
                    AnneDiscardNavGraphCache(temporaryPath);
                    return;
                }
            }

            bool stale = false;
            {
                std::lock_guard<std::mutex> lock(g_GraphMutex);
                stale = g_NavGraphGeneration.load() != generation;
                if (!stale)
                {
                    if (!cacheHit && staged)
                        AnnePublishNavGraphCache(
                            temporaryPath, metadata->cachePath, saveError);
                    temporaryPath.clear();
                }
                if (!stale)
                {
                    g_PendingNavGraph = std::move(graph);
                    g_NavGraphCacheHit = cacheHit;
                    if (cacheHit && metadata->dynamicStateFingerprint != 0)
                        ++g_DynamicNav.cacheLoads;
                    g_NavGraphError = cacheHit ? std::string() : saveError;
                    g_NavGraphState.store(kNavGraphReadyPending);
                }
            }
            if (stale)
                AnneDiscardNavGraphCache(temporaryPath);
        });
    if (!queued)
    {
        SetGraphError("Nav graph worker queue is full");
        g_NavGraphState.store(kNavGraphFailed);
    }
}

void PumpNavGraph(bool dynamicWarm = false)
{
    PollDynamicNavState(dynamicWarm);
    PublishPendingResults();
    int state = g_NavGraphState.load();
    if (state == kNavGraphNeedBuild)
    {
        std::shared_ptr<AnneNavGraphMetadata> metadata;
        {
            std::lock_guard<std::mutex> lock(g_GraphMutex);
            metadata = g_NavMetadata;
        }
        if (!metadata)
        {
            SetGraphError("Nav graph metadata disappeared before build");
            g_NavGraphState.store(kNavGraphFailed);
            return;
        }

        auto capture = std::make_unique<NavGraphCapture>();
        capture->metadata = metadata;
        capture->forceRebuild = g_NavGraphForceRebuild;
        capture->pointerToIndex.reserve(metadata->areaPointers.size() * 2);
        capture->edges.reserve(metadata->areaPointers.size() * 6);
        for (std::uint32_t i = 0; i < metadata->areaPointers.size(); ++i)
            capture->pointerToIndex.emplace(metadata->areaPointers[i], i);
        DiscoverDynamicNavState(*capture);
        capture->dynamicStateAtStart = ComputeDynamicNavState(
            *metadata, capture->elevators, capture->pointerToIndex);
        g_NavCapture = std::move(capture);
        g_NavGraphState.store(kNavGraphBuilding);
        state = kNavGraphBuilding;
    }

    if (state != kNavGraphBuilding || !g_NavCapture)
        return;

    std::size_t end = std::min(g_NavCapture->cursor + kNavSnapshotBatchAreas,
                               g_NavCapture->metadata->areaPointers.size());
    while (g_NavCapture->cursor < end)
    {
        CaptureAreaTopology(*g_NavCapture,
                            static_cast<std::uint32_t>(g_NavCapture->cursor));
        ++g_NavCapture->cursor;
    }
    if (g_NavCapture->cursor < g_NavCapture->metadata->areaPointers.size())
        return;

    DynamicNavStateSample dynamicStateAtEnd = ComputeDynamicNavState(
        *g_NavCapture->metadata, g_NavCapture->elevators,
        g_NavCapture->pointerToIndex);
    bool topologyUnstable =
        dynamicStateAtEnd.fingerprint !=
            g_NavCapture->dynamicStateAtStart.fingerprint ||
        dynamicStateAtEnd.moving || !dynamicStateAtEnd.areaListValid;
    if (topologyUnstable)
    {
        InstallDynamicNavMonitor(*g_NavCapture, dynamicStateAtEnd, true);
        g_NavGraphError = "directed Nav topology changed during capture; waiting for stability";
        g_NavCapture.reset();
        g_NavGraphState.store(kNavGraphDynamicWait);
        return;
    }

    std::uint64_t generation = g_NavGraphGeneration.load();
    std::shared_ptr<AnneNavGraphMetadata> metadata = g_NavCapture->metadata;
    std::vector<AnneNavGraphInputEdge> edges = std::move(g_NavCapture->edges);
    bool complete = g_NavCapture->complete;
    bool forceRebuild = g_NavCapture->forceRebuild;
    metadata->topologyIssues = g_NavCapture->topologyIssues;
    if (!g_NavCapture->dynamicAreaIndices.empty() &&
        !dynamicStateAtEnd.entitiesResolved)
    {
        // Entity resolution is an optional early movement signal. A complete
        // directed-edge capture remains protected by the all-area fingerprint.
        metadata->topologyIssues |= AnneNavTopologyIssue_UnresolvedDynamicElevator;
    }
    metadata->dynamicStateFingerprint = g_NavCapture->dynamicAreaIndices.empty()
        ? 0 : dynamicStateAtEnd.fingerprint;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        if (g_NavGraphGeneration.load() == generation)
        {
            g_NavUnknownAreaCount = g_NavCapture->unknownAreaCount;
            g_NavUnknownAreaSamples = g_NavCapture->unknownAreaSamples;
        }
    }
    InstallDynamicNavMonitor(*g_NavCapture, dynamicStateAtEnd, false);
    g_NavCapture.reset();
    QueueGraphLoadOrBuild(
        std::move(metadata), std::move(edges), complete,
        forceRebuild, generation);
}

int PublicNavGraphState()
{
    int state = g_NavGraphState.load();
    if (state == kNavGraphNeedBuild)
        return kNavGraphBuilding;
    if (state == kNavGraphReadyPending)
        return kNavGraphLoading;
    if (state == kNavGraphDynamicWait)
        return kNavGraphBuilding;
    return state;
}

int CurrentBlockedEpoch()
{
    return g_BlockedStateVersion;
}

bool RefreshBlockedSnapshot(const AnneNavGraph &graph,
                            const AnneNavGraphMetadata &metadata,
                            int team, bool ignoreNavBlockers)
{
    if (!IsNavMetadataLive(metadata) || metadata.areaPointers.size() != graph.navIds.size())
        return false;

    float now = gpGlobals ? gpGlobals->curtime : 0.0f;
    std::uint64_t generation = g_NavGraphGeneration.load();
    bool sameShape = g_BlockedSnapshotGeneration == generation
        && g_BlockedSnapshot.size() == graph.navIds.size()
        && g_BlockedSnapshotTeam == team
        && g_BlockedSnapshotIgnoreNavBlockers == ignoreNavBlockers;
    if (sameShape && now - g_BlockedSnapshotTime < kBlockerSnapshotSeconds)
        return g_BlockedSnapshotValid;

    std::vector<std::uint8_t> next(graph.navIds.size(), 0);
    std::size_t blockedCount = 0;
    for (std::size_t i = 0; i < next.size(); ++i)
    {
        void *area = reinterpret_cast<void *>(metadata.areaPointers[i]);
        std::uint8_t blockedBits = ReadField<std::uint8_t>(
            area, g_NavAreaBlockedBitsOffset);
        bool isBlocked = AnneNavBlockedForTeam(blockedBits, team);
        if (ignoreNavBlockers)
        {
            constexpr std::uint32_t navMeshNavBlocker = 0x80000000u;
            std::uint32_t attributes =
                ReadField<std::uint32_t>(area, g_NavAreaAttributesOffset);
            if ((attributes & navMeshNavBlocker) != 0)
                isBlocked = false;
        }
        next[i] = isBlocked ? 1 : 0;
        if (isBlocked)
            ++blockedCount;
    }

    bool valid = next.size() < kBlockedSnapshotSanityMinAreas
        || blockedCount < next.size();
    if (!sameShape || next != g_BlockedSnapshot
        || valid != g_BlockedSnapshotValid)
    {
        g_BlockedSnapshot = std::move(next);
        g_BlockedSnapshotGeneration = generation;
        g_BlockedSnapshotTeam = team;
        g_BlockedSnapshotIgnoreNavBlockers = ignoreNavBlockers;
        g_BlockedSnapshotValid = valid;
        ++g_BlockedStateVersion;
        g_PathCache.clear();
        g_PathCacheEpoch = g_BlockedStateVersion;
    }
    g_BlockedSnapshotBlockedCount = blockedCount;
    g_BlockedSnapshotTime = now;
    return valid;
}

bool ReachabilityMatches(const ReachabilityResult &result, std::uint32_t targetId,
                         float maxDistance, int team, bool ignoreNavBlockers,
                         bool requireCurrentEpoch)
{
    return result.generation == g_NavGraphGeneration.load() &&
           result.targetId == targetId && result.maxDistance + 0.01f >= maxDistance &&
           result.team == team && result.ignoreNavBlockers == ignoreNavBlockers &&
           (!requireCurrentEpoch || result.blockedEpoch == CurrentBlockedEpoch());
}

std::shared_ptr<ReachabilityResult> FindReachabilityLocked(
    std::uint32_t targetId, float maxDistance, int team,
    bool ignoreNavBlockers, bool requireCurrentEpoch)
{
    for (auto iterator = g_ReachabilityCache.rbegin();
         iterator != g_ReachabilityCache.rend(); ++iterator)
    {
        if (ReachabilityMatches(**iterator, targetId, maxDistance, team,
                                ignoreNavBlockers, requireCurrentEpoch))
            return *iterator;
    }
    return nullptr;
}

bool PrepareReachability(std::uint32_t targetId, float maxDistance,
                         int team, bool ignoreNavBlockers)
{
    PumpNavGraph();
    if (g_NavGraphState.load() != kNavGraphReady || maxDistance <= 0.0f ||
        team != kTeamInfected)
        return false;

    std::shared_ptr<AnneNavGraph> graph;
    std::shared_ptr<AnneNavGraphMetadata> metadata;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        graph = g_NavGraph;
        metadata = g_NavMetadata;
    }
    if (!graph || !metadata || metadata->areaPointers.size() != graph->navIds.size())
        return false;

    if (!RefreshBlockedSnapshot(*graph, *metadata, team, ignoreNavBlockers))
        return false;
    int epoch = CurrentBlockedEpoch();
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        if (FindReachabilityLocked(targetId, maxDistance, team,
                                   ignoreNavBlockers, true))
            return true;
        for (const ReachabilityRequest &request : g_ReachabilityInFlight)
        {
            if (request.targetId == targetId &&
                request.maxDistance + 0.01f >= maxDistance &&
                request.team == team &&
                request.ignoreNavBlockers == ignoreNavBlockers &&
                request.blockedEpoch == epoch)
                return false;
        }
    }

    std::uint32_t targetIndex;
    if (!graph->FindIndex(targetId, targetIndex))
        return false;

    std::vector<std::uint8_t> blocked = g_BlockedSnapshot;

    std::uint64_t generation = g_NavGraphGeneration.load();
    std::uint64_t serial = g_ReachabilitySerial.fetch_add(1) + 1;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        g_ReachabilityInFlight.push_back(
            {serial, targetId, maxDistance, team, ignoreNavBlockers, epoch});
    }

    bool queued = g_Workers.Enqueue(
        [graph = std::move(graph), blocked = std::move(blocked), targetIndex,
         targetId, maxDistance, team, ignoreNavBlockers, epoch, generation, serial]() mutable {
            if (g_NavGraphGeneration.load() != generation)
                return;

            auto result = std::make_shared<ReachabilityResult>();
            result->generation = generation;
            result->serial = serial;
            result->targetId = targetId;
            result->maxDistance = maxDistance;
            result->team = team;
            result->ignoreNavBlockers = ignoreNavBlockers;
            result->blockedEpoch = epoch;
            if (!graph->BuildReverseReachability(targetIndex, maxDistance, blocked,
                                                  result->distances,
                                                  result->usesSpecialEdge))
                return;

            result->reachable.reserve(graph->navIds.size());
            for (std::uint32_t i = 0; i < result->distances.size(); ++i)
            {
                if (std::isfinite(result->distances[i]))
                    result->reachable.push_back(i);
            }
            std::sort(result->reachable.begin(), result->reachable.end(),
                      [&result](std::uint32_t left, std::uint32_t right) {
                          if (result->distances[left] != result->distances[right])
                              return result->distances[left] < result->distances[right];
                          return left < right;
                      });
            result->reachablePopulated = true;

            if (g_NavGraphGeneration.load() != generation)
                return;
            std::lock_guard<std::mutex> lock(g_GraphMutex);
            if (g_NavGraphGeneration.load() != generation)
                return;
            g_PendingReachability.push_back(std::move(result));
        });
    if (!queued)
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        g_ReachabilityInFlight.erase(
            std::remove_if(g_ReachabilityInFlight.begin(), g_ReachabilityInFlight.end(),
                           [serial](const ReachabilityRequest &request) {
                               return request.serial == serial;
                           }),
            g_ReachabilityInFlight.end());
        return false;
    }
    return false;
}

int PrepareNavCandidates(int targetClient, std::uint32_t targetId,
                         float maxPathDistance, float minSurvivorDistance,
                         float maxSnapshotAge, float highGroundMinHeight,
                         float highGroundDistanceScale)
{
    PumpNavGraph();
    if (g_NavGraphState.load() != kNavGraphReady || maxPathDistance <= 0.0f ||
        minSurvivorDistance < 0.0f || maxSnapshotAge < 0.0f ||
        !std::isfinite(highGroundMinHeight) ||
        !std::isfinite(highGroundDistanceScale) || highGroundMinHeight < 0.0f ||
        highGroundDistanceScale <= 0.0f || highGroundDistanceScale > 1.0f)
    {
        return kCandidateUnavailable;
    }

    std::shared_ptr<AnneNavGraph> graph;
    std::shared_ptr<AnneNavGraphMetadata> metadata;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        graph = g_NavGraph;
        metadata = g_NavMetadata;
    }
    if (!graph || !graph->complete || !metadata ||
        metadata->areaPointers.size() != graph->navIds.size())
    {
        return kCandidateUnavailable;
    }

    std::uint32_t targetIndex;
    if (!graph->FindIndex(targetId, targetIndex))
        return kCandidateUnavailable;

    if (!RefreshBlockedSnapshot(*graph, *metadata, kTeamInfected, false))
        return kCandidateUnavailable;
    int blockedEpoch = CurrentBlockedEpoch();
    std::uint64_t survivorSpatialKey = g_SurvivorSpatialKey;
    std::size_t targetSlot = g_SurvivorCount;
    std::vector<float> survivorEyes;
    survivorEyes.reserve(g_SurvivorCount * 3);
    for (std::size_t i = 0; i < g_SurvivorCount; ++i)
    {
        if (g_Survivors[i].client == targetClient)
            targetSlot = i;
        survivorEyes.push_back(g_Survivors[i].eyes.x);
        survivorEyes.push_back(g_Survivors[i].eyes.y);
        survivorEyes.push_back(g_Survivors[i].eyes.z);
    }
    if (targetSlot >= g_SurvivorCount)
        return kCandidatePending;
    float targetEyeZ;
    if (!GetCandidateTargetEyeZ(
            targetClient, highGroundDistanceScale, targetEyeZ))
    {
        return kCandidatePending;
    }

    double now = SteadySeconds();
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        std::shared_ptr<NavCandidateResult> cached = FindNavCandidateLocked(
            targetClient, targetId, maxPathDistance, minSurvivorDistance,
            targetEyeZ, highGroundMinHeight, highGroundDistanceScale,
            survivorSpatialKey, blockedEpoch);
        if (cached && now - cached->completedAt <= maxSnapshotAge)
        {
            ++g_NavCandidatePerf.cacheHits;
            return 1;
        }
        for (const NavCandidateRequest &request : g_NavCandidateInFlight)
        {
            if (NavCandidateRequestMatches(
                    request, targetClient, targetId, maxPathDistance,
                    minSurvivorDistance, targetEyeZ, highGroundMinHeight,
                    highGroundDistanceScale, survivorSpatialKey, blockedEpoch))
            {
                ++g_NavCandidatePerf.coalesced;
                return 0;
            }
        }
    }

    std::vector<std::uint8_t> blocked = g_BlockedSnapshot;
    std::uint64_t generation = g_NavGraphGeneration.load();
    std::uint64_t serial = g_NavCandidateSerial.fetch_add(1) + 1;
    NavCandidateRequest request;
    request.serial = serial;
    request.generation = generation;
    request.survivorSpatialKey = survivorSpatialKey;
    request.targetClient = targetClient;
    request.targetId = targetId;
    request.targetClients = {targetClient};
    request.targetNavIds = {targetId};
    request.maxPathDistance = maxPathDistance;
    request.minSurvivorDistance = minSurvivorDistance;
    request.targetEyeZ = targetEyeZ;
    request.highGroundMinHeight = highGroundMinHeight;
    request.highGroundDistanceScale = highGroundDistanceScale;
    request.teamSnapshot = false;
    request.navAttrFilter = NavAttrFilterEnabled();
    request.blockedEpoch = blockedEpoch;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        g_NavCandidateInFlight.push_back(request);
    }

    bool queued = g_Workers.Enqueue(
        [graph = std::move(graph), blocked = std::move(blocked), targetIndex,
         survivorEyes = std::move(survivorEyes), request]() mutable {
            double buildStart = SteadySeconds();
            auto result = std::make_shared<NavCandidateResult>();
            result->generation = request.generation;
            result->serial = request.serial;
            result->survivorSpatialKey = request.survivorSpatialKey;
            result->targetClient = request.targetClient;
            result->targetId = request.targetId;
            result->targetClients = request.targetClients;
            result->targetNavIds = request.targetNavIds;
            result->maxPathDistance = request.maxPathDistance;
            result->minSurvivorDistance = request.minSurvivorDistance;
            result->targetEyeZ = request.targetEyeZ;
            result->highGroundMinHeight = request.highGroundMinHeight;
            result->highGroundDistanceScale = request.highGroundDistanceScale;
            result->teamSnapshot = request.teamSnapshot;
            result->navAttrFilter = request.navAttrFilter;
            result->blockedEpoch = request.blockedEpoch;

            std::vector<float> allPathDistances;
            std::vector<std::uint8_t> specialEdges;
            bool built = AnneBuildRankedNavCandidateSnapshot(
                *graph, targetIndex, request.maxPathDistance,
                blocked, survivorEyes, request.minSurvivorDistance,
                request.targetEyeZ, request.highGroundMinHeight,
                request.highGroundDistanceScale,
                result->areaIndices,
                result->pathDistances, result->rankDistances,
                allPathDistances, specialEdges, request.navAttrFilter);
            if (!built)
            {
                result->areaIndices.clear();
                result->pathDistances.clear();
                result->rankDistances.clear();
            }
            else if (allPathDistances.size() == graph->navIds.size() &&
                     specialEdges.size() == graph->navIds.size())
            {
                auto reach = std::make_shared<ReachabilityResult>();
                reach->generation = request.generation;
                reach->serial = 0;
                reach->targetId = request.targetId;
                reach->maxDistance = request.maxPathDistance;
                reach->team = kTeamInfected;
                reach->ignoreNavBlockers = false;
                reach->blockedEpoch = request.blockedEpoch;
                reach->distances = std::move(allPathDistances);
                reach->usesSpecialEdge = std::move(specialEdges);
                result->derivedReachability.push_back(std::move(reach));
            }

            result->completedAt = SteadySeconds();
            result->buildMs = static_cast<float>(
                (result->completedAt - buildStart) * 1000.0);

            std::lock_guard<std::mutex> lock(g_GraphMutex);
            g_PendingNavCandidates.push_back(std::move(result));
        });
    if (!queued)
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        g_NavCandidateInFlight.erase(
            std::remove_if(g_NavCandidateInFlight.begin(), g_NavCandidateInFlight.end(),
                           [serial](const NavCandidateRequest &pending) {
                               return pending.serial == serial;
                           }),
            g_NavCandidateInFlight.end());
        return kCandidatePending;
    }
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        ++g_NavCandidatePerf.queued;
    }
    return 0;
}

int PrepareTeamNavCandidates(std::vector<int> targetClients,
                             std::vector<std::uint32_t> targetNavIds,
                             float maxPathDistance, float minSurvivorDistance,
                             float maxSnapshotAge)
{
    PumpNavGraph();
    if (g_NavGraphState.load() != kNavGraphReady || maxPathDistance <= 0.0f ||
        minSurvivorDistance < 0.0f || maxSnapshotAge < 0.0f ||
        !CanonicalizeTeamTargets(targetClients, targetNavIds))
    {
        return kCandidateUnavailable;
    }

    std::shared_ptr<AnneNavGraph> graph;
    std::shared_ptr<AnneNavGraphMetadata> metadata;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        graph = g_NavGraph;
        metadata = g_NavMetadata;
    }
    if (!graph || !graph->complete || !metadata ||
        metadata->areaPointers.size() != graph->navIds.size())
    {
        return kCandidateUnavailable;
    }

    std::vector<AnneNavSearchTarget> targets;
    targets.reserve(targetClients.size());
    for (std::size_t row = 0; row < targetClients.size(); ++row)
    {
        std::uint32_t targetIndex = 0;
        if (!graph->FindIndex(targetNavIds[row], targetIndex))
            return kCandidateUnavailable;
        targets.push_back({targetIndex, targetClients[row]});
    }

    if (!RefreshBlockedSnapshot(*graph, *metadata, kTeamInfected, false))
        return kCandidateUnavailable;
    int blockedEpoch = CurrentBlockedEpoch();
    std::uint64_t survivorSpatialKey = g_SurvivorSpatialKey;
    std::vector<float> survivorEyes;
    survivorEyes.reserve(g_SurvivorCount * 3);
    for (std::size_t i = 0; i < g_SurvivorCount; ++i)
    {
        survivorEyes.push_back(g_Survivors[i].eyes.x);
        survivorEyes.push_back(g_Survivors[i].eyes.y);
        survivorEyes.push_back(g_Survivors[i].eyes.z);
    }
    if (survivorEyes.empty())
        return kCandidatePending;

    double now = SteadySeconds();
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        std::shared_ptr<NavCandidateResult> cached = FindNavCandidateLocked(
            targetClients, targetNavIds, maxPathDistance, minSurvivorDistance,
            0.0f, 0.0f, 1.0f, true, survivorSpatialKey, blockedEpoch);
        if (cached && now - cached->completedAt <= maxSnapshotAge)
        {
            ++g_NavCandidatePerf.cacheHits;
            return 1;
        }
        for (const NavCandidateRequest &request : g_NavCandidateInFlight)
        {
            if (NavCandidateRequestMatches(
                    request, targetClients, targetNavIds, maxPathDistance,
                    minSurvivorDistance, 0.0f, 0.0f, 1.0f, true,
                    survivorSpatialKey, blockedEpoch))
            {
                ++g_NavCandidatePerf.coalesced;
                return 0;
            }
        }
    }

    std::vector<std::uint8_t> blocked = g_BlockedSnapshot;
    std::uint64_t generation = g_NavGraphGeneration.load();
    std::uint64_t serial = g_NavCandidateSerial.fetch_add(1) + 1;
    NavCandidateRequest request;
    request.serial = serial;
    request.generation = generation;
    request.survivorSpatialKey = survivorSpatialKey;
    request.targetClient = targetClients.front();
    request.targetId = targetNavIds.front();
    request.targetClients = targetClients;
    request.targetNavIds = targetNavIds;
    request.maxPathDistance = maxPathDistance;
    request.minSurvivorDistance = minSurvivorDistance;
    request.targetEyeZ = 0.0f;
    request.highGroundMinHeight = 0.0f;
    request.highGroundDistanceScale = 1.0f;
    request.teamSnapshot = true;
    request.navAttrFilter = NavAttrFilterEnabled();
    request.blockedEpoch = blockedEpoch;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        g_NavCandidateInFlight.push_back(request);
    }

    bool queued = g_Workers.Enqueue(
        [graph = std::move(graph), blocked = std::move(blocked),
         targets = std::move(targets), survivorEyes = std::move(survivorEyes),
         request]() mutable {
            double buildStart = SteadySeconds();
            auto result = std::make_shared<NavCandidateResult>();
            result->generation = request.generation;
            result->serial = request.serial;
            result->survivorSpatialKey = request.survivorSpatialKey;
            result->targetClient = request.targetClient;
            result->targetId = request.targetId;
            result->targetClients = request.targetClients;
            result->targetNavIds = request.targetNavIds;
            result->maxPathDistance = request.maxPathDistance;
            result->minSurvivorDistance = request.minSurvivorDistance;
            result->targetEyeZ = request.targetEyeZ;
            result->highGroundMinHeight = request.highGroundMinHeight;
            result->highGroundDistanceScale = request.highGroundDistanceScale;
            result->teamSnapshot = true;
            result->navAttrFilter = request.navAttrFilter;
            result->blockedEpoch = request.blockedEpoch;

            std::vector<float> allPathDistances;
            std::vector<std::uint8_t> specialEdges;
            std::vector<std::vector<float>> targetDistanceLayers;
            std::vector<std::vector<std::uint8_t>> targetSpecialLayers;
            bool built = AnneBuildTeamNavCandidateSnapshot(
                *graph, targets, request.maxPathDistance, blocked, survivorEyes,
                request.minSurvivorDistance, result->areaIndices,
                result->pathDistances, result->ownerClients, allPathDistances,
                specialEdges, &result->perTargetDistances,
                &targetDistanceLayers, &targetSpecialLayers,
                request.navAttrFilter);
            if (!built)
            {
                result->areaIndices.clear();
                result->pathDistances.clear();
                result->rankDistances.clear();
                result->ownerClients.clear();
                result->flowOrder.clear();
                result->perTargetDistances.clear();
            }
            else
            {
                result->rankDistances = result->pathDistances;
                result->flowOrder.resize(result->areaIndices.size());
                std::iota(result->flowOrder.begin(), result->flowOrder.end(), 0u);
                std::sort(
                    result->flowOrder.begin(), result->flowOrder.end(),
                    [&graph, &result](std::uint32_t left, std::uint32_t right) {
                        float leftFlow = TeamCandidateFlow(
                            *graph, result->areaIndices[left]);
                        float rightFlow = TeamCandidateFlow(
                            *graph, result->areaIndices[right]);
                        bool leftValid = std::isfinite(leftFlow);
                        bool rightValid = std::isfinite(rightFlow);
                        if (leftValid != rightValid)
                            return leftValid && !rightValid;
                        if (leftValid && leftFlow != rightFlow)
                            return leftFlow > rightFlow;
                        if (result->pathDistances[left] != result->pathDistances[right])
                            return result->pathDistances[left]
                                < result->pathDistances[right];
                        return result->areaIndices[left] < result->areaIndices[right];
                    });

                std::size_t targetCount = request.targetNavIds.size();
                if (targetDistanceLayers.size() == targetCount &&
                    targetSpecialLayers.size() == targetCount)
                {
                    result->derivedReachability.reserve(targetCount);
                    for (std::size_t t = 0; t < targetCount; ++t)
                    {
                        if (targetDistanceLayers[t].size() != graph->navIds.size() ||
                            targetSpecialLayers[t].size() != graph->navIds.size())
                            continue;
                        auto reach = std::make_shared<ReachabilityResult>();
                        reach->generation = request.generation;
                        reach->serial = 0;
                        reach->targetId = request.targetNavIds[t];
                        reach->maxDistance = request.maxPathDistance;
                        reach->team = kTeamInfected;
                        reach->ignoreNavBlockers = false;
                        reach->blockedEpoch = request.blockedEpoch;
                        reach->distances = std::move(targetDistanceLayers[t]);
                        reach->usesSpecialEdge = std::move(targetSpecialLayers[t]);
                        result->derivedReachability.push_back(std::move(reach));
                    }
                }
            }

            result->completedAt = SteadySeconds();
            result->buildMs = static_cast<float>(
                (result->completedAt - buildStart) * 1000.0);

            std::lock_guard<std::mutex> lock(g_GraphMutex);
            g_PendingNavCandidates.push_back(std::move(result));
        });
    if (!queued)
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        g_NavCandidateInFlight.erase(
            std::remove_if(g_NavCandidateInFlight.begin(), g_NavCandidateInFlight.end(),
                           [serial](const NavCandidateRequest &pending) {
                               return pending.serial == serial;
                           }),
            g_NavCandidateInFlight.end());
        return kCandidatePending;
    }
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        ++g_NavCandidatePerf.queued;
    }
    return 0;
}

int GetEntityIndex(CBaseEntity *entity)
{
    if (!entity)
        return -1;
    return gamehelpers->ReferenceToIndex(gamehelpers->EntityToBCompatRef(entity));
}

class SpawnTraceFilter final : public CTraceFilter
{
public:
    enum class Mode
    {
        Visibility,
        Stuck,
    };

    explicit SpawnTraceFilter(Mode mode) : mode_(mode) {}

    bool ShouldHitEntity(IHandleEntity *handle, int) override
    {
        if (!handle)
            return true;

        // Static-prop trace handles are not CBaseEntity objects. Both safety modes
        // must treat them as solid without dereferencing them as game entities.
        if (g_StaticPropMgr && g_StaticPropMgr->IsStaticProp(handle))
            return true;

        IServerUnknown *unknown = static_cast<IServerUnknown *>(handle);
        CBaseEntity *entity = unknown->GetBaseEntity();
        if (!entity)
            return true;

        int index = GetEntityIndex(entity);
        if (index <= 0 || !gpGlobals || index >= gpGlobals->maxEntities)
            return false;
        if (index <= gpGlobals->maxClients)
            return false;

        const char *classname = gamehelpers->GetEntityClassname(entity);
        if (!classname)
            return false;

        if (mode_ == Mode::Visibility)
            return std::strcmp(classname, "infected") != 0 && std::strcmp(classname, "witch") != 0;

        // Only ignore non-SI-blocking env_physics_blocker; keep env_player_blocker
        // solid so rooftop/ledge player blockers stay excluded from the spawn pool.
        if (std::strcmp(classname, "env_physics_blocker") != 0)
            return true;

        if (g_PhysicsBlockTypeOffset < 0)
        {
            sm_datatable_info_t info;
            datamap_t *map = gamehelpers->GetDataMap(entity);
            if (map && gamehelpers->FindDataMapInfo(map, "m_nBlockType", &info))
                g_PhysicsBlockTypeOffset = info.actual_offset;
        }

        if (g_PhysicsBlockTypeOffset < 0)
            return true;

        int blockType = ReadField<int>(entity, g_PhysicsBlockTypeOffset);
        return blockType != 1 && blockType != 2;
    }

private:
    Mode mode_;
};

SpawnTraceFilter g_VisibilityFilter(SpawnTraceFilter::Mode::Visibility);
SpawnTraceFilter g_StuckFilter(SpawnTraceFilter::Mode::Stuck);

// Keep MASK_PLAYERSOLID (includes CONTENTS_PLAYERCLIP) for spawn stuck/landing checks
// so rooftop/ledge playerclips remain blocked like pre-2026-12 spawning, while still
// using MASK_L4D_VISION for line-of-sight checks.
constexpr unsigned int kMaskSpawnSolid = MASK_PLAYERSOLID;
constexpr unsigned int kMaskL4DVision =
    MASK_BLOCKLOS_AND_NPCS | CONTENTS_IGNORE_NODRAW_OPAQUE;
// VMT_DISREGARD_FOV (0x1) | VMT_DISREGARD_LIGHT (0x2) | VMT_DISREGARD_OBSCURED (0x4)
constexpr int kVisibilityModifiers = 0x7;
// TerrorNavArea::FindRandomSpot lifts points by +10u. Drops beyond kMaxSameAreaDropZ
// can land on a different lower NavArea, so pre-drop navArea must not be reused
// for PVS short-circuiting inside IsVisibleToPlayer. Drops beyond kMaxSpawnLandingDropZ
// indicate missing local floor (e.g. falling through a one-sided terrain displacement
// onto an under-map seal brush) and are rejected as invalid landings.
constexpr float kMaxSameAreaDropZ = 24.0f;
constexpr float kMaxSpawnLandingDropZ = 36.0f;
constexpr unsigned int kMaskDeepLiquid = CONTENTS_WATER | CONTENTS_SLIME;

void EnsureSurvivorFogOffsetsResolved()
{
    if (g_FogOffsetsResolved || !gamehelpers)
        return;
    g_FogOffsetsResolved = true;

    sm_sendprop_info_t enableInfo{};
    sm_sendprop_info_t endInfo{};
    if (gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_fog.enable", &enableInfo) &&
        gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_fog.end", &endInfo))
    {
        g_FogEnableOffset = enableInfo.actual_offset;
        g_FogEndOffset = endInfo.actual_offset;
    }

    sm_sendprop_info_t ctrlInfo{};
    sm_sendprop_info_t ctrlEnableInfo{};
    sm_sendprop_info_t ctrlEndInfo{};
    if (gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_PlayerFog.m_hCtrl", &ctrlInfo) &&
        gamehelpers->FindSendPropInfo("CFogController", "m_fog.enable", &ctrlEnableInfo) &&
        gamehelpers->FindSendPropInfo("CFogController", "m_fog.end", &ctrlEndInfo))
    {
        g_PlayerFogCtrlOffset = ctrlInfo.actual_offset;
        g_CtrlFogEnableOffset = ctrlEnableInfo.actual_offset;
        g_CtrlFogEndOffset = ctrlEndInfo.actual_offset;
    }
}

float ReadFogEndSqFromFields(const void *entity, int enableOffset, int endOffset)
{
    if (!entity || enableOffset < 0 || endOffset < 0)
        return 0.0f;
    std::uint8_t enabled = ReadField<std::uint8_t>(entity, enableOffset);
    if (!enabled)
        return 0.0f;
    float fogEnd = ReadField<float>(entity, endOffset);
    if (!std::isfinite(fogEnd) || fogEnd <= 0.0f)
        return 0.0f;
    return fogEnd * fogEnd;
}

float ReadSurvivorFogEndSq(int client)
{
    EnsureSurvivorFogOffsetsResolved();
    if (!gamehelpers || !gpGlobals)
        return 0.0f;
    if (client <= 0 || client > gpGlobals->maxClients)
        return 0.0f;
    CBaseEntity *player = gamehelpers->ReferenceToEntity(client);
    if (!player)
        return 0.0f;

    float fogEndSq = ReadFogEndSqFromFields(player, g_FogEnableOffset, g_FogEndOffset);
    if (fogEndSq > 0.0f)
        return fogEndSq;

    if (g_PlayerFogCtrlOffset >= 0 && g_CtrlFogEnableOffset >= 0 && g_CtrlFogEndOffset >= 0)
    {
        const auto *ctrlHandle = reinterpret_cast<const CBaseHandle *>(
            reinterpret_cast<const std::uint8_t *>(player) + g_PlayerFogCtrlOffset);
        if (ctrlHandle->IsValid())
        {
            int ctrlIndex = ctrlHandle->GetEntryIndex();
            if (ctrlIndex > gpGlobals->maxClients && ctrlIndex < gpGlobals->maxEntities)
            {
                CBaseEntity *ctrl = gamehelpers->ReferenceToEntity(ctrlIndex);
                const char *classname = ctrl ? gamehelpers->GetEntityClassname(ctrl) : nullptr;
                if (classname && std::strcmp(classname, "env_fog_controller") == 0)
                {
                    fogEndSq = ReadFogEndSqFromFields(
                        ctrl, g_CtrlFogEnableOffset, g_CtrlFogEndOffset);
                    if (fogEndSq > 0.0f)
                        return fogEndSq;
                }
            }
        }
    }

    return 0.0f;
}

bool RayClear(const Vector &start, const Vector &end, unsigned int mask)
{
    if (!g_EngineTrace)
        return false;

    Ray_t ray;
    trace_t trace;
    ray.Init(start, end);
    g_EngineTrace->TraceRay(ray, mask, &g_VisibilityFilter, &trace);
    return !trace.DidHit() || trace.fraction >= 0.99f;
}

// Bounded DropToGround sweep with MASK_PLAYERSOLID: simultaneously checks
// startsolid stuckness (including CONTENTS_PLAYERCLIP and env_player_blocker),
// rejects under-displacement fall-throughs (>36u), clip-top landings, and
// head-submerged liquid landings, and returns the exact ground landing coord.
bool ResolveSpawnLanding(const Vector &position, Vector &landing)
{
    if (!g_EngineTrace)
        return false;

    static const Vector mins(-16.0f, -16.0f, 0.0f);
    static const Vector maxs(16.0f, 16.0f, 71.0f);
    Vector end(position.x, position.y, position.z - kMaxSpawnLandingDropZ);
    Ray_t ray;
    trace_t trace;
    ray.Init(position, end, mins, maxs);
    g_EngineTrace->TraceRay(ray, kMaskSpawnSolid, &g_StuckFilter, &trace);
    if (trace.startsolid || trace.allsolid || trace.fraction >= 1.0f)
        return false;
    if ((trace.contents & CONTENTS_PLAYERCLIP) != 0)
        return false;
    if (trace.m_pEnt && gamehelpers)
    {
        const char *hitCls = gamehelpers->GetEntityClassname(trace.m_pEnt);
        if (hitCls && std::strcmp(hitCls, "env_player_blocker") == 0)
            return false;
    }
    landing = trace.endpos;
    Vector head(landing.x, landing.y, landing.z + 62.0f);
    if ((g_EngineTrace->GetPointContents(head) & kMaskDeepLiquid) != 0)
        return false;
    return true;
}

bool IsPointVisible(const Vector &position, void *navArea, bool teleportMode,
                    bool ignoreIncapSight, int rayMode)
{
    // Native safety is fail-closed. A missing engine interface or signature must
    // reject the point instead of calling through a stale pointer during unload.
    if (!g_EngineTrace || !g_IsVisibleToPlayer || !gamehelpers || !gpGlobals)
        return true;

    Vector head(position.x, position.y, position.z + 62.0f);
    Vector chest(position.x, position.y, position.z + 32.0f);

    for (std::size_t i = 0; i < g_SurvivorCount; ++i)
    {
        const SurvivorSnapshot &snapshot = g_Survivors[i];
        if (teleportMode && ignoreIncapSight && snapshot.incapacitated)
            continue;

        if (snapshot.client <= 0 || snapshot.client > gpGlobals->maxClients)
            continue;
        CBaseEntity *player = gamehelpers->ReferenceToEntity(snapshot.client);
        if (!player)
            continue;

        // Pass known navArea + bLookedForArea=true + modifiers=0x7 so the engine
        // uses CTraceFilterNoNPCsOrPlayer + MASK_L4D_VISION + fog without
        // triggering GetNearestNavArea.
        void *visibleArea = navArea;
        bool lookedForArea = true;
        if (g_IsVisibleToPlayer(head, player, kTeamSurvivor, kVisibilityModifiers, 0.0f,
                                nullptr, &visibleArea, &lookedForArea))
            return true;

        if (g_IsVisibleToPlayer(chest, player, kTeamSurvivor, kVisibilityModifiers, 0.0f,
                                nullptr, &visibleArea, &lookedForArea))
            return true;

        if (rayMode == 1)
        {
            if (snapshot.fogEndSq > 0.0f &&
                (head - snapshot.eyes).LengthSqr() >= snapshot.fogEndSq)
                continue;
            if (RayClear(snapshot.eyesLeft, head, kMaskL4DVision) ||
                RayClear(snapshot.eyesRight, head, kMaskL4DVision))
                return true;
        }
    }
    return false;
}

bool IsAreaCompletelyVisibleFast(void *navArea)
{
    if (!navArea || g_NavAreaCompleteVisOffset < 0 || g_NavAreaCenterOffset < 0 ||
        g_SurvivorCount == 0)
        return false;

    std::uint8_t completeVis = ReadField<std::uint8_t>(navArea, g_NavAreaCompleteVisOffset);
    if (completeVis == 0)
        return false;

    // Static Nav visibility ignores dynamic fog: if any survivor has active fog
    // that could conceal this area, fall through to exact visibility checks.
    if (g_MinSurvivorFogEndSq > 0.0f && g_SurvivorCount > 0)
    {
        Vector center(
            ReadField<float>(navArea, g_NavAreaCenterOffset),
            ReadField<float>(navArea, g_NavAreaCenterOffset + 4),
            ReadField<float>(navArea, g_NavAreaCenterOffset + 8));
        float minDistSq = std::numeric_limits<float>::infinity();
        for (std::size_t i = 0; i < g_SurvivorCount; ++i)
        {
            float distSq = (center - g_Survivors[i].eyes).LengthSqr();
            if (distSq < minDistSq)
                minDistSq = distSq;
        }
        if (minDistSq >= g_MinSurvivorFogEndSq)
            return false;
    }

    return true;
}

void ComputeGeometry(const Vector &position, const Vector &center, int sectors,
                     const Vector &targetEye, float &minEyeDistanceSquared,
                     float &targetEyeDistance, int &sector)
{
    minEyeDistanceSquared = 1.0e20f;
    for (std::size_t i = 0; i < g_SurvivorCount; ++i)
    {
        const SurvivorSnapshot &snapshot = g_Survivors[i];
        Vector delta = position - snapshot.eyes;
        float distanceSquared = delta.LengthSqr();
        if (distanceSquared < minEyeDistanceSquared)
            minEyeDistanceSquared = distanceSquared;
    }

    targetEyeDistance = (position - targetEye).Length();
    sectors = std::max(1, sectors);
    constexpr float twoPi = 6.28318530717958647692f;
    float angle = std::atan2(position.y - center.y, position.x - center.x);
    if (angle < 0.0f)
        angle += twoPi;
    sector = static_cast<int>(std::floor(angle / (twoPi / static_cast<float>(sectors))));
    sector = std::clamp(sector, 0, sectors - 1);
}

std::uint64_t MakeCellKey(int x, int y)
{
    return (static_cast<std::uint64_t>(static_cast<std::uint32_t>(x)) << 32) |
           static_cast<std::uint32_t>(y);
}

cell_t Native_IsActive(IPluginContext *, const cell_t *)
{
    return 1;
}

cell_t Native_NavGraphStart(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 4)
        return context->ThrowNativeError("AnneSpawn_NavGraphStart expects 4 parameters");

    char *mapName = nullptr;
    char *cachePath = nullptr;
    if (context->LocalToString(params[1], &mapName) != SP_ERROR_NONE || !mapName || !*mapName ||
        context->LocalToString(params[2], &cachePath) != SP_ERROR_NONE || !cachePath || !*cachePath)
        return context->ThrowNativeError("Invalid Nav graph map or cache path");
    float maxFlowDistance = sp_ctof(params[3]);
    if (!std::isfinite(maxFlowDistance) || maxFlowDistance <= 0.0f)
        return context->ThrowNativeError("Invalid Nav graph max flow distance");

    std::uint64_t generation;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        generation = g_NavGraphGeneration.fetch_add(1, std::memory_order_acq_rel) + 1;
        g_NavMetadata.reset();
        g_MainThreadNavGraph = nullptr;
        g_NavGraph.reset();
        g_PendingNavGraph.reset();
        g_NavCapture.reset();
        g_SurvivorFieldLastTriggerAt = 0.0;
        ClearReachabilityState();
        ResetNavCandidatePerfLocked();
        g_NavGraphError.clear();
        g_NavGraphForceRebuild = params[4] != 0;
        g_NavGraphCacheHit = false;
        g_NavUnknownAreaCount = 0;
        g_NavUnknownAreaSamples.clear();
        g_DynamicNav = DynamicNavMonitor{};
    }
    g_Workers.ClearPending();
    g_PathCache.clear();
    g_PathCacheEpoch = -1;
    g_NavGraphState.store(kNavGraphLoading);

    std::string error;
    std::shared_ptr<AnneNavGraphMetadata> metadata =
        CaptureNavMetadata(mapName, cachePath, maxFlowDistance, error);
    if (!metadata)
    {
        SetGraphError(error);
        g_NavGraphState.store(kNavGraphFailed);
        return 0;
    }
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        if (g_NavGraphGeneration.load() != generation)
            return 0;
        g_NavMetadata = metadata;
    }
    if (g_Workers.ThreadCount() == 0 &&
        !g_Workers.Start(kGraphWorkerCount, kGraphWorkerQueueLimit))
    {
        SetGraphError("Could not start Nav graph worker pool");
        g_NavGraphState.store(kNavGraphFailed);
        return 0;
    }

    // Cache validation needs every live directed floor/ladder edge. Pump first
    // captures that topology in bounded main-thread batches, then a worker hashes
    // it and either loads the matching v7 state cache or rebuilds it.
    g_NavGraphState.store(kNavGraphNeedBuild);
    return 1;
}

cell_t Native_NavGraphPump(IPluginContext *, const cell_t *params)
{
    bool dynamicWarm = params && params[0] >= 1 && params[1] != 0;
    PumpNavGraph(dynamicWarm);
    return PublicNavGraphState();
}

void ResetPerMapNavState(bool clearSurvivorSnapshot)
{
    g_NavGraphState.store(kNavGraphIdle, std::memory_order_release);
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        g_NavGraphGeneration.fetch_add(1, std::memory_order_acq_rel);
        g_NavMetadata.reset();
        g_MainThreadNavGraph = nullptr;
    }
    g_Workers.Stop();
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        g_NavGraph.reset();
        g_PendingNavGraph.reset();
        g_NavCapture.reset();
        ClearReachabilityState();
        g_NavGraphError.clear();
        g_NavGraphForceRebuild = false;
        g_NavGraphCacheHit = false;
        g_NavUnknownAreaCount = 0;
        g_NavUnknownAreaSamples.clear();
        g_DynamicNav = DynamicNavMonitor{};
    }
    g_SurvivorFieldActive.store(-1, std::memory_order_release);
    g_SurvivorFieldInFlight.store(false, std::memory_order_release);
    g_SurvivorFieldSlots[0].Reset();
    g_SurvivorFieldSlots[1].Reset();
    g_SurvivorFieldLastTriggerAt = 0.0;
    g_PathCache.clear();
    g_PathCacheEpoch = -1;
    if (clearSurvivorSnapshot)
    {
        g_SurvivorCount = 0;
        g_SurvivorSpatialKey = 0;
        g_MinSurvivorFogEndSq = 0.0f;
    }
    g_NavGraphState.store(kNavGraphIdle, std::memory_order_release);
}

void OnLevelShutdown()
{
    ResetPerMapNavState(true);
    RETURN_META(MRES_IGNORED);
}

bool OnLevelInit(char const *, char const *, char const *, char const *, bool, bool)
{
    ResetPerMapNavState(true);
    RETURN_META_VALUE(MRES_IGNORED, true);
}

cell_t Native_NavGraphStop(IPluginContext *, const cell_t *)
{
    ResetPerMapNavState(false);
    return 0;
}

cell_t Native_NavGraphPrepareRange(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 4)
        return context->ThrowNativeError("AnneSpawn_NavGraphPrepareRange expects 4 parameters");
    return PrepareReachability(static_cast<std::uint32_t>(params[1]), sp_ctof(params[2]),
                               params[3], params[4] != 0) ? 1 : 0;
}

cell_t Native_NavGraphCollectRange(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 5)
        return context->ThrowNativeError("AnneSpawn_NavGraphCollectRange expects 5 parameters");

    float minDistance = std::max(0.0f, sp_ctof(params[2]));
    float maxDistance = sp_ctof(params[3]);
    int maxResults = params[5];
    if (maxDistance < minDistance || maxResults < 0 || maxResults > kMaxSpatialPoints)
        return context->ThrowNativeError("Invalid Nav graph range");

    PumpNavGraph();
    cell_t *output;
    if (maxResults > 0 && !GetCells(context, params[4], output))
        return context->ThrowNativeError("Invalid Nav graph range output array");

    std::shared_ptr<AnneNavGraph> graph;
    std::shared_ptr<ReachabilityResult> result;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        graph = g_NavGraph;
        result = FindReachabilityLocked(
            static_cast<std::uint32_t>(params[1]), maxDistance,
            kTeamInfected, false, true);
        if (graph && graph->complete && result && !result->reachablePopulated)
        {
            result->reachable.clear();
            result->reachable.reserve(result->distances.size());
            for (std::uint32_t i = 0; i < result->distances.size(); ++i)
            {
                if (std::isfinite(result->distances[i]))
                    result->reachable.push_back(i);
            }
            std::sort(result->reachable.begin(), result->reachable.end(),
                      [&result](std::uint32_t left, std::uint32_t right) {
                          if (result->distances[left] != result->distances[right])
                              return result->distances[left] < result->distances[right];
                          return left < right;
                      });
            result->reachablePopulated = true;
        }
    }
    if (!graph || !graph->complete || !result)
        return -1;

    int count = 0;
    for (std::uint32_t index : result->reachable)
    {
        float distance = result->distances[index];
        if (distance + 0.01f < minDistance)
            continue;
        if (distance > maxDistance + 0.01f)
            break;
        if (count >= maxResults)
            break;
        output[count++] = static_cast<cell_t>(index);
    }
    return count;
}

cell_t Native_NavGraphGetPathDistance(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 6)
        return context->ThrowNativeError(
            "AnneSpawn_NavGraphGetPathDistance expects 6 parameters");

    cell_t *outputDistance = nullptr;
    if (!GetCells(context, params[6], outputDistance))
        return context->ThrowNativeError("invalid distance output");
    *outputDistance = sp_ftoc(-1.0f);

    std::uint32_t candidateId = static_cast<std::uint32_t>(params[1]);
    std::uint32_t targetId = static_cast<std::uint32_t>(params[2]);
    float maxDistance = sp_ctof(params[3]);
    int team = params[4];
    bool ignoreNavBlockers = params[5] != 0;
    if (candidateId == 0 || targetId == 0 || maxDistance <= 0.0f ||
        team != kTeamInfected)
        return -2;

    PumpNavGraph();
    if (g_NavGraphState.load() != kNavGraphReady)
        return -2;

    PrepareReachability(targetId, maxDistance, team, ignoreNavBlockers);

    std::shared_ptr<AnneNavGraph> graph;
    std::shared_ptr<ReachabilityResult> reachability;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        graph = g_NavGraph;
        reachability = FindReachabilityLocked(
            targetId, maxDistance, team, ignoreNavBlockers, true);
    }
    if (!graph || !graph->complete)
        return -2;
    if (!reachability)
        return -1;

    std::uint32_t candidateIndex;
    if (!graph->FindIndex(candidateId, candidateIndex) ||
        candidateIndex >= reachability->distances.size())
        return -2;

    float distance = reachability->distances[candidateIndex];
    if (!std::isfinite(distance))
        return 0;
    *outputDistance = sp_ftoc(distance);
    return 1;
}

cell_t Native_NavCandidatesPrepare(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 5)
        return context->ThrowNativeError("AnneSpawn_NavCandidatesPrepare expects 5 parameters");
    float maxPathDistance = sp_ctof(params[3]);
    float minSurvivorDistance = sp_ctof(params[4]);
    float maxSnapshotAge = sp_ctof(params[5]);
    if (!std::isfinite(maxPathDistance) || !std::isfinite(minSurvivorDistance) ||
        !std::isfinite(maxSnapshotAge))
    {
        return context->ThrowNativeError("Invalid Nav candidate prepare request");
    }
    return PrepareNavCandidates(
        params[1], static_cast<std::uint32_t>(params[2]), maxPathDistance,
        minSurvivorDistance, maxSnapshotAge, 0.0f, 1.0f);
}

cell_t Native_NavCandidatesPrepareRanked(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 7)
        return context->ThrowNativeError("AnneSpawn_NavCandidatesPrepareRanked expects 7 parameters");
    float maxPathDistance = sp_ctof(params[3]);
    float minSurvivorDistance = sp_ctof(params[4]);
    float maxSnapshotAge = sp_ctof(params[5]);
    float highGroundMinHeight = sp_ctof(params[6]);
    float highGroundDistanceScale = sp_ctof(params[7]);
    if (!std::isfinite(maxPathDistance) || !std::isfinite(minSurvivorDistance) ||
        !std::isfinite(maxSnapshotAge) || !std::isfinite(highGroundMinHeight) ||
        !std::isfinite(highGroundDistanceScale))
    {
        return context->ThrowNativeError("Invalid ranked Nav candidate prepare request");
    }
    return PrepareNavCandidates(
        params[1], static_cast<std::uint32_t>(params[2]), maxPathDistance,
        minSurvivorDistance, maxSnapshotAge,
        highGroundMinHeight, highGroundDistanceScale);
}

cell_t Native_NavCandidatesCollect(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 13)
        return context->ThrowNativeError("AnneSpawn_NavCandidatesCollect expects 13 parameters");

    int targetClient = params[1];
    std::uint32_t targetId = static_cast<std::uint32_t>(params[2]);
    float minNavDistance = std::max(0.0f, sp_ctof(params[3]));
    float maxNavDistance = sp_ctof(params[4]);
    float maxPathDistance = sp_ctof(params[5]);
    float minSurvivorDistance = sp_ctof(params[6]);
    float maxSnapshotAge = sp_ctof(params[7]);
    int startOffset = params[8];
    int maxResults = params[11];
    if (!std::isfinite(maxNavDistance) || !std::isfinite(maxPathDistance) ||
        !std::isfinite(minSurvivorDistance) || !std::isfinite(maxSnapshotAge) ||
        maxNavDistance < minNavDistance || maxPathDistance <= 0.0f ||
        minSurvivorDistance < 0.0f || maxSnapshotAge < 0.0f ||
        startOffset < 0 || maxResults < 0 || maxResults > kMaxSpatialPoints)
    {
        return context->ThrowNativeError("Invalid Nav candidate collect request");
    }

    cell_t *output = nullptr;
    cell_t *distanceOutput = nullptr;
    cell_t *ageOutput = nullptr;
    cell_t *totalOutput = nullptr;
    if ((maxResults > 0 && !GetCells(context, params[9], output)) ||
        (maxResults > 0 && !GetCells(context, params[10], distanceOutput)) ||
        !GetCells(context, params[12], ageOutput) ||
        !GetCells(context, params[13], totalOutput))
    {
        return context->ThrowNativeError("Invalid Nav candidate collect output");
    }
    ageOutput[0] = sp_ftoc(0.0f);
    totalOutput[0] = 0;

    PumpNavGraph();
    std::lock_guard<std::mutex> lock(g_GraphMutex);
    if (!g_NavGraph || !g_NavGraph->complete ||
        g_NavGraphState.load() != kNavGraphReady)
    {
        ++g_NavCandidatePerf.collectUnavailable;
        return kCandidateUnavailable;
    }

    std::shared_ptr<NavCandidateResult> result = FindNavCandidateLocked(
        targetClient, targetId, maxPathDistance, minSurvivorDistance,
        0.0f, 0.0f, 1.0f,
        g_SurvivorSpatialKey, g_BlockedStateVersion);
    if (!result)
    {
        ++g_NavCandidatePerf.collectPending;
        return kCandidatePending;
    }

    float ageMs = static_cast<float>((SteadySeconds() - result->completedAt) * 1000.0);
    if (ageMs > maxSnapshotAge * 1000.0f + 0.01f)
    {
        ++g_NavCandidatePerf.collectPending;
        return kCandidatePending;
    }

    auto first = std::lower_bound(
        result->pathDistances.begin(), result->pathDistances.end(), minNavDistance);
    auto last = std::upper_bound(
        first, result->pathDistances.end(), maxNavDistance);
    std::size_t firstRow = static_cast<std::size_t>(
        std::distance(result->pathDistances.begin(), first));
    std::size_t total = static_cast<std::size_t>(std::distance(first, last));
    totalOutput[0] = static_cast<cell_t>(
        std::min<std::size_t>(total, static_cast<std::size_t>(std::numeric_limits<cell_t>::max())));
    g_NavCandidatePerf.lastRangeCandidateCount = totalOutput[0];
    ageOutput[0] = sp_ftoc(ageMs);

    std::size_t offset = static_cast<std::size_t>(startOffset);
    int count = 0;
    if (offset < total)
    {
        std::size_t available = total - offset;
        count = static_cast<int>(std::min<std::size_t>(
            available, static_cast<std::size_t>(maxResults)));
        for (int row = 0; row < count; ++row)
        {
            output[row] = static_cast<cell_t>(
                result->areaIndices[firstRow + offset + static_cast<std::size_t>(row)]);
            distanceOutput[row] = sp_ftoc(
                result->pathDistances[firstRow + offset + static_cast<std::size_t>(row)]);
        }
    }

    RecordCandidatePerfSample(
        g_NavCandidatePerf.resultAgeMs, g_NavCandidatePerf.ageWrite,
        g_NavCandidatePerf.ageCount, ageMs);
    ++g_NavCandidatePerf.collectHits;
    return count;
}

cell_t Native_NavCandidatesCollectRanked(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 16)
        return context->ThrowNativeError("AnneSpawn_NavCandidatesCollectRanked expects 16 parameters");

    int targetClient = params[1];
    std::uint32_t targetId = static_cast<std::uint32_t>(params[2]);
    float minNavDistance = std::max(0.0f, sp_ctof(params[3]));
    float maxNavDistance = sp_ctof(params[4]);
    float maxPathDistance = sp_ctof(params[5]);
    float minSurvivorDistance = sp_ctof(params[6]);
    float maxSnapshotAge = sp_ctof(params[7]);
    float highGroundMinHeight = sp_ctof(params[8]);
    float highGroundDistanceScale = sp_ctof(params[9]);
    int startOffset = params[10];
    int maxResults = params[14];
    if (!std::isfinite(maxNavDistance) || !std::isfinite(maxPathDistance) ||
        !std::isfinite(minSurvivorDistance) || !std::isfinite(maxSnapshotAge) ||
        !std::isfinite(highGroundMinHeight) ||
        !std::isfinite(highGroundDistanceScale) ||
        maxNavDistance < minNavDistance || maxPathDistance <= 0.0f ||
        minSurvivorDistance < 0.0f || maxSnapshotAge < 0.0f ||
        highGroundMinHeight < 0.0f || highGroundDistanceScale <= 0.0f ||
        highGroundDistanceScale > 1.0f || startOffset < 0 || maxResults < 0 ||
        maxResults > kMaxSpatialPoints)
    {
        return context->ThrowNativeError("Invalid ranked Nav candidate collect request");
    }

    cell_t *output = nullptr;
    cell_t *distanceOutput = nullptr;
    cell_t *rankOutput = nullptr;
    cell_t *ageOutput = nullptr;
    cell_t *totalOutput = nullptr;
    if ((maxResults > 0 && !GetCells(context, params[11], output)) ||
        (maxResults > 0 && !GetCells(context, params[12], distanceOutput)) ||
        (maxResults > 0 && !GetCells(context, params[13], rankOutput)) ||
        !GetCells(context, params[15], ageOutput) ||
        !GetCells(context, params[16], totalOutput))
    {
        return context->ThrowNativeError("Invalid ranked Nav candidate collect output");
    }
    ageOutput[0] = sp_ftoc(0.0f);
    totalOutput[0] = 0;

    PumpNavGraph();
    float targetEyeZ;
    if (!GetCandidateTargetEyeZ(
            targetClient, highGroundDistanceScale, targetEyeZ))
    {
        return kCandidatePending;
    }

    std::lock_guard<std::mutex> lock(g_GraphMutex);
    if (!g_NavGraph || !g_NavGraph->complete ||
        g_NavGraphState.load() != kNavGraphReady)
    {
        ++g_NavCandidatePerf.collectUnavailable;
        return kCandidateUnavailable;
    }

    std::shared_ptr<NavCandidateResult> result = FindNavCandidateLocked(
        targetClient, targetId, maxPathDistance, minSurvivorDistance,
        targetEyeZ, highGroundMinHeight, highGroundDistanceScale,
        g_SurvivorSpatialKey, g_BlockedStateVersion);
    if (!result)
    {
        ++g_NavCandidatePerf.collectPending;
        return kCandidatePending;
    }

    float ageMs = static_cast<float>((SteadySeconds() - result->completedAt) * 1000.0);
    if (ageMs > maxSnapshotAge * 1000.0f + 0.01f)
    {
        ++g_NavCandidatePerf.collectPending;
        return kCandidatePending;
    }
    if (result->areaIndices.size() != result->pathDistances.size() ||
        result->areaIndices.size() != result->rankDistances.size())
    {
        ++g_NavCandidatePerf.collectUnavailable;
        return kCandidateUnavailable;
    }

    int total = 0;
    int count = 0;
    for (std::size_t row = 0; row < result->areaIndices.size(); ++row)
    {
        float rawDistance = result->pathDistances[row];
        if (rawDistance + 0.01f < minNavDistance ||
            rawDistance > maxNavDistance + 0.01f)
        {
            continue;
        }
        if (total >= startOffset && count < maxResults)
        {
            output[count] = static_cast<cell_t>(result->areaIndices[row]);
            distanceOutput[count] = sp_ftoc(rawDistance);
            rankOutput[count] = sp_ftoc(result->rankDistances[row]);
            ++count;
        }
        ++total;
    }

    totalOutput[0] = total;
    g_NavCandidatePerf.lastRangeCandidateCount = total;
    ageOutput[0] = sp_ftoc(ageMs);
    RecordCandidatePerfSample(
        g_NavCandidatePerf.resultAgeMs, g_NavCandidatePerf.ageWrite,
        g_NavCandidatePerf.ageCount, ageMs);
    ++g_NavCandidatePerf.collectHits;
    return count;
}

bool ReadTeamTargetArrays(IPluginContext *context, cell_t clientsAddr,
                          cell_t navIdsAddr, int count,
                          std::vector<int> &clients,
                          std::vector<std::uint32_t> &navIds)
{
    if (count <= 0 || count > static_cast<int>(kMaxTeamTargets))
        return false;
    cell_t *clientCells = nullptr;
    cell_t *navCells = nullptr;
    if (!GetCells(context, clientsAddr, clientCells) ||
        !GetCells(context, navIdsAddr, navCells))
    {
        return false;
    }
    clients.resize(static_cast<std::size_t>(count));
    navIds.resize(static_cast<std::size_t>(count));
    for (int row = 0; row < count; ++row)
    {
        clients[static_cast<std::size_t>(row)] = clientCells[row];
        navIds[static_cast<std::size_t>(row)] =
            static_cast<std::uint32_t>(navCells[row]);
    }
    return CanonicalizeTeamTargets(clients, navIds);
}

cell_t Native_NavCandidatesPrepareTeam(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 6)
        return context->ThrowNativeError(
            "AnneSpawn_NavCandidatesPrepareTeam expects 6 parameters");
    int targetCount = params[3];
    float maxPathDistance = sp_ctof(params[4]);
    float minSurvivorDistance = sp_ctof(params[5]);
    float maxSnapshotAge = sp_ctof(params[6]);
    if (!std::isfinite(maxPathDistance) || !std::isfinite(minSurvivorDistance) ||
        !std::isfinite(maxSnapshotAge))
    {
        return context->ThrowNativeError("Invalid team Nav candidate prepare request");
    }
    std::vector<int> targetClients;
    std::vector<std::uint32_t> targetNavIds;
    if (!ReadTeamTargetArrays(context, params[1], params[2], targetCount,
                              targetClients, targetNavIds))
    {
        return kCandidateUnavailable;
    }
    return PrepareTeamNavCandidates(std::move(targetClients), std::move(targetNavIds),
                                    maxPathDistance, minSurvivorDistance,
                                    maxSnapshotAge);
}

// Shared body of AnneSpawn_NavCandidatesCollectTeam / ...CollectTeamEx. The first
// 16 parameters are identical; excludedClients lists survivors that must not
// participate in the nearest-target distance/owner of any row.
cell_t CollectTeamNavCandidates(IPluginContext *context, const cell_t *params,
                                const std::vector<int> &excludedClients,
                                const char *nativeName)
{
    int targetCount = params[3];
    float minNavDistance = std::max(0.0f, sp_ctof(params[4]));
    float maxNavDistance = sp_ctof(params[5]);
    float maxPathDistance = sp_ctof(params[6]);
    float minSurvivorDistance = sp_ctof(params[7]);
    float maxSnapshotAge = sp_ctof(params[8]);
    bool maxInclusive = params[9] != 0;
    int startOffset = params[10];
    int maxResults = params[14];
    if (!std::isfinite(maxNavDistance) || !std::isfinite(maxPathDistance) ||
        !std::isfinite(minSurvivorDistance) || !std::isfinite(maxSnapshotAge) ||
        maxNavDistance < minNavDistance || maxPathDistance <= 0.0f ||
        minSurvivorDistance < 0.0f ||
        maxSnapshotAge < 0.0f || startOffset < 0 || maxResults < 0 ||
        maxResults > kMaxSpatialPoints)
    {
        return context->ThrowNativeError("Invalid team Nav candidate collect request");
    }
    cell_t *output = nullptr;
    cell_t *distanceOutput = nullptr;
    cell_t *ownerOutput = nullptr;
    cell_t *ageOutput = nullptr;
    cell_t *totalOutput = nullptr;
    if ((maxResults > 0 && !GetCells(context, params[11], output)) ||
        (maxResults > 0 && !GetCells(context, params[12], distanceOutput)) ||
        (maxResults > 0 && !GetCells(context, params[13], ownerOutput)) ||
        !GetCells(context, params[15], ageOutput) ||
        !GetCells(context, params[16], totalOutput))
    {
        return context->ThrowNativeError("Invalid team Nav candidate collect output");
    }
    ageOutput[0] = sp_ftoc(0.0f);
    totalOutput[0] = 0;

    std::vector<int> targetClients;
    std::vector<std::uint32_t> targetNavIds;
    if (!ReadTeamTargetArrays(context, params[1], params[2], targetCount,
                              targetClients, targetNavIds))
    {
        return kCandidateUnavailable;
    }

    PumpNavGraph();
    std::shared_ptr<NavCandidateResult> result;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        if (!g_NavGraph || !g_NavGraph->complete ||
            g_NavGraphState.load() != kNavGraphReady)
        {
            ++g_NavCandidatePerf.collectUnavailable;
            return kCandidateUnavailable;
        }
        result = FindNavCandidateLocked(
            targetClients, targetNavIds, maxPathDistance, minSurvivorDistance,
            0.0f, 0.0f, 1.0f, true, g_SurvivorSpatialKey,
            g_BlockedStateVersion);
    }
    if (!result)
    {
        ++g_NavCandidatePerf.collectPending;
        return kCandidatePending;
    }

    float ageMs = static_cast<float>((SteadySeconds() - result->completedAt) * 1000.0);
    if (ageMs > maxSnapshotAge * 1000.0f + 0.01f)
    {
        ++g_NavCandidatePerf.collectPending;
        return kCandidatePending;
    }
    if (result->areaIndices.size() != result->pathDistances.size() ||
        result->areaIndices.size() != result->ownerClients.size() ||
        result->areaIndices.size() != result->flowOrder.size())
    {
        ++g_NavCandidatePerf.collectUnavailable;
        return kCandidateUnavailable;
    }

    // Excluded survivors (already at their SI target cap) drop out of the
    // nearest-target computation: each row is re-resolved against the remaining
    // targets from the per-target layers, so no snapshot rebuild is needed.
    // Excluding every target degenerates to "no exclusion" so the caller still
    // gets a usable candidate set instead of an empty range.
    std::size_t snapshotTargets = result->targetClients.size();
    std::vector<std::uint8_t> activeTargets(snapshotTargets, 1);
    std::size_t activeCount = snapshotTargets;
    for (int excluded : excludedClients)
    {
        for (std::size_t t = 0; t < snapshotTargets; ++t)
        {
            if (activeTargets[t] && result->targetClients[t] == excluded)
            {
                activeTargets[t] = 0;
                --activeCount;
            }
        }
    }
    bool useLayers = activeCount > 0 && activeCount < snapshotTargets &&
                     result->perTargetDistances.size() ==
                         result->areaIndices.size() * snapshotTargets;
    if (activeCount == 0)
        std::fill(activeTargets.begin(), activeTargets.end(), 1);

    std::size_t offset = static_cast<std::size_t>(startOffset);
    std::size_t total = 0;
    int count = 0;
    for (std::uint32_t source : result->flowOrder)
    {
        float distance = result->pathDistances[source];
        int owner = result->ownerClients[source];
        if (useLayers &&
            !AnneResolveTeamCandidateForActiveTargets(
                result->perTargetDistances, result->targetClients, activeTargets,
                source, distance, owner))
        {
            continue;
        }
        if (distance < minNavDistance ||
            (maxInclusive ? distance > maxNavDistance
                          : distance >= maxNavDistance))
            continue;
        if (total >= offset && count < maxResults)
        {
            output[count] = static_cast<cell_t>(result->areaIndices[source]);
            distanceOutput[count] = sp_ftoc(distance);
            ownerOutput[count] = static_cast<cell_t>(owner);
            count++;
        }
        total++;
    }

    totalOutput[0] = static_cast<cell_t>(
        std::min<std::size_t>(total,
                              static_cast<std::size_t>(std::numeric_limits<cell_t>::max())));
    g_NavCandidatePerf.lastRangeCandidateCount = totalOutput[0];
    ageOutput[0] = sp_ftoc(ageMs);

    RecordCandidatePerfSample(
        g_NavCandidatePerf.resultAgeMs, g_NavCandidatePerf.ageWrite,
        g_NavCandidatePerf.ageCount, ageMs);
    ++g_NavCandidatePerf.collectHits;
    (void)nativeName;
    return count;
}

cell_t Native_NavCandidatesCollectTeam(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 16)
        return context->ThrowNativeError(
            "AnneSpawn_NavCandidatesCollectTeam expects 16 parameters");
    return CollectTeamNavCandidates(context, params, {},
                                    "AnneSpawn_NavCandidatesCollectTeam");
}

cell_t Native_NavCandidatesCollectTeamEx(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 18)
        return context->ThrowNativeError(
            "AnneSpawn_NavCandidatesCollectTeamEx expects 18 parameters");

    int excludedCount = params[18];
    if (excludedCount < 0 || excludedCount > kMaxExcludedTeamClients)
        return context->ThrowNativeError("Invalid team Nav candidate exclusion count");

    std::vector<int> excludedClients;
    if (excludedCount > 0)
    {
        cell_t *cells = nullptr;
        if (!GetCells(context, params[17], cells))
            return context->ThrowNativeError("Invalid team Nav candidate exclusion array");
        excludedClients.reserve(static_cast<std::size_t>(excludedCount));
        for (int i = 0; i < excludedCount; ++i)
        {
            if (cells[i] > 0)
                excludedClients.push_back(static_cast<int>(cells[i]));
        }
    }
    return CollectTeamNavCandidates(context, params, excludedClients,
                                    "AnneSpawn_NavCandidatesCollectTeamEx");
}

cell_t Native_NavCandidatesGetPerf(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 4)
        return context->ThrowNativeError("AnneSpawn_NavCandidatesGetPerf expects 4 parameters");
    int timingCount = params[2];
    int counterCount = params[4];
    if (timingCount < 10 || counterCount < 13)
        return context->ThrowNativeError("Nav candidate perf output arrays are too small");

    cell_t *timings = nullptr;
    cell_t *counters = nullptr;
    if (!GetCells(context, params[1], timings) || !GetCells(context, params[3], counters))
        return context->ThrowNativeError("Invalid Nav candidate perf output arrays");

    std::lock_guard<std::mutex> lock(g_GraphMutex);
    auto lastSample = [](const auto &samples, std::size_t write, std::size_t count) {
        if (count == 0)
            return 0.0f;
        std::size_t index = (write + samples.size() - 1) % samples.size();
        return samples[index];
    };
    float values[10] = {
        lastSample(g_NavCandidatePerf.buildMs, g_NavCandidatePerf.buildWrite,
                   g_NavCandidatePerf.buildCount),
        CandidatePerfPercentile(g_NavCandidatePerf.buildMs,
                                g_NavCandidatePerf.buildCount, 0.50f),
        CandidatePerfPercentile(g_NavCandidatePerf.buildMs,
                                g_NavCandidatePerf.buildCount, 0.95f),
        CandidatePerfPercentile(g_NavCandidatePerf.buildMs,
                                g_NavCandidatePerf.buildCount, 0.99f),
        CandidatePerfPercentile(g_NavCandidatePerf.buildMs,
                                g_NavCandidatePerf.buildCount, 1.00f),
        lastSample(g_NavCandidatePerf.resultAgeMs, g_NavCandidatePerf.ageWrite,
                   g_NavCandidatePerf.ageCount),
        CandidatePerfPercentile(g_NavCandidatePerf.resultAgeMs,
                                g_NavCandidatePerf.ageCount, 0.50f),
        CandidatePerfPercentile(g_NavCandidatePerf.resultAgeMs,
                                g_NavCandidatePerf.ageCount, 0.95f),
        CandidatePerfPercentile(g_NavCandidatePerf.resultAgeMs,
                                g_NavCandidatePerf.ageCount, 0.99f),
        CandidatePerfPercentile(g_NavCandidatePerf.resultAgeMs,
                                g_NavCandidatePerf.ageCount, 1.00f),
    };
    for (int i = 0; i < 10; ++i)
        timings[i] = sp_ftoc(values[i]);

    auto toCell = [](std::uint64_t value) {
        return static_cast<cell_t>(std::min<std::uint64_t>(
            value, static_cast<std::uint64_t>(std::numeric_limits<cell_t>::max())));
    };
    counters[0] = static_cast<cell_t>(g_NavCandidatePerf.buildCount);
    counters[1] = toCell(g_NavCandidatePerf.queued);
    counters[2] = toCell(g_NavCandidatePerf.published);
    counters[3] = toCell(g_NavCandidatePerf.cacheHits);
    counters[4] = toCell(g_NavCandidatePerf.coalesced);
    counters[5] = toCell(g_NavCandidatePerf.staleDrops);
    counters[6] = toCell(g_NavCandidatePerf.collectHits);
    counters[7] = toCell(g_NavCandidatePerf.collectPending);
    counters[8] = toCell(g_NavCandidatePerf.collectUnavailable);
    counters[9] = g_NavCandidatePerf.lastCandidateCount;
    counters[10] = static_cast<cell_t>(g_NavCandidateInFlight.size());
    counters[11] = static_cast<cell_t>(g_NavCandidateCache.size());
    counters[12] = g_NavCandidatePerf.lastRangeCandidateCount;
    return 1;
}

cell_t Native_NavCandidatesResetPerf(IPluginContext *, const cell_t *params)
{
    if (params[0] != 0)
        return 0;
    std::lock_guard<std::mutex> lock(g_GraphMutex);
    ResetNavCandidatePerfLocked();
    return 0;
}

cell_t Native_NavGraphGetAreaCount(IPluginContext *, const cell_t *)
{
    std::lock_guard<std::mutex> lock(g_GraphMutex);
    return g_NavGraph ? static_cast<cell_t>(g_NavGraph->navIds.size()) : 0;
}

cell_t Native_NavGraphGetEdgeCount(IPluginContext *, const cell_t *)
{
    std::lock_guard<std::mutex> lock(g_GraphMutex);
    return g_NavGraph ? static_cast<cell_t>(g_NavGraph->edges.size()) : 0;
}

cell_t Native_NavGraphGetDiagnostics(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 2 || params[2] <= 0)
        return context->ThrowNativeError(
            "AnneSpawn_NavGraphGetDiagnostics expects a non-empty output buffer");

    int flags = 0;
    std::string reason;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        int state = PublicNavGraphState();
        const char *stateName = state == kNavGraphReady ? "ready" :
            state == kNavGraphFailed ? "failed" :
            state == kNavGraphBuilding ? "building" :
            state == kNavGraphLoading ? "loading" : "idle";
        reason = "state=";
        reason += stateName;
        reason += " source=";
        reason += g_NavGraphCacheHit ? "cache" : "build";
        if (g_NavMetadata && !g_NavMetadata->mapName.empty())
        {
            reason += " map=";
            reason += g_NavMetadata->mapName;
        }
        if (g_NavMetadata && g_NavMetadata->fingerprint != 0)
        {
            char fingerprintText[40];
            std::snprintf(
                fingerprintText, sizeof(fingerprintText),
                " variant=%016llx",
                static_cast<unsigned long long>(g_NavMetadata->fingerprint));
            reason += fingerprintText;
        }

        std::uint32_t issues = g_NavGraph
            ? g_NavGraph->topologyIssues
            : (g_NavMetadata ? g_NavMetadata->topologyIssues
                             : AnneNavTopologyIssue_None);
        if (g_NavGraph && g_NavGraph->complete)
        {
            flags |= kNavDiagComplete;
            reason += " topology=complete";
        }
        else
        {
            reason += " topology=incomplete";
        }
        if (g_NavGraphCacheHit)
            flags |= kNavDiagCacheHit;
        if (g_NavGraph
            && g_BlockedSnapshotGeneration == g_NavGraphGeneration.load()
            && g_BlockedSnapshot.size() == g_NavGraph->navIds.size())
        {
            char blockerText[128];
            std::snprintf(
                blockerText, sizeof(blockerText),
                " blockers=%llu/%llu blocker_team=%d blocker_valid=%d",
                static_cast<unsigned long long>(g_BlockedSnapshotBlockedCount),
                static_cast<unsigned long long>(g_BlockedSnapshot.size()),
                g_BlockedSnapshotTeam, g_BlockedSnapshotValid ? 1 : 0);
            reason += blockerText;
        }

        auto appendIssue = [&reason](const char *name) {
            reason += reason.find(" issues=") == std::string::npos ? " issues=" : ",";
            reason += name;
        };
        if ((issues & AnneNavTopologyIssue_UnknownArea) != 0)
        {
            flags |= kNavDiagUnknownArea;
            appendIssue("unknown_area");
            reason += " unknown_count=";
            reason += std::to_string(g_NavUnknownAreaCount);
            std::size_t sampleCount = std::min<std::size_t>(
                g_NavUnknownAreaSamples.size(), 3);
            for (std::size_t i = 0; i < sampleCount; ++i)
            {
                const NavUnknownAreaSample &sample = g_NavUnknownAreaSamples[i];
                char sampleText[192];
                std::snprintf(
                    sampleText, sizeof(sampleText),
                    " unknown[%llu]=%u@%u:%s:dir%d:slot%d->0x%llx",
                    static_cast<unsigned long long>(i), sample.sourceNavId,
                    sample.sourceIndex, UnknownConnectionKindName(sample.kind),
                    sample.direction, sample.slot,
                    static_cast<unsigned long long>(sample.targetPointer));
                reason += sampleText;
            }
        }
        if ((issues & AnneNavTopologyIssue_InvalidFloorStorage) != 0)
        {
            flags |= kNavDiagInvalidFloorStorage;
            appendIssue("invalid_floor_storage");
        }
        if ((issues & AnneNavTopologyIssue_InvalidLadderStorage) != 0)
        {
            flags |= kNavDiagInvalidLadderStorage;
            appendIssue("invalid_ladder_storage");
        }
        if ((issues & AnneNavTopologyIssue_DynamicElevator) != 0)
        {
            flags |= kNavDiagDynamicElevator;
            appendIssue("dynamic_elevator");
        }
        if ((issues & AnneNavTopologyIssue_UnresolvedDynamicElevator) != 0)
        {
            flags |= kNavDiagUnresolvedDynamicElevator;
            appendIssue("unresolved_dynamic_elevator");
        }
        if (g_DynamicNav.watching)
        {
            const char *dynamicState = g_DynamicNav.dirty
                ? (g_DynamicNav.moving ? "moving" : "stabilizing")
                : "stable";
            char dynamicText[768];
            std::snprintf(
                dynamicText, sizeof(dynamicText),
                " topology_watch=all_directed topology_areas=%u"
                " topology_floor_edges=%llu topology_ladder_edges=%llu"
                " topology_poll_batch=%llu topology_poll_cursor=%llu"
                " topology_readable=%d topology_captured_hash=%016llx"
                " dynamic_state=%s dynamic_areas=%llu dynamic_elevators=%llu"
                " dynamic_resolved=%d dynamic_list_valid=%d dynamic_epoch=%llu"
                " dynamic_changes=%llu dynamic_rebuilds=%llu dynamic_cache_loads=%llu"
                " dynamic_hash=%016llx dynamic_poll_ms=%.3f/%.3f dynamic_polls=%llu",
                g_DynamicNav.areaCount,
                static_cast<unsigned long long>(g_DynamicNav.floorConnections),
                static_cast<unsigned long long>(g_DynamicNav.ladderConnections),
                static_cast<unsigned long long>(kTopologyPollBatchAreas),
                static_cast<unsigned long long>(g_DynamicNav.topologyPollCursor),
                g_DynamicNav.topologyReadable ? 1 : 0,
                static_cast<unsigned long long>(g_DynamicNav.capturedFingerprint),
                dynamicState,
                static_cast<unsigned long long>(g_DynamicNav.dynamicAreaIndices.size()),
                static_cast<unsigned long long>(g_DynamicNav.elevators.size()),
                g_DynamicNav.entitiesResolved ? 1 : 0,
                g_DynamicNav.areaListValid ? 1 : 0,
                static_cast<unsigned long long>(g_DynamicNav.epoch),
                static_cast<unsigned long long>(g_DynamicNav.changes),
                static_cast<unsigned long long>(g_DynamicNav.rebuilds),
                static_cast<unsigned long long>(g_DynamicNav.cacheLoads),
                static_cast<unsigned long long>(g_DynamicNav.rawFingerprint),
                g_DynamicNav.pollLastMs, g_DynamicNav.pollMaxMs,
                static_cast<unsigned long long>(g_DynamicNav.pollSamples));
            reason += dynamicText;
        }
        if (!g_NavGraphError.empty())
        {
            reason += " note=";
            reason += g_NavGraphError;
        }
        {
            char tacticalText[256];
            std::size_t hidingCount = g_NavGraph ? g_NavGraph->hidingSpots.size() : 0;
            std::snprintf(
                tacticalText, sizeof(tacticalText),
                " hiding_spots=%llu nav_field_active=%d nav_field_rebuilds=%llu"
                " nav_field_ms=%.2f nav_field_hits=%llu nav_field_misses=%llu",
                static_cast<unsigned long long>(hidingCount),
                g_SurvivorFieldActive.load(std::memory_order_relaxed),
                static_cast<unsigned long long>(
                    g_SurvivorFieldRebuilds.load(std::memory_order_relaxed)),
                g_SurvivorFieldLastBuildMs.load(std::memory_order_relaxed),
                static_cast<unsigned long long>(g_SurvivorFieldHits),
                static_cast<unsigned long long>(g_SurvivorFieldMisses));
            reason += tacticalText;
        }
    }
    context->StringToLocal(params[1], params[2], reason.c_str());
    return flags;
}

cell_t Native_NavGraphCollectProgress(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 4)
        return context->ThrowNativeError(
            "AnneSpawn_NavGraphCollectProgress expects 4 parameters");

    int maxResults = params[2];
    bool mapInvalid = params[3] != 0;
    float maxResolveDistance = sp_ctof(params[4]);
    if (maxResults < 0 || maxResults > kMaxSpatialPoints ||
        !std::isfinite(maxResolveDistance) || maxResolveDistance < 0.0f)
        return context->ThrowNativeError("Invalid Nav graph progress request");

    cell_t *output = nullptr;
    if (maxResults > 0 && !GetCells(context, params[1], output))
        return context->ThrowNativeError("Invalid Nav graph progress output array");

    std::lock_guard<std::mutex> lock(g_GraphMutex);
    if (!g_NavGraph || g_NavGraphState.load() != kNavGraphReady)
        return -1;

    int count = std::min(maxResults, static_cast<int>(g_NavGraph->navIds.size()));
    for (int i = 0; i < count; ++i)
    {
        float flow = g_NavGraph->flowDistances[i];
        bool valid = std::isfinite(flow) && flow >= 0.0f &&
                     flow <= g_NavGraph->maxFlowDistance;
        if (!valid && mapInvalid &&
            std::isfinite(g_NavGraph->flowResolveDistances[i]) &&
            (maxResolveDistance <= 0.0f ||
             g_NavGraph->flowResolveDistances[i] <= maxResolveDistance))
        {
            flow = g_NavGraph->resolvedFlowDistances[i];
            valid = std::isfinite(flow) && flow >= 0.0f &&
                    flow <= g_NavGraph->maxFlowDistance;
        }
        output[i] = sp_ftoc(valid ? flow : -1.0f);
    }
    return count;
}

cell_t Native_NavGraphCollectProgressPage(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 5)
        return context->ThrowNativeError(
            "AnneSpawn_NavGraphCollectProgressPage expects 5 parameters");

    int maxResults = params[2];
    int offset = params[3];
    bool mapInvalid = params[4] != 0;
    float maxResolveDistance = sp_ctof(params[5]);
    if (maxResults < 0 || maxResults > kMaxSpatialPoints || offset < 0 ||
        !std::isfinite(maxResolveDistance) || maxResolveDistance < 0.0f)
        return context->ThrowNativeError("Invalid paged Nav graph progress request");

    cell_t *output = nullptr;
    if (maxResults > 0 && !GetCells(context, params[1], output))
        return context->ThrowNativeError(
            "Invalid paged Nav graph progress output array");

    std::lock_guard<std::mutex> lock(g_GraphMutex);
    if (!g_NavGraph || g_NavGraphState.load() != kNavGraphReady)
        return -1;

    int areaCount = static_cast<int>(g_NavGraph->navIds.size());
    if (offset >= areaCount)
        return 0;
    int count = std::min(maxResults, areaCount - offset);
    for (int i = 0; i < count; ++i)
    {
        int areaIndex = offset + i;
        float flow = g_NavGraph->flowDistances[areaIndex];
        bool valid = std::isfinite(flow) && flow >= 0.0f &&
                     flow <= g_NavGraph->maxFlowDistance;
        if (!valid && mapInvalid &&
            std::isfinite(g_NavGraph->flowResolveDistances[areaIndex]) &&
            (maxResolveDistance <= 0.0f ||
             g_NavGraph->flowResolveDistances[areaIndex] <= maxResolveDistance))
        {
            flow = g_NavGraph->resolvedFlowDistances[areaIndex];
            valid = std::isfinite(flow) && flow >= 0.0f &&
                    flow <= g_NavGraph->maxFlowDistance;
        }
        output[i] = sp_ftoc(valid ? flow : -1.0f);
    }
    return count;
}

cell_t Native_GetWorkerCount(IPluginContext *, const cell_t *)
{
    return static_cast<cell_t>(g_Workers.ThreadCount());
}

cell_t Native_SetSurvivorSnapshot(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 6)
        return context->ThrowNativeError("AnneSpawn_SetSurvivorSnapshot expects 6 parameters");

    int count = params[6];
    if (count < 0 || count > kMaxSnapshotClients)
        return context->ThrowNativeError("Invalid survivor snapshot count %d", count);

    cell_t *clients;
    cell_t *incapacitated;
    cell_t *eyes;
    cell_t *eyesLeft;
    cell_t *eyesRight;
    if (!GetCells(context, params[1], clients) || !GetCells(context, params[2], incapacitated) ||
        !GetCells(context, params[3], eyes) || !GetCells(context, params[4], eyesLeft) ||
        !GetCells(context, params[5], eyesRight))
        return context->ThrowNativeError("Invalid survivor snapshot arrays");

    g_SurvivorCount = 0;
    g_MinSurvivorFogEndSq = 0.0f;
    for (int i = 0; i < count; ++i)
    {
        SurvivorSnapshot &snapshot = g_Survivors[static_cast<std::size_t>(i)];
        snapshot.client = clients[i];
        snapshot.incapacitated = incapacitated[i] != 0;
        snapshot.eyes = ReadVector(eyes, i * 3);
        snapshot.eyesLeft = ReadVector(eyesLeft, i * 3);
        snapshot.eyesRight = ReadVector(eyesRight, i * 3);
        if (!gpGlobals || snapshot.client <= 0 || snapshot.client > gpGlobals->maxClients ||
            !IsFiniteVector(snapshot.eyes) || !IsFiniteVector(snapshot.eyesLeft) ||
            !IsFiniteVector(snapshot.eyesRight))
        {
            return context->ThrowNativeError("Invalid survivor snapshot entry %d", i);
        }
        snapshot.fogEndSq = ReadSurvivorFogEndSq(snapshot.client);
        if (snapshot.fogEndSq > 0.0f &&
            (g_MinSurvivorFogEndSq <= 0.0f || snapshot.fogEndSq < g_MinSurvivorFogEndSq))
        {
            g_MinSurvivorFogEndSq = snapshot.fogEndSq;
        }
    }
    g_SurvivorCount = static_cast<std::size_t>(count);
    g_SurvivorSpatialKey = ComputeSurvivorSpatialKey();
    return 1;
}

cell_t Native_ClearSurvivorSnapshot(IPluginContext *, const cell_t *)
{
    g_SurvivorCount = 0;
    g_SurvivorSpatialKey = 0;
    g_MinSurvivorFogEndSq = 0.0f;
    return 0;
}

cell_t Native_TestPointSafety(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 4)
        return context->ThrowNativeError("AnneSpawn_TestPointSafety expects 4 parameters");

    cell_t *positionCells;
    if (!GetCells(context, params[1], positionCells))
        return context->ThrowNativeError("Invalid spawn position");

    Vector position = ReadVector(positionCells);
    if (!IsFiniteVector(position))
        return context->ThrowNativeError("Invalid spawn position vector");
    Vector landing;
    if (!ResolveSpawnLanding(position, landing))
        return kSafetyStuck;
    return IsPointVisible(landing, nullptr, params[2] != 0, params[3] != 0, params[4])
        ? kSafetyVisible
        : kSafetySafe;
}

cell_t Native_TestPointSafetyEx(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 6)
        return context->ThrowNativeError("AnneSpawn_TestPointSafetyEx expects 6 parameters");

    cell_t *positionCells;
    cell_t *landingOut;
    if (!GetCells(context, params[1], positionCells) || !GetCells(context, params[6], landingOut))
        return context->ThrowNativeError("Invalid spawn position or landing output");

    Vector position = ReadVector(positionCells);
    if (!IsFiniteVector(position))
        return context->ThrowNativeError("Invalid spawn position vector");

    void *navArea = CellToPointer(params[2]);
    Vector landing;
    if (!ResolveSpawnLanding(position, landing))
    {
        landingOut[0] = sp_ftoc(position.x);
        landingOut[1] = sp_ftoc(position.y);
        landingOut[2] = sp_ftoc(position.z);
        return kSafetyStuck;
    }

    void *visibilityArea = (position.z - landing.z > kMaxSameAreaDropZ) ? nullptr : navArea;

    landingOut[0] = sp_ftoc(landing.x);
    landingOut[1] = sp_ftoc(landing.y);
    landingOut[2] = sp_ftoc(landing.z);
    return IsPointVisible(landing, visibilityArea, params[3] != 0, params[4] != 0, params[5])
        ? kSafetyVisible
        : kSafetySafe;
}

cell_t Native_IsAreaCompletelyVisible(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 1)
        return context->ThrowNativeError("AnneSpawn_IsAreaCompletelyVisible expects 1 parameter");

    void *navArea = CellToPointer(params[1]);
    return IsAreaCompletelyVisibleFast(navArea) ? 1 : 0;
}

cell_t Native_ComputePointGeometry(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 7)
        return context->ThrowNativeError("AnneSpawn_ComputePointGeometry expects 7 parameters");

    cell_t *positionCells;
    cell_t *centerCells;
    cell_t *targetEyeCells;
    cell_t *minDistanceOut;
    cell_t *targetDistanceOut;
    cell_t *sectorOut;
    if (!GetCells(context, params[1], positionCells) || !GetCells(context, params[2], centerCells) ||
        !GetCells(context, params[4], targetEyeCells) || !GetCells(context, params[5], minDistanceOut) ||
        !GetCells(context, params[6], targetDistanceOut) || !GetCells(context, params[7], sectorOut))
        return context->ThrowNativeError("Invalid geometry parameters");

    float minDistanceSquared;
    float targetDistance;
    int sector;
    ComputeGeometry(ReadVector(positionCells), ReadVector(centerCells), params[3],
                    ReadVector(targetEyeCells), minDistanceSquared, targetDistance, sector);
    *minDistanceOut = sp_ftoc(minDistanceSquared);
    *targetDistanceOut = sp_ftoc(targetDistance);
    *sectorOut = sector;
    return 1;
}

cell_t Native_ComputeGeometryBatch(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 8)
        return context->ThrowNativeError("AnneSpawn_ComputeGeometryBatch expects 8 parameters");

    int count = params[2];
    if (count < 0 || count > kMaxGeometryBatch)
        return context->ThrowNativeError("Invalid geometry batch count %d", count);

    cell_t *positions;
    cell_t *centerCells;
    cell_t *targetEyeCells;
    cell_t *minDistanceOut;
    cell_t *targetDistanceOut;
    cell_t *sectorOut;
    if (!GetCells(context, params[1], positions) || !GetCells(context, params[3], centerCells) ||
        !GetCells(context, params[5], targetEyeCells) || !GetCells(context, params[6], minDistanceOut) ||
        !GetCells(context, params[7], targetDistanceOut) || !GetCells(context, params[8], sectorOut))
        return context->ThrowNativeError("Invalid geometry batch arrays");

    Vector center = ReadVector(centerCells);
    Vector targetEye = ReadVector(targetEyeCells);
    for (int i = 0; i < count; ++i)
    {
        float minDistanceSquared;
        float targetDistance;
        int sector;
        ComputeGeometry(ReadVector(positions, i * 3), center, params[4], targetEye,
                        minDistanceSquared, targetDistance, sector);
        minDistanceOut[i] = sp_ftoc(minDistanceSquared);
        targetDistanceOut[i] = sp_ftoc(targetDistance);
        sectorOut[i] = sector;
    }
    return 1;
}

cell_t Native_SelectTopK(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 4)
        return context->ThrowNativeError("AnneSpawn_SelectTopK expects 4 parameters");

    int count = params[2];
    int topK = params[3];
    if (count < 0 || count > kMaxTopKCandidates || topK < 0)
        return context->ThrowNativeError("Invalid top-k dimensions %d/%d", count, topK);
    topK = std::min(topK, count);

    cell_t *scores;
    cell_t *output;
    if (!GetCells(context, params[1], scores) || !GetCells(context, params[4], output))
        return context->ThrowNativeError("Invalid top-k arrays");

    std::vector<int> indices(count);
    std::iota(indices.begin(), indices.end(), 0);
    auto scoreOrder = [scores](int left, int right) {
        float leftScore = sp_ctof(scores[left]);
        float rightScore = sp_ctof(scores[right]);
        if (!std::isfinite(leftScore))
            leftScore = -std::numeric_limits<float>::infinity();
        if (!std::isfinite(rightScore))
            rightScore = -std::numeric_limits<float>::infinity();
        if (leftScore == rightScore)
            return left < right;
        return leftScore > rightScore;
    };
    std::partial_sort(indices.begin(), indices.begin() + topK, indices.end(), scoreOrder);
    for (int i = 0; i < topK; ++i)
        output[i] = indices[i];
    return topK;
}

cell_t Native_MapNearest2D(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 8)
        return context->ThrowNativeError("AnneSpawn_MapNearest2D expects 8 parameters");

    int validCount = params[3];
    int queryCount = params[5];
    float cellSize = sp_ctof(params[6]);
    float radius = std::max(0.0f, sp_ctof(params[7]));
    if (validCount < 0 || validCount > kMaxSpatialPoints || queryCount < 0 ||
        queryCount > kMaxSpatialPoints || cellSize <= 0.0f)
        return context->ThrowNativeError("Invalid spatial map dimensions");

    cell_t *validXY;
    cell_t *validAreaIndices;
    cell_t *queryXY;
    cell_t *outputAreaIndices;
    if (!GetCells(context, params[1], validXY) || !GetCells(context, params[2], validAreaIndices) ||
        !GetCells(context, params[4], queryXY) || !GetCells(context, params[8], outputAreaIndices))
        return context->ThrowNativeError("Invalid spatial map arrays");

    std::unordered_map<std::uint64_t, std::vector<int>> grid;
    grid.reserve(static_cast<std::size_t>(validCount) * 2);
    for (int i = 0; i < validCount; ++i)
    {
        int cellX = static_cast<int>(std::floor(sp_ctof(validXY[i * 2]) / cellSize));
        int cellY = static_cast<int>(std::floor(sp_ctof(validXY[i * 2 + 1]) / cellSize));
        grid[MakeCellKey(cellX, cellY)].push_back(i);
    }

    int maxLayer = radius > 0.1f ? static_cast<int>(std::ceil(radius / cellSize)) : 6;
    maxLayer = std::clamp(maxLayer, 0, 48);
    float radiusSquared = radius > 0.1f ? radius * radius : -1.0f;

    for (int query = 0; query < queryCount; ++query)
    {
        float queryX = sp_ctof(queryXY[query * 2]);
        float queryY = sp_ctof(queryXY[query * 2 + 1]);
        int queryCellX = static_cast<int>(std::floor(queryX / cellSize));
        int queryCellY = static_cast<int>(std::floor(queryY / cellSize));
        float bestDistanceSquared = std::numeric_limits<float>::max();
        int bestArea = -1;

        for (int layer = 0; layer <= maxLayer; ++layer)
        {
            bool foundThisRing = false;
            int minX = queryCellX - layer;
            int maxX = queryCellX + layer;
            int minY = queryCellY - layer;
            int maxY = queryCellY + layer;

            for (int cellY = minY; cellY <= maxY; ++cellY)
            {
                for (int cellX = minX; cellX <= maxX; ++cellX)
                {
                    if (cellX != minX && cellX != maxX && cellY != minY && cellY != maxY)
                        continue;
                    auto found = grid.find(MakeCellKey(cellX, cellY));
                    if (found == grid.end())
                        continue;

                    for (int validRow : found->second)
                    {
                        float deltaX = queryX - sp_ctof(validXY[validRow * 2]);
                        float deltaY = queryY - sp_ctof(validXY[validRow * 2 + 1]);
                        float distanceSquared = deltaX * deltaX + deltaY * deltaY;
                        if (radiusSquared > 0.0f && distanceSquared > radiusSquared)
                            continue;
                        if (distanceSquared < bestDistanceSquared)
                        {
                            bestDistanceSquared = distanceSquared;
                            bestArea = validAreaIndices[validRow];
                            foundThisRing = true;
                        }
                    }
                }
            }
            if (foundThisRing)
                break;
        }
        outputAreaIndices[query] = bestArea;
    }
    return 1;
}

cell_t Native_PathExists(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 9)
        return context->ThrowNativeError("AnneSpawn_PathExists expects 9 parameters");

    void *navGoal = CellToPointer(params[1]);
    void *navStart = CellToPointer(params[3]);
    if (!navGoal || !navStart)
        return 0;

    float maxPathLength = sp_ctof(params[5]);
    std::uint32_t goalId = static_cast<std::uint32_t>(params[2]);
    std::uint32_t startId = static_cast<std::uint32_t>(params[4]);
    int team = params[7];
    bool ignoreNavBlockers = params[8] != 0;

    // Fast path 1: refresh throttled blocker snapshot (1s cadence) and check exact
    // monotonic interval cache before scanning reachability or dispatching workers.
    // While dynamic topology is dirty, never read or retain an engine fallback result.
    // Guard maxPathLength > 0 because L4D2 NavAreaBuildPath treats 0 as unlimited.
    bool dynamicTopologyDirty = false;
    bool canUseGraph = false;
    std::shared_ptr<AnneNavGraph> graph;
    std::shared_ptr<AnneNavGraphMetadata> metadata;
    std::shared_ptr<ReachabilityResult> reachability;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        dynamicTopologyDirty = g_DynamicNav.dirty;
        graph = g_NavGraph;
        metadata = g_NavMetadata;
        canUseGraph = graph && graph->complete;
    }

    if (canUseGraph && team == kTeamInfected && metadata &&
        metadata->areaPointers.size() == graph->navIds.size())
    {
        RefreshBlockedSnapshot(*graph, *metadata, team, ignoreNavBlockers);
    }

    bool validPositiveLimit = std::isfinite(maxPathLength) && maxPathLength > 0.0f;
    bool useCache = params[9] != 0 && !dynamicTopologyDirty && validPositiveLimit;
    int blockedEpoch = CurrentBlockedEpoch();
    if (useCache && g_PathCacheEpoch != blockedEpoch)
    {
        g_PathCache.clear();
        g_PathCacheEpoch = blockedEpoch;
    }

    PathCacheKey key{
        goalId,
        startId,
        blockedEpoch,
        static_cast<std::int16_t>(team),
        ignoreNavBlockers,
    };
    if (useCache)
    {
        auto found = g_PathCache.find(key);
        if (found != g_PathCache.end())
        {
            if (maxPathLength >= found->second.minPassedLength)
                return 1;
            if (maxPathLength <= found->second.maxFailedLength)
                return 0;
        }
    }

    // Fast path 2: reuse reverse reachability already computed by team/single
    // candidate snapshots (or prior PrepareReachability) without queuing duplicate jobs.
    if (canUseGraph && validPositiveLimit)
    {
        {
            std::lock_guard<std::mutex> lock(g_GraphMutex);
            graph = g_NavGraph;
            reachability = FindReachabilityLocked(
                startId, maxPathLength + AnneNavGraph::kBoundarySlack,
                team, ignoreNavBlockers, true);
        }
        if (!reachability)
        {
            PrepareReachability(startId, maxPathLength + AnneNavGraph::kBoundarySlack,
                                team, ignoreNavBlockers);
            std::lock_guard<std::mutex> lock(g_GraphMutex);
            graph = g_NavGraph;
            reachability = FindReachabilityLocked(
                startId, maxPathLength + AnneNavGraph::kBoundarySlack,
                team, ignoreNavBlockers, true);
        }
    }
    if (graph && graph->complete && reachability)
    {
        std::uint32_t goalIndex;
        if (graph->FindIndex(goalId, goalIndex))
        {
            float distance = reachability->distances[goalIndex];
            if (!std::isfinite(distance))
            {
                return 0;
            }
            else
            {
                bool special = reachability->usesSpecialEdge[goalIndex] != 0;
                if (!special && distance <= maxPathLength - AnneNavGraph::kBoundarySlack)
                    return 1;
                if (!special && distance > maxPathLength + AnneNavGraph::kBoundarySlack)
                    return 0;
            }
        }
    }

    // ShortestPathCost is stateless in L4D2. Give its reference parameter valid aligned storage
    // instead of relying on the null storage used by the equivalent Left4DHooks SDKCall.
    alignas(void *) std::uint8_t shortestPathCost = 0;
    bool result = g_NavAreaBuildPath(navGoal, navStart, nullptr, nullptr,
                                     &shortestPathCost, nullptr,
                                     maxPathLength, team, ignoreNavBlockers);
    if (useCache)
    {
        PathCacheBounds &bounds = g_PathCache[key];
        if (result)
            bounds.minPassedLength = std::min(bounds.minPassedLength, maxPathLength);
        else
            bounds.maxFailedLength = std::max(bounds.maxFailedLength, maxPathLength);
    }
    return result ? 1 : 0;
}

cell_t Native_ClearPathCache(IPluginContext *, const cell_t *)
{
    g_PathCache.clear();
    g_PathCacheEpoch = -1;
    return 0;
}

bool IsNavMetadataLive(const AnneNavGraphMetadata &metadata)
{
    if (!g_TheNavAreas || metadata.areaPointers.empty())
        return false;
    void *areaList = ReadField<void *>(g_TheNavAreas, 0);
    int areaCount = ReadField<int>(g_TheNavAreas, g_NavAreasCountOffset);
    if (!areaList || areaCount <= 0 ||
        reinterpret_cast<std::uintptr_t>(areaList) != metadata.navAreasListPointer ||
        static_cast<std::size_t>(areaCount) != metadata.areaPointers.size())
    {
        return false;
    }

    auto *areas = reinterpret_cast<void *const *>(areaList);
    const std::size_t count = metadata.areaPointers.size();
    if (reinterpret_cast<std::uintptr_t>(areas[0]) != metadata.areaPointers.front() ||
        reinterpret_cast<std::uintptr_t>(areas[count - 1]) != metadata.areaPointers.back())
    {
        return false;
    }
    if (count > 2 &&
        reinterpret_cast<std::uintptr_t>(areas[count / 2]) != metadata.areaPointers[count / 2])
    {
        return false;
    }
    return true;
}

void EnsurePlayerLookOffsetsResolved()
{
    if (g_PlayerLookOffsetsResolved || !gamehelpers)
        return;
    g_PlayerLookOffsetsResolved = true;

    sm_sendprop_info_t info{};
    if (gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_angEyeAngles[0]", &info))
        g_EyeAnglePitchOffset = info.actual_offset;
    if (gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_angEyeAngles[1]", &info))
        g_EyeAngleYawOffset = info.actual_offset;
    if (gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_vecViewOffset[2]", &info))
        g_ViewOffsetZOffset = info.actual_offset;
}

bool TryGetEntityOrigin(int entityIndex, Vector &outOrigin)
{
    if (entityIndex <= 0 || !gpGlobals || entityIndex >= gpGlobals->maxEntities || !gamehelpers)
        return false;

    if (entityIndex <= gpGlobals->maxClients)
    {
        IGamePlayer *player = playerhelpers ? playerhelpers->GetGamePlayer(entityIndex) : nullptr;
        if (!player || !player->IsInGame())
            return false;
        IPlayerInfo *info = player->GetPlayerInfo();
        if (!info)
            return false;
        Vector origin = info->GetAbsOrigin();
        if (!IsFiniteVector(origin))
            return false;
        outOrigin = origin;
        return true;
    }

    CBaseEntity *entity = gamehelpers->ReferenceToEntity(entityIndex);
    if (!entity)
        return false;
    datamap_t *map = gamehelpers->GetDataMap(entity);
    if (!map)
        return false;
    sm_datatable_info_t info{};
    if (!gamehelpers->FindDataMapInfo(map, "m_vecAbsOrigin", &info) || info.actual_offset < 0)
        return false;
    Vector origin(
        ReadField<float>(entity, info.actual_offset),
        ReadField<float>(entity, info.actual_offset + 4),
        ReadField<float>(entity, info.actual_offset + 8));
    if (!IsFiniteVector(origin))
        return false;
    outOrigin = origin;
    return true;
}

bool ResolveEntityNavAreaIndex(
    int entityIndex, const AnneNavGraph &graph,
    std::uint32_t &outAreaIndex, Vector *outOrigin = nullptr, bool *outHasOrigin = nullptr)
{
    if (outHasOrigin)
        *outHasOrigin = false;
    if (entityIndex <= 0 || !gpGlobals || entityIndex >= gpGlobals->maxEntities || !gamehelpers)
        return false;

    CBaseEntity *entity = gamehelpers->ReferenceToEntity(entityIndex);
    if (!entity)
        return false;

    Vector origin(0.0f, 0.0f, 0.0f);
    bool hasOrigin = TryGetEntityOrigin(entityIndex, origin);
    if (outOrigin && hasOrigin)
        *outOrigin = origin;
    if (outHasOrigin)
        *outHasOrigin = hasOrigin;

    if (entityIndex <= gpGlobals->maxClients)
    {
        IGamePlayer *player = playerhelpers ? playerhelpers->GetGamePlayer(entityIndex) : nullptr;
        if (!player || !player->IsInGame())
            return false;
        if (g_GetLastKnownAreaVtableIndex >= 0 && g_NavAreaIdOffset >= 0)
        {
            void *area = CallVirtual<void *>(entity, g_GetLastKnownAreaVtableIndex);
            if (area)
            {
                std::uint32_t navId = ReadField<std::uint32_t>(area, g_NavAreaIdOffset);
                if (graph.FindIndex(navId, outAreaIndex))
                    return true;
            }
        }
    }

    if (!hasOrigin)
        return false;
    return graph.FindNearestAreaIndex(origin.x, origin.y, origin.z, outAreaIndex, 1024.0f);
}

void ComputeForwardFromAngles(float pitchDeg, float yawDeg, float &fx, float &fy, float &fz)
{
    constexpr float kDegToRad = 3.14159265358979323846f / 180.0f;
    float pitchRad = pitchDeg * kDegToRad;
    float yawRad = yawDeg * kDegToRad;
    float cp = std::cos(pitchRad);
    float sp = std::sin(pitchRad);
    float cy = std::cos(yawRad);
    float sy = std::sin(yawRad);
    fx = cp * cy;
    fy = cp * sy;
    fz = -sp;
}

void CollectLiveTacticalSurvivors(
    const AnneNavGraph &graph,
    std::vector<AnneTacticalSurvivorInfo> *outSurvivors,
    std::vector<AnneNavSearchTarget> *outTargets,
    float *outMinFogEndSq)
{
    if (outSurvivors)
        outSurvivors->clear();
    if (outTargets)
        outTargets->clear();
    if (outMinFogEndSq)
        *outMinFogEndSq = 0.0f;

    if (!gpGlobals || !gamehelpers || !playerhelpers)
        return;

    EnsurePlayerLookOffsetsResolved();

    int maxClients = std::min(gpGlobals->maxClients, AnneSurvivorNavField::kMaxClients);
    for (int client = 1; client <= maxClients; ++client)
    {
        IGamePlayer *gp = playerhelpers->GetGamePlayer(client);
        if (!gp || !gp->IsInGame())
            continue;
        IPlayerInfo *info = gp->GetPlayerInfo();
        if (!info || info->GetTeamIndex() != kTeamSurvivor || info->IsDead())
            continue;

        CBaseEntity *entity = gamehelpers->ReferenceToEntity(client);
        if (!entity)
            continue;

        Vector origin(0.0f, 0.0f, 0.0f);
        bool hasOrigin = false;
        std::uint32_t areaIndex = 0;
        if (!ResolveEntityNavAreaIndex(client, graph, areaIndex, &origin, &hasOrigin))
            continue;

        if (outTargets && outTargets->size() < kMaxSurvivorFieldTargets)
            outTargets->push_back({areaIndex, client});

        if (outSurvivors)
        {
            AnneTacticalSurvivorInfo surv;
            surv.client = client;
            surv.areaIndex = areaIndex;
            if (!hasOrigin)
            {
                const float *c = &graph.centers[static_cast<std::size_t>(areaIndex) * 3];
                origin = Vector(c[0], c[1], c[2]);
            }
            float viewOffsetZ = 62.0f;
            if (g_ViewOffsetZOffset >= 0)
            {
                float z = ReadField<float>(entity, g_ViewOffsetZOffset);
                if (std::isfinite(z) && z >= 8.0f && z <= 96.0f)
                    viewOffsetZ = z;
            }
            surv.eyeX = origin.x;
            surv.eyeY = origin.y;
            surv.eyeZ = origin.z + viewOffsetZ;

            float pitch = 0.0f;
            float yaw = 0.0f;
            if (g_EyeAnglePitchOffset >= 0 && g_EyeAngleYawOffset >= 0)
            {
                pitch = ReadField<float>(entity, g_EyeAnglePitchOffset);
                yaw = ReadField<float>(entity, g_EyeAngleYawOffset);
            }
            else
            {
                QAngle ang = info->GetAbsAngles();
                pitch = ang.x;
                yaw = ang.y;
            }
            if (!std::isfinite(pitch))
                pitch = 0.0f;
            if (!std::isfinite(yaw))
                yaw = 0.0f;
            ComputeForwardFromAngles(pitch, yaw, surv.forwardX, surv.forwardY, surv.forwardZ);

            surv.fogEndSq = ReadSurvivorFogEndSq(client);
            if (outMinFogEndSq && surv.fogEndSq > 0.0f &&
                (*outMinFogEndSq <= 0.0f || surv.fogEndSq < *outMinFogEndSq))
            {
                *outMinFogEndSq = surv.fogEndSq;
            }
            outSurvivors->push_back(surv);
        }
    }
}

struct TacticalVisibilityContext
{
    const AnneNavGraphMetadata *metadata = nullptr;
    const AnneNavGraph *graph = nullptr;
    const std::vector<AnneTacticalSurvivorInfo> *survivors = nullptr;
    float minFogEndSq = 0.0f;
};

bool TacticalAreaVisibleCallback(std::uint32_t areaIndex, void *userData)
{
    const auto *ctx = static_cast<const TacticalVisibilityContext *>(userData);
    if (!ctx || !ctx->metadata || !ctx->graph || !ctx->survivors ||
        ctx->survivors->empty() || g_NavAreaCompleteVisOffset < 0 ||
        areaIndex >= ctx->metadata->areaPointers.size())
    {
        return false;
    }

    void *area = reinterpret_cast<void *>(ctx->metadata->areaPointers[areaIndex]);
    if (!area)
        return false;
    if (ReadField<std::uint8_t>(area, g_NavAreaCompleteVisOffset) == 0)
        return false;

    if (ctx->minFogEndSq > 0.0f)
    {
        const float *c = &ctx->graph->centers[static_cast<std::size_t>(areaIndex) * 3];
        float minDistSq = std::numeric_limits<float>::infinity();
        for (const AnneTacticalSurvivorInfo &surv : *ctx->survivors)
        {
            float dx = c[0] - surv.eyeX;
            float dy = c[1] - surv.eyeY;
            float dz = c[2] - surv.eyeZ;
            float dSq = dx * dx + dy * dy + dz * dz;
            if (dSq < minDistSq)
                minDistSq = dSq;
        }
        if (minDistSq >= ctx->minFogEndSq)
            return false;
    }
    return true;
}

const AnneSurvivorNavField *AcquireActiveSurvivorFieldLockFree()
{
    int slot = g_SurvivorFieldActive.load(std::memory_order_acquire);
    if (slot < 0 || slot > 1)
        return nullptr;
    const AnneSurvivorNavField &field = g_SurvivorFieldSlots[slot];
    std::uint64_t generation = g_NavGraphGeneration.load(std::memory_order_acquire);
    if (field.graphGeneration != generation)
        return nullptr;
    if (SteadySeconds() - field.builtAt > kSurvivorFieldMaxAgeSeconds)
        return nullptr;
    return &field;
}

void TriggerSurvivorNavFieldRefresh()
{
    if (g_NavGraphState.load(std::memory_order_acquire) != kNavGraphReady)
        return;
    if (g_SurvivorFieldInFlight.load(std::memory_order_acquire))
        return;

    double now = SteadySeconds();
    if (g_SurvivorFieldLastTriggerAt > 0.0 &&
        now - g_SurvivorFieldLastTriggerAt < kSurvivorFieldRefreshSeconds)
    {
        return;
    }
    g_SurvivorFieldLastTriggerAt = now;

    std::shared_ptr<AnneNavGraph> graph;
    std::shared_ptr<AnneNavGraphMetadata> metadata;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        graph = g_NavGraph;
        metadata = g_NavMetadata;
    }
    if (!graph || !graph->complete || !metadata || !IsNavMetadataLive(*metadata) ||
        metadata->areaPointers.size() != graph->navIds.size())
    {
        return;
    }

    if (!RefreshBlockedSnapshot(*graph, *metadata, kTeamInfected, false))
        return;

    std::vector<AnneNavSearchTarget> targets;
    CollectLiveTacticalSurvivors(*graph, nullptr, &targets, nullptr);
    if (targets.empty())
        return;

    int activeSlot = g_SurvivorFieldActive.load(std::memory_order_acquire);
    int writeSlot = (activeSlot == 0) ? 1 : 0;
    std::uint64_t generation = g_NavGraphGeneration.load(std::memory_order_acquire);
    int blockedEpoch = CurrentBlockedEpoch();
    std::vector<std::uint8_t> blocked = g_BlockedSnapshot;

    g_SurvivorFieldInFlight.store(true, std::memory_order_release);
    std::shared_ptr<void> inFlightGuard(nullptr, [](void *) {
        g_SurvivorFieldInFlight.store(false, std::memory_order_release);
    });

    g_Workers.Enqueue(
        [graph = std::move(graph), blocked = std::move(blocked),
         targets = std::move(targets), writeSlot, generation, blockedEpoch,
         inFlightGuard = std::move(inFlightGuard)]() mutable {
            if (g_NavGraphGeneration.load(std::memory_order_acquire) != generation)
                return;

            double buildStart = SteadySeconds();
            AnneSurvivorNavField &dst = g_SurvivorFieldSlots[writeSlot];
            bool ok = AnneBuildSurvivorNavField(
                *graph, targets, kSurvivorFieldMaxDistance, blocked, dst);
            double buildEnd = SteadySeconds();
            if (!ok)
                return;

            dst.graphGeneration = generation;
            dst.blockedEpoch = blockedEpoch;
            dst.builtAt = buildEnd;

            if (g_NavGraphGeneration.load(std::memory_order_acquire) != generation)
                return;

            g_SurvivorFieldActive.store(writeSlot, std::memory_order_release);
            g_SurvivorFieldRebuilds.fetch_add(1, std::memory_order_relaxed);
            g_SurvivorFieldLastBuildMs.store(
                static_cast<float>((buildEnd - buildStart) * 1000.0),
                std::memory_order_relaxed);
        });
}

void OnGameFrame(bool simulating)
{
    if (!simulating)
        return;
    TriggerSurvivorNavFieldRefresh();
}

cell_t Native_GetNavDistToSurvivor(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 3)
        return context->ThrowNativeError(
            "AnneSpawn_GetNavDistToSurvivor expects 3 parameters");

    cell_t *outDistCell = nullptr;
    if (!GetCells(context, params[3], outDistCell))
        return context->ThrowNativeError("Invalid outDist reference");
    *outDistCell = sp_ftoc(-1.0f);

    int fromEntity = params[1];
    int survivorClient = params[2];
    if (fromEntity <= 0 || survivorClient < 1 || survivorClient > AnneSurvivorNavField::kMaxClients)
    {
        ++g_SurvivorFieldMisses;
        return 0;
    }

    const AnneNavGraph *graph = g_MainThreadNavGraph;
    const AnneSurvivorNavField *field = AcquireActiveSurvivorFieldLockFree();
    if (!graph || !graph->complete || !field)
    {
        ++g_SurvivorFieldMisses;
        return 0;
    }

    Vector fromOrigin(0.0f, 0.0f, 0.0f);
    bool hasFromOrigin = false;
    std::uint32_t fromAreaIndex = 0;
    if (!ResolveEntityNavAreaIndex(fromEntity, *graph, fromAreaIndex, &fromOrigin, &hasFromOrigin))
    {
        ++g_SurvivorFieldMisses;
        return 0;
    }

    float navDist = 0.0f;
    if (!field->GetDistance(fromAreaIndex, survivorClient, navDist))
    {
        ++g_SurvivorFieldMisses;
        return 0;
    }

    // Refine exact 3D distance when entity and survivor share the same NavArea.
    if (navDist <= 0.01f && hasFromOrigin)
    {
        Vector survOrigin(0.0f, 0.0f, 0.0f);
        if (TryGetEntityOrigin(survivorClient, survOrigin))
            navDist = (fromOrigin - survOrigin).Length();
    }

    *outDistCell = sp_ftoc(navDist);
    ++g_SurvivorFieldHits;
    return 1;
}

cell_t Native_PickNearestSurvivorByNav(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 4)
        return context->ThrowNativeError(
            "AnneSpawn_PickNearestSurvivorByNav expects 4 parameters");

    cell_t *outDistCell = nullptr;
    if (!GetCells(context, params[4], outDistCell))
        return context->ThrowNativeError("Invalid outDist reference");
    *outDistCell = sp_ftoc(-1.0f);

    int infectedClient = params[1];
    int numCandidates = params[3];
    if (numCandidates < 0 || numCandidates > kMaxSnapshotClients)
        return context->ThrowNativeError("Invalid candidate count %d", numCandidates);
    if (numCandidates == 0 || infectedClient <= 0)
    {
        ++g_SurvivorFieldMisses;
        return 0;
    }

    cell_t *candidateCells = nullptr;
    if (!GetCells(context, params[2], candidateCells))
        return context->ThrowNativeError("Invalid candidates array");

    const AnneNavGraph *graph = g_MainThreadNavGraph;
    const AnneSurvivorNavField *field = AcquireActiveSurvivorFieldLockFree();
    if (!graph || !graph->complete || !field)
    {
        ++g_SurvivorFieldMisses;
        return 0;
    }

    Vector fromOrigin(0.0f, 0.0f, 0.0f);
    bool hasFromOrigin = false;
    std::uint32_t fromAreaIndex = 0;
    if (!ResolveEntityNavAreaIndex(
            infectedClient, *graph, fromAreaIndex, &fromOrigin, &hasFromOrigin))
    {
        ++g_SurvivorFieldMisses;
        return 0;
    }

    int bestClient = 0;
    float bestDist = std::numeric_limits<float>::infinity();
    for (int i = 0; i < numCandidates; ++i)
    {
        int cand = candidateCells[i];
        float dist = 0.0f;
        if (!field->GetDistance(fromAreaIndex, cand, dist))
            continue;
        if (dist <= 0.01f && hasFromOrigin)
        {
            Vector survOrigin(0.0f, 0.0f, 0.0f);
            if (TryGetEntityOrigin(cand, survOrigin))
                dist = (fromOrigin - survOrigin).Length();
        }
        if (dist + 0.01f < bestDist)
        {
            bestDist = dist;
            bestClient = cand;
        }
    }

    if (bestClient <= 0 || !std::isfinite(bestDist))
    {
        ++g_SurvivorFieldMisses;
        return 0;
    }

    *outDistCell = sp_ftoc(bestDist);
    ++g_SurvivorFieldHits;
    return bestClient;
}

cell_t Native_FindTacticalAmbushSpot(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 5)
        return context->ThrowNativeError(
            "AnneSpawn_FindTacticalAmbushSpot expects 5 parameters");

    int infectedClient = params[1];
    int role = params[2];
    float minDist = sp_ctof(params[3]);
    float maxDist = sp_ctof(params[4]);
    cell_t *outPosCells = nullptr;
    if (!GetCells(context, params[5], outPosCells))
        return context->ThrowNativeError("Invalid outPos vector");
    outPosCells[0] = sp_ftoc(0.0f);
    outPosCells[1] = sp_ftoc(0.0f);
    outPosCells[2] = sp_ftoc(0.0f);

    if (!std::isfinite(minDist) || !std::isfinite(maxDist) ||
        minDist < 0.0f || maxDist <= 0.0f || minDist > maxDist)
    {
        return context->ThrowNativeError("Invalid ambush distance range");
    }

    const AnneNavGraph *graph = g_MainThreadNavGraph;
    std::shared_ptr<AnneNavGraphMetadata> metadata;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        metadata = g_NavMetadata;
    }
    if (!graph || !graph->complete || !metadata || !IsNavMetadataLive(*metadata) ||
        metadata->areaPointers.size() != graph->navIds.size())
    {
        return 0;
    }

    std::uint32_t infectedAreaIndex = 0;
    if (!ResolveEntityNavAreaIndex(infectedClient, *graph, infectedAreaIndex))
        return 0;

    if (!RefreshBlockedSnapshot(*graph, *metadata, kTeamInfected, false))
        return 0;

    std::vector<AnneTacticalSurvivorInfo> survivors;
    float minFogEndSq = 0.0f;
    CollectLiveTacticalSurvivors(*graph, &survivors, nullptr, &minFogEndSq);

    TacticalVisibilityContext visCtx;
    visCtx.metadata = metadata.get();
    visCtx.graph = graph;
    visCtx.survivors = &survivors;
    visCtx.minFogEndSq = minFogEndSq;

    const AnneSurvivorNavField *field = AcquireActiveSurvivorFieldLockFree();
    float outPos[3] = {0.0f, 0.0f, 0.0f};
    if (!AnneFindTacticalAmbushSpot(
            *graph, infectedAreaIndex, role, minDist, maxDist,
            g_BlockedSnapshot, TacticalAreaVisibleCallback, &visCtx,
            survivors, field, outPos))
    {
        return 0;
    }

    outPosCells[0] = sp_ftoc(outPos[0]);
    outPosCells[1] = sp_ftoc(outPos[1]);
    outPosCells[2] = sp_ftoc(outPos[2]);
    return 1;
}

cell_t Native_ComputeTacticalWaypoint(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 6)
        return context->ThrowNativeError(
            "AnneSpawn_ComputeTacticalWaypoint expects 6 parameters");

    int infectedClient = params[1];
    int targetClient = params[2];
    int role = params[3];
    int fireCount = params[5];
    cell_t *outPosCells = nullptr;
    if (!GetCells(context, params[6], outPosCells))
        return context->ThrowNativeError("Invalid outPos vector");
    outPosCells[0] = sp_ftoc(0.0f);
    outPosCells[1] = sp_ftoc(0.0f);
    outPosCells[2] = sp_ftoc(0.0f);

    if (fireCount < 0 || fireCount > kMaxTacticalFireHazards)
        return context->ThrowNativeError("Invalid fire hazard count %d", fireCount);

    std::vector<AnneFireHazard> fires;
    if (fireCount > 0)
    {
        cell_t *outer = nullptr;
        if (!GetCells(context, params[4], outer))
            return context->ThrowNativeError("Invalid firePos 2D array");
        bool directArrays = context->GetRuntime() && context->GetRuntime()->UsesDirectArrays();
        fires.reserve(static_cast<std::size_t>(fireCount));
        for (int i = 0; i < fireCount; ++i)
        {
            cell_t rowLocalAddr = directArrays
                ? outer[i]
                : (params[4] + i * static_cast<cell_t>(sizeof(cell_t)) + outer[i]);
            cell_t *row = nullptr;
            if (!GetCells(context, rowLocalAddr, row))
                return context->ThrowNativeError("Invalid firePos row %d", i);
            Vector pos = ReadVector(row);
            if (IsFiniteVector(pos))
                fires.push_back({pos.x, pos.y, pos.z});
        }
    }

    const AnneNavGraph *graph = g_MainThreadNavGraph;
    std::shared_ptr<AnneNavGraphMetadata> metadata;
    {
        std::lock_guard<std::mutex> lock(g_GraphMutex);
        metadata = g_NavMetadata;
    }
    if (!graph || !graph->complete || !metadata || !IsNavMetadataLive(*metadata) ||
        metadata->areaPointers.size() != graph->navIds.size())
    {
        return 0;
    }

    std::uint32_t startAreaIndex = 0;
    std::uint32_t goalAreaIndex = 0;
    if (!ResolveEntityNavAreaIndex(infectedClient, *graph, startAreaIndex) ||
        !ResolveEntityNavAreaIndex(targetClient, *graph, goalAreaIndex))
    {
        return 0;
    }

    if (!RefreshBlockedSnapshot(*graph, *metadata, kTeamInfected, false))
        return 0;

    std::vector<AnneTacticalSurvivorInfo> survivors;
    float minFogEndSq = 0.0f;
    CollectLiveTacticalSurvivors(*graph, &survivors, nullptr, &minFogEndSq);

    TacticalVisibilityContext visCtx;
    visCtx.metadata = metadata.get();
    visCtx.graph = graph;
    visCtx.survivors = &survivors;
    visCtx.minFogEndSq = minFogEndSq;

    float outPos[3] = {0.0f, 0.0f, 0.0f};
    if (!AnneComputeTacticalWaypoint(
            *graph, startAreaIndex, goalAreaIndex, role,
            g_BlockedSnapshot, TacticalAreaVisibleCallback, &visCtx,
            survivors, fires, outPos))
    {
        return 0;
    }

    outPosCells[0] = sp_ftoc(outPos[0]);
    outPosCells[1] = sp_ftoc(outPos[1]);
    outPosCells[2] = sp_ftoc(outPos[2]);
    return 1;
}

sp_nativeinfo_t g_Natives[] = {
    {"AnneSpawn_IsActive", Native_IsActive},
    {"AnneSpawn_NavGraphStart", Native_NavGraphStart},
    {"AnneSpawn_NavGraphPump", Native_NavGraphPump},
    {"AnneSpawn_NavGraphStop", Native_NavGraphStop},
    {"AnneSpawn_NavGraphPrepareRange", Native_NavGraphPrepareRange},
    {"AnneSpawn_NavGraphCollectRange", Native_NavGraphCollectRange},
    {"AnneSpawn_NavGraphGetPathDistance", Native_NavGraphGetPathDistance},
    {"AnneSpawn_NavCandidatesPrepare", Native_NavCandidatesPrepare},
    {"AnneSpawn_NavCandidatesCollect", Native_NavCandidatesCollect},
    {"AnneSpawn_NavCandidatesPrepareRanked", Native_NavCandidatesPrepareRanked},
    {"AnneSpawn_NavCandidatesCollectRanked", Native_NavCandidatesCollectRanked},
    {"AnneSpawn_NavCandidatesPrepareTeam", Native_NavCandidatesPrepareTeam},
    {"AnneSpawn_NavCandidatesCollectTeam", Native_NavCandidatesCollectTeam},
    {"AnneSpawn_NavCandidatesCollectTeamEx", Native_NavCandidatesCollectTeamEx},
    {"AnneSpawn_NavCandidatesGetPerf", Native_NavCandidatesGetPerf},
    {"AnneSpawn_NavCandidatesResetPerf", Native_NavCandidatesResetPerf},
    {"AnneSpawn_NavGraphGetAreaCount", Native_NavGraphGetAreaCount},
    {"AnneSpawn_NavGraphGetEdgeCount", Native_NavGraphGetEdgeCount},
    {"AnneSpawn_NavGraphGetDiagnostics", Native_NavGraphGetDiagnostics},
    {"AnneSpawn_NavGraphCollectProgress", Native_NavGraphCollectProgress},
    {"AnneSpawn_NavGraphCollectProgressPage", Native_NavGraphCollectProgressPage},
    {"AnneSpawn_GetWorkerCount", Native_GetWorkerCount},
    {"AnneSpawn_SetSurvivorSnapshot", Native_SetSurvivorSnapshot},
    {"AnneSpawn_ClearSurvivorSnapshot", Native_ClearSurvivorSnapshot},
    {"AnneSpawn_TestPointSafety", Native_TestPointSafety},
    {"AnneSpawn_TestPointSafetyEx", Native_TestPointSafetyEx},
    {"AnneSpawn_IsAreaCompletelyVisible", Native_IsAreaCompletelyVisible},
    {"AnneSpawn_ComputePointGeometry", Native_ComputePointGeometry},
    {"AnneSpawn_ComputeGeometryBatch", Native_ComputeGeometryBatch},
    {"AnneSpawn_SelectTopK", Native_SelectTopK},
    {"AnneSpawn_MapNearest2D", Native_MapNearest2D},
    {"AnneSpawn_PathExists", Native_PathExists},
    {"AnneSpawn_ClearPathCache", Native_ClearPathCache},
    {"AnneSpawn_GetNavDistToSurvivor", Native_GetNavDistToSurvivor},
    {"AnneSpawn_PickNearestSurvivorByNav", Native_PickNearestSurvivorByNav},
    {"AnneSpawn_FindTacticalAmbushSpot", Native_FindTacticalAmbushSpot},
    {"AnneSpawn_ComputeTacticalWaypoint", Native_ComputeTacticalWaypoint},
    {nullptr, nullptr},
};
}

AnneSpawnAccelExtension g_AnneSpawnAccel;
CGlobalVars *gpGlobals = nullptr;
SMEXT_LINK(&g_AnneSpawnAccel);

bool AnneSpawnAccelExtension::SDK_OnMetamodLoad(ISmmAPI *ismm, char *error, size_t maxlen, bool)
{
    GET_V_IFACE_CURRENT(GetEngineFactory, g_pCVar, ICvar, CVAR_INTERFACE_VERSION);
    GET_V_IFACE_ANY(GetEngineFactory, g_EngineTrace, IEngineTrace, INTERFACEVERSION_ENGINETRACE_SERVER);
    GET_V_IFACE_ANY(GetEngineFactory, g_StaticPropMgr, IStaticPropMgrServer,
                    INTERFACEVERSION_STATICPROPMGR_SERVER);
    gpGlobals = ismm->GetCGlobals();
    if (!g_pCVar || !g_EngineTrace || !g_StaticPropMgr || !gpGlobals)
    {
        std::snprintf(error, maxlen,
                      "Could not resolve ICvar, engine trace, static prop manager, or CGlobalVars");
        return false;
    }
    return true;
}

bool AnneSpawnAccelExtension::SDK_OnLoad(char *error, size_t maxlength, bool)
{
    if (std::strcmp(g_pSM->GetGameFolderName(), "left4dead2") != 0)
    {
        std::snprintf(error, maxlength, "Anne Spawn Accel only supports Left 4 Dead 2");
        return false;
    }

    char configError[256] = "";
    if (!gameconfs->LoadGameConfigFile("anne_spawn_accel.games", &g_GameConfig,
                                       configError, sizeof(configError)))
    {
        std::snprintf(error, maxlength, "Could not load anne_spawn_accel.games: %s", configError);
        return false;
    }

    void *visibleAddress = nullptr;
    void *pathAddress = nullptr;
    void *navAreasAddress = nullptr;
    if (!g_GameConfig->GetMemSig("IsVisibleToPlayer", &visibleAddress) || !visibleAddress ||
        !g_GameConfig->GetMemSig("NavAreaBuildPath", &pathAddress) || !pathAddress ||
        !g_GameConfig->GetAddress("TheNavAreas", &navAreasAddress) || !navAreasAddress)
    {
        std::snprintf(error, maxlength,
                      "Could not resolve IsVisibleToPlayer, NavAreaBuildPath, or TheNavAreas");
        SDK_OnUnload();
        return false;
    }

    struct RequiredOffset
    {
        const char *name;
        int *value;
    };
    RequiredOffset requiredOffsets[] = {
        {"CNavArea::ID", &g_NavAreaIdOffset},
        {"CNavArea::Center", &g_NavAreaCenterOffset},
        {"TerrorNavArea::FlowDistance", &g_NavAreaFlowOffset},
        {"CNavArea::BlockedBits", &g_NavAreaBlockedBitsOffset},
        {"CNavArea::Attributes", &g_NavAreaAttributesOffset},
        {"CNavArea::Connections", &g_NavAreaConnectionsOffset},
        {"CNavArea::Ladders", &g_NavAreaLaddersOffset},
        {"CNavArea::Elevator", &g_NavAreaElevatorOffset},
        {"TheNavAreas::Count", &g_NavAreasCountOffset},
        {"CNavLadder::TopForward", &g_LadderTopForwardOffset},
        {"CNavLadder::TopLeft", &g_LadderTopLeftOffset},
        {"CNavLadder::TopRight", &g_LadderTopRightOffset},
        {"CNavLadder::Bottom", &g_LadderBottomOffset},
    };
    for (const RequiredOffset &required : requiredOffsets)
    {
        if (!g_GameConfig->GetOffset(required.name, required.value) || *required.value < 0)
        {
            std::snprintf(error, maxlength, "Could not resolve offset %s", required.name);
            SDK_OnUnload();
            return false;
        }
    }

    g_NavAreaCompleteVisOffset = -1;
    if (!g_GameConfig->GetOffset("CNavArea::CompleteSurvivorVisibility",
                                 &g_NavAreaCompleteVisOffset) ||
        g_NavAreaCompleteVisOffset < 0)
    {
        g_NavAreaCompleteVisOffset = -1;
    }

    g_NavAreaHidingSpotsOffset = -1;
    if (!g_GameConfig->GetOffset("CNavArea::HidingSpots",
                                 &g_NavAreaHidingSpotsOffset) ||
        g_NavAreaHidingSpotsOffset < 0)
    {
        g_NavAreaHidingSpotsOffset = -1;
    }

    g_HidingSpotPosOffset = -1;
    if (!g_GameConfig->GetOffset("HidingSpot::Pos", &g_HidingSpotPosOffset) ||
        g_HidingSpotPosOffset < 0)
    {
        g_HidingSpotPosOffset = -1;
    }

    g_HidingSpotFlagsOffset = -1;
    if (!g_GameConfig->GetOffset("HidingSpot::Flags", &g_HidingSpotFlagsOffset) ||
        g_HidingSpotFlagsOffset < 0)
    {
        g_HidingSpotFlagsOffset = -1;
    }

    g_GetLastKnownAreaVtableIndex = -1;
    if (!g_GameConfig->GetOffset("CTerrorPlayer::GetLastKnownArea",
                                 &g_GetLastKnownAreaVtableIndex) ||
        g_GetLastKnownAreaVtableIndex < 0)
    {
        g_GetLastKnownAreaVtableIndex = -1;
    }

    g_IsVisibleToPlayer = reinterpret_cast<IsVisibleToPlayerFn>(visibleAddress);
    g_NavAreaBuildPath = reinterpret_cast<NavAreaBuildPathFn>(pathAddress);
    g_TheNavAreas = navAreasAddress;
    g_PathCache.reserve(4096);

    if (!g_SMAPI->RegisterConCommandBase(g_PLAPI, &g_CvarNavAttrFilter))
    {
        std::snprintf(error, maxlength, "Could not register anne_spawn_accel_nav_attr_filter");
        SDK_OnUnload();
        return false;
    }
    g_NavAttrFilterCvarRegistered = true;

    if (smutils && !g_GameFrameHookAdded)
    {
        smutils->AddGameFrameHook(OnGameFrame);
        g_GameFrameHookAdded = true;
    }

    if (gamedll)
    {
        if (!g_LevelShutdownHooked)
        {
            SH_ADD_HOOK(IServerGameDLL, LevelShutdown, gamedll, SH_STATIC(OnLevelShutdown), false);
            g_LevelShutdownHooked = true;
        }
        if (!g_LevelInitHooked)
        {
            SH_ADD_HOOK(IServerGameDLL, LevelInit, gamedll, SH_STATIC(OnLevelInit), false);
            g_LevelInitHooked = true;
        }
    }

    sharesys->AddNatives(myself, g_Natives);
    sharesys->RegisterLibrary(myself, "anne_spawn_accel");
    return true;
}

void AnneSpawnAccelExtension::SDK_OnUnload()
{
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
    if (smutils && g_GameFrameHookAdded)
    {
        smutils->RemoveGameFrameHook(OnGameFrame);
        g_GameFrameHookAdded = false;
    }
    ResetPerMapNavState(true);
    if (g_NavAttrFilterCvarRegistered)
    {
        g_SMAPI->UnregisterConCommandBase(g_PLAPI, &g_CvarNavAttrFilter);
        g_NavAttrFilterCvarRegistered = false;
    }
    g_SurvivorFieldRebuilds.store(0, std::memory_order_relaxed);
    g_SurvivorFieldLastBuildMs.store(0.0f, std::memory_order_relaxed);
    g_SurvivorFieldHits = 0;
    g_SurvivorFieldMisses = 0;
    g_IsVisibleToPlayer = nullptr;
    g_NavAreaBuildPath = nullptr;
    g_TheNavAreas = nullptr;
    g_EngineTrace = nullptr;
    g_StaticPropMgr = nullptr;
    gpGlobals = nullptr;
    g_PhysicsBlockTypeOffset = -1;
    g_FogEnableOffset = -1;
    g_FogEndOffset = -1;
    g_PlayerFogCtrlOffset = -1;
    g_CtrlFogEnableOffset = -1;
    g_CtrlFogEndOffset = -1;
    g_FogOffsetsResolved = false;
    g_NavAreaCompleteVisOffset = -1;
    g_NavAreaHidingSpotsOffset = -1;
    g_HidingSpotPosOffset = -1;
    g_HidingSpotFlagsOffset = -1;
    g_GetLastKnownAreaVtableIndex = -1;
    g_EyeAnglePitchOffset = -1;
    g_EyeAngleYawOffset = -1;
    g_ViewOffsetZOffset = -1;
    g_PlayerLookOffsetsResolved = false;
    if (g_GameConfig)
    {
        gameconfs->CloseGameConfigFile(g_GameConfig);
        g_GameConfig = nullptr;
    }
}
