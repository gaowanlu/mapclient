extends RefCounted
# motion.gd — 运动平滑原语: 帧率无关的指数平滑 / 角度平滑 / 服务器时间轴快照插值缓冲。
# 视觉变化 (相机/朝向/校正偏移) 经过时间常数平滑; 移动物理本身由 player_controller
# 以固定步确定性模拟, 不经过本文件的平滑。无状态依赖, 可独立测试。

const Config = preload("res://scripts/map3d/config.gd")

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

## 防过冲 Hermite 切线 (撞墙急停/落地/跳跃顶点时避免位置回弹)。
## delta: 区间位置差; vdt: 端点速度 × 区间时长。
static func clamped_tangent(delta: float, vdt: float) -> float:
	if delta == 0.0:
		return 0.0
	var sign_d: float = 1.0 if delta > 0.0 else -1.0
	var sign_v: float = 0.0
	if vdt > 0.0:
		sign_v = 1.0
	elif vdt < 0.0:
		sign_v = -1.0
	if sign_v != sign_d:
		return 0.0
	return sign_d * min(absf(vdt), absf(delta))

## 服务器时间轴快照缓冲: 按服务器下发的 serverTime (ms) 排序, 支持固定延迟插值
## (commercial snapshot interpolation) + 防过冲 Hermite + 有限速度外推。
## 与服务器 20Hz 状态快照对齐, 消除包到达抖动导致的远端玩家位置抖动。
class SnapshotBuffer:
	var _snaps: Array = []  # [{t: int(服务器ms), pos: Vector3, vel: Vector3, yaw: float, pitch: float}]
	var _max_len: int = Config.INTERP_MAX_SNAPSHOTS
	var force_snap: bool = true  ## 下一帧是否直接落到采样位置 (首次出现/传送/重生)

	func push_snapshot(t: int, pos: Vector3, vel: Vector3, yaw: float = 0.0, pitch: float = 0.0) -> void:
		if not _snaps.is_empty():
			var last: Dictionary = _snaps[_snaps.size() - 1]
			if t < int(last["t"]):
				return
			if t == int(last["t"]):
				_snaps[_snaps.size() - 1] = {"t": t, "pos": pos, "vel": vel, "yaw": yaw, "pitch": pitch}
				return
			var delta_pos: Vector3 = pos - (last["pos"] as Vector3)
			if delta_pos.length_squared() > Config.REMOTE_SNAP_DIST_SQ:
				# 位置突变 (重生/传送): 清空历史, 直接跳到新位置
				_snaps.clear()
				force_snap = true
		else:
			force_snap = true
		_snaps.append({"t": t, "pos": pos, "vel": vel, "yaw": yaw, "pitch": pitch})
		while _snaps.size() > _max_len:
			_snaps.pop_front()

	func clear() -> void:
		_snaps.clear()

	func reset_snap() -> void:
		_snaps.clear()
		force_snap = true

	func is_empty() -> bool:
		return _snaps.is_empty()

	## 地图中心重新校准: 快照本地坐标整体平移 (-dx, -dz)。
	func shift(dx: float, dz: float) -> void:
		for snap in _snaps:
			var p: Vector3 = snap["pos"]
			snap["pos"] = Vector3(p.x - dx, p.y, p.z - dz)

	static func _clamped_tangent(delta: float, vdt: float) -> float:
		if delta == 0.0:
			return 0.0
		var sign_d: float = 1.0 if delta > 0.0 else -1.0
		var sign_v: float = 0.0
		if vdt > 0.0:
			sign_v = 1.0
		elif vdt < 0.0:
			sign_v = -1.0
		if sign_v != sign_d:
			return 0.0
		return sign_d * min(absf(vdt), absf(delta))

	## 在服务器渲染时刻 render_t (ms) 取值, 返回 {pos, dir, yaw, pitch}。
	## pos: 插值位置; dir 为该时刻的水平移动方向 (单位向量, 静止时为零向量);
	## yaw/pitch: 角色朝向 (弧度, 与服务器同步值一致); yaw 按最短弧插值, 静止转向也能平滑过渡。
	func sample(render_t: int, ground_y: float) -> Dictionary:
		if _snaps.is_empty():
			return {}
		var first: Dictionary = _snaps[0]
		if render_t <= int(first["t"]):
			return {
				"pos": first["pos"],
				"dir": Vector3.ZERO,
				"yaw": float(first.get("yaw", 0.0)),
				"pitch": float(first.get("pitch", 0.0)),
			}

		var last: Dictionary = _snaps[_snaps.size() - 1]
		if render_t >= int(last["t"]):
			# 快照不足时短时外推 (竖直方向含重力), 上限 INTERP_EXTRAP_MAX_MS;
			# 朝向无角速度可外推, 保持最近一次权威朝向。
			var ext: float = minf(float(render_t - int(last["t"])), float(Config.INTERP_EXTRAP_MAX_MS)) / 1000.0
			var last_pos: Vector3 = last["pos"]
			var last_vel: Vector3 = last["vel"]
			var pos: Vector3 = Vector3(
				last_pos.x + last_vel.x * ext,
				last_pos.y + last_vel.y * ext - 0.5 * Config.GRAVITY * ext * ext,
				last_pos.z + last_vel.z * ext)
			if pos.y < ground_y:
				pos.y = ground_y
			var ext_dir := Vector3.ZERO
			if last_vel.x * last_vel.x + last_vel.z * last_vel.z > 0.000001:
				ext_dir = Vector3(last_vel.x, 0, last_vel.z).normalized()
			return {
				"pos": pos,
				"dir": ext_dir,
				"yaw": float(last.get("yaw", 0.0)),
				"pitch": float(last.get("pitch", 0.0)),
			}

		# 找 render_t 所在区间 [i, i+1]
		var i: int = _snaps.size() - 2
		while i > 0 and int(_snaps[i]["t"]) > render_t:
			i -= 1
		var a: Dictionary = _snaps[i]
		var b: Dictionary = _snaps[i + 1]
		var span: int = int(b["t"]) - int(a["t"])
		if span <= 0:
			return {
				"pos": b["pos"],
				"dir": Vector3.ZERO,
				"yaw": float(b.get("yaw", 0.0)),
				"pitch": float(b.get("pitch", 0.0)),
			}

		var u: float = float(render_t - int(a["t"])) / float(span)
		var dt: float = float(span) / 1000.0
		var u2: float = u * u
		var u3: float = u2 * u
		var h00: float = 2.0 * u3 - 3.0 * u2 + 1.0
		var h10: float = (u3 - 2.0 * u2 + u) * dt
		var h01: float = -2.0 * u3 + 3.0 * u2
		var h11: float = (u3 - u2) * dt

		var ap: Vector3 = a["pos"]
		var bp: Vector3 = b["pos"]
		var av: Vector3 = a["vel"]
		var bv: Vector3 = b["vel"]
		var dx: float = bp.x - ap.x
		var dy: float = bp.y - ap.y
		var dz: float = bp.z - ap.z
		var m0x: float = _clamped_tangent(dx, av.x * dt)
		var m1x: float = _clamped_tangent(dx, bv.x * dt)
		var m0y: float = _clamped_tangent(dy, av.y * dt)
		var m1y: float = _clamped_tangent(dy, bv.y * dt)
		var m0z: float = _clamped_tangent(dz, av.z * dt)
		var m1z: float = _clamped_tangent(dz, bv.z * dt)
		var out := Vector3(
			h00 * ap.x + h10 * m0x + h01 * bp.x + h11 * m1x,
			h00 * ap.y + h10 * m0y + h01 * bp.y + h11 * m1y,
			h00 * ap.z + h10 * m0z + h01 * bp.z + h11 * m1z)
		if out.y < ground_y:
			out.y = ground_y
		var dir := Vector3.ZERO
		if dx * dx + dz * dz > 0.000001:
			dir = Vector3(dx, 0, dz).normalized()
		return {
			"pos": out,
			"dir": dir,
			"yaw": lerp_angle(float(a.get("yaw", 0.0)), float(b.get("yaw", 0.0)), u),
			"pitch": lerpf(float(a.get("pitch", 0.0)), float(b.get("pitch", 0.0)), u),
		}
