#!/usr/bin/env python3
"""Execute Tank movement bodies with mocked engine inputs; no live server needed."""
from pathlib import Path
import re
import subprocess
import tempfile

from check_ai_landing_path import AI, cpp, function


def main():
    movement = (AI / "ai_tank3/movement.inc").read_text()
    shared = (AI / "ai_path_movement.inc").read_text()
    setup = (AI / "ai_tank3/setup.inc").read_text()
    buttons_header = (AI.parents[1] / "sourcemod/include/entity_prop_stocks.inc").read_text()
    constants = "\n".join(line for line in (setup + shared).splitlines() if re.match(
        r"#define (JUMP_HEIGHT|HULL_CENTER_HEIGHT|PATH_GOAL_TOLERANCE_DIST|PATH_LOOKAHEAD_MIN_DIST|"
        r"LADDER_HOP_MARGIN|LADDER_SPEED_BLEED_RATIO|TANK_HOP_MAX_DROP|TANK_AIR_\w+|AI_PATH_MOVEMENT_\w+)\s", line))
    constants += "\n" + "\n".join(line for line in buttons_header.splitlines() if re.match(
        r"#define IN_(FORWARD|BACK|LEFT|RIGHT|MOVELEFT|MOVERIGHT|DUCK|JUMP|ATTACK|ATTACK2)\s", line))
    helpers = ["AIPathMovement_GetHorizontalSpeed", "AIPathMovement_NormalizeHorizontal",
               "AIPathMovement_VectorAngle", "AIPathMovement_NormalizeYaw", "AIPathMovement_ClearStaleJump",
               "AIPathMovement_IsLandingHop", "AIPathMovement_GetStrafeAllowance", "AIPathMovement_OnPlayerJump",
               "AIPathMovement_MarkHopStart", "AIPathMovement_NotifyGrounded",
               "AIPathMovement_GetDifficultyLevel", "AIPathMovement_HopTurns", "AIPathMovement_GetYawRate",
               "AIPathMovement_GetAirGainScale",
               "AIPathMovement_IsNoVisionAngleAllowed", "AIPathMovement_CanHop", "AIPathMovement_SetInput",
               "AIPathMovement_MoveInput", "AIPathMovement_BoostGroundMove", "AIPathMovement_AirInput",
               "AIPathMovement_IsSlopeJumpSafe", "AIPathMovement_PlanArc", "AIPathMovement_IsCoastTurnSafe", "AIPathMovement_BeginPathHop", "AIPathMovement_UpdateGoal",
               "AIPathMovement_PrepareAirCorrection", "AIPathMovement_BuildAirCorrectionVelocity",
               "AIPathMovement_ComputeAirCorrectionToward"]
    functions = ["Movement_Reset", "Movement_LadderBrake", "Movement_GetMaxAirTurn", "Movement_CanDirectChase",
                 "Movement_RotateHorizontal", "Movement_CanStrafe", "Movement_RemainingAirTime",
                 "Movement_IsTurnRouteSafe", "Movement_IsNoVisionAngleAllowed", "Movement_IsDropHopSafe",
                 "Movement_TrySafeAirCorrection", "Movement_TryReverseBrake", "Movement_UpdateAirDirection",
                 "Movement_AirControl", "Movement_GroundHop", "Movement_Bhop"]
    prelude = r'''
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstring>
#include <iostream>
using Vec = std::array<float, 3>;
constexpr int MaxClients = 4, Prop_Data = 0, Prop_Send = 1,
    MASK_PLAYERSOLID = 0, AIPathMovement_TraceFilter = 0;
constexpr auto NULL_VECTOR = nullptr;
enum Action { Plugin_Continue, Plugin_Changed };
enum TankHopMode { TankHop_None, TankHop_Target, TankHop_Path, TankHop_Velocity };
struct Cvar { float FloatValue; int IntValue = 10; bool BoolValue = true; };
Cvar g_cvDirectChaseMaxAngle{45}, g_cvBhopStrafeAngle{15}, g_cvBhopStrafeMinDist{600},
    g_cvBhopMaxSpeed{800}, g_cvBhopImpulse{60}, g_cvBhopFirstHopRatio{0.6},
    g_cvAirVecModifyDegree{5}, g_cvAirVecModifyMaxDegree{89}, g_cvAirVecModifyInterval{0.3},
    g_cvPathLookAheadMaxDepth{10}, g_cvBhopNoVisionMaxAng{57}, g_cvBhopNoVision{1},
    g_cvBhopReverseHop{1}, g_cvBhopReverseBrake{1500}, g_cvTankBhop{1}, g_cvBhopMinSpeed{200},
    g_cvBhopMinDist{135}, g_cvBhopMaxDist{9999};
struct Logger { template<class... Args> void debugAll(const char *, Args...) {} };
Logger *logger = nullptr;
struct Tank {
    TankHopMode hopMode = TankHop_Target;
    float hopStrafeYaw = 0, nextAirThink = 0;
    int lastStrafeSide = 0;
    float reverseBrakeUntil = 0;
    Vec reverseBrakeDir{};
    bool reverseBrakeDirect = false;
} g_Tank[5];
struct Path { bool fresh = true, reachesTarget = true; float blockHopDist = -1, dropDist = -1, dropLandingZ = 0; } g_TankPath[5];
struct Air { bool active = true, holdCourse = false; float strafe = 60, side = 0, maxSpeed = 800, lastCorrectionTime = 0;
    int turnsLeft = 0; float sideUntil = 0, sideInterval = 0, arcOffset = 0, sync = 0, standingSpeed = 0, yawRate = 0; Vec goal{}, course{}, arcAxis{}, arcOrigin{}; }
    g_AIPathMovementState[5];
float engineTime = 10;
float ceilingHeight = 1000000, highestFoot = 0;
float wallAfterX = 1000000, lastGapReach = 0;
bool dropScene = false, unsupportedCorner = false;
float grade, floorNormal = 1;
bool groundAvailable = true, hullBlocked = false, gap = false, blockPositiveY = false,
    hasLook = true;
int lookups = 0, groundChecks = 0, hullTraces = 0, gapChecks = 0;
Vec nextGoal{1000,0,0}, targetVelocity{}, eyeAngles{0,0,0};
float GetEngineTime() { return engineTime; }
float GetTickInterval() { return 0.01f; }
float ArcTangent2(float y, float x) { return std::atan2(y,x); }
using ConVar = Cvar *;
Cvar levelCvar{0,4}, enabledCvar{1}, airAccel{10}, crouchLimit{75};
ConVar g_AIPathMovementAirAccel = nullptr;
bool dynamic = true, upper = false;
bool LibraryExists(const char *) { return dynamic; }
Cvar *FindConVar(const char *name) {
    if (!std::strcmp(name, "ah_ai_dynamic_current_level")) return &levelCvar;
    if (!std::strcmp(name, "ah_ai_dynamic_enable")) return &enabledCvar;
    if (!std::strcmp(name, "z_crouch_speed")) return &crouchLimit;
    if (!std::strcmp(name, "sv_airaccelerate")) return &airAccel;
    return nullptr;
}
void TeleportEntity(int, std::nullptr_t, const Vec &angles, std::nullptr_t) { eyeAngles = angles; }
void SetEntPropVector(int, int, const char *name, const Vec &angles) { assert(!std::strcmp(name, "v_angle")); eyeAngles = angles; }
float FloatAbs(float x) { return std::abs(x); }
float SquareRoot(float x) { return std::sqrt(x); }
float Pow(float x, float y) { return std::pow(x,y); }
float DegToRad(float x) { return x * 3.14159265358979323846f / 180; }
float RadToDeg(float x) { return x * 180 / 3.14159265358979323846f; }
float Cosine(float x) { return std::cos(x); }
float Sine(float x) { return std::sin(x); }
float ArcSine(float x) { return std::asin(x); }
float ArcCosine(float x) { return std::acos(x); }
int RoundToCeil(float x) { return int(std::ceil(x)); }
float NormalizeVector(const Vec &v, Vec &out) {
    float n = std::sqrt(v[0]*v[0]+v[1]*v[1]+v[2]*v[2]);
    out = n > 0 ? Vec{v[0]/n,v[1]/n,v[2]/n} : Vec{}; return n;
}
void ScaleVector(Vec &v, float s) { for (auto &x : v) x *= s; }
void MakeVectorFromPoints(const Vec &a, const Vec &b, Vec &out) {
    out = {b[0]-a[0], b[1]-a[1], b[2]-a[2]};
}
float GetVectorDotProduct(const Vec &a, const Vec &b) { return a[0]*b[0]+a[1]*b[1]+a[2]*b[2]; }
float GetVectorDistance(const Vec &a, const Vec &b) { Vec d; MakeVectorFromPoints(a,b,d); return std::sqrt(GetVectorDotProduct(d,d)); }
float AIPathMovement_GetDistance2D(const Vec &a, const Vec &b) { return std::hypot(a[0]-b[0],a[1]-b[1]); }
bool AIPathMovement_IsPathHopActive(int tank) { return g_AIPathMovementState[tank].active; }
void AIPathMovement_Reset(int tank) { g_AIPathMovementState[tank].active = false; }
float AIPathMovement_GetJumpAirTime(float) { return 2 * std::sqrt(2 * JUMP_HEIGHT / 750.0f); }
bool AIPathMovement_TryFindGround(int, const Vec &p, float, bool previous, float, float &z, float = 0.2f) {
    ++groundChecks; z = dropScene && p[0] < 100 ? 200 : p[0] * grade;
    return groundAvailable && !(unsupportedCorner && previous && p[1] > 0);
}
bool AIPathMovement_HasPotentialGap(int, const Vec &start, const Vec &end, float, bool = false) {
    ++gapChecks;
    lastGapReach = std::hypot(end[0] - start[0], end[1] - start[1]);
    assert(start[2] == 0 || dropScene); return gap || (blockPositiveY && end[1] > 1);
}
void GetClientEyeAngles(int, Vec &out) { out = eyeAngles; }
void GetAngleVectors(const Vec &a, Vec &forward, std::nullptr_t, std::nullptr_t) {
    float pitch = DegToRad(a[0]), yaw = DegToRad(a[1]);
    forward = {std::cos(pitch) * std::cos(yaw), std::cos(pitch) * std::sin(yaw), -std::sin(pitch)};
}
struct Trace { bool blocked; Vec end; };
bool earlyLanding = false;
void TR_GetEndPosition(Vec &p, Trace *t) { p = t->end; p[2] = 12; }
void TR_GetPlaneNormal(Trace *, Vec &normal) { normal[2] = earlyLanding ? floorNormal : 0; }
using Handle = Trace *;
Handle TR_TraceHullFilterEx(const Vec &start, const Vec &end, const Vec &mins, const Vec &maxs, int, int, int) {
    ++hullTraces;
    assert(mins[0] == -16 && mins[2] == 0 && maxs[0] == 16 && maxs[2] >= 72);
    highestFoot = std::max(highestFoot, std::max(start[2],end[2]));
    return new Trace{hullBlocked || end[0] > wallAfterX || std::max(start[2],end[2]) + maxs[2] > ceilingHeight ||
        (earlyLanding && end[2] < start[2] && end[2] < 12), end};
}
bool TR_StartSolid(Handle) { return false; }
bool TR_DidHit(Handle t) { return t->blocked; }
bool Path_GetLookAhead(int, const Vec &, float, int, Vec &goal, bool = false) {
    ++lookups; goal = nextGoal; return hasLook;
}
bool routeFollowed = true, askedDirect = false;
bool Path_HopFollowsRoute(int, const Vec &, const Vec &, const Vec &, float, int, bool direct, const Vec &) { askedDirect = direct; return routeFollowed; }
float Movement_GetRunSpeed(int) { return 225; }
bool AIPathMovement_IsRouteCheckThrottled(int) { return false; }
void AIPathMovement_MarkRouteCheckFailure(int) {}
float g_AIPathMovementLandingTime[5]{}, g_AIPathMovementLastGroundTime[5]{};
float g_AIPathMovementLastArc[5]{};
Vec actualOrigin{};
void GetClientAbsOrigin(int, Vec &out) { out = actualOrigin; }
bool g_AIPathMovementJumpRequested[5]{};
bool g_AIPathMovementJumpConfirmed[5]{};
float g_AIPathMovementLastStrafeYaw[5]{}, g_AIPathMovementLastAirTime[5]{};
Vec g_AIPathMovementLastCourse[5]{};
float GetGameTime() { return engineTime; }
constexpr int MOVETYPE_WALK = 1;
int oldButtons, water;
bool stagger, onGround, crouched;
constexpr int FL_ONGROUND = 1, FL_DUCKING = 2;
int GetEntityFlags(int) { return (onGround ? FL_ONGROUND : 0) | (crouched ? FL_DUCKING : 0); }
float maxWishSpeed = 225;
Vec actualVelocity{600,0,0};
int launchWrites;
void TeleportEntity(int, std::nullptr_t, std::nullptr_t, const Vec &velocity) {
    ++launchWrites;
    assert(velocity[2] == actualVelocity[2]);
    actualVelocity = velocity;
}
bool IsClientOnGround(int) { return onGround; }
int GetClientButtons(int) { return oldButtons; }
int GetEntityMoveType(int) { return MOVETYPE_WALK; }
int GetEntProp(int,int,const char *name) { return !std::strcmp(name, "m_nOldButtons") ? oldButtons : water; }
float GetEntPropFloat(int,int,const char *name) { return !std::strcmp(name, "m_flMaxspeed") ? maxWishSpeed : 0; }
float GetEntityGravity(int) { return 1; }
float AIPathMovement_GetGravity() { return 750; }
void GetClientEyePosition(int, Vec &v) { v = {0,0,62}; }
Vec contact;
bool hit;
constexpr int INVALID_HANDLE = 0;
bool roofHit;
void TR_TraceHullFilter(const Vec &a, const Vec &b, const Vec &, const Vec &maxs, int, int, int) {
    roofHit = std::max(a[2], b[2]) + maxs[2] > ceilingHeight;
    float za = a[2] - grade*a[0], zb = b[2] - grade*b[0];
    hit = hullBlocked || roofHit || (groundAvailable && za > 0 && zb <= 0);
    if (hit && !hullBlocked && !roofHit)
        for (int i = 0; i < 3; ++i) contact[i] = a[i] + (b[i]-a[i])*za/(za-zb);
}
bool TR_DidHit() { return hit; }
bool TR_StartSolid() { return false; }
bool TR_AllSolid() { return false; }
void TR_GetPlaneNormal(int, Vec &normal) { normal[2] = roofHit ? -1 : hullBlocked ? 0 : floorNormal; }
void TR_GetEndPosition(Vec &p) { p = contact; }
bool L4D_IsPlayerStaggering(int) { return stagger; }
void GetEntPropVector(int, int, const char *name, Vec &out) {
    if (!std::strcmp(name, "m_vecMins")) out = {-16,-16,0};
    else if (!std::strcmp(name, "m_vecMaxs")) out = {16,16,72};
    else out = actualVelocity;
}
void Tank_GetTargetVelocity(int, Vec &out) { out = targetVelocity; }
int GetRandomInt(int lo, int hi) { return lo == 0 || upper ? hi : lo; }
'''
    tests = r'''
void reset() {
    engineTime += 1; groundAvailable = hasLook = true;
    hullBlocked = gap = blockPositiveY = false;
    oldButtons = water = 0; stagger = onGround = crouched = false; maxWishSpeed = 225;
    g_AIPathMovementLandingTime[1] = g_AIPathMovementLastArc[1] = 0;
    g_AIPathMovementJumpRequested[1] = g_AIPathMovementJumpConfirmed[1] = false;
    g_AIPathMovementLastStrafeYaw[1] = g_AIPathMovementLastAirTime[1] = 0;
    g_AIPathMovementLastCourse[1] = {};
    actualVelocity = {600,0,0}; actualOrigin = {};
    launchWrites = lookups = groundChecks = hullTraces = gapChecks = 0; nextGoal = {1000,0,0};
    ceilingHeight = 1000000; highestFoot = grade = 0;
    dropScene = unsupportedCorner = false; wallAfterX = 1000000; lastGapReach = 0;
    eyeAngles = {0,0,0};
    g_Tank[1] = Tank{}; g_TankPath[1] = Path{}; g_AIPathMovementState[1] = Air{};
}
int main() {
    Vec view{}, out{}, pos{0,0,40}, velocity{600,0,0}, target{1000,200,0};
    int buttons = IN_FORWARD;
    reset();
    Vec &course = g_AIPathMovementState[1].course;
    // The same launch contacts an uphill slope earlier and a downhill slope later.
    for (float slope : {0.12f, 0.0f, -0.12f}) {
        grade = slope;
        assert(AIPathMovement_IsSlopeJumpSafe(1, {0,0,0}, {270,0,0}, 56));
        if (slope > 0) assert(lastGapReach < 180);
        if (slope < 0) assert(lastGapReach > 210);
    }
    for (int fail = 0; fail < 4; ++fail) {
        hullBlocked = fail == 0; gap = fail == 1; groundAvailable = fail != 2;
        floorNormal = fail == 3 ? 0.6f : 1.0f;
        assert(!AIPathMovement_IsSlopeJumpSafe(1, {0,0,0}, {270,0,0}, 56));
    }
    reset(); floorNormal = 1;
    int lower[] = {1,1,1,2,5,5,7};
    float expectedYawRate[] = {900.0f, 380.0f, 380.0f, 620.0f, 1020.0f, 1020.0f, 1140.0f};
    float expectedGainScale[] = {0.90f, 0.48f, 0.48f, 0.72f, 0.90f, 0.90f, 1.00f};
    for (int level = 0; level <= 6; ++level) {
        levelCvar.IntValue = level;
        assert(std::abs(AIPathMovement_GetYawRate() - expectedYawRate[level]) < 0.01f);
        assert(std::abs(AIPathMovement_GetAirGainScale() - expectedGainScale[level]) < 0.001f);
        for (bool high : {false,true}) {
            upper = high;
            assert(AIPathMovement_HopTurns() == lower[level] + high);
        }
    }
    upper = false; dynamic = false;
    assert(AIPathMovement_HopTurns() == 1);
    assert(std::abs(AIPathMovement_GetYawRate() - 900.0f) < 0.01f);
    assert(std::abs(AIPathMovement_GetAirGainScale() - 0.90f) < 0.001f);
    dynamic = true; enabledCvar.BoolValue = false;
    assert(AIPathMovement_HopTurns() == 1);
    enabledCvar.BoolValue = true; levelCvar.IntValue = 4;
    reset(); view = {};
    // Exceeding soft maxSpeed still permits hopping (air steering holds constant-speed arc instead of WalkMove clamp).
    // First hop waits until >= 0.97 * m_flMaxspeed (218.25 for 225) while chained landing hops allow >= 0.70 (157.5).
    assert(!AIPathMovement_CanHop(1, 120, 300) && AIPathMovement_CanHop(1, 301, 300)
        && AIPathMovement_CanHop(1, 300, 300));
    assert(!AIPathMovement_CanHop(1, 204, 300) && AIPathMovement_CanHop(1, 219, 300));
    oldButtons = IN_JUMP; assert(!AIPathMovement_CanHop(1, 220, 300));
    oldButtons = 0; water = 2; assert(!AIPathMovement_CanHop(1, 220, 300));
    water = 0; stagger = true; assert(!AIPathMovement_CanHop(1, 220, 300));
    stagger = false; assert(AIPathMovement_CanHop(1, 220, 300));
    AIPathMovement_NotifyGrounded(1);
    engineTime += 0.6f;
    AIPathMovement_NotifyGrounded(1);
    assert(!AIPathMovement_IsLandingHop(1)); // A fall without a jump.
    AIPathMovement_MarkHopStart(1);
    engineTime += 0.01f;
    AIPathMovement_NotifyGrounded(1);
    assert(!AIPathMovement_IsLandingHop(1)); // Rejected by the engine.
    AIPathMovement_MarkHopStart(1);
    AIPathMovement_OnPlayerJump(1);
    engineTime += 0.05f;
    AIPathMovement_NotifyGrounded(1);
    assert(AIPathMovement_IsLandingHop(1)); // Event-confirmed short uphill hop stays chained.
    AIPathMovement_MarkHopStart(1);
    engineTime += 0.6f;
    AIPathMovement_NotifyGrounded(1, true);
    assert(!AIPathMovement_IsLandingHop(1)); // Ladder contact breaks the chain.
    engineTime += 0.6f;
    AIPathMovement_NotifyGrounded(1);
    assert(!AIPathMovement_IsLandingHop(1));
    AIPathMovement_MarkHopStart(1);
    engineTime += 0.6f;
    AIPathMovement_NotifyGrounded(1);
    assert(AIPathMovement_GetStrafeAllowance(1, 60, 0.5) == 60);
    engineTime += 0.01f;
    AIPathMovement_NotifyGrounded(1);
    assert(AIPathMovement_GetStrafeAllowance(1, 60, 0.5) == 60); // Within 0.10s landing hop window.
    engineTime += 0.12f;
    assert(AIPathMovement_GetStrafeAllowance(1, 60, 0.5) == 30); // Expired window falls back to first-hop ratio.
    // The planned course bounds the landing check. Even a repeated takeoff must preserve inertia.
    reset(); actualVelocity = {250,0,17};
    auto &hop = g_AIPathMovementState[1];
    AIPathMovement_NotifyGrounded(1);
    AIPathMovement_BeginPathHop(1, {1000,0,0}, 250, 800, 60, 0);
    assert(hop.maxSpeed == 310 && course[0] == 310 && course[1] == 0);
    engineTime += 0.01f; AIPathMovement_NotifyGrounded(1);
    AIPathMovement_BeginPathHop(1, {1000,0,0}, 250, 280, 60, 0);
    assert(hop.maxSpeed == 280 && course[0] == 280);
    assert(launchWrites == 0 && actualVelocity == Vec({250,0,17}));
    AIPathMovement_BeginPathHop(1, {1000,0,0}, 250, 800, 0);
    assert(hop.strafe == 0 && course == actualVelocity);
    reset(); actualVelocity = {405,0,0};
    AIPathMovement_BeginPathHop(1, {114,215,0}, 405, 450, 17, 0);
    assert(hop.strafe == 0 && course == actualVelocity);
    AIPathMovement_BeginPathHop(1, {114,215,0}, 405, 450, 17, 0, 0, 0, AI_PATH_MOVEMENT_MAX_TURN_DEG);
    assert(launchWrites == 0 && course[1] > 370 && course[0] > 0 && actualVelocity[1] == 0);
    AIPathMovement_BeginPathHop(1, {-10,220,0}, 405, 450, 17, 0, 0, 0, AI_PATH_MOVEMENT_MAX_TURN_DEG);
    assert(hop.strafe == 0 && course == actualVelocity);
    for (int fail = 0; fail < 3; ++fail) {
        reset(); hullBlocked = fail == 0; gap = fail == 1; groundAvailable = fail != 2;
        AIPathMovement_BeginPathHop(1, {1000,0,0}, 600, 800, 60);
        assert(launchWrites == 0 && actualVelocity == velocity && course == velocity && hop.strafe == 0);
    }
    // When the goal side has no footing, the whole hop coasts instead of drifting towards the goal.
    for (bool ledge : {true, false}) {
        reset(); actualVelocity = {260,0,0}; blockPositiveY = ledge;
        AIPathMovement_BeginPathHop(1, {800,500,0}, 260, 800, 0, 0);
        assert(hop.strafe == 0 && hop.holdCourse == ledge && course == actualVelocity);
        engineTime += 0.1f; Vec steer{};
        assert(AIPathMovement_ComputeAirCorrectionToward(1, actualVelocity, {800,500,0}, 943, 25, 1, 89, 0.3f, 0.3f, 0.12f, steer) != ledge);
    }
    // An upcoming corner delays the hop without marking the route as unsafe or pressing jump.
    for (bool direct : {true, false}) {
        reset(); routeFollowed = false; buttons = IN_FORWARD;
        assert(Movement_GroundHop(1, buttons, {0,0,0}, velocity, 600, 2, {1000,0,0}, direct) == Plugin_Continue);
        assert(buttons == IN_FORWARD && askedDirect == direct && hullTraces == 0);
        routeFollowed = true;
        assert(Movement_GroundHop(1, buttons, {0,0,0}, velocity, 600, 2, {1000,0,0}, direct) == Plugin_Changed);
    }
    // Tank revalidates every air turn, so a takeoff verdict must not freeze its steering.
    reset(); blockPositiveY = true; buttons = IN_FORWARD;
    assert(Movement_GroundHop(1, buttons, {0,0,0}, velocity, 600, 2, {1000,300,0}, true) == Plugin_Changed);
    assert(!hop.holdCourse);
    buttons = IN_FORWARD;
    reset(); eyeAngles = {0,-45,0};
    AIPathMovement_BeginPathHop(1, {1000,700,0}, 600, 800, 60, 0, 0, 57);
    assert(hop.strafe == 0 && actualVelocity == velocity);
    for (bool inner : {false, true}) {
        reset(); unsupportedCorner = inner; blockPositiveY = !inner;
        AIPathMovement_BeginPathHop(1, {1000,0,0}, 600, 800, 60);
        assert(hop.arcOffset == 0 && course[0] > 600 && course[1] == 0 && actualVelocity == velocity);
    }

    // Eye yaw follows the measured velocity and the live air acceleration cvar.
    reset(); actualVelocity = {220,0,0};
    levelCvar.IntValue = 2;
    AIPathMovement_BeginPathHop(1, nextGoal, 220, 300, 60);
    assert(hop.arcOffset > 0 && hop.arcOffset < 32 && hop.sync < 1 && hop.sideInterval > 0.15f);
    levelCvar.IntValue = 3; reset(); actualVelocity = {220,0,0};
    AIPathMovement_BeginPathHop(1, nextGoal, 220, 300, 60);
    assert(hop.sync >= 0.70f && hop.sync <= 0.77f);
    levelCvar.IntValue = 4; reset(); actualVelocity = {220,0,0};
    AIPathMovement_BeginPathHop(1, nextGoal, 220, 300, 60);
    assert(hop.sync >= 0.899f && hop.sync <= 0.911f);
    levelCvar.IntValue = 5; reset(); actualVelocity = {220,0,0};
    AIPathMovement_BeginPathHop(1, nextGoal, 220, 300, 60);
    assert(hop.sync >= 0.899f && hop.sync <= 0.911f);
    levelCvar.IntValue = 6; reset(); actualVelocity = {220,0,0};
    AIPathMovement_NotifyGrounded(1);
    AIPathMovement_BeginPathHop(1, nextGoal, 220, 300, 60);
    assert(std::abs(hop.arcOffset-32) < 0.01f && hop.sync == 1 && hop.sideInterval < 0.1f);
    assert(launchWrites == 0 && actualVelocity == Vec({220,0,0}));
    // AirInput syncs pl.v_angle (eyeAngles) with command angles so NextBot models visibly swing head/torso with A/D,
    // outputs strict discrete +/-450 A/D keys, and compensates crouch wishSpeed for all classes.
    for (float accel : {10.f, 8.f}) {
        airAccel.FloatValue = accel;
        eyeAngles = {0,0,0};
        buttons = IN_JUMP | IN_FORWARD | IN_RIGHT; out = {230,0,12}; view = {8,0,0};
        AIPathMovement_AirInput(1, buttons, out, view, {220,12,160});
        assert(buttons == IN_MOVELEFT);
        assert(out[0] == 0 && out[1] == -450.0f && out[2] == 12 && view[0] == 8 && eyeAngles == view);
        float yaw = DegToRad(view[1]);
        assert(std::abs(12*Cosine(yaw)-220*Sine(yaw) - (30-accel*225*GetTickInterval())) < 0.01f);
        // Crouched air input uses z_crouch_speed (75) uniformly across all classes.
        buttons = IN_DUCK | IN_JUMP | IN_FORWARD; out = {230,0,12}; view = {8,0,0};
        g_AIPathMovementLastAirTime[1] = 0;
        AIPathMovement_AirInput(1, buttons, out, view, {220,12,160});
        assert(buttons == (IN_DUCK | IN_MOVELEFT) && out[1] == -450.0f && eyeAngles == view);
        float crouchYaw = DegToRad(view[1]);
        assert(std::abs(12*Cosine(crouchYaw)-220*Sine(crouchYaw) - (30-accel*75*GetTickInterval())) < 0.01f);
    }
    airAccel.FloatValue = 10;
    eyeAngles = {0,0,0};
    Vec aim = view;
    buttons |= IN_ATTACK;
    AIPathMovement_AirInput(1, buttons, out, view, {220,-20,60});
    assert(view == aim && eyeAngles == Vec({0,0,0}) && (buttons & IN_ATTACK));
    buttons = IN_DUCK;
    AIPathMovement_AirInput(1, buttons, out, view, {220,0,60}, 11, 12);
    assert(out[0] == 0 && out[1] == 0);
    AIPathMovement_AirInput(1, buttons, out, view, {220,0,60}, -11, 12);
    assert(out[1] == -450.0f);
    // Large initial yaw delta (>60 deg) must turn smoothly at human yawRate without deadlocking the whole hop.
    reset(); actualVelocity = {250,0,160};
    levelCvar.IntValue = 4; // 1020 deg/s -> 10.2 deg/tick
    AIPathMovement_BeginPathHop(1, nextGoal, 250, 450, 80, 0);
    view = {0, 90.0f, 0};
    bool recoveredPress = false;
    for (int t = 0; t < 20; ++t) {
        engineTime += GetTickInterval();
        float prevYaw = view[1];
        buttons = IN_FORWARD; out = {230,0,0};
        AIPathMovement_AirInput(1, buttons, out, view, actualVelocity);
        float dyaw = std::abs(AIPathMovement_NormalizeYaw(view[1] - prevYaw));
        assert(dyaw <= 10.21f);
        assert(out[0] == 0.0f && (out[1] == 0.0f || std::abs(out[1]) == 450.0f));
        if (out[1] != 0.0f) { recoveredPress = true; break; }
    }
    assert(recoveredPress);
    // Bug 3 regression: rear-hemisphere yaw (near +/-180 deg) must never press opposite-side A/D.
    for (int deg = -180; deg < 180; deg += 1) {
        reset(); actualVelocity = {250,0,160};
        levelCvar.IntValue = 2; // 380 deg/s
        AIPathMovement_BeginPathHop(1, nextGoal, 250, 450, 80, 0);
        view = {0, float(deg), 0}; buttons = IN_FORWARD; out = {230,0,0};
        AIPathMovement_AirInput(1, buttons, out, view, actualVelocity);
        if (out[1] != 0.0f) {
            float yawDiffRad = DegToRad(AIPathMovement_NormalizeYaw(0.0f - view[1]));
            assert(Cosine(yawDiffRad) > 0.0f);
        }
    }
    // Bug 1 regression: landing hop retains LastCourse across AIPathMovement_Reset, preventing no-vision eye self-rejection.
    reset(); actualVelocity = {260,0,0};
    AIPathMovement_NotifyGrounded(1);
    AIPathMovement_BeginPathHop(1, nextGoal, 260, 450, 80, 0);
    engineTime += 0.6f;
    AIPathMovement_NotifyGrounded(1);
    AIPathMovement_Reset(1);
    g_AIPathMovementState[1].course = {0,0,0}; // Cleared on landing frame before route check
    eyeAngles = {0, 120.0f, 0}; // Distracted eye yaw
    assert(Movement_IsNoVisionAngleAllowed(1, {260,0,0}, false));
    // Bug 2 regression: airborne Tank in ladderZone keeps reverse-braking even after Movement_Reset clears active.
    reset(); onGround = false; actualVelocity = {380,0,0}; view = {0,0,0};
    buttons = IN_FORWARD | IN_JUMP; out = {450,0,0};
    assert(Movement_LadderBrake(1, buttons, out, view, false));
    assert(!(buttons & IN_JUMP) && out[0] == -450.0f && (buttons & IN_BACK));
    Movement_Reset(1);
    buttons = IN_FORWARD | IN_JUMP; out = {450,0,0};
    assert(Movement_LadderBrake(1, buttons, out, view, false));
    assert(!(buttons & IN_JUMP) && out[0] == -450.0f && (buttons & IN_BACK));
    // Recover at the edge even after the last planned switch.
    reset(); levelCvar.IntValue = 6; actualVelocity = {220,0,0};
    AIPathMovement_NotifyGrounded(1);
    AIPathMovement_BeginPathHop(1, nextGoal, 220, 300, 60);
    actualOrigin = {155,31,9}; hop.turnsLeft = 0; view = {0,8,0}; buttons = 0; out = {0,0,12};
    AIPathMovement_AirInput(1, buttons, out, view, {270,42,-170});
    assert(out[1] == 450.0f && hop.turnsLeft == 0 && (buttons & IN_MOVERIGHT));
    assert(launchWrites == 0 && actualVelocity == Vec({220,0,0}) && out[2] == 12);
    // Ground boost lifts NextBot 230 input to discrete 450, and MoveInput snaps to 8-way discrete +/-450.
    buttons = IN_FORWARD; out = {230,0,0};
    assert(AIPathMovement_BoostGroundMove(buttons, out) && out[0] == 450.0f && out[1] == 0.0f);
    AIPathMovement_MoveInput(buttons, out, {0,90,0}, {1,0,0});
    assert(out[0] == 0.0f && out[1] == 450.0f && (buttons & IN_MOVERIGHT));
    engineTime += 0.66f; actualOrigin = {}; actualVelocity = {280,0,0};
    AIPathMovement_NotifyGrounded(1);
    AIPathMovement_BeginPathHop(1, nextGoal, 280, 300, 60);
    assert(std::abs(hop.arcOffset+44) < 0.01f && hop.maxSpeed == 300 && actualVelocity[0] == 280);
    AIPathMovement_UpdateGoal(1, {15,50,0});
    assert(hop.arcOffset < 0);
    AIPathMovement_UpdateGoal(1, {0,500,0});
    assert(hop.arcOffset == 0);
    reset(); AIPathMovement_BeginPathHop(1, {250,0,0}, 600, 800, 60);
    assert(hop.arcOffset == 0);
    AIPathMovement_BeginPathHop(1, {1400,0,0}, 600, 1000, 250);
    assert(hop.arcOffset > 0 && hop.arcOffset <= 32.01f && actualVelocity == velocity);
    AIPathMovement_BeginPathHop(1, nextGoal, 600, 600, 60, 0);
    AIPathMovement_AirInput(1, buttons, out, view, velocity);
    assert(out[0] == 0 && out[1] == 0 && launchWrites == 0);
    // Exercise a full hop with an engine-style projection cap. Only the test engine updates velocity.
    reset(); actualVelocity = {225,0,242}; view = {};
    AIPathMovement_BeginPathHop(1, nextGoal, 225, 350, 90);
    int switches = 0, lastSide = 0, held = 0;
    for (int tick = 0; tick < 65; ++tick) {
        engineTime += GetTickInterval();
        buttons = IN_FORWARD; out = {230,0,12};
        Vec before = actualVelocity;
        AIPathMovement_AirInput(1, buttons, out, view, actualVelocity);
        assert(!launchWrites && actualVelocity == before && out[0] == 0 && out[2] == 12);
        if (out[1]) {
            int sign = out[1] < 0 ? 1 : -1;
            assert(buttons == (sign > 0 ? IN_MOVELEFT : IN_MOVERIGHT));
            if (lastSide && lastSide != sign) ++switches;
            ++held; lastSide = sign;
            float yaw = DegToRad(view[1]);
            Vec wish{-sign*Sine(yaw), sign*Cosine(yaw), 0};
            float push = 22.5f * ((before[2] > 0 && before[2] < 140) ? 0.25f : 1.f);
            push = std::clamp(30.f-GetVectorDotProduct(before,wish), 0.f, push);
            for (int j=0; j<2; ++j) actualVelocity[j] += wish[j]*push;
        }
        for (int j=0; j<2; ++j) actualOrigin[j] += actualVelocity[j]*GetTickInterval();
        actualVelocity[2] -= 750*GetTickInterval();
    }
    // Continuous A/D loop without idle gliding or premature vz<=-150 stop holds full effective ticks
    // while keeping lateral landing offset and residual lateral speed tight.
    assert(switches >= 3 && switches <= 14 && held >= 55);
    assert(AIPathMovement_GetHorizontalSpeed(actualVelocity) > 285 && AIPathMovement_GetHorizontalSpeed(actualVelocity) <= 315);
    assert(actualOrigin[1] > 15 && actualOrigin[1] < 45 && std::abs(actualVelocity[1]) < 16);
    levelCvar.IntValue = 4;
    // A Survivor dodging behind the Tank can force a lost hop and a sustained 0.05s reverse brake.
    reset(); buttons = IN_FORWARD; nextGoal = {-1000,0,0};
    assert(Movement_GroundHop(1, buttons, {0,0,0}, velocity, 600, 2, {-1000,0,0}, true) == Plugin_Continue);
    assert(Movement_GroundHop(1, buttons, {0,0,0}, velocity, 600, 2, target, false) == Plugin_Continue);
    reset(); nextGoal = {-1000,0,0};
    for (int t = 0; t < 5; ++t) {
        buttons = IN_FORWARD; out = {450,0,0};
        assert(Movement_Bhop(1, buttons, out, view, pos, 2, nextGoal, 1000, true) == Plugin_Changed);
        assert(out[0] < 0 && (buttons & IN_BACK) && g_AIPathMovementState[1].strafe == 0);
        assert(actualVelocity == velocity);
        engineTime += GetTickInterval();
    }
    // Reverse brake cancels immediately if the target returns in front or speed drops to run speed.
    reset(); nextGoal = {-1000,0,0}; buttons = IN_FORWARD;
    assert(Movement_Bhop(1, buttons, out, view, pos, 2, nextGoal, 1000, true) == Plugin_Changed);
    assert(out[0] < 0 && (buttons & IN_BACK));
    engineTime += GetTickInterval();
    buttons = IN_FORWARD; out = {450,0,0};
    assert(Movement_Bhop(1, buttons, out, view, pos, 2, {1000,0,0}, 1000, true) == Plugin_Changed);
    assert(!(buttons & IN_BACK) && g_Tank[1].reverseBrakeUntil == 0);
    reset(); nextGoal = {-1000,0,0}; buttons = IN_FORWARD;
    assert(Movement_Bhop(1, buttons, out, view, pos, 2, nextGoal, 1000, true) == Plugin_Changed);
    engineTime += GetTickInterval();
    actualVelocity = {220,0,0}; buttons = IN_FORWARD; out = {450,0,0};
    assert(Movement_Bhop(1, buttons, out, view, pos, 2, nextGoal, 1000, true) == Plugin_Changed);
    assert(!(buttons & IN_BACK) && g_Tank[1].reverseBrakeUntil == 0);
    // Uphill ground takeoff tick must not apply airborne 0.25x push attenuation.
    reset(); onGround = true; actualVelocity = {225,0,30}; view = {};
    levelCvar.IntValue = 6;
    AIPathMovement_BeginPathHop(1, nextGoal, 225, 350, 60, 0);
    buttons = IN_FORWARD; out = {450,0,0};
    AIPathMovement_AirInput(1, buttons, out, view, {225,0,30}, 0, 0, true);
    float uphillYaw = DegToRad(view[1]);
    assert(std::abs(std::abs(225*Sine(uphillYaw)) - (30-10*225*GetTickInterval())) < 0.05f);
    // Yaw wraparound across +/-180 stays normalized in [-180, 180].
    reset(); actualVelocity = {-225,0,160}; eyeAngles = {0,175,0}; view = {0,175,0};
    levelCvar.IntValue = 6;
    AIPathMovement_BeginPathHop(1, {-1000,0,0}, 225, 350, 60, 0);
    buttons = IN_FORWARD; out = {450,0,0};
    AIPathMovement_AirInput(1, buttons, out, view, {-225,0,160}, 0, 0, true);
    assert(view[1] >= -180.0f && view[1] <= 180.0f);
    levelCvar.IntValue = 4;
    buttons = IN_FORWARD;

    // With no path, follow a continuous slope but never chase a ledge, a wrong-way slope or a blocked route.
    for (float slope : {0.12f, -0.12f}) {
        reset(); g_TankPath[1].fresh = false; grade = slope; actualVelocity = {230,0,0};
        Vec longGoal{1500,0,1500*slope};
        assert(Movement_GroundHop(1, buttons, {0,0,0}, {230,0,0}, 230, 2, longGoal, true) == Plugin_Changed);
        assert(g_Tank[1].hopMode == TankHop_Path);
        engineTime += 0.1f;
        Movement_AirControl(1, buttons, pos, {230,30,70}, longGoal, 1500, true);
        assert(course[0] == 266 && course[1] == 0 && actualVelocity[0] == 230 && launchWrites == 0);
        for (int fail = 0; fail < 4; ++fail) {
            reset(); g_TankPath[1].fresh = false; buttons = IN_FORWARD;
            grade = fail == 0 ? 0 : fail == 1 ? -slope : slope;
            hullBlocked = fail == 2;
            if (fail == 3) longGoal[1] = 250; // About 9 degrees off, enough to drift off the slope.
            assert(Movement_GroundHop(1, buttons, {0,0,0}, {230,0,0}, 230, 2, longGoal, true) == Plugin_Continue);
            assert(!(buttons & IN_JUMP));
        }
    }

    // An 11-degree target movement changes the desired course smoothly.
    reset();
    assert(Movement_AirControl(1, buttons, pos, velocity, target, 1020, true) == Plugin_Changed);
    assert(course[1] > 0 && course[1] < 120 && course[2] == 0);
    assert(AIPathMovement_GetHorizontalSpeed(course) <= 800);
    int calls = groundChecks;
    Movement_AirControl(1, buttons, pos, velocity, target, 1020, true);
    assert(groundChecks == calls); // Multiple commands in a tick do not retrace.

    // Sideways swing must not become the new straight-ahead course at each update.
    reset(); course = velocity;
    Movement_AirControl(1, buttons, pos, {600,31,70}, {1000,0,0}, 1000, true);
    assert(course == velocity);
    engineTime += 0.1f;
    Movement_AirControl(1, buttons, pos, {600,69,60}, {1000,0,0}, 1000, true);
    assert(std::abs(course[1]) < 1 && course[2] == 60);

    // Residual lateral momentum must not pull a checked forward route off target.
    reset(); course = velocity;
    assert(Movement_AirControl(1, buttons, pos, {500,200,60}, {1000,0,0}, 1000, true) == Plugin_Changed);
    assert(course[1] == 0 && course[2] == 60 && gapChecks > 0);
    // If the flight path becomes blocked, a fresh weave must not begin on the rejected course.
    engineTime += 0.1f; hullBlocked = true; hop.turnsLeft = 7; hop.sync = 1;
    assert(Movement_Bhop(1, buttons, out, view, pos, 2, target, 1000, true) == Plugin_Changed);
    assert(hop.turnsLeft == 0 && out[0] == 0 && out[1] == 0 && actualVelocity == velocity);
    buttons = IN_FORWARD;

    // Path hop has passed its original point; a fresh forward turn replaces it.
    reset(); g_Tank[1].hopMode = TankHop_Path;
    g_AIPathMovementState[1].goal = {-100,0,0}; nextGoal = {150,50,0};
    assert(Movement_AirControl(1, buttons, pos, velocity, target, 1020, false) == Plugin_Changed);
    assert(g_AIPathMovementState[1].goal == nextGoal && course[1] > 0);
    engineTime += 0.1f; nextGoal = {180,80,0};
    Movement_AirControl(1, buttons, pos, velocity, target, 1020, false);
    assert(g_AIPathMovementState[1].goal == nextGoal);
    reset(); g_Tank[1].hopMode = TankHop_Path; g_TankPath[1].fresh = false;
    assert(Movement_AirControl(1, buttons, pos, velocity, target, 1020, false) == Plugin_Continue);
    assert(course == velocity);

    // Neither a wall nor a gap nor an imminent ladder is accepted as a turn route.
    for (int obstruction = 0; obstruction < 3; ++obstruction) {
        reset(); hullBlocked = obstruction == 0; gap = obstruction == 1;
        if (obstruction == 2) g_TankPath[1].blockHopDist = 80;
        assert(Movement_AirControl(1, buttons, pos, velocity, target, 1020, true) == Plugin_Continue);
        assert(course == velocity && g_AIPathMovementState[1].lastCorrectionTime == 0);
    }
    reset(); groundAvailable = false;
    assert(Movement_AirControl(1, buttons, pos, velocity, target, 1020, true) == Plugin_Continue);
    reset(); g_AIPathMovementState[1].active = false;
    assert(Movement_AirControl(1, buttons, pos, velocity, target, 1020, true) == Plugin_Continue);
    assert(groundChecks == 0); // Engine jumps/falls are untouched.
    // Full standing hull rises above a low ceiling; a center-to-ground ray misses it.
    reset(); ceilingHeight = 100;
    assert(!Movement_IsTurnRouteSafe(1, {0,0,20}, {0,0,0}, {600,0,200}, 0.6));
    assert(highestFoot > 21);
    // Clearance for running alone must not authorize a straight jump under a canopy.
    buttons = IN_FORWARD;
    assert(Movement_GroundHop(1, buttons, {0,0,0}, velocity, 600, 2, nextGoal, true) == Plugin_Continue);
    assert(buttons == IN_FORWARD && !launchWrites);
    ceilingHeight = 160;
    assert(Movement_GroundHop(1, buttons, {0,0,0}, velocity, 600, 2, nextGoal, true) == Plugin_Changed);
    assert(buttons & IN_JUMP);
    reset();
    assert(Movement_IsTurnRouteSafe(1, {0,0,0}, {0,0,0}, {600,0,0},
        AIPathMovement_GetJumpAirTime(56), true));
    assert(highestFoot > 55); // Ground side-hop checks the upward half too.

    // Uphill contact on descent still requires a walkable surface and continuous support.
    reset(); earlyLanding = true;
    assert(Movement_IsTurnRouteSafe(1, {0,0,24}, {0,0,0}, {240,0,-180}, 0.1));
    gap = true;
    assert(!Movement_IsTurnRouteSafe(1, {0,0,24}, {0,0,0}, {240,0,-180}, 0.1));
    gap = false; floorNormal = 0.5f;
    assert(!Movement_IsTurnRouteSafe(1, {0,0,24}, {0,0,0}, {240,0,-180}, 0.1));
    earlyLanding = false; floorNormal = 1;
    // Open ground: alternating hop sides; an engine-rejected jump does not flip.
    reset(); pos = {0,0,0}; target = {1000,0,0};
    assert(Movement_GroundHop(1, buttons, pos, velocity, 600, 2, target, true) == Plugin_Changed);
    assert(course[1] > 0 && g_Tank[1].lastStrafeSide == 1);
    assert(g_Tank[1].nextAirThink > engineTime);
    float yaw = g_Tank[1].hopStrafeYaw;
    calls = groundChecks;
    engineTime += 0.01f;
    Movement_AirControl(1, buttons, {0,0,3}, course, target, 1000, true);
    assert(g_Tank[1].hopStrafeYaw == yaw && groundChecks == calls);
    Movement_GroundHop(1, buttons, pos, velocity, 600, 2, target, true);
    assert(g_Tank[1].hopStrafeYaw == yaw);
    g_AIPathMovementLandingTime[1] = engineTime;
    Movement_GroundHop(1, buttons, pos, velocity, 600, 2, target, true);
    assert(course[1] < 0 && g_Tank[1].lastStrafeSide == -1);
    // A short run-up after landing keeps the alternating side but earns no full strafe allowance.
    g_AIPathMovementLandingTime[1] = engineTime;
    Movement_Reset(1);
    Movement_Reset(1);
    engineTime += 0.18f;
    Movement_GroundHop(1, buttons, pos, velocity, 600, 2, target, true);
    assert(course[1] > 0 && g_AIPathMovementState[1].strafe < g_cvBhopImpulse.FloatValue);
    // A blocked side falls back to normal hopping, and close range has no weave.
    reset(); blockPositiveY = true;
    assert(Movement_GroundHop(1, buttons, pos, velocity, 600, 2, target, true) == Plugin_Changed);
    assert(course[1] == 0 && g_Tank[1].hopStrafeYaw == 0);
    reset(); target = {400,0,0};
    Movement_GroundHop(1, buttons, pos, velocity, 600, 2, target, true);
    assert(g_Tank[1].hopStrafeYaw == 0);
    // Unsafe air strafe is discarded; the same frame can still follow the target.
    reset(); pos = {0,0,40}; target = {1000,-100,0};
    g_Tank[1].hopStrafeYaw = 15; blockPositiveY = true;
    assert(Movement_AirControl(1, buttons, pos, velocity, target, 1005, true) == Plugin_Changed);
    assert(g_Tank[1].hopStrafeYaw == 0 && course[1] < 0);
    // At normal jump apex, ground height (not current Z) keeps a direct hop active.
    reset(); pos = {0,0,60}; target = {1000,200,0}; g_Tank[1].hopStrafeYaw = 15;
    Movement_AirControl(1, buttons, pos, velocity, target, 1020, true);
    assert(g_Tank[1].hopStrafeYaw == 15 && course[1] > 0);

    float air = AIPathMovement_GetJumpAirTime(56);
    assert(std::abs(Movement_RemainingAirTime(56,0,air) - air/2) < 0.001f);
    assert(Movement_RemainingAirTime(10,-200,air) < 0.1f);
    assert(Movement_RemainingAirTime(10,200,air) > 0.5f);
    // A path-confirmed 200hu drop preserves forward speed and keeps the landing
    // hop chain. Validate beyond the flat airtime, then coast without air turns.
    reset(); dropScene = true; pos = {0,0,200}; target = {1500,0,0};
    g_TankPath[1].dropDist = 100; nextGoal = {500,0,0};
    assert(Movement_GroundHop(1, buttons, pos, velocity, 600, 2, target, true) == Plugin_Changed);
    assert(course[0] == 600 && course[1] == 0 && course[2] == 0);
    assert(lastGapReach > course[0] * (air + 0.3f) && gapChecks == 1 && hullTraces <= 4 && g_Tank[1].hopMode == TankHop_Velocity);
    calls = groundChecks; engineTime += 0.1f;
    assert(Movement_AirControl(1, buttons, {150,0,230}, {636,0,100}, target, 1300, true) == Plugin_Continue);
    assert(groundChecks == calls);
    dropScene = false; g_AIPathMovementLandingTime[1] = engineTime; g_TankPath[1] = Path{};
    g_cvBhopStrafeAngle.FloatValue = 0; actualVelocity = {636,0,0};
    assert(Movement_GroundHop(1, buttons, {0,0,0}, {636,0,0}, 636, 2, target, true) == Plugin_Changed);
    assert(hop.maxSpeed == 696 && course[0] > 636 && course[0] < 696 && actualVelocity[0] == 636 && launchWrites == 0);
    assert(!AIPathMovement_IsLandingHop(1)); // Only the landing frame receives the full strafe allowance.

    for (int obstruction = 0; obstruction < 8; obstruction++) {
        reset(); dropScene = true; g_TankPath[1].dropDist = 100;
        if (obstruction == 0) groundAvailable = false;
        if (obstruction == 1) unsupportedCorner = true;
        if (obstruction == 2) wallAfterX = 600; // Beyond a flat hop, inside the real drop flight.
        if (obstruction == 3) ceilingHeight = 300;
        if (obstruction == 4) gap = true;
        if (obstruction == 5) g_TankPath[1].blockHopDist = 650; // Ladder/gap beyond flat reach.
        if (obstruction == 6) g_TankPath[1].fresh = false;
        if (obstruction == 7) g_TankPath[1].dropLandingZ = -100; // 300hu exceeds the safe-drop allowance.
        assert(!Movement_IsDropHopSafe(1, {0,0,200}, {600,0,0}, true));
    }
    std::cout << "PASS: Tank tracking, refreshed path, engine inputs, hop limits, alternating hops, safety and timing\n";
}
'''
    bodies = "\n".join(function(shared, name) for name in helpers)
    bodies += "\n" + "\n".join(function(movement, name) for name in functions)
    bodies = re.sub(r"\bnull\b", "nullptr", bodies)
    bodies = re.sub(r"\blog\b", "logger", bodies).replace("logger.", "logger->")
    bodies = bodies.replace("current.IntValue", "current->IntValue").replace("enabled.BoolValue", "enabled->BoolValue")
    bodies = bodies.replace("crouchSpeed.FloatValue", "crouchSpeed->FloatValue")
    bodies = bodies.replace("g_AIPathMovementAirAccel.FloatValue", "g_AIPathMovementAirAccel->FloatValue")
    with tempfile.TemporaryDirectory(prefix="tank-turning-check-") as directory:
        src = Path(directory) / "check.cpp"
        binary = Path(directory) / "check"
        src.write_text(constants + "\n" + prelude + "\n" + cpp(bodies) + tests)
        subprocess.run(["c++", "-std=c++17", str(src), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    main()
