#ifndef _INCLUDE_ANNE_SPAWN_ACCEL_NAV_GRAPH_H_
#define _INCLUDE_ANNE_SPAWN_ACCEL_NAV_GRAPH_H_

#include <array>
#include <cstdint>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

enum class AnneNavEdgeType : std::uint32_t
{
    Floor = 0,
    Ladder = 1,
    Elevator = 2,
};

enum AnneNavTopologyIssue : std::uint32_t
{
    AnneNavTopologyIssue_None = 0,
    AnneNavTopologyIssue_UnknownArea = 1u << 0,
    AnneNavTopologyIssue_InvalidFloorStorage = 1u << 1,
    AnneNavTopologyIssue_InvalidLadderStorage = 1u << 2,
    AnneNavTopologyIssue_DynamicElevator = 1u << 3,
    AnneNavTopologyIssue_UnresolvedDynamicElevator = 1u << 4,
};

constexpr std::uint32_t AnneNavTopologyIssue_FatalMask =
    AnneNavTopologyIssue_UnknownArea |
    AnneNavTopologyIssue_InvalidFloorStorage |
    AnneNavTopologyIssue_InvalidLadderStorage;

inline bool AnneNavTopologyHasFatalIssue(std::uint32_t issues)
{
    return (issues & AnneNavTopologyIssue_FatalMask) != 0;
}

// CNavArea::Attributes bits that disqualify an area as a Special Infected spawn
// point while keeping it traversable as a directed path transit node (candidate
// snapshots can opt out with filterSpawnAttributes = false for archived versions):
// NAV_MESH_CROUCH (0x1), NAV_MESH_JUMP (0x2),
// NAV_TANK_ONLY (0x10000), NAV_MOB_ONLY (0x20000).
constexpr std::uint32_t kNavAttrNoSpecialSpawnMask =
    0x00000001u | 0x00000002u | 0x00010000u | 0x00020000u;

// L4D2 HidingSpot::m_flags bitmask (verified against server_srv.so
// CNavArea::DrawHidingSpots / HidingSpot::Load).
constexpr std::uint8_t kHidingSpotInCover = 0x01u;
constexpr std::uint8_t kHidingSpotGoodSniper = 0x02u;
constexpr std::uint8_t kHidingSpotIdealSniper = 0x04u;
constexpr std::uint8_t kHidingSpotExposed = 0x08u;

enum AnneTacticalRole : int
{
    AnneTacticalRole_Generic = 0,
    AnneTacticalRole_Smoker = 1,
    AnneTacticalRole_Boomer = 2,
    AnneTacticalRole_Hunter = 3,
    AnneTacticalRole_Spitter = 4,
    AnneTacticalRole_Jockey = 5,
    AnneTacticalRole_Charger = 6,
    AnneTacticalRole_Tank = 8,
};

struct AnneNavHidingSpot
{
    std::uint32_t areaIndex = 0;
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
    std::uint8_t flags = 0;
};

struct AnneTacticalSurvivorInfo
{
    int client = 0;
    std::uint32_t areaIndex = 0;
    float eyeX = 0.0f;
    float eyeY = 0.0f;
    float eyeZ = 0.0f;
    float forwardX = 1.0f;
    float forwardY = 0.0f;
    float forwardZ = 0.0f;
    float fogEndSq = 0.0f;
};

struct AnneFireHazard
{
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
};

using AnneAreaVisibilityFn = bool (*)(std::uint32_t areaIndex, void *userData);

struct AnneNavGraphMetadata
{
    std::string mapName;
    std::string baseCachePath;
    std::string cachePath;
    std::uint64_t fingerprint = 0;
    std::uint64_t dynamicStateFingerprint = 0;
    std::uint32_t topologyIssues = AnneNavTopologyIssue_None;
    std::vector<std::uint32_t> navIds;
    std::vector<float> centers;
    std::vector<float> flowDistances;
    std::vector<std::uint32_t> areaAttributes;
    std::vector<AnneNavHidingSpot> hidingSpots;
    float maxFlowDistance = 0.0f;
    std::uintptr_t navAreasListPointer = 0;
    std::vector<std::uintptr_t> areaPointers;
};

struct AnneNavGraphInputEdge
{
    std::uint32_t from = 0;
    std::uint32_t to = 0;
    AnneNavEdgeType type = AnneNavEdgeType::Floor;
};

struct AnneNavSearchTarget
{
    std::uint32_t index = 0;
    int client = 0;
};

class AnneNavGraph final
{
public:
    static constexpr std::uint32_t kTargetMask = 0x3fffffffu;
    static constexpr float kBoundarySlack = 32.0f;
    static constexpr float kSpatialCellSize = 128.0f;

    std::uint64_t fingerprint = 0;
    bool complete = false;
    bool hasElevatorEdges = false;
    std::uint32_t topologyIssues = AnneNavTopologyIssue_None;
    std::vector<std::uint32_t> navIds;
    std::vector<float> centers;
    std::vector<float> flowDistances;
    std::vector<std::uint32_t> areaAttributes;
    std::vector<AnneNavHidingSpot> hidingSpots;
    std::vector<std::uint32_t> areaHidingOffsets;
    std::vector<float> resolvedFlowDistances;
    std::vector<float> flowResolveDistances;
    float maxFlowDistance = 0.0f;
    std::vector<std::uint32_t> offsets;
    std::vector<std::uint32_t> edges;
    std::vector<std::uint32_t> reverseOffsets;
    std::vector<std::uint32_t> reverseEdges;
    std::unordered_map<std::uint32_t, std::uint32_t> idToIndex;
    std::unordered_map<std::uint64_t, std::vector<std::uint32_t>> spatialCells;

    bool Finalize(std::string &error);
    bool FindIndex(std::uint32_t navId, std::uint32_t &index) const;
    bool FindNearestAreaIndex(float x, float y, float z, std::uint32_t &index,
                              float maxDistance = 1024.0f) const;
    bool BuildReverseReachability(std::uint32_t targetIndex, float maxDistance,
                                  const std::vector<std::uint8_t> &blocked,
                                  std::vector<float> &distances,
                                  std::vector<std::uint8_t> &usesSpecialEdge) const;
    bool BuildReverseReachability(
        const std::vector<AnneNavSearchTarget> &targets, float maxDistance,
        const std::vector<std::uint8_t> &blocked,
        std::vector<float> &distances,
        std::vector<std::uint8_t> &usesSpecialEdge,
        std::vector<int> &owners) const;

    static std::uint32_t PackEdge(std::uint32_t target, AnneNavEdgeType type);
    static std::uint32_t EdgeTarget(std::uint32_t edge);
    static AnneNavEdgeType EdgeType(std::uint32_t edge);
};

std::uint64_t AnneComputeNavTopologyFingerprint(
    std::uint64_t baseFingerprint,
    std::vector<AnneNavGraphInputEdge> inputEdges,
    std::uint32_t topologyIssues,
    std::uint64_t dynamicStateFingerprint = 0);

std::string AnneNavGraphVariantCachePath(
    const std::string &basePath,
    std::uint64_t fingerprint);

bool AnneBuildNavCandidateSnapshot(
    const AnneNavGraph &graph,
    std::uint32_t targetIndex,
    float maxPathDistance,
    const std::vector<std::uint8_t> &blocked,
    const std::vector<float> &survivorEyes,
    float minSurvivorDistance,
    std::vector<std::uint32_t> &areaIndices,
    std::vector<float> &candidatePathDistances,
    std::vector<float> &pathDistances,
    std::vector<std::uint8_t> &usesSpecialEdge);

bool AnneBuildRankedNavCandidateSnapshot(
    const AnneNavGraph &graph,
    std::uint32_t targetIndex,
    float maxPathDistance,
    const std::vector<std::uint8_t> &blocked,
    const std::vector<float> &survivorEyes,
    float minSurvivorDistance,
    float targetEyeZ,
    float highGroundMinHeight,
    float highGroundDistanceScale,
    std::vector<std::uint32_t> &areaIndices,
    std::vector<float> &candidatePathDistances,
    std::vector<float> &candidateRankDistances,
    std::vector<float> &pathDistances,
    std::vector<std::uint8_t> &usesSpecialEdge,
    bool filterSpawnAttributes = true);

// Team snapshot: one reverse multi-source field. Distance is the minimum
// directed path to any target; owner is the client realizing it.
//
// When perTargetDistances is non-null it additionally receives one directed
// distance layer per target, laid out row-major as
// perTargetDistances[row * targets.size() + t] = candidate(row) -> targets[t],
// +inf when that target is not reachable within maxPathDistance. Consumers can
// re-derive "nearest remaining target" for any subset of the targets without
// rebuilding the snapshot (e.g. skipping a survivor that already carries its
// maximum number of Special Infected).
bool AnneBuildTeamNavCandidateSnapshot(
    const AnneNavGraph &graph,
    const std::vector<AnneNavSearchTarget> &targets,
    float maxPathDistance,
    const std::vector<std::uint8_t> &blocked,
    const std::vector<float> &survivorEyes,
    float minSurvivorDistance,
    std::vector<std::uint32_t> &areaIndices,
    std::vector<float> &candidatePathDistances,
    std::vector<int> &candidateOwners,
    std::vector<float> &pathDistances,
    std::vector<std::uint8_t> &usesSpecialEdge,
    std::vector<float> *perTargetDistances = nullptr,
    std::vector<std::vector<float>> *targetDistanceLayers = nullptr,
    std::vector<std::vector<std::uint8_t>> *targetSpecialLayers = nullptr,
    bool filterSpawnAttributes = true);

// Resolves the effective distance/owner of one snapshot row when only the
// targets flagged in activeTargets participate. Returns false when no active
// target reaches the row. Ties prefer the lower client index.
bool AnneResolveTeamCandidateForActiveTargets(
    const std::vector<float> &perTargetDistances,
    const std::vector<int> &targetClients,
    const std::vector<std::uint8_t> &activeTargets,
    std::size_t row,
    float &distance,
    int &owner);

struct AnneSurvivorNavField
{
    static constexpr int kMaxClients = 64;

    std::uint64_t graphGeneration = 0;
    int blockedEpoch = -1;
    double builtAt = 0.0;
    std::uint32_t areaCount = 0;
    std::array<int, kMaxClients + 1> clientToLayer{};
    std::vector<int> survivorClients;
    std::vector<std::uint32_t> survivorAreaIndices;
    std::vector<std::vector<float>> distances;
    std::vector<float> minDistances;

    AnneSurvivorNavField() { clientToLayer.fill(-1); }

    void Reset();
    bool GetDistance(std::uint32_t fromAreaIndex, int survivorClient, float &outDist) const;
    bool GetMinDistance(std::uint32_t fromAreaIndex, float &outDist) const;
    int PickNearest(std::uint32_t fromAreaIndex, const int *candidates, int numCandidates,
                    float &outDist) const;
};

bool AnneBuildSurvivorNavField(
    const AnneNavGraph &graph,
    const std::vector<AnneNavSearchTarget> &survivors,
    float maxDistance,
    const std::vector<std::uint8_t> &blocked,
    AnneSurvivorNavField &outField);

bool AnneFindTacticalAmbushSpot(
    const AnneNavGraph &graph,
    std::uint32_t infectedAreaIndex,
    int role,
    float minDist,
    float maxDist,
    const std::vector<std::uint8_t> &blocked,
    AnneAreaVisibilityFn isAreaVisible,
    void *visibilityUserData,
    const std::vector<AnneTacticalSurvivorInfo> &survivors,
    const AnneSurvivorNavField *survivorField,
    float outPos[3],
    std::uint32_t *outAreaIndex = nullptr);

bool AnneComputeTacticalWaypoint(
    const AnneNavGraph &graph,
    std::uint32_t startAreaIndex,
    std::uint32_t goalAreaIndex,
    int role,
    const std::vector<std::uint8_t> &blocked,
    AnneAreaVisibilityFn isAreaVisible,
    void *visibilityUserData,
    const std::vector<AnneTacticalSurvivorInfo> &survivors,
    const std::vector<AnneFireHazard> &fires,
    float outPos[3],
    std::uint32_t *outAreaIndex = nullptr);

std::shared_ptr<AnneNavGraph> AnneBuildNavGraph(
    const AnneNavGraphMetadata &metadata,
    std::vector<AnneNavGraphInputEdge> inputEdges,
    bool complete,
    std::string &error);

std::shared_ptr<AnneNavGraph> AnneLoadNavGraph(
    const AnneNavGraphMetadata &metadata,
    std::string &error);

bool AnneSaveNavGraph(const AnneNavGraph &graph, const std::string &path, std::string &error);
bool AnneStageNavGraphCache(const AnneNavGraph &graph, const std::string &path,
                            std::string &temporaryPath, std::string &error);
bool AnnePublishNavGraphCache(const std::string &temporaryPath, const std::string &path,
                              std::string &error);
void AnneDiscardNavGraphCache(const std::string &temporaryPath);

#endif
