#if defined _anne_survivor_pref_included
	#endinput
#endif
#define _anne_survivor_pref_included

#define ANNE_PREF_CHAR_COUNT 8
#define ANNE_PREF_CSV_LEN 32

static const char g_sAnnePrefNames[ANNE_PREF_CHAR_COUNT][] =
{
	"Nick",
	"Rochelle",
	"Coach",
	"Ellis",
	"Bill",
	"Zoey",
	"Francis",
	"Louis"
};

stock bool AnnePref_RpgReady()
{
	return LibraryExists("rpg")
		&& GetFeatureStatus(FeatureType_Native, "L4D_RPG_GetSurvivorPref") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "L4D_RPG_SetSurvivorPref") == FeatureStatus_Available;
}

stock bool AnnePref_IsRealAdmin(int client)
{
	if (client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return false;

	AdminId adm = GetUserAdmin(client);
	// 仅拥有 c (ADMFLAG_KICK / ServerGuest) 不算管理员。
	return adm != INVALID_ADMIN_ID && (GetAdminFlags(adm, Access_Effective) & ~ADMFLAG_KICK) != 0;
}

stock bool AnnePref_CanUsePref(int client)
{
	return AnnePref_IsRealAdmin(client) && CheckCommandAccess(client, "sm_cpref", ADMFLAG_GENERIC);
}

stock int AnnePref_GetAdminImmunity(int client)
{
	if (!AnnePref_IsRealAdmin(client))
		return -1;

	AdminId adm = GetUserAdmin(client);
	return adm != INVALID_ADMIN_ID ? adm.ImmunityLevel : 0;
}

/**
 * 判定管理员是否可以顶替占用目标角色的真人玩家：
 * - 非管理员（含仅 c 的 ServerGuest）：允许顶替
 * - 双方都是管理员：仅当发起方免疫等级严格高于对方且 CanTarget 通过时允许顶替；同级先来先到
 */
stock bool AnnePref_CanDisplaceHuman(int adminClient, int occupantHuman)
{
	if (adminClient == occupantHuman || occupantHuman < 1 || occupantHuman > MaxClients || !IsClientInGame(occupantHuman))
		return false;
	if (!AnnePref_CanUsePref(adminClient))
		return false;
	if (IsFakeClient(occupantHuman))
		return true;

	if (!AnnePref_IsRealAdmin(occupantHuman))
		return true;

	AdminId adminId = GetUserAdmin(adminClient);
	AdminId otherId = GetUserAdmin(occupantHuman);
	return adminId != INVALID_ADMIN_ID
		&& otherId != INVALID_ADMIN_ID
		&& adminId.ImmunityLevel > otherId.ImmunityLevel
		&& adminId.CanTarget(otherId);
}

stock int AnnePref_ParseList(const char[] csv, int prefs[ANNE_PREF_CHAR_COUNT])
{
	int count = 0;
	bool seen[ANNE_PREF_CHAR_COUNT];
	int len = strlen(csv);
	int pos = 0;

	while (pos < len && count < ANNE_PREF_CHAR_COUNT)
	{
		while (pos < len && (csv[pos] == ',' || csv[pos] == ' ' || csv[pos] == '\t'))
			pos++;
		if (pos >= len)
			break;

		int start = pos;
		while (pos < len && csv[pos] != ',' && csv[pos] != ' ' && csv[pos] != '\t')
			pos++;

		if (pos - start == 1 && csv[start] >= '0' && csv[start] <= '7')
		{
			int idx = csv[start] - '0';
			if (!seen[idx])
			{
				seen[idx] = true;
				prefs[count++] = idx;
			}
		}
	}

	return count;
}

stock void AnnePref_BuildList(const int prefs[ANNE_PREF_CHAR_COUNT], int count, char[] buffer, int maxlen)
{
	buffer[0] = '\0';
	bool seen[ANNE_PREF_CHAR_COUNT];
	int written = 0;

	for (int i = 0; i < count && i < ANNE_PREF_CHAR_COUNT; i++)
	{
		int idx = prefs[i];
		if (idx < 0 || idx >= ANNE_PREF_CHAR_COUNT || seen[idx])
			continue;
		seen[idx] = true;

		if (written > 0)
			Format(buffer, maxlen, "%s,%d", buffer, idx);
		else
			Format(buffer, maxlen, "%d", idx);
		written++;
	}
}

stock int AnnePref_ListIndexOf(const int prefs[ANNE_PREF_CHAR_COUNT], int count, int charIdx)
{
	for (int i = 0; i < count && i < ANNE_PREF_CHAR_COUNT; i++)
	{
		if (prefs[i] == charIdx)
			return i;
	}
	return -1;
}

stock bool AnnePref_ListAppend(int prefs[ANNE_PREF_CHAR_COUNT], int &count, int charIdx)
{
	if (charIdx < 0 || charIdx >= ANNE_PREF_CHAR_COUNT || count >= ANNE_PREF_CHAR_COUNT)
		return false;
	if (AnnePref_ListIndexOf(prefs, count, charIdx) != -1)
		return false;

	prefs[count++] = charIdx;
	return true;
}

stock bool AnnePref_ListRemoveAt(int prefs[ANNE_PREF_CHAR_COUNT], int &count, int pos)
{
	if (pos < 0 || pos >= count)
		return false;

	for (int i = pos; i < count - 1; i++)
		prefs[i] = prefs[i + 1];
	count--;
	return true;
}

stock bool AnnePref_ListMoveUp(int prefs[ANNE_PREF_CHAR_COUNT], int count, int pos)
{
	if (pos <= 0 || pos >= count)
		return false;

	int tmp = prefs[pos - 1];
	prefs[pos - 1] = prefs[pos];
	prefs[pos] = tmp;
	return true;
}

stock bool AnnePref_ListMoveToFront(int prefs[ANNE_PREF_CHAR_COUNT], int count, int pos)
{
	if (pos <= 0 || pos >= count)
		return false;

	int val = prefs[pos];
	for (int i = pos; i > 0; i--)
		prefs[i] = prefs[i - 1];
	prefs[0] = val;
	return true;
}

stock int AnnePref_FindCharByToken(const char[] rawToken)
{
	char token[32];
	strcopy(token, sizeof(token), rawToken);
	TrimString(token);
	if (token[0] == '\0')
		return -1;

	if (token[1] == '\0' && token[0] >= '0' && token[0] <= '7')
		return token[0] - '0';

	if (StrEqual(token, "nick", false) || StrEqual(token, "ni", false) || StrEqual(token, "gambler", false))
		return 0;
	if (StrEqual(token, "rochelle", false) || StrEqual(token, "ro", false) || StrEqual(token, "producer", false))
		return 1;
	if (StrEqual(token, "coach", false) || StrEqual(token, "co", false))
		return 2;
	if (StrEqual(token, "ellis", false) || StrEqual(token, "el", false) || StrEqual(token, "mechanic", false))
		return 3;
	if (StrEqual(token, "bill", false) || StrEqual(token, "bi", false) || StrEqual(token, "namvet", false))
		return 4;
	if (StrEqual(token, "zoey", false) || StrEqual(token, "zo", false) || StrEqual(token, "teenangst", false))
		return 5;
	if (StrEqual(token, "francis", false) || StrEqual(token, "fr", false) || StrEqual(token, "biker", false))
		return 6;
	if (StrEqual(token, "louis", false) || StrEqual(token, "lo", false) || StrEqual(token, "manager", false))
		return 7;

	return -1;
}

stock void AnnePref_FormatSummary(const int prefs[ANNE_PREF_CHAR_COUNT], int count, char[] buffer, int maxlen)
{
	buffer[0] = '\0';
	for (int i = 0; i < count && i < ANNE_PREF_CHAR_COUNT; i++)
	{
		int idx = prefs[i];
		if (idx < 0 || idx >= ANNE_PREF_CHAR_COUNT)
			continue;

		if (buffer[0] != '\0')
			Format(buffer, maxlen, "%s > %s", buffer, g_sAnnePrefNames[idx]);
		else
			strcopy(buffer, maxlen, g_sAnnePrefNames[idx]);
	}
}

stock bool AnnePref_ReadClient(int client, int prefs[ANNE_PREF_CHAR_COUNT], int &count, int &forceSwap)
{
	count = 0;
	forceSwap = 1;
	if (!AnnePref_RpgReady())
		return false;

	char csv[ANNE_PREF_CSV_LEN];
	if (!L4D_RPG_GetSurvivorPref(client, csv, sizeof(csv), forceSwap))
		return false;

	count = AnnePref_ParseList(csv, prefs);
	forceSwap = forceSwap != 0 ? 1 : 0;
	return true;
}

stock bool AnnePref_SaveClient(int client, const int prefs[ANNE_PREF_CHAR_COUNT], int count, int forceSwap)
{
	if (!AnnePref_RpgReady())
		return false;

	char csv[ANNE_PREF_CSV_LEN];
	AnnePref_BuildList(prefs, count, csv, sizeof(csv));
	return L4D_RPG_SetSurvivorPref(client, csv, forceSwap != 0 ? 1 : 0);
}

/**
 * 免疫等级高者优先，同级按连接时间从长到短，时间相同按加入时分配的 userid 排序。
 */
stock int AnnePref_CollectAdminsByImmunity(int outClients[MAXPLAYERS + 1])
{
	int count = 0;
	int immunities[MAXPLAYERS + 1];

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!AnnePref_CanUsePref(i))
			continue;

		outClients[count] = i;
		immunities[count] = AnnePref_GetAdminImmunity(i);
		count++;
	}

	for (int i = 1; i < count; i++)
	{
		int c = outClients[i];
		int imm = immunities[i];
		float connected = GetClientTime(c);
		int j = i - 1;
		while (j >= 0 && immunities[j] <= imm)
		{
			if (immunities[j] == imm)
			{
				float other = GetClientTime(outClients[j]);
				if (other > connected || (other == connected && GetClientUserId(outClients[j]) < GetClientUserId(c)))
					break;
			}
			outClients[j + 1] = outClients[j];
			immunities[j + 1] = immunities[j];
			j--;
		}
		outClients[j + 1] = c;
		immunities[j + 1] = imm;
	}

	return count;
}
