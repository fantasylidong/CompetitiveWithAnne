#include "extension.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#if !defined(_WIN32)
#include <sys/mman.h>
#include <unistd.h>
#endif

#include <basehandle.h>
#include <datamap.h>
#include <dt_send.h>
#include <edict.h>
#include <eiface.h>
#include <engine/IEngineSound.h>
#include <engine/IStaticPropMgr.h>
#include <gametrace.h>
#include <ihandleentity.h>
#include <irecipientfilter.h>
#include <iserverunknown.h>
#include <mathlib/vector.h>
#include <networkstringtabledefs.h>
#include <server_class.h>
#include <soundflags.h>
#include <tier1/convar.h>
#include <icvar.h>

#if defined(__GNUC__) || defined(__clang__)
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Winvalid-offsetof"
static_assert(__builtin_offsetof(CGameTrace, m_pEnt) == 0x4c, "Unexpected CGameTrace::m_pEnt offset");
#pragma GCC diagnostic pop
#endif

SH_DECL_HOOK0_void(IServerGameDLL, LevelShutdown, SH_NOATTRIB, 0);

namespace
{
constexpr int kMaxClients = 64;
constexpr int kMaxEdicts = 2048;

constexpr int kTeamSurvivor = 2;
constexpr int kTeamInfected = 3;

constexpr int kZombieSmoker = 1;
constexpr int kZombieHunter = 3;
constexpr int kZombieSpitter = 4;
constexpr int kZombieJockey = 5;
constexpr int kZombieTank = 8;

constexpr std::uint8_t kLifeAlive = 0;
constexpr std::uint8_t kMoveTypeLadder = 9;

// Module IDs matching anne_fixes.inc AnneFixesModule
constexpr int kModulePassFilter = 1;
constexpr int kModuleRocketJump = 2;
constexpr int kModuleFireBullets = 3;
constexpr int kModuleLadderBlock = 4;
constexpr int kModuleVomitHitboxes = 5;
constexpr int kModuleCount = 6; // indexed 1..5

// M1 PassServerEntityFilter rule bitmask matching anne_fixes.inc AnneFixesPassFilterRule
constexpr std::uint32_t kRuleLadderCollision = 1u << 0;
constexpr std::uint32_t kRuleCollisionAdjust = 1u << 1;
constexpr std::uint32_t kRuleJockeyedLadder  = 1u << 2;
constexpr std::uint32_t kRulePunchBlock      = 1u << 3;
constexpr std::uint32_t kRuleTongueBlock     = 1u << 4;
constexpr std::uint32_t kRuleSpitSpread      = 1u << 5;
constexpr int kPassRuleCount = 6;
constexpr std::uint32_t kPassRuleValidMask = (1u << kPassRuleCount) - 1u;

// Compact entity tag bitmask for O(1) hot-path lookups
constexpr std::uint16_t kEntTagNone         = 0;
constexpr std::uint16_t kEntTagCommon       = 1u << 0; // "infected"
constexpr std::uint16_t kEntTagRock         = 1u << 1; // "tank_rock"
constexpr std::uint16_t kEntTagLadder       = 1u << 2; // strstr(cls, "ladder") > cls
constexpr std::uint16_t kEntTagSimpleLadder = 1u << 3; // "func_simpleladder"
constexpr std::uint16_t kEntTagTongue       = 1u << 4; // "ability_tongue"
constexpr std::uint16_t kEntTagInsectSwarm  = 1u << 5; // "insect_swarm"
constexpr std::uint16_t kEntTagSpitFilter   = 1u << 6; // "weapon_*" or SpitFilterClass
constexpr std::uint16_t kEntTagWitch        = 1u << 7; // "witch"
constexpr std::uint16_t kEntTagProjectile   = 1u << 8; // strstr(cls, "_projectile") != nullptr
constexpr std::uint16_t kEntTagTankClaw     = 1u << 9; // "weapon_tank_claw"

// M3 Vomit collision mask constants (MASK_SOLID & ~CONTENTS_GRATE) | CONTENTS_HITBOX
constexpr unsigned int kVomitMask = 0x2004003u;
constexpr unsigned int kContentsHitbox = 0x40000000u;
constexpr unsigned int kVomitHitboxMask = kVomitMask | kContentsHitbox;

// CTerrorWeapon swing hit tracking & CUserCmd binary layout (verified on L4D2 2.2.4.3)
constexpr int kWeaponMaxHitEntities = 128;
constexpr int kWeaponSwingToUpgradedAmmoDelta = 0x230;
constexpr int kWeaponHitEntitiesFromSwingTimer = 0x28;
constexpr int kWeaponHitCountBeforeUpgradedAmmo = 8;

constexpr std::size_t kUserCmdSize = 88;
constexpr std::size_t kUserCmdButtonsOffset = 36;
constexpr std::uint32_t kInAttack = 1u << 0;
constexpr std::uint32_t kInAttack2 = 1u << 11;

#if !defined(_WIN32)
// Verified on Linux x86 L4D2 2.2.4.3 engine_srv.so (build 9309).
struct EngineBfWrite
{
    unsigned char *m_pData;      // +0x00
    int m_nDataBytes;            // +0x04
    int m_nDataBits;             // +0x08
    int m_iCurBit;               // +0x0c
    bool m_bOverflow;            // +0x10
    bool m_bAssertOnOverflow;    // +0x11
    std::uint8_t pad[2];         // +0x12
    const char *m_pDebugName;    // +0x14
};
static_assert(__builtin_offsetof(EngineBfWrite, m_pData) == 0x00, "Unexpected EngineBfWrite::m_pData offset");
static_assert(__builtin_offsetof(EngineBfWrite, m_nDataBytes) == 0x04, "Unexpected EngineBfWrite::m_nDataBytes offset");
static_assert(__builtin_offsetof(EngineBfWrite, m_nDataBits) == 0x08, "Unexpected EngineBfWrite::m_nDataBits offset");
static_assert(__builtin_offsetof(EngineBfWrite, m_iCurBit) == 0x0c, "Unexpected EngineBfWrite::m_iCurBit offset");
static_assert(__builtin_offsetof(EngineBfWrite, m_bOverflow) == 0x10, "Unexpected EngineBfWrite::m_bOverflow offset");
static_assert(__builtin_offsetof(EngineBfWrite, m_pDebugName) == 0x14, "Unexpected EngineBfWrite::m_pDebugName offset");

constexpr int kCBaseClientNetChannelOffset = 0xe8;
constexpr int kCNetChanReliableStreamOffset = 0x20;
constexpr int kCNetChanRemoteAddrOffset = 0x98;
constexpr int kFragNormalStream = 0;

constexpr int kSvcCreateStringTableNameOffset = 0x4c;
constexpr int kSvcCreateStringTableDataOutOffset = 0x90;

// Keep 4 KB headroom inside the 228,000-byte NET_MAX_PAYLOAD SendServerInfo buffer so trailing
// string tables and NET_SignonState (written after WriteBaselines returns) never overflow.
constexpr int kServerInfoFlushHeadroomBytes = 4096;
constexpr int kServerInfoMinBufferBytes = 65536;
constexpr int kServerInfoMaxSaneBufferBytes = 1024 * 1024;
constexpr int kSvcCreateStringTableFixedHeaderBits = 128;

using FnCreateFragmentsFromBuffer = bool (*)(void *netChan, void *bfWrite, int stream);

struct ServerInfoSplitContext
{
    void *netChan = nullptr;
    std::uint32_t flushedBytes = 0;
    bool flushedAny = false;
};

// Verified on Linux x86 L4D2 2.2.4.3 server_srv.so (build 9309):
//   CChainsaw::m_pPlayer                 = +0x1804 (mov 0x1804(%ebx), %eax in Drop/UpdateOwnerAndViewmodel)
//   CChainsaw::m_pViewModel              = +0x1808 (mov 0x1808(%ebx), %eax in UpdateOwnerAndViewmodel)
//   CGameMovement::m_bProcessingMovement = +0x063d (movb $1/$0, 0x63d(%ebx) in ProcessMovement)
//   CGameMovement::m_pTraceListData      = +0x07cc (mov 0x7cc(%ebx), %eax in SetupMovementBounds)
//   ITraceListData::Reset()              = vtable slot 2 (+0x08: ~D1, ~D0, Reset)
constexpr int kChainsawPlayerOffset = 0x1804;
constexpr int kGameMovementProcessingOffset = 0x63d;
constexpr int kGameMovementTraceListDataOffset = 0x7cc;
constexpr int kTraceListDataResetVtableSlot = 2;

using FnChainsawUpdateOwnerAndViewmodel = void (*)(void *chainsaw);
using FnTraceListDataReset = void (*)(void *traceList);
#endif

struct AnneFixesStats
{
    std::uint64_t passFilterCalls = 0;
    std::uint64_t passFilterChBypassed = 0;
    std::uint64_t passFilterChChained = 0;
    std::uint64_t passFilterLadderCollision = 0;
    std::uint64_t passFilterCollisionAdjust = 0;
    std::uint64_t passFilterJockeyedLadder = 0;
    std::uint64_t passFilterPunchBlock = 0;
    std::uint64_t passFilterTongueBlock = 0;
    std::uint64_t passFilterSpitSpread = 0;

    std::uint64_t rocketJumpCalls = 0;
    std::uint64_t rocketJumpRestored = 0;

    std::uint64_t fireBulletsRunCmd = 0;
    std::uint64_t fireBulletsShootPosCalls = 0;
    std::uint64_t fireBulletsOverridden = 0;

    std::uint64_t ladderBlockTouchCalls = 0;
    std::uint64_t ladderBlockPushed = 0;

    std::uint64_t vomitMaskCalls = 0;
    std::uint64_t vomitMaskHitboxEnabled = 0;
    std::uint64_t vomitTestCalls = 0;
    std::uint64_t vomitTestShortCircuited = 0;
    std::uint64_t vomitTestSuppressed = 0;

    std::uint64_t reliableSoundCalls = 0;
    std::uint64_t reliableStopCalls = 0;
    std::uint64_t reliableSoundSkipped = 0;

    std::uint64_t pickerNullBlocked = 0;

    std::uint64_t serverInfoSplitCalls = 0;
    std::uint64_t serverInfoSplitClients = 0;
    std::uint64_t serverInfoSplitFlushes = 0;
    std::uint32_t serverInfoMaxBytes = 0;

    std::uint64_t chainsawDropCalls = 0;
    std::uint64_t chainsawDropResynced = 0;

    std::uint64_t traceListResets = 0;
    std::uint64_t unblockPusherGuarded = 0;

    std::uint64_t jockeyRescueOnHit = 0;
    std::uint64_t jockeyRescueSwingFallback = 0;
    std::uint64_t shoveLagCompExtended = 0;
    std::uint64_t shoveLagCompSkippedAir = 0;

    std::uint64_t errors = 0;
};

// Engine & SourceMod interfaces
IEngineSound *g_EngineSound = nullptr;
INetworkStringTableContainer *g_StringTables = nullptr;
IStaticPropMgrServer *g_StaticPropMgr = nullptr;
IServerGameClients *g_ServerClients = nullptr;
IServerGameDLL *g_ServerGameDLL = nullptr;
ISDKHooks *g_SDKHooks = nullptr;
IGameConfig *g_GameConfig = nullptr;
IForward *g_ModuleStateForward = nullptr;
IForward *g_UnloadingForward = nullptr;
// collisionhook's CH_PassFilter forward is owned by collisionhook.ext. Never cache the raw
// pointer across frames: if collisionhook is unloaded/reloaded the forward is freed and a cached
// pointer would dangle inside the hot PassServerEntityFilter path. FindForward is a cheap
// name lookup in the forward system, so resolve it on demand.
static IForward *GetCHPassFilterForward()
{
    return forwards ? forwards->FindForward("CH_PassFilter", nullptr) : nullptr;
}

bool g_Unloading = false;
bool g_LevelShutdownHooked = false;
bool g_EntityListenerAdded = false;
bool g_ClientListenerAdded = false;
bool g_PluginsListenerAdded = false;
int g_RegisteredConVarCount = 0;
bool g_StatusCommandRegistered = false;

// Detours
void *g_PassFilterAddr = nullptr;
CDetour *g_PassFilterDetour = nullptr;
CDetour *g_UpdateTongueTargetDetour = nullptr;
CDetour *g_SetGroundEntityDetour = nullptr;
CDetour *g_PlayerRunCmdDetour = nullptr;
CDetour *g_WeaponShootPosDetour = nullptr;
CDetour *g_TouchDetour = nullptr;
CDetour *g_TestHitboxesDetour = nullptr;
CDetour *g_VomitSolidMaskDetour = nullptr;
CDetour *g_VomitParticleSolidMaskDetour = nullptr;
void *g_VomitSolidMaskAddr = nullptr;

// Engine-level crash, parser & shove fixes
void *g_ComParseLineAddr = nullptr;
bool g_ComParseLineVerified = false;
bool g_ComParseLinePatched = false;
CDetour *g_FindPickerEntityClassDetour = nullptr;
CDetour *g_FindPickerEntityDetour = nullptr;
CDetour *g_FindEntityClassForwardDetour = nullptr;
CDetour *g_SendServerInfoDetour = nullptr;
CDetour *g_WriteStringTableToBufDetour = nullptr;
CDetour *g_ChainsawDropDetour = nullptr;
CDetour *g_ProcessMovementDetour = nullptr;
CDetour *g_UnblockPusherDetour = nullptr;
#if !defined(_WIN32)
FnCreateFragmentsFromBuffer g_FnCreateFragmentsFromBuffer = nullptr;
ServerInfoSplitContext g_ServerInfoSplitCtx{};
bool g_ServerInfoLayoutWarned = false;
FnChainsawUpdateOwnerAndViewmodel g_FnChainsawUpdateOwnerAndViewmodel = nullptr;
#endif
CDetour *g_WeaponOnHitDetour = nullptr;
CDetour *g_TestSwingCollisionDetour = nullptr;
CDetour *g_WeaponDoSwingDetour = nullptr;
CDetour *g_WantsLagCompDetour = nullptr;

// Vtable offsets (for Teleport, OnHit virtual call, + Windows lazy detour fallback)
int g_TeleportVtableIndex = -1;
int g_PlayerRunCmdVtableIndex = -1;
int g_WeaponShootPosVtableIndex = -1;
int g_TouchVtableIndex = -1;
int g_TestHitboxesVtableIndex = -1;
int g_PhysicsSolidMaskVtableIndex = -1;
int g_WeaponOnHitVtableIndex = -1;
int g_WeaponDoSwingVtableIndex = -1;
int g_WantsLagCompVtableIndex = -1;

// SendProp / DataMap offsets
int g_OwnerEntityOffset = -1;
int g_WeaponOwnerOffset = -1;
int g_WeaponHitEntitiesOffset = -1;
int g_WeaponHitCountOffset = -1;
int g_BaseEntityTeamOffset = -1;
int g_OriginOffset = -1;
int g_MoveTypeOffset = -1;

int g_LifeStateOffset = -1;
int g_GroundEntityOffset = -1;
int g_BaseVelocityOffset = -1;
int g_PlayerAbsOriginOffset = -1;

int g_PlayerTeamOffset = -1;
int g_ZombieClassOffset = -1;
int g_IncapOffset = -1;
int g_IncapSize = 1;
int g_HangingOffset = -1;
int g_HangingSize = 1;
int g_AttemptingToPounceOffset = -1;
int g_AttemptingToPounceSize = 1;
int g_ActiveWeaponOffset = -1;
int g_JockeyAttackerOffset = -1;
int g_PounceAttackerOffset = -1;
int g_PummelAttackerOffset = -1;
int g_ItTimerTimestampOffset = -1;

int g_TongueOwnerOffset = -1;
int g_TankSwingTimestampOffset = -1;
int g_TankSwingPosOffset = -1;

int g_CommonMinsOffset = -1;
int g_CommonMaxsOffset = -1;
int g_CommonRadiusOffset = -1;
int g_CommonAbsOriginOffset = -1;

// Per-module ConVar flags (default true = "1")
bool g_PassFilterCvar = true;
bool g_RocketJumpCvar = true;
bool g_FireBulletsCvar = true;
bool g_LadderBlockCvar = true;
bool g_VomitHitboxesCvar = true;
bool g_ReliableSoundCvar = true;
bool g_CfgUtf8FixCvar = true;
bool g_PickerNullGuardCvar = true;
bool g_ServerInfoSplitCvar = true;
bool g_ChainsawDropGuardCvar = true;
bool g_TraceListGuardCvar = true;
bool g_JockeyShoveRescueCvar = true;
bool g_ShoveLagCompCvar = true;
bool g_ShoveAirNoLagCompCvar = true;

// Plugin ownership tracking (auto-cleared on unload/pause)
std::array<IPlugin *, kPassRuleCount> g_PassRulePlugins{};
std::array<IPlugin *, kModuleCount> g_ModulePlugins{};
std::uint32_t g_ActivePassMask = 0;
unsigned int g_ManagedCHPluginCount = 0;
std::array<bool, kModuleCount> g_ModulePluginActive{};

// Entity tag cache (indexed 0..2048)
std::array<std::uint16_t, kMaxEdicts + 1> g_EntTag{};

// M1 rule configs & runtime state
bool g_ColAdjRockCommon = true;
bool g_ColAdjSmokerCommon = false;
bool g_ColAdjRockIncap = false;
std::array<bool, kMaxClients + 1> g_ClientPulled{};

int g_TongueTipFlag = 0;
int g_TongueFlyFlag = 1;
int g_UpdateTongueTargetDepth = 0;

std::vector<std::string> g_SpitFilterClasses;
int g_SpitDetonateEnt = -1;

// M2 firebulletsfix per-client state
std::array<Vector, kMaxClients + 1> g_OldShootPos{};
std::array<bool, kMaxClients + 1> g_HasOldShootPos{};

// M2 ladderblock config & per-client state
int g_LadderBlockFlags = 862;
int g_LadderBlockImmune = 256;
std::array<bool, kMaxClients + 1> g_ClientInCharge{};

// M3 vomit hitbox per-tick cache
int g_VomitDownCheckTick = -1;
bool g_VomitAnyDown = false;

// Engine shove fixes runtime state
bool g_InJockeyShoveRedirect = false;
CBaseEntity *g_DoSwingPlayer = nullptr;

AnneFixesStats g_Stats;

template <typename T>
inline T ReadField(const void *base, int offset)
{
    T value{};
    std::memcpy(&value, static_cast<const std::uint8_t *>(base) + offset, sizeof(value));
    return value;
}

template <typename T>
inline void WriteField(void *base, int offset, const T &value)
{
    std::memcpy(static_cast<std::uint8_t *>(base) + offset, &value, sizeof(value));
}

inline CBaseHandle ReadHandleField(const void *base, int offset)
{
    return CBaseHandle(ReadField<unsigned long>(base, offset));
}

inline Vector ReadVectorField(const void *base, int offset)
{
    const auto coords = ReadField<std::array<float, 3>>(base, offset);
    return Vector(coords[0], coords[1], coords[2]);
}

inline void WriteVectorField(void *base, int offset, const Vector &value)
{
    const float coords[] = {value.x, value.y, value.z};
    std::memcpy(static_cast<std::uint8_t *>(base) + offset, coords, sizeof(coords));
}

inline int PropByteSize(const SendProp *prop)
{
    if (!prop)
        return 4;
    if (prop->m_nBits > 16)
        return 4;
    if (prop->m_nBits > 8)
        return 2;
    return 1;
}

inline bool ReadPropBool(const void *ent, int offset, int size)
{
    if (!ent || offset < 0)
        return false;
    if (size == 1)
        return ReadField<std::uint8_t>(ent, offset) != 0;
    if (size == 2)
        return ReadField<std::uint16_t>(ent, offset) != 0;
    return ReadField<std::uint32_t>(ent, offset) != 0;
}

inline int EntityToIndex(CBaseEntity *ent)
{
    if (!ent)
        return -1;
    const CBaseHandle &handle = reinterpret_cast<IServerUnknown *>(ent)->GetRefEHandle();
    if (!handle.IsValid())
        return -1;
    int idx = handle.GetEntryIndex();
    return (idx >= 0 && idx <= kMaxEdicts) ? idx : -1;
}

inline CBaseEntity *GetEntityFromHandleField(const void *ent, int offset, int *outIndex = nullptr)
{
    if (outIndex)
        *outIndex = -1;
    if (!ent || offset < 0)
        return nullptr;

    CBaseHandle handle = ReadHandleField(ent, offset);
    if (!handle.IsValid())
        return nullptr;

    int idx = handle.GetEntryIndex();
    if (idx < 0 || idx > kMaxEdicts)
        return nullptr;

    CBaseEntity *target = gamehelpers->ReferenceToEntity(idx);
    if (!target)
        return nullptr;

    const CBaseHandle &targetHandle = reinterpret_cast<IServerUnknown *>(target)->GetRefEHandle();
    if (targetHandle != handle)
        return nullptr;

    if (outIndex)
        *outIndex = idx;
    return target;
}

inline int ReadBaseEntityTeam(const CBaseEntity *ent)
{
    return (ent && g_BaseEntityTeamOffset >= 0) ? ReadField<int>(ent, g_BaseEntityTeamOffset) : 0;
}

inline int ReadPlayerTeam(const CBaseEntity *ent)
{
    return (ent && g_PlayerTeamOffset >= 0) ? ReadField<int>(ent, g_PlayerTeamOffset) : 0;
}

inline int ReadZombieClass(const CBaseEntity *ent)
{
    return (ent && g_ZombieClassOffset >= 0) ? ReadField<int>(ent, g_ZombieClassOffset) : -1;
}

inline bool IsEntityAlive(const CBaseEntity *ent)
{
    return ent && g_LifeStateOffset >= 0 && ReadField<std::uint8_t>(ent, g_LifeStateOffset) == kLifeAlive;
}

inline bool IsEntityIncapacitated(const CBaseEntity *ent)
{
    return ReadPropBool(ent, g_IncapOffset, g_IncapSize);
}

inline bool IsEntityHangingFromLedge(const CBaseEntity *ent)
{
    return ReadPropBool(ent, g_HangingOffset, g_HangingSize);
}

inline std::uint8_t ReadMoveType(const CBaseEntity *ent)
{
    return (ent && g_MoveTypeOffset >= 0) ? ReadField<std::uint8_t>(ent, g_MoveTypeOffset) : 0;
}

inline bool IsClientInGameFast(int client, IGamePlayer **outPlayer = nullptr)
{
    if (outPlayer)
        *outPlayer = nullptr;
    if (!gpGlobals || client < 1 || client > gpGlobals->maxClients || client > kMaxClients)
        return false;
    IGamePlayer *gp = playerhelpers->GetGamePlayer(client);
    if (!gp || !gp->IsInGame())
        return false;
    if (outPlayer)
        *outPlayer = gp;
    return true;
}

inline float DistSq(const Vector &a, const Vector &b)
{
    float dx = a.x - b.x;
    float dy = a.y - b.y;
    float dz = a.z - b.z;
    return dx * dx + dy * dy + dz * dz;
}

void CallEntityTeleport(CBaseEntity *ent, const Vector *origin, const QAngle *angles, const Vector *velocity)
{
    if (!ent || g_TeleportVtableIndex < 0)
        return;
    void **vtable = *reinterpret_cast<void ***>(ent);
    if (!vtable)
        return;

#if defined _WIN32
    using TeleportFn = void(__thiscall *)(CBaseEntity *, const Vector *, const QAngle *, const Vector *);
#else
    using TeleportFn = void(*)(CBaseEntity *, const Vector *, const QAngle *, const Vector *);
#endif
    reinterpret_cast<TeleportFn>(vtable[g_TeleportVtableIndex])(ent, origin, angles, velocity);
}

bool EnsureCommonOffsets(CBaseEntity *common)
{
    if (g_CommonAbsOriginOffset >= 0 && g_CommonRadiusOffset >= 0 &&
        g_CommonMinsOffset >= 0 && g_CommonMaxsOffset >= 0)
    {
        return true;
    }

    if (!common)
        return false;

    ServerClass *sc = gamehelpers->FindEntityServerClass(common);
    if (sc)
    {
        sm_sendprop_info_t info;
        if (g_CommonMinsOffset < 0 && gamehelpers->FindSendPropInfo(sc->GetName(), "m_vecMins", &info))
            g_CommonMinsOffset = static_cast<int>(info.actual_offset);
        if (g_CommonMaxsOffset < 0 && gamehelpers->FindSendPropInfo(sc->GetName(), "m_vecMaxs", &info))
            g_CommonMaxsOffset = static_cast<int>(info.actual_offset);
    }

    datamap_t *map = gamehelpers->GetDataMap(common);
    if (map)
    {
        sm_datatable_info_t dt;
        if (g_CommonRadiusOffset < 0 && gamehelpers->FindDataMapInfo(map, "m_flRadius", &dt))
            g_CommonRadiusOffset = static_cast<int>(dt.actual_offset);
        if (g_CommonAbsOriginOffset < 0 && gamehelpers->FindDataMapInfo(map, "m_vecAbsOrigin", &dt))
            g_CommonAbsOriginOffset = static_cast<int>(dt.actual_offset);
    }

    return g_CommonAbsOriginOffset >= 0 && g_CommonRadiusOffset >= 0 &&
           g_CommonMinsOffset >= 0 && g_CommonMaxsOffset >= 0;
}

bool EnsurePlayerDataMapOffsets(CBaseEntity *player)
{
    if (!player)
        return false;

    if (g_BaseVelocityOffset >= 0 && g_PlayerAbsOriginOffset >= 0 && g_MoveTypeOffset >= 0)
        return true;

    datamap_t *map = gamehelpers->GetDataMap(player);
    if (!map)
        return false;

    sm_datatable_info_t dt;
    if (g_BaseVelocityOffset < 0 && gamehelpers->FindDataMapInfo(map, "m_vecBaseVelocity", &dt))
        g_BaseVelocityOffset = static_cast<int>(dt.actual_offset);
    if (g_PlayerAbsOriginOffset < 0 && gamehelpers->FindDataMapInfo(map, "m_vecAbsOrigin", &dt))
        g_PlayerAbsOriginOffset = static_cast<int>(dt.actual_offset);
    if (g_MoveTypeOffset < 0 && gamehelpers->FindDataMapInfo(map, "m_MoveType", &dt))
        g_MoveTypeOffset = static_cast<int>(dt.actual_offset);

    return true;
}

bool IsSpitFilterClassName(const char *classname)
{
    if (!classname || !classname[0])
        return false;
    if (std::strncmp(classname, "weapon_", 7) == 0)
        return true;
    for (const std::string &cls : g_SpitFilterClasses)
    {
        if (cls == classname)
            return true;
    }
    return false;
}

std::uint16_t ComputeEntityTag(const char *classname)
{
    if (!classname || !classname[0])
        return kEntTagNone;

    std::uint16_t tag = kEntTagNone;

    if (std::strcmp(classname, "infected") == 0)
        tag |= kEntTagCommon;
    else if (std::strcmp(classname, "tank_rock") == 0)
        tag |= kEntTagRock;
    else if (std::strcmp(classname, "func_simpleladder") == 0)
        tag |= kEntTagSimpleLadder;
    else if (std::strcmp(classname, "ability_tongue") == 0)
        tag |= kEntTagTongue;
    else if (std::strcmp(classname, "insect_swarm") == 0)
        tag |= kEntTagInsectSwarm;
    else if (std::strcmp(classname, "witch") == 0)
        tag |= kEntTagWitch;
    else if (std::strcmp(classname, "weapon_tank_claw") == 0)
        tag |= kEntTagTankClaw;

    // Matches l4d2_jockeyed_ladder_fix.sp: StrContains(classname, "ladder") > 0
    const char *ladderPos = std::strstr(classname, "ladder");
    if (ladderPos && ladderPos > classname)
        tag |= kEntTagLadder;

    // Matches l4d_fix_rocket_jump.sp: StrContains(cls, "_projectile") != -1
    if (std::strstr(classname, "_projectile") != nullptr)
        tag |= kEntTagProjectile;

    if (IsSpitFilterClassName(classname))
        tag |= kEntTagSpitFilter;

    return tag;
}

void SeedExistingEntities()
{
    g_EntTag.fill(kEntTagNone);
    if (!gpGlobals)
        return;

    int limit = std::min(gpGlobals->maxEntities, kMaxEdicts + 1);
    int start = gpGlobals->maxClients + 1;
    for (int i = start; i < limit; ++i)
    {
        edict_t *edict = gamehelpers->EdictOfIndex(i);
        if (!edict || edict->IsFree())
            continue;
        const char *classname = edict->GetClassName();
        if (!classname || !classname[0])
            continue;
        g_EntTag[i] = ComputeEntityTag(classname);
    }
}

void RefreshSpitFilterTags()
{
    if (!gpGlobals)
        return;

    int limit = std::min(gpGlobals->maxEntities, kMaxEdicts + 1);
    int start = gpGlobals->maxClients + 1;
    for (int i = start; i < limit; ++i)
    {
        edict_t *edict = gamehelpers->EdictOfIndex(i);
        if (!edict || edict->IsFree())
            continue;
        const char *classname = edict->GetClassName();
        if (!classname || !classname[0])
            continue;
        if (IsSpitFilterClassName(classname))
            g_EntTag[i] |= kEntTagSpitFilter;
        else
            g_EntTag[i] &= static_cast<std::uint16_t>(~kEntTagSpitFilter);
    }
}

// Forward declarations for module readiness checks & lazy detour creation
bool IsModuleDetourReady(int moduleId);
bool IsModuleEffectivelyActive(int moduleId);
void DestroyDetour(CDetour *&detour);
bool EnsurePassFilterDetour();
void EnsurePlayerVirtualDetours(CBaseEntity *player);
void EnsureVomitVirtualDetours(CBaseEntity *ent, bool isParticle);

void FireModuleStateChanged(int moduleId, bool active)
{
    if (g_Unloading || !g_ModuleStateForward || g_ModuleStateForward->GetFunctionCount() == 0)
        return;

    g_ModuleStateForward->PushCell(moduleId);
    g_ModuleStateForward->PushCell(active ? 1 : 0);
    if (g_ModuleStateForward->Execute(nullptr) != SP_ERROR_NONE)
        ++g_Stats.errors;
}

void RecalcPassFilterPlugins()
{
    std::uint32_t mask = 0;
    IPlugin *uniquePlugins[kPassRuleCount]{};
    int uniqueCount = 0;

    for (int i = 0; i < kPassRuleCount; ++i)
    {
        IPlugin *plugin = g_PassRulePlugins[i];
        if (!plugin || plugin->GetStatus() != Plugin_Running)
            continue;

        mask |= (1u << i);

        bool seen = false;
        for (int j = 0; j < uniqueCount; ++j)
        {
            if (uniquePlugins[j] == plugin)
            {
                seen = true;
                break;
            }
        }
        if (!seen)
            uniquePlugins[uniqueCount++] = plugin;
    }

    unsigned int chCount = 0;
    for (int i = 0; i < uniqueCount; ++i)
    {
        IPluginContext *ctx = uniquePlugins[i]->GetBaseContext();
        if (ctx && ctx->GetFunctionByName("CH_PassFilter") != nullptr)
            ++chCount;
    }

    g_ActivePassMask = mask;
    g_ManagedCHPluginCount = chCount;

    // Tear down our outer PassServerEntityFilter detour as soon as all M1 plugins
    // unload/pause, guaranteeing strict LIFO restoration before collisionhook.ext unloads.
    if (g_ActivePassMask == 0 && g_PassFilterDetour != nullptr)
    {
        DestroyDetour(g_PassFilterDetour);
    }
    else if (g_ActivePassMask != 0 && g_PassFilterDetour == nullptr && !g_Unloading)
    {
        EnsurePassFilterDetour();
    }
}

void RecalcModulePlugins()
{
    for (int m = 1; m < kModuleCount; ++m)
    {
        IPlugin *plugin = g_ModulePlugins[m];
        bool active = (plugin != nullptr && plugin->GetStatus() == Plugin_Running);
        // FireBullets caches per-client shoot positions only while active; drop them when the
        // module goes inactive so a later reactivation never returns a stale position.
        if (m == kModuleFireBullets && g_ModulePluginActive[m] && !active)
        {
            for (int client = 1; client <= kMaxClients; ++client)
                g_HasOldShootPos[client] = false;
        }
        g_ModulePluginActive[m] = active;
    }
}

// ---------------------------------------------------------------------------
// M1: PassServerEntityFilter helpers
// ---------------------------------------------------------------------------

bool IsPulledSurvivor(int client, const CBaseEntity *ent)
{
    if (client < 1 || client > kMaxClients || !g_ClientPulled[client])
        return false;
    if (!IsClientInGameFast(client))
        return false;
    return ReadPlayerTeam(ent) == kTeamSurvivor;
}

bool IsSurvivorAndIncapOrDead(int client, const CBaseEntity *ent)
{
    if (!IsClientInGameFast(client) || ReadPlayerTeam(ent) != kTeamSurvivor)
        return false;
    return IsEntityIncapacitated(ent) || !IsEntityAlive(ent);
}

bool IsJockeyedSurvivor(int client, const CBaseEntity *ent)
{
    if (!IsClientInGameFast(client) || ReadPlayerTeam(ent) != kTeamSurvivor)
        return false;

    int attackerIdx = -1;
    CBaseEntity *attacker = GetEntityFromHandleField(ent, g_JockeyAttackerOffset, &attackerIdx);
    if (!attacker || !IsClientInGameFast(attackerIdx))
        return false;

    return ReadPlayerTeam(attacker) == kTeamInfected && ReadZombieClass(attacker) == kZombieJockey;
}

bool EvaluatePassFilterRules(int idx1, CBaseEntity *pEnt1, int idx2, CBaseEntity *pEnt2)
{
    const std::uint32_t active = g_ActivePassMask;
    const int maxClients = gpGlobals ? gpGlobals->maxClients : 0;

    const std::uint16_t tag1 = (idx1 > maxClients && idx1 <= kMaxEdicts) ? g_EntTag[idx1] : kEntTagNone;
    const std::uint16_t tag2 = (idx2 > maxClients && idx2 <= kMaxEdicts) ? g_EntTag[idx2] : kEntTagNone;

    // Rule 1: l4d2_fix_ladder_collision (survivor vs infected func_simpleladder)
    if (active & kRuleLadderCollision)
    {
        if (idx1 >= 1 && idx1 <= maxClients && (tag2 & kEntTagSimpleLadder))
        {
            if (ReadBaseEntityTeam(pEnt2) == kTeamInfected && ReadPlayerTeam(pEnt1) == kTeamSurvivor)
            {
                ++g_Stats.passFilterLadderCollision;
                return false;
            }
        }
        else if (idx2 >= 1 && idx2 <= maxClients && (tag1 & kEntTagSimpleLadder))
        {
            if (ReadBaseEntityTeam(pEnt1) == kTeamInfected && ReadPlayerTeam(pEnt2) == kTeamSurvivor)
            {
                ++g_Stats.passFilterLadderCollision;
                return false;
            }
        }
    }

    // Rule 2: l4d2_collision_adjustments (rock/common, pulled/common, rock/incap)
    if ((active & kRuleCollisionAdjust) && ((tag1 | tag2) & (kEntTagCommon | kEntTagRock)))
    {
        if (tag1 & kEntTagCommon)
        {
            if (g_ColAdjRockCommon && (tag2 & kEntTagRock))
            {
                ++g_Stats.passFilterCollisionAdjust;
                return false;
            }
            if (g_ColAdjSmokerCommon && IsPulledSurvivor(idx2, pEnt2))
            {
                ++g_Stats.passFilterCollisionAdjust;
                return false;
            }
        }
        else if (tag2 & kEntTagCommon)
        {
            if (g_ColAdjRockCommon && (tag1 & kEntTagRock))
            {
                ++g_Stats.passFilterCollisionAdjust;
                return false;
            }
            if (g_ColAdjSmokerCommon && IsPulledSurvivor(idx1, pEnt1))
            {
                ++g_Stats.passFilterCollisionAdjust;
                return false;
            }
        }
        else if (tag1 & kEntTagRock)
        {
            if (g_ColAdjRockIncap && IsSurvivorAndIncapOrDead(idx2, pEnt2))
            {
                ++g_Stats.passFilterCollisionAdjust;
                return false;
            }
        }
        else if (tag2 & kEntTagRock)
        {
            if (g_ColAdjRockIncap && IsSurvivorAndIncapOrDead(idx1, pEnt1))
            {
                ++g_Stats.passFilterCollisionAdjust;
                return false;
            }
        }
    }

    // Rule 3: l4d2_jockeyed_ladder_fix (jockeyed survivor vs any *ladder*)
    if ((active & kRuleJockeyedLadder) && ((tag1 | tag2) & kEntTagLadder))
    {
        if ((tag1 & kEntTagLadder) && IsJockeyedSurvivor(idx2, pEnt2))
        {
            ++g_Stats.passFilterJockeyedLadder;
            return false;
        }
        if ((tag2 & kEntTagLadder) && IsJockeyedSurvivor(idx1, pEnt1))
        {
            ++g_Stats.passFilterJockeyedLadder;
            return false;
        }
    }

    // Rule 4: l4d_fix_punch_block (touch == infected, pass == swinging tank)
    if ((active & kRulePunchBlock) && (tag1 & kEntTagCommon) && idx2 >= 1 && idx2 <= maxClients)
    {
        IGamePlayer *passPlayer = nullptr;
        if (IsClientInGameFast(idx2, &passPlayer) &&
            ReadPlayerTeam(pEnt2) == kTeamInfected &&
            ReadZombieClass(pEnt2) == kZombieTank &&
            IsEntityAlive(pEnt2) &&
            !IsEntityIncapacitated(pEnt2))
        {
            int weaponIdx = -1;
            CBaseEntity *weapon = GetEntityFromHandleField(pEnt2, g_ActiveWeaponOffset, &weaponIdx);
            if (weapon && weaponIdx > maxClients && weaponIdx <= kMaxEdicts &&
                (g_EntTag[weaponIdx] & kEntTagTankClaw) &&
                g_TankSwingTimestampOffset >= 0 && g_TankSwingPosOffset >= 0 &&
                gpGlobals && ReadField<float>(weapon, g_TankSwingTimestampOffset) >= gpGlobals->curtime)
            {
                if (EnsureCommonOffsets(pEnt1) && g_ServerClients && passPlayer->GetEdict())
                {
                    Vector vPos;
                    g_ServerClients->ClientEarPosition(passPlayer->GetEdict(), &vPos);

                    Vector vSwingPos = ReadVectorField(weapon, g_TankSwingPosOffset);
                    Vector vEntPos = ReadVectorField(pEnt1, g_CommonAbsOriginOffset);
                    Vector vMins = ReadVectorField(pEnt1, g_CommonMinsOffset);
                    Vector vMaxs = ReadVectorField(pEnt1, g_CommonMaxsOffset);
                    vEntPos.x += (vMins.x + vMaxs.x) * 0.5f;
                    vEntPos.y += (vMins.y + vMaxs.y) * 0.5f;
                    vEntPos.z += (vMins.z + vMaxs.z) * 0.5f;

                    float radius = ReadField<float>(pEnt1, g_CommonRadiusOffset);
                    float radius2 = radius * radius;
                    if (DistSq(vPos, vEntPos) <= radius2 || DistSq(vSwingPos, vEntPos) <= radius2)
                    {
                        ++g_Stats.passFilterPunchBlock;
                        return false;
                    }
                }
            }
        }
    }

    // Rule 5: l4d_tongue_block_fix (touch == infected teammate, pass == tongue or smoker in UpdateTongueTarget)
    if ((active & kRuleTongueBlock) && idx1 >= 1 && idx1 <= maxClients)
    {
        if (g_UpdateTongueTargetDepth == 0)
        {
            if (g_TongueFlyFlag != 0 && (tag2 & kEntTagTongue) &&
                IsClientInGameFast(idx1) && ReadPlayerTeam(pEnt1) == kTeamInfected)
            {
                CBaseEntity *owner = GetEntityFromHandleField(pEnt2, g_TongueOwnerOffset);
                if (owner != pEnt1)
                {
                    int zClass = ReadZombieClass(pEnt1);
                    bool passThrough = (zClass == kZombieTank) ? ((g_TongueFlyFlag & 2) != 0) : ((g_TongueFlyFlag & 1) != 0);
                    if (passThrough)
                    {
                        ++g_Stats.passFilterTongueBlock;
                        return false;
                    }
                }
            }
        }
        else if (g_TongueTipFlag != 0 && idx2 >= 1 && idx2 <= maxClients)
        {
            if (IsClientInGameFast(idx1) && ReadPlayerTeam(pEnt1) == kTeamInfected &&
                IsClientInGameFast(idx2) && ReadPlayerTeam(pEnt2) == kTeamInfected &&
                ReadZombieClass(pEnt2) == kZombieSmoker)
            {
                int zClass = ReadZombieClass(pEnt1);
                bool passThrough = (zClass == kZombieTank) ? ((g_TongueTipFlag & 2) != 0) : ((g_TongueTipFlag & 1) != 0);
                if (passThrough)
                {
                    ++g_Stats.passFilterTongueBlock;
                    return false;
                }
            }
        }
    }

    // Rule 6: l4d2_spit_spread_patch (pass == detonate projectile / insect_swarm / dead spitter)
    if (active & kRuleSpitSpread)
    {
        bool matchPass = false;
        if (idx2 > maxClients)
        {
            if (idx2 == g_SpitDetonateEnt || (tag2 & kEntTagInsectSwarm))
                matchPass = true;
        }
        else if (idx2 > 0)
        {
            if (IsClientInGameFast(idx2) && !IsEntityAlive(pEnt2) &&
                ReadPlayerTeam(pEnt2) == kTeamInfected && ReadZombieClass(pEnt2) == kZombieSpitter)
            {
                matchPass = true;
            }
        }

        if (matchPass)
        {
            if ((idx1 >= 1 && idx1 <= maxClients) || (tag1 & kEntTagSpitFilter))
            {
                ++g_Stats.passFilterSpitSpread;
                return false;
            }
        }
    }

    return true;
}

// ---------------------------------------------------------------------------
// M2: RocketJump helper
// ---------------------------------------------------------------------------

bool PassStandableGround(CBaseEntity *player, CBaseEntity *ground)
{
    if (!ground || !gpGlobals)
        return true;

    int idx = EntityToIndex(ground);
    if (idx > gpGlobals->maxClients)
    {
        if (idx <= kMaxEdicts && (g_EntTag[idx] & (kEntTagWitch | kEntTagCommon | kEntTagProjectile)) != 0)
            return false;
    }
    else if (idx > 0)
    {
        if (ReadPlayerTeam(player) == kTeamSurvivor && ReadPlayerTeam(ground) == kTeamInfected)
            return false;
    }

    return true;
}

// ---------------------------------------------------------------------------
// M3: VomitHitboxes helpers
// ---------------------------------------------------------------------------

bool IsSurvivorVomitedAndDown(const CBaseEntity *ent)
{
    if (!ent || !gpGlobals || g_ItTimerTimestampOffset < 0)
        return false;

    if (ReadPlayerTeam(ent) != kTeamSurvivor || !IsEntityAlive(ent))
        return false;

    if (ReadField<float>(ent, g_ItTimerTimestampOffset) <= gpGlobals->curtime)
        return false;

    if (IsEntityIncapacitated(ent))
        return !IsEntityHangingFromLedge(ent);

    int pounceIdx = -1;
    if (GetEntityFromHandleField(ent, g_PounceAttackerOffset, &pounceIdx) != nullptr && pounceIdx > 0)
        return true;

    int pummelIdx = -1;
    if (GetEntityFromHandleField(ent, g_PummelAttackerOffset, &pummelIdx) != nullptr && pummelIdx > 0)
        return true;

    return false;
}

bool IsAnySurvivorVomitedAndDown()
{
    if (!gpGlobals)
        return false;

    int tick = gpGlobals->tickcount;
    if (tick == g_VomitDownCheckTick)
        return g_VomitAnyDown;

    g_VomitDownCheckTick = tick;
    g_VomitAnyDown = false;

    int limit = std::min(gpGlobals->maxClients, kMaxClients);
    for (int i = 1; i <= limit; ++i)
    {
        if (!IsClientInGameFast(i))
            continue;
        CBaseEntity *ent = gamehelpers->ReferenceToEntity(i);
        if (ent && IsSurvivorVomitedAndDown(ent))
        {
            g_VomitAnyDown = true;
            break;
        }
    }

    return g_VomitAnyDown;
}

// ---------------------------------------------------------------------------
// Engine shove helpers (jockey teammate-rescue + 100-tick swing lagcomp)
// ---------------------------------------------------------------------------

template <typename T>
class ScopedValueGuard final
{
public:
    ScopedValueGuard(T &slot, T next) : m_Slot(slot), m_Prev(slot) { m_Slot = next; }
    ~ScopedValueGuard() { m_Slot = m_Prev; }

    ScopedValueGuard(const ScopedValueGuard &) = delete;
    ScopedValueGuard &operator=(const ScopedValueGuard &) = delete;

private:
    T &m_Slot;
    T m_Prev;
};

CBaseEntity *GetWeaponPlayerOwner(const CBaseEntity *weapon, int *outIndex = nullptr)
{
    if (outIndex)
        *outIndex = -1;
    if (!weapon)
        return nullptr;

    int ownerOffs = (g_WeaponOwnerOffset >= 0) ? g_WeaponOwnerOffset : g_OwnerEntityOffset;
    if (ownerOffs < 0)
        return nullptr;

    int ownerIdx = -1;
    CBaseEntity *owner = GetEntityFromHandleField(weapon, ownerOffs, &ownerIdx);
    if (!owner || !IsClientInGameFast(ownerIdx))
        return nullptr;

    if (outIndex)
        *outIndex = ownerIdx;
    return owner;
}

bool HasWeaponHitEntity(const CBaseEntity *weapon, const CBaseEntity *ent)
{
    if (!weapon || !ent || g_WeaponHitEntitiesOffset < 0 || g_WeaponHitCountOffset < 0)
        return false;

    int count = ReadField<int>(weapon, g_WeaponHitCountOffset);
    if (count <= 0)
        return false;
    if (count > kWeaponMaxHitEntities)
        count = kWeaponMaxHitEntities;

    const CBaseHandle &targetHandle = reinterpret_cast<const IServerUnknown *>(ent)->GetRefEHandle();
    if (!targetHandle.IsValid())
        return false;

    const unsigned long rawTarget = static_cast<unsigned long>(targetHandle.ToInt());
    for (int i = 0; i < count; ++i)
    {
        if (ReadField<unsigned long>(weapon, g_WeaponHitEntitiesOffset + i * 4) == rawTarget)
            return true;
    }
    return false;
}

void MarkWeaponHitEntity(CBaseEntity *weapon, const CBaseEntity *ent)
{
    if (!weapon || !ent || g_WeaponHitEntitiesOffset < 0 || g_WeaponHitCountOffset < 0)
        return;

    if (HasWeaponHitEntity(weapon, ent))
        return;

    int count = ReadField<int>(weapon, g_WeaponHitCountOffset);
    if (count < 0 || count >= kWeaponMaxHitEntities)
        return;

    const CBaseHandle &handle = reinterpret_cast<const IServerUnknown *>(ent)->GetRefEHandle();
    if (!handle.IsValid())
        return;

    WriteField<unsigned long>(weapon, g_WeaponHitEntitiesOffset + count * 4, static_cast<unsigned long>(handle.ToInt()));
    WriteField<int>(weapon, g_WeaponHitCountOffset, count + 1);
}

void CallWeaponOnHitVirtual(CBaseEntity *weapon, CGameTrace *tr, const Vector *vecDir, bool bFirstHit)
{
    if (!weapon || !tr || !vecDir || g_WeaponOnHitVtableIndex < 0)
        return;

    void **vtable = *reinterpret_cast<void ***>(weapon);
    if (!vtable || !vtable[g_WeaponOnHitVtableIndex])
        return;

#if defined _WIN32
    using WeaponOnHitFn = bool(__thiscall *)(CBaseEntity *, CGameTrace *, const Vector *, bool);
#else
    using WeaponOnHitFn = bool(*)(CBaseEntity *, CGameTrace *, const Vector *, bool);
#endif
    (void)reinterpret_cast<WeaponOnHitFn>(vtable[g_WeaponOnHitVtableIndex])(weapon, tr, vecDir, bFirstHit);
}

CBaseEntity *FindRidingJockeyForShoveRescue(const CBaseEntity *owner, const CBaseEntity *teammate)
{
    if (!owner || !teammate || owner == teammate || g_JockeyAttackerOffset < 0)
        return nullptr;

    if (ReadPlayerTeam(owner) != kTeamSurvivor || !IsEntityAlive(owner))
        return nullptr;

    int teammateIdx = EntityToIndex(const_cast<CBaseEntity *>(teammate));
    if (!IsClientInGameFast(teammateIdx) || ReadPlayerTeam(teammate) != kTeamSurvivor || !IsEntityAlive(teammate))
        return nullptr;

    int jockeyIdx = -1;
    CBaseEntity *jockey = GetEntityFromHandleField(teammate, g_JockeyAttackerOffset, &jockeyIdx);
    if (!jockey || !IsClientInGameFast(jockeyIdx))
        return nullptr;

    if (ReadPlayerTeam(jockey) != kTeamInfected || ReadZombieClass(jockey) != kZombieJockey || !IsEntityAlive(jockey))
        return nullptr;

    return jockey;
}

bool RedirectShoveToRidingJockey(
    CBaseEntity *weapon,
    CBaseEntity *jockey,
    CGameTrace *tr,
    const Vector *vecDir,
    bool fromSwingFallback)
{
    if (!weapon || !jockey || !tr || !vecDir || g_WeaponOnHitVtableIndex < 0)
        return false;

    if (HasWeaponHitEntity(weapon, jockey))
        return false;

    // Mirror engine CTerrorWeapon::OnHit handling for m_pounceAttacker/m_pummelAttacker:
    // mark the attacker hit first, swap tr->m_pEnt to the attacker, invoke weapon->OnHit
    // virtually (preserving Left4DHooks / plugin forwards and invoking OnStunned -> OnRideEnded
    // + OnShovedBySurvivor), and restore tr->m_pEnt without altering the swing abort return value.
    MarkWeaponHitEntity(weapon, jockey);

    CBaseEntity *savedEnt = tr->m_pEnt;
    tr->m_pEnt = jockey;
    {
        ScopedValueGuard<bool> redirectGuard(g_InJockeyShoveRedirect, true);
        CallWeaponOnHitVirtual(weapon, tr, vecDir, true);
    }
    tr->m_pEnt = savedEnt;

    if (fromSwingFallback)
        ++g_Stats.jockeyRescueSwingFallback;
    else
        ++g_Stats.jockeyRescueOnHit;
    return true;
}
} // namespace

// ---------------------------------------------------------------------------
// Detours
// ---------------------------------------------------------------------------

DETOUR_DECL_STATIC2(Anne_PassServerEntityFilter, bool, const IHandleEntity *, pTouch, const IHandleEntity *, pPass)
{
    ++g_Stats.passFilterCalls;
    if (!pPass || !pTouch)
        return true;
    if (pTouch == pPass)
        return false;

    if (g_StaticPropMgr &&
        (g_StaticPropMgr->IsStaticProp(const_cast<IHandleEntity *>(pTouch)) ||
         g_StaticPropMgr->IsStaticProp(const_cast<IHandleEntity *>(pPass))))
    {
        return true;
    }

    if (!g_PassFilterCvar || g_ActivePassMask == 0)
    {
        ++g_Stats.passFilterChChained;
        return DETOUR_STATIC_CALL(Anne_PassServerEntityFilter)(pTouch, pPass);
    }

    CBaseEntity *pEntTouch = const_cast<IServerUnknown *>(static_cast<const IServerUnknown *>(pTouch))->GetBaseEntity();
    CBaseEntity *pEntPass = const_cast<IServerUnknown *>(static_cast<const IServerUnknown *>(pPass))->GetBaseEntity();
    if (!pEntTouch || !pEntPass)
        return true;

    const CBaseHandle &hTouch = pTouch->GetRefEHandle();
    const CBaseHandle &hPass = pPass->GetRefEHandle();
    int idx1 = hTouch.IsValid() ? hTouch.GetEntryIndex() : -1;
    int idx2 = hPass.IsValid() ? hPass.GetEntryIndex() : -1;

    if (idx1 >= 0 && idx2 >= 0)
    {
        if (!EvaluatePassFilterRules(idx1, pEntTouch, idx2, pEntPass))
            return false;
    }

    // Always continue into the original chain (collisionhook, then the engine's own
    // PassServerEntityFilter) so engine-side checks beyond the owner test are never skipped.
    // The counters only report whether external CH_PassFilter listeners exist.
    IForward *chFwd = GetCHPassFilterForward();
    if (!chFwd || chFwd->GetFunctionCount() <= g_ManagedCHPluginCount)
        ++g_Stats.passFilterChBypassed;
    else
        ++g_Stats.passFilterChChained;
    return DETOUR_STATIC_CALL(Anne_PassServerEntityFilter)(pTouch, pPass);
}

DETOUR_DECL_MEMBER0(Anne_UpdateTongueTarget, void)
{
    bool track = g_PassFilterCvar && (g_ActivePassMask & kRuleTongueBlock) != 0 && g_TongueTipFlag > 0;
    if (track)
        ++g_UpdateTongueTargetDepth;

    DETOUR_MEMBER_CALL(Anne_UpdateTongueTarget)();

    if (track && g_UpdateTongueTargetDepth > 0)
        --g_UpdateTongueTargetDepth;
}

DETOUR_DECL_MEMBER1(Anne_SetGroundEntity, void, void *, pm)
{
    if (!g_RocketJumpCvar || !g_ModulePluginActive[kModuleRocketJump])
    {
        DETOUR_MEMBER_CALL(Anne_SetGroundEntity)(pm);
        return;
    }

    ++g_Stats.rocketJumpCalls;
    CBaseEntity *player = ReadField<CBaseEntity *>(this, 4);
    if (!player)
    {
        DETOUR_MEMBER_CALL(Anne_SetGroundEntity)(pm);
        return;
    }

    EnsurePlayerDataMapOffsets(player);

    CBaseEntity *oldGround = GetEntityFromHandleField(player, g_GroundEntityOffset);
    CBaseEntity *newGround = pm ? ReadField<CBaseEntity *>(pm, 76) : nullptr;

    bool restore = false;
    Vector savedBaseVel(0.0f, 0.0f, 0.0f);
    if (((oldGround == nullptr && newGround != nullptr) || (oldGround != nullptr && newGround == nullptr)) &&
        g_BaseVelocityOffset >= 0)
    {
        CBaseEntity *checkGround = newGround ? newGround : oldGround;
        if (!PassStandableGround(player, checkGround))
        {
            restore = true;
            savedBaseVel = ReadVectorField(player, g_BaseVelocityOffset);
        }
    }

    DETOUR_MEMBER_CALL(Anne_SetGroundEntity)(pm);

    if (restore)
    {
        WriteVectorField(player, g_BaseVelocityOffset, savedBaseVel);
        ++g_Stats.rocketJumpRestored;
    }
}

DETOUR_DECL_MEMBER0(Anne_Weapon_ShootPosition, Vector)
{
    if (g_FireBulletsCvar && g_ModulePluginActive[kModuleFireBullets])
    {
        ++g_Stats.fireBulletsShootPosCalls;
        CBaseEntity *ent = reinterpret_cast<CBaseEntity *>(this);
        int client = EntityToIndex(ent);
        IGamePlayer *gp = nullptr;
        if (client >= 1 && client <= kMaxClients && g_HasOldShootPos[client] &&
            IsClientInGameFast(client, &gp) && !gp->IsFakeClient() &&
            ReadPlayerTeam(ent) == kTeamSurvivor)
        {
            ++g_Stats.fireBulletsOverridden;
            return g_OldShootPos[client];
        }
    }

    return DETOUR_MEMBER_CALL(Anne_Weapon_ShootPosition)();
}

DETOUR_DECL_MEMBER2(Anne_PlayerRunCommand, void, void *, ucmd, void *, moveHelper)
{
    if (g_FireBulletsCvar && g_ModulePluginActive[kModuleFireBullets] &&
        Anne_Weapon_ShootPositionClass::Anne_Weapon_ShootPosition_Actual != nullptr)
    {
        CBaseEntity *ent = reinterpret_cast<CBaseEntity *>(this);
        int client = EntityToIndex(ent);
        IGamePlayer *gp = nullptr;
        if (client >= 1 && client <= kMaxClients && IsClientInGameFast(client, &gp) && !gp->IsFakeClient())
        {
            if (IsEntityAlive(ent) && ReadPlayerTeam(ent) == kTeamSurvivor)
            {
                auto *obj = reinterpret_cast<Anne_Weapon_ShootPositionClass *>(this);
                g_OldShootPos[client] = (obj->*Anne_Weapon_ShootPositionClass::Anne_Weapon_ShootPosition_Actual)();
                g_HasOldShootPos[client] = true;
                ++g_Stats.fireBulletsRunCmd;
            }
            else
            {
                g_HasOldShootPos[client] = false;
            }
        }
    }

    DETOUR_MEMBER_CALL(Anne_PlayerRunCommand)(ucmd, moveHelper);
}

DETOUR_DECL_MEMBER1(Anne_CTerrorPlayer_Touch, void, CBaseEntity *, other)
{
    if (!g_LadderBlockCvar || !g_ModulePluginActive[kModuleLadderBlock] || g_LadderBlockFlags == 0 || !other)
    {
        DETOUR_MEMBER_CALL(Anne_CTerrorPlayer_Touch)(other);
        return;
    }

    CBaseEntity *self = reinterpret_cast<CBaseEntity *>(this);
    // 2-instruction fast path: ignore all touches unless climber is on a ladder
    if (ReadMoveType(self) != kMoveTypeLadder)
    {
        DETOUR_MEMBER_CALL(Anne_CTerrorPlayer_Touch)(other);
        return;
    }

    ++g_Stats.ladderBlockTouchCalls;

    int selfIdx = EntityToIndex(self);
    int otherIdx = EntityToIndex(other);
    IGamePlayer *selfPlayer = nullptr;
    if (IsClientInGameFast(selfIdx, &selfPlayer) && IsClientInGameFast(otherIdx))
    {
        if (ReadPlayerTeam(self) != ReadPlayerTeam(other) && g_OriginOffset >= 0)
        {
            float selfZ = ReadField<float>(self, g_OriginOffset + 8);
            float otherZ = ReadField<float>(other, g_OriginOffset + 8);
            if (selfZ < otherZ)
            {
                int selfClass = ReadZombieClass(self);
                if (selfClass != kZombieJockey && selfClass >= 0 && selfClass <= 30 &&
                    (g_LadderBlockFlags & (1 << selfClass)) != 0)
                {
                    if (!(selfClass == kZombieTank && selfPlayer->IsFakeClient()))
                    {
                        int otherClass = ReadZombieClass(other);
                        bool immune = (otherClass >= 0 && otherClass <= 30 && (g_LadderBlockImmune & (1 << otherClass)) != 0) ||
                                      (otherIdx <= kMaxClients && g_ClientInCharge[otherIdx]);
                        if (!immune)
                        {
                            EnsurePlayerDataMapOffsets(other);
                            if (ReadMoveType(other) == kMoveTypeLadder)
                            {
                                int originOffs = g_PlayerAbsOriginOffset >= 0 ? g_PlayerAbsOriginOffset : g_OriginOffset;
                                Vector origin = ReadVectorField(other, originOffs);
                                origin.z += 2.5f;
                                CallEntityTeleport(other, &origin, nullptr, nullptr);
                            }
                            else
                            {
                                Vector vel(0.0f, 0.0f, 251.0f);
                                CallEntityTeleport(other, nullptr, nullptr, &vel);
                            }
                            ++g_Stats.ladderBlockPushed;
                        }
                    }
                }
            }
        }
    }

    DETOUR_MEMBER_CALL(Anne_CTerrorPlayer_Touch)(other);
}

DETOUR_DECL_MEMBER0(Anne_Vomit_PhysicsSolidMask, unsigned int)
{
    unsigned int mask = DETOUR_MEMBER_CALL(Anne_Vomit_PhysicsSolidMask)();
    if (g_VomitHitboxesCvar && g_ModulePluginActive[kModuleVomitHitboxes])
    {
        ++g_Stats.vomitMaskCalls;
        if (IsAnySurvivorVomitedAndDown())
        {
            ++g_Stats.vomitMaskHitboxEnabled;
            return mask | kContentsHitbox;
        }
    }
    return mask;
}

DETOUR_DECL_MEMBER0(Anne_VomitParticle_PhysicsSolidMask, unsigned int)
{
    unsigned int mask = DETOUR_MEMBER_CALL(Anne_VomitParticle_PhysicsSolidMask)();
    if (g_VomitHitboxesCvar && g_ModulePluginActive[kModuleVomitHitboxes])
    {
        ++g_Stats.vomitMaskCalls;
        if (IsAnySurvivorVomitedAndDown())
        {
            ++g_Stats.vomitMaskHitboxEnabled;
            return mask | kContentsHitbox;
        }
    }
    return mask;
}

DETOUR_DECL_MEMBER3(Anne_TestHitboxes, bool, const void *, ray, unsigned int, fContentsMask, void *, tr)
{
    // 2-instruction fast path for all bullets, shotguns, melee, and non-vomit traces
    if (fContentsMask != kVomitHitboxMask)
    {
        ++g_Stats.vomitTestShortCircuited;
        return DETOUR_MEMBER_CALL(Anne_TestHitboxes)(ray, fContentsMask, tr);
    }

    if (!g_VomitHitboxesCvar || !g_ModulePluginActive[kModuleVomitHitboxes])
        return DETOUR_MEMBER_CALL(Anne_TestHitboxes)(ray, fContentsMask, tr);

    ++g_Stats.vomitTestCalls;
    if (IsSurvivorVomitedAndDown(reinterpret_cast<const CBaseEntity *>(this)))
        return DETOUR_MEMBER_CALL(Anne_TestHitboxes)(ray, fContentsMask, tr);

    ++g_Stats.vomitTestSuppressed;
    return false;
}

// Engine defense-in-depth: FindPickerEntityClass / FindPickerEntity / FindEntityClassForward
// dereference pPlayer unconditionally (CBasePlayer::EyeVectors). Console cheat commands such as
// `jockey` and `jockeyme` pass UTIL_GetCommandClient() without a null check, crashing SRCDS when
// invoked from server console / cfg / RCON with sv_cheats 1.
DETOUR_DECL_STATIC2(Anne_FindPickerEntityClass, void *, void *, pPlayer, char *, classname)
{
    if (g_PickerNullGuardCvar && !pPlayer)
    {
        ++g_Stats.pickerNullBlocked;
        return nullptr;
    }
    return DETOUR_STATIC_CALL(Anne_FindPickerEntityClass)(pPlayer, classname);
}

DETOUR_DECL_STATIC1(Anne_FindPickerEntity, void *, void *, pPlayer)
{
    if (g_PickerNullGuardCvar && !pPlayer)
    {
        ++g_Stats.pickerNullBlocked;
        return nullptr;
    }
    return DETOUR_STATIC_CALL(Anne_FindPickerEntity)(pPlayer);
}

DETOUR_DECL_STATIC2(Anne_FindEntityClassForward, void *, void *, pPlayer, char *, classname)
{
    if (g_PickerNullGuardCvar && !pPlayer)
    {
        ++g_Stats.pickerNullBlocked;
        return nullptr;
    }
    return DETOUR_STATIC_CALL(Anne_FindEntityClassForward)(pPlayer, classname);
}

#if !defined(_WIN32)
bool IsValidEngineBfWrite(const EngineBfWrite *bw, int minBytes)
{
    if (!bw || !bw->m_pData)
        return false;
    if (bw->m_nDataBytes < minBytes || bw->m_nDataBytes > kServerInfoMaxSaneBufferBytes)
        return false;
    if (bw->m_nDataBits != bw->m_nDataBytes * 8)
        return false;
    if (bw->m_iCurBit < 0 || bw->m_iCurBit > bw->m_nDataBits)
        return false;
    return true;
}

void ResetEngineBfWrite(EngineBfWrite *bw)
{
    if (!bw || !bw->m_pData)
        return;
    int bytesWritten = (bw->m_iCurBit + 7) / 8;
    int bytesToClear = std::min(bw->m_nDataBytes, bytesWritten + 4);
    if (bytesToClear > 0)
        std::memset(bw->m_pData, 0, static_cast<std::size_t>(bytesToClear));
    bw->m_iCurBit = 0;
    bw->m_bOverflow = false;
}

bool FlushNetChanReliableStream(void *netChan)
{
    if (!netChan || !g_FnCreateFragmentsFromBuffer)
        return false;
    auto *reliable = reinterpret_cast<EngineBfWrite *>(
        static_cast<std::uint8_t *>(netChan) + kCNetChanReliableStreamOffset);
    if (!IsValidEngineBfWrite(reliable, kServerInfoMinBufferBytes) || reliable->m_bOverflow)
        return false;
    if (reliable->m_iCurBit <= 0)
        return true;
    if (!g_FnCreateFragmentsFromBuffer(netChan, reliable, kFragNormalStream))
        return false;
    ResetEngineBfWrite(reliable);
    return true;
}

// Engine fix: CBaseClient::SendServerInfo packs SVC_Print + SVC_ServerInfo + NET_Tick +
// NET_SetConVar + all stringtable baselines + NET_SignonState into one 228,000-byte bf_write.
// Custom maps lacking stringtable_dictionary.dct (e.g. l4d2_ic_2_1/l4d2_ic2_2) or oversized
// maps (c5m1_waterfront_sndscape) exceed 228,000 bytes when writing the "Scenes" table,
// triggering Host_Error("Overflow error writing string table baseline Scenes").
// Flushing completed chunks into CNetChan's ordered FRAG_NORMAL_STREAM waiting list before the
// buffer fills keeps every chunk within NET_MAX_PAYLOAD while remaining 100% stock-client safe.
DETOUR_DECL_MEMBER0(Anne_CBaseClient_SendServerInfo, bool)
{
    if (!g_ServerInfoSplitCvar || !g_FnCreateFragmentsFromBuffer)
        return DETOUR_MEMBER_CALL(Anne_CBaseClient_SendServerInfo)();

    void *netChan = ReadField<void *>(this, kCBaseClientNetChannelOffset);
    bool track = false;
    if (netChan)
    {
        int remoteAddrType = ReadField<int>(netChan, kCNetChanRemoteAddrOffset);
        auto *reliable = reinterpret_cast<EngineBfWrite *>(
            static_cast<std::uint8_t *>(netChan) + kCNetChanReliableStreamOffset);
        if (remoteAddrType != 0 && IsValidEngineBfWrite(reliable, kServerInfoMinBufferBytes))
        {
            if (reliable->m_iCurBit <= 0 || FlushNetChanReliableStream(netChan))
                track = true;
            else
                ++g_Stats.errors;
        }
        else if (remoteAddrType != 0 && !g_ServerInfoLayoutWarned)
        {
            g_ServerInfoLayoutWarned = true;
            ++g_Stats.errors;
            smutils->LogError(myself, "Unexpected CNetChan layout in SendServerInfo; baseline split skipped");
        }
    }

    if (!track)
        return DETOUR_MEMBER_CALL(Anne_CBaseClient_SendServerInfo)();

    ++g_Stats.serverInfoSplitCalls;
    struct ScopeGuard
    {
        ServerInfoSplitContext prev;
        explicit ScopeGuard(void *chan) : prev(g_ServerInfoSplitCtx)
        {
            g_ServerInfoSplitCtx = ServerInfoSplitContext{chan, 0, false};
        }
        ~ScopeGuard()
        {
            g_ServerInfoSplitCtx = prev;
        }
    } guard(netChan);

    return DETOUR_MEMBER_CALL(Anne_CBaseClient_SendServerInfo)();
}

DETOUR_DECL_MEMBER1(Anne_SVC_CreateStringTable_WriteToBuffer, bool, void *, rawBuf)
{
    void *netChan = g_ServerInfoSplitCtx.netChan;
    if (!netChan || !g_ServerInfoSplitCvar || !g_FnCreateFragmentsFromBuffer || !rawBuf)
        return DETOUR_MEMBER_CALL(Anne_SVC_CreateStringTable_WriteToBuffer)(rawBuf);

    auto *buf = static_cast<EngineBfWrite *>(rawBuf);
    if (!IsValidEngineBfWrite(buf, kServerInfoMinBufferBytes) || buf->m_bOverflow ||
        !buf->m_pDebugName || std::strcmp(buf->m_pDebugName, "SV_SendServerinfo->msg") != 0)
    {
        return DETOUR_MEMBER_CALL(Anne_SVC_CreateStringTable_WriteToBuffer)(rawBuf);
    }

    const char *tableName = ReadField<const char *>(this, kSvcCreateStringTableNameOffset);
    const auto *dataOut = reinterpret_cast<const EngineBfWrite *>(
        reinterpret_cast<const std::uint8_t *>(this) + kSvcCreateStringTableDataOutOffset);
    if (!tableName || !IsValidEngineBfWrite(dataOut, 1))
    {
        if (!g_ServerInfoLayoutWarned)
        {
            g_ServerInfoLayoutWarned = true;
            ++g_Stats.errors;
            smutils->LogError(myself, "Unexpected SVC_CreateStringTable layout in WriteToBuffer; baseline split skipped");
        }
        return DETOUR_MEMBER_CALL(Anne_SVC_CreateStringTable_WriteToBuffer)(rawBuf);
    }

    int nameLen = 0;
    while (nameLen < 255 && tableName[nameLen] != '\0')
        ++nameLen;

    const std::int64_t tableBits =
        static_cast<std::int64_t>(kSvcCreateStringTableFixedHeaderBits) +
        static_cast<std::int64_t>(nameLen + 1) * 8 +
        static_cast<std::int64_t>(dataOut->m_iCurBit);
    const std::int64_t headroomBits = static_cast<std::int64_t>(kServerInfoFlushHeadroomBytes) * 8;
    const std::int64_t remainingBits =
        static_cast<std::int64_t>(buf->m_nDataBits) - static_cast<std::int64_t>(buf->m_iCurBit);

    if (buf->m_iCurBit > 0 && remainingBits < tableBits + headroomBits)
    {
        const std::uint32_t flushedBytes = static_cast<std::uint32_t>((buf->m_iCurBit + 7) / 8);
        const std::uint32_t tableBytes = static_cast<std::uint32_t>((tableBits + 7) / 8);
        if (FlushNetChanReliableStream(netChan) &&
            g_FnCreateFragmentsFromBuffer(netChan, buf, kFragNormalStream))
        {
            ResetEngineBfWrite(buf);
            g_ServerInfoSplitCtx.flushedBytes += flushedBytes;
            ++g_Stats.serverInfoSplitFlushes;
            if (!g_ServerInfoSplitCtx.flushedAny)
            {
                g_ServerInfoSplitCtx.flushedAny = true;
                ++g_Stats.serverInfoSplitClients;
            }
            if (g_Stats.serverInfoSplitFlushes <= 32)
            {
                smutils->LogMessage(
                    myself,
                    "Split SendServerInfo before string table '%s' (flushed=%uB, nextTable=%uB, bufMax=%dB)",
                    tableName,
                    flushedBytes,
                    tableBytes,
                    buf->m_nDataBytes);
            }
        }
        else
        {
            ++g_Stats.errors;
            smutils->LogError(
                myself,
                "Failed to flush SendServerInfo fragment before string table '%s'",
                tableName);
        }
    }

    bool ok = DETOUR_MEMBER_CALL(Anne_SVC_CreateStringTable_WriteToBuffer)(rawBuf);
    if (ok && buf->m_iCurBit >= 0)
    {
        const std::uint32_t totalBytes =
            g_ServerInfoSplitCtx.flushedBytes + static_cast<std::uint32_t>((buf->m_iCurBit + 7) / 8);
        if (totalBytes > g_Stats.serverInfoMaxBytes)
            g_Stats.serverInfoMaxBytes = totalBytes;
    }
    return ok;
}

inline void ResetTraceListDataVirtual(void *traceList)
{
    if (!traceList)
        return;
    void **vtable = *reinterpret_cast<void ***>(traceList);
    if (!vtable || !vtable[kTraceListDataResetVtableSlot])
        return;
    auto fn = reinterpret_cast<FnTraceListDataReset>(vtable[kTraceListDataResetVtableSlot]);
    fn(traceList);
}

// Engine fix: CChainsaw caches a raw CTerrorPlayer* in m_pPlayer (+0x1804) that is only refreshed
// inside CChainsaw::UpdateOwnerAndViewmodel() (called by Deploy/PrimaryAttack/Holster, omitted by
// Drop) and is intentionally left populated by Drop because CChainsaw::ItemPostFrame()'s fuel-empty
// path calls CCSPlayer::DropWeapon(this, true, NULL) and immediately re-reads m_pPlayer (+0x1804)
// to call GiveNamedItem("weapon_pistol") and SwitchToNextBestWeapon(NULL).
// When a dropped chainsaw's previous owner disconnects or a temporary bot is destroyed, and another
// survivor/bot picks up that chainsaw without deploying it (e.g. l4d2_pickup blocking automatic
// secondary switch), a subsequent CChainsaw::Drop dereferences the dangling m_pPlayer in
// RumbleEffect() and crashes. Calling UpdateOwnerAndViewmodel() pre-Drop refreshes m_pPlayer from
// the safe m_hOwner EHANDLE without zeroing it post-Drop, eliminating the UAF while keeping
// ItemPostFrame()'s post-DropWeapon fuel-empty handoff intact.
DETOUR_DECL_MEMBER1(Anne_CChainsaw_Drop, void, const Vector *, vecVelocity)
{
    if (!g_ChainsawDropGuardCvar || !g_FnChainsawUpdateOwnerAndViewmodel)
    {
        DETOUR_MEMBER_CALL(Anne_CChainsaw_Drop)(vecVelocity);
        return;
    }

    ++g_Stats.chainsawDropCalls;
    void *prevCachedPlayer = ReadField<void *>(this, kChainsawPlayerOffset);
    g_FnChainsawUpdateOwnerAndViewmodel(this);
    if (ReadField<void *>(this, kChainsawPlayerOffset) != prevCachedPlayer)
        ++g_Stats.chainsawDropResynced;

    DETOUR_MEMBER_CALL(Anne_CChainsaw_Drop)(vecVelocity);
}

// Engine fix: CGameMovement::SetupMovementBounds populates m_pTraceListData (+0x7cc) with raw
// IHandleEntity* pointers around the moving player, but CGameMovement::ProcessMovement never resets
// m_pTraceListData on exit. If an entity inside those cached bounds is freed during subsequent
// entity Think simulation and a rotating door / pusher invokes CTerrorGameMovement::UnblockPusher,
// GameMovementTraceHull reuses the stale m_pTraceListData and calls GetRefEHandle() on the freed
// entity pointer. Resetting m_pTraceListData when ProcessMovement finishes and temporarily hiding
// it across UnblockPusher forces clean real-time traces without disturbing nested bot door pushes.
DETOUR_DECL_MEMBER2(Anne_CGameMovement_ProcessMovement, void, void *, pPlayer, void *, pMove)
{
    DETOUR_MEMBER_CALL(Anne_CGameMovement_ProcessMovement)(pPlayer, pMove);

    if (!g_TraceListGuardCvar)
        return;

    if (ReadField<std::uint8_t>(this, kGameMovementProcessingOffset) == 0)
    {
        void *traceList = ReadField<void *>(this, kGameMovementTraceListDataOffset);
        if (traceList)
        {
            ResetTraceListDataVirtual(traceList);
            ++g_Stats.traceListResets;
        }
    }
}

DETOUR_DECL_MEMBER2(Anne_CTerrorGameMovement_UnblockPusher, void, void *, pPlayer, void *, pPusher)
{
    if (!g_TraceListGuardCvar)
    {
        DETOUR_MEMBER_CALL(Anne_CTerrorGameMovement_UnblockPusher)(pPlayer, pPusher);
        return;
    }

    void *savedTraceList = ReadField<void *>(this, kGameMovementTraceListDataOffset);
    if (savedTraceList)
    {
        WriteField<void *>(this, kGameMovementTraceListDataOffset, nullptr);
        ++g_Stats.unblockPusherGuarded;
    }

    DETOUR_MEMBER_CALL(Anne_CTerrorGameMovement_UnblockPusher)(pPlayer, pPusher);

    if (savedTraceList && ReadField<void *>(this, kGameMovementTraceListDataOffset) == nullptr)
    {
        if (ReadField<std::uint8_t>(this, kGameMovementProcessingOffset) == 0)
            ResetTraceListDataVirtual(savedTraceList);
        WriteField<void *>(this, kGameMovementTraceListDataOffset, savedTraceList);
    }
}
#endif

// Solution 1 (part A): CTerrorWeapon::OnHit forwards shoves hitting a teammate pinned by a Hunter
// or Charger (m_pounceAttacker/m_pummelAttacker) before checking z_gun_survivor_friend_push,
// but omits m_jockeyAttacker (which sits after z_gun_survivor_friend_push == 0 and skips OnStunned).
DETOUR_DECL_MEMBER3(Anne_Weapon_OnHit, bool, CGameTrace *, tr, const Vector *, vecDir, bool, bFirstHit)
{
    if (g_JockeyShoveRescueCvar && bFirstHit && !g_InJockeyShoveRedirect && tr && vecDir && tr->m_pEnt)
    {
        CBaseEntity *weapon = reinterpret_cast<CBaseEntity *>(this);
        CBaseEntity *owner = GetWeaponPlayerOwner(weapon);
        CBaseEntity *jockey = FindRidingJockeyForShoveRescue(owner, tr->m_pEnt);
        if (jockey)
            RedirectShoveToRidingJockey(weapon, jockey, tr, vecDir, false);
    }

    return DETOUR_MEMBER_CALL(Anne_Weapon_OnHit)(tr, vecDir, bFirstHit);
}

// Solution 1 (part B): CTerrorWeapon::TestSwingCollision skips calling OnHit (while still calling
// MarkAsHit) when a swept teammate is airborne (GetGroundEntity() == NULL) or outside
// z_gun_survivor_shove_dot (0.95 / 18.2 deg), and CBaseBeltItem::OnHit returns false on teammates
// without calling CTerrorWeapon::OnHit. Catch any newly marked teammate still ridden by a Jockey.
DETOUR_DECL_MEMBER1(Anne_TestSwingCollision, bool, const Vector *, vecDir)
{
    CBaseEntity *weapon = reinterpret_cast<CBaseEntity *>(this);
    const bool trackHits = g_JockeyShoveRescueCvar && !g_InJockeyShoveRedirect && vecDir &&
                           g_WeaponHitEntitiesOffset >= 0 && g_WeaponHitCountOffset >= 0;

    int prevHitCount = 0;
    if (trackHits)
    {
        prevHitCount = ReadField<int>(weapon, g_WeaponHitCountOffset);
        if (prevHitCount < 0)
            prevHitCount = 0;
        else if (prevHitCount > kWeaponMaxHitEntities)
            prevHitCount = kWeaponMaxHitEntities;
    }

    bool hit = DETOUR_MEMBER_CALL(Anne_TestSwingCollision)(vecDir);

    if (trackHits)
    {
        int newHitCount = ReadField<int>(weapon, g_WeaponHitCountOffset);
        if (newHitCount > kWeaponMaxHitEntities)
            newHitCount = kWeaponMaxHitEntities;

        if (newHitCount > prevHitCount)
        {
            int ownerIdx = -1;
            CBaseEntity *owner = GetWeaponPlayerOwner(weapon, &ownerIdx);
            if (owner && ReadPlayerTeam(owner) == kTeamSurvivor && IsEntityAlive(owner))
            {
                const int scanEnd = newHitCount;
                for (int i = prevHitCount; i < scanEnd; ++i)
                {
                    CBaseEntity *teammate = GetEntityFromHandleField(weapon, g_WeaponHitEntitiesOffset + i * 4);
                    CBaseEntity *jockey = FindRidingJockeyForShoveRescue(owner, teammate);
                    if (!jockey || HasWeaponHitEntity(weapon, jockey))
                        continue;

                    Vector startPos(0.0f, 0.0f, 0.0f);
                    IGamePlayer *ownerPlayer = nullptr;
                    if (g_ServerClients && IsClientInGameFast(ownerIdx, &ownerPlayer) && ownerPlayer && ownerPlayer->GetEdict())
                    {
                        g_ServerClients->ClientEarPosition(ownerPlayer->GetEdict(), &startPos);
                    }
                    else if (g_OriginOffset >= 0)
                    {
                        startPos = ReadVectorField(owner, g_OriginOffset);
                        startPos.z += 56.0f;
                    }

                    Vector endPos = startPos + (*vecDir) * 32.0f;
                    if (g_OriginOffset >= 0)
                    {
                        endPos = ReadVectorField(teammate, g_OriginOffset);
                        endPos.z += 52.0f;
                    }

                    CGameTrace tr;
                    tr.startpos = startPos;
                    tr.endpos = endPos;
                    tr.plane.normal = Vector(-vecDir->x, -vecDir->y, -vecDir->z);
                    tr.plane.dist = 0.0f;
                    tr.plane.type = 0;
                    tr.plane.signbits = 0;
                    tr.fraction = 0.5f;
                    tr.contents = 0;
                    tr.dispFlags = 0;
                    tr.allsolid = false;
                    tr.startsolid = false;
                    tr.fractionleftsolid = 0.0f;
                    tr.surface.name = "**empty**";
                    tr.surface.surfaceProps = 0;
                    tr.surface.flags = 0;
                    tr.hitgroup = 0;
                    tr.physicsbone = 0;
                    tr.m_pEnt = jockey;
                    tr.hitbox = 0;

                    RedirectShoveToRidingJockey(weapon, jockey, &tr, vecDir, true);
                }
            }
        }
    }

    return hit;
}

// Skip lag compensation during CTerrorWeapon::DoSwing() for airborne/player-standing Jockeys
// and lunging Hunters. Their contact/ride check (CLeap::OnTouch / CLunge::OnTouch) evaluates
// real-time server positions, so rewinding an incoming 700+ u/s leaper by RTT + lerp shrinks
// the effective sweep window to max(0, ~84ms - (RTT + lerp)) while grounded/strafing targets
// still benefit from shove lag compensation.
bool ShouldSkipShoveLagComp(const CBaseEntity *target)
{
    if (!target)
        return false;

    int idx = EntityToIndex(const_cast<CBaseEntity *>(target));
    if (!IsClientInGameFast(idx) || ReadPlayerTeam(target) != kTeamInfected || !IsEntityAlive(target))
        return false;

    const int zc = ReadZombieClass(target);
    if (zc == kZombieJockey)
    {
        int groundIdx = -1;
        CBaseEntity *ground = GetEntityFromHandleField(target, g_GroundEntityOffset, &groundIdx);
        return !ground || (gpGlobals && groundIdx >= 1 && groundIdx <= gpGlobals->maxClients);
    }

    if (zc == kZombieHunter)
        return ReadPropBool(target, g_AttemptingToPounceOffset, g_AttemptingToPounceSize);

    return false;
}

// Solution 2: Track the active survivor executing CTerrorWeapon::DoSwing() so
// CTerrorPlayer::WantsLagCompensationOnEntity does not drop lag compensation after 5 ticks
// (50ms on 100-tick servers) when M2 is tapped rather than held throughout the 0.2s shove sweep,
// while skipping rewind for airborne Jockeys / lunging Hunters so real-time OnTouch does not
// outrace a rewound shove sweep.
DETOUR_DECL_MEMBER0(Anne_Weapon_DoSwing, void)
{
    if (!g_ShoveLagCompCvar && !g_ShoveAirNoLagCompCvar)
    {
        DETOUR_MEMBER_CALL(Anne_Weapon_DoSwing)();
        return;
    }

    CBaseEntity *weapon = reinterpret_cast<CBaseEntity *>(this);
    CBaseEntity *owner = GetWeaponPlayerOwner(weapon);
    if (owner && ReadPlayerTeam(owner) == kTeamSurvivor && IsEntityAlive(owner))
    {
        ScopedValueGuard<CBaseEntity *> swingGuard(g_DoSwingPlayer, owner);
        DETOUR_MEMBER_CALL(Anne_Weapon_DoSwing)();
        return;
    }

    DETOUR_MEMBER_CALL(Anne_Weapon_DoSwing)();
}

DETOUR_DECL_MEMBER3(
    Anne_WantsLagCompensationOnEntity,
    bool,
    const CBaseEntity *,
    pEntity,
    const void *,
    pCmd,
    const void *,
    pEntityTransmitBits)
{
    // 1-pointer fast path for all gunshots, melee primaries, and non-shove lagcomp calls
    if (reinterpret_cast<const CBaseEntity *>(this) != g_DoSwingPlayer || !pCmd)
        return DETOUR_MEMBER_CALL(Anne_WantsLagCompensationOnEntity)(pEntity, pCmd, pEntityTransmitBits);

    if (g_ShoveAirNoLagCompCvar && ShouldSkipShoveLagComp(pEntity))
    {
        ++g_Stats.shoveLagCompSkippedAir;
        return false;
    }

    if (!g_ShoveLagCompCvar)
        return DETOUR_MEMBER_CALL(Anne_WantsLagCompensationOnEntity)(pEntity, pCmd, pEntityTransmitBits);

    const std::uint32_t buttons = ReadField<std::uint32_t>(pCmd, static_cast<int>(kUserCmdButtonsOffset));
    if ((buttons & (kInAttack | kInAttack2)) == 0)
    {
        alignas(4) std::uint8_t cmdCopy[kUserCmdSize];
        std::memcpy(cmdCopy, pCmd, kUserCmdSize);
        WriteField<std::uint32_t>(cmdCopy, static_cast<int>(kUserCmdButtonsOffset), buttons | kInAttack2);
        ++g_Stats.shoveLagCompExtended;
        return DETOUR_MEMBER_CALL(Anne_WantsLagCompensationOnEntity)(pEntity, cmdCopy, pEntityTransmitBits);
    }

    return DETOUR_MEMBER_CALL(Anne_WantsLagCompensationOnEntity)(pEntity, pCmd, pEntityTransmitBits);
}

// ---------------------------------------------------------------------------
// Detour management & ConVars
// ---------------------------------------------------------------------------

namespace
{
#if !defined(_WIN32)
// Linux engine_srv.so!COM_ParseLine(const char *data) sign-extends each char into int via
// movsbl (0F BE). UTF-8 non-ASCII bytes (0x80..0xFF) become negative (< ' '), causing
// COM_ParseLine to split lines mid-comment and drop UTF-8 runs as "whitespace", turning
// trailing ASCII tokens inside `//` comments into standalone console commands.
// Patching the 4 movsbl opcodes (0F BE -> 0F B6, movzbl) makes byte loads unsigned (0..255)
// so only control characters (<= 0x1F) terminate lines and get skipped between lines.
constexpr std::size_t kComParseLineSpan = 0x7b;
constexpr std::size_t kComParseLinePatchOffsets[4] = {0x12, 0x24, 0x5c, 0x6c};

bool VerifyComParseLineBytes(const std::uint8_t *base)
{
    static constexpr std::uint8_t kAnchor00[] = {0x55, 0x89, 0xE5};
    static constexpr std::uint8_t kAnchor11[] = {0x0F, 0xBE, 0x08, 0x31, 0xD2};
    static constexpr std::uint8_t kAnchor23[] = {0x0F, 0xBE, 0x08, 0x83, 0xF9, 0x09};
    static constexpr std::uint8_t kAnchor4B[] = {0x83, 0xF9, 0x1F, 0x7F, 0xDB};
    static constexpr std::uint8_t kAnchor5B[] = {0x0F, 0xBE, 0x10, 0x83, 0xFA, 0x1F, 0x7E, 0x10};
    static constexpr std::uint8_t kAnchor6B[] = {0x0F, 0xBE, 0x10, 0x83, 0xFA, 0x1F, 0x7F, 0xD6};

    return std::memcmp(base + 0x00, kAnchor00, sizeof(kAnchor00)) == 0
        && std::memcmp(base + 0x11, kAnchor11, sizeof(kAnchor11)) == 0
        && std::memcmp(base + 0x23, kAnchor23, sizeof(kAnchor23)) == 0
        && std::memcmp(base + 0x4b, kAnchor4B, sizeof(kAnchor4B)) == 0
        && std::memcmp(base + 0x5b, kAnchor5B, sizeof(kAnchor5B)) == 0
        && std::memcmp(base + 0x6b, kAnchor6B, sizeof(kAnchor6B)) == 0;
}

bool SetComParseLinePatched(bool enable)
{
    if (!g_ComParseLineAddr || !g_ComParseLineVerified)
        return false;
    if (g_ComParseLinePatched == enable)
        return true;

    long pageSize = ::sysconf(_SC_PAGESIZE);
    if (pageSize <= 0)
        pageSize = 4096;

    std::uintptr_t startAddr = reinterpret_cast<std::uintptr_t>(g_ComParseLineAddr);
    std::uintptr_t endAddr = startAddr + kComParseLineSpan;
    std::uintptr_t pageMask = static_cast<std::uintptr_t>(pageSize - 1);
    std::uintptr_t pageStart = startAddr & ~pageMask;
    std::size_t pageLen = static_cast<std::size_t>(((endAddr + pageMask) & ~pageMask) - pageStart);

    if (::mprotect(reinterpret_cast<void *>(pageStart), pageLen, PROT_READ | PROT_WRITE | PROT_EXEC) != 0)
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "mprotect(RWX) failed for COM_ParseLine patch");
        return false;
    }

    auto *base = static_cast<std::uint8_t *>(g_ComParseLineAddr);
    std::uint8_t opcode = enable ? 0xB6u : 0xBEu;
    for (std::size_t off : kComParseLinePatchOffsets)
        base[off] = opcode;

    __builtin___clear_cache(
        reinterpret_cast<char *>(base + 0x11),
        reinterpret_cast<char *>(base + 0x70));

    if (::mprotect(reinterpret_cast<void *>(pageStart), pageLen, PROT_READ | PROT_EXEC) != 0)
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "mprotect(RX) restore failed for COM_ParseLine patch");
    }

    g_ComParseLinePatched = enable;
    return true;
}

void InitComParseLinePatch()
{
    g_ComParseLineAddr = nullptr;
    g_ComParseLineVerified = false;
    g_ComParseLinePatched = false;

    void *addr = nullptr;
    if (!g_GameConfig || !g_GameConfig->GetMemSig("COM_ParseLine", &addr) || !addr)
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "Failed to resolve engine COM_ParseLine signature; cfg UTF-8 patch disabled");
        return;
    }

    if (!VerifyComParseLineBytes(static_cast<const std::uint8_t *>(addr)))
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "COM_ParseLine bytes did not match expected Linux x86 layout; cfg UTF-8 patch disabled");
        return;
    }

    g_ComParseLineAddr = addr;
    g_ComParseLineVerified = true;
    if (g_CfgUtf8FixCvar)
        SetComParseLinePatched(true);
}

void ShutdownComParseLinePatch()
{
    if (g_ComParseLinePatched)
        SetComParseLinePatched(false);
    g_ComParseLineAddr = nullptr;
    g_ComParseLineVerified = false;
    g_ComParseLinePatched = false;
}
#else
bool SetComParseLinePatched(bool)
{
    return false;
}

void InitComParseLinePatch()
{
}

void ShutdownComParseLinePatch()
{
}
#endif

void DestroyDetour(CDetour *&detour)
{
    if (!detour)
        return;
    detour->Destroy();
    detour = nullptr;
}

bool IsModuleDetourReady(int moduleId)
{
    switch (moduleId)
    {
        case kModulePassFilter:
            return g_PassFilterAddr != nullptr && g_UpdateTongueTargetDetour != nullptr;
        case kModuleRocketJump:
            return g_SetGroundEntityDetour != nullptr;
        case kModuleFireBullets:
            return g_PlayerRunCmdDetour != nullptr && g_WeaponShootPosDetour != nullptr;
        case kModuleLadderBlock:
            return g_TouchDetour != nullptr && g_TeleportVtableIndex >= 0;
        case kModuleVomitHitboxes:
            return g_TestHitboxesDetour != nullptr && g_VomitSolidMaskDetour != nullptr;
        default:
            return false;
    }
}

bool IsModuleCvarEnabled(int moduleId)
{
    switch (moduleId)
    {
        case kModulePassFilter:    return g_PassFilterCvar;
        case kModuleRocketJump:    return g_RocketJumpCvar;
        case kModuleFireBullets:   return g_FireBulletsCvar;
        case kModuleLadderBlock:   return g_LadderBlockCvar;
        case kModuleVomitHitboxes: return g_VomitHitboxesCvar;
        default:                   return false;
    }
}

bool IsModuleEffectivelyActive(int moduleId)
{
    return IsModuleCvarEnabled(moduleId) && IsModuleDetourReady(moduleId);
}

bool EnsurePassFilterDetour()
{
    if (g_PassFilterDetour)
        return true;
    if (!g_PassFilterAddr)
        return false;

    // Created lazily after collisionhook.ext has already loaded and hooked
    // PassServerEntityFilter, so SafetyHook cleanly relocates collisionhook's E9
    // jump and SDK_OnUnload restores LIFO before collisionhook unloads.
    g_PassFilterDetour = DETOUR_CREATE_STATIC(Anne_PassServerEntityFilter, g_PassFilterAddr);
    if (!g_PassFilterDetour)
    {
        ++g_Stats.errors;
        return false;
    }
    g_PassFilterDetour->EnableDetour();
    return true;
}

void EnsurePlayerVirtualDetours(CBaseEntity *player)
{
    if (!player)
        return;

    EnsurePlayerDataMapOffsets(player);

    void **vtable = *reinterpret_cast<void ***>(player);
    if (!vtable)
        return;

    // Bot classes (NextBotPlayer / SurvivorBot) may override these virtuals on Windows, where the
    // detour target is taken from the live vtable. Only take vtable slots from a human player so the
    // detours always land on CTerrorPlayer's implementation; bots are covered once a human joins.
    int playerIdx = EntityToIndex(player);
    IGamePlayer *gamePlayer = (playerIdx >= 1 && playerIdx <= kMaxClients) ? playerhelpers->GetGamePlayer(playerIdx) : nullptr;
    if (gamePlayer && gamePlayer->IsFakeClient())
        return;

    bool fireBulletsWasReady = IsModuleDetourReady(kModuleFireBullets);
    bool ladderBlockWasReady = IsModuleDetourReady(kModuleLadderBlock);
    bool vomitWasReady = IsModuleDetourReady(kModuleVomitHitboxes);

    if (!g_PlayerRunCmdDetour && g_PlayerRunCmdVtableIndex >= 0 && vtable[g_PlayerRunCmdVtableIndex])
    {
        g_PlayerRunCmdDetour = DETOUR_CREATE_MEMBER(Anne_PlayerRunCommand, vtable[g_PlayerRunCmdVtableIndex]);
        if (g_PlayerRunCmdDetour)
            g_PlayerRunCmdDetour->EnableDetour();
    }

    if (!g_WeaponShootPosDetour && g_WeaponShootPosVtableIndex >= 0 && vtable[g_WeaponShootPosVtableIndex])
    {
        g_WeaponShootPosDetour = DETOUR_CREATE_MEMBER(Anne_Weapon_ShootPosition, vtable[g_WeaponShootPosVtableIndex]);
        if (g_WeaponShootPosDetour)
            g_WeaponShootPosDetour->EnableDetour();
    }

    if (!g_TouchDetour && g_TouchVtableIndex >= 0 && vtable[g_TouchVtableIndex])
    {
        g_TouchDetour = DETOUR_CREATE_MEMBER(Anne_CTerrorPlayer_Touch, vtable[g_TouchVtableIndex]);
        if (g_TouchDetour)
            g_TouchDetour->EnableDetour();
    }

    if (!g_TestHitboxesDetour && g_TestHitboxesVtableIndex >= 0 && vtable[g_TestHitboxesVtableIndex])
    {
        g_TestHitboxesDetour = DETOUR_CREATE_MEMBER(Anne_TestHitboxes, vtable[g_TestHitboxesVtableIndex]);
        if (g_TestHitboxesDetour)
            g_TestHitboxesDetour->EnableDetour();
    }

    if (!g_WantsLagCompDetour && g_WantsLagCompVtableIndex >= 0 && vtable[g_WantsLagCompVtableIndex])
    {
        g_WantsLagCompDetour = DETOUR_CREATE_MEMBER(Anne_WantsLagCompensationOnEntity, vtable[g_WantsLagCompVtableIndex]);
        if (g_WantsLagCompDetour)
            g_WantsLagCompDetour->EnableDetour();
    }

    if (!fireBulletsWasReady && IsModuleDetourReady(kModuleFireBullets) && g_FireBulletsCvar)
        FireModuleStateChanged(kModuleFireBullets, true);
    if (!ladderBlockWasReady && IsModuleDetourReady(kModuleLadderBlock) && g_LadderBlockCvar)
        FireModuleStateChanged(kModuleLadderBlock, true);
    if (!vomitWasReady && IsModuleDetourReady(kModuleVomitHitboxes) && g_VomitHitboxesCvar)
        FireModuleStateChanged(kModuleVomitHitboxes, true);
}

void EnsureVomitVirtualDetours(CBaseEntity *ent, bool isParticle)
{
    if (!ent || g_PhysicsSolidMaskVtableIndex < 0)
        return;

    void **vtable = *reinterpret_cast<void ***>(ent);
    if (!vtable || !vtable[g_PhysicsSolidMaskVtableIndex])
        return;

    void *fnAddr = vtable[g_PhysicsSolidMaskVtableIndex];
    bool wasReady = IsModuleDetourReady(kModuleVomitHitboxes);

    if (!isParticle)
    {
        if (!g_VomitSolidMaskDetour)
        {
            g_VomitSolidMaskAddr = fnAddr;
            g_VomitSolidMaskDetour = DETOUR_CREATE_MEMBER(Anne_Vomit_PhysicsSolidMask, fnAddr);
            if (g_VomitSolidMaskDetour)
                g_VomitSolidMaskDetour->EnableDetour();
        }
    }
    else
    {
        // Guard against MSVC ICF folding CVomit & CVomitParticle identical getters to the same address.
        if (!g_VomitParticleSolidMaskDetour && fnAddr != g_VomitSolidMaskAddr)
        {
            g_VomitParticleSolidMaskDetour = DETOUR_CREATE_MEMBER(Anne_VomitParticle_PhysicsSolidMask, fnAddr);
            if (g_VomitParticleSolidMaskDetour)
                g_VomitParticleSolidMaskDetour->EnableDetour();
        }
    }

    if (!wasReady && IsModuleDetourReady(kModuleVomitHitboxes) && g_VomitHitboxesCvar)
        FireModuleStateChanged(kModuleVomitHitboxes, true);
}

void OnPassFilterCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    bool next = ref.GetInt() != 0;
    if (next == g_PassFilterCvar)
        return;
    g_PassFilterCvar = next;
    if (!next)
        g_UpdateTongueTargetDepth = 0;
    FireModuleStateChanged(kModulePassFilter, IsModuleEffectivelyActive(kModulePassFilter));
}

void OnRocketJumpCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    bool next = ref.GetInt() != 0;
    if (next == g_RocketJumpCvar)
        return;
    g_RocketJumpCvar = next;
    FireModuleStateChanged(kModuleRocketJump, IsModuleEffectivelyActive(kModuleRocketJump));
}

void OnFireBulletsCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    bool next = ref.GetInt() != 0;
    if (next == g_FireBulletsCvar)
        return;
    g_FireBulletsCvar = next;
    if (!next)
        g_HasOldShootPos.fill(false);
    FireModuleStateChanged(kModuleFireBullets, IsModuleEffectivelyActive(kModuleFireBullets));
}

void OnLadderBlockCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    bool next = ref.GetInt() != 0;
    if (next == g_LadderBlockCvar)
        return;
    g_LadderBlockCvar = next;
    FireModuleStateChanged(kModuleLadderBlock, IsModuleEffectivelyActive(kModuleLadderBlock));
}

void OnVomitHitboxesCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    bool next = ref.GetInt() != 0;
    if (next == g_VomitHitboxesCvar)
        return;
    g_VomitHitboxesCvar = next;
    g_VomitDownCheckTick = -1;
    FireModuleStateChanged(kModuleVomitHitboxes, IsModuleEffectivelyActive(kModuleVomitHitboxes));
}

void OnReliableSoundCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    g_ReliableSoundCvar = ref.GetInt() != 0;
}

void OnCfgUtf8FixCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    bool next = ref.GetInt() != 0;
    g_CfgUtf8FixCvar = next;
    SetComParseLinePatched(next);
}

void OnPickerNullGuardCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    g_PickerNullGuardCvar = ref.GetInt() != 0;
}

void OnServerInfoSplitCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    g_ServerInfoSplitCvar = ref.GetInt() != 0;
}

void OnChainsawDropGuardCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    g_ChainsawDropGuardCvar = ref.GetInt() != 0;
}

void OnTraceListGuardCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    g_TraceListGuardCvar = ref.GetInt() != 0;
}

void OnJockeyShoveRescueCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    g_JockeyShoveRescueCvar = ref.GetInt() != 0;
}

void OnShoveLagCompCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    g_ShoveLagCompCvar = ref.GetInt() != 0;
}

void OnShoveAirNoLagCompCvarChanged(IConVar *var, const char *, float)
{
    if (g_Unloading)
        return;
    ConVarRef ref(var);
    g_ShoveAirNoLagCompCvar = ref.GetInt() != 0;
}

ConVar g_CvPassFilter(
    "anne_fixes_passfilter", "1", FCVAR_NONE,
    "Enable native M1 PassServerEntityFilter aggregation (0 = fallback to SP CH_PassFilter).",
    true, 0.0f, true, 1.0f, OnPassFilterCvarChanged);

ConVar g_CvRocketJump(
    "anne_fixes_rocketjump", "1", FCVAR_NONE,
    "Enable native M2 CGameMovement::SetGroundEntity rocket jump fix.",
    true, 0.0f, true, 1.0f, OnRocketJumpCvarChanged);

ConVar g_CvFireBullets(
    "anne_fixes_firebullets", "1", FCVAR_NONE,
    "Enable native M2 PlayerRunCommand + Weapon_ShootPosition fire bullets fix.",
    true, 0.0f, true, 1.0f, OnFireBulletsCvarChanged);

ConVar g_CvLadderBlock(
    "anne_fixes_ladderblock", "1", FCVAR_NONE,
    "Enable native M2 CTerrorPlayer::Touch ladder block fix.",
    true, 0.0f, true, 1.0f, OnLadderBlockCvarChanged);

ConVar g_CvVomitHitboxes(
    "anne_fixes_vomit_hitboxes", "1", FCVAR_NONE,
    "Enable native M3 Boomer vomit TestHitboxes collision fix.",
    true, 0.0f, true, 1.0f, OnVomitHitboxesCvarChanged);

ConVar g_CvReliableSound(
    "anne_fixes_reliable_sound", "1", FCVAR_NONE,
    "Enable native reliable unicast EmitSound/StopSound helpers (0 = plugins fall back to SDKTools).",
    true, 0.0f, true, 1.0f, OnReliableSoundCvarChanged);

ConVar g_CvCfgUtf8Fix(
    "anne_fixes_cfg_utf8_fix", "1", FCVAR_NONE,
    "Patch Linux engine COM_ParseLine to load bytes unsigned so UTF-8 cfg comments are not split into commands.",
    true, 0.0f, true, 1.0f, OnCfgUtf8FixCvarChanged);

ConVar g_CvPickerNullGuard(
    "anne_fixes_picker_null_guard", "1", FCVAR_NONE,
    "Guard FindPickerEntityClass/FindPickerEntity/FindEntityClassForward against NULL CBasePlayer* (prevents console jockey crash).",
    true, 0.0f, true, 1.0f, OnPickerNullGuardCvarChanged);

ConVar g_CvServerInfoSplit(
    "anne_fixes_serverinfo_split", "1", FCVAR_NONE,
    "Flush CBaseClient::SendServerInfo stringtable baselines across reliable fragments before the 228KB NET_MAX_PAYLOAD limit overflows.",
    true, 0.0f, true, 1.0f, OnServerInfoSplitCvarChanged);

ConVar g_CvChainsawDropGuard(
    "anne_fixes_chainsaw_drop_guard", "1", FCVAR_NONE,
    "Refresh CChainsaw::m_pPlayer from m_hOwner before Drop and clear it after Drop to prevent dangling player RumbleEffect crashes.",
    true, 0.0f, true, 1.0f, OnChainsawDropGuardCvarChanged);

ConVar g_CvTraceListGuard(
    "anne_fixes_tracelist_guard", "1", FCVAR_NONE,
    "Reset CGameMovement::m_pTraceListData on ProcessMovement exit and bypass stale cached entity pointers during UnblockPusher.",
    true, 0.0f, true, 1.0f, OnTraceListGuardCvarChanged);

ConVar g_CvJockeyShoveRescue(
    "anne_fixes_jockey_shove_rescue", "1", FCVAR_NONE,
    "Forward teammate shoves onto a riding Jockey (fixes z_gun_survivor_friend_push 0, airborne/off-angle teammate misses, and belt-item shoves).",
    true, 0.0f, true, 1.0f, OnJockeyShoveRescueCvarChanged);

ConVar g_CvShoveLagComp(
    "anne_fixes_shove_lagcomp", "1", FCVAR_NONE,
    "Keep lag compensation active throughout CTerrorWeapon::DoSwing() on 100-tick servers when M2 is tapped rather than held.",
    true, 0.0f, true, 1.0f, OnShoveLagCompCvarChanged);

ConVar g_CvShoveAirNoLagComp(
    "anne_fixes_shove_air_nolagcomp", "1", FCVAR_NONE,
    "Skip lag compensation rewind during CTerrorWeapon::DoSwing() for airborne/player-standing Jockeys and lunging Hunters so real-time OnTouch does not outrace shove sweeps.",
    true, 0.0f, true, 1.0f, OnShoveAirNoLagCompCvarChanged);

ConVar *const g_AllConVars[] = {
    &g_CvPassFilter,
    &g_CvRocketJump,
    &g_CvFireBullets,
    &g_CvLadderBlock,
    &g_CvVomitHitboxes,
    &g_CvReliableSound,
    &g_CvCfgUtf8Fix,
    &g_CvPickerNullGuard,
    &g_CvServerInfoSplit,
    &g_CvChainsawDropGuard,
    &g_CvTraceListGuard,
    &g_CvJockeyShoveRescue,
    &g_CvShoveLagComp,
    &g_CvShoveAirNoLagComp,
};

int CountTaggedEntities(std::uint16_t mask)
{
    int count = 0;
    for (std::uint16_t tag : g_EntTag)
    {
        if ((tag & mask) != 0)
            ++count;
    }
    return count;
}

void Command_FixesStatus(const CCommand &)
{
    IForward *chFwd = GetCHPassFilterForward();
    unsigned int chListeners = chFwd ? chFwd->GetFunctionCount() : 0;
    g_SMAPI->ConPrintf(
        "[Anne Fixes] version=%s errors=%llu tick=%d tagged(common=%d ladder=%d simpleLadder=%d rock=%d tongue=%d swarm=%d spitFilter=%d)\n",
        SMEXT_CONF_VERSION,
        static_cast<unsigned long long>(g_Stats.errors),
        gpGlobals ? gpGlobals->tickcount : -1,
        CountTaggedEntities(kEntTagCommon),
        CountTaggedEntities(kEntTagLadder),
        CountTaggedEntities(kEntTagSimpleLadder),
        CountTaggedEntities(kEntTagRock),
        CountTaggedEntities(kEntTagTongue),
        CountTaggedEntities(kEntTagInsectSwarm),
        CountTaggedEntities(kEntTagSpitFilter));

    g_SMAPI->ConPrintf(
        "[Anne Fixes] M1 passfilter cvar=%d detour=%d activeMask=0x%x chListeners=%u managedCH=%u calls=%llu chBypassed=%llu chChained=%llu hits(ladder=%llu colAdj=%llu jockey=%llu punch=%llu tongue=%llu spit=%llu)\n",
        g_PassFilterCvar ? 1 : 0,
        g_PassFilterDetour ? 1 : 0,
        g_ActivePassMask,
        chListeners,
        g_ManagedCHPluginCount,
        static_cast<unsigned long long>(g_Stats.passFilterCalls),
        static_cast<unsigned long long>(g_Stats.passFilterChBypassed),
        static_cast<unsigned long long>(g_Stats.passFilterChChained),
        static_cast<unsigned long long>(g_Stats.passFilterLadderCollision),
        static_cast<unsigned long long>(g_Stats.passFilterCollisionAdjust),
        static_cast<unsigned long long>(g_Stats.passFilterJockeyedLadder),
        static_cast<unsigned long long>(g_Stats.passFilterPunchBlock),
        static_cast<unsigned long long>(g_Stats.passFilterTongueBlock),
        static_cast<unsigned long long>(g_Stats.passFilterSpitSpread));

    g_SMAPI->ConPrintf(
        "[Anne Fixes] M2 rocketjump cvar=%d plugin=%d detour=%d calls=%llu restored=%llu\n",
        g_RocketJumpCvar ? 1 : 0,
        g_ModulePluginActive[kModuleRocketJump] ? 1 : 0,
        g_SetGroundEntityDetour ? 1 : 0,
        static_cast<unsigned long long>(g_Stats.rocketJumpCalls),
        static_cast<unsigned long long>(g_Stats.rocketJumpRestored));

    g_SMAPI->ConPrintf(
        "[Anne Fixes] M2 firebullets cvar=%d plugin=%d detours=%d/%d runCmd=%llu shootPosCalls=%llu overridden=%llu\n",
        g_FireBulletsCvar ? 1 : 0,
        g_ModulePluginActive[kModuleFireBullets] ? 1 : 0,
        g_PlayerRunCmdDetour ? 1 : 0,
        g_WeaponShootPosDetour ? 1 : 0,
        static_cast<unsigned long long>(g_Stats.fireBulletsRunCmd),
        static_cast<unsigned long long>(g_Stats.fireBulletsShootPosCalls),
        static_cast<unsigned long long>(g_Stats.fireBulletsOverridden));

    g_SMAPI->ConPrintf(
        "[Anne Fixes] M2 ladderblock cvar=%d plugin=%d detour=%d flags=%d immune=%d ladderTouch=%llu pushed=%llu\n",
        g_LadderBlockCvar ? 1 : 0,
        g_ModulePluginActive[kModuleLadderBlock] ? 1 : 0,
        g_TouchDetour ? 1 : 0,
        g_LadderBlockFlags,
        g_LadderBlockImmune,
        static_cast<unsigned long long>(g_Stats.ladderBlockTouchCalls),
        static_cast<unsigned long long>(g_Stats.ladderBlockPushed));

    g_SMAPI->ConPrintf(
        "[Anne Fixes] M3 vomit_hitboxes cvar=%d plugin=%d detours=%d/%d/%d maskCalls=%llu maskEnabled=%llu testCalls=%llu shortCircuited=%llu suppressed=%llu\n",
        g_VomitHitboxesCvar ? 1 : 0,
        g_ModulePluginActive[kModuleVomitHitboxes] ? 1 : 0,
        g_VomitSolidMaskDetour ? 1 : 0,
        g_VomitParticleSolidMaskDetour ? 1 : 0,
        g_TestHitboxesDetour ? 1 : 0,
        static_cast<unsigned long long>(g_Stats.vomitMaskCalls),
        static_cast<unsigned long long>(g_Stats.vomitMaskHitboxEnabled),
        static_cast<unsigned long long>(g_Stats.vomitTestCalls),
        static_cast<unsigned long long>(g_Stats.vomitTestShortCircuited),
        static_cast<unsigned long long>(g_Stats.vomitTestSuppressed));

    g_SMAPI->ConPrintf(
        "[Anne Fixes] Sound reliable cvar=%d iface=%d stringTable=%d emitted=%llu stopped=%llu skipped=%llu\n",
        g_ReliableSoundCvar ? 1 : 0,
        g_EngineSound ? 1 : 0,
        g_StringTables ? 1 : 0,
        static_cast<unsigned long long>(g_Stats.reliableSoundCalls),
        static_cast<unsigned long long>(g_Stats.reliableStopCalls),
        static_cast<unsigned long long>(g_Stats.reliableSoundSkipped));

    g_SMAPI->ConPrintf(
        "[Anne Fixes] Engine cfg_utf8_fix(cvar=%d verified=%d patched=%d) picker_null_guard(cvar=%d detours=%d/%d/%d blocked=%llu) serverinfo_split(cvar=%d ready=%d detours=%d/%d calls=%llu clients=%llu flushes=%llu maxMsg=%u) chainsaw_drop_guard(cvar=%d ready=%d detour=%d calls=%llu resynced=%llu) tracelist_guard(cvar=%d detours=%d/%d resets=%llu pusherGuarded=%llu)\n",
        g_CfgUtf8FixCvar ? 1 : 0,
        g_ComParseLineVerified ? 1 : 0,
        g_ComParseLinePatched ? 1 : 0,
        g_PickerNullGuardCvar ? 1 : 0,
        g_FindPickerEntityClassDetour ? 1 : 0,
        g_FindPickerEntityDetour ? 1 : 0,
        g_FindEntityClassForwardDetour ? 1 : 0,
        static_cast<unsigned long long>(g_Stats.pickerNullBlocked),
        g_ServerInfoSplitCvar ? 1 : 0,
#if !defined(_WIN32)
        (g_FnCreateFragmentsFromBuffer && g_SendServerInfoDetour && g_WriteStringTableToBufDetour) ? 1 : 0,
#else
        0,
#endif
        g_SendServerInfoDetour ? 1 : 0,
        g_WriteStringTableToBufDetour ? 1 : 0,
        static_cast<unsigned long long>(g_Stats.serverInfoSplitCalls),
        static_cast<unsigned long long>(g_Stats.serverInfoSplitClients),
        static_cast<unsigned long long>(g_Stats.serverInfoSplitFlushes),
        static_cast<unsigned int>(g_Stats.serverInfoMaxBytes),
        g_ChainsawDropGuardCvar ? 1 : 0,
#if !defined(_WIN32)
        (g_FnChainsawUpdateOwnerAndViewmodel && g_ChainsawDropDetour) ? 1 : 0,
#else
        0,
#endif
        g_ChainsawDropDetour ? 1 : 0,
        static_cast<unsigned long long>(g_Stats.chainsawDropCalls),
        static_cast<unsigned long long>(g_Stats.chainsawDropResynced),
        g_TraceListGuardCvar ? 1 : 0,
        g_ProcessMovementDetour ? 1 : 0,
        g_UnblockPusherDetour ? 1 : 0,
        static_cast<unsigned long long>(g_Stats.traceListResets),
        static_cast<unsigned long long>(g_Stats.unblockPusherGuarded));

    g_SMAPI->ConPrintf(
        "[Anne Fixes] Shove jockey_rescue(cvar=%d detours=%d/%d hitOffs=%d onHit=%llu fallback=%llu) lagcomp(cvar=%d airSkip=%d detours=%d/%d extended=%llu skippedAir=%llu)\n",
        g_JockeyShoveRescueCvar ? 1 : 0,
        g_WeaponOnHitDetour ? 1 : 0,
        g_TestSwingCollisionDetour ? 1 : 0,
        (g_WeaponHitEntitiesOffset >= 0 && g_WeaponHitCountOffset >= 0) ? 1 : 0,
        static_cast<unsigned long long>(g_Stats.jockeyRescueOnHit),
        static_cast<unsigned long long>(g_Stats.jockeyRescueSwingFallback),
        g_ShoveLagCompCvar ? 1 : 0,
        g_ShoveAirNoLagCompCvar ? 1 : 0,
        g_WeaponDoSwingDetour ? 1 : 0,
        g_WantsLagCompDetour ? 1 : 0,
        static_cast<unsigned long long>(g_Stats.shoveLagCompExtended),
        static_cast<unsigned long long>(g_Stats.shoveLagCompSkippedAir));
}

ConCommand g_FixesStatusCommand(
    "sm_anne_fixes_status",
    Command_FixesStatus,
    "Show Anne Fixes native module status and diagnostics.",
    FCVAR_NONE);

// ---------------------------------------------------------------------------
// Natives
// ---------------------------------------------------------------------------

cell_t Native_IsModuleActive(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 1)
        return context->ThrowNativeError("AnneFixes_IsModuleActive expects 1 parameter, got %d", params[0]);

    int moduleId = params[1];
    if (moduleId < 1 || moduleId >= kModuleCount)
        return context->ThrowNativeError("Invalid AnneFixesModule %d", moduleId);

    return IsModuleEffectivelyActive(moduleId) ? 1 : 0;
}

cell_t Native_SetPassFilterRule(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 2)
        return context->ThrowNativeError("AnneFixes_SetPassFilterRule expects 2 parameters, got %d", params[0]);

    std::uint32_t rule = static_cast<std::uint32_t>(params[1]);
    bool enabled = params[2] != 0;

    if (rule == 0 || (rule & ~kPassRuleValidMask) != 0)
        return context->ThrowNativeError("Invalid AnneFixesPassFilterRule mask 0x%x", rule);

    IPlugin *plugin = plsys->FindPluginByContext(context->GetContext());
    if (!plugin)
        return 0;

    for (int i = 0; i < kPassRuleCount; ++i)
    {
        if ((rule & (1u << i)) == 0)
            continue;
        if (enabled)
            g_PassRulePlugins[i] = plugin;
        else if (g_PassRulePlugins[i] == plugin)
            g_PassRulePlugins[i] = nullptr;
    }

    RecalcPassFilterPlugins();
    if (enabled && g_ActivePassMask != 0)
        EnsurePassFilterDetour();

    return (g_PassFilterCvar && g_PassFilterDetour != nullptr && g_UpdateTongueTargetDetour != nullptr) ? 1 : 0;
}

cell_t Native_SetModulePlugin(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 2)
        return context->ThrowNativeError("AnneFixes_SetModulePlugin expects 2 parameters, got %d", params[0]);

    int moduleId = params[1];
    bool enabled = params[2] != 0;
    if (moduleId < 1 || moduleId >= kModuleCount)
        return context->ThrowNativeError("Invalid AnneFixesModule %d", moduleId);

    IPlugin *plugin = plsys->FindPluginByContext(context->GetContext());
    if (!plugin)
        return 0;

    if (enabled)
        g_ModulePlugins[moduleId] = plugin;
    else if (g_ModulePlugins[moduleId] == plugin)
        g_ModulePlugins[moduleId] = nullptr;

    RecalcModulePlugins();
    return IsModuleEffectivelyActive(moduleId) ? 1 : 0;
}

cell_t Native_SetCollisionAdjustConfig(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 3)
        return context->ThrowNativeError("AnneFixes_SetCollisionAdjustConfig expects 3 parameters, got %d", params[0]);

    g_ColAdjRockCommon = params[1] != 0;
    g_ColAdjSmokerCommon = params[2] != 0;
    g_ColAdjRockIncap = params[3] != 0;
    return 0;
}

cell_t Native_SetClientPulled(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 2)
        return context->ThrowNativeError("AnneFixes_SetClientPulled expects 2 parameters, got %d", params[0]);

    int client = params[1];
    if (client >= 1 && client <= kMaxClients)
        g_ClientPulled[client] = params[2] != 0;
    return 0;
}

cell_t Native_ResetPulled(IPluginContext *, const cell_t *)
{
    g_ClientPulled.fill(false);
    return 0;
}

cell_t Native_SetTongueBlockConfig(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 2)
        return context->ThrowNativeError("AnneFixes_SetTongueBlockConfig expects 2 parameters, got %d", params[0]);

    g_TongueTipFlag = params[1];
    g_TongueFlyFlag = params[2];
    if (g_TongueTipFlag <= 0)
        g_UpdateTongueTargetDepth = 0;
    return 0;
}

cell_t Native_ClearSpitFilterClasses(IPluginContext *, const cell_t *)
{
    g_SpitFilterClasses.clear();
    RefreshSpitFilterTags();
    return 0;
}

cell_t Native_AddSpitFilterClass(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 1)
        return context->ThrowNativeError("AnneFixes_AddSpitFilterClass expects 1 parameter, got %d", params[0]);

    char *classname = nullptr;
    if (context->LocalToString(params[1], &classname) != SP_ERROR_NONE || !classname || !classname[0])
        return 0;

    for (const std::string &existing : g_SpitFilterClasses)
    {
        if (existing == classname)
            return 0;
    }

    g_SpitFilterClasses.emplace_back(classname);
    RefreshSpitFilterTags();
    return 0;
}

cell_t Native_SetSpitDetonateEntity(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 1)
        return context->ThrowNativeError("AnneFixes_SetSpitDetonateEntity expects 1 parameter, got %d", params[0]);

    g_SpitDetonateEnt = params[1];
    return 0;
}

cell_t Native_SetLadderBlockConfig(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 2)
        return context->ThrowNativeError("AnneFixes_SetLadderBlockConfig expects 2 parameters, got %d", params[0]);

    g_LadderBlockFlags = params[1];
    g_LadderBlockImmune = params[2];
    return 0;
}

cell_t Native_SetClientCharging(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 2)
        return context->ThrowNativeError("AnneFixes_SetClientCharging expects 2 parameters, got %d", params[0]);

    int client = params[1];
    if (client >= 1 && client <= kMaxClients)
        g_ClientInCharge[client] = params[2] != 0;
    return 0;
}

class ReliableSingleClientFilter final : public IRecipientFilter
{
public:
    explicit ReliableSingleClientFilter(int client) : m_Client(client) {}
    ~ReliableSingleClientFilter() override = default;

    bool IsReliable() const override { return true; }
    bool IsInitMessage() const override { return false; }
    int GetRecipientCount() const override { return 1; }
    int GetRecipientIndex(int slot) const override { return (slot == 0) ? m_Client : -1; }

private:
    int m_Client;
};

constexpr int kSoundFromPlayer = -2;
constexpr int kSoundFromLocalPlayer = -1;
constexpr int kSoundFromWorld = 0;
constexpr int kSoundFlagsEncodeMask = (1 << SND_FLAG_BITS_ENCODE) - 1;

// Matches L4D2 engine soundchars.h (including CHAR_DIRSTEREO '(' and CHAR_SUBTITLED '$').
bool IsL4D2SoundChar(char c)
{
    switch (c)
    {
    case '*':
    case '?':
    case '!':
    case '#':
    case '>':
    case '<':
    case '^':
    case '@':
    case ')':
    case '(':
    case '}':
    case '$':
        return true;
    default:
        return false;
    }
}

bool TestL4D2SoundChar(const char *pch, char target)
{
    while (pch && IsL4D2SoundChar(*pch))
    {
        if (*pch == target)
            return true;
        ++pch;
    }
    return false;
}

const char *SkipL4D2SoundChars(const char *pch)
{
    while (pch && IsL4D2SoundChar(*pch))
        ++pch;
    return pch;
}

bool IsSoundPrecachedStrict(const char *sample)
{
    if (!sample || !sample[0])
        return false;

    // Sentence names (!... optionally preceded by sound chars) are resolved via
    // VOX_LookupString rather than soundprecache, and must have a non-empty name.
    if (TestL4D2SoundChar(sample, '!'))
        return SkipL4D2SoundChars(sample)[0] != '\0';

    // Always resolve soundprecache live from INetworkStringTableContainer so we never
    // hold a dangling table pointer across LevelShutdown / RemoveAllTables.
    INetworkStringTable *soundPrecache = g_StringTables ? g_StringTables->FindTable("soundprecache") : nullptr;
    if (!soundPrecache)
        return false;

    int idx = soundPrecache->FindStringIndex(sample);
    return idx != INVALID_STRING_INDEX && idx > 0 && idx < soundPrecache->GetNumStrings();
}

void EmitSoundDirect(
    IRecipientFilter &filter,
    int entIndex,
    int channel,
    const char *sample,
    float volume,
    soundlevel_t level,
    int flags,
    int pitch,
    float soundTime,
    int speakerEntity)
{
    // Use SH_CALL to invoke CEngineSoundServer::EmitSound directly, bypassing SDKTools'
    // SoundHooks::OnEmitSound so Plugin_Changed cannot replace our reliable filter with
    // an unreliable CellRecipientFilter and sound-hook callers cannot recurse infinitely.
    SH_CALL(
        g_EngineSound,
        static_cast<void (IEngineSound::*)(
            IRecipientFilter &,
            int,
            int,
            const char *,
            float,
            soundlevel_t,
            int,
            int,
            const Vector *,
            const Vector *,
            CUtlVector<Vector> *,
            bool,
            float,
            int)>(&IEngineSound::EmitSound))(
        filter,
        entIndex,
        channel,
        sample,
        volume,
        level,
        flags,
        pitch,
        nullptr,
        nullptr,
        nullptr,
        true,
        soundTime,
        speakerEntity);
}

int ResolveSoundEntityIndex(int rawEntity, int client)
{
    int entIndex = -1;
    if (rawEntity == kSoundFromPlayer || rawEntity == kSoundFromLocalPlayer)
    {
        entIndex = client;
    }
    else if (rawEntity == kSoundFromWorld)
    {
        entIndex = 0;
    }
    else
    {
        int idx = gamehelpers->ReferenceToIndex(rawEntity);
        if (idx < 0 || idx >= kMaxEdicts || (gpGlobals && idx >= gpGlobals->maxEntities))
            return -1;
        if (!gamehelpers->ReferenceToEntity(rawEntity))
            return -1;
        entIndex = idx;
    }

    if (entIndex < 0 || entIndex >= kMaxEdicts || (gpGlobals && entIndex >= gpGlobals->maxEntities))
        return -1;

    edict_t *edict = gamehelpers->EdictOfIndex(entIndex);
    if (!edict || edict->IsFree())
        return -1;

    return entIndex;
}

cell_t Native_EmitSoundToClientReliable(IPluginContext *context, const cell_t *params)
{
    if (params[0] < 2 || params[0] > 10)
        return context->ThrowNativeError("AnneFixes_EmitSoundToClientReliable expects 2..10 parameters, got %d", params[0]);

    if (!g_ReliableSoundCvar || !g_EngineSound)
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    int client = params[1];
    IGamePlayer *player = nullptr;
    if (!IsClientInGameFast(client, &player) || !player)
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    char *sample = nullptr;
    if (context->LocalToString(params[2], &sample) != SP_ERROR_NONE || !sample || !sample[0])
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    if (!IsSoundPrecachedStrict(sample))
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    int rawEntity = (params[0] >= 3) ? params[3] : kSoundFromPlayer;
    int channel = (params[0] >= 4) ? params[4] : CHAN_STATIC;
    int level = (params[0] >= 5) ? params[5] : SNDLVL_NORM;
    int flags = (params[0] >= 6) ? params[6] : SND_NOFLAGS;
    float volume = (params[0] >= 7) ? sp_ctof(params[7]) : VOL_NORM;
    int pitch = (params[0] >= 8) ? params[8] : PITCH_NORM;
    int speakerEntity = (params[0] >= 9) ? params[9] : -1;
    float soundTime = (params[0] >= 10) ? sp_ctof(params[10]) : 0.0f;

    int entIndex = ResolveSoundEntityIndex(rawEntity, client);
    if (entIndex < 0)
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    // SoundInfo_t encodes nChannel as a 3-bit unsigned value (0..7).
    if (channel < 0 || channel > 7)
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    if (level < MIN_SNDLVL_VALUE || level > MAX_SNDLVL_VALUE)
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    // SoundInfo_t encodes nFlags as SND_FLAG_BITS_ENCODE (9 bits, 0..511).
    if (flags < 0 || (flags & ~kSoundFlagsEncodeMask) != 0)
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    if (!std::isfinite(volume) || volume < 0.0f || volume > 1.0f)
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    if (!std::isfinite(soundTime))
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    // SoundInfo_t::WriteDelta checks (nFlags != SND_STOP) strictly, and SV_StartSound
    // ORs SND_DELAY whenever soundTime != 0.0f. Reject SND_STOP combined with other
    // flags or a non-zero soundTime so stop packets always stay well-formed.
    const bool isStop = (flags & SND_STOP) != 0;
    if (isStop && (flags != SND_STOP || soundTime != 0.0f))
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    if (pitch < (isStop ? 0 : 1) || pitch > 255)
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    if (speakerEntity != -1)
    {
        if (speakerEntity == kSoundFromPlayer)
        {
            ++g_Stats.reliableSoundSkipped;
            return 0;
        }
        int resolvedSpeaker = ResolveSoundEntityIndex(speakerEntity, client);
        if (resolvedSpeaker < 0)
        {
            ++g_Stats.reliableSoundSkipped;
            return 0;
        }
        speakerEntity = resolvedSpeaker;
    }

    ReliableSingleClientFilter filter(client);
    EmitSoundDirect(
        filter,
        entIndex,
        channel,
        sample,
        volume,
        static_cast<soundlevel_t>(level),
        flags,
        pitch,
        soundTime,
        speakerEntity);

    ++g_Stats.reliableSoundCalls;
    return 1;
}

cell_t Native_StopSoundToClient(IPluginContext *context, const cell_t *params)
{
    if (params[0] != 4)
        return context->ThrowNativeError("AnneFixes_StopSoundToClient expects 4 parameters, got %d", params[0]);

    if (!g_ReliableSoundCvar || !g_EngineSound)
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    int client = params[1];
    IGamePlayer *player = nullptr;
    if (!IsClientInGameFast(client, &player) || !player)
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    int entIndex = ResolveSoundEntityIndex(params[2], client);
    int channel = params[3];
    if (entIndex < 0 || channel < 0 || channel > 7)
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    char *sample = nullptr;
    if (context->LocalToString(params[4], &sample) != SP_ERROR_NONE || !sample || !sample[0])
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    if (!IsSoundPrecachedStrict(sample))
    {
        ++g_Stats.reliableSoundSkipped;
        return 0;
    }

    ReliableSingleClientFilter filter(client);
    EmitSoundDirect(
        filter,
        entIndex,
        channel,
        sample,
        0.0f,
        SNDLVL_NONE,
        SND_STOP,
        PITCH_NORM,
        0.0f,
        -1);

    ++g_Stats.reliableStopCalls;
    return 1;
}

sp_nativeinfo_t g_Natives[] = {
    {"AnneFixes_IsModuleActive",         Native_IsModuleActive},
    {"AnneFixes_SetPassFilterRule",      Native_SetPassFilterRule},
    {"AnneFixes_SetModulePlugin",        Native_SetModulePlugin},
    {"AnneFixes_SetCollisionAdjustConfig", Native_SetCollisionAdjustConfig},
    {"AnneFixes_SetClientPulled",        Native_SetClientPulled},
    {"AnneFixes_ResetPulled",            Native_ResetPulled},
    {"AnneFixes_SetTongueBlockConfig",   Native_SetTongueBlockConfig},
    {"AnneFixes_ClearSpitFilterClasses", Native_ClearSpitFilterClasses},
    {"AnneFixes_AddSpitFilterClass",     Native_AddSpitFilterClass},
    {"AnneFixes_SetSpitDetonateEntity",  Native_SetSpitDetonateEntity},
    {"AnneFixes_SetLadderBlockConfig",   Native_SetLadderBlockConfig},
    {"AnneFixes_SetClientCharging",      Native_SetClientCharging},
    {"AnneFixes_EmitSoundToClientReliable", Native_EmitSoundToClientReliable},
    {"AnneFixes_StopSoundToClient",      Native_StopSoundToClient},
    {nullptr, nullptr},
};

bool ResolveSendProps(char *error, size_t maxlength)
{
    sm_sendprop_info_t info;

    if (!gamehelpers->FindSendPropInfo("CBaseEntity", "m_hOwnerEntity", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CBaseEntity::m_hOwnerEntity");
        return false;
    }
    g_OwnerEntityOffset = static_cast<int>(info.actual_offset);

    if (!gamehelpers->FindSendPropInfo("CBaseEntity", "m_iTeamNum", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CBaseEntity::m_iTeamNum");
        return false;
    }
    g_BaseEntityTeamOffset = static_cast<int>(info.actual_offset);

    if (!gamehelpers->FindSendPropInfo("CBaseEntity", "m_vecOrigin", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CBaseEntity::m_vecOrigin");
        return false;
    }
    g_OriginOffset = static_cast<int>(info.actual_offset);

    if (gamehelpers->FindSendPropInfo("CBaseEntity", "movetype", &info))
        g_MoveTypeOffset = static_cast<int>(info.actual_offset);

    if (!gamehelpers->FindSendPropInfo("CBasePlayer", "m_lifeState", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CBasePlayer::m_lifeState");
        return false;
    }
    g_LifeStateOffset = static_cast<int>(info.actual_offset);

    if (!gamehelpers->FindSendPropInfo("CBasePlayer", "m_hGroundEntity", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CBasePlayer::m_hGroundEntity");
        return false;
    }
    g_GroundEntityOffset = static_cast<int>(info.actual_offset);

    if (gamehelpers->FindSendPropInfo("CBasePlayer", "m_vecBaseVelocity", &info))
        g_BaseVelocityOffset = static_cast<int>(info.actual_offset);

    if (!gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_iTeamNum", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CTerrorPlayer::m_iTeamNum");
        return false;
    }
    g_PlayerTeamOffset = static_cast<int>(info.actual_offset);

    if (!gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_zombieClass", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CTerrorPlayer::m_zombieClass");
        return false;
    }
    g_ZombieClassOffset = static_cast<int>(info.actual_offset);

    if (!gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_isIncapacitated", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CTerrorPlayer::m_isIncapacitated");
        return false;
    }
    g_IncapOffset = static_cast<int>(info.actual_offset);
    g_IncapSize = PropByteSize(info.prop);

    if (!gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_isHangingFromLedge", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CTerrorPlayer::m_isHangingFromLedge");
        return false;
    }
    g_HangingOffset = static_cast<int>(info.actual_offset);
    g_HangingSize = PropByteSize(info.prop);

    if (gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_isAttemptingToPounce", &info))
    {
        g_AttemptingToPounceOffset = static_cast<int>(info.actual_offset);
        g_AttemptingToPounceSize = PropByteSize(info.prop);
    }

    if (!gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_hActiveWeapon", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CTerrorPlayer::m_hActiveWeapon");
        return false;
    }
    g_ActiveWeaponOffset = static_cast<int>(info.actual_offset);

    if (!gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_jockeyAttacker", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CTerrorPlayer::m_jockeyAttacker");
        return false;
    }
    g_JockeyAttackerOffset = static_cast<int>(info.actual_offset);

    if (!gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_pounceAttacker", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CTerrorPlayer::m_pounceAttacker");
        return false;
    }
    g_PounceAttackerOffset = static_cast<int>(info.actual_offset);

    if (!gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_pummelAttacker", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CTerrorPlayer::m_pummelAttacker");
        return false;
    }
    g_PummelAttackerOffset = static_cast<int>(info.actual_offset);

    // Resolve CTerrorPlayer::m_itTimer element 1 (CountdownTimer::m_timestamp)
    if (!gamehelpers->FindSendPropInfo("CTerrorPlayer", "m_itTimer", &info) || !info.prop)
    {
        std::snprintf(error, maxlength, "Missing SendProp CTerrorPlayer::m_itTimer");
        return false;
    }
    if (SendTable *table = info.prop->GetDataTable(); table && table->GetNumProps() > 1)
    {
        SendProp *tsProp = table->GetProp(1);
        g_ItTimerTimestampOffset = static_cast<int>(info.actual_offset) + (tsProp ? tsProp->GetOffset() : 8);
    }
    else
    {
        g_ItTimerTimestampOffset = static_cast<int>(info.actual_offset) + 8;
    }

    if (!gamehelpers->FindSendPropInfo("CTongue", "m_owner", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CTongue::m_owner");
        return false;
    }
    g_TongueOwnerOffset = static_cast<int>(info.actual_offset);

    if (!gamehelpers->FindSendPropInfo("CTankClaw", "m_swingTimer", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CTankClaw::m_swingTimer");
        return false;
    }
    g_TankSwingTimestampOffset = static_cast<int>(info.actual_offset) + 8;

    if (!gamehelpers->FindSendPropInfo("CTankClaw", "m_lowAttackDurationTimer", &info))
    {
        std::snprintf(error, maxlength, "Missing SendProp CTankClaw::m_lowAttackDurationTimer");
        return false;
    }
    g_TankSwingPosOffset = static_cast<int>(info.actual_offset) + 32;

    if (gamehelpers->FindSendPropInfo("CBaseCombatWeapon", "m_hOwner", &info))
        g_WeaponOwnerOffset = static_cast<int>(info.actual_offset);

    g_WeaponHitEntitiesOffset = -1;
    g_WeaponHitCountOffset = -1;
    sm_sendprop_info_t swingTimerInfo;
    sm_sendprop_info_t upgradedAmmoInfo;
    if (gamehelpers->FindSendPropInfo("CTerrorWeapon", "m_swingTimer", &swingTimerInfo) &&
        gamehelpers->FindSendPropInfo("CTerrorWeapon", "m_nUpgradedPrimaryAmmoLoaded", &upgradedAmmoInfo))
    {
        const int swingTimerOffs = static_cast<int>(swingTimerInfo.actual_offset);
        const int upgradedAmmoOffs = static_cast<int>(upgradedAmmoInfo.actual_offset);
        if (upgradedAmmoOffs - swingTimerOffs == kWeaponSwingToUpgradedAmmoDelta)
        {
            g_WeaponHitEntitiesOffset = swingTimerOffs + kWeaponHitEntitiesFromSwingTimer;
            g_WeaponHitCountOffset = upgradedAmmoOffs - kWeaponHitCountBeforeUpgradedAmmo;
        }
        else
        {
            ++g_Stats.errors;
            smutils->LogError(
                myself,
                "Unexpected CTerrorWeapon layout (m_swingTimer=%d, m_nUpgradedPrimaryAmmoLoaded=%d); TestSwingCollision fallback disabled",
                swingTimerOffs,
                upgradedAmmoOffs);
        }
    }
    else
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "Missing CTerrorWeapon m_swingTimer/m_nUpgradedPrimaryAmmoLoaded; TestSwingCollision fallback disabled");
    }

    return true;
}

bool CreateStartupDetours(char *error, size_t maxlength)
{
    if (!g_GameConfig->GetMemSig("PassServerEntityFilter", &g_PassFilterAddr) || !g_PassFilterAddr)
    {
        std::snprintf(error, maxlength, "Failed to resolve PassServerEntityFilter signature");
        return false;
    }

    g_UpdateTongueTargetDetour = DETOUR_CREATE_MEMBER(Anne_UpdateTongueTarget, "CTongue::UpdateTongueTarget");
    g_SetGroundEntityDetour = DETOUR_CREATE_MEMBER(Anne_SetGroundEntity, "CGameMovement::SetGroundEntity");
    if (!g_UpdateTongueTargetDetour || !g_SetGroundEntityDetour)
    {
        std::snprintf(error, maxlength, "Failed to create mandatory UpdateTongueTarget/SetGroundEntity detours");
        return false;
    }
    g_UpdateTongueTargetDetour->EnableDetour();
    g_SetGroundEntityDetour->EnableDetour();

    // Linux has direct mangled symbols for all 6 virtual detours; Windows resolves them
    // lazily via verified vtable offsets when the first player/vomit entity spawns.
    void *addr = nullptr;
    if (g_GameConfig->GetMemSig("CTerrorPlayer::PlayerRunCommand", &addr) && addr)
    {
        g_PlayerRunCmdDetour = DETOUR_CREATE_MEMBER(Anne_PlayerRunCommand, addr);
        if (g_PlayerRunCmdDetour)
            g_PlayerRunCmdDetour->EnableDetour();
    }
    addr = nullptr;
    if (g_GameConfig->GetMemSig("CTerrorPlayer::Weapon_ShootPosition", &addr) && addr)
    {
        g_WeaponShootPosDetour = DETOUR_CREATE_MEMBER(Anne_Weapon_ShootPosition, addr);
        if (g_WeaponShootPosDetour)
            g_WeaponShootPosDetour->EnableDetour();
    }
    addr = nullptr;
    if (g_GameConfig->GetMemSig("CTerrorPlayer::Touch", &addr) && addr)
    {
        g_TouchDetour = DETOUR_CREATE_MEMBER(Anne_CTerrorPlayer_Touch, addr);
        if (g_TouchDetour)
            g_TouchDetour->EnableDetour();
    }
    addr = nullptr;
    if (g_GameConfig->GetMemSig("CTerrorPlayer::TestHitboxes", &addr) && addr)
    {
        g_TestHitboxesDetour = DETOUR_CREATE_MEMBER(Anne_TestHitboxes, addr);
        if (g_TestHitboxesDetour)
            g_TestHitboxesDetour->EnableDetour();
    }
    addr = nullptr;
    if (g_GameConfig->GetMemSig("CVomit::PhysicsSolidMaskForEntity", &addr) && addr)
    {
        g_VomitSolidMaskAddr = addr;
        g_VomitSolidMaskDetour = DETOUR_CREATE_MEMBER(Anne_Vomit_PhysicsSolidMask, addr);
        if (g_VomitSolidMaskDetour)
            g_VomitSolidMaskDetour->EnableDetour();
    }
    addr = nullptr;
    if (g_GameConfig->GetMemSig("CVomitParticle::PhysicsSolidMaskForEntity", &addr) && addr && addr != g_VomitSolidMaskAddr)
    {
        g_VomitParticleSolidMaskDetour = DETOUR_CREATE_MEMBER(Anne_VomitParticle_PhysicsSolidMask, addr);
        if (g_VomitParticleSolidMaskDetour)
            g_VomitParticleSolidMaskDetour->EnableDetour();
    }

#if !defined(_WIN32)
    if (!g_PlayerRunCmdDetour || !g_WeaponShootPosDetour || !g_TouchDetour ||
        !g_TestHitboxesDetour || !g_VomitSolidMaskDetour || !g_VomitParticleSolidMaskDetour)
    {
        std::snprintf(error, maxlength, "Failed to create one or more Linux M2/M3 detours");
        return false;
    }
#endif

    // Engine/server crash guards (Linux symbols; optional/non-fatal if binary layout changes).
    addr = nullptr;
    if (g_GameConfig->GetMemSig("FindPickerEntityClass", &addr) && addr)
    {
        g_FindPickerEntityClassDetour = DETOUR_CREATE_STATIC(Anne_FindPickerEntityClass, addr);
        if (g_FindPickerEntityClassDetour)
            g_FindPickerEntityClassDetour->EnableDetour();
        else
            ++g_Stats.errors;
    }
    addr = nullptr;
    if (g_GameConfig->GetMemSig("FindPickerEntity", &addr) && addr)
    {
        g_FindPickerEntityDetour = DETOUR_CREATE_STATIC(Anne_FindPickerEntity, addr);
        if (g_FindPickerEntityDetour)
            g_FindPickerEntityDetour->EnableDetour();
        else
            ++g_Stats.errors;
    }
    addr = nullptr;
    if (g_GameConfig->GetMemSig("FindEntityClassForward", &addr) && addr)
    {
        g_FindEntityClassForwardDetour = DETOUR_CREATE_STATIC(Anne_FindEntityClassForward, addr);
        if (g_FindEntityClassForwardDetour)
            g_FindEntityClassForwardDetour->EnableDetour();
        else
            ++g_Stats.errors;
    }

    // Engine shove fixes: teammate->Jockey rescue forwarding and 100-tick DoSwing lagcomp.
    addr = nullptr;
    if (g_GameConfig->GetMemSig("CTerrorWeapon::OnHit", &addr) && addr)
    {
        g_WeaponOnHitDetour = DETOUR_CREATE_MEMBER(Anne_Weapon_OnHit, addr);
        if (g_WeaponOnHitDetour)
            g_WeaponOnHitDetour->EnableDetour();
        else
            ++g_Stats.errors;
    }
    else
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "Failed to resolve CTerrorWeapon::OnHit signature; jockey shove OnHit rescue disabled");
    }

    addr = nullptr;
    if (g_GameConfig->GetMemSig("CTerrorWeapon::TestSwingCollision", &addr) && addr)
    {
        g_TestSwingCollisionDetour = DETOUR_CREATE_MEMBER(Anne_TestSwingCollision, addr);
        if (g_TestSwingCollisionDetour)
            g_TestSwingCollisionDetour->EnableDetour();
        else
            ++g_Stats.errors;
    }
    else
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "Failed to resolve CTerrorWeapon::TestSwingCollision signature; jockey shove swing fallback disabled");
    }

    addr = nullptr;
    if (g_GameConfig->GetMemSig("CTerrorWeapon::DoSwing", &addr) && addr)
    {
        g_WeaponDoSwingDetour = DETOUR_CREATE_MEMBER(Anne_Weapon_DoSwing, addr);
        if (g_WeaponDoSwingDetour)
            g_WeaponDoSwingDetour->EnableDetour();
        else
            ++g_Stats.errors;
    }
    else
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "Failed to resolve CTerrorWeapon::DoSwing signature; shove lagcomp fix disabled");
    }

    addr = nullptr;
    if (g_GameConfig->GetMemSig("CTerrorPlayer::WantsLagCompensationOnEntity", &addr) && addr)
    {
        g_WantsLagCompDetour = DETOUR_CREATE_MEMBER(Anne_WantsLagCompensationOnEntity, addr);
        if (g_WantsLagCompDetour)
            g_WantsLagCompDetour->EnableDetour();
        else
            ++g_Stats.errors;
    }
#if !defined(_WIN32)
    else
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "Failed to resolve CTerrorPlayer::WantsLagCompensationOnEntity signature; shove lagcomp fix disabled");
    }
#endif

    InitComParseLinePatch();

#if !defined(_WIN32)
    // Engine fix: split SendServerInfo stringtable baselines across reliable fragment blocks.
    void *sendServerInfoAddr = nullptr;
    void *writeStringTableAddr = nullptr;
    void *createFragmentsAddr = nullptr;
    if (g_GameConfig->GetMemSig("CBaseClient::SendServerInfo", &sendServerInfoAddr) && sendServerInfoAddr &&
        g_GameConfig->GetMemSig("SVC_CreateStringTable::WriteToBuffer", &writeStringTableAddr) && writeStringTableAddr &&
        g_GameConfig->GetMemSig("CNetChan::CreateFragmentsFromBuffer", &createFragmentsAddr) && createFragmentsAddr)
    {
        g_FnCreateFragmentsFromBuffer = reinterpret_cast<FnCreateFragmentsFromBuffer>(createFragmentsAddr);
        g_SendServerInfoDetour = DETOUR_CREATE_MEMBER(Anne_CBaseClient_SendServerInfo, sendServerInfoAddr);
        g_WriteStringTableToBufDetour = DETOUR_CREATE_MEMBER(Anne_SVC_CreateStringTable_WriteToBuffer, writeStringTableAddr);
        if (g_SendServerInfoDetour && g_WriteStringTableToBufDetour)
        {
            g_SendServerInfoDetour->EnableDetour();
            g_WriteStringTableToBufDetour->EnableDetour();
        }
        else
        {
            DestroyDetour(g_WriteStringTableToBufDetour);
            DestroyDetour(g_SendServerInfoDetour);
            g_FnCreateFragmentsFromBuffer = nullptr;
            ++g_Stats.errors;
            smutils->LogError(myself, "Failed to create SendServerInfo baseline split detours; fix disabled");
        }
    }
    else
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "Failed to resolve SendServerInfo/CreateStringTable/CreateFragmentsFromBuffer signatures; baseline split disabled");
    }

    // Engine fix: sync/clear CChainsaw::m_pPlayer around CChainsaw::Drop to eliminate UAF RumbleEffect crashes.
    void *chainsawDropAddr = nullptr;
    void *chainsawUpdateOwnerAddr = nullptr;
    if (g_GameConfig->GetMemSig("CChainsaw::Drop", &chainsawDropAddr) && chainsawDropAddr &&
        g_GameConfig->GetMemSig("CChainsaw::UpdateOwnerAndViewmodel", &chainsawUpdateOwnerAddr) && chainsawUpdateOwnerAddr)
    {
        g_FnChainsawUpdateOwnerAndViewmodel = reinterpret_cast<FnChainsawUpdateOwnerAndViewmodel>(chainsawUpdateOwnerAddr);
        g_ChainsawDropDetour = DETOUR_CREATE_MEMBER(Anne_CChainsaw_Drop, chainsawDropAddr);
        if (g_ChainsawDropDetour)
        {
            g_ChainsawDropDetour->EnableDetour();
        }
        else
        {
            g_FnChainsawUpdateOwnerAndViewmodel = nullptr;
            ++g_Stats.errors;
            smutils->LogError(myself, "Failed to create CChainsaw::Drop detour; chainsaw drop guard disabled");
        }
    }
    else
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "Failed to resolve CChainsaw::Drop/UpdateOwnerAndViewmodel signatures; chainsaw drop guard disabled");
    }

    // Engine fix: clear CGameMovement::m_pTraceListData on ProcessMovement exit and guard UnblockPusher.
    void *processMovementAddr = nullptr;
    void *unblockPusherAddr = nullptr;
    if (g_GameConfig->GetMemSig("CGameMovement::ProcessMovement", &processMovementAddr) && processMovementAddr &&
        g_GameConfig->GetMemSig("CTerrorGameMovement::UnblockPusher", &unblockPusherAddr) && unblockPusherAddr)
    {
        g_ProcessMovementDetour = DETOUR_CREATE_MEMBER(Anne_CGameMovement_ProcessMovement, processMovementAddr);
        g_UnblockPusherDetour = DETOUR_CREATE_MEMBER(Anne_CTerrorGameMovement_UnblockPusher, unblockPusherAddr);
        if (g_ProcessMovementDetour && g_UnblockPusherDetour)
        {
            g_ProcessMovementDetour->EnableDetour();
            g_UnblockPusherDetour->EnableDetour();
        }
        else
        {
            DestroyDetour(g_UnblockPusherDetour);
            DestroyDetour(g_ProcessMovementDetour);
            ++g_Stats.errors;
            smutils->LogError(myself, "Failed to create CGameMovement::ProcessMovement / UnblockPusher detours; tracelist guard disabled");
        }
    }
    else
    {
        ++g_Stats.errors;
        smutils->LogError(myself, "Failed to resolve CGameMovement::ProcessMovement / UnblockPusher signatures; tracelist guard disabled");
    }
#endif

    return true;
}
} // namespace

AnneFixesExtension g_AnneFixes;
CGlobalVars *gpGlobals = nullptr;
SMEXT_LINK(&g_AnneFixes);

bool AnneFixesExtension::SDK_OnMetamodLoad(ISmmAPI *ismm, char *error, size_t maxlen, bool)
{
    gpGlobals = ismm->GetCGlobals();
    if (!gpGlobals)
    {
        std::snprintf(error, maxlen, "Could not obtain CGlobalVars");
        return false;
    }

    ICvar *icvar = nullptr;
    GET_V_IFACE_CURRENT(GetEngineFactory, icvar, ICvar, CVAR_INTERFACE_VERSION);
    GET_V_IFACE_CURRENT(GetEngineFactory, g_EngineSound, IEngineSound, IENGINESOUND_SERVER_INTERFACE_VERSION);
    GET_V_IFACE_CURRENT(GetEngineFactory, g_StringTables, INetworkStringTableContainer, INTERFACENAME_NETWORKSTRINGTABLESERVER);
    GET_V_IFACE_CURRENT(GetEngineFactory, g_StaticPropMgr, IStaticPropMgrServer, INTERFACEVERSION_STATICPROPMGR_SERVER);
    GET_V_IFACE_ANY(GetServerFactory, g_ServerClients, IServerGameClients, INTERFACEVERSION_SERVERGAMECLIENTS);
    GET_V_IFACE_ANY(GetServerFactory, g_ServerGameDLL, IServerGameDLL, INTERFACEVERSION_SERVERGAMEDLL);
    g_pCVar = icvar;

    SH_ADD_HOOK(IServerGameDLL, LevelShutdown, g_ServerGameDLL, SH_MEMBER(this, &AnneFixesExtension::Hook_LevelShutdown), false);
    g_LevelShutdownHooked = true;
    return true;
}

bool AnneFixesExtension::SDK_OnMetamodUnload(char *, size_t)
{
    if (g_LevelShutdownHooked && g_ServerGameDLL)
    {
        SH_REMOVE_HOOK(IServerGameDLL, LevelShutdown, g_ServerGameDLL, SH_MEMBER(this, &AnneFixesExtension::Hook_LevelShutdown), false);
        g_LevelShutdownHooked = false;
    }
    return true;
}

bool AnneFixesExtension::SDK_OnLoad(char *error, size_t maxlength, bool late)
{
    g_Unloading = false;

    if (late)
    {
        std::snprintf(error, maxlength, "Anne Fixes must be loaded during server startup; restart the server after installing it");
        return false;
    }

    if (std::strcmp(g_pSM->GetGameFolderName(), "left4dead2") != 0)
    {
        std::snprintf(error, maxlength, "Anne Fixes only supports Left 4 Dead 2");
        return false;
    }

    char configError[256] = "";
    if (!gameconfs->LoadGameConfigFile("anne_fixes.games", &g_GameConfig, configError, sizeof(configError)))
    {
        std::snprintf(error, maxlength, "Could not load anne_fixes.games: %s", configError);
        return false;
    }

    if (!g_GameConfig->GetOffset("CBaseEntity::Teleport", &g_TeleportVtableIndex))
    {
        std::snprintf(error, maxlength, "Missing offset CBaseEntity::Teleport in anne_fixes.games");
        SDK_OnUnload();
        return false;
    }
    g_GameConfig->GetOffset("CTerrorPlayer::PlayerRunCommand", &g_PlayerRunCmdVtableIndex);
    g_GameConfig->GetOffset("CTerrorPlayer::Weapon_ShootPosition", &g_WeaponShootPosVtableIndex);
    g_GameConfig->GetOffset("CTerrorPlayer::Touch", &g_TouchVtableIndex);
    g_GameConfig->GetOffset("CTerrorPlayer::TestHitboxes", &g_TestHitboxesVtableIndex);
    g_GameConfig->GetOffset("CBaseEntity::PhysicsSolidMaskForEntity", &g_PhysicsSolidMaskVtableIndex);
    g_GameConfig->GetOffset("CTerrorWeapon::OnHit", &g_WeaponOnHitVtableIndex);
    g_GameConfig->GetOffset("CTerrorWeapon::DoSwing", &g_WeaponDoSwingVtableIndex);
    g_GameConfig->GetOffset("CTerrorPlayer::WantsLagCompensationOnEntity", &g_WantsLagCompVtableIndex);

    if (!ResolveSendProps(error, maxlength))
    {
        SDK_OnUnload();
        return false;
    }

    CDetourManager::Init(g_pSM->GetScriptingEngine(), g_GameConfig);
    if (!CreateStartupDetours(error, maxlength))
    {
        SDK_OnUnload();
        return false;
    }

    g_ModuleStateForward = forwards->CreateForward(
        "AnneFixes_OnModuleStateChanged", ET_Ignore, 2, nullptr, Param_Cell, Param_Cell);
    g_UnloadingForward = forwards->CreateForward(
        "AnneFixes_OnUnloading", ET_Ignore, 0, nullptr);
    if (!g_ModuleStateForward || !g_UnloadingForward)
    {
        std::snprintf(error, maxlength, "Could not create Anne Fixes forwards");
        SDK_OnUnload();
        return false;
    }

    playerhelpers->AddClientListener(this);
    g_ClientListenerAdded = true;

    plsys->AddPluginsListener(this);
    g_PluginsListenerAdded = true;

    sharesys->AddDependency(myself, "sdkhooks.ext", true, true);
    // Optional (not required, not autoloaded) dependency on collisionhook: lets SourceMod unload
    // anne_fixes before collisionhook so our outer PassServerEntityFilter detour is restored LIFO.
    sharesys->AddDependency(myself, "collisionhook.ext", false, false);
    sharesys->AddNatives(myself, g_Natives);
    sharesys->RegisterLibrary(myself, "anne_fixes");

    g_RegisteredConVarCount = 0;
    for (ConVar *cv : g_AllConVars)
    {
        if (!g_SMAPI->RegisterConCommandBase(g_PLAPI, cv))
        {
            std::snprintf(error, maxlength, "Could not register ConVar %s", cv->GetName());
            SDK_OnUnload();
            return false;
        }
        ++g_RegisteredConVarCount;
    }
    g_ReliableSoundCvar = g_CvReliableSound.GetInt() != 0;
    g_CfgUtf8FixCvar = g_CvCfgUtf8Fix.GetInt() != 0;
    g_PickerNullGuardCvar = g_CvPickerNullGuard.GetInt() != 0;
    g_ServerInfoSplitCvar = g_CvServerInfoSplit.GetInt() != 0;
    g_ChainsawDropGuardCvar = g_CvChainsawDropGuard.GetInt() != 0;
    g_TraceListGuardCvar = g_CvTraceListGuard.GetInt() != 0;
    g_JockeyShoveRescueCvar = g_CvJockeyShoveRescue.GetInt() != 0;
    g_ShoveLagCompCvar = g_CvShoveLagComp.GetInt() != 0;
    g_ShoveAirNoLagCompCvar = g_CvShoveAirNoLagComp.GetInt() != 0;
    SetComParseLinePatched(g_CfgUtf8FixCvar);

    if (!g_SMAPI->RegisterConCommandBase(g_PLAPI, &g_FixesStatusCommand))
    {
        std::snprintf(error, maxlength, "Could not register sm_anne_fixes_status");
        SDK_OnUnload();
        return false;
    }
    g_StatusCommandRegistered = true;

    return true;
}

void AnneFixesExtension::SDK_OnAllLoaded()
{
    SM_GET_LATE_IFACE(SDKHOOKS, g_SDKHooks);
    if (g_SDKHooks && !g_EntityListenerAdded)
    {
        g_SDKHooks->AddEntityListener(this);
        g_EntityListenerAdded = true;
    }

    SeedExistingEntities();
}

void AnneFixesExtension::NotifyInterfaceDrop(SMInterface *pInterface)
{
    if (pInterface == g_SDKHooks)
    {
        g_SDKHooks = nullptr;
        g_EntityListenerAdded = false;
    }
}

void AnneFixesExtension::SDK_OnUnload()
{
    g_Unloading = true;

    // SP fallback detours can wrap our startup detours. Remove the outer hooks
    // first. SourceMod notifies OnLibraryRemoved after this unload callback.
    if (g_UnloadingForward)
    {
        g_UnloadingForward->Execute(nullptr);
        forwards->ReleaseForward(g_UnloadingForward);
        g_UnloadingForward = nullptr;
    }

    if (g_StatusCommandRegistered)
    {
        g_SMAPI->UnregisterConCommandBase(g_PLAPI, &g_FixesStatusCommand);
        g_StatusCommandRegistered = false;
    }
    while (g_RegisteredConVarCount > 0)
    {
        --g_RegisteredConVarCount;
        g_SMAPI->UnregisterConCommandBase(g_PLAPI, g_AllConVars[g_RegisteredConVarCount]);
    }

    if (g_LevelShutdownHooked && g_ServerGameDLL)
    {
        SH_REMOVE_HOOK(IServerGameDLL, LevelShutdown, g_ServerGameDLL, SH_MEMBER(this, &AnneFixesExtension::Hook_LevelShutdown), false);
        g_LevelShutdownHooked = false;
    }

    if (g_EntityListenerAdded && g_SDKHooks)
    {
        g_SDKHooks->RemoveEntityListener(this);
        g_EntityListenerAdded = false;
    }
    if (g_ClientListenerAdded)
    {
        playerhelpers->RemoveClientListener(this);
        g_ClientListenerAdded = false;
    }
    if (g_PluginsListenerAdded)
    {
        plsys->RemovePluginsListener(this);
        g_PluginsListenerAdded = false;
    }

    // Destroy PassServerEntityFilter detour first so LIFO restores collisionhook's E9 cleanly.
    DestroyDetour(g_PassFilterDetour);
    DestroyDetour(g_WantsLagCompDetour);
    DestroyDetour(g_WeaponDoSwingDetour);
    DestroyDetour(g_TestSwingCollisionDetour);
    DestroyDetour(g_WeaponOnHitDetour);
    DestroyDetour(g_FindEntityClassForwardDetour);
    DestroyDetour(g_FindPickerEntityDetour);
    DestroyDetour(g_FindPickerEntityClassDetour);
    DestroyDetour(g_UnblockPusherDetour);
    DestroyDetour(g_ProcessMovementDetour);
    DestroyDetour(g_ChainsawDropDetour);
    DestroyDetour(g_WriteStringTableToBufDetour);
    DestroyDetour(g_SendServerInfoDetour);
#if !defined(_WIN32)
    g_FnChainsawUpdateOwnerAndViewmodel = nullptr;
    g_FnCreateFragmentsFromBuffer = nullptr;
    g_ServerInfoSplitCtx = {};
    g_ServerInfoLayoutWarned = false;
#endif
    DestroyDetour(g_VomitParticleSolidMaskDetour);
    DestroyDetour(g_VomitSolidMaskDetour);
    DestroyDetour(g_TestHitboxesDetour);
    DestroyDetour(g_TouchDetour);
    DestroyDetour(g_WeaponShootPosDetour);
    DestroyDetour(g_PlayerRunCmdDetour);
    DestroyDetour(g_SetGroundEntityDetour);
    DestroyDetour(g_UpdateTongueTargetDetour);
    ShutdownComParseLinePatch();
    g_VomitSolidMaskAddr = nullptr;
    g_PassFilterAddr = nullptr;

    if (g_ModuleStateForward)
    {
        forwards->ReleaseForward(g_ModuleStateForward);
        g_ModuleStateForward = nullptr;
    }
    if (g_GameConfig)
    {
        gameconfs->CloseGameConfigFile(g_GameConfig);
        g_GameConfig = nullptr;
    }

    g_PassRulePlugins.fill(nullptr);
    g_ModulePlugins.fill(nullptr);
    g_ModulePluginActive.fill(false);
    g_ActivePassMask = 0;
    g_ManagedCHPluginCount = 0;
    g_EntTag.fill(kEntTagNone);
    g_ClientPulled.fill(false);
    g_HasOldShootPos.fill(false);
    g_ClientInCharge.fill(false);
    g_SpitFilterClasses.clear();
    g_SpitDetonateEnt = -1;
    g_UpdateTongueTargetDepth = 0;
    g_VomitDownCheckTick = -1;
    g_VomitAnyDown = false;
    g_InJockeyShoveRedirect = false;
    g_DoSwingPlayer = nullptr;
}

void AnneFixesExtension::Hook_LevelShutdown()
{
    g_EntTag.fill(kEntTagNone);
    g_ClientPulled.fill(false);
    g_HasOldShootPos.fill(false);
    g_ClientInCharge.fill(false);
    g_SpitDetonateEnt = -1;
    g_UpdateTongueTargetDepth = 0;
    g_VomitDownCheckTick = -1;
    g_VomitAnyDown = false;
    g_InJockeyShoveRedirect = false;
    g_DoSwingPlayer = nullptr;
}

void AnneFixesExtension::OnEntityCreated(CBaseEntity *pEntity, const char *classname)
{
    if (!pEntity || !classname)
        return;

    int idx = EntityToIndex(pEntity);
    if (idx >= 0 && idx <= kMaxEdicts)
    {
        int maxClients = gpGlobals ? gpGlobals->maxClients : 0;
        if (idx > maxClients)
            g_EntTag[idx] = ComputeEntityTag(classname);
    }

    if (classname[0] == 'a' && std::strcmp(classname, "ability_vomit") == 0)
        EnsureVomitVirtualDetours(pEntity, false);
    else if (classname[0] == 'v' && std::strcmp(classname, "vomit_particle") == 0)
        EnsureVomitVirtualDetours(pEntity, true);
    else if (!g_WeaponDoSwingDetour && g_WeaponDoSwingVtableIndex >= 0 &&
             classname[0] == 'w' && std::strcmp(classname, "weapon_pistol") == 0)
    {
        void **vtable = *reinterpret_cast<void ***>(pEntity);
        if (vtable && vtable[g_WeaponDoSwingVtableIndex])
        {
            g_WeaponDoSwingDetour = DETOUR_CREATE_MEMBER(Anne_Weapon_DoSwing, vtable[g_WeaponDoSwingVtableIndex]);
            if (g_WeaponDoSwingDetour)
                g_WeaponDoSwingDetour->EnableDetour();
        }
    }
}

void AnneFixesExtension::OnEntityDestroyed(CBaseEntity *pEntity)
{
    if (!pEntity)
        return;

    int idx = EntityToIndex(pEntity);
    if (idx < 0)
    {
        cell_t ref = gamehelpers->EntityToBCompatRef(pEntity);
        idx = gamehelpers->ReferenceToIndex(ref);
    }

    if (idx > 0 && idx <= kMaxEdicts)
        g_EntTag[idx] = kEntTagNone;

    if (idx == g_SpitDetonateEnt)
        g_SpitDetonateEnt = -1;

    if (pEntity == g_DoSwingPlayer)
        g_DoSwingPlayer = nullptr;
}

void AnneFixesExtension::OnClientPutInServer(int client)
{
    if (client >= 1 && client <= kMaxClients)
    {
        g_HasOldShootPos[client] = false;
        g_ClientInCharge[client] = false;
        g_ClientPulled[client] = false;
    }

    CBaseEntity *ent = gamehelpers->ReferenceToEntity(client);
    if (ent)
        EnsurePlayerVirtualDetours(ent);
}

void AnneFixesExtension::OnClientDisconnected(int client)
{
    if (client >= 1 && client <= kMaxClients)
    {
        g_HasOldShootPos[client] = false;
        g_ClientInCharge[client] = false;
        g_ClientPulled[client] = false;
    }
}

void AnneFixesExtension::OnPluginLoaded(IPlugin *)
{
}

void AnneFixesExtension::OnPluginUnloaded(IPlugin *plugin)
{
    bool passChanged = false;
    for (int i = 0; i < kPassRuleCount; ++i)
    {
        if (g_PassRulePlugins[i] == plugin)
        {
            g_PassRulePlugins[i] = nullptr;
            passChanged = true;
            if ((1u << i) == kRuleTongueBlock)
                g_UpdateTongueTargetDepth = 0;
            if ((1u << i) == kRuleSpitSpread)
                g_SpitDetonateEnt = -1;
        }
    }
    if (passChanged)
        RecalcPassFilterPlugins();

    bool modChanged = false;
    for (int m = 1; m < kModuleCount; ++m)
    {
        if (g_ModulePlugins[m] == plugin)
        {
            g_ModulePlugins[m] = nullptr;
            modChanged = true;
        }
    }
    if (modChanged)
        RecalcModulePlugins();
}

void AnneFixesExtension::OnPluginPauseChange(IPlugin *plugin, bool)
{
    bool passMatch = false;
    for (IPlugin *p : g_PassRulePlugins)
    {
        if (p == plugin)
        {
            passMatch = true;
            break;
        }
    }
    if (passMatch)
        RecalcPassFilterPlugins();

    bool modMatch = false;
    for (IPlugin *p : g_ModulePlugins)
    {
        if (p == plugin)
        {
            modMatch = true;
            break;
        }
    }
    if (modMatch)
        RecalcModulePlugins();
}
