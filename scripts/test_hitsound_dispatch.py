#!/usr/bin/env python3
"""Exercise production l4d2_hitsound.sp dispatch, coalescing, fallback, and Event_InfectedDeath."""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "addons/sourcemod/scripting/extend/l4d2_hitsound.sp"


def extract_function(source: str, signature_prefix: str) -> str:
    m = re.search(rf"^{re.escape(signature_prefix)}\b", source, re.M)
    if not m:
        raise RuntimeError(f"Could not find function starting with: {signature_prefix}")
    start = m.start()
    brace = source.index("{", start) + 1
    depth = 1
    i = brace
    while depth:
        ch = source[i]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
        i += 1
    code = source[start:i]
    # Translate SourcePawn-only parameter/syntax tokens into valid C++17.
    code = re.sub(r"^public\s+", "", code)
    code = code.replace("const char[] ", "const char *")
    code = code.replace("any userid", "int userid")
    code = code.replace("Handle event", "int event")
    code = code.replace("Action ", "int ")
    return code


HOST = r'''
#include <cassert>
#include <cstdio>
#include <cstring>
#include <strings.h>
#include <string>
#include <vector>

constexpr int MAXPLAYERS = 32;
constexpr int MaxClients = MAXPLAYERS;
constexpr int PLATFORM_MAX_PATH = 256;
constexpr int SOUND_FROM_PLAYER = -2;
constexpr int SNDCHAN_STATIC = 6;
constexpr int SNDLEVEL_NORMAL = 75;
constexpr int HITSOUND_MAX_PENDING = 2;
constexpr int HITSOUND_MAX_WINDOW_SLOTS = 2;
constexpr int Plugin_Continue = 0;

enum SoundFeedbackPriority
{
    SOUND_FEEDBACK_NONE = 0,
    SOUND_FEEDBACK_HIT,
    SOUND_FEEDBACK_HEADSHOT,
    SOUND_FEEDBACK_KILL,
    SOUND_FEEDBACK_HEADSHOT_KILL
};

struct EmitRecord
{
    int client;
    std::string sample;
    int entity;
    int channel;
    int level;
    bool reliable;
};

struct ConVarStub { int val; };
ConVarStub cv_enable{1}, cv_sound_enable{1}, cv_pic_enable{0}, cv_blast{0};

bool GetConVarBool(const ConVarStub &cv) { return cv.val != 0; }
int GetConVarInt(const ConVarStub &cv) { return cv.val; }

bool g_ClientInGame[MAXPLAYERS + 1]{};
bool g_ClientFake[MAXPLAYERS + 1]{};
int g_ClientTeam[MAXPLAYERS + 1]{};
int g_IcHead[MAXPLAYERS + 1]{};
int g_IcKill[MAXPLAYERS + 1]{};
bool g_ChoiceStack = true;

bool g_ReliableSoundEnabled = true;
bool g_HasAnneFixesReliable = true;
bool g_ReliableNativeResult = true;
float g_ThrottleWindow = 0.025f;
float g_Now = 10.0f;

bool g_SoundFramePending[MAXPLAYERS + 1]{};
int g_PendingSoundCount[MAXPLAYERS + 1]{};
bool g_PendingAllowStack[MAXPLAYERS + 1]{};
SoundFeedbackPriority g_PendingSoundPriority[MAXPLAYERS + 1][HITSOUND_MAX_PENDING]{};
char g_PendingSoundSample[MAXPLAYERS + 1][HITSOUND_MAX_PENDING][PLATFORM_MAX_PATH]{};

float g_SoundWindowStart[MAXPLAYERS + 1]{};
int g_SoundWindowEmitCount[MAXPLAYERS + 1]{};
SoundFeedbackPriority g_SoundWindowMaxPriority[MAXPLAYERS + 1]{};
char g_SoundWindowSamples[MAXPLAYERS + 1][HITSOUND_MAX_WINDOW_SLOTS][PLATFORM_MAX_PATH]{};

std::vector<EmitRecord> g_Emitted;
std::vector<int> g_RequestedFrames;

struct EventStub
{
    int attacker = 0;
    bool headshot = false;
    bool blast = false;
    bool minigun = false;
    int weapon_id = 0;
} g_Event;

bool IsValidClient(int c) { return c >= 1 && c <= MaxClients && g_ClientInGame[c]; }
bool IsFakeClient(int c) { return g_ClientFake[c]; }
int GetClientTeam(int c) { return g_ClientTeam[c]; }
int GetClientUserId(int c) { return c + 100; }
int GetClientOfUserId(int uid) { return (uid >= 101 && uid <= 100 + MaxClients) ? (uid - 100) : 0; }
float GetEngineTime() { return g_Now; }
bool StrEqual(const char *a, const char *b, bool caseSensitive = true)
{
    return caseSensitive ? (std::strcmp(a, b) == 0) : (strcasecmp(a, b) == 0);
}
void strcopy(char *dst, size_t maxlen, const char *src)
{
    std::strncpy(dst, src, maxlen - 1);
    dst[maxlen - 1] = '\0';
}
bool ShouldStackFeedback(int, int) { return g_ChoiceStack; }
bool ShouldShowIconFeedback(int, bool) { return false; }
bool ShouldPlaySoundFeedback(int, bool) { return true; }
void ShowOverlayBySet(int, int, int) {}
bool GetKillSoundSample(int, bool headshot, char *out, size_t maxlen, int &choice)
{
    choice = 1;
    strcopy(out, maxlen, headshot ? "hitsound/headshot3.mp3" : "hitsound/kill3.mp3");
    return true;
}

int GetEventInt(int, const char *key)
{
    if (std::strcmp(key, "attacker") == 0) return g_Event.attacker;
    if (std::strcmp(key, "weapon_id") == 0) return g_Event.weapon_id;
    return 0;
}
bool GetEventBool(int, const char *key)
{
    if (std::strcmp(key, "headshot") == 0) return g_Event.headshot;
    if (std::strcmp(key, "blast") == 0) return g_Event.blast;
    if (std::strcmp(key, "minigun") == 0) return g_Event.minigun;
    return false;
}

bool AnneFixes_EmitSoundToClientReliable(int client, const char *sample, int entity, int channel, int level)
{
    if (!g_ReliableNativeResult) return false;
    g_Emitted.push_back({client, sample, entity, channel, level, true});
    return true;
}
void EmitSoundToClient(int client, const char *sample, int entity, int channel, int level)
{
    g_Emitted.push_back({client, sample, entity, channel, level, false});
}

void Frame_PlayPendingSoundFeedback(int userid);
void RequestFrame(void (*)(int), int userid)
{
    g_RequestedFrames.push_back(userid);
}

void FlushFrames()
{
    auto frames = g_RequestedFrames;
    g_RequestedFrames.clear();
    for (int uid : frames)
        Frame_PlayPendingSoundFeedback(uid);
}
'''

TESTS = r'''
void SetupClient(int client)
{
    g_ClientInGame[client] = true;
    g_ClientFake[client] = false;
    g_ClientTeam[client] = 2;
    ResetClientSoundFeedbackState(client);
    g_Emitted.clear();
    g_RequestedFrames.clear();
    cv_enable.val = 1;
    cv_sound_enable.val = 1;
    cv_blast.val = 0;
    g_ReliableSoundEnabled = true;
    g_HasAnneFixesReliable = true;
    g_ReliableNativeResult = true;
    g_ThrottleWindow = 0.025f;
    g_ChoiceStack = true;
    g_Now = 100.0f;
}

int main()
{
    const int c = 1;

    // 1. Set #9 ("原叮"): lethal headshot emits BOTH bell_normal.wav (HEADSHOT_KILL) and littlereward.wav (HEADSHOT)
    //    on SNDCHAN_STATIC (6) + SNDLEVEL_NORMAL (75) via reliable transport.
    SetupClient(c);
    QueueSoundFeedback(c, 9, "ui/littlereward.wav", SOUND_FEEDBACK_HEADSHOT);
    QueueSoundFeedback(c, 9, "level/bell_normal.wav", SOUND_FEEDBACK_HEADSHOT_KILL);
    assert(g_RequestedFrames.size() == 1);
    FlushFrames();
    assert(g_Emitted.size() == 2);
    assert(g_Emitted[0].sample == "level/bell_normal.wav");
    assert(g_Emitted[1].sample == "ui/littlereward.wav");
    for (const auto &r : g_Emitted)
    {
        assert(r.client == c && r.entity == SOUND_FROM_PLAYER);
        assert(r.channel == SNDCHAN_STATIC && r.level == SNDLEVEL_NORMAL && r.reliable);
    }

    // 2. Shotgun 12-pellet horde blast (stack=1): 8 hits + 3 kills + 1 headshot kill in 1 tick
    //    coalesces to at most 2 distinct highest-priority sounds (headshot3 + kill3), never 12!
    SetupClient(c);
    for (int i = 0; i < 8; ++i)
        QueueSoundFeedback(c, 1, "hitsound/hit3.mp3", SOUND_FEEDBACK_HIT);
    for (int i = 0; i < 3; ++i)
        QueueSoundFeedback(c, 1, "hitsound/kill3.mp3", SOUND_FEEDBACK_KILL);
    QueueSoundFeedback(c, 1, "hitsound/headshot3.mp3", SOUND_FEEDBACK_HEADSHOT_KILL);
    FlushFrames();
    assert(g_Emitted.size() == 2);
    assert(g_Emitted[0].sample == "hitsound/headshot3.mp3");
    assert(g_Emitted[1].sample == "hitsound/kill3.mp3");

    // 3. Shotgun 12-pellet body hits (identical sample, stack=1): coalesces to 1 crisp sound.
    SetupClient(c);
    for (int i = 0; i < 12; ++i)
        QueueSoundFeedback(c, 1, "hitsound/hit3.mp3", SOUND_FEEDBACK_HIT);
    FlushFrames();
    assert(g_Emitted.size() == 1);
    assert(g_Emitted[0].sample == "hitsound/hit3.mp3");

    // 4. Duplicate sample in slot 1 gets priority upgraded and swapped to slot 0 without duplicating.
    SetupClient(c);
    QueueSoundFeedback(c, 1, "hitsound/kill3.mp3", SOUND_FEEDBACK_KILL);
    QueueSoundFeedback(c, 1, "hitsound/headshot3.mp3", SOUND_FEEDBACK_HEADSHOT);
    QueueSoundFeedback(c, 1, "hitsound/headshot3.mp3", SOUND_FEEDBACK_HEADSHOT_KILL);
    FlushFrames();
    assert(g_Emitted.size() == 2);
    assert(g_Emitted[0].sample == "hitsound/headshot3.mp3");
    assert(g_Emitted[1].sample == "hitsound/kill3.mp3");

    // 5. Melee sweep across 3 consecutive ticks (0ms, 10ms, 20ms) with same sample:
    //    emits once at 0ms, deduplicates at 10ms and 20ms, emits again at 30ms (new window).
    SetupClient(c);
    g_Now = 200.000f;
    QueueSoundFeedback(c, 1, "hitsound/kill3.mp3", SOUND_FEEDBACK_KILL);
    FlushFrames();
    assert(g_Emitted.size() == 1);

    g_Now = 200.010f;
    QueueSoundFeedback(c, 1, "hitsound/kill3.mp3", SOUND_FEEDBACK_KILL);
    FlushFrames();
    assert(g_Emitted.size() == 1);

    g_Now = 200.020f;
    QueueSoundFeedback(c, 1, "hitsound/kill3.mp3", SOUND_FEEDBACK_KILL);
    FlushFrames();
    assert(g_Emitted.size() == 1);

    g_Now = 200.030f;
    QueueSoundFeedback(c, 1, "hitsound/kill3.mp3", SOUND_FEEDBACK_KILL);
    FlushFrames();
    assert(g_Emitted.size() == 2);

    // 6. Fastest L4D2 weapon (Uzi 62.5ms, Minigun 50ms): every shot plays, zero throttling.
    SetupClient(c);
    for (int shot = 0; shot < 10; ++shot)
    {
        g_Now = 300.0f + shot * 0.050f;
        QueueSoundFeedback(c, 1, "hitsound/hit3.mp3", SOUND_FEEDBACK_HIT);
        FlushFrames();
    }
    assert(g_Emitted.size() == 10);

    // 7. Merge mode (stack=0): strictly 1 per tick; allows 1 higher-priority upgrade inside 25ms window,
    //    suppresses lower-or-equal priority inside 25ms window.
    SetupClient(c);
    g_ChoiceStack = false;
    g_Now = 400.000f;
    QueueSoundFeedback(c, 1, "hitsound/hit3.mp3", SOUND_FEEDBACK_HIT);
    QueueSoundFeedback(c, 1, "hitsound/headshot3.mp3", SOUND_FEEDBACK_HEADSHOT);
    FlushFrames();
    assert(g_Emitted.size() == 1);
    assert(g_Emitted[0].sample == "hitsound/headshot3.mp3");

    // Lower priority 10ms later -> suppressed.
    g_Now = 400.010f;
    QueueSoundFeedback(c, 1, "hitsound/hit3.mp3", SOUND_FEEDBACK_HIT);
    FlushFrames();
    assert(g_Emitted.size() == 1);

    // Strictly higher priority (HEADSHOT_KILL > HEADSHOT) 15ms later -> allowed once!
    g_Now = 400.015f;
    QueueSoundFeedback(c, 1, "hitsound/kill3.mp3", SOUND_FEEDBACK_HEADSHOT_KILL);
    FlushFrames();
    assert(g_Emitted.size() == 2);
    assert(g_Emitted[1].sample == "hitsound/kill3.mp3");

    // 8. Window disabled (sm_hitsound_throttle_window 0.0): still coalesces same tick, emits every next tick.
    SetupClient(c);
    g_ThrottleWindow = 0.0f;
    g_Now = 500.000f;
    QueueSoundFeedback(c, 1, "hitsound/hit3.mp3", SOUND_FEEDBACK_HIT);
    QueueSoundFeedback(c, 1, "hitsound/hit3.mp3", SOUND_FEEDBACK_HIT);
    FlushFrames();
    assert(g_Emitted.size() == 1);
    g_Now = 500.010f;
    QueueSoundFeedback(c, 1, "hitsound/hit3.mp3", SOUND_FEEDBACK_HIT);
    FlushFrames();
    assert(g_Emitted.size() == 2);

    // 9. Fallback when anne_fixes unavailable or disabled: still uses SNDCHAN_STATIC + SNDLEVEL_NORMAL.
    SetupClient(c);
    g_HasAnneFixesReliable = false;
    QueueSoundFeedback(c, 1, "hitsound/hit3.mp3", SOUND_FEEDBACK_HIT);
    FlushFrames();
    assert(g_Emitted.size() == 1 && !g_Emitted[0].reliable);
    assert(g_Emitted[0].channel == SNDCHAN_STATIC && g_Emitted[0].level == SNDLEVEL_NORMAL);

    SetupClient(c);
    g_HasAnneFixesReliable = true;
    g_ReliableNativeResult = false; // e.g. anne_fixes_reliable_sound 0
    QueueSoundFeedback(c, 1, "hitsound/hit3.mp3", SOUND_FEEDBACK_HIT);
    FlushFrames();
    assert(g_Emitted.size() == 1 && !g_Emitted[0].reliable);
    assert(g_Emitted[0].channel == SNDCHAN_STATIC && g_Emitted[0].level == SNDLEVEL_NORMAL);

    // 10. Event_InfectedDeath weapon_id==0 truth table.
    // 10a: Mounted minigun (weapon_id=0, minigun=true, blast=false) -> MUST PLAY!
    SetupClient(c);
    g_Event = {GetClientUserId(c), false, false, true, 0};
    Event_InfectedDeath(0, "infected_death", false);
    FlushFrames();
    assert(g_Emitted.size() == 1 && g_Emitted[0].sample == "hitsound/kill3.mp3");

    // 10b: Fire death (weapon_id=0, minigun=false, blast=false) -> MUST NOT PLAY!
    SetupClient(c);
    cv_blast.val = 1;
    g_Event = {GetClientUserId(c), false, false, false, 0};
    Event_InfectedDeath(0, "infected_death", false);
    FlushFrames();
    assert(g_Emitted.empty());

    // 10c: Blast death (weapon_id=0, minigun=false, blast=true): blocked when cv_blast=0, plays when cv_blast=1.
    SetupClient(c);
    cv_blast.val = 0;
    g_Event = {GetClientUserId(c), false, true, false, 0};
    Event_InfectedDeath(0, "infected_death", false);
    FlushFrames();
    assert(g_Emitted.empty());

    SetupClient(c);
    cv_blast.val = 1;
    g_Event = {GetClientUserId(c), false, true, false, 0};
    Event_InfectedDeath(0, "infected_death", false);
    FlushFrames();
    assert(g_Emitted.size() == 1 && g_Emitted[0].sample == "hitsound/kill3.mp3");

    // 10d: Normal weapon headshot kill (weapon_id=5, headshot=true) -> plays headshot sound.
    SetupClient(c);
    g_Event = {GetClientUserId(c), true, false, false, 5};
    Event_InfectedDeath(0, "infected_death", false);
    FlushFrames();
    assert(g_Emitted.size() == 1 && g_Emitted[0].sample == "hitsound/headshot3.mp3");

    puts("PASS: all 10 hitsound dispatch, throttling, fallback, and Event_InfectedDeath scenarios passed");
    return 0;
}
'''


def main() -> int:
    source = SOURCE.read_text(encoding="utf-8")
    extracted = "\n\n".join(
        extract_function(source, sig)
        for sig in (
            "static void EmitHitsoundToClient(",
            "static void ResetPendingSoundFeedback(",
            "static void ResetSoundWindowState(",
            "static void ResetClientSoundFeedbackState(",
            "static bool IsSampleEmittedInWindow(",
            "static void QueueSoundFeedback(",
            "public void Frame_PlayPendingSoundFeedback(",
            "public Action Event_InfectedDeath(",
        )
    )
    cpp_code = HOST + "\n" + extracted + "\n" + TESTS
    with tempfile.TemporaryDirectory(prefix="hitsound-dispatch-test-") as td:
        cpp_path = Path(td) / "test.cpp"
        bin_path = Path(td) / "test_bin"
        cpp_path.write_text(cpp_code, encoding="utf-8")
        subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Wno-unused-parameter", str(cpp_path), "-o", str(bin_path)], check=True)
        subprocess.run([str(bin_path)], check=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
