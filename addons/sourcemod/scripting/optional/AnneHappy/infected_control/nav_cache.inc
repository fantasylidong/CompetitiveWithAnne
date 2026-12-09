#if defined _infected_control_nav_cache_included
    #endinput
#endif
#define _infected_control_nav_cache_included

// NavArea 缓存与 NavID 索引。
stock void EnsureNavAreasCache()
{
    if (g_AllNavAreasCache == null)
    {
        g_AllNavAreasCache = new ArrayList();
        L4D_GetAllNavAreas(g_AllNavAreasCache);
        g_NavAreasCacheCount = g_AllNavAreasCache.Length;
        Debug_Print("[NAV CACHE] Initialized: %d areas", g_NavAreasCacheCount);
    }
}

stock void ClearNavAreasCache()
{
    if (g_AllNavAreasCache != null)
    {
        delete g_AllNavAreasCache;
        g_AllNavAreasCache = null;
        g_NavAreasCacheCount = 0;
        Debug_Print("[NAV CACHE] Cleared");
    }
    if (g_AreaNavIds != null)
    {
        delete g_AreaNavIds;
        g_AreaNavIds = null;
    }
    if (g_NavCooldownUntil != null)
    {
        delete g_NavCooldownUntil;
        g_NavCooldownUntil = null;
    }
    if (g_NavIdHashTable != null)
    {
        delete g_NavIdHashTable;
        g_NavIdHashTable = null;
    }
    g_NavIdHashMask = -1;
}

stock void RebuildNavAreasCache()
{
    ClearNavAreasCache();
    EnsureNavAreasCache();
}

static int NavCache_HashInt(int key)
{
    int h = key;
    h = ((h >>> 16) ^ h) * 0x45d9f3b;
    h = ((h >>> 16) ^ h) * 0x45d9f3b;
    h = (h >>> 16) ^ h;
    return h;
}

void BuildNavIdIndexMap()
{
    if (g_NavIdHashTable != null)
    {
        delete g_NavIdHashTable;
        g_NavIdHashTable = null;
    }
    g_NavIdHashMask = -1;
    if (g_AreaNavIds != null)
        delete g_AreaNavIds;
    g_AreaNavIds = new ArrayList();

    EnsureNavAreasCache();

    // 开放定址整数哈希表（负载因子 <= 0.5）：热路径 O(1) 查表，零 IntToString/StringMap 开销。
    int minCap = (g_NavAreasCacheCount > 0) ? (g_NavAreasCacheCount * 2) : 16;
    int cap = 16;
    while (cap < minCap && cap < 0x40000000)
        cap <<= 1;

    g_NavIdHashTable = new ArrayList(2);
    int emptySlot[2] = { -1, -1 };
    for (int s = 0; s < cap; s++)
        g_NavIdHashTable.PushArray(emptySlot);
    g_NavIdHashMask = cap - 1;

    int entry[2];
    for (int i = 0; i < g_NavAreasCacheCount; i++)
    {
        Address area = g_AllNavAreasCache.Get(i);
        int navid = L4D_GetNavAreaID(area);
        g_AreaNavIds.Push(navid);
        if (navid < 0)
            continue;

        int slot = NavCache_HashInt(navid) & g_NavIdHashMask;
        for (int probe = 0; probe < cap; probe++)
        {
            g_NavIdHashTable.GetArray(slot, entry);
            if (entry[0] == -1 || entry[0] == navid)
            {
                entry[0] = navid;
                entry[1] = i;
                g_NavIdHashTable.SetArray(slot, entry);
                break;
            }
            slot = (slot + 1) & g_NavIdHashMask;
        }
    }
}

int GetAreaIndexByNavID_Int(int navid)
{
    if (navid < 0)
        return -1;

    if (g_NavIdHashTable == null)
        BuildNavIdIndexMap();

    if (g_NavIdHashTable == null || g_NavIdHashMask < 0)
        return -1;

    int cap = g_NavIdHashMask + 1;
    int slot = NavCache_HashInt(navid) & g_NavIdHashMask;
    int entry[2];
    for (int probe = 0; probe < cap; probe++)
    {
        g_NavIdHashTable.GetArray(slot, entry);
        if (entry[0] == navid)
            return entry[1];
        if (entry[0] == -1)
            return -1;
        slot = (slot + 1) & g_NavIdHashMask;
    }
    return -1;
}

// 采样 NavArea 的几何中心近似和高度范围。
void SampleAreaCenterAndZ(Address areaAddr, float &cx, float &cy, float &zAvg, float &zMin, float &zMax, int samples = 3)
{
    cx = 0.0;
    cy = 0.0;
    zAvg = 0.0;
    zMin = 1.0e9;
    zMax = -1.0e9;

    if (areaAddr == Address_Null || samples <= 0)
    {
        zMin = 0.0;
        zMax = 0.0;
        zAvg = 0.0;
        return;
    }

    NavArea area = view_as<NavArea>(areaAddr);
    float pos[3];

    for (int i = 0; i < samples; i++)
    {
        area.GetRandomPoint(pos);
        cx += pos[0];
        cy += pos[1];
        zAvg += pos[2];
        if (pos[2] < zMin) zMin = pos[2];
        if (pos[2] > zMax) zMax = pos[2];
    }

    float inv = 1.0 / float(samples);
    cx *= inv;
    cy *= inv;
    zAvg *= inv;
}
