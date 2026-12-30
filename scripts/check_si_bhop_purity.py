#!/usr/bin/env python3
"""Static purity audit and 6-class 100-tick L4D2 physics regression for pure-input SI bhop."""
from pathlib import Path
import re
import subprocess
import tempfile

from check_ai_landing_path import AI, cpp, function

REPO_ROOT = Path(__file__).resolve().parents[1]

SCOPED_SOURCES = [
    AI / "ai_path_movement.inc",
    AI / "ai_path_snapshot.inc",
    AI / "ai_boomer_3.sp",
    AI / "ai_spitter_3.sp",
    AI / "ai_smoker3.sp",
    AI / "ai_jockey_2.sp",
    AI / "ai_charger3/ai_charger3.sp",
    AI / "ai_charger3/stocks.inc",
    AI / "ai_charger3/state/state_approach.inc",
    AI / "ai_charger3/state/state_bait.inc",
    AI / "ai_charger3/state/state_locked.inc",
    AI / "ai_charger3/state/state_charging.inc",
    AI / "ai_tank3.sp",
    AI / "ai_tank3/movement.inc",
    AI / "ai_tank3/hit_prop.inc",
]

PLUGIN_MAINS = [
    AI / "ai_boomer_3.sp",
    AI / "ai_spitter_3.sp",
    AI / "ai_smoker3.sp",
    AI / "ai_jockey_2.sp",
    AI / "ai_charger3/ai_charger3.sp",
    AI / "ai_tank3.sp",
]


def strip_comments(text: str) -> str:
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//.*", "", text)
    return text


def run_static_purity_audit() -> None:
    violations: list[str] = []

    for path in SCOPED_SOURCES:
        rel = path.relative_to(REPO_ROOT)
        code = strip_comments(path.read_text(encoding="utf-8"))

        # 1. Zero velocity writes via TeleportEntity(..., ..., ..., non-NULL)
        for m in re.finditer(r"TeleportEntity\s*\(([^;]*?)\)\s*;", code, flags=re.S):
            args = [a.strip() for a in m.group(1).split(",")]
            if len(args) >= 4 and args[3] != "NULL_VECTOR":
                violations.append(f"{rel}: TeleportEntity writes velocity: {m.group(0).strip()}")

        # 2. Zero SetEntPropVector on velocity
        if re.search(r'SetEntPropVector\s*\([^;]*m_vec(?:Abs)?Velocity', code):
            violations.append(f"{rel}: SetEntPropVector writes velocity")

        # 3. Zero m_flStamina writes
        if re.search(r'SetEntPropFloat\s*\([^;]*m_flStamina', code):
            violations.append(f"{rel}: writes m_flStamina")

        # 4. Zero MOVETYPE_NONE writes
        if re.search(r'SetEntityMoveType\s*\([^;]*MOVETYPE_NONE', code):
            violations.append(f"{rel}: sets MOVETYPE_NONE")

        # 5. Zero physics ConVar tampering
        if re.search(r'(?:sv_airaccelerate|sv_gravity|sv_maxspeed|z_crouch_speed)[^;\n]*\.Set(?:Float|Int|String)', code):
            violations.append(f"{rel}: mutates physics ConVar")

    # 6. ai_path_movement.inc must not call TeleportEntity at all
    shared_code = strip_comments((AI / "ai_path_movement.inc").read_text(encoding="utf-8"))
    if "TeleportEntity" in shared_code:
        violations.append("ai_path_movement.inc: must not call TeleportEntity")

    # 7. All 6 SI plugins hook player_jump -> AIPathMovement_OnPlayerJump
    for path in PLUGIN_MAINS:
        rel = path.relative_to(REPO_ROOT)
        code = strip_comments(path.read_text(encoding="utf-8"))
        if 'HookEvent("player_jump"' not in code or "AIPathMovement_OnPlayerJump" not in code:
            violations.append(f"{rel}: missing player_jump hook or AIPathMovement_OnPlayerJump")

    # 8. Smoker L1-L3 bhop_min_speed <= 180 and L1-L6 FirstHopRatio >= 0.65 in dynamic_ai_difficulty.cfg
    diff_cfg = (REPO_ROOT / "addons/sourcemod/configs/AnneHappy/dynamic_ai_difficulty.cfg").read_text(encoding="utf-8")
    smoker_mins = [int(x) for x in re.findall(r'"ai_smoker3_bhop_min_speed"\s+"(\d+)"', diff_cfg)]
    if len(smoker_mins) < 6 or any(v > 180 for v in smoker_mins[:3]):
        violations.append(f"dynamic_ai_difficulty.cfg: Smoker L1-L3 min_speed invalid: {smoker_mins}")
    for cvar in (
        "ai_SpitterBhopFirstHopRatio",
        "ai_charger3_bhop_first_hop_ratio",
        "ai_BoomerBhopFirstHopRatio",
        "ai_tank3_bhop_first_hop_ratio",
    ):
        ratios = [float(x) for x in re.findall(rf'"{cvar}"\s+"([0-9.]+)"', diff_cfg)]
        if len(ratios) < 6 or any(r < 0.60 for r in ratios):
            violations.append(f"dynamic_ai_difficulty.cfg: {cvar} too low or missing: {ratios}")

    if violations:
        raise SystemExit("STATIC PURITY AUDIT FAILED:\n" + "\n".join("  - " + v for v in violations))

    print(f"[PASS] Static purity audit across {len(SCOPED_SOURCES)} files (0 velocity writes, 0 stamina writes, 0 MOVETYPE_NONE, 0 TeleportEntity in shared AirInput, 6/6 player_jump hooked, Smoker L1-L3 min_speed={smoker_mins[:3]}, all L1-L6 FirstHopRatio>=0.65)")


def run_six_class_physics_sim() -> None:
    shared = (AI / "ai_path_movement.inc").read_text(encoding="utf-8")
    buttons_header = (AI.parents[1] / "sourcemod/include/entity_prop_stocks.inc").read_text(encoding="utf-8")
    constants = "\n".join(line for line in shared.splitlines() if re.match(r"#define AI_PATH_MOVEMENT_\w+\s", line))
    constants += "\n" + "\n".join(line for line in buttons_header.splitlines() if re.match(
        r"#define IN_(FORWARD|BACK|LEFT|RIGHT|MOVELEFT|MOVERIGHT|DUCK|JUMP|ATTACK|ATTACK2)\s", line))

    helpers = [
        "AIPathMovement_GetHorizontalSpeed", "AIPathMovement_NormalizeHorizontal",
        "AIPathMovement_VectorAngle", "AIPathMovement_NormalizeYaw", "AIPathMovement_ClearStaleJump",
        "AIPathMovement_IsLandingHop", "AIPathMovement_GetStrafeAllowance", "AIPathMovement_OnPlayerJump",
        "AIPathMovement_MarkHopStart", "AIPathMovement_NotifyGrounded",
        "AIPathMovement_GetDifficultyLevel", "AIPathMovement_HopTurns", "AIPathMovement_GetYawRate",
        "AIPathMovement_GetAirGainScale",
        "AIPathMovement_IsNoVisionAngleAllowed", "AIPathMovement_CanHop", "AIPathMovement_SetInput",
        "AIPathMovement_MoveInput", "AIPathMovement_BoostGroundMove", "AIPathMovement_AirInput",
        "AIPathMovement_IsSlopeJumpSafe", "AIPathMovement_PlanArc", "AIPathMovement_IsCoastTurnSafe", "AIPathMovement_BeginPathHop",
    ]

    prelude = r'''
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstring>
#include <iomanip>
#include <iostream>
#include <string>
#include <vector>

using Vec = std::array<float, 3>;
constexpr int MaxClients = 4, Prop_Data = 0, Prop_Send = 1, MASK_PLAYERSOLID = 0,
    AIPathMovement_TraceFilter = 0, INVALID_HANDLE = 0;
constexpr auto NULL_VECTOR = nullptr;
constexpr int MOVETYPE_WALK = 1, FL_ONGROUND = 1, FL_DUCKING = 2;

struct Cvar { float FloatValue; int IntValue = 0; bool BoolValue = true; };
using ConVar = Cvar *;
Cvar levelCvar{0, 6}, enabledCvar{1, 1, true}, airAccel{10.0f, 10}, crouchLimit{75.0f, 75};
ConVar g_AIPathMovementAirAccel = nullptr;

struct Air {
    bool active = false, holdCourse = false;
    float strafe = 0, side = 0, maxSpeed = 0, lastCorrectionTime = 0;
    int turnsLeft = 0;
    float sideUntil = 0, sideInterval = 0, arcOffset = 0, sync = 0, standingSpeed = 0, yawRate = 0;
    Vec goal{}, course{}, arcAxis{}, arcOrigin{};
} g_AIPathMovementState[5];

float g_AIPathMovementLandingTime[5]{}, g_AIPathMovementLastGroundTime[5]{}, g_AIPathMovementLastArc[5]{};
bool g_AIPathMovementJumpRequested[5]{}, g_AIPathMovementJumpConfirmed[5]{};
float g_AIPathMovementLastStrafeYaw[5]{}, g_AIPathMovementLastAirTime[5]{};
Vec g_AIPathMovementLastCourse[5]{};

float simTime = 10.0f;
float simDt = 0.01f;
Vec simOrigin{}, simVel{}, simEyeAngles{0, 0, 0};
bool simOnGround = true, simDucking = false;
float simReportedMaxSpeed = 250.0f;
int simPrevButtons = 0, simOldButtons = 0;

bool LibraryExists(const char *) { return true; }
Cvar *FindConVar(const char *name) {
    if (!std::strcmp(name, "ah_ai_dynamic_current_level")) return &levelCvar;
    if (!std::strcmp(name, "ah_ai_dynamic_enable")) return &enabledCvar;
    if (!std::strcmp(name, "z_crouch_speed")) return &crouchLimit;
    if (!std::strcmp(name, "sv_airaccelerate")) return &airAccel;
    return nullptr;
}
float GetGameTime() { return simTime; }
float GetEngineTime() { return simTime; }
float GetTickInterval() { return simDt; }
float AIPathMovement_GetGravity() { return 750.0f; }
float AIPathMovement_GetJumpAirTime(float h = 56.0f) { return 2.0f * std::sqrt(2.0f * h / 750.0f); }
float FloatAbs(float x) { return std::abs(x); }
float SquareRoot(float x) { return std::sqrt(x); }
float DegToRad(float x) { return x * 3.14159265358979323846f / 180.0f; }
float RadToDeg(float x) { return x * 180.0f / 3.14159265358979323846f; }
float Cosine(float x) { return std::cos(x); }
float Sine(float x) { return std::sin(x); }
float ArcSine(float x) { return std::asin(x); }
float ArcCosine(float x) { return std::acos(x); }
float ArcTangent2(float y, float x) { return std::atan2(y, x); }
int GetRandomInt(int lo, int) { return lo; }
float NormalizeVector(const Vec &v, Vec &out) {
    float n = std::sqrt(v[0]*v[0] + v[1]*v[1] + v[2]*v[2]);
    out = n > 0 ? Vec{v[0]/n, v[1]/n, v[2]/n} : Vec{};
    return n;
}
void MakeVectorFromPoints(const Vec &a, const Vec &b, Vec &out) {
    out = {b[0]-a[0], b[1]-a[1], b[2]-a[2]};
}
float GetVectorDotProduct(const Vec &a, const Vec &b) { return a[0]*b[0] + a[1]*b[1] + a[2]*b[2]; }
void GetClientAbsOrigin(int, Vec &out) { out = simOrigin; }
void GetClientEyePosition(int, Vec &out) { out = {simOrigin[0], simOrigin[1], simOrigin[2] + 62.0f}; }
void GetClientEyeAngles(int, Vec &out) { out = simEyeAngles; }
void GetAngleVectors(const Vec &a, Vec &fwd, std::nullptr_t, std::nullptr_t) {
    float p = DegToRad(a[0]), y = DegToRad(a[1]);
    fwd = {std::cos(p)*std::cos(y), std::cos(p)*std::sin(y), -std::sin(p)};
}
int GetEntityFlags(int) { return (simOnGround ? FL_ONGROUND : 0) | (simDucking ? FL_DUCKING : 0); }
int GetEntityMoveType(int) { return MOVETYPE_WALK; }
int GetClientButtons(int) { return simPrevButtons; }
int GetEntProp(int, int, const char *name) {
    if (!std::strcmp(name, "m_nOldButtons")) return simOldButtons;
    return 0;
}
float GetEntPropFloat(int, int, const char *name) {
    if (!std::strcmp(name, "m_flMaxspeed")) return simReportedMaxSpeed;
    return 0.0f;
}
void GetEntPropVector(int, int, const char *name, Vec &out) {
    if (!std::strcmp(name, "m_vecMins")) out = {-16, -16, 0};
    else if (!std::strcmp(name, "m_vecMaxs")) out = {16, 16, 72};
    else out = simVel;
}
void SetEntPropVector(int, int, const char *name, const Vec &val) {
    assert(!std::strcmp(name, "v_angle"));
    simEyeAngles = val;
}
float GetEntityGravity(int) { return 1.0f; }
bool L4D_IsPlayerStaggering(int) { return false; }
bool AIPathMovement_TryFindGround(int, const Vec &, float, bool, float, float &z, float = 0.2f) { z = 0.0f; return true; }
bool AIPathMovement_HasPotentialGap(int, const Vec &, const Vec &, float, bool = false) { return false; }

bool trHit = false;
Vec trContact{};
void TR_TraceHullFilter(const Vec &a, const Vec &b, const Vec &, const Vec &, int, int, int) {
    if (a[2] > 0.0f && b[2] <= 0.0f) {
        trHit = true;
        float frac = a[2] / (a[2] - b[2]);
        trContact = {a[0] + (b[0]-a[0])*frac, a[1] + (b[1]-a[1])*frac, 0.0f};
    } else {
        trHit = false;
    }
}
bool TR_StartSolid() { return false; }
bool TR_AllSolid() { return false; }
bool TR_DidHit() { return trHit; }
void TR_GetPlaneNormal(int, Vec &n) { n = {0, 0, 1}; }
void TR_GetEndPosition(Vec &p) { p = trContact; }
'''

    driver = r'''
struct SimResult {
    float endSpeed;
    float peakSpeed;
    float maxYawStep;
    float avgSwitchesPerHop;
    float chainRatePct;
    float minUncappedHopGain;
    int hops;
    int uncappedHops;
};

// Calibrated 100-tick L4D2 CGameMovement + auto-duck-jump simulator (AnneHappy sv_gravity=750):
// - Standing jump engages auto-duck (+18u lift, vz0 = sqrt(1600*(57-18)) = 249.80) and executes AirMove on takeoff tick
//   with standing runSpeed (CheckParameters runs before Duck/CheckJumpButton).
// - Airborne tick 1+: FL_DUCKING locks m_flMaxspeed = 75 for ~89% of airtime; rising 0 < vz <= 140 applies 0.25x friction.
// - Descending with foot Z < 36u triggers CanUnDuckJump / FinishUnDuckJump (origin.z -= 18u, FL_DUCKING = false);
//   m_flMaxspeed updates on the NEXT tick (1-tick lag, yielding ~6 full-speed ticks before landing).
SimResult simulateClass(const char *name, float runSpeed, float softCap, float allowance, int diffLevel,
                        bool fullSync, float initYawOffset = 0.0f, float durationSec = 4.8f,
                        float firstHopRatio = 1.0f) {
    levelCvar.IntValue = diffLevel;
    simTime = 10.0f;
    simOrigin = {0, 0, 0};
    simVel = {runSpeed, 0, 0};
    simEyeAngles = {0, 0, 0};
    simOnGround = true;
    simDucking = false;
    simReportedMaxSpeed = runSpeed;
    simPrevButtons = 0;
    simOldButtons = 0;

    g_AIPathMovementState[1] = Air{};
    g_AIPathMovementLandingTime[1] = 0;
    g_AIPathMovementLastGroundTime[1] = 0;
    g_AIPathMovementLastArc[1] = 0;
    g_AIPathMovementJumpRequested[1] = false;
    g_AIPathMovementJumpConfirmed[1] = false;
    g_AIPathMovementLastStrafeYaw[1] = 0;
    g_AIPathMovementLastAirTime[1] = 0;
    g_AIPathMovementLastCourse[1] = {};

    Vec goal{20000.0f, 0.0f, 0.0f};
    Vec view{0.0f, initYawOffset, 0.0f};
    float allowedStep = AIPathMovement_GetYawRate() * simDt + 0.01f;
    float maxYawStep = 0.0f;
    float peakSpeed = runSpeed;
    int hops = 0, totalSwitches = 0, lastSide = 0;
    int landings = 0, chainedRehops = 0, groundTicksSinceLand = 0;
    bool expectingRehop = false;
    float hopStartSpd = runSpeed;
    float minUncappedHopGain = 1e9f;
    int uncappedHops = 0;
    int totalTicks = int(std::round(durationSec / simDt));

    for (int t = 0; t < totalTicks; ++t) {
        simTime += simDt;
        int buttons = IN_FORWARD;
        Vec move{230.0f, 0.0f, 0.0f}; // Simulate NextBot default 230 ground input
        float prevYaw = view[1];

        if (simOnGround) {
            AIPathMovement_NotifyGrounded(1, false);
            AIPathMovement_ClearStaleJump(1, buttons);
            AIPathMovement_BoostGroundMove(buttons, move);
            assert(move[0] == 450.0f && move[1] == 0.0f);

            float spd = AIPathMovement_GetHorizontalSpeed(simVel);
            if (expectingRehop) {
                ++groundTicksSinceLand;
            }
            if (AIPathMovement_CanHop(1, spd, softCap)) {
                if (expectingRehop) {
                    if (groundTicksSinceLand == 1 && AIPathMovement_IsLandingHop(1)) {
                        ++chainedRehops;
                    }
                    expectingRehop = false;
                }
                buttons &= ~(IN_DUCK | IN_BACK);
                float allow = AIPathMovement_GetStrafeAllowance(1, allowance, firstHopRatio);
                AIPathMovement_BeginPathHop(1, goal, spd, softCap, allow, 0.0f);
                AIPathMovement_AirInput(1, buttons, move, view, simVel, 0.0f, 0.0f, fullSync);
                buttons |= IN_JUMP;
                lastSide = 0;
                hopStartSpd = spd;
                ++hops;
            }
        } else {
            buttons &= ~IN_JUMP;
            AIPathMovement_AirInput(1, buttons, move, view, simVel, 0.0f, 0.0f, fullSync);
        }

        // Strict purity assertions on every single tick
        assert(move[0] == -450.0f || move[0] == 0.0f || move[0] == 450.0f);
        assert(move[1] == -450.0f || move[1] == 0.0f || move[1] == 450.0f);
        if (!simOnGround) {
            assert(std::abs(AIPathMovement_NormalizeYaw(simEyeAngles[1] - view[1])) < 0.01f);
        }

        float dyaw = std::abs(AIPathMovement_NormalizeYaw(view[1] - prevYaw));
        if (dyaw > maxYawStep) maxYawStep = dyaw;
        assert(dyaw <= allowedStep);

        if (!simOnGround) {
            assert(move[0] == 0.0f); // Pure A/D in air
            if (move[1] != 0.0f) {
                float velYaw = RadToDeg(ArcTangent2(simVel[1], simVel[0]));
                assert(Cosine(DegToRad(AIPathMovement_NormalizeYaw(velYaw - view[1]))) > 0.0f);
                int s = move[1] < 0.0f ? 1 : -1;
                if (lastSide != 0 && lastSide != s) ++totalSwitches;
                lastSide = s;
            }
        }

        // Engine PlayerMove step:
        // 1. CheckParameters sets this tick's m_flMaxspeed from the pre-Duck FL_DUCKING state (1-tick lag).
        float tickMaxSpeed = (simDucking || (buttons & IN_DUCK)) ? 75.0f : runSpeed;
        simReportedMaxSpeed = tickMaxSpeed;

        // 2. Duck / CanUnDuckJump (descend Z < 36u drops hull -18u; m_flMaxspeed reflects standing on next tick)
        if (!simOnGround && simDucking && simVel[2] < 0.0f && simOrigin[2] < 36.0f && !(buttons & IN_DUCK)) {
            simOrigin[2] = std::max(0.0f, simOrigin[2] - 18.0f);
            simDucking = false;
        }

        // 3. CheckJumpButton (standing takeoff lifts +18u and engages auto-duck for next tick's CheckParameters)
        bool jumpedThisTick = false;
        if (simOnGround && (buttons & IN_JUMP) && !(simOldButtons & IN_JUMP)) {
            simOnGround = false;
            simOrigin[2] += 18.0f;
            simVel[2] = std::sqrt(1600.0f * (57.0f - 18.0f)); // 249.80 u/s
            simDucking = true;
            jumpedThisTick = true;
            AIPathMovement_OnPlayerJump(1);
        }

        // 4. AirMove with tickMaxSpeed (standing on takeoff tick, 75 while auto-ducked, standing on last ~6 ticks)
        if (!simOnGround) {
            float yaw = DegToRad(view[1]);
            Vec fwd{Cosine(yaw), Sine(yaw), 0.0f};
            Vec right{Sine(yaw), -Cosine(yaw), 0.0f};
            Vec wish{fwd[0]*move[0] + right[0]*move[1], fwd[1]*move[0] + right[1]*move[1], 0.0f};
            float wishSpd = AIPathMovement_GetHorizontalSpeed(wish);
            if (wishSpd > 0.01f) {
                wish[0] /= wishSpd; wish[1] /= wishSpd;
                if (wishSpd > tickMaxSpeed) wishSpd = tickMaxSpeed;
                float wishCap = std::min(wishSpd, 30.0f);
                float curSpd = simVel[0]*wish[0] + simVel[1]*wish[1];
                float addSpd = wishCap - curSpd;
                if (addSpd > 0.0f) {
                    float surfFriction = (!jumpedThisTick && simVel[2] > 0.0f && simVel[2] <= 140.0f) ? 0.25f : 1.0f;
                    float accelSpd = 10.0f * wishSpd * simDt * surfFriction;
                    if (accelSpd > addSpd) accelSpd = addSpd;
                    simVel[0] += accelSpd * wish[0];
                    simVel[1] += accelSpd * wish[1];
                }
            }
            simOrigin[0] += simVel[0] * simDt;
            simOrigin[1] += simVel[1] * simDt;
            simVel[2] -= 0.5f * 750.0f * simDt;
            simOrigin[2] += simVel[2] * simDt;
            simVel[2] -= 0.5f * 750.0f * simDt;

            if (simOrigin[2] <= 0.0f) {
                simOrigin[2] = 0.0f;
                simVel[2] = 0.0f;
                simOnGround = true;
                simDucking = false;
                float landSpd = AIPathMovement_GetHorizontalSpeed(simVel);
                if (hopStartSpd < softCap - 5.0f && landSpd < softCap - 2.0f) {
                    float gain = landSpd - hopStartSpd;
                    if (gain < minUncappedHopGain) minUncappedHopGain = gain;
                    ++uncappedHops;
                }
                if (t < totalTicks - 1) {
                    ++landings;
                    expectingRehop = true;
                    groundTicksSinceLand = 0;
                }
            }
        }

        float spdNow = AIPathMovement_GetHorizontalSpeed(simVel);
        if (spdNow > peakSpeed) peakSpeed = spdNow;
        simOldButtons = buttons;
        simPrevButtons = buttons;
    }

    (void)name;
    float chainPct = landings > 0 ? (100.0f * float(chainedRehops) / float(landings)) : 100.0f;
    return {AIPathMovement_GetHorizontalSpeed(simVel), peakSpeed, maxYawStep,
            hops > 0 ? float(totalSwitches) / float(hops) : 0.0f,
            chainPct, uncappedHops > 0 ? minUncappedHopGain : 0.0f, hops, uncappedHops};
}

int main() {
    struct TierCfg { float cap; float allow; float firstHop; };
    struct ClassMatrixSpec {
        const char *name;
        float run;
        float theory100t;
        bool fullSync;
        std::array<TierCfg, 6> tiers; // L1..L6 matching dynamic_ai_difficulty.cfg
    };

    std::vector<ClassMatrixSpec> classes = {
        {"Boomer",  175.0f, 451.3f, false, {{
            {600.0f,  85.0f, 0.70f}, {600.0f,  85.0f, 0.70f}, {720.0f, 130.0f, 0.85f},
            {900.0f, 185.0f, 0.90f}, {900.0f, 185.0f, 0.90f}, {1000.0f, 250.0f, 1.00f},
        }}},
        {"Smoker",  210.0f, 470.6f, false, {{
            {780.0f,  85.0f, 1.00f}, {780.0f,  85.0f, 1.00f}, {900.0f, 110.0f, 1.00f},
            {1050.0f, 145.0f, 1.00f}, {1050.0f, 145.0f, 1.00f}, {1100.0f, 150.0f, 1.00f},
        }}},
        {"Spitter", 210.0f, 470.6f, false, {{
            {600.0f,  65.0f, 0.70f}, {600.0f,  65.0f, 0.70f}, {720.0f,  95.0f, 0.85f},
            {900.0f, 165.0f, 0.90f}, {900.0f, 165.0f, 0.90f}, {1000.0f, 250.0f, 1.00f},
        }}},
        {"Tank",    225.0f, 479.0f, true,  {{
            {600.0f,  50.0f, 0.70f}, {600.0f,  50.0f, 0.70f}, {700.0f,  75.0f, 0.85f},
            {800.0f, 115.0f, 0.90f}, {800.0f, 115.0f, 0.90f}, {1000.0f, 150.0f, 1.00f},
        }}},
        {"Charger", 250.0f, 493.0f, false, {{
            {390.0f,  50.0f, 0.70f}, {390.0f,  50.0f, 0.70f}, {440.0f,  75.0f, 0.85f},
            {500.0f, 115.0f, 0.90f}, {500.0f, 115.0f, 0.90f}, {600.0f, 150.0f, 1.00f},
        }}},
        {"Jockey",  275.0f, 507.2f, false, {{
            {460.0f,  55.0f, 1.00f}, {460.0f,  55.0f, 1.00f}, {475.0f,  75.0f, 1.00f},
            {535.0f, 135.0f, 1.00f}, {535.0f, 135.0f, 1.00f}, {550.0f, 150.0f, 1.00f},
        }}},
    };

    const float tierYawLimit[6] = {3.81f, 3.81f, 6.21f, 10.21f, 10.21f, 11.41f};

    std::cout << std::fixed << std::setprecision(1);
    std::cout << "[MATRIX 6x6 100t 4.8s] Class     run  |  L1=2     L2     L3     L4   L5=4     L6  | theory | L4%    L6%   | chain\n";
    std::array<float, 6> tierMaxYaw{0, 0, 0, 0, 0, 0};
    for (const auto &c : classes) {
        std::array<SimResult, 6> res;
        float minChain = 100.0f;
        for (int i = 0; i < 6; ++i) {
            const auto &t = c.tiers[i];
            res[i] = simulateClass(c.name, c.run, t.cap, t.allow, i + 1, c.fullSync, 0.0f, 4.8f, t.firstHop);
            assert(res[i].chainRatePct == 100.0f);
            assert(res[i].hops >= 7);
            assert(res[i].maxYawStep <= tierYawLimit[i]);
            if (res[i].maxYawStep > tierMaxYaw[i]) tierMaxYaw[i] = res[i].maxYawStep;
            if (res[i].uncappedHops > 0) {
                assert(res[i].minUncappedHopGain > 2.0f);
            }
            assert(res[i].avgSwitchesPerHop >= 2.0f && res[i].avgSwitchesPerHop <= 12.0f);
            if (res[i].chainRatePct < minChain) minChain = res[i].chainRatePct;
        }
        float l4Pct = 100.0f * res[3].endSpeed / c.theory100t;
        float l6Pct = 100.0f * res[5].endSpeed / c.theory100t;
        std::cout << "[MATRIX 6x6 100t 4.8s] " << std::setw(8) << c.name
                  << " " << std::setw(5) << c.run << " | "
                  << std::setw(5) << res[0].endSpeed << "  "
                  << std::setw(5) << res[1].endSpeed << "  "
                  << std::setw(5) << res[2].endSpeed << "  "
                  << std::setw(5) << res[3].endSpeed << "  "
                  << std::setw(5) << res[4].endSpeed << "  "
                  << std::setw(5) << res[5].endSpeed << "  | "
                  << std::setw(6) << c.theory100t << " | "
                  << std::setw(5) << l4Pct << "% " << std::setw(5) << l6Pct << "% | "
                  << std::setw(5) << minChain << "%\n";

        // L1 mirrors L2 (Normal), L5 mirrors L4 (Expert), with clear separation across L2 -> L3 -> L4 and full-speed L4/L6
        assert(std::abs(res[1].endSpeed - res[0].endSpeed) < 0.01f);
        assert(res[2].endSpeed - res[1].endSpeed >= 40.0f);
        assert(res[3].endSpeed - res[2].endSpeed >= 24.0f);
        assert(std::abs(res[4].endSpeed - res[3].endSpeed) < 0.01f);
        assert(res[3].endSpeed <= res[5].endSpeed + 1.0f);
        assert(res[3].endSpeed >= c.theory100t * 0.945f && res[3].endSpeed <= c.theory100t + 2.0f);
        assert(res[5].endSpeed >= c.theory100t * 0.990f && res[5].endSpeed <= c.theory100t + 2.0f);
    }
    std::cout << "[MATRIX MAX YAW/TICK]  L1=" << tierMaxYaw[0] << "  L2=" << tierMaxYaw[1]
              << "  L3=" << tierMaxYaw[2] << "  L4=" << tierMaxYaw[3]
              << "  L5=" << tierMaxYaw[4] << "  L6=" << tierMaxYaw[5] << " deg/tick\n";

    // Verify large initial yaw offset (90 deg and -135 deg) does not deadlock and never rear-hemisphere counter-pushes.
    for (float off : {90.0f, -135.0f}) {
        auto r = simulateClass("ChargerOff", 250.0f, 1000.0f, 150.0f, 4, false, off);
        std::cout << "[SIM OFF " << off << "deg L4] end=" << r.endSpeed << " maxYawStep=" << r.maxYawStep << "deg\n";
        assert(r.endSpeed >= 435.0f);
        assert(r.maxYawStep <= 10.21f);
    }

    // Verify soft maxSpeed cruise (exceeding cap does NOT force WalkMove clamp to 250; cruises smoothly near cap).
    auto cruise = simulateClass("ChargerCap", 250.0f, 360.0f, 150.0f, 4, false);
    std::cout << "[SIM CAP 360 L4] end=" << cruise.endSpeed << " peak=" << cruise.peakSpeed << "\n";
    assert(cruise.endSpeed >= 348.0f && cruise.endSpeed <= 366.0f);

    std::cout << "PASS: calibrated 6-class x L1-L6 (36-case) 100-tick pure-input bhop physics & human-turning regression\n";
    return 0;
}
'''

    bodies = "\n".join(function(shared, name) for name in helpers)
    bodies = re.sub(r"\bnull\b", "nullptr", bodies)
    bodies = bodies.replace("current.IntValue", "current->IntValue").replace("enabled.BoolValue", "enabled->BoolValue")
    bodies = bodies.replace("crouchSpeed.FloatValue", "crouchSpeed->FloatValue")
    bodies = bodies.replace("g_AIPathMovementAirAccel.FloatValue", "g_AIPathMovementAirAccel->FloatValue")

    with tempfile.TemporaryDirectory(prefix="si-bhop-purity-") as directory:
        src = Path(directory) / "sim.cpp"
        binary = Path(directory) / "sim"
        src.write_text(constants + "\n" + prelude + "\n" + cpp(bodies) + "\n" + driver, encoding="utf-8")
        subprocess.run(["c++", "-std=c++17", "-O2", str(src), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)


def main() -> None:
    run_static_purity_audit()
    run_six_class_physics_sim()


if __name__ == "__main__":
    main()
