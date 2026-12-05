#if defined _ai_hunter_intercept_included
	#endinput
#endif
#define _ai_hunter_intercept_included

/**
 * Hunter 飞扑弹道反解：已知起点、目标位置与目标速度，求能在 t 秒后撞上目标的起扑方向。
 *
 * 引擎飞扑物理（server_srv.so c42c28f2…，CLunge::ActivateAbility / CTerrorGameMovement::DoJump）：
 *   - ActivateAbility 把 m_queuedLunge 写成 forward(视角) × z_lunge_power，随后才触发 ability_use，
 *     所以在 ability_use 里覆写 m_queuedLunge 会被本次起扑消费。
 *   - DoJump 把竖直速度设为 (queued.z + z_lunge_up) × k，k = (100 − m_flStamina × 0.019) × 0.01，
 *     起跳后把 m_flStamina 写成 1315.79，所以首扑 k = 1，连扑时 k 变小。
 *   - 飞行中只有重力 sv_gravity，没有空气阻力。
 *
 * 设 w(t) = 目标位置 + 目标速度·t − 起点，并把重力补进竖直分量：wz += ½·g·t²。
 * 起扑速度是 power·forward + (0,0,up)，竖直再乘 k，要求 t 秒后位移等于 w(t)：
 *   水平： wx = power·fx·t，wy = power·fy·t
 *   竖直： wz = (power·fz + up)·k·t
 * forward 是单位向量 ⇒ f(t) = wx² + wy² + (wz/k − up·t)² − (power·t)² = 0。
 * 在 [step, maxT] 上按 step 扫描 f 的符号变化，二分求根，再由根反推 forward。
 * 返回最早的可行根（最短飞行时间 = 最平的那条弧）。
 */

#define HI_SCAN_STEP_SEC     0.01
#define HI_BISECT_ITERS      40
#define HI_MAX_PITCH_DEG     89.0

static float HI_Residual(const float off[3], const float vel[3], float halfG, float k,
	float power, float up, float t)
{
	float wx = off[0] + vel[0] * t;
	float wy = off[1] + vel[1] * t;
	float wz = off[2] + vel[2] * t + halfG * t * t;
	float climb = wz / k - up * t;
	return wx * wx + wy * wy + climb * climb - power * power * t * t;
}

static bool HI_DirectionAt(const float off[3], const float vel[3], float halfG, float k,
	float power, float up, float t, float outDir[3])
{
	if (t <= 0.0)
		return false;
	float fx = (off[0] + vel[0] * t) / (power * t);
	float fy = (off[1] + vel[1] * t) / (power * t);
	float wz = off[2] + vel[2] * t + halfG * t * t;
	float fz = (wz / (k * t) - up) / power;
	if (fz > 1.0 || fz < -1.0)
		return false;

	float len = SquareRoot(fx * fx + fy * fy + fz * fz);
	if (len <= 0.0)
		return false;
	outDir[0] = fx / len;
	outDir[1] = fy / len;
	outDir[2] = fz / len;

	// 与引擎视角范围一致，避免几乎垂直的弧
	float pitchDeg = RadToDeg(ArcSine(outDir[2]));
	return FloatAbs(pitchDeg) <= HI_MAX_PITCH_DEG;
}

/**
 * @param from     起点（Hunter 位置）
 * @param aim      瞄点（目标当前位置，可带侧偏）
 * @param aimVel   瞄点速度（建议用平滑速度，水平分量）
 * @param k        竖直折减系数（首扑 1.0）
 * @param power    z_lunge_power
 * @param up       z_lunge_up（bot）
 * @param gravity  sv_gravity
 * @param maxT     最长允许飞行时间（秒）
 * @param outDir   单位起扑方向（写入 m_queuedLunge 前乘以 power）
 * @param outT     飞行时间
 * @return         true = 找到可行根
 */
stock bool HunterIntercept_Solve(const float from[3], const float aim[3], const float aimVel[3],
	float k, float power, float up, float gravity, float maxT, float outDir[3], float &outT)
{
	if (power <= 0.0 || gravity <= 0.0 || k <= 0.0 || maxT <= HI_SCAN_STEP_SEC)
		return false;

	float off[3];
	off[0] = aim[0] - from[0];
	off[1] = aim[1] - from[1];
	off[2] = aim[2] - from[2];
	float halfG = 0.5 * gravity;

	float prevT = HI_SCAN_STEP_SEC;
	float prevF = HI_Residual(off, aimVel, halfG, k, power, up, prevT);
	for (float t = 2.0 * HI_SCAN_STEP_SEC; t <= maxT; t += HI_SCAN_STEP_SEC)
	{
		float f = HI_Residual(off, aimVel, halfG, k, power, up, t);
		if ((prevF < 0.0) != (f < 0.0))
		{
			// 二分：lo 端与 prevF 同号
			float lo = prevT, hi = t, loF = prevF;
			for (int i = 0; i < HI_BISECT_ITERS; i++)
			{
				float mid = 0.5 * (lo + hi);
				float midF = HI_Residual(off, aimVel, halfG, k, power, up, mid);
				if ((midF < 0.0) == (loF < 0.0)) { lo = mid; loF = midF; }
				else { hi = mid; }
			}
			float root = 0.5 * (lo + hi);
			if (HI_DirectionAt(off, aimVel, halfG, k, power, up, root, outDir))
			{
				outT = root;
				return true;
			}
		}
		prevT = t;
		prevF = f;
	}
	return false;
}

/**
 * 纯水平起扑（fz = 0）弹道反解：
 * 平地与缓坡下先以 0° 水平速度求解二维追击时间 t，只要落高落在目标碰撞盒允许窗口
 * [minHitHeight, maxHitHeight] 内即返回，同时保留移动提前量且绝不抛高弧。
 */
stock bool HunterIntercept_SolveFlat(const float from[3], const float aim[3], const float aimVel[3],
	float k, float power, float up, float gravity, float minHitHeight, float maxHitHeight,
	float maxT, float outDir[3], float &outT)
{
	if (power <= 0.0 || gravity <= 0.0 || k <= 0.0 || maxT <= 0.0)
		return false;

	float dx = aim[0] - from[0];
	float dy = aim[1] - from[1];
	float vx = aimVel[0];
	float vy = aimVel[1];

	float a = vx * vx + vy * vy - power * power;
	float b = 2.0 * (dx * vx + dy * vy);
	float c = dx * dx + dy * dy;

	float bestT = -1.0;
	if (c <= 1.0)
	{
		bestT = 0.01;
	}
	else if (FloatAbs(a) < 0.0001)
	{
		if (b < -0.0001)
		{
			float t = -c / b;
			if (t > 0.001 && t <= maxT)
				bestT = t;
		}
	}
	else
	{
		float disc = b * b - 4.0 * a * c;
		if (disc >= 0.0)
		{
			float sqrtDisc = SquareRoot(disc);
			float denom = 2.0 * a;
			float t1 = (-b - sqrtDisc) / denom;
			float t2 = (-b + sqrtDisc) / denom;
			if (t1 > 0.001 && t1 <= maxT && (bestT < 0.0 || t1 < bestT))
				bestT = t1;
			if (t2 > 0.001 && t2 <= maxT && (bestT < 0.0 || t2 < bestT))
				bestT = t2;
		}
	}

	if (bestT <= 0.0)
		return false;

	float relZ = (from[2] - aim[2]) + k * up * bestT - 0.5 * gravity * bestT * bestT;
	if (relZ < minHitHeight || relZ > maxHitHeight)
		return false;

	float px = dx + vx * bestT;
	float py = dy + vy * bestT;
	float len = SquareRoot(px * px + py * py);
	if (len <= 0.001)
		return false;

	outDir[0] = px / len;
	outDir[1] = py / len;
	outDir[2] = 0.0;
	outT = bestT;
	return true;
}

/**
 * 读取 DoJump 用的竖直折减系数 k。m_flStamina 不可用时返回 1.0（首扑值）。
 */
stock float HunterIntercept_GetZScale(int hunter)
{
	if (!HasEntProp(hunter, Prop_Send, "m_flStamina"))
		return 1.0;
	float stamina = GetEntPropFloat(hunter, Prop_Send, "m_flStamina");
	if (stamina <= 0.0)
		return 1.0;
	float k = (100.0 - stamina * 0.019) * 0.01;
	if (k < 0.05) k = 0.05;
	if (k > 1.0) k = 1.0;
	return k;
}
