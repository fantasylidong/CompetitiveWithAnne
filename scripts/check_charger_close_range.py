#!/usr/bin/env python3
"""Run the actual Charger close-range air steering and charge run-in code (requires c++)."""

from pathlib import Path
import re
import subprocess
import tempfile

from check_ai_landing_path import AI, cpp, function


CHARGER = AI / "ai_charger3"


def main():
    shared = (AI / "ai_path_movement.inc").read_text()
    setup = (CHARGER / "setup.inc").read_text()
    stocks = (CHARGER / "stocks.inc").read_text()
    approach = (CHARGER / "state/state_approach.inc").read_text()
    charging = (CHARGER / "state/state_charging.inc").read_text()
    buttons = (AI.parents[1] / "sourcemod/include/entity_prop_stocks.inc").read_text()

    # Every state that keeps tracking in the air must pass the command so the course turns into key input.
    for name in ("bait", "locked", "charging"):
        state = (CHARGER / f"state/state_{name}.inc").read_text()
        assert re.search(r"preserveAirChargeLine\([^)]*, buttons, vel, ang\)", state), name

    constants = "\n".join(line for line in (shared + setup + approach + charging).splitlines() if re.match(
        r"#define (AI_PATH_MOVEMENT_\w+|AIR_CHARGE_LINE_\w+|AIR_CORRECTION_\w+|JUMP_HEIGHT|DEFAULT_MELEE_RANGE)\s", line))
    constants += "\n" + "\n".join(line for line in buttons.splitlines() if re.match(
        r"#define IN_(FORWARD|BACK|LEFT|RIGHT|MOVELEFT|MOVERIGHT|DUCK|JUMP|ATTACK|ATTACK2)\s", line))
    bodies = "\n".join(function(shared, name) for name in (
        "AIPathMovement_GetHorizontalSpeed", "AIPathMovement_NormalizeHorizontal", "AIPathMovement_VectorAngle",
        "AIPathMovement_NormalizeYaw", "AIPathMovement_IsPathHopActive", "AIPathMovement_SetInput",
        "AIPathMovement_MoveInput", "AIPathMovement_AirInput", "AIPathMovement_PrepareAirCorrection",
        "AIPathMovement_BuildAirCorrectionVelocity", "AIPathMovement_ComputeAirCorrectionToward"))
    bodies += "\n" + "\n".join(function(stocks, name) for name in ("applyChargerAirInput",))
    bodies += "\n" + "\n".join(function(approach, name) for name in ("updateAirChargeCourse", "preserveAirChargeLine"))
    bodies += "\n" + "\n".join(function(charging, name) for name in ("willApproachReenterBait", "performFinalBhopBeforeCharge"))
    bodies = re.sub(r"\bstatic (float|bool|int) ", r"\1 ", bodies)
    bodies = re.sub(r"\bnull\b", "nullptr", bodies)
    bodies = bodies.replace("crouchSpeed.FloatValue", "crouchSpeed->FloatValue")
    bodies = bodies.replace("g_AIPathMovementAirAccel.FloatValue", "g_AIPathMovementAirAccel->FloatValue")
    bodies = bodies.replace("cvMeleeRange.FloatValue", "cvMeleeRange->FloatValue")

    prelude = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstring>
#include <iostream>
using Vec = std::array<float, 3>;
constexpr int MaxClients = 4, Prop_Data = 0, Prop_Send = 1, FL_ONGROUND = 1, FL_DUCKING = 2;
enum Action { Plugin_Continue, Plugin_Changed, Plugin_Handled };
enum TargetThreatType { Threat_Other, Threat_Shotgun, Threat_Melee };
enum { BhopType_Normal = 1, StrafeType_None = 0 };
struct Cvar { float FloatValue; bool BoolValue = true; };
using ConVar = Cvar *;
Cvar airAccel{10}, crouch{75}, melee{70}, *cvMeleeRange = &melee;
Cvar g_cvAirVecModifyMaxDegree{89}, g_cvAirVecModifyLerp{0.3f}, g_cvAirVecModifyInterval{0.3f}, g_cvAirTurnSpeedLoss{0.12f},
    g_cvAirSpeedFloorRatio{0.5f}, g_cvAirTurnBudget{30}, g_cvBhopMaxSpeed{370}, g_cvBhopMinDist{170}, g_cvMeleeBaitZoneMaxRange{60};
ConVar g_AIPathMovementAirAccel = nullptr;
struct Log { template<class... A> void debugAll(const char *, A...) {} } stateLog;
struct Air { bool active = false, holdCourse = false; float strafe = 0, side = 0, maxSpeed = 0, lastCorrectionTime = 0; int turnsLeft = 0;
    float sideUntil = 0, sideInterval = 0, arcOffset = 0, sync = 1, standingSpeed = 250, yawRate = 840; Vec goal{}, course{}, arcAxis{}, arcOrigin{}; } g_AIPathMovementState[5];
struct Strafe { int m_StrafeType = 1; };
struct Charger { float m_flLastHopSpeed = 0, m_flAirTurnDeviation = 0, m_flLastAirVecModifyTime = 0, m_flFinalBhopStartTime = 0;
    Vec m_vecAirTakeoffDir{1,0,0}, m_vecAirCorrGoal{}; int m_BhopType = 0; Strafe m_AirStrafe; bool m_bBhopBeforeCharge = false, m_bFinalBhopAirborne = false; } g_AiChargers[5];
float g_AIPathMovementLastStrafeYaw[5]{}, g_AIPathMovementLastAirTime[5]{};
Vec g_AIPathMovementLastCourse[5]{};
float now = 10; Vec velocity{}, origin{}, target{}, targetVelocity{};
bool grounded = false, crouched = false, heightOk = true, routeSafe = true, throttled = false; int routeChecks = 0, hops = 0;
Cvar *FindConVar(const char *n) { return !std::strcmp(n, "z_crouch_speed") ? &crouch : &airAccel; }
float GetGameTime() { return now; } float GetEngineTime() { return now; } float GetTickInterval() { return 0.01f; }
float FloatAbs(float x) { return std::abs(x); } float SquareRoot(float x) { return std::sqrt(x); } float Pow(float a, float b) { return std::pow(a, b); }
float DegToRad(float x) { return x * 3.14159265f / 180; } float RadToDeg(float x) { return x * 180 / 3.14159265f; }
float Cosine(float x) { return std::cos(x); } float Sine(float x) { return std::sin(x); }
float ArcSine(float x) { return std::asin(x); } float ArcCosine(float x) { return std::acos(x); } float ArcTangent2(float y, float x) { return std::atan2(y, x); }
float NormalizeVector(const Vec &v, Vec &o) { float n = std::sqrt(v[0]*v[0]+v[1]*v[1]+v[2]*v[2]); o = n > 0 ? Vec{v[0]/n,v[1]/n,v[2]/n} : Vec{}; return n; }
void ScaleVector(Vec &v, float s) { for (auto &x : v) x *= s; } void ZeroVector(Vec &v) { v = {}; }
void MakeVectorFromPoints(const Vec &a, const Vec &b, Vec &o) { o = {b[0]-a[0], b[1]-a[1], b[2]-a[2]}; }
float GetVectorDotProduct(const Vec &a, const Vec &b) { return a[0]*b[0]+a[1]*b[1]+a[2]*b[2]; }
float getVectorLength2D(const Vec &v) { return std::hypot(v[0], v[1]); }
float getVectorDistance2D(const Vec &a, const Vec &b) { return std::hypot(a[0]-b[0], a[1]-b[1]); }
void GetEntPropVector(int, int, const char *, Vec &o) { o = velocity; }
void SetEntPropVector(int, int, const char *name, const Vec &) { assert(!std::strcmp(name, "v_angle")); }
float GetEntPropFloat(int, int, const char *) { return crouched ? 75 : 250; }
int GetEntityFlags(int) { return (grounded ? FL_ONGROUND : 0) | (crouched ? FL_DUCKING : 0); }
void GetClientAbsOrigin(int, Vec &o) { o = origin; }
void L4D_GetEntityWorldSpaceCenter(int id, Vec &o) { o = id == 1 ? origin : target; }
bool isAiCharger(int) { return true; } bool IsValidSurvivor(int) { return true; } bool IsPlayerAlive(int) { return true; }
bool IsClientOnGround(int) { return grounded; } bool isChargerCharging(int) { return false; } bool IsPinningSurvivor(int) { return false; }
void getChargerTargetVelocity(int, Vec &o, bool = true) { o = targetVelocity; }
float getChargeHeightLimit() { return 57; } bool isChargeTargetHeightReachable(int, int) { return heightOk; }
bool clampAirTurnToBudget(int, const Vec &, Vec &) { return true; }
void AIPathMovement_Reset(int c) { g_AIPathMovementState[c] = Air{}; }
float AIPathMovement_GetGravity() { return 750; } float AIPathMovement_GetYawRate() { return 840; } float AIPathMovement_GetAirGainScale() { return 0.88f; }
bool allowToBhop(int) { return true; } float getJumpAirTime() { return 0.78f; }
bool AIPathMovement_CanHop(int, float speed, float) { return speed >= 242; }
bool AIPathMovement_IsRouteCheckThrottled(int) { return throttled; } void AIPathMovement_MarkRouteCheckFailure(int) { throttled = true; }
bool nextTickPosCheck(int, const Vec &, bool) { ++routeChecks; return routeSafe; }
void AIPathMovement_BeginPathHop(int, const Vec &, float, float, float) { ++hops; }
"""
    tests = r"""
// One airborne second half of a hop, 160u from a target standing off to the side.
float missDistance(bool track) {
    now += 5; origin = {}; velocity = {300, 0, 120}; target = {170, 60, 0}; targetVelocity = {}; grounded = false; crouched = true;
    g_AiChargers[1] = Charger{}; g_AiChargers[1].m_flLastHopSpeed = 300; g_AIPathMovementLastAirTime[1] = 0;
    Air &hop = g_AIPathMovementState[1]; hop = Air{}; hop.active = true; hop.course = velocity; hop.maxSpeed = 370; hop.strafe = 45; hop.arcOffset = 30;
    Vec view{}; float best = 1e9f;
    for (int t = 0; t < 50; ++t) {
        now += 0.01f; int buttons = IN_ATTACK | IN_JUMP | IN_FORWARD; Vec move{230, 0, 0};
        if (track) {
            Vec before = velocity;
            assert(preserveAirChargeLine(1, 2, true, buttons, move, view));
            assert(!(buttons & (IN_ATTACK | IN_JUMP | IN_DUCK)) && velocity == before && move[0] == 0 && hop.strafe == 0);
            float y = DegToRad(view[1]); Vec wish{Sine(y) * (move[1] > 0 ? 1 : -1), -Cosine(y) * (move[1] > 0 ? 1 : -1), 0};
            float add = std::min(30.f - GetVectorDotProduct(velocity, wish), 7.5f * ((velocity[2] > 0 && velocity[2] <= 140) ? 0.25f : 1.f));
            if (move[1] != 0 && add > 0) for (int i = 0; i < 2; ++i) velocity[i] += wish[i] * add;
        }
        for (int i = 0; i < 2; ++i) origin[i] += velocity[i] * 0.01f;
        velocity[2] -= 7.5f; best = std::min(best, getVectorDistance2D(origin, target));
    }
    assert(getVectorLength2D(velocity) <= 303);
    return best;
}
Action finalHop(float distance, const Vec &speed, float commit) {
    int buttons = 0; Vec move{}, view{}; velocity = speed;
    return performFinalBhopBeforeCharge(1, {0,0,0}, {distance,0,0}, {0,0,0}, distance, commit, getVectorLength2D(speed), true, buttons, move, view);
}
int main() {
    float coasting = missDistance(false), tracking = missDistance(true);
    assert(tracking < coasting - 10);
    // Not tracking: on the ground, target hidden, or no hop owned by the plugin.
    int buttons = 0; Vec move{}, view{}; g_AIPathMovementState[1].active = true;
    assert(!preserveAirChargeLine(1, 2, false, buttons, move, view));
    grounded = true; assert(!preserveAirChargeLine(1, 2, true, buttons, move, view));
    grounded = false; g_AIPathMovementState[1].active = false; assert(!preserveAirChargeLine(1, 2, true, buttons, move, view));

    // Too slow for a final hop: Charging must run in, because Approach would switch straight back to Bait.
    assert(finalHop(150, {60,0,0}, 100) == Plugin_Continue && hops == 0);
    assert(willApproachReenterBait(1, 2, 150, true, Threat_Other) && willApproachReenterBait(1, 2, 170, true, Threat_Shotgun));
    assert(!willApproachReenterBait(1, 2, 171, true, Threat_Other) && !willApproachReenterBait(1, 2, 150, false, Threat_Other));
    heightOk = false; assert(!willApproachReenterBait(1, 2, 150, true, Threat_Other)); heightOk = true;
    g_cvBhopMinDist.FloatValue = 100;
    assert(willApproachReenterBait(1, 2, 125, true, Threat_Melee) && !willApproachReenterBait(1, 2, 125, true, Threat_Other));
    // Fast enough already, a real final hop, and an unsafe hop that must not retrace every tick.
    assert(finalHop(150, {250,0,0}, 100) == Plugin_Handled);
    assert(finalHop(270, {250,0,0}, 90) == Plugin_Changed && hops == 1 && g_AiChargers[1].m_bBhopBeforeCharge);
    routeSafe = false; routeChecks = 0;
    assert(finalHop(270, {250,0,0}, 90) == Plugin_Continue && finalHop(270, {250,0,0}, 90) == Plugin_Continue && routeChecks == 1 && hops == 1);
    std::cout << "PASS: Charger close-range tracking (closest " << coasting << "u coasting -> " << tracking << "u), run-in and final hop\n";
}
"""
    with tempfile.TemporaryDirectory(prefix="charger-close-range-") as directory:
        src, binary = Path(directory) / "check.cpp", Path(directory) / "check"
        src.write_text(constants + "\n" + prelude + "\n" + cpp(bodies) + tests)
        subprocess.run(["c++", "-std=c++17", str(src), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    main()
