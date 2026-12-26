#!/usr/bin/env python3
"""Run the actual SourcePawn decision bodies with C++ stubs (requires c++).

Only engine inputs are mocked. This checks landing consumption, bounded path
selection and ledge jumps without a game server. Compile SourcePawn separately.
"""

from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
AI = ROOT / "addons/sourcemod/scripting/optional/AnneHappy"


def function(source, name):
    start = re.search(rf"^(?:stock )?(?:bool|void|float|int|Action|AIPathRoute) {name}\(", source, re.M).start()
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def cpp(source):
    source = re.sub(
        r"float (\w+(?:\[3\])?(?:,\s*\w+(?:\[3\])?)*)\s*;",
        lambda m: " ".join(
            f"Vec {n[:-3]}{{}};" if n.endswith("[3]") else f"float {n}{{}};"
            for n in re.split(r",\s*", m[1])
        ),
        source,
    )
    source = re.sub(r"const float (\w+)\[3\]", r"const Vec &\1", source)
    source = re.sub(r"float (\w+)\[3\](?=\s*[,)])", r"Vec &\1", source)
    source = re.sub(r"AIPathSnapshotSegment (\w+)(?=[,)])", r"AIPathSnapshotSegment &\1", source)
    # SourcePawn initializes local scalar variables to zero.
    source = re.sub(r"\b(int|float|bool|Address) (\w+);", r"\1 \2{};", source)
    return source.replace("view_as<", "static_cast<").replace("stock ", "")


def main():
    spitter = (AI / "ai_spitter_3.sp").read_text()
    snapshot = (AI / "ai_path_snapshot.inc").read_text()
    movement = (AI / "ai_path_movement.inc").read_text()
    path = (AI / "ai_tank3/path.inc").read_text()
    setup = (AI / "ai_tank3/setup.inc").read_text()
    command = spitter[spitter.index("public Action OnPlayerRunCmd"):]
    consume = re.search(r"bool owedSpit = [^;]+;", command).group()
    # The real command must consume before either grounded early-return branch.
    assert command.index(consume) < command.index("if (onLadder)")
    assert command.index(consume) < command.index("if (buttons & IN_ATTACK)")
    assert "bool landingSpit = owedSpit && hasSight && !g_hAirSpit.BoolValue;" in command
    assert "spitReady = spitReadyToFire(spitter);" in command
    assert "if (landingSpit || (waitingSpit && hasSight))" in command
    # Airborne spit suppression must not reset AIPathMovement before air correction.
    assert "if (buttons & (IN_ATTACK | IN_ATTACK2))\n\t\tAIPathMovement_Reset(spitter);" not in command
    assert command.index("spitOweMark(spitter);") < command.index("AIPathMovement_IsPathHopActive(spitter)")
    constants = "\n".join(
        line for line in (spitter + setup + snapshot).splitlines()
        if re.match(r"#define (SPIT_OWE_TTL|PATH_(?:LOOKAHEAD|CORNER|DIRECT|SCAN)_\w+|JUMP_HEIGHT|TANK_HOP_MAX_DROP|HULL_CENTER_HEIGHT|AI_PATH_(?:SNAPSHOT|DROP)_\w+)\s", line)
    )
    constants += "\n" + re.search(r"enum AIPathRoute\s*\{[^}]+\}", snapshot).group() + ";"
    declarations = "\n".join(
        line for line in setup.splitlines()
        if re.match(r"int\s+g_iPathTrace", line)
    )
    bodies = "\n".join(function(spitter, n) for n in ("spitOweMark", "spitOweClear", "spitOweTake"))
    bodies += "\n" + "\n".join(function(path, n) for n in ("Path_AcquireTraceBudget", "Path_FirstAheadIndex", "Path_GetLookAhead"))
    bodies += "\n" + function(movement, "AIPathMovement_GetHorizontalSpeed")
    bodies += "\n" + "\n".join(function(path, n) for n in ("Path_IsStraightRunClear", "Path_HopFollowsRoute"))
    bodies += "\n" + "\n".join(function(snapshot, n) for n in (
        "AIPathSnapshot_ClampEnd", "AIPathSnapshot_Distance2D", "AIPathSnapshot_GroundRoute",
        "AIPathSnapshot_DropHopSafe",
    ))
    harness = r'''
#include <array>
#include <cassert>
#include <cmath>
#include <iostream>
#include <vector>
using Vec = std::array<float, 3>;
using Address = int;
constexpr int MAXPLAYERS = 4, MaxClients = MAXPLAYERS;
float now = 10.0f, spitOweTime[MAXPLAYERS + 1]{};
int tick = 1;
float GetGameTime() { return now; }
int GetGameTickCount() { return tick; }
float FloatAbs(float x) { return std::abs(x); }
enum AnneNextBotPathSegmentType {
    AnneNextBotPathSegment_OnGround, AnneNextBotPathSegment_DropDown,
    AnneNextBotPathSegment_ClimbUp, AnneNextBotPathSegment_LadderUp
};
struct PathInfo { bool fresh = true; int currentIndex = 0, count = 0; } g_TankPath[MAXPLAYERS + 1];
struct Segment { Vec pos; bool blocked; int type = AnneNextBotPathSegment_OnGround; };
std::vector<Segment> paths[MAXPLAYERS + 1];
int traces[MAXPLAYERS + 1]{};
bool Path_ReadSegment(int client, int index, Vec &goal, int &type, Address &area) {
    if (index < 0 || index >= int(paths[client].size())) return false;
    goal = paths[client][index].pos; type = paths[client][index].type; area = 0;
    return true;
}
float AIPathMovement_GetDistance2D(const Vec &a, const Vec &b) {
    return std::hypot(a[0] - b[0], a[1] - b[1]);
}
struct AIPathSnapshotSegment { Address navArea = 1; int traverseType = 0; Vec goal; int segmentType; };
float SquareRoot(float value) { return std::sqrt(value); }
float DegToRad(float x) { return x * 3.14159265f / 180; }
float Cosine(float x) { return std::cos(x); }
float Sine(float x) { return std::sin(x); }
float AIPathMovement_VectorAngle(const Vec &a, const Vec &b, bool) {
    return std::abs(std::atan2(a[0]*b[1] - a[1]*b[0], a[0]*b[0] + a[1]*b[1])) * 180 / 3.14159265f;
}
void GetClientAbsOrigin(int, Vec &pos) { pos = {}; }
bool AIPathSnapshot_GetInfo(int client, int &count, int &index, bool &complete, float &age) {
    count = paths[client].size(); index = g_TankPath[client].currentIndex;
    complete = true; age = g_TankPath[client].fresh ? 0.1f : 0.5f;
    return count > 0;
}
bool AIPathSnapshot_ReadSegment(int client, int index, AIPathSnapshotSegment &segment) {
    Address unused;
    return Path_ReadSegment(client, index, segment.goal, segment.segmentType, unused);
}
std::vector<Vec> arc;
int blockedSweep = 0;
bool AIPathSnapshot_DropClear(int, const Vec &from, const Vec &to, Address landingArea = 0) {
    if (!arc.empty()) assert(from == arc.back());
    if (landingArea) assert(from[0] == to[0] && from[1] == to[1] && from[2] > to[2]);
    arc.push_back(to);
    return int(arc.size()) != blockedSweep;
}
Vec chaseTarget{0,0,-9999};
bool chaseBlocked = true;
struct Trace { bool blocked; };
using Handle = Trace *;
constexpr int MASK_PLAYERSOLID = 0, AIPathMovement_TraceFilter = 0;
Handle TR_TraceHullFilterEx(const Vec &, Vec end, const Vec &, const Vec &, int, int, int client) {
    ++traces[client]; end[2] -= HULL_CENTER_HEIGHT;
    if (end == chaseTarget) return new Trace{chaseBlocked};
    for (const auto &segment : paths[client])
        if (segment.pos[0] == end[0] && segment.pos[1] == end[1]) return new Trace{segment.blocked};
    assert(false); return nullptr;
}
bool TR_DidHit(Handle trace) { return trace->blocked; }
'''
    tests = r'''
void setPath(int client, std::initializer_list<Segment> segments) {
    paths[client] = segments; g_TankPath[client].count = paths[client].size();
    traces[client] = 0;
}
int main() {
    // Airborne records survive until landing, then cannot leak to another hop.
    spitOweMark(1);
    assert(!consumeLanding(1, false) && spitOweTime[1] == 10.0f);
    now = 10.05f;
    assert(consumeLanding(1, true)); // Simulate a landing with no sight/cooldown ready.
    assert(spitOweTime[1] == 0.0f);
    now = 10.83f;
    assert(!consumeLanding(1, true)); // Sight returns on the next hop: no old attack.
    spitOweMark(1); now += 0.1f;
    assert(consumeLanding(1, true)); // Valid first landing still gets its re-press.
    assert(!consumeLanding(1, true)); // Grounded early returns cannot preserve it.
    spitOweMark(1); now += 1.1f;
    assert(!consumeLanding(1, true) && spitOweTime[1] == 0.0f);
    spitOweMark(1); now -= 2.0f;
    assert(!consumeLanding(1, true) && spitOweTime[1] == 0.0f);

    Vec pos{}, out{};
    // Three blocked far points must not hide the one reachable near point.
    setPath(1, {{{64,0,0},false}, {{128,0,0},true}, {{192,0,0},true}, {{256,0,0},true}});
    assert(Path_GetLookAhead(1, pos, 400, 10, out) && out[0] == 64);
    // A consumes its full budget; B still gets its own reachable path this tick.
    ++tick;
    setPath(1, {{{64,0,0},false}, {{128,0,0},false}, {{192,0,0},false}, {{256,0,0},false}});
    setPath(2, {{{64,0,0},false}});
    assert(Path_GetLookAhead(1, pos, 400, 10, out) && out[0] == 192);
    assert(traces[1] == PATH_LOOKAHEAD_TRACE_BUDGET);
    assert(!Path_GetLookAhead(1, pos, 400, 10, out));
    assert(traces[1] == PATH_LOOKAHEAD_TRACE_BUDGET);
    assert(Path_GetLookAhead(2, pos, 400, 10, out) && traces[2] == 1);
    ++tick;
    assert(Path_GetLookAhead(1, pos, 400, 10, out)); // Budget refreshes next tick.
    // Too-close nodes use no traces; a blocked nearest usable node is rejected.
    ++tick;
    setPath(1, {{{16,0,0},false}, {{64,0,0},false}});
    assert(Path_GetLookAhead(1, pos, 400, 10, out) && out[0] == 64 && traces[1] == 1);
    ++tick;
    // A nearby or just-passed node must not hide the next clear ground segment on landing.
    setPath(1, {{{-11,9,0},false}, {{189,47,0},false}});
    assert(Path_GetLookAhead(1, pos, 165, 10, out) && out[0] == 189 && traces[1] == 1);
    ++tick;
    setPath(1, {{{18,72,0},false}, {{230,10,0},false}});
    assert(Path_GetLookAhead(1, pos, 165, 10, out) && out[0] == 230 && traces[1] == 2);
    ++tick;
    setPath(1, {{{18,72,0},false}, {{230,10,0},true}});
    assert(Path_GetLookAhead(1, pos, 165, 10, out) && out[0] == 18 && traces[1] == 2);
    ++tick;
    setPath(1, {{{64,0,0},true}});
    assert(!Path_GetLookAhead(1, pos, 400, 10, out));
    ++tick;
    setPath(1, {{{64,0,0},false,AnneNextBotPathSegment_LadderUp}});
    assert(!Path_GetLookAhead(1, pos, 400, 10, out) && traces[1] == 0);
    // A known ordinary drop can supply a launch direction; air correction and
    // deep/unknown cliffs still cannot take it as an ordinary flat waypoint.
    ++tick;
    setPath(1, {{{180,0,-200},false,AnneNextBotPathSegment_DropDown}});
    assert(!Path_GetLookAhead(1, pos, 500, 10, out));
    assert(Path_GetLookAhead(1, pos, 500, 10, out, true) && out[2] == -200);
    ++tick;
    setPath(1, {{{180,0,-300},false,AnneNextBotPathSegment_DropDown}});
    assert(!Path_GetLookAhead(1, pos, 500, 10, out, true));
    ++tick;
    setPath(1, {{{180,0,-200},true,AnneNextBotPathSegment_DropDown}});
    assert(!Path_GetLookAhead(1, pos, 500, 10, out, true));
    // A hop carries its momentum. Before a corner it must not land far off the route and double back.
    auto follows = [&](Vec from, Vec velocity, Vec heading, bool direct) {
        ++tick; chaseTarget = {900,20,0};
        bool result = Path_HopFollowsRoute(1, from, velocity, heading, 0.77f, 10, direct, chaseTarget);
        chaseTarget = {0,0,-9999}; return result;
    };
    for (float side : {1.0f, -1.0f}) {
        setPath(1, {{{150,0,0},false}, {{150,300*side,0},false}, {{150,600*side,0},false}});
        assert(!follows({}, {380,0,0}, {1,0,0}, false)); // Lands about 140 past the turn.
        assert(!follows({}, {380,0,0}, {1,0,0}, true)); // Seeing the target over an obstacle keeps the corner.
        // An open run to a target that crossed the stale route must not delay the hop.
        chaseBlocked = false;
        assert(follows({}, {380,0,0}, {1,0,0}, true) && !follows({}, {380,0,0}, {1,0,0}, false));
        chaseBlocked = true;
        assert(follows({}, {225,0,0}, {1,0,0}, false)); // Running speed lands at the turn itself.
        assert(follows({150,40*side,0}, {0,380*side,0}, {0,1*side,0}, false)); // Past the corner, hop again.
        // A gentle bend stays within reach of air steering.
        setPath(1, {{{150,0,0},false}, {{450,80*side,0},false}, {{750,160*side,0},false}});
        assert(follows({}, {380,0,0}, {1,0,0}, false));
        // Nav points beside an open straight route are not a corner while chasing directly.
        setPath(1, {{{60,110*side,0},false}, {{900,110*side,0},false}, {{1500,0,0},false}});
        assert(follows({}, {300,0,0}, {1,0,0}, true) && !follows({}, {300,0,0}, {1,0,0}, false));
    }
    setPath(1, {{{100,0,0},false}});
    assert(follows({}, {420,0,0}, {1,0,0}, false)); // Overrunning the end of a straight route is fine.
    setPath(1, {});
    assert(follows({}, {420,0,0}, {1,0,0}, false)); // No readable route: leave the decision to other checks.
    // NextBot marks the upper edge, followed by an OnGround point directly below it.
    AIPathSnapshotSegment edge, landing;
    auto route = [&] { return AIPathSnapshot_GroundRoute(1, edge, landing); };
    setPath(1, {{{32,0,0},false}, {{80,0,0},false}});
    assert(route() == AIPathRoute_Ground);
    paths[1][1].type = AnneNextBotPathSegment_DropDown;
    paths[1].push_back({{80,0,-240},false});
    assert(route() == AIPathRoute_NativeDrop); // Do not cut the preceding corner.
    g_TankPath[1].currentIndex = 1;
    assert(route() == AIPathRoute_Drop && edge.goal[2] == 0 && landing.goal[2] == -240);
    auto hop = [&](Vec target, Vec velocity, float lift = 18, float gravity = 800) {
        arc.clear();
        return AIPathSnapshot_DropHopSafe(1, pos, edge, landing, target, velocity, gravity, lift, 0);
    };
    // The jump starts at the bot's feet, not 80 units ahead at the ledge.
    assert(hop({600,0,-240}, {350,0,0}));
    assert(arc.front()[2] > 18 && arc.back()[2] == -240 && std::abs(arc.back()[0] - 410.9f) < 1);
    int sweepCount = arc.size();
    assert(hop({420,0,-240}, {350,0,0}));
    assert(!hop({420,0,-240}, {350,0,0}, 0)); // Already crouched: farther landing.
    assert(!hop({420,0,-240}, {450,0,0})); // Post-impulse speed overshoots.
    assert(!hop({420,0,-240}, {350,0,0}, 18, 600));
    assert(!hop({90,0,-240}, {350,0,0}) && arc.empty());
    assert(!hop({90,800,-240}, {350,0,0})); // Far laterally but close along the jump.
    assert(!hop({600,0,-240}, {350,180,0})); // Momentum misses the ledge.
    assert(!hop({600,0,-240}, {50,0,0})); // Cannot clear the upper platform.
    for (blockedSweep = 1; blockedSweep <= sweepCount; ++blockedSweep) {
        assert(!hop({600,0,-240}, {350,0,0}) && int(arc.size()) == blockedSweep);
    }
    blockedSweep = 0;
    g_TankPath[1].fresh = false;
    assert(route() == AIPathRoute_NativeDrop);
    g_TankPath[1].fresh = true;
    paths[1][2].pos[2] = -56;
    assert(route() == AIPathRoute_Default);
    paths[1][2].pos[2] = -57;
    assert(AIPathSnapshot_GroundRoute(1, edge, landing, 57) == AIPathRoute_Default);
    paths[1][2].pos[2] = -700;
    assert(route() == AIPathRoute_NativeDrop);
    paths[1][2].pos = {140,0,-240};
    assert(route() == AIPathRoute_NativeDrop);
    paths[1].pop_back();
    assert(route() == AIPathRoute_NativeDrop);
    paths[1][1].type = AnneNextBotPathSegment_LadderUp;
    assert(route() == AIPathRoute_Default);
    std::cout << "PASS: landing consumption, path fallback, Tank limits, ledge routes and jump arcs\n";
}
'''
    source = constants + "\n" + harness + "\n" + declarations + "\n" + cpp(bodies)
    source += "\nbool consumeLanding(int spitter, bool onGround) { " + consume + " return owedSpit; }\n"
    with tempfile.TemporaryDirectory(prefix="anne-ai-check-") as directory:
        src = Path(directory) / "check.cpp"
        binary = Path(directory) / "check"
        src.write_text(source + tests)
        subprocess.run(["c++", "-std=c++17", str(src), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    main()
