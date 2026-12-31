#!/usr/bin/env python3
"""Run the real visibility/aim bodies while an air-strafe has turned the bot's view off its target.

AirInput writes pl.v_angle, so FOV-limited checks (L4D2_IsVisibleToPlayer with modifier 0 and
m_hasVisibleThreats) stop seeing a target beside the flight path. Only engine inputs are mocked.
"""
from pathlib import Path
import re
import subprocess
import tempfile

from check_ai_landing_path import AI, cpp, function


def pick(pattern, source):
    match = re.search(pattern, source, re.S)
    assert match, f"source pattern missing: {pattern}"
    return match.group(1)


def main():
    shared = (AI / "ai_path_movement.inc").read_text()
    tank = (AI / "ai_tank3/target.inc").read_text()
    tank_setup = (AI / "ai_tank3/setup.inc").read_text()
    charger = (AI / "ai_charger3/stocks.inc").read_text()
    jockey = (AI / "ai_jockey_2.sp").read_text()
    boomer = (AI / "ai_boomer_3.sp").read_text()
    spitter = (AI / "ai_spitter_3.sp").read_text()
    smoker = (AI / "ai_smoker3.sp").read_text()

    # The aim must be written in the same frame as the injected attack press.
    assert re.search(r"if \(forceAirPull\) \{\s*aimSmokerAirPull\(client, target, angles\);\s*buttons \|= IN_ATTACK;", smoker)

    constants = "\n".join(line for line in shared.splitlines() if re.match(
        r"#define AI_PATH_MOVEMENT_(VIEW_SWING_GRACE|HOP_SIGHT_TTL|VIS_DISREGARD_FOV)\s", line))
    constants += "\n" + "\n".join(line for line in tank_setup.splitlines() if "VISIBILITY_CACHE_TIME" in line)
    constants += "\n" + "\n".join(line for line in smoker.splitlines() if re.match(r"#define TARGET_VIS_\w+\s", line))

    bodies = "\n".join(function(shared, n) for n in ("AIPathMovement_GetSightModifiers", "AIPathMovement_HasHopSight"))
    bodies += "\n" + function(tank, "Target_IsVisible")
    bodies += "\n" + function(charger, "isSurvivorVisibleToCharger")
    bodies += "\n" + function(smoker, "getCachedTargetVisibility") + "\n" + function(smoker, "aimSmokerAirPull")
    # Evaluate the shipped conditions, not copies of them.
    blind = pick(r"\n\tif \((!view_as<bool>\(GetEntProp\(jockey, Prop_Send, \"m_hasVisibleThreats\"\)\).*?)\)\n\t\{", jockey)
    bodies += f"\nbool jockeyBlind(int jockey) {{ return {blind}; }}\n"
    sight = pick(r"\n\thas_sight = (view_as<bool>\(GetEntProp.*?);", boomer)
    bodies += f"bool boomerSight(int client, int target) {{ return {sight}; }}\n"
    spit = pick(r"\n(\tbool hasSight = view_as<bool>.*?\n\t\}\n)", spitter)
    bodies += f"bool spitterSight(int spitter) {{\n{spit}\treturn hasSight;\n}}\n"

    prelude = r'''
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstring>
#include <iostream>
using Vec = std::array<float, 3>;
constexpr int MAXPLAYERS = 4, MaxClients = 4, Prop_Data = 0, Prop_Send = 1, TEAM_INFECTED = 3;
constexpr int BOT = 1, SURVIVOR = 2;
float now = 10;
float g_AIPathMovementLastAirTime[MAXPLAYERS + 1]{};
Vec feet[MAXPLAYERS + 1]{}, view{};
bool walled = false, nativeThreat = false, alive = true;
int sightQueries = 0;
struct TankState { int visUser; float visTime; bool visResult; } g_Tank[MAXPLAYERS + 1]{};
struct SmokerState { int m_iVisCacheTarget; float m_flVisCacheTime; bool m_bIsVisible2Target; } g_AiSmokers[MAXPLAYERS + 1]{};
int g_iVisibilityMemoSerial[5]{}, g_iVisibilityMemoEntrySerial[5][5]{}, g_iVisibilityMemoTargetUserid[5][5]{};
float g_flVisibilityMemoExpiry[5][5]{};
bool g_bVisibilityMemoResult[5][5]{};
constexpr float PI = 3.14159265358979323846f;
float GetGameTime() { return now; }
float GetEngineTime() { return now; }
int GetClientUserId(int c) { return 100 + c; }
int GetClientTeam(int c) { return c == BOT ? TEAM_INFECTED : 2; }
bool IsClientInGame(int) { return true; }
bool IsPlayerAlive(int) { return alive; }
void GetClientAbsOrigin(int c, Vec &o) { o = feet[c]; }
void GetClientEyePosition(int c, Vec &o) { o = feet[c]; o[2] += 62; }
void GetClientMaxs(int, Vec &o) { o = {16, 16, 72}; }
void MakeVectorFromPoints(const Vec &a, const Vec &b, Vec &o) { o = {b[0]-a[0], b[1]-a[1], b[2]-a[2]}; }
void GetVectorAngles(const Vec &v, Vec &a) {
    float yaw = std::atan2(v[1], v[0]) * 180 / PI, pitch = std::atan2(-v[2], std::hypot(v[0], v[1])) * 180 / PI;
    a = {pitch < 0 ? pitch + 360 : pitch, yaw < 0 ? yaw + 360 : yaw, 0};
}
void SetEntPropVector(int c, int, const char *name, const Vec &a) { assert(c == BOT && !std::strcmp(name, "v_angle")); view = a; }
int GetEntProp(int, int, const char *name) { assert(!std::strcmp(name, "m_hasVisibleThreats")); return nativeThreat; }
int GetJockeyTarget(int) { return SURVIVOR; }
int spitTarget = SURVIVOR;
int getSpitTarget(int) { return spitTarget; }
int spitLedgerVictim(int) { return SURVIVOR; }
float viewDot(const Vec &p) {
    Vec eye; GetClientEyePosition(BOT, eye);
    Vec d; MakeVectorFromPoints(eye, p, d);
    float n = std::sqrt(d[0]*d[0] + d[1]*d[1] + d[2]*d[2]), pitch = view[0] * PI / 180, yaw = view[1] * PI / 180;
    return (d[0]*std::cos(pitch)*std::cos(yaw) + d[1]*std::cos(pitch)*std::sin(yaw) - d[2]*std::sin(pitch)) / n;
}
// Engine IsVisibleToPlayer: FOV unless bit 0 is set (cos(90 * 0.5) taken in radians), then occlusion.
bool L4D2_IsVisibleToPlayer(int c, int team, int modifiers, int, const Vec &p) {
    ++sightQueries;
    assert(c == BOT && team == TEAM_INFECTED && (modifiers == 0 || modifiers == 1));
    return ((modifiers & 1) || viewDot(p) >= std::cos(45.0f)) && !walled;
}
// CTongue TargetScan: nearest point of the target's vertical axis to a 50u view segment, 0.015 cone.
bool tongueHits() {
    Vec eye, o = feet[SURVIVOR]; GetClientEyePosition(BOT, eye);
    float pitch = view[0] * PI / 180, yaw = view[1] * PI / 180;
    Vec f{std::cos(pitch)*std::cos(yaw), std::cos(pitch)*std::sin(yaw), -std::sin(pitch)};
    float t = 0; Vec center{o[0], o[1], o[2] + 36};
    for (int i = 0; i < 3; ++i) t += (center[i] - eye[i]) * f[i];
    t = std::min(50.0f, std::max(0.0f, t));
    return viewDot({o[0], o[1], std::min(o[2] + 72, std::max(o[2], eye[2] + f[2] * t))}) > 1 - 0.015f;
}
'''
    tests = r'''
void scene(float bearing, float distance = 300, float height = 0) {
    now += 5; walled = nativeThreat = false; alive = true; spitTarget = SURVIVOR; view = {};
    feet[BOT] = {}; g_AIPathMovementLastAirTime[BOT] = 0;
    feet[SURVIVOR] = {distance * std::cos(bearing * PI / 180), distance * std::sin(bearing * PI / 180), height};
}
bool tankSees() { return Target_IsVisible(BOT, SURVIVOR, feet[SURVIVOR]); }
bool chargerSees() { Vec e; GetClientEyePosition(SURVIVOR, e); return isSurvivorVisibleToCharger(BOT, SURVIVOR, e); }
bool smokerSees() { Vec e; GetClientEyePosition(SURVIVOR, e); return getCachedTargetVisibility(BOT, SURVIVOR, e, 300); }
void expectAll(bool seen) {
    assert(tankSees() == seen); assert(chargerSees() == seen); assert(smokerSees() == seen);
    assert(jockeyBlind(BOT) == !seen); assert(boomerSight(BOT, SURVIVOR) == seen); assert(spitterSight(BOT) == seen);
}
int main() {
    for (float bearing : {75.0f, -75.0f, 120.0f, 180.0f}) {
        // View dragged onto the flight path: a flanking target is still seen, a walled one is not.
        scene(bearing); g_AIPathMovementLastAirTime[BOT] = now; expectAll(true);
        scene(bearing); g_AIPathMovementLastAirTime[BOT] = now; walled = true; expectAll(false);
        // Without a recent strafe the native field-of-view rule is unchanged.
        scene(bearing); expectAll(false);
        scene(bearing); g_AIPathMovementLastAirTime[BOT] = now - 1.0f; expectAll(false);
        scene(bearing); g_AIPathMovementLastAirTime[BOT] = now + 100; expectAll(false); // map change rewinds GameTime
    }
    // The grace outlives one 0.5 s m_hasVisibleThreats refresh plus the head turning back.
    scene(75); g_AIPathMovementLastAirTime[BOT] = now - 0.7f; expectAll(true);
    // A true native value never costs an extra trace; repeated queries in the TTL share one.
    scene(75); g_AIPathMovementLastAirTime[BOT] = now; nativeThreat = true; sightQueries = 0;
    assert(!jockeyBlind(BOT) && boomerSight(BOT, SURVIVOR) && spitterSight(BOT) && sightQueries == 0);
    nativeThreat = false;
    assert(!jockeyBlind(BOT) && boomerSight(BOT, SURVIVOR) && spitterSight(BOT) && sightQueries == 1);
    // Missing or dead targets are never reported visible; Spitter falls back to its ledger victim.
    scene(0); g_AIPathMovementLastAirTime[BOT] = now;
    assert(!AIPathMovement_HasHopSight(BOT, 0) && !AIPathMovement_HasHopSight(BOT, -1));
    spitTarget = 0; assert(spitterSight(BOT));
    alive = false; assert(!AIPathMovement_HasHopSight(BOT, SURVIVOR));
    // The air pull lands inside the versus tongue cone whatever the strafe did to the view.
    int missedBefore = 0;
    for (float bearing : {0.0f, 14.0f, -30.0f, 75.0f, 180.0f})
        for (float distance : {60.0f, 200.0f, 700.0f})
            for (float height : {-250.0f, -60.0f, 0.0f, 60.0f, 250.0f}) {
                scene(bearing, distance, height);
                missedBefore += !tongueHits();
                Vec cmd{0, 0, 5}; aimSmokerAirPull(BOT, SURVIVOR, cmd);
                assert(cmd == view && cmd[2] == 0 && cmd[0] >= -90 && cmd[0] <= 90);
                assert(tongueHits());
            }
    assert(missedBefore >= 60);
    std::cout << "PASS: hop sight ignores view swing but not walls (Tank/Charger/Smoker/Jockey/Boomer/Spitter), Smoker air pull aims\n";
}
'''
    with tempfile.TemporaryDirectory(prefix="hop-sight-check-") as directory:
        src = Path(directory) / "check.cpp"
        binary = Path(directory) / "check"
        src.write_text(constants + "\n" + prelude + "\n" + cpp(bodies) + tests)
        subprocess.run(["c++", "-std=c++17", str(src), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    main()
