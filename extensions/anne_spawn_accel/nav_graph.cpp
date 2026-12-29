#include "nav_graph.h"

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <limits>
#include <queue>
#include <utility>

namespace
{
constexpr char kDiskMagic[8] = {'A', 'N', 'N', 'E', 'N', 'A', 'V', '7'};
constexpr std::uint32_t kDiskVersion = 7;
constexpr std::uint32_t kMaxDiskAreas = 100000;
constexpr std::uint32_t kMaxDiskEdges = 2000000;
constexpr std::uint32_t kDiskFlagComplete = 1u << 0;

#pragma pack(push, 1)
struct DiskHeader
{
    char magic[8];
    std::uint32_t version;
    std::uint32_t headerSize;
    std::uint64_t fingerprint;
    std::uint32_t areaCount;
    std::uint32_t edgeCount;
    std::uint32_t flags;
    std::uint32_t payloadCrc32;
    std::uint32_t reserved[4];
};
#pragma pack(pop)

std::uint32_t Crc32UpdateState(std::uint32_t crc, const void *data, std::size_t size)
{
    const auto *bytes = static_cast<const std::uint8_t *>(data);
    for (std::size_t i = 0; i < size; ++i)
    {
        crc ^= bytes[i];
        for (int bit = 0; bit < 8; ++bit)
            crc = (crc >> 1) ^ (0xedb88320u & (0u - (crc & 1u)));
    }
    return crc;
}

std::uint32_t CacheCrc(std::uint64_t fingerprint, std::uint32_t areaCount,
                       std::uint32_t edgeCount, std::uint32_t flags,
                       const std::vector<std::uint32_t> &ids,
                       const std::vector<std::uint32_t> &offsets,
                       const std::vector<std::uint32_t> &edges)
{
    std::uint32_t crc = 0xffffffffu;
    crc = Crc32UpdateState(crc, &fingerprint, sizeof(fingerprint));
    crc = Crc32UpdateState(crc, &areaCount, sizeof(areaCount));
    crc = Crc32UpdateState(crc, &edgeCount, sizeof(edgeCount));
    crc = Crc32UpdateState(crc, &flags, sizeof(flags));
    if (!ids.empty())
        crc = Crc32UpdateState(crc, ids.data(), ids.size() * sizeof(ids[0]));
    if (!offsets.empty())
        crc = Crc32UpdateState(crc, offsets.data(), offsets.size() * sizeof(offsets[0]));
    if (!edges.empty())
        crc = Crc32UpdateState(crc, edges.data(), edges.size() * sizeof(edges[0]));
    return ~crc;
}

template <typename T>
bool ReadVector(std::ifstream &file, std::vector<T> &values, std::size_t count)
{
    values.resize(count);
    if (count == 0)
        return true;
    return static_cast<bool>(file.read(reinterpret_cast<char *>(values.data()),
                                       static_cast<std::streamsize>(count * sizeof(T))));
}

std::string CacheIoError(const char *stage, const std::string &path, int errorNumber)
{
    if (errorNumber == 0)
        errorNumber = EIO;
    return std::string("cache_io stage=") + stage + " path=\"" + path +
        "\" errno=" + std::to_string(errorNumber) + " (" +
        std::strerror(errorNumber) + ")";
}

bool WriteBytes(std::FILE *file, const void *data, std::size_t size,
                const char *stage, const std::string &path, std::string &error)
{
    const auto *cursor = static_cast<const std::uint8_t *>(data);
    while (size > 0)
    {
        errno = 0;
        std::size_t written = std::fwrite(cursor, 1, size, file);
        if (written == 0)
        {
            error = CacheIoError(stage, path, errno);
            return false;
        }
        cursor += written;
        size -= written;
    }
    return true;
}

template <typename T>
bool WriteFileVector(std::FILE *file, const std::vector<T> &values,
                     const char *stage, const std::string &path, std::string &error)
{
    return values.empty() ||
        WriteBytes(file, values.data(), values.size() * sizeof(T), stage, path, error);
}

float CenterDistance(const std::vector<float> &centers, std::uint32_t left, std::uint32_t right)
{
    std::size_t a = static_cast<std::size_t>(left) * 3;
    std::size_t b = static_cast<std::size_t>(right) * 3;
    float x = centers[a] - centers[b];
    float y = centers[a + 1] - centers[b + 1];
    float z = centers[a + 2] - centers[b + 2];
    return std::sqrt(x * x + y * y + z * z);
}

std::uint64_t MakeSpatialCellKey(int cellX, int cellY)
{
    return (static_cast<std::uint64_t>(static_cast<std::uint32_t>(cellX)) << 32) |
           static_cast<std::uint32_t>(cellY);
}

constexpr float kCos35Deg = 0.81915204f;
constexpr float kCrosshairMaxRangeSq = 1600.0f * 1600.0f;
constexpr float kFireHazardRadiusSq = 180.0f * 180.0f;
constexpr float kFireHazardMaxDz = 128.0f;
constexpr float kFireHazardPenalty = 5000.0f;
constexpr float kHighGroundDropMinDz = 48.0f;
constexpr float kHighGroundDropScale = 0.65f;
constexpr float kHighGroundElevateMinDz = 64.0f;
constexpr float kHighGroundElevateScale = 0.80f;
constexpr float kAStarHeuristicScale = 0.60f;
constexpr std::size_t kMaxAmbushExpandedNodes = 512;
constexpr std::size_t kMaxTacticalAStarExpansions = 1024;
constexpr float kWaypointLookaheadDist = 220.0f;
constexpr float kWaypointCornerMinDist = 100.0f;
constexpr float kWaypointCornerCosThreshold = 0.70710678f; // cos(45 deg)

bool IsPointNearFire(float x, float y, float z, const std::vector<AnneFireHazard> &fires)
{
    for (const AnneFireHazard &fire : fires)
    {
        if (std::fabs(z - fire.z) > kFireHazardMaxDz)
            continue;
        float dx = x - fire.x;
        float dy = y - fire.y;
        if (dx * dx + dy * dy <= kFireHazardRadiusSq)
            return true;
    }
    return false;
}

bool IsPointInSurvivorCrosshairCone(
    float x, float y, float z,
    const std::vector<AnneTacticalSurvivorInfo> &survivors)
{
    for (const AnneTacticalSurvivorInfo &surv : survivors)
    {
        float dx = x - surv.eyeX;
        float dy = y - surv.eyeY;
        float dz = z - surv.eyeZ;
        float distSq = dx * dx + dy * dy + dz * dz;
        if (distSq <= 1.0f || distSq > kCrosshairMaxRangeSq)
            continue;
        if (surv.fogEndSq > 0.0f && distSq >= surv.fogEndSq)
            continue;
        float invLen = 1.0f / std::sqrt(distSq);
        float dot = (dx * surv.forwardX + dy * surv.forwardY + dz * surv.forwardZ) * invLen;
        if (dot >= kCos35Deg)
            return true;
    }
    return false;
}

void CanonicalizeInputEdges(std::vector<AnneNavGraphInputEdge> &inputEdges)
{
    std::sort(inputEdges.begin(), inputEdges.end(), [](const auto &left, const auto &right) {
        if (left.from != right.from)
            return left.from < right.from;
        if (left.to != right.to)
            return left.to < right.to;
        return static_cast<std::uint32_t>(left.type) < static_cast<std::uint32_t>(right.type);
    });
    inputEdges.erase(std::unique(inputEdges.begin(), inputEdges.end(), [](const auto &left, const auto &right) {
        return left.from == right.from && left.to == right.to && left.type == right.type;
    }), inputEdges.end());
}
}

std::uint64_t AnneComputeNavTopologyFingerprint(
    std::uint64_t baseFingerprint,
    std::vector<AnneNavGraphInputEdge> inputEdges,
    std::uint32_t topologyIssues,
    std::uint64_t dynamicStateFingerprint)
{
    CanonicalizeInputEdges(inputEdges);
    std::uint64_t hash = baseFingerprint;
    auto hashValue = [&hash](const void *data, std::size_t size) {
        constexpr std::uint64_t fnvPrime = 1099511628211ull;
        const auto *bytes = static_cast<const std::uint8_t *>(data);
        for (std::size_t i = 0; i < size; ++i)
        {
            hash ^= bytes[i];
            hash *= fnvPrime;
        }
    };
    hashValue(&topologyIssues, sizeof(topologyIssues));
    hashValue(&dynamicStateFingerprint, sizeof(dynamicStateFingerprint));
    std::uint64_t edgeCount = inputEdges.size();
    hashValue(&edgeCount, sizeof(edgeCount));
    for (const AnneNavGraphInputEdge &edge : inputEdges)
    {
        std::uint32_t type = static_cast<std::uint32_t>(edge.type);
        hashValue(&edge.from, sizeof(edge.from));
        hashValue(&edge.to, sizeof(edge.to));
        hashValue(&type, sizeof(type));
    }
    return hash;
}

std::string AnneNavGraphVariantCachePath(
    const std::string &basePath,
    std::uint64_t fingerprint)
{
    if (basePath.empty())
        return std::string();

    char fingerprintText[24];
    std::snprintf(
        fingerprintText, sizeof(fingerprintText), ".%016llx",
        static_cast<unsigned long long>(fingerprint));

    std::filesystem::path path(basePath);
    std::filesystem::path parent = path.parent_path();
    std::string extension = path.extension().string();
    std::string filename;
    if (extension.empty())
        filename = path.filename().string() + fingerprintText + ".anvg";
    else
        filename = path.stem().string() + fingerprintText + extension;
    return (parent / filename).string();
}

std::uint32_t AnneNavGraph::PackEdge(std::uint32_t target, AnneNavEdgeType type)
{
    return (static_cast<std::uint32_t>(type) << 30) | (target & kTargetMask);
}

std::uint32_t AnneNavGraph::EdgeTarget(std::uint32_t edge)
{
    return edge & kTargetMask;
}

AnneNavEdgeType AnneNavGraph::EdgeType(std::uint32_t edge)
{
    return static_cast<AnneNavEdgeType>(edge >> 30);
}

bool AnneNavGraph::Finalize(std::string &error)
{
    std::size_t count = navIds.size();
    if (count == 0 || count > kMaxDiskAreas || centers.size() != count * 3 ||
        flowDistances.size() != count || !std::isfinite(maxFlowDistance) ||
        maxFlowDistance <= 0.0f ||
        offsets.size() != count + 1 || offsets.back() != edges.size() ||
        edges.size() > kMaxDiskEdges)
    {
        error = "invalid Nav graph dimensions";
        return false;
    }
    if (offsets.front() != 0)
    {
        error = "invalid Nav graph CSR offsets";
        return false;
    }
    for (std::size_t i = 0; i < count; ++i)
    {
        if (offsets[i] > offsets[i + 1] || offsets[i + 1] > edges.size())
        {
            error = "invalid Nav graph CSR offsets";
            return false;
        }
    }

    idToIndex.clear();
    idToIndex.reserve(count * 2);
    for (std::uint32_t i = 0; i < count; ++i)
    {
        if (!idToIndex.emplace(navIds[i], i).second)
        {
            error = "duplicate NavArea ID in graph";
            return false;
        }
    }

    std::vector<std::uint32_t> incoming(count, 0);
    hasElevatorEdges = false;
    for (std::uint32_t edge : edges)
    {
        std::uint32_t target = EdgeTarget(edge);
        if (target >= count)
        {
            error = "Nav graph edge target is out of range";
            return false;
        }
        if (EdgeType(edge) == AnneNavEdgeType::Elevator)
            hasElevatorEdges = true;
        incoming[target]++;
    }

    reverseOffsets.assign(count + 1, 0);
    for (std::size_t i = 0; i < count; ++i)
        reverseOffsets[i + 1] = reverseOffsets[i] + incoming[i];
    reverseEdges.resize(edges.size());
    std::vector<std::uint32_t> cursor = reverseOffsets;

    for (std::uint32_t from = 0; from < count; ++from)
    {
        for (std::uint32_t row = offsets[from]; row < offsets[from + 1]; ++row)
        {
            std::uint32_t edge = edges[row];
            std::uint32_t target = EdgeTarget(edge);
            reverseEdges[cursor[target]++] = PackEdge(from, EdgeType(edge));
        }
    }

    struct FlowQueueEntry
    {
        float distance;
        std::uint32_t index;
        std::uint32_t source;
    };
    struct FurtherFlowFirst
    {
        bool operator()(const FlowQueueEntry &left, const FlowQueueEntry &right) const
        {
            if (left.distance != right.distance)
                return left.distance > right.distance;
            if (left.source != right.source)
                return left.source > right.source;
            return left.index > right.index;
        }
    };

    const float infinity = std::numeric_limits<float>::infinity();
    resolvedFlowDistances = flowDistances;
    flowResolveDistances.assign(count, infinity);
    std::vector<std::uint32_t> flowSources(count, kTargetMask);
    std::priority_queue<FlowQueueEntry, std::vector<FlowQueueEntry>, FurtherFlowFirst> open;
    for (std::uint32_t i = 0; i < count; ++i)
    {
        float flow = flowDistances[i];
        if (!std::isfinite(flow) || flow < 0.0f || flow > maxFlowDistance)
            continue;
        flowResolveDistances[i] = 0.0f;
        flowSources[i] = i;
        open.push({0.0f, i, i});
    }

    auto relaxFlow = [&](const FlowQueueEntry &current, std::uint32_t next) {
        float nextDistance = current.distance + CenterDistance(centers, current.index, next);
        bool betterDistance = nextDistance + 0.01f < flowResolveDistances[next];
        bool betterSource = std::fabs(nextDistance - flowResolveDistances[next]) <= 0.01f &&
                            current.source < flowSources[next];
        if (!betterDistance && !betterSource)
            return;
        flowResolveDistances[next] = nextDistance;
        flowSources[next] = current.source;
        resolvedFlowDistances[next] = flowDistances[current.source];
        open.push({nextDistance, next, current.source});
    };

    while (!open.empty())
    {
        FlowQueueEntry current = open.top();
        open.pop();
        if (current.distance > flowResolveDistances[current.index] + 0.01f ||
            current.source != flowSources[current.index])
            continue;

        for (std::uint32_t row = offsets[current.index]; row < offsets[current.index + 1]; ++row)
            relaxFlow(current, EdgeTarget(edges[row]));
        for (std::uint32_t row = reverseOffsets[current.index];
             row < reverseOffsets[current.index + 1]; ++row)
            relaxFlow(current, EdgeTarget(reverseEdges[row]));
    }

    // Build per-area CSR index over parsed .nav HidingSpots.
    hidingSpots.erase(
        std::remove_if(hidingSpots.begin(), hidingSpots.end(),
                       [count](const AnneNavHidingSpot &spot) {
                           return spot.areaIndex >= count ||
                                  !std::isfinite(spot.x) ||
                                  !std::isfinite(spot.y) ||
                                  !std::isfinite(spot.z);
                       }),
        hidingSpots.end());
    std::sort(hidingSpots.begin(), hidingSpots.end(),
              [](const AnneNavHidingSpot &left, const AnneNavHidingSpot &right) {
                  if (left.areaIndex != right.areaIndex)
                      return left.areaIndex < right.areaIndex;
                  return left.flags > right.flags;
              });
    areaHidingOffsets.assign(count + 1, 0);
    for (const AnneNavHidingSpot &spot : hidingSpots)
        areaHidingOffsets[spot.areaIndex + 1]++;
    for (std::size_t i = 0; i < count; ++i)
        areaHidingOffsets[i + 1] += areaHidingOffsets[i];

    // Build 2D spatial grid for fast Z-aware nearest-area fallback lookup.
    spatialCells.clear();
    spatialCells.reserve(count / 2 + 16);
    for (std::uint32_t i = 0; i < count; ++i)
    {
        int cellX = static_cast<int>(std::floor(centers[static_cast<std::size_t>(i) * 3] / kSpatialCellSize));
        int cellY = static_cast<int>(std::floor(centers[static_cast<std::size_t>(i) * 3 + 1] / kSpatialCellSize));
        spatialCells[MakeSpatialCellKey(cellX, cellY)].push_back(i);
    }
    return true;
}

bool AnneNavGraph::FindIndex(std::uint32_t navId, std::uint32_t &index) const
{
    auto found = idToIndex.find(navId);
    if (found == idToIndex.end())
        return false;
    index = found->second;
    return true;
}

bool AnneNavGraph::FindNearestAreaIndex(
    float x, float y, float z, std::uint32_t &index, float maxDistance) const
{
    if (navIds.empty() || !std::isfinite(x) || !std::isfinite(y) ||
        !std::isfinite(z) || !std::isfinite(maxDistance) || maxDistance <= 0.0f)
    {
        return false;
    }

    int baseCellX = static_cast<int>(std::floor(x / kSpatialCellSize));
    int baseCellY = static_cast<int>(std::floor(y / kSpatialCellSize));
    int maxRing = std::min(
        static_cast<int>(std::ceil(maxDistance / kSpatialCellSize)), 8);
    float maxDistanceSq = maxDistance * maxDistance;

    bool found = false;
    bool foundSameFloor = false;
    std::uint32_t bestIndex = 0;
    float bestScore = std::numeric_limits<float>::infinity();

    for (int ring = 0; ring <= maxRing; ++ring)
    {
        if (foundSameFloor && ring > 0)
        {
            float minRingDist = static_cast<float>(ring - 1) * kSpatialCellSize;
            if (minRingDist * minRingDist > bestScore)
                break;
        }
        int minX = baseCellX - ring;
        int maxX = baseCellX + ring;
        int minY = baseCellY - ring;
        int maxY = baseCellY + ring;
        for (int cy = minY; cy <= maxY; ++cy)
        {
            for (int cx = minX; cx <= maxX; ++cx)
            {
                if (ring > 0 && cx != minX && cx != maxX && cy != minY && cy != maxY)
                    continue;
                auto it = spatialCells.find(MakeSpatialCellKey(cx, cy));
                if (it == spatialCells.end())
                    continue;
                for (std::uint32_t areaIdx : it->second)
                {
                    const float *c = &centers[static_cast<std::size_t>(areaIdx) * 3];
                    float dx = c[0] - x;
                    float dy = c[1] - y;
                    float dz = c[2] - z;
                    float distSq = dx * dx + dy * dy + dz * dz;
                    if (distSq > maxDistanceSq)
                        continue;

                    // Penalize areas on a different floor (especially ceilings above entity).
                    float zWeight = 1.0f;
                    bool sameFloor = true;
                    if (dz > 48.0f)
                    {
                        zWeight = 4.0f;
                        sameFloor = false;
                    }
                    else if (dz < -96.0f)
                    {
                        zWeight = 2.5f;
                        sameFloor = false;
                    }
                    float weightedZ = dz * zWeight;
                    float score = dx * dx + dy * dy + weightedZ * weightedZ;
                    if (score < bestScore)
                    {
                        bestScore = score;
                        bestIndex = areaIdx;
                        found = true;
                        if (sameFloor)
                            foundSameFloor = true;
                    }
                }
            }
        }
    }

    if (!found)
        return false;
    index = bestIndex;
    return true;
}

bool AnneNavGraph::BuildReverseReachability(
    const std::vector<AnneNavSearchTarget> &targets, float maxDistance,
    const std::vector<std::uint8_t> &blocked,
    std::vector<float> &distances,
    std::vector<std::uint8_t> &usesSpecialEdge,
    std::vector<int> &owners) const
{
    std::size_t count = navIds.size();
    if (targets.empty() || blocked.size() != count)
        return false;

    float infinity = std::numeric_limits<float>::infinity();
    distances.assign(count, infinity);
    usesSpecialEdge.assign(count, 0);
    owners.assign(count, 0);

    struct QueueEntry
    {
        float distance;
        std::uint32_t index;
        std::uint8_t special;
        int owner;
    };
    struct FurtherFirst
    {
        bool operator()(const QueueEntry &left, const QueueEntry &right) const
        {
            if (left.distance != right.distance)
                return left.distance > right.distance;
            return left.special > right.special;
        }
    };

    std::priority_queue<QueueEntry, std::vector<QueueEntry>, FurtherFirst> open;
    bool anySource = false;
    for (const AnneNavSearchTarget &target : targets)
    {
        if (target.index >= count || blocked[target.index])
            continue;

        int owner = target.client;
        bool betterOwner = std::fabs(distances[target.index]) <= 0.01f &&
                           (owners[target.index] == 0 ||
                            (owner != 0 && owner < owners[target.index]));
        if (distances[target.index] != 0.0f)
        {
            distances[target.index] = 0.0f;
            usesSpecialEdge[target.index] = 0;
            owners[target.index] = owner;
            open.push({0.0f, target.index, 0, owner});
            anySource = true;
        }
        else if (betterOwner)
        {
            owners[target.index] = owner;
            open.push({0.0f, target.index, 0, owner});
            anySource = true;
        }
        else
        {
            anySource = true;
        }
    }
    if (!anySource)
        return true;

    while (!open.empty())
    {
        QueueEntry current = open.top();
        open.pop();
        if (current.distance > distances[current.index] + 0.01f ||
            current.special != usesSpecialEdge[current.index] ||
            current.owner != owners[current.index])
        {
            continue;
        }

        for (std::uint32_t row = reverseOffsets[current.index];
             row < reverseOffsets[current.index + 1]; ++row)
        {
            std::uint32_t edge = reverseEdges[row];
            std::uint32_t previous = EdgeTarget(edge);
            if (blocked[previous])
                continue;

            float nextDistance = current.distance + CenterDistance(centers, current.index, previous);
            if (nextDistance > maxDistance)
                continue;
            std::uint8_t nextSpecial = current.special || EdgeType(edge) != AnneNavEdgeType::Floor;
            bool betterDistance = nextDistance + 0.01f < distances[previous];
            bool equalDistance = std::fabs(nextDistance - distances[previous]) <= 0.01f;
            bool betterType = equalDistance && nextSpecial < usesSpecialEdge[previous];
            bool betterOwner = equalDistance && nextSpecial == usesSpecialEdge[previous] &&
                               current.owner != 0 &&
                               (owners[previous] == 0 || current.owner < owners[previous]);
            if (!betterDistance && !betterType && !betterOwner)
                continue;

            distances[previous] = nextDistance;
            usesSpecialEdge[previous] = nextSpecial;
            owners[previous] = current.owner;
            open.push({nextDistance, previous, nextSpecial, current.owner});
        }
    }
    return true;
}

bool AnneNavGraph::BuildReverseReachability(
    std::uint32_t targetIndex, float maxDistance,
    const std::vector<std::uint8_t> &blocked,
    std::vector<float> &distances,
    std::vector<std::uint8_t> &usesSpecialEdge) const
{
    std::vector<int> owners;
    AnneNavSearchTarget target;
    target.index = targetIndex;
    return BuildReverseReachability(std::vector<AnneNavSearchTarget>{target},
                                    maxDistance, blocked, distances,
                                    usesSpecialEdge, owners);
}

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
    std::vector<std::uint8_t> &usesSpecialEdge)
{
    std::vector<float> candidateRankDistances;
    return AnneBuildRankedNavCandidateSnapshot(
        graph, targetIndex, maxPathDistance, blocked, survivorEyes,
        minSurvivorDistance, 0.0f, 0.0f, 1.0f,
        areaIndices, candidatePathDistances, candidateRankDistances,
        pathDistances, usesSpecialEdge);
}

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
    bool filterSpawnAttributes)
{
    std::size_t survivorCount = survivorEyes.size() / 3;
    if (survivorEyes.size() % 3 != 0 || survivorCount == 0 ||
        targetIndex >= graph.navIds.size() ||
        maxPathDistance <= 0.0f || minSurvivorDistance < 0.0f ||
        !std::isfinite(targetEyeZ) || !std::isfinite(highGroundMinHeight) ||
        !std::isfinite(highGroundDistanceScale) || highGroundMinHeight < 0.0f ||
        highGroundDistanceScale <= 0.0f || highGroundDistanceScale > 1.0f)
    {
        return false;
    }
    if (!graph.BuildReverseReachability(targetIndex, maxPathDistance, blocked,
                                        pathDistances, usesSpecialEdge))
    {
        return false;
    }

    struct Candidate
    {
        float pathDistance;
        float rankDistance;
        std::uint32_t index;
    };
    std::vector<Candidate> candidates;
    candidates.reserve(graph.navIds.size());
    float minSurvivorDistanceSquared = minSurvivorDistance * minSurvivorDistance;

    for (std::uint32_t index = 0; index < graph.navIds.size(); ++index)
    {
        if (!std::isfinite(pathDistances[index]))
            continue;
        if (filterSpawnAttributes && index < graph.areaAttributes.size() &&
            (graph.areaAttributes[index] & kNavAttrNoSpecialSpawnMask) != 0)
            continue;

        const float *center = &graph.centers[static_cast<std::size_t>(index) * 3];
        float nearestSquared = std::numeric_limits<float>::infinity();
        for (std::size_t survivor = 0; survivor < survivorCount; ++survivor)
        {
            const float *eye = &survivorEyes[survivor * 3];
            float dx = center[0] - eye[0];
            float dy = center[1] - eye[1];
            float dz = center[2] - eye[2];
            nearestSquared = std::min(nearestSquared, dx * dx + dy * dy + dz * dz);
        }
        if (nearestSquared < minSurvivorDistanceSquared)
            continue;

        float rankDistance = pathDistances[index];
        if (center[2] - targetEyeZ >= highGroundMinHeight)
            rankDistance *= highGroundDistanceScale;
        candidates.push_back({pathDistances[index], rankDistance, index});
    }

    std::sort(candidates.begin(), candidates.end(),
              [](const Candidate &left, const Candidate &right) {
                  if (left.rankDistance != right.rankDistance)
                      return left.rankDistance < right.rankDistance;
                  if (left.pathDistance != right.pathDistance)
                      return left.pathDistance < right.pathDistance;
                  return left.index < right.index;
              });

    areaIndices.resize(candidates.size());
    candidatePathDistances.resize(candidates.size());
    candidateRankDistances.resize(candidates.size());
    for (std::size_t row = 0; row < candidates.size(); ++row)
    {
        areaIndices[row] = candidates[row].index;
        candidatePathDistances[row] = candidates[row].pathDistance;
        candidateRankDistances[row] = candidates[row].rankDistance;
    }
    return true;
}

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
    std::vector<float> *perTargetDistances,
    std::vector<std::vector<float>> *targetDistanceLayers,
    std::vector<std::vector<std::uint8_t>> *targetSpecialLayers,
    bool filterSpawnAttributes)
{
    std::size_t survivorCount = survivorEyes.size() / 3;
    if (survivorEyes.size() % 3 != 0 || survivorCount == 0 || targets.empty() ||
        maxPathDistance <= 0.0f || minSurvivorDistance < 0.0f)
    {
        return false;
    }
    for (const AnneNavSearchTarget &target : targets)
    {
        if (target.index >= graph.navIds.size() || target.client <= 0)
            return false;
    }

    std::vector<int> owners;
    if (!graph.BuildReverseReachability(targets, maxPathDistance, blocked,
                                        pathDistances, usesSpecialEdge, owners))
    {
        return false;
    }

    // Per-target layers: one bounded single-source field per target. They share
    // the same blocked snapshot and distance cap as the multi-source field, so
    // min over any subset of layers reproduces the field for that subset.
    bool needPerTargetLayers = perTargetDistances != nullptr ||
                               targetDistanceLayers != nullptr ||
                               targetSpecialLayers != nullptr;
    std::vector<std::vector<float>> layers;
    std::vector<std::vector<std::uint8_t>> specialLayers;
    if (needPerTargetLayers)
    {
        layers.resize(targets.size());
        specialLayers.resize(targets.size());
        for (std::size_t t = 0; t < targets.size(); ++t)
        {
            if (!graph.BuildReverseReachability(targets[t].index, maxPathDistance,
                                                blocked, layers[t], specialLayers[t]))
            {
                return false;
            }
        }
    }

    struct Candidate
    {
        float pathDistance;
        std::uint32_t index;
        int owner;
    };
    std::vector<Candidate> candidates;
    candidates.reserve(graph.navIds.size());
    float minSurvivorDistanceSquared = minSurvivorDistance * minSurvivorDistance;

    for (std::uint32_t index = 0; index < graph.navIds.size(); ++index)
    {
        if (!std::isfinite(pathDistances[index]))
            continue;
        if (filterSpawnAttributes && index < graph.areaAttributes.size() &&
            (graph.areaAttributes[index] & kNavAttrNoSpecialSpawnMask) != 0)
            continue;

        const float *center = &graph.centers[static_cast<std::size_t>(index) * 3];
        float nearestSquared = std::numeric_limits<float>::infinity();
        for (std::size_t survivor = 0; survivor < survivorCount; ++survivor)
        {
            const float *eye = &survivorEyes[survivor * 3];
            float dx = center[0] - eye[0];
            float dy = center[1] - eye[1];
            float dz = center[2] - eye[2];
            nearestSquared = std::min(nearestSquared, dx * dx + dy * dy + dz * dz);
        }
        if (nearestSquared < minSurvivorDistanceSquared)
            continue;

        candidates.push_back({pathDistances[index], index, owners[index]});
    }

    std::sort(candidates.begin(), candidates.end(),
              [](const Candidate &left, const Candidate &right) {
                  if (left.pathDistance != right.pathDistance)
                      return left.pathDistance < right.pathDistance;
                  return left.index < right.index;
              });

    areaIndices.resize(candidates.size());
    candidatePathDistances.resize(candidates.size());
    candidateOwners.resize(candidates.size());
    for (std::size_t row = 0; row < candidates.size(); ++row)
    {
        areaIndices[row] = candidates[row].index;
        candidatePathDistances[row] = candidates[row].pathDistance;
        candidateOwners[row] = candidates[row].owner;
    }

    if (perTargetDistances != nullptr)
    {
        std::size_t targetCount = targets.size();
        perTargetDistances->assign(candidates.size() * targetCount,
                                   std::numeric_limits<float>::infinity());
        for (std::size_t row = 0; row < candidates.size(); ++row)
        {
            std::uint32_t index = candidates[row].index;
            for (std::size_t t = 0; t < targetCount; ++t)
            {
                if (index < layers[t].size())
                    (*perTargetDistances)[row * targetCount + t] = layers[t][index];
            }
        }
    }
    if (targetDistanceLayers != nullptr)
        *targetDistanceLayers = std::move(layers);
    if (targetSpecialLayers != nullptr)
        *targetSpecialLayers = std::move(specialLayers);
    return true;
}

bool AnneResolveTeamCandidateForActiveTargets(
    const std::vector<float> &perTargetDistances,
    const std::vector<int> &targetClients,
    const std::vector<std::uint8_t> &activeTargets,
    std::size_t row,
    float &distance,
    int &owner)
{
    std::size_t targetCount = targetClients.size();
    if (targetCount == 0 || activeTargets.size() != targetCount ||
        (row + 1) * targetCount > perTargetDistances.size())
    {
        return false;
    }

    distance = std::numeric_limits<float>::infinity();
    owner = 0;
    for (std::size_t t = 0; t < targetCount; ++t)
    {
        if (!activeTargets[t])
            continue;
        float layerDistance = perTargetDistances[row * targetCount + t];
        if (!std::isfinite(layerDistance))
            continue;
        bool better = layerDistance + 0.01f < distance;
        bool tie = std::fabs(layerDistance - distance) <= 0.01f;
        if (better || (tie && (owner == 0 || targetClients[t] < owner)))
        {
            distance = layerDistance;
            owner = targetClients[t];
        }
    }
    return std::isfinite(distance) && owner > 0;
}

void AnneSurvivorNavField::Reset()
{
    graphGeneration = 0;
    blockedEpoch = -1;
    builtAt = 0.0;
    areaCount = 0;
    clientToLayer.fill(-1);
    survivorClients.clear();
    survivorAreaIndices.clear();
    distances.clear();
    minDistances.clear();
}

bool AnneSurvivorNavField::GetDistance(
    std::uint32_t fromAreaIndex, int survivorClient, float &outDist) const
{
    if (survivorClient < 1 || survivorClient > kMaxClients)
        return false;
    int layer = clientToLayer[static_cast<std::size_t>(survivorClient)];
    if (layer < 0 || static_cast<std::size_t>(layer) >= distances.size())
        return false;
    const std::vector<float> &layerDistances = distances[static_cast<std::size_t>(layer)];
    if (fromAreaIndex >= layerDistances.size())
        return false;
    float d = layerDistances[fromAreaIndex];
    if (!std::isfinite(d))
        return false;
    outDist = d;
    return true;
}

bool AnneSurvivorNavField::GetMinDistance(
    std::uint32_t fromAreaIndex, float &outDist) const
{
    if (fromAreaIndex >= minDistances.size())
        return false;
    float d = minDistances[fromAreaIndex];
    if (!std::isfinite(d))
        return false;
    outDist = d;
    return true;
}

int AnneSurvivorNavField::PickNearest(
    std::uint32_t fromAreaIndex, const int *candidates, int numCandidates,
    float &outDist) const
{
    outDist = -1.0f;
    if (!candidates || numCandidates <= 0)
        return 0;

    int bestClient = 0;
    float bestDist = std::numeric_limits<float>::infinity();
    for (int i = 0; i < numCandidates; ++i)
    {
        int client = candidates[i];
        float d = 0.0f;
        if (!GetDistance(fromAreaIndex, client, d))
            continue;
        if (d + 0.01f < bestDist)
        {
            bestDist = d;
            bestClient = client;
        }
    }
    if (bestClient <= 0 || !std::isfinite(bestDist))
        return 0;
    outDist = bestDist;
    return bestClient;
}

bool AnneBuildSurvivorNavField(
    const AnneNavGraph &graph,
    const std::vector<AnneNavSearchTarget> &survivors,
    float maxDistance,
    const std::vector<std::uint8_t> &blocked,
    AnneSurvivorNavField &outField)
{
    std::size_t count = graph.navIds.size();
    if (count == 0 || survivors.empty() || !std::isfinite(maxDistance) ||
        maxDistance <= 0.0f || blocked.size() != count)
    {
        return false;
    }

    outField.Reset();
    outField.areaCount = static_cast<std::uint32_t>(count);
    outField.minDistances.assign(count, std::numeric_limits<float>::infinity());

    // Deduplicate Dijkstra runs when multiple survivors occupy the same NavArea.
    std::unordered_map<std::uint32_t, int> areaToLayer;
    areaToLayer.reserve(survivors.size() * 2);
    std::vector<std::uint8_t> specialScratch;

    for (const AnneNavSearchTarget &target : survivors)
    {
        if (target.client < 1 || target.client > AnneSurvivorNavField::kMaxClients ||
            target.index >= count)
        {
            continue;
        }
        if (outField.clientToLayer[static_cast<std::size_t>(target.client)] >= 0)
            continue;

        int layerIdx = -1;
        auto existing = areaToLayer.find(target.index);
        if (existing != areaToLayer.end())
        {
            layerIdx = existing->second;
        }
        else
        {
            std::vector<float> layerDist;
            if (!graph.BuildReverseReachability(target.index, maxDistance, blocked,
                                                layerDist, specialScratch))
            {
                continue;
            }
            layerIdx = static_cast<int>(outField.distances.size());
            for (std::size_t a = 0; a < count; ++a)
            {
                if (layerDist[a] < outField.minDistances[a])
                    outField.minDistances[a] = layerDist[a];
            }
            outField.distances.push_back(std::move(layerDist));
            areaToLayer.emplace(target.index, layerIdx);
        }

        outField.clientToLayer[static_cast<std::size_t>(target.client)] = layerIdx;
        outField.survivorClients.push_back(target.client);
        outField.survivorAreaIndices.push_back(target.index);
    }

    return !outField.survivorClients.empty();
}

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
    std::uint32_t *outAreaIndex)
{
    std::size_t count = graph.navIds.size();
    if (!outPos || count == 0 || infectedAreaIndex >= count ||
        blocked.size() != count || !std::isfinite(minDist) || !std::isfinite(maxDist) ||
        minDist < 0.0f || maxDist <= 0.0f || minDist > maxDist)
    {
        return false;
    }

    float maxTravel = std::clamp(maxDist * 2.5f, 1600.0f, 3600.0f);
    struct SearchNode
    {
        float dist;
        std::uint32_t area;
    };
    struct MinDistCmp
    {
        bool operator()(const SearchNode &left, const SearchNode &right) const
        {
            if (left.dist != right.dist)
                return left.dist > right.dist;
            return left.area > right.area;
        }
    };

    std::priority_queue<SearchNode, std::vector<SearchNode>, MinDistCmp> open;
    std::unordered_map<std::uint32_t, float> travelDist;
    travelDist.reserve(256);
    travelDist.emplace(infectedAreaIndex, 0.0f);
    open.push({0.0f, infectedAreaIndex});

    const bool rangedVantageRole =
        role == AnneTacticalRole_Smoker || role == AnneTacticalRole_Spitter ||
        role == AnneTacticalRole_Hunter;
    const bool highGroundRole =
        role != AnneTacticalRole_Tank && role != AnneTacticalRole_Charger;
    const float idealDist = 0.5f * (minDist + maxDist);
    const bool hasHidingOffsets = graph.areaHidingOffsets.size() == count + 1;

    bool foundBest = false;
    float bestScore = -std::numeric_limits<float>::infinity();
    float bestX = 0.0f;
    float bestY = 0.0f;
    float bestZ = 0.0f;
    std::uint32_t bestArea = infectedAreaIndex;

    auto evaluateSpot = [&](std::uint32_t areaIdx, float px, float py, float pz,
                            float travel, bool areaVisible, bool isHidingSpot,
                            std::uint8_t hidingFlags) {
        float survDist = travel;
        float nearestSurvZ = pz;
        if (!survivors.empty())
        {
            float min3dSq = std::numeric_limits<float>::infinity();
            for (const AnneTacticalSurvivorInfo &surv : survivors)
            {
                float dx = px - surv.eyeX;
                float dy = py - surv.eyeY;
                float dz = pz - surv.eyeZ;
                float dSq = dx * dx + dy * dy + dz * dz;
                if (dSq < min3dSq)
                {
                    min3dSq = dSq;
                    nearestSurvZ = surv.eyeZ;
                }
            }
            float min3dDist = std::sqrt(min3dSq);
            if (min3dDist < minDist * 0.5f)
                return;

            float navDist = 0.0f;
            if (survivorField && survivorField->GetMinDistance(areaIdx, navDist) &&
                navDist > 0.01f)
            {
                survDist = navDist;
            }
            else
            {
                survDist = min3dDist;
            }
        }

        if (survDist < minDist || survDist > maxDist)
            return;

        bool inCone = IsPointInSurvivorCrosshairCone(px, py, pz + 36.0f, survivors);

        float score = 0.0f;
        // 1. O(1) complete-visibility blind preference (zero runtime raycast).
        score += areaVisible ? -400.0f : 500.0f;
        // 2. Crosshair 35-degree cone avoidance.
        score += inCone ? -280.0f : 180.0f;
        // 3. .nav HidingSpot cover / sniper vantage bonus.
        if (isHidingSpot)
        {
            score += 140.0f;
            if ((hidingFlags & kHidingSpotInCover) != 0)
                score += 220.0f;
            if ((hidingFlags & kHidingSpotIdealSniper) != 0)
                score += rangedVantageRole ? 240.0f : 100.0f;
            else if ((hidingFlags & kHidingSpotGoodSniper) != 0)
                score += rangedVantageRole ? 150.0f : 60.0f;
            if ((hidingFlags & kHidingSpotExposed) != 0)
                score -= 160.0f;
        }
        // 4. High ground elevation preference.
        float deltaZ = pz - nearestSurvZ;
        if (deltaZ >= 64.0f)
        {
            float clampedZ = std::min(deltaZ, highGroundRole ? 300.0f : 200.0f);
            score += clampedZ * (highGroundRole ? 1.0f : 0.4f);
        }
        // 5. Distance shaping: stay near ideal ambush band and reachable quickly.
        score -= 0.15f * std::fabs(survDist - idealDist);
        score -= 0.25f * travel;

        if (!foundBest || score > bestScore)
        {
            foundBest = true;
            bestScore = score;
            bestX = px;
            bestY = py;
            bestZ = pz;
            bestArea = areaIdx;
        }
    };

    std::size_t expanded = 0;
    while (!open.empty() && expanded < kMaxAmbushExpandedNodes)
    {
        SearchNode current = open.top();
        open.pop();
        auto recorded = travelDist.find(current.area);
        if (recorded == travelDist.end() || current.dist > recorded->second + 0.01f)
            continue;
        ++expanded;

        bool canUseAsAmbush = !blocked[current.area] &&
            (current.area >= graph.areaAttributes.size() ||
             (graph.areaAttributes[current.area] & kNavAttrNoSpecialSpawnMask) == 0);
        if (canUseAsAmbush)
        {
            bool visible = isAreaVisible ? isAreaVisible(current.area, visibilityUserData) : false;
            if (hasHidingOffsets)
            {
                std::uint32_t hsBegin = graph.areaHidingOffsets[current.area];
                std::uint32_t hsEnd = graph.areaHidingOffsets[current.area + 1];
                for (std::uint32_t hs = hsBegin; hs < hsEnd; ++hs)
                {
                    const AnneNavHidingSpot &spot = graph.hidingSpots[hs];
                    evaluateSpot(current.area, spot.x, spot.y, spot.z,
                                 current.dist, visible, true, spot.flags);
                }
            }
            const float *c = &graph.centers[static_cast<std::size_t>(current.area) * 3];
            evaluateSpot(current.area, c[0], c[1], c[2],
                         current.dist, visible, false, 0);
        }

        for (std::uint32_t row = graph.offsets[current.area];
             row < graph.offsets[current.area + 1]; ++row)
        {
            std::uint32_t next = AnneNavGraph::EdgeTarget(graph.edges[row]);
            if (blocked[next])
                continue;
            float nextDist = current.dist + CenterDistance(graph.centers, current.area, next);
            if (nextDist > maxTravel)
                continue;
            auto it = travelDist.find(next);
            if (it == travelDist.end() || nextDist + 0.01f < it->second)
            {
                travelDist[next] = nextDist;
                open.push({nextDist, next});
            }
        }
    }

    if (!foundBest)
        return false;

    outPos[0] = bestX;
    outPos[1] = bestY;
    outPos[2] = bestZ;
    if (outAreaIndex)
        *outAreaIndex = bestArea;
    return true;
}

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
    std::uint32_t *outAreaIndex)
{
    std::size_t count = graph.navIds.size();
    if (!outPos || count == 0 || startAreaIndex >= count || goalAreaIndex >= count ||
        startAreaIndex == goalAreaIndex || blocked.size() != count)
    {
        return false;
    }

    struct AStarEntry
    {
        float fScore;
        float gScore;
        std::uint32_t area;
    };
    struct MinFCmp
    {
        bool operator()(const AStarEntry &left, const AStarEntry &right) const
        {
            if (left.fScore != right.fScore)
                return left.fScore > right.fScore;
            if (left.gScore != right.gScore)
                return left.gScore > right.gScore;
            return left.area > right.area;
        }
    };
    struct NodeRecord
    {
        float gScore = std::numeric_limits<float>::infinity();
        std::uint32_t parent = AnneNavGraph::kTargetMask;
        AnneNavEdgeType viaEdgeType = AnneNavEdgeType::Floor;
        bool threatCached = false;
        bool visible = false;
        bool inCone = false;
        bool inFire = false;
    };

    const bool fragileFlanker =
        role != AnneTacticalRole_Tank && role != AnneTacticalRole_Charger;
    const float goalZ = graph.centers[static_cast<std::size_t>(goalAreaIndex) * 3 + 2];

    std::unordered_map<std::uint32_t, NodeRecord> nodes;
    nodes.reserve(256);
    std::priority_queue<AStarEntry, std::vector<AStarEntry>, MinFCmp> open;

    float startH = kAStarHeuristicScale *
        CenterDistance(graph.centers, startAreaIndex, goalAreaIndex);
    NodeRecord &startRec = nodes[startAreaIndex];
    startRec.gScore = 0.0f;
    startRec.parent = startAreaIndex;
    open.push({startH, 0.0f, startAreaIndex});

    bool reachedGoal = false;
    std::uint32_t bestPartialNode = startAreaIndex;
    float bestPartialDistToGoal =
        CenterDistance(graph.centers, startAreaIndex, goalAreaIndex);

    std::size_t expanded = 0;
    while (!open.empty() && expanded < kMaxTacticalAStarExpansions)
    {
        AStarEntry current = open.top();
        open.pop();

        auto curIt = nodes.find(current.area);
        if (curIt == nodes.end() || current.gScore > curIt->second.gScore + 0.01f)
            continue;
        ++expanded;

        if (current.area == goalAreaIndex)
        {
            reachedGoal = true;
            break;
        }

        if (current.area != startAreaIndex)
        {
            float distToGoal = CenterDistance(graph.centers, current.area, goalAreaIndex);
            if (distToGoal + 1.0f < bestPartialDistToGoal)
            {
                bestPartialDistToGoal = distToGoal;
                bestPartialNode = current.area;
            }
        }

        const float *uPos = &graph.centers[static_cast<std::size_t>(current.area) * 3];
        for (std::uint32_t row = graph.offsets[current.area];
             row < graph.offsets[current.area + 1]; ++row)
        {
            std::uint32_t edge = graph.edges[row];
            std::uint32_t next = AnneNavGraph::EdgeTarget(edge);
            if (next != goalAreaIndex && blocked[next])
                continue;
            AnneNavEdgeType edgeType = AnneNavGraph::EdgeType(edge);

            const float *vPos = &graph.centers[static_cast<std::size_t>(next) * 3];
            float baseLen = std::max(CenterDistance(graph.centers, current.area, next), 1.0f);

            NodeRecord &nextRec = nodes[next];
            if (!nextRec.threatCached)
            {
                nextRec.threatCached = true;
                nextRec.visible = isAreaVisible
                    ? isAreaVisible(next, visibilityUserData) : false;
                nextRec.inCone = IsPointInSurvivorCrosshairCone(
                    vPos[0], vPos[1], vPos[2] + 36.0f, survivors);
                nextRec.inFire = IsPointNearFire(vPos[0], vPos[1], vPos[2], fires);
            }

            float mult = 1.0f;
            if (next != goalAreaIndex && nextRec.visible)
            {
                if (nextRec.inCone)
                    mult *= fragileFlanker ? 4.0f : 3.2f;
                else
                    mult *= 2.5f;
            }

            float dropZ = uPos[2] - vPos[2];
            if (dropZ >= kHighGroundDropMinDz && edgeType == AnneNavEdgeType::Floor)
            {
                mult *= kHighGroundDropScale;
            }
            else if (fragileFlanker && next != goalAreaIndex &&
                     vPos[2] >= goalZ + kHighGroundElevateMinDz)
            {
                mult *= kHighGroundElevateScale;
            }

            float edgeCost = baseLen * mult;
            if (nextRec.inFire ||
                (!fires.empty() && IsPointNearFire(
                    0.5f * (uPos[0] + vPos[0]),
                    0.5f * (uPos[1] + vPos[1]),
                    0.5f * (uPos[2] + vPos[2]),
                    fires)))
            {
                edgeCost += kFireHazardPenalty;
            }

            float tentativeG = current.gScore + edgeCost;
            if (tentativeG + 0.01f < nextRec.gScore)
            {
                nextRec.gScore = tentativeG;
                nextRec.parent = current.area;
                nextRec.viaEdgeType = edgeType;
                float h = kAStarHeuristicScale *
                    CenterDistance(graph.centers, next, goalAreaIndex);
                open.push({tentativeG + h, tentativeG, next});
            }
        }
    }

    std::uint32_t endNode = reachedGoal ? goalAreaIndex : bestPartialNode;
    if (endNode == startAreaIndex)
        return false;

    // Reconstruct start -> ... -> endNode path.
    std::vector<std::uint32_t> path;
    std::vector<AnneNavEdgeType> stepTypes;
    std::uint32_t cursor = endNode;
    std::size_t guard = 0;
    while (cursor != startAreaIndex && guard <= kMaxTacticalAStarExpansions + 2)
    {
        auto it = nodes.find(cursor);
        if (it == nodes.end() || it->second.parent == AnneNavGraph::kTargetMask)
            return false;
        path.push_back(cursor);
        stepTypes.push_back(it->second.viaEdgeType);
        cursor = it->second.parent;
        ++guard;
    }
    if (cursor != startAreaIndex || path.empty())
        return false;
    std::reverse(path.begin(), path.end());
    std::reverse(stepTypes.begin(), stepTypes.end());

    // Select a smooth tactical lookahead waypoint along the optimal path.
    std::uint32_t chosenArea = path.back();
    float accumDist = 0.0f;
    std::uint32_t prevArea = startAreaIndex;
    for (std::size_t i = 0; i < path.size(); ++i)
    {
        std::uint32_t stepArea = path[i];
        accumDist += CenterDistance(graph.centers, prevArea, stepArea);
        if (stepTypes[i] == AnneNavEdgeType::Ladder || accumDist >= kWaypointLookaheadDist)
        {
            chosenArea = stepArea;
            break;
        }
        if (accumDist >= kWaypointCornerMinDist && i + 1 < path.size())
        {
            const float *p0 = &graph.centers[static_cast<std::size_t>(prevArea) * 3];
            const float *p1 = &graph.centers[static_cast<std::size_t>(stepArea) * 3];
            const float *p2 = &graph.centers[static_cast<std::size_t>(path[i + 1]) * 3];
            float d1x = p1[0] - p0[0];
            float d1y = p1[1] - p0[1];
            float d2x = p2[0] - p1[0];
            float d2y = p2[1] - p1[1];
            float l1 = std::sqrt(d1x * d1x + d1y * d1y);
            float l2 = std::sqrt(d2x * d2x + d2y * d2y);
            if (l1 > 1.0f && l2 > 1.0f)
            {
                float cosTurn = (d1x * d2x + d1y * d2y) / (l1 * l2);
                if (cosTurn < kWaypointCornerCosThreshold)
                {
                    chosenArea = stepArea;
                    break;
                }
            }
        }
        prevArea = stepArea;
    }

    const float *outCenter = &graph.centers[static_cast<std::size_t>(chosenArea) * 3];
    outPos[0] = outCenter[0];
    outPos[1] = outCenter[1];
    outPos[2] = outCenter[2];
    if (outAreaIndex)
        *outAreaIndex = chosenArea;
    return true;
}

std::shared_ptr<AnneNavGraph> AnneBuildNavGraph(
    const AnneNavGraphMetadata &metadata,
    std::vector<AnneNavGraphInputEdge> inputEdges,
    bool complete,
    std::string &error)
{
    auto graph = std::make_shared<AnneNavGraph>();
    graph->fingerprint = metadata.fingerprint;
    graph->topologyIssues = metadata.topologyIssues;
    graph->complete = complete &&
        !AnneNavTopologyHasFatalIssue(metadata.topologyIssues);
    graph->navIds = metadata.navIds;
    graph->centers = metadata.centers;
    graph->flowDistances = metadata.flowDistances;
    if (metadata.areaAttributes.size() == metadata.navIds.size())
        graph->areaAttributes = metadata.areaAttributes;
    graph->hidingSpots = metadata.hidingSpots;
    graph->maxFlowDistance = metadata.maxFlowDistance;

    CanonicalizeInputEdges(inputEdges);

    std::size_t count = graph->navIds.size();
    graph->offsets.assign(count + 1, 0);
    for (const AnneNavGraphInputEdge &edge : inputEdges)
    {
        if (edge.from >= count || edge.to >= count || edge.from == edge.to)
            continue;
        graph->offsets[edge.from + 1]++;
    }
    for (std::size_t i = 0; i < count; ++i)
        graph->offsets[i + 1] += graph->offsets[i];

    graph->edges.reserve(graph->offsets.back());
    for (const AnneNavGraphInputEdge &edge : inputEdges)
    {
        if (edge.from >= count || edge.to >= count || edge.from == edge.to)
            continue;
        graph->edges.push_back(AnneNavGraph::PackEdge(edge.to, edge.type));
    }
    if (!graph->Finalize(error))
        return nullptr;
    return graph;
}

std::shared_ptr<AnneNavGraph> AnneLoadNavGraph(
    const AnneNavGraphMetadata &metadata,
    std::string &error)
{
    std::ifstream file(metadata.cachePath, std::ios::binary);
    if (!file)
    {
        error = "cache miss";
        return nullptr;
    }

    DiskHeader header{};
    if (!file.read(reinterpret_cast<char *>(&header), sizeof(header)) ||
        std::memcmp(header.magic, kDiskMagic, sizeof(kDiskMagic)) != 0 ||
        header.version != kDiskVersion || header.headerSize != sizeof(DiskHeader))
    {
        error = "invalid Nav graph cache header";
        return nullptr;
    }
    if (header.fingerprint != metadata.fingerprint ||
        header.areaCount != metadata.navIds.size() || header.areaCount == 0 ||
        header.areaCount > kMaxDiskAreas || header.edgeCount > kMaxDiskEdges)
    {
        error = "stale Nav graph cache";
        return nullptr;
    }

    auto graph = std::make_shared<AnneNavGraph>();
    graph->fingerprint = header.fingerprint;
    graph->topologyIssues = metadata.topologyIssues;
    graph->complete = (header.flags & kDiskFlagComplete) != 0 &&
        !AnneNavTopologyHasFatalIssue(metadata.topologyIssues);
    graph->centers = metadata.centers;
    graph->flowDistances = metadata.flowDistances;
    if (metadata.areaAttributes.size() == metadata.navIds.size())
        graph->areaAttributes = metadata.areaAttributes;
    graph->hidingSpots = metadata.hidingSpots;
    graph->maxFlowDistance = metadata.maxFlowDistance;
    if (!ReadVector(file, graph->navIds, header.areaCount) ||
        !ReadVector(file, graph->offsets, static_cast<std::size_t>(header.areaCount) + 1) ||
        !ReadVector(file, graph->edges, header.edgeCount))
    {
        error = "truncated Nav graph cache";
        return nullptr;
    }
    if (graph->navIds != metadata.navIds ||
        CacheCrc(header.fingerprint, header.areaCount, header.edgeCount, header.flags,
                 graph->navIds, graph->offsets, graph->edges) != header.payloadCrc32)
    {
        error = "Nav graph cache checksum mismatch";
        return nullptr;
    }
    if (!graph->Finalize(error))
        return nullptr;
    return graph;
}

bool AnneStageNavGraphCache(const AnneNavGraph &graph, const std::string &path,
                            std::string &temporaryPath, std::string &error)
{
    error.clear();
    temporaryPath.clear();
    if (path.empty())
    {
        error = "cache_io stage=validate path=\"\" error=empty_cache_path";
        return false;
    }

    std::filesystem::path cachePath(path);
    std::filesystem::path parentPath = cachePath.parent_path();
    if (parentPath.empty())
    {
        error = "cache_io stage=validate path=\"" + path +
            "\" error=missing_parent_directory";
        return false;
    }
    std::error_code directoryError;
    std::filesystem::create_directories(parentPath, directoryError);
    if (directoryError || !std::filesystem::is_directory(parentPath, directoryError))
    {
        int errorNumber = directoryError.value();
        error = CacheIoError("prepare_parent", parentPath.string(), errorNumber);
        return false;
    }

    DiskHeader header{};
    std::memcpy(header.magic, kDiskMagic, sizeof(kDiskMagic));
    header.version = kDiskVersion;
    header.headerSize = sizeof(DiskHeader);
    header.fingerprint = graph.fingerprint;
    header.areaCount = static_cast<std::uint32_t>(graph.navIds.size());
    header.edgeCount = static_cast<std::uint32_t>(graph.edges.size());
    header.flags = graph.complete ? kDiskFlagComplete : 0;
    header.payloadCrc32 = CacheCrc(header.fingerprint, header.areaCount,
                                   header.edgeCount, header.flags,
                                   graph.navIds, graph.offsets, graph.edges);

    static std::atomic<std::uint64_t> temporarySerial{0};
    auto timestamp = std::chrono::steady_clock::now().time_since_epoch().count();
    temporaryPath = path + ".tmp." + std::to_string(timestamp) + "." +
        std::to_string(temporarySerial.fetch_add(1) + 1);

    errno = 0;
    std::FILE *file = std::fopen(temporaryPath.c_str(), "wb");
    if (!file)
    {
        error = CacheIoError("open", temporaryPath, errno);
        return false;
    }

    bool wrote = WriteBytes(file, &header, sizeof(header), "write_header", temporaryPath, error) &&
        WriteFileVector(file, graph.navIds, "write_ids", temporaryPath, error) &&
        WriteFileVector(file, graph.offsets, "write_offsets", temporaryPath, error) &&
        WriteFileVector(file, graph.edges, "write_edges", temporaryPath, error);
    if (wrote)
    {
        errno = 0;
        if (std::fflush(file) != 0)
        {
            error = CacheIoError("flush", temporaryPath, errno);
            wrote = false;
        }
    }

    errno = 0;
    if (std::fclose(file) != 0 && wrote)
    {
        error = CacheIoError("close", temporaryPath, errno);
        wrote = false;
    }
    if (!wrote)
        std::remove(temporaryPath.c_str());
    return wrote;
}

bool AnnePublishNavGraphCache(const std::string &temporaryPath, const std::string &path,
                              std::string &error)
{
    error.clear();
    if (temporaryPath.empty() || path.empty())
    {
        error = "cache_io stage=publish_validate temp=\"" + temporaryPath +
            "\" target=\"" + path + "\" error=empty_path";
        return false;
    }
#if defined(_WIN32)
    std::remove(path.c_str());
#endif
    errno = 0;
    if (std::rename(temporaryPath.c_str(), path.c_str()) != 0)
    {
        int errorNumber = errno;
        error = CacheIoError("publish", temporaryPath + " -> " + path, errorNumber);
        std::remove(temporaryPath.c_str());
        return false;
    }
    return true;
}

void AnneDiscardNavGraphCache(const std::string &temporaryPath)
{
    if (!temporaryPath.empty())
        std::remove(temporaryPath.c_str());
}

bool AnneSaveNavGraph(const AnneNavGraph &graph, const std::string &path, std::string &error)
{
    error.clear();
    std::string temporaryPath;
    if (!AnneStageNavGraphCache(graph, path, temporaryPath, error))
        return false;
    return AnnePublishNavGraphCache(temporaryPath, path, error);
}
