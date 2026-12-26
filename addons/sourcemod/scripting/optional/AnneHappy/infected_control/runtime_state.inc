#if defined _infected_control_runtime_state_included
    #endinput
#endif
#define _infected_control_runtime_state_included

enum struct TeleportReuseEntry
{
    int userid;
    int zc;
    float queuedAt;
}

enum struct Queues
{
    ArrayList spawn;          // of int SIClass
    ArrayList teleport;       // of int SIClass
    ArrayList teleportReuse;  // of TeleportReuseEntry

    void Create()
    {
        this.spawn         = new ArrayList();
        this.teleport      = new ArrayList();
        this.teleportReuse = new ArrayList(sizeof(TeleportReuseEntry));
    }

    void Clear()
    {
        this.spawn.Clear();
        this.teleport.Clear();
        if (this.teleportReuse != null)
            this.teleportReuse.Clear();
    }
}

enum struct State
{
    Handle hCheck;
    Handle hSpawn;
    Handle hTeleport;

    bool   bLate;
    bool   bPickRushMan;
    bool   bShouldCheck;
    bool   bPausedSpawnTimer;
    bool   waveEngaged;
    bool   breachWavePending;
    bool   breachWaveActive;
    bool   lureActive;

    int    totalSI;
    int    siQueueCount;
    int    lurePlannedCount;
    int    lurePendingSpawns;
    int    lureSpawnedCount;
    int    lureReleasedSpawnedCount;
    int    siAlive[SI_COUNT];
    int    siCap[SI_COUNT];
    int    siSpawnedThisWave[SI_COUNT];
    int    teleportQueueSize;
    int    teleportReuseQueueSize;
    int    spawnQueueSize;
    int    waveIndex;
    int    lastSpawnSecs;
    int    rushManIndex;
    int    targetSurvivor;
    int    breachTarget;
    int    normalFallbackCycles[SI_COUNT];
    int    teleportFallbackCycles[SI_COUNT];

    int    survCount;
    int    survIdx[MAX_SURVIVOR_SLOTS];

    float  lastWaveStartTime;
    float  lureStartTime;
    float  unpauseDelay;
    float  lastWaveAvgFlow;
    float  spitterSpitTime[MAXPLAYERS+1];
    float  teleInvisibleSeconds[MAXPLAYERS+1];
    float  teleLastSampleTime[MAXPLAYERS+1];
    bool   teleReuseQueued[MAXPLAYERS+1];
    float  teleReuseQueuedAt[MAXPLAYERS+1];
    float  teleReusePathInvalidateUntil[MAXPLAYERS+1];
    bool   lureInfected[MAXPLAYERS+1];
    int    lureInfectedUserId[MAXPLAYERS+1];
    float  firstPressureSpawnTime;

    float  nextFrameThink;
    float  nextQueueMaintain;
    float  nextMaxZombieCheck;

    void Reset()
    {
        StopTrackedTimer(this.hTeleport);
        StopTrackedTimer(this.hCheck);
        StopTrackedTimer(this.hSpawn);

        this.bPickRushMan = false;
        this.bShouldCheck = false;
        this.bPausedSpawnTimer = false;
        this.waveEngaged  = false;
        this.breachWavePending = false;
        this.breachWaveActive = false;
        this.lureActive   = false;
        this.bLate        = false;

        this.siQueueCount = 0;
        this.lurePlannedCount = 0;
        this.lurePendingSpawns = 0;
        this.lureSpawnedCount = 0;
        this.lureReleasedSpawnedCount = 0;
        this.lastWaveStartTime = 0.0;
        this.lureStartTime     = 0.0;
        this.unpauseDelay      = 0.0;
        this.lastWaveAvgFlow   = 0.0;
        this.totalSI           = 0;
        this.spawnQueueSize    = 0;
        this.teleportQueueSize = 0;
        this.teleportReuseQueueSize = 0;
        this.waveIndex         = 0;
        this.rushManIndex      = -1;
        this.targetSurvivor    = -1;
        this.breachTarget      = -1;
        this.nextFrameThink    = 0.0;
        this.nextQueueMaintain = 0.0;
        this.nextMaxZombieCheck = 0.0;
        this.firstPressureSpawnTime = 0.0;

        for (int i = 0; i <= MAXPLAYERS; i++)
        {
            this.spitterSpitTime[i] = 0.0;
            this.teleInvisibleSeconds[i] = 0.0;
            this.teleLastSampleTime[i] = 0.0;
            this.teleReuseQueued[i] = false;
            this.teleReuseQueuedAt[i] = 0.0;
            this.teleReusePathInvalidateUntil[i] = 0.0;
            this.lureInfected[i] = false;
            this.lureInfectedUserId[i] = 0;
        }
        for (int i = 0; i < SI_COUNT; i++)
        {
            this.siAlive[i] = 0;
            this.siSpawnedThisWave[i] = 0;
            this.normalFallbackCycles[i] = 0;
            this.teleportFallbackCycles[i] = 0;
        }
        for (int i = 0; i <= MAXPLAYERS; i++) g_LastSpawnTime[i] = 0.0;
    }
}
