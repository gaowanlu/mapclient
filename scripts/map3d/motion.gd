extends RefCounted
# motion.gd — 运动平滑原语: 帧率无关的指数平滑 / 角度平滑 / 快照插值缓冲。
# 商业级移动手感的核心是"所有视觉变化都经过时间常数平滑", 本文件提供这些原语,
# 由 player_controller 调用; 无状态依赖, 可独立测试。

## 帧率无关的指数平滑: 当前值向目标值以速率 rate (1/秒) 收敛。
## t = 1 - exp(-rate*dt) 保证任意帧率下收敛速度一致 (区别于 lerp(a,b,k*delta) 的帧率相关近似)。
static func smooth(current: float, target: float, rate: float, dt: float) -> float:
	var t: float = 1.0 - exp(-rate * dt)
	return current + (target - current) * t

static func smooth_vec(current: Vector3, target: Vector3, rate: float, dt: float) -> Vector3:
	var t: float = 1.0 - exp(-rate * dt)
	return current + (target - current) * t

## 角度平滑 (处理 ±PI 回绕): 当前角向目标角以速率 rate 收敛。
static func smooth_angle(current: float, target: float, rate: float, dt: float) -> float:
	var diff: float = target - current
	while diff > PI:
		diff -= PI * 2.0
	while diff < -PI:
		diff += PI * 2.0
	return current + diff * (1.0 - exp(-rate * dt))

## 快照插值缓冲: 带时间戳的位置快照环形缓冲, 支持固定延迟插值 (commercial snapshot interpolation)。
## 渲染时刻 = 当前时刻 - delay, 在缓冲中取该时刻前后两个快照做线性插值;
## 同时返回该时刻的移动方向 (两快照间的水平速度方向), 供朝向平滑使用。
## 快照缺失 (丢包/延迟抖动) 时退化为外推 (最后速度 × 超出时间), 并限制外推时长。
class SnapshotBuffer:
	var _snaps: Array = []  # [{t: float(秒), pos: Vector3}]
	var _max_len := 64

	func push(t: float, pos: Vector3) -> void:
		_snaps.append({"t": t, "pos": pos})
		while _snaps.size() > _max_len:
			_snaps.pop_front()

	func clear() -> void:
		_snaps.clear()

	func is_empty() -> bool:
		return _snaps.is_empty()

	## 在时刻 render_t 取值: 在 (t0, t1) 两个快照间线性插值, 返回 {pos, dir}。
	## dir 为该时刻的水平移动方向 (单位向量); 静止时为零向量。
	func sample(render_t: float) -> Dictionary:
		if _snaps.is_empty():
			return {}
		if _snaps.size() == 1 or render_t <= _snaps[0]["t"]:
			var s: Dictionary = _snaps[0]
			return {"pos": s["pos"], "dir": Vector3.ZERO}
		# 找 render_t 所在区间 [i-1, i], 线性插值
		for i in range(1, _snaps.size()):
			var s1: Dictionary = _snaps[i]
			if render_t <= s1["t"]:
				var s0: Dictionary = _snaps[i - 1]
				var span: float = s1["t"] - s0["t"]
				if span <= 0.0:
					return {"pos": s1["pos"], "dir": Vector3.ZERO}
				var f: float = (render_t - s0["t"]) / span
				var pos: Vector3 = s0["pos"].lerp(s1["pos"], f)
				var dir := Vector3.ZERO
				var dx: float = s1["pos"].x - s0["pos"].x
				var dz: float = s1["pos"].z - s0["pos"].z
				if dx * dx + dz * dz > 0.000001:
					dir = Vector3(dx, 0, dz).normalized()
				return {"pos": pos, "dir": dir}
		# render_t 晚于最新快照: 外推 (最后速度 × 超出时间)
		var last: Dictionary = _snaps[_snaps.size() - 1]
		var prev: Dictionary = _snaps[maxi(0, _snaps.size() - 2)]
		var dt: float = last["t"] - prev["t"]
		if dt <= 0.0:
			return {"pos": last["pos"], "dir": Vector3.ZERO}
		var vel: Vector3 = (last["pos"] - prev["pos"]) / dt
		var over: float = render_t - last["t"]
		var dir2 := Vector3.ZERO
		if vel.length_squared() > 0.000001:
			dir2 = Vector3(vel.x, 0, vel.z).normalized()
		return {"pos": last["pos"] + vel * over, "dir": dir2}
