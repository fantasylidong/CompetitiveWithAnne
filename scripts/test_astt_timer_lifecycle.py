#!/usr/bin/env python3
"""Exercise ASTT timer termination and map cleanup using production bodies."""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "addons/sourcemod/scripting/optional/AnneHappy/l4d2_Anne_stuck_tank_teleport.sp").read_text()


def function(name):
    start = re.search(rf"^(?:public|static) (?:void|Action) {name}\(", source, re.M).start()
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return (
        source[start:end]
        .replace("public ", "")
        .replace("const char[] ", "const char* ")
        .replace("delete g_hTimerRusher;", "DeleteTimer(g_hTimerRusher);")
    )


# Ensure no bare IsValidSurvivor() calls remain outside IsAliveSurvivor().
bare_survivor_calls = re.findall(r"\bIsValidSurvivor\s*\(", source)
assert len(bare_survivor_calls) == 1 and "return IsValidSurvivor(client) && IsPlayerAlive(client);" in source, (
    f"Expected IsValidSurvivor to be wrapped solely inside IsAliveSurvivor, found {len(bare_survivor_calls)} calls"
)

# The early stop paths are independent of the survivor-distance calculations.
callback = function("Timer_CheckRusher").split("    if (L4D_IsMissionFinalMap())", 1)[0]
callback += "    return Plugin_Continue;\n}\n"
host = r'''
#include <cassert>
#include <cstdio>
using Handle = int;
using Action = int;
using Address = int;
constexpr int null = 0, Address_Null = 0, Plugin_Stop = 0, Plugin_Continue = 1, MaxClients = 4, MAXPLAYERS = 4;
enum SearchStage {
    SearchStage_Idle = 0,
    SearchStage_FindDoor,
    SearchStage_Doorstep,
    SearchStage_NearRandom
};
enum SearchReason {
    SearchReason_None = 0,
    SearchReason_Stuck,
    SearchReason_Rusher
};
bool g_bEnabled, g_bSuccessTeleport;
int g_iTanksCount, g_iRushTimes[MAXPLAYERS + 1], g_iStuckTimes[MAXPLAYERS + 1];
float g_LastPos[MAXPLAYERS + 1][3];
Handle g_hTimerRusher, g_hTimerUpdateTankCount, g_hTimerTank[MAXPLAYERS + 1];
bool g_bTeleportPending[MAXPLAYERS + 1];
SearchStage g_SearchStage[MAXPLAYERS + 1];
SearchReason g_SearchReason[MAXPLAYERS + 1];
int g_SearchTankUserId[MAXPLAYERS + 1], g_SearchTargetUserId[MAXPLAYERS + 1];
float g_SearchAnchorPos[MAXPLAYERS + 1][3], g_SearchDoorPos[MAXPLAYERS + 1][3];
float g_SearchDoorBestDist[MAXPLAYERS + 1], g_SearchDoorThreshold[MAXPLAYERS + 1];
int g_SearchRingIdx[MAXPLAYERS + 1], g_SearchAngleIdx[MAXPLAYERS + 1], g_SearchAttempt[MAXPLAYERS + 1];
int g_iActiveSearchCount, g_iSearchGeneration, g_iSearchRoundRobin;
bool g_bSearchFrameScheduled;
int g_iSnapTick, g_SnapSurCount, g_SnapSurClients[MAXPLAYERS + 1], g_SnapSurNavId[MAXPLAYERS + 1];
bool g_SnapSurIncap[MAXPLAYERS + 1];
Address g_SnapSurNavArea[MAXPLAYERS + 1];
bool active[16];
int deletes;
void DeleteTimer(Handle timer) {
    if (!timer) return;
    assert(active[timer]); // The native rejects an already-expired handle.
    active[timer] = false;
    ++deletes;
}
'''
checks = r'''
int main() {
    // Both natural termination paths must clear the saved handle before cleanup.
    for (int scenario = 0; scenario < 2; ++scenario) {
        g_bEnabled = scenario != 0;
        g_iTanksCount = scenario == 0 ? 1 : 0;
        g_hTimerRusher = 1;
        active[1] = true;
        assert(Timer_CheckRusher(1) == Plugin_Stop);
        active[1] = false; // SourceMod closes a timer that returns Plugin_Stop.
        assert(g_hTimerRusher == null);
        OnMapEnd();
        OnMapStart();
    }
    // An active timer is still owned and must be cancelled exactly once.
    g_bEnabled = true;
    g_iTanksCount = 1;
    g_hTimerRusher = 2;
    active[2] = true;
    assert(Timer_CheckRusher(2) == Plugin_Continue);
    assert(g_hTimerRusher == 2);
    OnMapEnd();
    OnMapEnd();
    OnMapStart();
    assert(deletes == 1 && g_hTimerRusher == null && g_iTanksCount == 0);

    // Map change cleanup must clear sliced search state, NavArea snapshots, and
    // NO_MAPCHANGE timer handles (set to null without calling DeleteTimer).
    g_hTimerUpdateTankCount = 3;
    active[3] = true;
    g_hTimerTank[1] = 4;
    active[4] = true;
    g_bTeleportPending[1] = true;
    g_iSearchGeneration = 5;
    g_bSearchFrameScheduled = true;
    g_iActiveSearchCount = 1;
    g_iSearchRoundRobin = 3;
    g_SearchStage[1] = SearchStage_Doorstep;
    g_SearchReason[1] = SearchReason_Stuck;
    g_SearchTankUserId[1] = 101;
    g_SearchTargetUserId[1] = 202;
    g_iSnapTick = 1234;
    g_SnapSurCount = 2;
    g_SnapSurClients[0] = 1;
    g_SnapSurIncap[0] = true;
    g_SnapSurNavArea[0] = 0x1234;
    g_SnapSurNavId[0] = 77;

    OnMapEnd();
    assert(deletes == 1);
    assert(active[3] && active[4]);
    assert(g_hTimerUpdateTankCount == null && g_hTimerTank[1] == null && !g_bTeleportPending[1]);
    assert(g_iSearchGeneration == 6 && !g_bSearchFrameScheduled && g_iActiveSearchCount == 0 && g_iSearchRoundRobin == 1);
    assert(g_SearchStage[1] == SearchStage_Idle && g_SearchReason[1] == SearchReason_None);
    assert(g_SearchTankUserId[1] == 0 && g_SearchTargetUserId[1] == 0);
    assert(g_iSnapTick == -1 && g_SnapSurCount == 0 && g_SnapSurClients[0] == 0 && !g_SnapSurIncap[0]);
    assert(g_SnapSurNavArea[0] == Address_Null && g_SnapSurNavId[0] == -1);

    // OnMapInit must also clear NO_MAPCHANGE handles, search state, and snapshots without DeleteTimer.
    g_hTimerUpdateTankCount = 5;
    g_hTimerTank[2] = 6;
    g_bTeleportPending[2] = true;
    g_bSearchFrameScheduled = true;
    g_iActiveSearchCount = 1;
    g_SearchStage[2] = SearchStage_NearRandom;
    g_iSnapTick = 5678;
    g_SnapSurCount = 1;
    g_SnapSurNavArea[0] = 0x5678;

    OnMapInit("c2m1_highway");
    assert(deletes == 1);
    assert(g_hTimerUpdateTankCount == null && g_hTimerTank[2] == null && !g_bTeleportPending[2]);
    assert(g_iSearchGeneration == 7 && !g_bSearchFrameScheduled && g_iActiveSearchCount == 0);
    assert(g_SearchStage[2] == SearchStage_Idle);
    assert(g_iSnapTick == -1 && g_SnapSurCount == 0 && g_SnapSurNavArea[0] == Address_Null);

    puts("PASS: ASTT self-stopped timers and repeated map cleanup");
}
'''
with tempfile.TemporaryDirectory(prefix="astt-timer-check-") as directory:
    path = Path(directory)
    (path / "check.cpp").write_text(
        host
        + function("ClearAllSearchStates")
        + function("ResetSurvivorSnapshot")
        + callback
        + function("OnMapInit")
        + function("OnMapStart")
        + function("OnMapEnd")
        + checks
    )
    subprocess.run(["c++", "-std=c++17", str(path / "check.cpp"),
                    "-o", str(path / "check")], check=True)
    subprocess.run([str(path / "check")], check=True)
