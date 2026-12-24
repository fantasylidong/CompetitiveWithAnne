#!/usr/bin/env python3
"""Exercise the cleaner's actual predicates, compact tracking, hooks and batch code with fake engine state."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


def main():
    root = Path(__file__).resolve().parents[1]
    source = (root / "addons/sourcemod/scripting/extend/anne_entity_cleaner.sp").read_text()
    names = [
        "ResetTracking", "TrackEntity", "ForgetEntity",
        "OnMapStart", "OnMapEnd", "OnEntityCreated", "OnEntityDestroyed",
        "BeamSpotlightSpawnPost", "ScanExistingItemBeams",
        "OnClientPutInServer", "OnClientDisconnect", "Event_PlayerTeam",
        "SyncClientWeaponHooks", "UnhookClientWeapon",
        "WeaponDropPost", "WeaponEquipPost", "Event_Drop", "Event_Death",
        "IsNetworkEntity", "IsOrdinaryWeapon", "PruneTrackedCandidates",
        "HasProtectedIdentity", "IsAttachedOrOwned",
        "CollectProtectedPlayerPositions", "IsFarFromPlayerPositions", "IsEligible",
        "IsRoundEndFlushable", "FlushTrackedForRoundEnd", "Event_RoundEnd",
        "CountUsedEdicts", "CleanupBatch", "VerifyPreviousBatch",
        "Timer_Check", "Command_Clean",
    ]
    functions = []
    for name in names:
        match = re.search(rf"^(?:public )?\w+ {name}\([^\n]*\)\n\{{.*?^\}}", source, re.M | re.S)
        if not match:
            raise AssertionError(f"Missing actual function: {name}")
        body = match.group().removeprefix("public ").replace("const char[]", "const char*")
        body = re.sub(r"\bnull\b", "nullptr", body)
        body = re.sub(r"static const char (\w+)\[\]\[\]", r"static const char* \1[]", body)
        for array in ("weapons", "parents", "children"):
            body = body.replace(f"sizeof({array})", f"int(std::size({array}))")
        functions.append(body)
    kinds = re.search(r"^enum CleanupKind\n\{.*?^\};", source, re.M | re.S).group()
    constants = "\n".join(re.findall(r"^#define (?:MAX_EDICTS|MAX_BATCH) \d+$", source, re.M))
    harness = r'''
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <functional>
#include <iostream>
#include <iterator>
#include <set>
#include <string>
#include <vector>
CONSTANTS
KINDS
constexpr int INVALID_ENT_REFERENCE=-1, MAXPLAYERS=4, MaxClients=4, Prop_Data=1, Prop_Send=0, Plugin_Continue=0, Plugin_Handled=1;
constexpr int SDKHook_SpawnPost=1, SDKHook_WeaponDropPost=2, SDKHook_WeaponEquipPost=3;
using Action=int; using Handle=int;
struct FakeFile { int lines=0; };
using File = FakeFile*;
struct Cvar { int IntValue=0; float FloatValue=0; bool BoolValue=false; };
Cvar g_Enable, g_Threshold, g_Target, g_Batch, g_Age, g_DropAge, g_Distance;
int g_Refs[MAX_EDICTS], g_TrackedList[MAX_EDICTS], g_TrackedPos[MAX_EDICTS], g_TrackedCount;
int g_QueuedRefs[MAX_BATCH], g_QueuedCount, g_BeforeUsed;
CleanupKind g_Kinds[MAX_EDICTS]; float g_Since[MAX_EDICTS], g_NextReport, g_NextCleanup, now;
bool g_LateLoad, g_MapRunning, g_Baseline, g_Cleaning, g_bWeaponHooked[MAXPLAYERS+1];
char g_LogPath[32];
struct Entity {
    bool valid=false, spawnHooked=false;
    int serial=1, hammer=0, owner=-1, weaponOwner=-1, parent=-1, child=-1, life=2, health=0;
    std::string classname="", name="", global="", parentField="m_pParent", childField="m_pChild";
    float origin[3]={5000,0,0};
    std::set<std::string> missing;
} entities[MAX_EDICTS];
struct Player {
    bool ingame=false, fake=false;
    int team=2, dropHooks=0, equipHooks=0;
    float origin[3]={0,0,0};
} players[MaxClients+1];
struct Event {
    int userid=0, entityid=0, propid=0, team=0;
    int GetInt(const char* key) {
        if (std::strcmp(key,"userid")==0) return userid;
        if (std::strcmp(key,"entityid")==0) return entityid;
        if (std::strcmp(key,"team")==0) return team;
        assert(std::strcmp(key,"propid")==0); return propid;
    }
};
int GetClientOfUserId(int userid) {
    if (userid>=1001 && userid<=1000+MaxClients && players[userid-1000].ingame) return userid-1000;
    return 0;
}
std::vector<int> deletes; std::function<void(int)> on_remove;
int reported=1800, snapshots=0, edictChecks=0, logOpens=0, logLines=0;
float GetGameTime() { return now; }
int GetMaxEntities() { return MAX_EDICTS; }
int GetEntityCount() { return reported; }
bool IsValidEntity(int e) { return e>=0 && e<MAX_EDICTS && entities[e].valid; }
bool IsValidEdict(int e) { edictChecks++; return IsValidEntity(e); }
int EntIndexToEntRef(int e) { assert(IsValidEntity(e)); return entities[e].serial*4096+e; }
int EntRefToEntIndex(int r) {
    if (r<0) return -1;
    int e=r%4096;
    return IsValidEntity(e) && entities[e].serial==r/4096 ? e : -1;
}
bool StrEqual(const char* a,const char* b) { return std::strcmp(a,b)==0; }
void strcopy(char* out,int size,const char* value) { std::snprintf(out,size,"%s",value); }
void GetEntityClassname(int e,char* out,int size) { strcopy(out,size,entities[e].classname.c_str()); }
bool HasEntProp(int e,int prop,const char* field) {
    static std::set<std::string> fields={"m_iHammerID","m_iName","m_iGlobalname","m_hOwnerEntity",
        "m_vecAbsOrigin","m_lifeState","m_iHealth"};
    if (entities[e].missing.count(field)) return false;
    if (StrEqual(field,"m_hOwner")) return prop==Prop_Send;
    return prop==Prop_Data && (fields.count(field) || entities[e].parentField==field || entities[e].childField==field);
}
int GetEntProp(int e,int,const char* field) {
    assert(HasEntProp(e,Prop_Data,field));
    if (StrEqual(field,"m_iHammerID")) return entities[e].hammer;
    if (StrEqual(field,"m_lifeState")) return entities[e].life;
    assert(StrEqual(field,"m_iHealth")); return entities[e].health;
}
int GetEntPropEnt(int e,int prop,const char* field) {
    assert(HasEntProp(e,prop,field));
    if (StrEqual(field,"m_hOwnerEntity")) return entities[e].owner;
    if (StrEqual(field,"m_hOwner")) return entities[e].weaponOwner;
    if (entities[e].parentField==field) return entities[e].parent;
    assert(entities[e].childField==field); return entities[e].child;
}
void GetEntPropString(int e,int,const char* field,char* out,int size) {
    assert(HasEntProp(e,Prop_Data,field));
    strcopy(out,size,(StrEqual(field,"m_iName") ? entities[e].name : entities[e].global).c_str());
}
void GetEntPropVector(int e,int,const char* field,float out[3]) {
    assert(HasEntProp(e,Prop_Data,field)); std::copy_n(entities[e].origin,3,out);
}
bool IsClientInGame(int c) { return c>=1 && c<=MaxClients && players[c].ingame; }
bool IsFakeClient(int c) { return players[c].fake; }
int GetClientTeam(int c) { return players[c].team; }
void GetClientAbsOrigin(int c,float out[3]) { std::copy_n(players[c].origin,3,out); }
float GetVectorDistance(const float a[3],const float b[3],bool squared) {
    float d=0; for(int i=0;i<3;i++) d+=(a[i]-b[i])*(a[i]-b[i]); return squared ? d : std::sqrt(d);
}
void FormatTime(char* out,int size,const char*) { strcopy(out,size,"12/07/2026 - 00:00:00"); }
File OpenFile(const char*,const char*) { logOpens++; return new FakeFile{}; }
void WriteFileLine(File f,const char*,...) { assert(f!=nullptr); f->lines++; logLines++; }
void LogToFileEx(const char*,const char*,...) {}
void ConsoleLine(int,const char*,...) {}
void WriteSnapshot(int) { snapshots++; }
void RemoveEntity(int e) { deletes.push_back(e); if(on_remove) on_remove(e); }
template<class Fn> void SDKHook(int entity, int type, Fn) {
    if (type==SDKHook_SpawnPost) { entities[entity].spawnHooked=true; }
    else if (type==SDKHook_WeaponDropPost) { players[entity].dropHooks++; }
    else if (type==SDKHook_WeaponEquipPost) { players[entity].equipHooks++; }
}
template<class Fn> void SDKUnhook(int entity, int type, Fn) {
    if (type==SDKHook_SpawnPost) { entities[entity].spawnHooked=false; }
    else if (type==SDKHook_WeaponDropPost) { assert(players[entity].dropHooks>0); players[entity].dropHooks--; }
    else if (type==SDKHook_WeaponEquipPost) { assert(players[entity].equipHooks>0); players[entity].equipHooks--; }
}
void SyncClientWeaponHooks(int client, int team);
void UnhookClientWeapon(int client);
void WeaponDropPost(int client, int weapon);
void WeaponEquipPost(int client, int weapon);
void BeamSpotlightSpawnPost(int entity);
void ScanExistingItemBeams();
bool IsNetworkEntity(int entity);
bool IsOrdinaryWeapon(const char* classname);
void PruneTrackedCandidates();
bool HasProtectedIdentity(int entity, CleanupKind kind);
bool IsAttachedOrOwned(int entity);
int CollectProtectedPlayerPositions(float positions[MAXPLAYERS+1][3]);
bool IsFarFromPlayerPositions(int entity, const float positions[MAXPLAYERS+1][3], int playerCount, float distSq);
bool IsEligible(int entity, float now, const float playerPos[MAXPLAYERS+1][3], int playerCount, float distSq);
bool IsRoundEndFlushable(int entity);
int FlushTrackedForRoundEnd();
int CountUsedEdicts();
int CleanupBatch(int budget);
void VerifyPreviousBatch(int used);
FUNCTIONS
bool check_eligible(int entity, float t) {
    float pos[MAXPLAYERS+1][3];
    int count = CollectProtectedPlayerPositions(pos);
    float d = g_Distance.FloatValue;
    return IsEligible(entity, t, pos, count, d * d);
}
void assert_compact_invariants() {
    assert(g_TrackedCount >= 0 && g_TrackedCount < MAX_EDICTS);
    int nonNone = 0;
    for (int e = 0; e < MAX_EDICTS; e++) {
        if (g_Kinds[e] != Cleanup_None) {
            nonNone++;
            int pos = g_TrackedPos[e];
            assert(pos >= 0 && pos < g_TrackedCount && g_TrackedList[pos] == e);
        } else {
            assert(g_TrackedPos[e] == -1);
        }
    }
    assert(nonNone == g_TrackedCount);
}
void reset() {
    for(auto &e:entities) e=Entity{};
    for(auto &p:players) p=Player{};
    for(int c=0;c<=MAXPLAYERS;c++) g_bWeaponHooked[c]=false;
    players[1].ingame=true; players[1].team=2;
    deletes.clear(); on_remove=nullptr; now=0; reported=1800; snapshots=0; edictChecks=0; logOpens=0; logLines=0;
    g_LateLoad=false;
    g_Enable.BoolValue=true; g_Threshold.IntValue=1800; g_Target.IntValue=1700;
    g_Batch.IntValue=32; g_Age.FloatValue=30; g_DropAge.FloatValue=120; g_Distance.FloatValue=1500;
    OnMapStart();
}
void create(int e,const char* cls,const char* name="") {
    entities[e]=Entity{}; entities[e].valid=true; entities[e].classname=cls; entities[e].name=name;
    OnEntityCreated(e,cls);
    if (entities[e].spawnHooked) {
        BeamSpotlightSpawnPost(e);
        assert(!entities[e].spawnHooked); // SpawnPost unhooks itself after firing once.
    }
}
void occupy_protected_slots(int count) {
    for(int e=200;e<200+count;e++) create(e,"logic_relay","map_logic");
}
void finish_deletes() {
    for(int e:deletes) { entities[e].valid=false; entities[e].serial++; OnEntityDestroyed(e); }
    deletes.clear();
}
int main() {
    reset();
    // Beam tracking via SpawnPost without full 2048 RefreshCandidates scan.
    create(100,"beam_spotlight","l4d_random_beam_item");
    assert(g_Kinds[100]==Cleanup_ItemBeam && g_TrackedCount==1);
    assert_compact_invariants();
    // Non-Anne beam_spotlight must not be tracked.
    create(102,"beam_spotlight","map_beam");
    assert(g_Kinds[102]==Cleanup_None && g_TrackedCount==1);

    now=29.9f; assert(!check_eligible(100,now)); now=30; assert(check_eligible(100,now));
    entities[100].hammer=12; assert(!check_eligible(100,now)); entities[100].hammer=0;
    entities[100].parent=200; assert(!check_eligible(100,now)); entities[100].parent=-1;
    entities[100].child=201; assert(!check_eligible(100,now)); entities[100].child=-1;
    entities[100].owner=1; assert(!check_eligible(100,now)); entities[100].owner=-1;
    entities[100].weaponOwner=1; assert(!check_eligible(100,now)); entities[100].weaponOwner=-1;
    for(const char* field:{"m_pParent","m_hMoveParent","m_hParent"}) {
        entities[100].parentField=field; entities[100].parent=2; assert(!check_eligible(100,now));
        entities[100].parent=-1; assert(check_eligible(100,now));
    }
    entities[100].parentField="m_pParent";
    entities[100].childField="m_hMoveChild"; entities[100].child=2; assert(!check_eligible(100,now));
    entities[100].child=-1; assert(check_eligible(100,now)); entities[100].childField="m_pChild";
    entities[100].global="quest"; assert(!check_eligible(100,now)); entities[100].global="";
    for(const char* field:{"m_iHammerID","m_iName","m_pParent","m_hOwnerEntity","m_vecAbsOrigin"}) {
        entities[100].missing.insert(field); assert(!check_eligible(100,now)); entities[100].missing.erase(field);
    }
    entities[100].name="map_beam"; assert(!check_eligible(100,now)); entities[100].name="l4d_random_beam_item";
    entities[100].origin[0]=1500; assert(!check_eligible(100,now)); entities[100].origin[0]=1501; assert(check_eligible(100,now));
    players[2].ingame=true; players[2].team=3; players[2].origin[0]=1501; assert(!check_eligible(100,now));
    players[2].fake=true; assert(check_eligible(100,now)); players[2].ingame=false;
    players[1].ingame=false; assert(!check_eligible(100,now)); players[1].ingame=true;
    entities[100].serial++; assert(!check_eligible(100,now)); PruneTrackedCandidates(); assert(!check_eligible(100,now) && g_TrackedCount==0);
    assert_compact_invariants();

    // Late load: OnMapStart scans pre-existing beams and hooks Team 2 once without double-hooking.
    reset();
    entities[105]=Entity{}; entities[105].valid=true; entities[105].classname="beam_spotlight"; entities[105].name="l4d_random_beam_item";
    players[2].ingame=true; players[2].team=3;
    g_LateLoad=true;
    OnMapStart();
    assert(!g_LateLoad && g_Kinds[105]==Cleanup_ItemBeam && g_TrackedCount==1);
    assert(players[1].dropHooks==1 && players[1].equipHooks==1 && g_bWeaponHooked[1]);
    assert(players[2].dropHooks==0 && players[2].equipHooks==0 && !g_bWeaponHooked[2]);
    // Dynamic player_team hook/unhook and disconnect/map-end lifecycle.
    Event_PlayerTeam(Event{1002,0,0,2},"player_team",false);
    assert(players[2].dropHooks==1 && players[2].equipHooks==1 && g_bWeaponHooked[2]);
    Event_PlayerTeam(Event{1002,0,0,3},"player_team",false);
    assert(players[2].dropHooks==0 && players[2].equipHooks==0 && !g_bWeaponHooked[2]);
    OnClientDisconnect(1);
    assert(players[1].dropHooks==0 && players[1].equipHooks==0 && !g_bWeaponHooked[1]);

    reset(); create(110,"weapon_rifle"); now=500; PruneTrackedCandidates(); assert(!check_eligible(110,now));
    WeaponDropPost(1,110); now=619.9f; assert(!check_eligible(110,now)); now=620; assert(check_eligible(110,now));
    entities[110].name="quest_gun"; assert(!check_eligible(110,now)); entities[110].name="";
    WeaponEquipPost(1,110); assert(!check_eligible(110,now) && g_TrackedCount==0); WeaponDropPost(1,110);
    now=740; assert(check_eligible(110,now)); entities[110].owner=1; PruneTrackedCandidates();
    entities[110].owner=-1; assert(!check_eligible(110,now) && g_TrackedCount==0); // No synthetic age on a later unobserved drop.
    for(const char* cls:{"weapon_gascan","weapon_cola_bottles","weapon_gnome","weapon_spawn",
        "weapon_rifle_spawn","weapon_chainsaw","weapon_melee","weapon_custom","pipe_bomb_projectile",
        "molotov_projectile","tank_rock","ability_lunge","point_hurt","info_particle_system","logic_relay"}) {
        create(111,cls); WeaponDropPost(1,111); now+=200; assert(!check_eligible(111,now));
        TrackEntity(111,Cleanup_DroppedWeapon); g_Since[111]=0;
        assert(!check_eligible(111,now)); // Revalidation rejects a changed classname too.
        ForgetEntity(111);
    }
    assert_compact_invariants();

    reset(); create(120,"infected"); TrackEntity(120,Cleanup_DeadCommon); now=30;
    assert(check_eligible(120,now)); entities[120].life=0; assert(!check_eligible(120,now));
    entities[120].life=1; assert(!check_eligible(120,now)); entities[120].life=2;
    entities[120].health=1; assert(!check_eligible(120,now)); entities[120].health=0;
    entities[120].classname="witch"; assert(!check_eligible(120,now));

    reset(); create(100,"weapon_rifle");
    Event_Drop(Event{9999,0,100,0},"weapon_drop",false); assert(g_Kinds[100]==Cleanup_None);
    Event_Drop(Event{1001,0,100,0},"weapon_drop",false); assert(g_Kinds[100]==Cleanup_DroppedWeapon);
    create(101,"infected"); Event_Death(Event{1001,101,0,0},"player_death",false); assert(g_Kinds[101]==Cleanup_None);
    Event_Death(Event{0,101,0,0},"player_death",false); assert(g_Kinds[101]==Cleanup_DeadCommon);
    assert_compact_invariants();

    // Idle fast-path skips CountUsedEdicts once baseline is emitted and pressure < threshold.
    reset(); create(100,"beam_spotlight","l4d_random_beam_item");
    now=30; reported=500;
    Timer_Check(0); assert(snapshots==1 && !g_Baseline); // Baseline scan runs once.
    edictChecks=0;
    Timer_Check(0); assert(edictChecks==0 && deletes.empty()); // Idle fast-path: 0 edict scans.

    reset(); create(100,"beam_spotlight","l4d_random_beam_item");
    now=30; reported=2048; Timer_Check(0); assert(deletes.empty()); // A high engine watermark is not pressure.

    reset(); occupy_protected_slots(1790); for(int e=100;e<140;e++) create(e,"beam_spotlight","l4d_random_beam_item");
    now=30; logOpens=0; logLines=0;
    Timer_Check(0); assert(deletes.size()==32 && g_QueuedCount==32 && logOpens==1 && logLines==32); // Single batched file open.
    assert(CountUsedEdicts()==1830); // RemoveEntity is deliberately deferred in the mock engine.
    Command_Clean(0,0); assert(deletes.size()==32); finish_deletes();
    now=32; reported=1700; Timer_Check(0); assert(g_QueuedCount==8 && CountUsedEdicts()==1798 && deletes.size()==8);
    finish_deletes(); now=34; Timer_Check(0); assert(deletes.empty()); // No fallback deletion of protected objects.
    assert(g_Cleaning); // Threshold starts a cycle; it continues toward the lower target.
    g_Enable.BoolValue=false; reported=2048; now=35; Timer_Check(0); Command_Clean(0,0); assert(deletes.empty() && !g_Cleaning);
    create(150,"beam_spotlight","l4d_random_beam_item"); now=65;
    g_Enable.BoolValue=true; g_Threshold.IntValue=1791; g_Target.IntValue=1900; Timer_Check(0); assert(deletes.size()==1);
    finish_deletes(); now=67; Timer_Check(0); assert(!g_Cleaning); // Inverted target clamps below threshold.
    assert_compact_invariants();

    reset(); occupy_protected_slots(1820); for(int e=100;e<140;e++) create(e,"beam_spotlight","l4d_random_beam_item");
    now=30; Command_Clean(0,0); assert(deletes.size()==32); finish_deletes();
    now=30.1f; Timer_Check(0); Command_Clean(0,0); assert(deletes.empty());
    now=32; Timer_Check(0); assert(deletes.size()==8); // Timer and manual requests share a real cooldown.

    reset(); occupy_protected_slots(1640);
    for(int e=5;e<165;e++) create(e,"beam_spotlight","l4d_random_beam_item");
    assert(CountUsedEdicts()==1800);
    int removed=0;
    for(now=30;now<=38;now+=2) { Timer_Check(0); removed+=deletes.size(); finish_deletes(); }
    assert(removed==100 && CountUsedEdicts()==1700 && !g_Cleaning); // Default target reached exactly.
    assert_compact_invariants();

    reset(); create(100,"beam_spotlight","l4d_random_beam_item"); create(101,"beam_spotlight","l4d_random_beam_item");
    now=30;
    on_remove=[](int e) { if(e==100) entities[101].serial++; }; // Another plugin destroys/reuses a later candidate.
    assert(CleanupBatch(2)==1 && deletes.size()==1 && deletes[0]==100);
    OnMapEnd(); now=500; Timer_Check(0); assert(!g_MapRunning && g_QueuedCount==0 && g_TrackedCount==0 && g_Kinds[101]==Cleanup_None && !g_bWeaponHooked[1]);
    OnMapStart(); assert(g_MapRunning && !check_eligible(101,now));

    // Round-end flush reclaims young/nearby unowned tracked leftovers before CleanUpMap(),
    // while strictly preserving owned weapons, Hammer/named entities, and cascade-reused slots.
    reset();
    now=1;
    create(100,"beam_spotlight","l4d_random_beam_item");
    entities[100].origin[0]=10; // Close to survivor and age < 30s
    create(101,"infected"); TrackEntity(101,Cleanup_DeadCommon); entities[101].origin[0]=20;
    create(102,"weapon_rifle"); WeaponDropPost(1,102); entities[102].origin[0]=30;
    create(103,"weapon_rifle_ak47"); WeaponDropPost(1,103); entities[103].weaponOwner=1; // Re-equipped / owned
    create(104,"beam_spotlight","l4d_random_beam_item"); entities[104].hammer=77; // Map HammerID protected
    Event_RoundEnd(Event{},"round_end",false);
    assert(deletes.size()==3 && deletes[0]==100 && deletes[1]==101 && deletes[2]==102);
    finish_deletes();
    assert(entities[103].valid && entities[104].valid);
    assert_compact_invariants();

    assert(!IsNetworkEntity(-1) && !IsNetworkEntity(1) && !IsNetworkEntity(2048));
    std::cout << "PASS: actual cleaner predicates, compact tracking, SpawnPost beams, idle fast-path, Team 2 hooks, batched log, provenance, reuse and lifecycle\n";
}
'''
    harness = harness.replace("CONSTANTS", constants).replace("KINDS", kinds).replace("FUNCTIONS", "\n\n".join(functions))
    compiler = shutil.which("c++")
    if not compiler:
        raise SystemExit("A C++ compiler is required")
    with tempfile.TemporaryDirectory(prefix="anne-entity-cleaner-check-") as tmp:
        cpp, binary = Path(tmp) / "check.cpp", Path(tmp) / "check"
        cpp.write_text(harness)
        subprocess.run([compiler, "-std=c++17", "-Wall", "-Wextra", "-Wno-unused-parameter", str(cpp), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    main()
