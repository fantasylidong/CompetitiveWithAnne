#include "../nav_blocked.h"
#include "../nav_graph.h"

#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

namespace
{
void TestPackedBlockedBits()
{
    assert(!AnneNavBlockedForTeam(0, 2));
    assert(!AnneNavBlockedForTeam(0, 3));
    assert(AnneNavBlockedForTeam(1, 2));
    assert(!AnneNavBlockedForTeam(1, 3));
    assert(!AnneNavBlockedForTeam(2, 2));
    assert(AnneNavBlockedForTeam(2, 3));
    assert(AnneNavBlockedForTeam(3, 2));
    assert(AnneNavBlockedForTeam(3, 3));
    assert(!AnneNavBlockedForTeam(3, -1));
}

void TestDirectedReachability()
{
    AnneNavGraphMetadata metadata;
    metadata.mapName = "directed_reachability_test";
    metadata.navIds = {1, 2, 3};
    metadata.centers = {0.0f, 0.0f, 0.0f,
                        300.0f, 0.0f, 0.0f,
                        600.0f, 0.0f, 0.0f};
    metadata.flowDistances = {0.0f, 300.0f, 600.0f};
    metadata.maxFlowDistance = 600.0f;
    std::vector<AnneNavGraphInputEdge> edges = {
        {0, 1, AnneNavEdgeType::Floor},
        {1, 2, AnneNavEdgeType::Floor},
    };
    std::string error;
    std::shared_ptr<AnneNavGraph> graph =
        AnneBuildNavGraph(metadata, std::move(edges), true, error);
    assert(graph && error.empty());

    std::vector<std::uint8_t> blocked(3, 0);
    std::vector<float> distances;
    std::vector<std::uint8_t> special;
    assert(graph->BuildReverseReachability(2, 1000.0f, blocked, distances, special));
    assert(std::isfinite(distances[0]) && std::isfinite(distances[1]));
    assert(graph->BuildReverseReachability(0, 1000.0f, blocked, distances, special));
    assert(distances[0] == 0.0f);
    assert(!std::isfinite(distances[1]) && !std::isfinite(distances[2]));

    blocked = {0, 1, 0};
    assert(graph->BuildReverseReachability(2, 1000.0f, blocked, distances, special));
    assert(!std::isfinite(distances[0]) && !std::isfinite(distances[1]));
    assert(distances[2] == 0.0f);

    blocked = {0, 0, 1};
    assert(graph->BuildReverseReachability(2, 1000.0f, blocked, distances, special));
    assert(!std::isfinite(distances[0]) && !std::isfinite(distances[1])
        && !std::isfinite(distances[2]));
}

void TestCandidateOrderUsesDirectedPath()
{
    AnneNavGraphMetadata metadata;
    metadata.mapName = "candidate_path_order_test";
    metadata.navIds = {1, 2, 3, 4};
    metadata.centers = {0.0f, 0.0f, 0.0f,
                        0.0f, 0.0f, 300.0f,
                        1000.0f, 0.0f, 0.0f,
                        600.0f, 0.0f, 0.0f};
    metadata.flowDistances = {0.0f, 100.0f, 200.0f, 300.0f};
    metadata.maxFlowDistance = 300.0f;
    std::vector<AnneNavGraphInputEdge> edges = {
        {1, 2, AnneNavEdgeType::Floor},
        {2, 0, AnneNavEdgeType::Floor},
        {3, 0, AnneNavEdgeType::Floor},
    };
    std::string error;
    std::shared_ptr<AnneNavGraph> graph =
        AnneBuildNavGraph(metadata, std::move(edges), true, error);
    assert(graph && error.empty());

    std::vector<std::uint8_t> blocked(4, 0);
    std::vector<float> survivorEyes = {0.0f, 0.0f, 0.0f};
    std::vector<std::uint32_t> candidates;
    std::vector<float> candidatePathDistances;
    std::vector<float> allPathDistances;
    std::vector<std::uint8_t> specialEdges;
    assert(AnneBuildNavCandidateSnapshot(
        *graph, 0, 3000.0f, blocked, survivorEyes, 250.0f,
        candidates, candidatePathDistances, allPathDistances, specialEdges));
    assert(candidates.size() == 3);
    assert(candidates[0] == 3 && candidates[1] == 2 && candidates[2] == 1);
    assert(candidatePathDistances[0] < candidatePathDistances[2]);
}

void TestMultiSourceDistanceAndOwnerEqualsMinSingleSource()
{
    AnneNavGraphMetadata metadata;
    metadata.mapName = "multi_source_distance_owner_test";
    metadata.navIds = {1, 2, 3, 4, 5};
    metadata.centers = {
        0.0f, 0.0f, 0.0f,
        200.0f, 0.0f, 0.0f,
        400.0f, 0.0f, 0.0f,
        200.0f, 200.0f, 0.0f,
        800.0f, 0.0f, 0.0f,
    };
    metadata.flowDistances = {0.0f, 200.0f, 400.0f, 200.0f, 800.0f};
    metadata.maxFlowDistance = 800.0f;
    std::vector<AnneNavGraphInputEdge> edges = {
        {0, 1, AnneNavEdgeType::Floor},
        {1, 0, AnneNavEdgeType::Floor},
        {1, 2, AnneNavEdgeType::Floor},
        {2, 1, AnneNavEdgeType::Floor},
        {0, 3, AnneNavEdgeType::Floor},
        {3, 0, AnneNavEdgeType::Floor},
        {2, 3, AnneNavEdgeType::Floor},
        {3, 2, AnneNavEdgeType::Floor},
        {2, 4, AnneNavEdgeType::Floor},
        {4, 2, AnneNavEdgeType::Floor},
    };
    std::string error;
    std::shared_ptr<AnneNavGraph> graph =
        AnneBuildNavGraph(metadata, std::move(edges), true, error);
    assert(graph && error.empty());

    std::vector<std::uint8_t> blocked(5, 0);
    std::vector<float> fromA;
    std::vector<float> fromB;
    std::vector<std::uint8_t> special;
    assert(graph->BuildReverseReachability(0, 2000.0f, blocked, fromA, special));
    assert(graph->BuildReverseReachability(2, 2000.0f, blocked, fromB, special));

    std::vector<AnneNavSearchTarget> targets = {{0, 2}, {2, 5}};
    std::vector<float> teamDistances;
    std::vector<int> owners;
    assert(graph->BuildReverseReachability(targets, 2000.0f, blocked,
                                           teamDistances, special, owners));
    assert(teamDistances.size() == 5);
    for (std::uint32_t index = 0; index < 5; ++index)
    {
        float expected = std::min(fromA[index], fromB[index]);
        if (!std::isfinite(expected))
        {
            assert(!std::isfinite(teamDistances[index]));
            assert(owners[index] == 0);
            continue;
        }
        assert(std::fabs(teamDistances[index] - expected) <= 0.01f);
        bool aBest = std::fabs(fromA[index] - expected) <= 0.01f;
        bool bBest = std::fabs(fromB[index] - expected) <= 0.01f;
        if (aBest && bBest)
            assert(owners[index] == 2);
        else if (aBest)
            assert(owners[index] == 2);
        else
            assert(owners[index] == 5);
    }
    assert(owners[1] == 2);
    assert(owners[3] == 2);
    assert(owners[4] == 5);

    std::vector<AnneNavSearchTarget> onlyA = {{0, 2}};
    std::vector<float> afterRemoval;
    std::vector<int> ownersAfterRemoval;
    assert(graph->BuildReverseReachability(onlyA, 2000.0f, blocked, afterRemoval,
                                           special, ownersAfterRemoval));
    for (std::uint32_t index = 0; index < 5; ++index)
    {
        if (!std::isfinite(fromA[index]))
        {
            assert(!std::isfinite(afterRemoval[index]));
            continue;
        }
        assert(std::fabs(afterRemoval[index] - fromA[index]) <= 0.01f);
        assert(ownersAfterRemoval[index] == 2);
    }

    std::vector<float> survivorEyes = {
        0.0f, 0.0f, 64.0f,
        400.0f, 0.0f, 64.0f,
        800.0f, 0.0f, 64.0f,
    };
    std::vector<std::uint32_t> candidates;
    std::vector<float> candidateDistances;
    std::vector<int> candidateOwners;
    std::vector<float> allDistances;
    assert(AnneBuildTeamNavCandidateSnapshot(
        *graph, targets, 2000.0f, blocked, survivorEyes, 250.0f,
        candidates, candidateDistances, candidateOwners, allDistances, special));
    assert(!candidates.empty());
    assert(candidates.size() == candidateDistances.size());
    assert(candidates.size() == candidateOwners.size());
    assert(std::is_sorted(candidateDistances.begin(), candidateDistances.end()));
    bool sawExcludedFullSurvivorNav = false;
    for (std::size_t row = 0; row < candidates.size(); ++row)
    {
        assert(candidateOwners[row] == 2 || candidateOwners[row] == 5);
        assert(std::fabs(candidateDistances[row] - allDistances[candidates[row]]) <= 0.01f);
        if (candidates[row] == 4)
            sawExcludedFullSurvivorNav = true;
    }
    assert(!sawExcludedFullSurvivorNav);

    // Per-target layers must reproduce the single-source fields and let a caller
    // re-resolve rows for any subset of targets without a rebuild.
    std::vector<float> layers;
    std::vector<std::uint32_t> layeredCandidates;
    std::vector<float> layeredDistances;
    std::vector<int> layeredOwners;
    assert(AnneBuildTeamNavCandidateSnapshot(
        *graph, targets, 2000.0f, blocked, survivorEyes, 250.0f,
        layeredCandidates, layeredDistances, layeredOwners, allDistances, special,
        &layers));
    assert(layeredCandidates == candidates);
    assert(layers.size() == candidates.size() * targets.size());
    std::vector<int> layerClients = {2, 5};
    std::vector<std::uint8_t> allActive = {1, 1};
    std::vector<std::uint8_t> onlyBActive = {0, 1};
    for (std::size_t row = 0; row < candidates.size(); ++row)
    {
        std::uint32_t index = candidates[row];
        float layerA = layers[row * 2 + 0];
        float layerB = layers[row * 2 + 1];
        assert(std::isfinite(layerA) == std::isfinite(fromA[index]));
        assert(std::isfinite(layerB) == std::isfinite(fromB[index]));
        if (std::isfinite(layerA))
            assert(std::fabs(layerA - fromA[index]) <= 0.01f);
        if (std::isfinite(layerB))
            assert(std::fabs(layerB - fromB[index]) <= 0.01f);

        float resolved = 0.0f;
        int resolvedOwner = 0;
        assert(AnneResolveTeamCandidateForActiveTargets(
            layers, layerClients, allActive, row, resolved, resolvedOwner));
        assert(std::fabs(resolved - candidateDistances[row]) <= 0.01f);
        assert(resolvedOwner == 2 || resolvedOwner == 5);

        bool reachableFromB = AnneResolveTeamCandidateForActiveTargets(
            layers, layerClients, onlyBActive, row, resolved, resolvedOwner);
        assert(reachableFromB == std::isfinite(fromB[index]));
        if (reachableFromB)
        {
            assert(resolvedOwner == 5);
            assert(std::fabs(resolved - fromB[index]) <= 0.01f);
        }
    }

    AnneNavSearchTarget tieLeft{0, 7};
    AnneNavSearchTarget tieRight{2, 3};
    std::vector<AnneNavSearchTarget> reversed = {tieLeft, tieRight};
    std::vector<float> tieDistances;
    std::vector<int> tieOwners;
    assert(graph->BuildReverseReachability(reversed, 2000.0f, blocked,
                                           tieDistances, special, tieOwners));
    assert(std::fabs(fromA[1] - fromB[1]) <= 0.01f);
    assert(tieOwners[1] == 3);
}

void TestCandidateOrderUsesHighGroundRank()
{
    AnneNavGraphMetadata metadata;
    metadata.mapName = "candidate_high_ground_rank_test";
    metadata.navIds = {1, 2, 3};
    metadata.centers = {0.0f, 0.0f, 0.0f,
                        400.0f, 0.0f, 0.0f,
                        600.0f, 0.0f, 200.0f};
    metadata.flowDistances = {0.0f, 100.0f, 200.0f};
    metadata.maxFlowDistance = 200.0f;
    std::vector<AnneNavGraphInputEdge> edges = {
        {1, 0, AnneNavEdgeType::Floor},
        {2, 0, AnneNavEdgeType::Floor},
    };
    std::string error;
    std::shared_ptr<AnneNavGraph> graph =
        AnneBuildNavGraph(metadata, std::move(edges), true, error);
    assert(graph && error.empty());

    std::vector<std::uint8_t> blocked(3, 0);
    std::vector<float> survivorEyes = {0.0f, 0.0f, 0.0f};
    std::vector<std::uint32_t> candidates;
    std::vector<float> rawDistances;
    std::vector<float> rankDistances;
    std::vector<float> allPathDistances;
    std::vector<std::uint8_t> specialEdges;
    assert(AnneBuildRankedNavCandidateSnapshot(
        *graph, 0, 2000.0f, blocked, survivorEyes, 250.0f,
        0.0f, 100.0f, 0.5f,
        candidates, rawDistances, rankDistances,
        allPathDistances, specialEdges));
    assert((candidates == std::vector<std::uint32_t>{2, 1}));
    assert(rawDistances[0] > rawDistances[1]);
    assert(rankDistances[0] < rankDistances[1]);

    assert(AnneBuildNavCandidateSnapshot(
        *graph, 0, 2000.0f, blocked, survivorEyes, 250.0f,
        candidates, rawDistances, allPathDistances, specialEdges));
    assert((candidates == std::vector<std::uint32_t>{1, 2}));
    assert(std::is_sorted(rawDistances.begin(), rawDistances.end()));
}

void TestTopologyIssueCompletenessAndCache()
{
    constexpr std::uint64_t baseFingerprint = 0x1020304050607080ull;
    std::vector<AnneNavGraphInputEdge> edges = {
        {0, 1, AnneNavEdgeType::Floor},
        {1, 2, AnneNavEdgeType::Ladder},
    };
    std::vector<AnneNavGraphInputEdge> reordered = {
        {1, 2, AnneNavEdgeType::Ladder},
        {0, 1, AnneNavEdgeType::Floor},
        {0, 1, AnneNavEdgeType::Floor},
    };
    std::vector<AnneNavGraphInputEdge> changed = {
        {0, 1, AnneNavEdgeType::Floor},
        {2, 1, AnneNavEdgeType::Ladder},
    };
    std::uint64_t fingerprint = AnneComputeNavTopologyFingerprint(
        baseFingerprint, edges, AnneNavTopologyIssue_None);
    assert(fingerprint == AnneComputeNavTopologyFingerprint(
        baseFingerprint, reordered, AnneNavTopologyIssue_None));
    assert(fingerprint != AnneComputeNavTopologyFingerprint(
        baseFingerprint, changed, AnneNavTopologyIssue_None));
    assert(fingerprint != AnneComputeNavTopologyFingerprint(
        baseFingerprint, edges, AnneNavTopologyIssue_DynamicElevator));
    assert(fingerprint != AnneComputeNavTopologyFingerprint(
        baseFingerprint, edges, AnneNavTopologyIssue_None, 0x1234ull));

    const std::string variantA = AnneNavGraphVariantCachePath(
        "/tmp/anne_spawn_accel/map.anvg", fingerprint);
    const std::string variantB = AnneNavGraphVariantCachePath(
        "/tmp/anne_spawn_accel/map.anvg", fingerprint + 1);
    assert(variantA != variantB);
    assert(variantA.find(".anvg") == variantA.size() - 5);
    assert(AnneNavGraphVariantCachePath("/tmp/map", fingerprint).find(".anvg") !=
           std::string::npos);

    const std::string cachePath =
        "/tmp/anne_spawn_accel_nav_graph_incomplete_test.anvg";
    AnneNavGraphMetadata metadata;
    metadata.mapName = "topology_incomplete_test";
    metadata.cachePath = cachePath;
    std::vector<AnneNavGraphInputEdge> dynamicEdges = {
        {0, 1, AnneNavEdgeType::Floor},
        {1, 2, AnneNavEdgeType::Elevator},
    };
    metadata.fingerprint = AnneComputeNavTopologyFingerprint(
        baseFingerprint, dynamicEdges, AnneNavTopologyIssue_DynamicElevator);
    metadata.topologyIssues = AnneNavTopologyIssue_DynamicElevator;
    metadata.navIds = {1, 2, 3};
    metadata.centers = {0.0f, 0.0f, 0.0f,
                        100.0f, 0.0f, 0.0f,
                        200.0f, 0.0f, 0.0f};
    metadata.flowDistances = {0.0f, 100.0f, 200.0f};
    metadata.maxFlowDistance = 200.0f;

    std::string error;
    std::shared_ptr<AnneNavGraph> graph =
        AnneBuildNavGraph(metadata, dynamicEdges, true, error);
    assert(graph && error.empty());
    assert(graph->complete);
    assert(graph->hasElevatorEdges);
    assert(graph->topologyIssues == AnneNavTopologyIssue_DynamicElevator);

    std::vector<std::uint8_t> blocked(3, 0);
    std::vector<float> survivorEyes = {10000.0f, 10000.0f, 10000.0f};
    std::vector<std::uint32_t> candidates;
    std::vector<float> candidatePathDistances;
    std::vector<float> allPathDistances;
    std::vector<std::uint8_t> specialEdges;
    assert(AnneBuildNavCandidateSnapshot(
        *graph, 2, 1000.0f, blocked, survivorEyes, 250.0f,
        candidates, candidatePathDistances, allPathDistances, specialEdges));
    assert((candidates == std::vector<std::uint32_t>{2, 1, 0}));
    assert(candidatePathDistances[0] < candidatePathDistances[1]
        && candidatePathDistances[1] < candidatePathDistances[2]);
    assert(AnneSaveNavGraph(*graph, cachePath, error));

    std::shared_ptr<AnneNavGraph> loaded = AnneLoadNavGraph(metadata, error);
    assert(loaded && loaded->complete);
    assert(loaded->topologyIssues == AnneNavTopologyIssue_DynamicElevator);

    const std::uint32_t fatalIssues[] = {
        AnneNavTopologyIssue_UnknownArea,
        AnneNavTopologyIssue_InvalidFloorStorage,
        AnneNavTopologyIssue_InvalidLadderStorage,
        AnneNavTopologyIssue_DynamicElevator | AnneNavTopologyIssue_UnknownArea,
    };
    for (std::uint32_t issues : fatalIssues)
    {
        AnneNavGraphMetadata fatalMetadata = metadata;
        fatalMetadata.topologyIssues = issues;
        fatalMetadata.fingerprint = AnneComputeNavTopologyFingerprint(
            baseFingerprint, edges, issues);
        std::shared_ptr<AnneNavGraph> fatalGraph =
            AnneBuildNavGraph(fatalMetadata, edges, true, error);
        assert(fatalGraph && !fatalGraph->complete);
    }

    AnneNavGraphMetadata unresolvedEntityMetadata = metadata;
    unresolvedEntityMetadata.topologyIssues =
        AnneNavTopologyIssue_DynamicElevator |
        AnneNavTopologyIssue_UnresolvedDynamicElevator;
    unresolvedEntityMetadata.fingerprint = AnneComputeNavTopologyFingerprint(
        baseFingerprint, dynamicEdges, unresolvedEntityMetadata.topologyIssues);
    std::shared_ptr<AnneNavGraph> unresolvedEntityGraph = AnneBuildNavGraph(
        unresolvedEntityMetadata, dynamicEdges, true, error);
    assert(unresolvedEntityGraph && unresolvedEntityGraph->complete);

    AnneNavGraphMetadata staleMetadata = metadata;
    staleMetadata.fingerprint++;
    assert(!AnneLoadNavGraph(staleMetadata, error));
    std::remove(cachePath.c_str());
}

void TestGenericTopologyVariantCachesCoexist()
{
    namespace fs = std::filesystem;
    fs::path root = fs::temp_directory_path() /
        ("anne_spawn_accel_variants_" + std::to_string(
            std::chrono::steady_clock::now().time_since_epoch().count()));
    fs::path basePath = root / "dynamic_map.anvg";

    AnneNavGraphMetadata metadata;
    metadata.mapName = "dynamic_map";
    metadata.baseCachePath = basePath.string();
    metadata.navIds = {1, 2, 3};
    metadata.centers = {0.0f, 0.0f, 0.0f,
                        100.0f, 0.0f, 0.0f,
                        200.0f, 0.0f, 0.0f};
    metadata.flowDistances = {0.0f, 100.0f, 200.0f};
    metadata.maxFlowDistance = 200.0f;
    std::vector<AnneNavGraphInputEdge> edgesA = {
        {0, 1, AnneNavEdgeType::Floor},
    };
    std::vector<AnneNavGraphInputEdge> edgesB = {
        {1, 2, AnneNavEdgeType::Floor},
    };

    constexpr std::uint64_t baseFingerprint = 0x1234567890abcdefull;
    AnneNavGraphMetadata metadataA = metadata;
    metadataA.fingerprint = AnneComputeNavTopologyFingerprint(
        baseFingerprint, edgesA, AnneNavTopologyIssue_None);
    metadataA.topologyIssues = AnneNavTopologyIssue_None;
    metadataA.cachePath = AnneNavGraphVariantCachePath(
        metadataA.baseCachePath, metadataA.fingerprint);
    AnneNavGraphMetadata metadataB = metadata;
    metadataB.fingerprint = AnneComputeNavTopologyFingerprint(
        baseFingerprint, edgesB, AnneNavTopologyIssue_None);
    metadataB.topologyIssues = AnneNavTopologyIssue_None;
    metadataB.cachePath = AnneNavGraphVariantCachePath(
        metadataB.baseCachePath, metadataB.fingerprint);

    std::string error;
    std::shared_ptr<AnneNavGraph> graphA =
        AnneBuildNavGraph(metadataA, edgesA, true, error);
    std::shared_ptr<AnneNavGraph> graphB =
        AnneBuildNavGraph(metadataB, edgesB, true, error);
    assert(graphA && graphA->complete && graphB && graphB->complete);
    assert(AnneSaveNavGraph(*graphA, metadataA.cachePath, error));
    assert(AnneSaveNavGraph(*graphB, metadataB.cachePath, error));
    assert(metadataA.cachePath != metadataB.cachePath);
    assert(fs::is_regular_file(metadataA.cachePath));
    assert(fs::is_regular_file(metadataB.cachePath));
    std::shared_ptr<AnneNavGraph> loadedAFirst = AnneLoadNavGraph(metadataA, error);
    std::shared_ptr<AnneNavGraph> loadedB = AnneLoadNavGraph(metadataB, error);
    std::shared_ptr<AnneNavGraph> loadedASecond = AnneLoadNavGraph(metadataA, error);
    assert(loadedAFirst && loadedB && loadedASecond);
    assert(loadedAFirst->complete && loadedB->complete && loadedASecond->complete);
    assert(loadedAFirst->fingerprint == loadedASecond->fingerprint);
    assert(loadedAFirst->edges == loadedASecond->edges);
    assert(loadedAFirst->fingerprint != loadedB->fingerprint);
    fs::remove_all(root);
}

void TestCacheIoLifecycle()
{
    namespace fs = std::filesystem;
    fs::path root = fs::temp_directory_path() /
        ("anne_spawn_accel_cache_io_" + std::to_string(
            std::chrono::steady_clock::now().time_since_epoch().count()));
    fs::path cachePath = root / "nested" / "cache.anvg";

    AnneNavGraphMetadata metadata;
    metadata.mapName = "cache_io_test";
    metadata.cachePath = cachePath.string();
    metadata.fingerprint = 0x778899aabbccddeeull;
    metadata.navIds = {10, 20};
    metadata.centers = {0.0f, 0.0f, 0.0f,
                        100.0f, 0.0f, 0.0f};
    metadata.flowDistances = {0.0f, 100.0f};
    metadata.maxFlowDistance = 100.0f;
    std::vector<AnneNavGraphInputEdge> edges = {
        {0, 1, AnneNavEdgeType::Floor},
    };

    std::string error = "stale error";
    std::shared_ptr<AnneNavGraph> graph =
        AnneBuildNavGraph(metadata, std::move(edges), true, error);
    assert(graph);
    error = "stale error";
    assert(AnneSaveNavGraph(*graph, cachePath.string(), error));
    assert(error.empty() && fs::is_regular_file(cachePath));

    fs::path blockingParent = root / "not_a_directory";
    {
        std::ofstream marker(blockingParent);
        marker << "keep";
    }
    std::string temporaryPath;
    assert(!AnneStageNavGraphCache(
        *graph, (blockingParent / "cache.anvg").string(), temporaryPath, error));
    assert(error.find("stage=prepare_parent") != std::string::npos);
    assert(fs::is_regular_file(blockingParent));

    fs::path publishTarget = root / "existing_directory";
    fs::create_directory(publishTarget);
    assert(AnneStageNavGraphCache(
        *graph, publishTarget.string(), temporaryPath, error));
    assert(!AnnePublishNavGraphCache(
        temporaryPath, publishTarget.string(), error));
    assert(error.find("stage=publish") != std::string::npos);
    assert(fs::is_directory(publishTarget));
    assert(!fs::exists(temporaryPath));

    fs::remove_all(root);
}

long Percentile(std::vector<long> values, double percentile)
{
    assert(!values.empty());
    std::sort(values.begin(), values.end());
    std::size_t index = static_cast<std::size_t>(
        std::ceil(static_cast<double>(values.size()) * percentile));
    if (index > 0)
        --index;
    return values[std::min(index, values.size() - 1)];
}
void TestIneligibleAttributesTransitButDoNotSpawn()
{
    AnneNavGraphMetadata metadata;
    metadata.mapName = "ineligible_attr_test";
    metadata.navIds = {10, 20, 30, 40, 50};
    metadata.centers = {
        0.0f, 0.0f, 0.0f,      // 0: target
        300.0f, 0.0f, 0.0f,    // 1: CROUCH bridge
        600.0f, 0.0f, 0.0f,    // 2: valid beyond CROUCH
        900.0f, 0.0f, 0.0f,    // 3: MOB_ONLY
        1200.0f, 0.0f, 0.0f,   // 4: TANK_ONLY
    };
    metadata.flowDistances = {0.0f, 300.0f, 600.0f, 900.0f, 1200.0f};
    metadata.areaAttributes = {0u, 0x1u, 0u, 0x20000u, 0x10000u};
    metadata.maxFlowDistance = 1200.0f;
    std::vector<AnneNavGraphInputEdge> edges = {
        {1, 0, AnneNavEdgeType::Floor},
        {2, 1, AnneNavEdgeType::Floor},
        {3, 2, AnneNavEdgeType::Floor},
        {4, 3, AnneNavEdgeType::Floor},
    };
    std::string error;
    std::shared_ptr<AnneNavGraph> graph =
        AnneBuildNavGraph(metadata, std::move(edges), true, error);
    assert(graph && error.empty());

    std::vector<std::uint8_t> blocked(5, 0);
    std::vector<float> survivorEyes = {0.0f, 0.0f, 64.0f};
    std::vector<std::uint32_t> candidates;
    std::vector<float> candDists;
    std::vector<float> allDists;
    std::vector<std::uint8_t> special;
    assert(AnneBuildNavCandidateSnapshot(
        *graph, 0, 3000.0f, blocked, survivorEyes, 250.0f,
        candidates, candDists, allDists, special));
    assert(candidates.size() == 1 && candidates[0] == 2);
    assert(std::fabs(candDists[0] - 600.0f) <= 0.01f);

    std::vector<AnneNavSearchTarget> targets = {{0, 1}};
    std::vector<int> owners;
    std::vector<float> perTarget;
    std::vector<std::vector<float>> distLayers;
    std::vector<std::vector<std::uint8_t>> specialLayers;
    assert(AnneBuildTeamNavCandidateSnapshot(
        *graph, targets, 3000.0f, blocked, survivorEyes, 250.0f,
        candidates, candDists, owners, allDists, special,
        &perTarget, &distLayers, &specialLayers));
    assert(candidates.size() == 1 && candidates[0] == 2);
    assert(distLayers.size() == 1 && distLayers[0].size() == 5);
    assert(specialLayers.size() == 1 && specialLayers[0].size() == 5);
    assert(std::fabs(distLayers[0][2] - 600.0f) <= 0.01f);
    assert(specialLayers[0][2] == 0);

    // Archived versions opt out of the attribute filter and get the full pool back.
    std::vector<float> rankDists;
    assert(AnneBuildRankedNavCandidateSnapshot(
        *graph, 0, 3000.0f, blocked, survivorEyes, 250.0f, 0.0f, 0.0f, 1.0f,
        candidates, candDists, rankDists, allDists, special, false));
    assert((candidates == std::vector<std::uint32_t>{1, 2, 3, 4}));
    assert(AnneBuildTeamNavCandidateSnapshot(
        *graph, targets, 3000.0f, blocked, survivorEyes, 250.0f,
        candidates, candDists, owners, allDists, special,
        &perTarget, &distLayers, &specialLayers, false));
    assert((candidates == std::vector<std::uint32_t>{1, 2, 3, 4}));
}

bool VectorVisibilityCallback(std::uint32_t areaIndex, void *userData)
{
    const auto *vis = static_cast<const std::vector<std::uint8_t> *>(userData);
    return vis && areaIndex < vis->size() && (*vis)[areaIndex] != 0;
}

void TestSurvivorNavFieldMultiFloorPickNearest()
{
    AnneNavGraphMetadata metadata;
    metadata.mapName = "survivor_nav_field_multifloor_test";
    metadata.navIds = {100, 101, 102, 103, 104, 105, 106};
    metadata.centers = {
        0.0f, 0.0f, 0.0f,       // 0: infected on ground floor
        500.0f, 0.0f, 0.0f,     // 1: ground corridor
        1000.0f, 0.0f, 0.0f,    // 2: ladder bottom
        1000.0f, 0.0f, 180.0f,  // 3: ladder top (2nd floor)
        0.0f, 0.0f, 180.0f,     // 4: survivor A directly above infected (180u Euclid, 2180u Nav!)
        600.0f, 0.0f, 0.0f,     // 5: survivor B & D on ground floor (600u Euclid & 600u Nav)
        200.0f, 200.0f, 0.0f,   // 6: survivor C behind blocked door
    };
    metadata.flowDistances = {0.0f, 500.0f, 1000.0f, 1180.0f, 2180.0f, 600.0f, 280.0f};
    metadata.maxFlowDistance = 2500.0f;
    std::vector<AnneNavGraphInputEdge> edges = {
        {0, 1, AnneNavEdgeType::Floor},
        {1, 0, AnneNavEdgeType::Floor},
        {1, 2, AnneNavEdgeType::Floor},
        {2, 1, AnneNavEdgeType::Floor},
        {2, 3, AnneNavEdgeType::Ladder},
        {3, 2, AnneNavEdgeType::Ladder},
        {3, 4, AnneNavEdgeType::Floor},
        {4, 3, AnneNavEdgeType::Floor},
        {0, 5, AnneNavEdgeType::Floor},
        {5, 0, AnneNavEdgeType::Floor},
        {0, 6, AnneNavEdgeType::Floor},
        {6, 0, AnneNavEdgeType::Floor},
    };
    std::string error;
    std::shared_ptr<AnneNavGraph> graph =
        AnneBuildNavGraph(metadata, std::move(edges), true, error);
    assert(graph && error.empty());

    // Z-aware nearest-area lookup must distinguish ground floor from 2nd floor directly above.
    std::uint32_t nearestGround = 999;
    std::uint32_t nearestUpper = 999;
    assert(graph->FindNearestAreaIndex(10.0f, 0.0f, 10.0f, nearestGround));
    assert(nearestGround == 0);
    assert(graph->FindNearestAreaIndex(10.0f, 0.0f, 190.0f, nearestUpper));
    assert(nearestUpper == 4);

    // Block node 6 (closed door).
    std::vector<std::uint8_t> blocked = {0, 0, 0, 0, 0, 0, 1};
    std::vector<AnneNavSearchTarget> survivors = {
        {4, 2}, // Survivor A on 2nd floor
        {5, 5}, // Survivor B on ground floor
        {6, 7}, // Survivor C behind blocked area
        {5, 9}, // Survivor D sharing area 5 with Survivor B (layer deduplication)
    };

    AnneSurvivorNavField field;
    assert(AnneBuildSurvivorNavField(*graph, survivors, 12000.0f, blocked, field));
    // Survivors B & D share area 5, so 4 survivors need only 3 unique area layers.
    assert(field.distances.size() == 3);

    float distA = -1.0f;
    float distB = -1.0f;
    float distC = -1.0f;
    float distD = -1.0f;
    assert(field.GetDistance(0, 2, distA));
    assert(std::fabs(distA - 2180.0f) <= 0.1f);
    assert(field.GetDistance(0, 5, distB));
    assert(std::fabs(distB - 600.0f) <= 0.1f);
    assert(field.GetDistance(0, 9, distD));
    assert(std::fabs(distD - 600.0f) <= 0.1f);
    assert(!field.GetDistance(0, 7, distC));

    // O(1) selection picks ground-floor survivor 5 (600u Nav) over 2nd-floor survivor 2 (180u Euclid / 2180u Nav).
    const int candidatesAll[] = {2, 7, 5};
    float pickedDist = -1.0f;
    int picked = field.PickNearest(0, candidatesAll, 3, pickedDist);
    assert(picked == 5);
    assert(std::fabs(pickedDist - 600.0f) <= 0.1f);

    // When only 2nd-floor survivor 2 and blocked survivor 7 remain, picks reachable survivor 2.
    const int candidatesUpper[] = {7, 2};
    picked = field.PickNearest(0, candidatesUpper, 2, pickedDist);
    assert(picked == 2);
    assert(std::fabs(pickedDist - 2180.0f) <= 0.1f);
}

void TestTacticalWaypointFireCrosshairAndRoofDrop()
{
    // Subtest A & B: Fire avoidance (+5000) & survivor visibility + 35-deg crosshair flank (x2.5..x4.0).
    {
        AnneNavGraphMetadata metadata;
        metadata.mapName = "tactical_waypoint_fire_flank_test";
        metadata.navIds = {1, 2, 3, 4};
        metadata.centers = {
            0.0f, 0.0f, 0.0f,     // 0: start
            300.0f, 0.0f, 0.0f,   // 1: direct lane
            300.0f, 320.0f, 0.0f, // 2: blind flank corridor
            600.0f, 0.0f, 0.0f,   // 3: survivor goal
        };
        metadata.flowDistances = {0.0f, 300.0f, 320.0f, 600.0f};
        metadata.maxFlowDistance = 600.0f;
        std::vector<AnneNavGraphInputEdge> edges = {
            {0, 1, AnneNavEdgeType::Floor},
            {1, 3, AnneNavEdgeType::Floor},
            {0, 2, AnneNavEdgeType::Floor},
            {2, 3, AnneNavEdgeType::Floor},
        };
        std::string error;
        std::shared_ptr<AnneNavGraph> graph =
            AnneBuildNavGraph(metadata, std::move(edges), true, error);
        assert(graph && error.empty());

        std::vector<std::uint8_t> blocked(4, 0);
        std::vector<std::uint8_t> allBlind = {0, 0, 0, 0};
        std::vector<AnneTacticalSurvivorInfo> noSurvivors;
        std::vector<AnneFireHazard> noFires;
        float outPos[3] = {};
        std::uint32_t outArea = 999;

        // Baseline: direct lane wins when clear.
        assert(AnneComputeTacticalWaypoint(
            *graph, 0, 3, AnneTacticalRole_Boomer, blocked,
            VectorVisibilityCallback, &allBlind, noSurvivors, noFires,
            outPos, &outArea));
        assert(outArea == 1);

        // Active fire on direct lane (+5000): must detour via flank node 2.
        std::vector<AnneFireHazard> directFire = {{300.0f, 0.0f, 0.0f}};
        assert(AnneComputeTacticalWaypoint(
            *graph, 0, 3, AnneTacticalRole_Tank, blocked,
            VectorVisibilityCallback, &allBlind, noSurvivors, directFire,
            outPos, &outArea));
        assert(outArea == 2);
        assert(std::fabs(outPos[1] - 320.0f) <= 0.1f);

        // Fire far above on another floor (dz=300 > 128) must not block ground lane.
        std::vector<AnneFireHazard> upperFloorFire = {{300.0f, 0.0f, 300.0f}};
        assert(AnneComputeTacticalWaypoint(
            *graph, 0, 3, AnneTacticalRole_Tank, blocked,
            VectorVisibilityCallback, &allBlind, noSurvivors, upperFloorFire,
            outPos, &outArea));
        assert(outArea == 1);

        // Survivor at goal aiming straight down direct lane (-X) with direct lane visible:
        // visible + 35-deg crosshair cone (x4.0 Boomer / x3.2 Tank) routes via blind flank 2.
        std::vector<std::uint8_t> directVisible = {0, 1, 0, 1};
        std::vector<AnneTacticalSurvivorInfo> aimingSurvivors = {{
            1, 3, 600.0f, 0.0f, 64.0f, -1.0f, 0.0f, 0.0f, 0.0f
        }};
        assert(AnneComputeTacticalWaypoint(
            *graph, 0, 3, AnneTacticalRole_Boomer, blocked,
            VectorVisibilityCallback, &directVisible, aimingSurvivors, noFires,
            outPos, &outArea));
        assert(outArea == 2);

        assert(AnneComputeTacticalWaypoint(
            *graph, 0, 3, AnneTacticalRole_Tank, blocked,
            VectorVisibilityCallback, &directVisible, aimingSurvivors, noFires,
            outPos, &outArea));
        assert(outArea == 2);

        // If direct lane is completely blind (behind wall), aiming direction alone must not penalize it.
        assert(AnneComputeTacticalWaypoint(
            *graph, 0, 3, AnneTacticalRole_Boomer, blocked,
            VectorVisibilityCallback, &allBlind, aimingSurvivors, noFires,
            outPos, &outArea));
        assert(outArea == 1);
    }

    // Subtest C: High-ground roof drop (x0.65) preference for rooftop drop roles.
    {
        AnneNavGraphMetadata metadata;
        metadata.mapName = "tactical_waypoint_roof_drop_test";
        metadata.navIds = {10, 20, 30, 40};
        metadata.centers = {
            0.0f, 0.0f, 0.0f,     // 0: start
            300.0f, 0.0f, 0.0f,   // 1: ground route (cost 300 + 300 = 600)
            300.0f, 0.0f, 160.0f, // 2: rooftop (340*0.80 + 340*0.65 = 493 < 600)
            600.0f, 0.0f, 0.0f,   // 3: target on street below roof
        };
        metadata.flowDistances = {0.0f, 300.0f, 300.0f, 600.0f};
        metadata.maxFlowDistance = 600.0f;
        std::vector<AnneNavGraphInputEdge> edges = {
            {0, 1, AnneNavEdgeType::Floor},
            {1, 3, AnneNavEdgeType::Floor},
            {0, 2, AnneNavEdgeType::Ladder},
            {2, 3, AnneNavEdgeType::Floor}, // one-way roof drop
        };
        std::string error;
        std::shared_ptr<AnneNavGraph> graph =
            AnneBuildNavGraph(metadata, std::move(edges), true, error);
        assert(graph && error.empty());

        std::vector<std::uint8_t> blocked(4, 0);
        std::vector<std::uint8_t> allBlind(4, 0);
        std::vector<AnneTacticalSurvivorInfo> survivors = {{
            1, 3, 600.0f, 0.0f, 64.0f, 1.0f, 0.0f, 0.0f, 0.0f
        }};
        std::vector<AnneFireHazard> noFires;
        float outPos[3] = {};
        std::uint32_t outArea = 999;

        assert(AnneComputeTacticalWaypoint(
            *graph, 0, 3, AnneTacticalRole_Boomer, blocked,
            VectorVisibilityCallback, &allBlind, survivors, noFires,
            outPos, &outArea));
        assert(outArea == 2);
        assert(std::fabs(outPos[2] - 160.0f) <= 0.1f);
    }
}

void TestTacticalAmbushSpotHidingAndBlindFallback()
{
    AnneNavGraphMetadata metadata;
    metadata.mapName = "tactical_ambush_hiding_spot_test";
    metadata.navIds = {1, 2, 3, 4, 5};
    metadata.centers = {
        0.0f, 0.0f, 0.0f,       // 0: infected start
        400.0f, 0.0f, 0.0f,     // 1: visible open area in crosshair
        350.0f, 250.0f, 0.0f,   // 2: blind ground corner with IN_COVER HidingSpot
        350.0f, -250.0f, 180.0f,// 3: blind rooftop with IDEAL_SNIPER HidingSpot
        800.0f, 0.0f, 0.0f,     // 4: survivor position
    };
    metadata.flowDistances = {0.0f, 400.0f, 400.0f, 400.0f, 800.0f};
    metadata.maxFlowDistance = 800.0f;
    metadata.hidingSpots = {
        {1, 405.0f, 0.0f, 0.0f, kHidingSpotExposed},
        {2, 365.0f, 260.0f, 0.0f, kHidingSpotInCover},
        {3, 360.0f, -240.0f, 180.0f, kHidingSpotIdealSniper | kHidingSpotInCover},
    };
    std::vector<AnneNavGraphInputEdge> edges = {
        {0, 1, AnneNavEdgeType::Floor},
        {0, 2, AnneNavEdgeType::Floor},
        {0, 3, AnneNavEdgeType::Ladder},
        {1, 4, AnneNavEdgeType::Floor},
        {2, 4, AnneNavEdgeType::Floor},
        {3, 4, AnneNavEdgeType::Floor},
    };
    std::string error;
    std::shared_ptr<AnneNavGraph> graph =
        AnneBuildNavGraph(metadata, edges, true, error);
    assert(graph && error.empty());
    assert(graph->hidingSpots.size() == 3);
    assert(graph->areaHidingOffsets.size() == 6);

    std::vector<std::uint8_t> blocked(5, 0);
    std::vector<std::uint8_t> visible = {0, 1, 0, 0, 1};
    std::vector<AnneTacticalSurvivorInfo> survivors = {{
        1, 4, 800.0f, 0.0f, 64.0f, -1.0f, 0.0f, 0.0f, 0.0f
    }};
    AnneSurvivorNavField field;
    assert(AnneBuildSurvivorNavField(*graph, {{4, 1}}, 4000.0f, blocked, field));

    // Ranged vantage role (Smoker) picks blind elevated IDEAL_SNIPER HidingSpot on area 3.
    float outPos[3] = {};
    std::uint32_t outArea = 999;
    assert(AnneFindTacticalAmbushSpot(
        *graph, 0, AnneTacticalRole_Smoker, 250.0f, 800.0f,
        blocked, VectorVisibilityCallback, &visible, survivors, &field,
        outPos, &outArea));
    assert(outArea == 3);
    assert(std::fabs(outPos[0] - 360.0f) <= 0.1f &&
           std::fabs(outPos[1] - (-240.0f)) <= 0.1f &&
           std::fabs(outPos[2] - 180.0f) <= 0.1f);

    // When rooftop area 3 is blocked, picks blind IN_COVER HidingSpot on area 2 (never visible area 1).
    blocked[3] = 1;
    assert(AnneFindTacticalAmbushSpot(
        *graph, 0, AnneTacticalRole_Boomer, 250.0f, 800.0f,
        blocked, VectorVisibilityCallback, &visible, survivors, &field,
        outPos, &outArea));
    assert(outArea == 2);
    assert(std::fabs(outPos[0] - 365.0f) <= 0.1f &&
           std::fabs(outPos[1] - 260.0f) <= 0.1f);

    // Fallback without .nav HidingSpots: still prefers blind area center over visible area 1.
    metadata.hidingSpots.clear();
    std::shared_ptr<AnneNavGraph> fallbackGraph =
        AnneBuildNavGraph(metadata, edges, true, error);
    assert(fallbackGraph && fallbackGraph->hidingSpots.empty());
    assert(AnneFindTacticalAmbushSpot(
        *fallbackGraph, 0, AnneTacticalRole_Spitter, 250.0f, 800.0f,
        blocked, VectorVisibilityCallback, &visible, survivors, nullptr,
        outPos, &outArea));
    assert(outArea == 2);
    assert(std::fabs(outPos[0] - 350.0f) <= 0.1f &&
           std::fabs(outPos[1] - 250.0f) <= 0.1f);
}
}

int main()
{
    TestPackedBlockedBits();
    TestDirectedReachability();
    TestCandidateOrderUsesDirectedPath();
    TestMultiSourceDistanceAndOwnerEqualsMinSingleSource();
    TestCandidateOrderUsesHighGroundRank();
    TestTopologyIssueCompletenessAndCache();
    TestGenericTopologyVariantCachesCoexist();
    TestCacheIoLifecycle();
    TestIneligibleAttributesTransitButDoNotSpawn();
    TestSurvivorNavFieldMultiFloorPickNearest();
    TestTacticalWaypointFireCrosshairAndRoofDrop();
    TestTacticalAmbushSpotHidingAndBlindFallback();
    constexpr std::uint32_t areaCount = 10000;
    constexpr std::uint32_t edgesPerArea = 6;
    const std::string cachePath = "/tmp/anne_spawn_accel_nav_graph_test.anvg";

    AnneNavGraphMetadata metadata;
    metadata.mapName = "nav_graph_test";
    metadata.cachePath = cachePath;
    metadata.fingerprint = 0x123456789abcdef0ull;
    metadata.navIds.reserve(areaCount);
    metadata.centers.reserve(areaCount * 3);
    metadata.flowDistances.reserve(areaCount);
    metadata.maxFlowDistance = static_cast<float>(areaCount) * 10.0f;
    for (std::uint32_t i = 0; i < areaCount; ++i)
    {
        metadata.navIds.push_back(i + 1);
        metadata.centers.push_back(static_cast<float>(i % 100) * 32.0f);
        metadata.centers.push_back(static_cast<float>(i / 100) * 32.0f);
        metadata.centers.push_back(0.0f);
        metadata.flowDistances.push_back(static_cast<float>(i) * 10.0f);
    }
    metadata.flowDistances[5000] = -1.0f;

    std::vector<AnneNavGraphInputEdge> inputEdges;
    inputEdges.reserve(areaCount * edgesPerArea);
    for (std::uint32_t from = 0; from < areaCount; ++from)
    {
        for (std::uint32_t step = 1; step <= edgesPerArea; ++step)
        {
            inputEdges.push_back(
                {from, (from + step) % areaCount, AnneNavEdgeType::Floor});
        }
    }

    std::string error;
    std::shared_ptr<AnneNavGraph> graph =
        AnneBuildNavGraph(metadata, std::move(inputEdges), true, error);
    assert(graph && error.empty());
    assert(graph->navIds.size() == areaCount);
    assert(graph->edges.size() == areaCount * edgesPerArea);
    assert(graph->resolvedFlowDistances.size() == areaCount);
    assert(graph->resolvedFlowDistances[5000] >= 0.0f);
    assert(AnneSaveNavGraph(*graph, cachePath, error));

    std::ifstream cache(cachePath, std::ios::binary | std::ios::ate);
    assert(cache);
    std::streamsize cacheBytes = cache.tellg();
    cache.close();

    auto loadStart = std::chrono::steady_clock::now();
    std::shared_ptr<AnneNavGraph> loaded = AnneLoadNavGraph(metadata, error);
    auto loadMicros = std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::steady_clock::now() - loadStart).count();
    assert(loaded && loaded->edges.size() == graph->edges.size());
    assert(loaded->resolvedFlowDistances[5000] == graph->resolvedFlowDistances[5000]);

    std::vector<std::uint8_t> blocked(areaCount, 0);
    std::vector<float> distances;
    std::vector<std::uint8_t> special;
    assert(loaded->BuildReverseReachability(0, 1000000.0f, blocked,
                                            distances, special));
    assert(distances.size() == areaCount && distances[0] == 0.0f);

    const std::uint32_t targetIndex = 5050;
    std::vector<float> survivorEyes;
    for (std::uint32_t survivorIndex : {targetIndex, 100u, 2500u, 9900u})
    {
        std::size_t center = static_cast<std::size_t>(survivorIndex) * 3;
        survivorEyes.push_back(loaded->centers[center]);
        survivorEyes.push_back(loaded->centers[center + 1]);
        survivorEyes.push_back(loaded->centers[center + 2]);
    }

    std::vector<std::uint32_t> candidates;
    std::vector<float> candidatePathDistances;
    assert(AnneBuildNavCandidateSnapshot(
        *loaded, targetIndex, 1000000.0f, blocked, survivorEyes, 250.0f,
        candidates, candidatePathDistances, distances, special));
    assert(candidates.size() == candidatePathDistances.size() && !candidates.empty());
    assert(std::is_sorted(candidatePathDistances.begin(), candidatePathDistances.end()));
    for (std::uint32_t candidate : candidates)
    {
        std::size_t center = static_cast<std::size_t>(candidate) * 3;
        for (std::size_t survivor = 0; survivor < survivorEyes.size() / 3; ++survivor)
        {
            float dx = loaded->centers[center] - survivorEyes[survivor * 3];
            float dy = loaded->centers[center + 1] - survivorEyes[survivor * 3 + 1];
            float dz = loaded->centers[center + 2] - survivorEyes[survivor * 3 + 2];
            assert(dx * dx + dy * dy + dz * dz >= 250.0f * 250.0f);
        }
        assert(std::isfinite(distances[candidate]));
    }

    constexpr int benchmarkRuns = 200;
    std::vector<long> candidateBuildMicros;
    std::vector<long> rankedCandidateBuildMicros;
    candidateBuildMicros.reserve(benchmarkRuns);
    rankedCandidateBuildMicros.reserve(benchmarkRuns);
    std::vector<float> candidateRankDistances;
    for (int run = 0; run < benchmarkRuns; ++run)
    {
        auto start = std::chrono::steady_clock::now();
        assert(AnneBuildNavCandidateSnapshot(
            *loaded, targetIndex, 1000000.0f, blocked, survivorEyes, 250.0f,
            candidates, candidatePathDistances, distances, special));
        candidateBuildMicros.push_back(
            std::chrono::duration_cast<std::chrono::microseconds>(
                std::chrono::steady_clock::now() - start).count());

        start = std::chrono::steady_clock::now();
        assert(AnneBuildRankedNavCandidateSnapshot(
            *loaded, targetIndex, 1000000.0f, blocked, survivorEyes, 250.0f,
            -200.0f, 64.0f, 0.5f,
            candidates, candidatePathDistances, candidateRankDistances,
            distances, special));
        rankedCandidateBuildMicros.push_back(
            std::chrono::duration_cast<std::chrono::microseconds>(
                std::chrono::steady_clock::now() - start).count());
    }

    std::cout << "areas=" << loaded->navIds.size()
              << " edges=" << loaded->edges.size()
              << " cache_bytes=" << cacheBytes
              << " warm_load_us=" << loadMicros << '\n';
    std::cout << "candidate_build_us runs=" << benchmarkRuns
              << " p50=" << Percentile(candidateBuildMicros, 0.50)
              << " p95=" << Percentile(candidateBuildMicros, 0.95)
              << " max=" << Percentile(candidateBuildMicros, 1.00)
              << " candidates=" << candidates.size() << '\n';
    std::cout << "ranked_candidate_build_us runs=" << benchmarkRuns
              << " p50=" << Percentile(rankedCandidateBuildMicros, 0.50)
              << " p95=" << Percentile(rankedCandidateBuildMicros, 0.95)
              << " max=" << Percentile(rankedCandidateBuildMicros, 1.00)
              << " candidates=" << candidates.size() << '\n';
    std::remove(cachePath.c_str());
    return 0;
}
