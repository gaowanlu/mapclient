extends Node
# ============================================================
# player_controller.gd — 玩家移动/碰撞/相机/床交互 (镜像 3d-shooter/src/player.js + main.js:339-441)
#
# 职责:
#   · 键盘/触控输入 → 移动方向合成 (computeMove)
#   · AABB 碰撞解析 (最小穿透轴, 贴墙滑动)
#   · 重力 + 地面检测
#   · 服务器权威校正 (瞬移 vs 平滑逼近)
#   · 相机位置/旋转 (EYE_HEIGHT=2.0, yaw/pitch)
#   · 其他玩家模型 (createPlayerMesh) + 插值 + 墙体遮挡
#   · 床交互 (nearestFreeBed / sendSleep / onInteract)
#   · 输入发送 (80ms 间隔, 方向量化, 贴墙探测)
#
# 架构 (D-006): 场景单例 — 由 game_main.gd (orchestrator) 实例化为子节点,
#   生命周期与 3D 客户端场景树一致 (mirror JS 的 module 单例)。
#   不注册为 project.godot 的 autoload, 以保持与现有 2D/demo 代码隔离。
#
# 与 player.js / main.js 的对应:
#   · JS 的 scene (THREE.Scene) → Godot 的场景根节点 (由 orchestrator 注入的 _scene)
#   · JS 的 store.session / store.localPos / store.serverPos → state.gd 的 session/store
#   · JS 的 camera → scene_builder.gd 的 _camera (通过 get_camera() 访问)
#   · JS 的 viewModel → scene_builder.gd 的 _view_model (通过 get_view_model() 访问)
#
# 与 JS 的关键差异 (GDScript 值语义):
#   · JS 的 collide(pos) 原地修改 pos 对象; GDScript 的 Vector3 是值类型,
#     故 _collide(pos) 返回修正后的新位置, 调用方必须使用返回值。
#   · JS 的 store.players 是 Map; GDScript 用 Dictionary (键为 userId 字符串)。
#   · JS 的 setInterval 输入发送; GDScript 用 Timer 节点 (80ms 间隔)。
# ============================================================

const Config = preload("res://scripts/map3d/config.gd")
const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")

## 场景根节点 (three.js 的 scene)。由 orchestrator 注入。
var _scene: Node3D
## 共享状态节点 (持有 session/store)。由 orchestrator 注入。
var _state: Node
## 网络节点 (用于发送消息)。由 orchestrator 注入。
var _net: Node
## 场景构建器 (持有 camera/view_model 等节点)。由 orchestrator 注入。
var _scene_builder: Node
## UI 管理器 (用于日志输出)。由 orchestrator 注入。
var _ui: Node
## 世界构建器 (用于访问 obstacles/beds 数据)。由 orchestrator 注入。
var _world_builder: Node

## 输入发送定时器 (80ms 间隔, mirror main.js:298-336 的 setInterval)
var _input_timer: Timer

# ============================================================
# 初始化 (由 orchestrator 调用 init 注入依赖)
# ============================================================
func init(scene: Node3D, state: Node, net: Node, scene_builder: Node, ui: Node, world_builder: Node = null) -> void:
	_scene = scene
	_state = state
	_net = net
	_scene_builder = scene_builder
	_ui = ui
	_world_builder = world_builder

func _ready() -> void:
	# 创建输入发送定时器但不启动 (80ms 间隔, mirror main.js:298-336)
	# 定时器会在收到进入地图响应后才启动
	_input_timer = Timer.new()
	_input_timer.wait_time = Config.INPUT_SEND_INTERVAL / 1000.0
	_input_timer.timeout.connect(_send_input_to_server)
	_input_timer.autostart = false  # 不自动启动
	add_child(_input_timer)


# ============================================================
# 输入发送控制 (mirror main.js:298-336 的 setInterval 逻辑)
# ============================================================
## 启动输入发送定时器 (仅在进入地图后调用)
func start_input_timer() -> void:
	if _input_timer:
		_input_timer.start()


## 停止输入发送定时器
func stop_input_timer() -> void:
	if _input_timer:
		_input_timer.stop()

# ============================================================
# 读取当前userId (mirror state.js 的 session.selfId)
# ============================================================
func _my_id() -> String:
	if _state == null:
		return ""
	return str(_state.session.get("selfId", ""))

# ============================================================
# 坐标转换 (mirror state.js 的 loc())
# ============================================================
func _to_local(v: Vector3) -> Vector3:
	if _state.session.get("offsetReady", false):
		var coord_offset = _state.store.get("coordOffset", {"x": 0.0, "z": 0.0})
		return v - Vector3(coord_offset.x, 0, coord_offset.z)
	return v

func _to_world(local_pos: Vector3) -> Vector3:
	if _state.session.get("offsetReady", false):
		var coord_offset = _state.store.get("coordOffset", {"x": 0.0, "z": 0.0})
		return local_pos + Vector3(coord_offset.x, 0, coord_offset.z)
	return local_pos

# ============================================================
# 移动方向合成 (mirror player.js:75-87 的 computeMove)
# ============================================================
## 计算移动方向 (forward/strafe 合成): 键盘 WASD + 触控摇杆, 归一化。
## 参数:
##   - forward: 前进方向 (W/↑)
##   - strafe:   strafing 方向 (D/→)
## 返回: {dx, dz, mag} — 方向向量及归一化系数。
func compute_move(forward: Vector3, strafe: Vector3) -> Dictionary:
	var key = _state.store.get("key", {})
	var stick = _state.store.get("stick", {"x": 0.0, "y": 0.0})
	var crouch: bool = _state.store.get("crouch", {"on": false}).get("on", false)

	var mx := 0.0
	var mz := 0.0
	if key.get("w", false):
		mx += forward.x
		mz += forward.z
	if key.get("s", false):
		mx -= forward.x
		mz -= forward.z
	if key.get("a", false):
		mx -= strafe.x
		mz -= strafe.z
	if key.get("d", false):
		mx += strafe.x
		mz += strafe.z
	mx += stick.get("x", 0.0) * strafe.x + stick.get("y", 0.0) * forward.x
	mz += stick.get("x", 0.0) * strafe.z + stick.get("y", 0.0) * forward.z

	var len := sqrt(mx * mx + mz * mz)
	var dx := 0.0
	var dz := 0.0
	var mag := 0.0
	if len > 0.0:
		dx = mx / len
		dz = mz / len
		mag = min(len, 1.0)
	return {"dx": dx, "dz": dz, "mag": mag}

# ============================================================
# 跳跃 (mirror player.js:90-93 的 tryJump)
# ============================================================
## 尝试跳跃: 仅当在地面时才能跳 (mirror player.js:90-93)
func try_jump() -> void:
	if _state.session.get("selfSleeping", false):
		return
	var vel_y = _state.store.get("velY", {"v": 0.0})
	if typeof(vel_y) != TYPE_DICTIONARY:
		vel_y = {"v": 0.0}
	if _state.session.get("onGround", false):
		vel_y.v = Config.JUMP_SPEED
		_state.session["onGround"] = false
	_state.store["velY"] = vel_y

# ============================================================
# 床交互 (mirror player.js:97-109 的 nearestFreeBed / sendSleep / onInteract)
# ============================================================
## 寻找最近的空床: XZ 距离, 半径 3.5 (与服务器一致)
func nearest_free_bed() -> String:
	var store = _state.store
	var beds = store.get("beds", {})
	var my_id := _my_id()
	var best_id := ""
	var best_dist := 3.5 * 3.5  # 交互半径 3.5 (mirror player.js:98)
	for bed_id in beds.keys():
		var bd = beds[bed_id]
		if bd.get("sleeper", null) != null:  # 不可选: 有人
			continue
		var dx = store.localPos.x - bd.get("x", 0)
		var dz = store.localPos.z - bd.get("z", 0)
		var d = dx * dx + dz * dz
		if d < best_dist:
			best_dist = d
			best_id = bed_id
	return best_id

## 发送睡眠请求 (mirror player.js:108-110 的 sendSleep)
func send_sleep(bed_id: String, sleep: bool) -> void:
	if _net == null:
		return
	var msg := {"bedId": bed_id, "sleep": sleep}
	_net.send("ProtoCSReqMap3DSleep", msg, ProtoCmdScript.ProtoCmd.CS_REQ_MAP3D_SLEEP)

## 床交互: E 键 上床/下床 (mirror player.js:112-120 的 onInteract)
func on_interact() -> void:
	if _my_id() == "":
		return
	if _state.session.get("selfSleeping", false):
		send_sleep(_state.session.get("selfSleepBedId", ""), false)  # 下床
		return
	var bed_id = nearest_free_bed()
	if bed_id != "":
		send_sleep(bed_id, true)  # 上床

# ============================================================
# 更新循环 (mirror main.js:339-441 的主循环)
# ============================================================
func _process(delta: float) -> void:
	if _state == null:
		return
	if _state.session.get("selfId", null) == null:
		return
	if _state.session.get("selfSleeping", false):
		# 睡觉中: 位置锁定在床上, 忽略移动/重力/服务器校正
		var camera: Camera3D = _scene_builder.get_camera()
		if camera:
			var local_pos = _state.store.get("localPos", Vector3.ZERO)
			camera.position = Vector3(local_pos.x, local_pos.y + 1.2, local_pos.z)
			var yaw: float = _state.session.get("yaw", 0.0)
			camera.rotation = Vector3(-0.35, yaw, 0)
		return

	var yaw: float = _state.session.get("yaw", 0.0)
	var pitch: float = _state.session.get("pitch", 0.0)
	var _f = Vector3(sin(yaw), 0, cos(yaw))  # forward
	var _r = Vector3(cos(yaw), 0, -sin(yaw))  # right
	var mv = compute_move(_f, _r)
	var s = mv.mag * Config.MOVE_SPEED * delta

	# 移动 + 最小穿透碰撞解析: 贴墙滑动、不可穿墙
	var local_pos = _state.store.get("localPos", Vector3.ZERO)
	local_pos.x += mv.dx * s
	local_pos.z += mv.dz * s
	local_pos = _collide(local_pos)

	# 重力
	var vel_y = _state.store.get("velY", {"v": 0.0})
	if typeof(vel_y) != TYPE_DICTIONARY:
		vel_y = {"v": 0.0}
	vel_y.v -= Config.GRAVITY * delta
	local_pos.y += vel_y.v * delta
	_state.store["velY"] = vel_y

	var ground_y: float = _state.session.get("GROUND_Y", Config.GROUND_Y_DEFAULT)
	if local_pos.y <= ground_y:
		local_pos.y = ground_y
		vel_y.v = 0.0
		_state.session["onGround"] = true

	# 服务器权威校正: 偏差过大(重生/传送)直接瞬移, 否则限制单次幅度平滑逼近
	var server_pos = _state.store.get("serverPos", Vector3.ZERO)
	local_pos = _server_authority_move(local_pos, server_pos, delta)
	_state.store["localPos"] = local_pos

	# 更新相机
	_update_camera()

	# 更新其他玩家模型
	_update_player_models_delta(delta)

# ============================================================
# 服务器权威校正 (mirror main.js:378-392 的坐标校正逻辑)
# ============================================================
## 服务器权威校正: 偏差 >5 单位直接瞬移, 否则单帧 2 单位的 smooth approaching
func _server_authority_move(local_pos: Vector3, server_pos: Vector3, delta: float) -> Vector3:
	var dx = server_pos.x - local_pos.x
	var dz = server_pos.z - local_pos.z
	var dist_sq = dx * dx + dz * dz

	if dist_sq > Config.TELEPORT_SNAP_DIST_SQ:
		# 重生/传送: 相机直接落到服务器权威位置(含高度)并清零速度,
		# 避免"像没死一样"平滑滑向出生点
		return server_pos

	# 平滑逼近 (mirror main.js:389-391): corr = err => Math.max(-2, Math.min(2, err)) * Math.min(1, dt * 4)
	var t: float = min(1.0, delta * 4.0)
	local_pos.x += dx * t
	local_pos.z += dz * t
	return local_pos

# ============================================================
# 碰撞解析 (mirror player.js:62-72 的 collide, 最小穿透轴)
# ============================================================
## AABB 碰撞解析: 每次把重叠按 X/Z 中穿透较浅的一轴完全移出,
## 保证人物绝不进入墙体/建筑, 也不会从墙角滑穿到墙外; 贴墙时可平滑滑动。
## 参数:
##   - pos: 玩家位置 (值类型, 返回修正后的新位置)
func _collide(pos: Vector3) -> Vector3:
	var obstacles = _state.store.get("obstacles", [])
	var player_radius: float = Config.PLAYER_RADIUS

	for o in obstacles:
		var mesh: MeshInstance3D = o.get("mesh")
		if mesh == null:
			continue
		var box_pos: Vector3 = mesh.position
		var box_half: Vector3 = o.get("half", Vector3.ZERO)
		var hx = box_half.x + player_radius
		var hy = box_half.y + 10
		var hz = box_half.z + player_radius
		var dx = pos.x - box_pos.x
		var dy = pos.y - box_pos.y
		var dz = pos.z - box_pos.z
		if abs(dx) < hx and abs(dy) < hy and abs(dz) < hz:
			var px = hx - abs(dx)
			var pz = hz - abs(dz)
			if px < pz:
				if dx > 0.0:
					pos.x += px
				else:
					pos.x -= px
			else:
				if dz > 0.0:
					pos.z += pz
				else:
					pos.z -= pz

	return pos

# ============================================================
# 更新其他玩家模型 (mirror main.js:410-441 的插值 + 墙体遮挡)
# ============================================================
func _update_player_models_delta(delta: float) -> void:
	var players = _state.store.get("players", {})
	var my_id := _my_id()
	var camera: Camera3D = _scene_builder.get_camera()
	if camera == null:
		return

	for uid in players.keys():
		if uid == my_id:
			continue
		var pm = players[uid]
		if pm.get("group") == null:
			continue
		var group: Node3D = pm.get("group")

		# 位置突变检测(重生/传送): 目标位置与当前位置跳跃过大说明发生了瞬移,
		# 直接同步角色模型到新位置而非插值平滑, 避免"被打死者像没死一样滑向出生点"
		var target_pos: Vector3 = pm.get("target_pos", Vector3.ZERO)
		var group_pos: Vector3 = group.position
		var dist_sq = (target_pos.x - group_pos.x) * (target_pos.x - group_pos.x) + (target_pos.z - group_pos.z) * (target_pos.z - group_pos.z)

		if dist_sq > Config.TELEPORT_SNAP_DIST_SQ:
			group.position = target_pos
		else:
			group.position = group_pos.lerp(target_pos, min(1.0, delta * 12.0))
		group.position = _collide(group.position)

		# 朝向插值
		var dir = target_pos - group.position
		if dir.length_squared() > 0.001:
			dir.y = 0.0
			dir = dir.normalized()
			var target_rot = atan2(dir.x, dir.z)
			if target_rot:
				var rot_diff = target_rot - group.rotation.y
				if rot_diff > PI:
					rot_diff -= PI * 2.0
				elif rot_diff < -PI:
					rot_diff += PI * 2.0
				group.rotation.y += rot_diff * min(1.0, delta * 10.0)

		# 墙体遮挡: 视线被建筑挡住时隐藏敌人, 防止"隔墙透视"
		if camera:
			var eye_pos = camera.global_position
			var source: Vector3 = group.global_position + Vector3(0, 1.8, 0)
			var direction: Vector3 = (source - eye_pos).normalized()
			var target_dist = (source - eye_pos).length()

			if target_dist > 0.5:
				# 手动射线-AABB 相交测试 (mirror main.js:436-439 的 occlusionRay.intersectObjects)
				var wall_hits = _ray_intersects_obstacles(eye_pos, direction, target_dist - 0.2)
				group.visible = not wall_hits

# ============================================================
# 更新相机 (mirror main.js:395-398 的相机位置/旋转)
# ============================================================
func _update_camera() -> void:
	if _state == null:
		return
	if _state.session.get("selfId", null) == null:
		return

	var store_local_pos: Vector3 = _state.store.get("localPos", Vector3.ZERO)
	var camera: Camera3D = _scene_builder.get_camera()
	if camera == null:
		return

	camera.position = Vector3(store_local_pos.x, store_local_pos.y + Config.EYE_HEIGHT, store_local_pos.z)
	var yaw: float = _state.session.get("yaw", 0.0)
	var pitch: float = _state.session.get("pitch", 0.0)
	camera.rotation = Vector3(pitch, yaw, 0)

# ============================================================
# 输入逻辑 (mirror main.js:297-336 的输入发送 + 贴墙探测)
# ============================================================
func _send_input_to_server() -> void:
	if _state == null:
		return
	# 检查是否真正进入地图 (entered_map 标志)
	if not _state.session.get("entered_map", false):
		return
	if _state.session.get("selfId", null) == null:
		return
	if _state.session.get("selfSleeping", false):
		return  # 睡觉中不发送移动输入 (服务器已冻结)

	var yaw: float = _state.session.get("yaw", 0.0)
	var _f = Vector3(sin(yaw), 0, cos(yaw))
	var _r = Vector3(cos(yaw), 0, -sin(yaw))
	var mv = compute_move(_f, _r)
	var my = 0.0
	if not _state.session.get("onGround", false) and _get_vel_y() > 0:
		my = Config.INPUT_SEND_SPEED
	elif _is_shift_pressed() or _is_crouch_pressed():
		my = -Config.INPUT_SEND_SPEED

	# —— 本地预测方向探测 ——
	# 权威碰撞(防穿墙)在服务器执行, 客户端用服务器下发的同一份盒数据做本地预测。
	# 从本机当前位置向 X / Z 各轴独立做小步探测, 被 collide 推回 = 该轴有墙 → 该轴方向置零,
	# 只把可通行方向发给服务器, 使本机预测与服务器权威位置在贴墙时保持一致(漂移最小)。
	var PROBE := 1.0  # ≥ 服务器单帧最大位移，确保服务器不会冲过探测范围
	var dir_x = mv.dx * mv.mag
	var dir_z = mv.dz * mv.mag

	# X 轴探测：朝该方向走 PROBE，被推回说明有墙
	if abs(dir_x) > 0.001:
		var test_pos = _state.store.get("localPos", Vector3.ZERO)
		test_pos.x += sign(dir_x) * PROBE
		var before_x = test_pos.x
		test_pos = _collide(test_pos)
		if abs(test_pos.x - before_x) > 0.001:
			dir_x = 0.0

	# Z 轴探测
	if abs(dir_z) > 0.001:
		var test_pos_z = _state.store.get("localPos", Vector3.ZERO)
		test_pos_z.z += sign(dir_z) * PROBE
		var before_z = test_pos_z.z
		test_pos_z = _collide(test_pos_z)
		if abs(test_pos_z.z - before_z) > 0.001:
			dir_z = 0.0

	var send_x = round(dir_x * Config.INPUT_SEND_SPEED)
	var send_z = round(dir_z * Config.INPUT_SEND_SPEED)
	var send_y = round(my)

	var msg := {
		"dirX": send_x,
		"dirY": send_y,
		"dirZ": send_z,
		"seq": _state.session.get("lastSeq", 0) + 1,
		"clientTime": Time.get_ticks_msec(),
	}
	_state.session["lastSeq"] = int(_state.session.get("lastSeq", 0)) + 1
	if _net:
		_net.send("ProtoCSReqMap3DInput", msg, ProtoCmdScript.ProtoCmd.CS_REQ_MAP3D_INPUT)

# ============================================================
# 工具函数
# ============================================================
func _get_vel_y() -> float:
	var vel_y = _state.store.get("velY", {"v": 0.0})
	if typeof(vel_y) == TYPE_DICTIONARY:
		return vel_y.v
	return 0.0

func _is_shift_pressed() -> bool:
	var key = _state.store.get("key", {})
	return key.get("shift", false)

func _is_crouch_pressed() -> bool:
	var crouch = _state.store.get("crouch", {"on": false})
	if typeof(crouch) == TYPE_DICTIONARY:
		return crouch.get("on", false)
	return false

## 射线-AABB 相交测试 (mirror main.js:436-439 的 occlusionRay.intersectObjects)
## 参数:
##   - from: 射线起点 (相机位置)
##   - dir: 射线方向 (归一化)
##   - max_dist: 最大距离 (射线终点)
## 返回: 如果射线与任何障碍盒相交, 返回 true
func _ray_intersects_obstacles(from: Vector3, dir: Vector3, max_dist: float) -> bool:
	var obstacles = _state.store.get("obstacles", [])
	var origin := [from.x, from.y, from.z]
	var direction := [dir.x, dir.y, dir.z]

	for o in obstacles:
		var mesh: MeshInstance3D = o.get("mesh")
		if mesh == null:
			continue
		var box_pos: Vector3 = mesh.position
		var box_half: Vector3 = o.get("half", Vector3.ZERO)
		var box_min := [box_pos.x - box_half.x, box_pos.y - box_half.y, box_pos.z - box_half.z]
		var box_max := [box_pos.x + box_half.x, box_pos.y + box_half.y, box_pos.z + box_half.z]

		# 射线-AABB 相交测试 (slab method)
		var t_min := 0.0
		var t_max := max_dist
		var intersects := true

		for axis in range(3):
			if abs(direction[axis]) < 1e-8:
				# 射线平行于该轴, 检查起点是否在 slab 范围内
				if origin[axis] < box_min[axis] or origin[axis] > box_max[axis]:
					intersects = false
					break
			else:
				var inv_dir: float = 1.0 / direction[axis]
				var t1: float = (box_min[axis] - origin[axis]) * inv_dir
				var t2: float = (box_max[axis] - origin[axis]) * inv_dir

				var t_near: float = min(t1, t2)
				var t_far: float = max(t1, t2)
				t_min = max(t_min, t_near)
				t_max = min(t_max, t_far)

				if t_min > t_max:
					intersects = false
					break

		if intersects and t_min <= t_max:
			return true  # 射线与此 AABB 相交

	return false

# ============================================================
# 其他玩家模型 (mirror player.js:14-45 的 createPlayerMesh)
# ============================================================
## 创建其他玩家模型: Capsule 身体 + Sphere 头 + 眼睛 + 手臂 + 腿 + 枪 + Label3D 名称标签
func create_player_mesh(is_self: bool, pid: String) -> Dictionary:
	var group := Node3D.new()
	group.name = "Player_" + pid

	# 身体 (Capsule)
	var body_mesh := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.5
	capsule.height = 1.0
	body_mesh.mesh = capsule
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.125, 0.788, 0.588) if is_self else Color(0.227, 0.627, 1.0)
	body_mat.emission = Color(0.039, 0.302, 0.227) if is_self else Color(0.102, 0.314, 0.502)
	body_mat.emission_energy_multiplier = 0.25
	body_mat.roughness = 0.6
	body_mesh.material_override = body_mat
	body_mesh.position = Vector3(0, 1.1, 0)
	body_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	group.add_child(body_mesh)

	# 头 (Sphere)
	var head_mesh := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.35
	sphere.height = 0.7
	head_mesh.mesh = sphere
	var head_mat := StandardMaterial3D.new()
	head_mat.albedo_color = Color(0.941, 0.753, 0.565)
	head_mat.roughness = 0.7
	head_mesh.material_override = head_mat
	head_mesh.position = Vector3(0, 2.0, 0)
	head_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	group.add_child(head_mesh)

	# 眼睛 (两个小 Sphere)
	var eye_mat := StandardMaterial3D.new()
	eye_mat.albedo_color = Color(0.067, 0.067, 0.067)
	var left_eye := MeshInstance3D.new()
	var eye_sphere := SphereMesh.new()
	eye_sphere.radius = 0.05
	eye_sphere.height = 0.1
	left_eye.mesh = eye_sphere
	left_eye.material_override = eye_mat
	left_eye.position = Vector3(-0.12, 2.05, 0.3)
	group.add_child(left_eye)

	var right_eye := MeshInstance3D.new()
	right_eye.mesh = eye_sphere
	right_eye.material_override = eye_mat
	right_eye.position = Vector3(0.12, 2.05, 0.3)
	group.add_child(right_eye)

	# 手臂 (两个 Capsule)
	var arm_mat := StandardMaterial3D.new()
	arm_mat.albedo_color = Color(0.086, 0.6, 0.439) if is_self else Color(0.165, 0.478, 0.816)
	arm_mat.roughness = 0.6
	var left_arm := MeshInstance3D.new()
	var arm_capsule := CapsuleMesh.new()
	arm_capsule.radius = 0.15
	arm_capsule.height = 0.8
	left_arm.mesh = arm_capsule
	left_arm.material_override = arm_mat
	left_arm.position = Vector3(-0.65, 1.2, 0)
	left_arm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	group.add_child(left_arm)

	var right_arm := MeshInstance3D.new()
	right_arm.mesh = arm_capsule
	right_arm.material_override = arm_mat
	right_arm.position = Vector3(0.65, 1.2, 0)
	right_arm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	group.add_child(right_arm)

	# 腿 (两个 Capsule)
	var leg_mat := StandardMaterial3D.new()
	leg_mat.albedo_color = Color(0.102, 0.145, 0.251)
	leg_mat.roughness = 0.7
	var left_leg := MeshInstance3D.new()
	var leg_capsule := CapsuleMesh.new()
	leg_capsule.radius = 0.18
	leg_capsule.height = 0.7
	left_leg.mesh = leg_capsule
	left_leg.material_override = leg_mat
	left_leg.position = Vector3(-0.22, 0.45, 0)
	left_leg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	group.add_child(left_leg)

	var right_leg := MeshInstance3D.new()
	right_leg.mesh = leg_capsule
	right_leg.material_override = leg_mat
	right_leg.position = Vector3(0.22, 0.45, 0)
	right_leg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	group.add_child(right_leg)

	# 枪 (Box)
	var gun_mat := StandardMaterial3D.new()
	gun_mat.albedo_color = Color(0.133, 0.157, 0.192)
	gun_mat.metallic = 0.6
	gun_mat.roughness = 0.5
	var gun_mesh := MeshInstance3D.new()
	var gun_box := BoxMesh.new()
	gun_box.size = Vector3(0.12, 0.14, 0.5)
	gun_mesh.mesh = gun_box
	gun_mesh.material_override = gun_mat
	gun_mesh.position = Vector3(0.5, 1.2, -0.25)
	group.add_child(gun_mesh)

	# 名称标签 (Label3D)
	var label := Label3D.new()
	label.text = pid
	label.font_size = 32
	label.pixel_size = 0.005
	label.position = Vector3(0, 2.6, 0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = false
	group.add_child(label)

	# 自身不显示第一人称模型
	if is_self:
		group.visible = false

	if _scene:
		_scene.add_child(group)
		group.position = _to_world(Vector3.ZERO)

	return {"group": group, "mesh": body_mesh, "label": label}
