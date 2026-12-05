#if defined _ai_target_velocity_included
	#endinput
#endif
#define _ai_target_velocity_included

/**
 * 生还者的平滑速度：用短时间窗内的位移 / 时间代替引擎瞬时速度。
 *
 * 引擎的 m_vecAbsVelocity 每 tick 都随走位微调、推挤、上下台阶抖动，直接乘以
 * 0.3~0.5 秒的提前量，瞄点会在目标两侧来回跳。这里每 tick 采样一次位置，
 * 窗口满 AI_TARGET_VEL_WINDOW 秒后用 (当前位置 - 窗口起点) / 经过时间 更新速度。
 * 代价是对急停急转的反应慢约一个窗口（0.12 秒）。
 *
 * 用法：
 *   - 在插件的 OnGameFrame 里调用 AITargetVel_Tick()（同一 tick 内多次调用只采样一次）。
 *   - 需要目标速度时调用 AITargetVel_Get(client, vel)；默认只返回水平分量。
 *   - 首次采样或窗口未满时回落到引擎速度，不会返回一段没走过的外推。
 */

#define AI_TARGET_VEL_WINDOW 0.12
#define AI_TARGET_VEL_MAX_SPEED 1200.0

static float s_aiTargetVelSamplePos[MAXPLAYERS + 1][3];
static float s_aiTargetVelSampleTime[MAXPLAYERS + 1];
static float s_aiTargetVelValue[MAXPLAYERS + 1][3];
static bool  s_aiTargetVelValid[MAXPLAYERS + 1];
static int   s_aiTargetVelUserId[MAXPLAYERS + 1];
static int   s_aiTargetVelLastTick = -1;

stock void AITargetVel_Reset(int client)
{
	if (client < 1 || client > MaxClients)
		return;
	s_aiTargetVelSampleTime[client] = 0.0;
	s_aiTargetVelValid[client] = false;
	s_aiTargetVelUserId[client] = 0;
}

stock void AITargetVel_ResetAll()
{
	for (int i = 1; i <= MaxClients; i++)
		AITargetVel_Reset(i);
	s_aiTargetVelLastTick = -1;
}

stock void AITargetVel_Tick()
{
	int tick = GetGameTickCount();
	if (tick == s_aiTargetVelLastTick)
		return;
	s_aiTargetVelLastTick = tick;

	float now = GetGameTime();
	float pos[3];
	for (int client = 1; client <= MaxClients; client++)
	{
		if (!IsClientInGame(client) || GetClientTeam(client) != 2 || !IsPlayerAlive(client))
		{
			s_aiTargetVelSampleTime[client] = 0.0;
			s_aiTargetVelValid[client] = false;
			s_aiTargetVelUserId[client] = 0;
			continue;
		}

		GetClientAbsOrigin(client, pos);
		int userId = GetClientUserId(client);
		float since = now - s_aiTargetVelSampleTime[client];
		// 首次采样、换人占槽、换图后 GameTime 回卷、或长时间没采样（复活/传送）都重新起窗
		if (userId != s_aiTargetVelUserId[client] || s_aiTargetVelSampleTime[client] <= 0.0 || since < 0.0 || since > 1.0)
		{
			s_aiTargetVelUserId[client] = userId;
			s_aiTargetVelSamplePos[client] = pos;
			s_aiTargetVelSampleTime[client] = now;
			s_aiTargetVelValid[client] = false;
			continue;
		}
		if (since < AI_TARGET_VEL_WINDOW)
			continue;

		// 过滤单窗超距瞬移（传送/拉回），避免污染平滑速度
		if (GetVectorDistance(pos, s_aiTargetVelSamplePos[client]) / since > AI_TARGET_VEL_MAX_SPEED)
		{
			s_aiTargetVelSamplePos[client] = pos;
			s_aiTargetVelSampleTime[client] = now;
			s_aiTargetVelValid[client] = false;
			continue;
		}

		for (int axis = 0; axis < 3; axis++)
			s_aiTargetVelValue[client][axis] = (pos[axis] - s_aiTargetVelSamplePos[client][axis]) / since;
		s_aiTargetVelSamplePos[client] = pos;
		s_aiTargetVelSampleTime[client] = now;
		s_aiTargetVelValid[client] = true;
	}
}

/**
 * 取目标的平滑速度。
 * @param horizontalOnly  true 时 z 置 0：跳跃 / 下落不当成目标在上升或下降。
 * @return                true = 窗口速度；false = 窗口未满，返回的是引擎瞬时速度。
 */
stock bool AITargetVel_Get(int client, float vel[3], bool horizontalOnly = true)
{
	bool smoothed = client >= 1 && client <= MaxClients && s_aiTargetVelValid[client];
	if (smoothed)
		vel = s_aiTargetVelValue[client];
	else
		GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", vel);
	if (horizontalOnly)
		vel[2] = 0.0;
	return smoothed;
}
