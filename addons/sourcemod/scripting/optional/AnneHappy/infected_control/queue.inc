#if defined _infected_control_queue_included
    #endinput
#endif
#define _infected_control_queue_included

// 队列的唯一写入口。保留 gST.*QueueSize 字段作为兼容缓存，但每次操作后立即同步。
void Queue_SyncSizes()
{
    gST.spawnQueueSize = (gQ.spawn != null) ? gQ.spawn.Length : 0;
    gST.teleportQueueSize = (gQ.teleport != null) ? gQ.teleport.Length : 0;
    gST.teleportReuseQueueSize = (gQ.teleportReuse != null) ? gQ.teleportReuse.Length : 0;
}

int SpawnQueue_Length()
{
    return (gQ.spawn != null) ? gQ.spawn.Length : 0;
}

int SpawnQueue_Copy(int[] classes, int maxlen)
{
    if (maxlen <= 0 || gQ.spawn == null)
        return 0;

    int count = gQ.spawn.Length;
    if (count > maxlen)
        count = maxlen;

    for (int i = 0; i < count; i++)
        classes[i] = gQ.spawn.Get(i);

    return count;
}

bool SpawnQueue_Peek(int &zc)
{
    if (gQ.spawn == null || gQ.spawn.Length <= 0)
    {
        zc = 0;
        Queue_SyncSizes();
        return false;
    }

    zc = gQ.spawn.Get(0);
    Queue_SyncSizes();
    return true;
}

void SpawnQueue_Push(int zc)
{
    if (gQ.spawn == null)
        gQ.spawn = new ArrayList();

    gQ.spawn.Push(zc);
    Queue_SyncSizes();
}

bool SpawnQueue_DropHead(int &zc)
{
    if (!SpawnQueue_Peek(zc))
        return false;

    gQ.spawn.Erase(0);
    Queue_SyncSizes();
    return true;
}

bool SpawnQueue_RotateHead(int &zc)
{
    if (!SpawnQueue_DropHead(zc))
        return false;

    gQ.spawn.Push(zc);
    Queue_SyncSizes();
    return true;
}

void SpawnQueue_TrimToLength(int limit)
{
    if (gQ.spawn == null)
    {
        Queue_SyncSizes();
        return;
    }

    if (limit < 0)
        limit = 0;
    while (gQ.spawn.Length > limit)
        gQ.spawn.Erase(gQ.spawn.Length - 1);
    Queue_SyncSizes();
}

int TeleportQueue_Length()
{
    return (gQ.teleport != null) ? gQ.teleport.Length : 0;
}

bool TeleportQueue_Peek(int &zc)
{
    if (gQ.teleport == null || gQ.teleport.Length <= 0)
    {
        zc = 0;
        Queue_SyncSizes();
        return false;
    }

    zc = gQ.teleport.Get(0);
    Queue_SyncSizes();
    return true;
}

void TeleportQueue_Push(int zc)
{
    if (gQ.teleport == null)
        gQ.teleport = new ArrayList();

    gQ.teleport.Push(zc);
    Queue_SyncSizes();
}

bool TeleportQueue_DropHead(int &zc)
{
    if (!TeleportQueue_Peek(zc))
        return false;

    gQ.teleport.Erase(0);
    Queue_SyncSizes();
    return true;
}

int TeleportReuseQueue_Length()
{
    return (gQ.teleportReuse != null) ? gQ.teleportReuse.Length : 0;
}

bool TeleportReuseQueue_Peek(TeleportReuseEntry entry)
{
    if (gQ.teleportReuse == null || gQ.teleportReuse.Length <= 0)
    {
        entry.userid = 0;
        entry.zc = 0;
        entry.queuedAt = 0.0;
        Queue_SyncSizes();
        return false;
    }

    gQ.teleportReuse.GetArray(0, entry);
    Queue_SyncSizes();
    return true;
}

void TeleportReuseQueue_Push(int userid, int zc, float queuedAt)
{
    if (gQ.teleportReuse == null)
        gQ.teleportReuse = new ArrayList(sizeof(TeleportReuseEntry));

    TeleportReuseEntry entry;
    entry.userid = userid;
    entry.zc = zc;
    entry.queuedAt = queuedAt;
    gQ.teleportReuse.PushArray(entry);
    Queue_SyncSizes();
}

bool TeleportReuseQueue_DropHead(TeleportReuseEntry entry)
{
    if (!TeleportReuseQueue_Peek(entry))
        return false;

    gQ.teleportReuse.Erase(0);
    Queue_SyncSizes();
    return true;
}

bool TeleportReuseQueue_RotateHead(TeleportReuseEntry entry)
{
    if (!TeleportReuseQueue_DropHead(entry))
        return false;

    gQ.teleportReuse.PushArray(entry);
    Queue_SyncSizes();
    return true;
}

bool TeleportReuseQueue_HasClient(int client)
{
    if (client <= 0 || client > MaxClients || gQ.teleportReuse == null)
        return false;

    TeleportReuseEntry entry;
    int len = gQ.teleportReuse.Length;
    for (int i = 0; i < len; i++)
    {
        gQ.teleportReuse.GetArray(i, entry);
        if (GetClientOfUserId(entry.userid) == client)
            return true;
    }
    return false;
}

bool TeleportQueue_HasClass(int zc)
{
    return gQ.teleport != null && gQ.teleport.FindValue(zc) != -1;
}

bool TeleportReuseQueue_HasClass(int zc)
{
    if (gQ.teleportReuse == null)
        return false;

    TeleportReuseEntry entry;
    int len = gQ.teleportReuse.Length;
    for (int i = 0; i < len; i++)
    {
        gQ.teleportReuse.GetArray(i, entry);
        if (entry.zc == zc)
            return true;
    }
    return false;
}

bool TeleportReuseQueue_RemoveClient(int client)
{
    if (client <= 0 || client > MaxClients || gQ.teleportReuse == null)
        return false;

    bool removed = false;
    TeleportReuseEntry entry;
    for (int i = gQ.teleportReuse.Length - 1; i >= 0; i--)
    {
        gQ.teleportReuse.GetArray(i, entry);
        int resolved = GetClientOfUserId(entry.userid);
        if (resolved == client || resolved <= 0)
        {
            gQ.teleportReuse.Erase(i);
            if (resolved == client)
                removed = true;
        }
    }
    Queue_SyncSizes();
    return removed;
}

void TeleportReuseQueue_Clear()
{
    if (gQ.teleportReuse != null)
        gQ.teleportReuse.Clear();
    Queue_SyncSizes();
}
