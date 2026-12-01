#if defined _ai_watch_debounce_included
	#endinput
#endif
#define _ai_watch_debounce_included

/**
 * "生还者是否正在看着某只特感" 的防抖判定。
 *
 * 直接每帧比较视角偏差和阈值时，生还者鼠标轻微抖动就会让结果在"被看/没被看"之间
 * 每帧翻转，特感在两个分支之间来回切。这里做三层处理：
 *   1. 平滑：生还者的视线方向做指数平滑（时间常数 AI_WATCH_EMA_TAU），单帧甩枪被摊平。
 *   2. 迟滞：进入"被看"用 halfAngle，退出要超过 halfAngle + AI_WATCH_EXIT_MARGIN。
 *      退出余量不能放大：余量太大时生还者只要大致朝向特感就退不掉，特感会一直犹豫。
 *   3. 驻留：新的结论连续保持 AI_WATCH_DWELL 秒才真正切换。
 *
 * 状态按 (特感, 生还者) 成对保存，同一只特感可以同时追踪多个生还者。
 * 平滑每 tick 每对只更新一次，同一 tick 内多次查询结果一致。
 *
 * 用法：
 *   float angle = AIWatch_SmoothedAngle(attacker, target);
 *   bool candidate = angle <= AIWatch_LimitDeg(attacker, target, halfAngle) && <其他条件，如视线>;
 *   bool watching  = AIWatch_Latch(attacker, target, candidate);
 * 只有 angle 落在当前阈值内时才需要做视线 trace，阈值外直接传 false。
 */

#define AI_WATCH_EMA_TAU      0.08
#define AI_WATCH_EXIT_MARGIN  8.0
#define AI_WATCH_DWELL        0.10

static float s_aiWatchDir[MAXPLAYERS + 1][MAXPLAYERS + 1][3];
static float s_aiWatchSampleTime[MAXPLAYERS + 1][MAXPLAYERS + 1];
static float s_aiWatchAngle[MAXPLAYERS + 1][MAXPLAYERS + 1];
static int   s_aiWatchTick[MAXPLAYERS + 1][MAXPLAYERS + 1];
static bool  s_aiWatchLatched[MAXPLAYERS + 1][MAXPLAYERS + 1];
static bool  s_aiWatchCandidate[MAXPLAYERS + 1][MAXPLAYERS + 1];
static float s_aiWatchCandidateSince[MAXPLAYERS + 1][MAXPLAYERS + 1];
static int   s_aiWatchTargetUserId[MAXPLAYERS + 1][MAXPLAYERS + 1];

stock void AIWatch_ResetPair(int attacker, int target)
{
	s_aiWatchSampleTime[attacker][target] = 0.0;
	s_aiWatchTick[attacker][target] = -1;
	s_aiWatchLatched[attacker][target] = false;
	s_aiWatchCandidate[attacker][target] = false;
	s_aiWatchCandidateSince[attacker][target] = 0.0;
	s_aiWatchTargetUserId[attacker][target] = 0;
}

/** 特感出生 / 断开时调用：清掉这只特感对所有生还者的状态。 */
stock void AIWatch_ResetAttacker(int attacker)
{
	if (attacker < 1 || attacker > MaxClients)
		return;
	for (int target = 1; target <= MaxClients; target++)
		AIWatch_ResetPair(attacker, target);
}

stock void AIWatch_ResetAll()
{
	for (int attacker = 1; attacker <= MaxClients; attacker++)
		AIWatch_ResetAttacker(attacker);
}

/**
 * 平滑后的视角偏差（度）：生还者平滑视线方向与"生还者眼睛 -> 特感眼睛"方向的 3D 夹角。
 * 用 3D 夹角，抬头看天不会把正前方的特感误判成"正在看"。
 */
stock float AIWatch_SmoothedAngle(int attacker, int target)
{
	int tick = GetGameTickCount();
	int userId = GetClientUserId(target);
	if (s_aiWatchTargetUserId[attacker][target] != userId)
	{
		AIWatch_ResetPair(attacker, target);
		s_aiWatchTargetUserId[attacker][target] = userId;
	}
	if (s_aiWatchTick[attacker][target] == tick)
		return s_aiWatchAngle[attacker][target];

	float eyeAngles[3], observed[3];
	GetClientEyeAngles(target, eyeAngles);
	GetAngleVectors(eyeAngles, observed, NULL_VECTOR, NULL_VECTOR);

	float now = GetGameTime();
	float last = s_aiWatchSampleTime[attacker][target];
	float smoothed[3];
	if (last <= 0.0 || now < last || now - last > 1.0)
	{
		smoothed = observed;
	}
	else
	{
		float blend = 1.0 - Exponential(-(now - last) / AI_WATCH_EMA_TAU);
		for (int axis = 0; axis < 3; axis++)
			smoothed[axis] = s_aiWatchDir[attacker][target][axis] + (observed[axis] - s_aiWatchDir[attacker][target][axis]) * blend;
		if (NormalizeVector(smoothed, smoothed) <= 0.0)
			smoothed = observed;
	}
	s_aiWatchDir[attacker][target] = smoothed;
	s_aiWatchSampleTime[attacker][target] = now;

	float targetEye[3], attackerEye[3], toAttacker[3];
	GetClientEyePosition(target, targetEye);
	GetClientEyePosition(attacker, attackerEye);
	MakeVectorFromPoints(targetEye, attackerEye, toAttacker);
	float angle = 180.0;
	if (NormalizeVector(toAttacker, toAttacker) > 0.0)
	{
		float dot = GetVectorDotProduct(smoothed, toAttacker);
		if (dot > 1.0) dot = 1.0;
		else if (dot < -1.0) dot = -1.0;
		angle = RadToDeg(ArcCosine(dot));
	}
	s_aiWatchAngle[attacker][target] = angle;
	s_aiWatchTick[attacker][target] = tick;
	return angle;
}

/** 当前应使用的阈值：已判定为"被看"时用退出阈值，否则用进入阈值。 */
stock float AIWatch_LimitDeg(int attacker, int target, float halfAngleDeg)
{
	return s_aiWatchLatched[attacker][target] ? halfAngleDeg + AI_WATCH_EXIT_MARGIN : halfAngleDeg;
}

/** 按驻留时间确认 candidate，返回确认后的"是否正在看"。 */
stock bool AIWatch_Latch(int attacker, int target, bool candidate)
{
	float now = GetGameTime();
	if (candidate != s_aiWatchCandidate[attacker][target])
	{
		s_aiWatchCandidate[attacker][target] = candidate;
		s_aiWatchCandidateSince[attacker][target] = now;
	}
	if (candidate != s_aiWatchLatched[attacker][target]
		&& now - s_aiWatchCandidateSince[attacker][target] >= AI_WATCH_DWELL)
	{
		s_aiWatchLatched[attacker][target] = candidate;
	}
	return s_aiWatchLatched[attacker][target];
}
