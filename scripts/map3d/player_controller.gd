extends Node
# player_controller.gd — 玩家移动/碰撞/相机/床交互
#
# 移动管线 (商业级平滑):
#   1. 本地移动: 速度模型 (加速度/摩擦曲线), 相机位置/角度经指数平滑, 附加头部晃动/
#       strafe 倾斜/落地冲击/速度 FOV — 消除"按键即满速、松键即归零"的二值手感。
#   2. 服务器校正: 误差 < 阈值时限时平滑逼近 (而非每帧永久拉扯), 误差过大 (重生/传送) 直接瞬移。
#   3. 远端玩家: 快照缓冲 + 固定延迟插值 (snapshot interpolation), 丢包时有限外推。

const Config = preload("res://scripts/map3d/config.gd")
const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")
const Motion = preload("res://scripts/map3d/motion.gd")

var _scene: Node3D
var _state: Node
var _net: Node
var _scene_builder: Node
var _ui: Node
var _world_builder: Node
var _input_timer: Timer

# ---- 本地移动状态 (速度模型) ----
var _vel := Vector3.ZERO          ## 当前水平速度 (世界单位/秒)
var _on_ground := true
var _cam_pos := Vector3.ZERO     ## 平滑后的相机位置
var _cam_pos_set := false       ## 首帧是否已初始化相机位置 (避免从原点飞入)
var _cam_roll := 0.0            ## 平滑后的相机横滚角 (strafe 倾斜)
var _bob_phase := 0.0           ## 头部晃动相位
var _land_impact := 0.0         ## 当前落地冲击下沉量
var _fov_base := 78.0           ## 基础 FOV (首帧从相机读取)
var _fov_base_set := false
var _fov_extra := 0.0           ## 速度附加 FOV (平滑值)

# ---- 远端玩家快照缓冲 (userId -> SnapshotBuffer) ----
var _remote_buffers: Dictionary = {}

func init(scene: Node3D, state: Node, net: Node, scene_builder: Node, ui: Node, world_builder: Node = null) -> void:
	_scene = scene
	_state = state
	_net = net
	_scene_builder = scene_builder
	_ui = ui
	_world_builder = world_builder

func _ready() -> void:
	_input_timer = Timer.new()
	_input_timer.wait_time = Config.INPUT_SEND_INTERVAL / 1000.0
	_input_timer.timeout.connect(_send_input_to_server)
	_input_timer.autostart = false
	add_child(_input_timer)

func start_input_timer() -> void:
	if _input_timer:
		_input_timer.start()

func stop_input_timer() -> void:
	if _input_timer:
		_input_timer.stop()

func _my_id() -> String:
	if _state == null:
		return ""
	return str(_state.session.get("selfId", ""))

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

## 计算移动方向: 合成键盘/触控的 forward/strafe 并归一化, 返回 {dx, dz, mag}。
## 键盘按键直接轮询 Input.is_key_pressed(), 与 HTML 版 window 级 keydown/keyup 监听语义一致
## (始终反映物理按键状态, 不受焦点控件吞掉事件影响); 有文本输入框获得焦点时按键不驱动角色,
## 对应 HTML 版 "e.target.tagName === INPUT 时不触发游戏按键" 的守卫。
func compute_move(forward: Vector3, strafe: Vector3) -> Dictionary:
	var stick = _state.store.get("stick", {"x": 0.0, "y": 0.0})
	var crouch: bool = _state.store.get("crouch", {"on": false}).get("on", false)

	var mx := 0.0
	var mz := 0.0
	if not _is_typing_in_text_input():
		if Input.is_key_pressed(KEY_S):
			mx += forward.x
			mz += forward.z
		if Input.is_key_pressed(KEY_W):
			mx -= forward.x
			mz -= forward.z
		if Input.is_key_pressed(KEY_A):
			mx -= strafe.x
			mz -= strafe.z
		if Input.is_key_pressed(KEY_D):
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

func try_jump() -> void:
	if _state.session.get("selfSleeping", false):
		return
	var vel_y = _state.store.get("velY", {"v": 0.0})
	if typeof(vel_y) != TYPE_DICTIONARY:
		vel_y = {"v": 0.0}
	if _on_ground:
		vel_y.v = Config.JUMP_SPEED
		_state.session["onGround"] = false
		_on_ground = false
	_state.store["velY"] = vel_y

func nearest_free_bed() -> String:
	var store = _state.store
	var beds = store.get("beds", {})
	var my_id := _my_id()
	var best_id := ""
	var best_dist := 3.5 * 3.5
	for bed_id in beds.keys():
		var bd = beds[bed_id]
		if bd.get("sleeper", null) != null:
			continue
		var dx = store.localPos.x - bd.get("x", 0)
		var dz = store.localPos.z - bd.get("z", 0)
		var d = dx * dx + dz * dz
		if d < best_dist:
			best_dist = d
			best_id = bed_id
	return best_id

func send_sleep(bed_id: String, sleep: bool) -> void:
	if _net == null:
		return
	var msg := {"bedId": bed_id, "sleep": sleep}
	_net.send("ProtoCSReqMap3DSleep", msg, ProtoCmdScript.ProtoCmd.CS_REQ_MAP3D_SLEEP)

func on_interact() -> void:
	if _my_id() == "":
		return
	if _state.session.get("selfSleeping", false):
		send_sleep(_state.session.get("selfSleepBedId", ""), false)
		return
	var bed_id = nearest_free_bed()
	if bed_id != "":
		send_sleep(bed_id, true)

func _process(delta: float) -> void:
	if _state == null:
		return
	if _state.session.get("selfId", null) == null:
		return
	if _state.session.get("selfSleeping", false):
		var camera: Camera3D = _scene_builder.get_camera()
		if camera:
			var local_pos = _state.store.get("localPos", Vector3.ZERO)
			camera.position = Vector3(local_pos.x, local_pos.y + 1.2, local_pos.z)
			var yaw: float = _state.session.get("yaw", 0.0)
			camera.rotation = Vector3(-0.35, yaw, 0)
		return

	_integrate_movement(delta)
	_update_camera(delta)
	_update_player_models_delta(delta)

## 本地移动积分: 速度模型 (加速度/摩擦) → 碰撞解析 → 重力/落地。
## 地面: 速度向目标速度指数收敛 (加速度曲线); 空中: 更弱的控制, 保留动量。
## 松键后速度按摩擦曲线衰减, 消除" instant on/off"的二值手感。
func _integrate_movement(delta: float) -> void:
	var yaw: float = _state.session.get("yaw", 0.0)
	var pitch: float = _state.session.get("pitch", 0.0)
	var _f = Vector3(sin(yaw), 0, cos(yaw))
	var _r = Vector3(cos(yaw), 0, -sin(yaw))
	var mv = compute_move(_f, _r)

	# 目标速度 (wish velocity): 方向 × 满速 × 输入幅度; 无输入时为零
	var mv_dx: float = mv.dx
	var mv_dz: float = mv.dz
	var mv_mag: float = mv.mag
	var wish := Vector3(mv_dx, 0, mv_dz) * (Config.MOVE_SPEED * mv_mag)
	var has_input := wish.length_squared() > 0.001

	# 速度模型: 有输入时向目标速度收敛 (加速度), 无输入时衰减到 0 (摩擦)。
	# 地面/空中使用不同速率: 空中控制更弱, 保留地面积累的动量 (Quake 式 air control)。
	var rate: float
	if _on_ground:
		rate = Config.MOVE_GROUND_ACCEL if has_input else Config.MOVE_GROUND_FRICTION
	else:
		rate = Config.MOVE_AIR_ACCEL if has_input else Config.MOVE_AIR_FRICTION
	_vel.x = Motion.smooth(_vel.x, wish.x, rate, delta)
	_vel.z = Motion.smooth(_vel.z, wish.z, rate, delta)

	# 移动 + 最小穿透碰撞解析: 贴墙滑动、不可穿墙
	var local_pos = _state.store.get("localPos", Vector3.ZERO)
	local_pos.x += _vel.x * delta
	local_pos.z += _vel.z * delta
	local_pos = _collide(local_pos)

	var vel_y = _state.store.get("velY", {"v": 0.0})
	if typeof(vel_y) != TYPE_DICTIONARY:
		vel_y = {"v": 0.0}
	vel_y.v -= Config.GRAVITY * delta
	local_pos.y += vel_y.v * delta
	_state.store["velY"] = vel_y

	var ground_y: float = _state.session.get("GROUND_Y", Config.GROUND_Y_DEFAULT)
	if local_pos.y <= ground_y:
		# 落地冲击: 仅在从空中落下时触发
		if not _on_ground and vel_y.v < -2.0:
			_land_impact = min(1.0, -vel_y.v / Config.JUMP_SPEED) * Config.LAND_IMPACT
		local_pos.y = ground_y
		vel_y.v = 0.0
		_on_ground = true
		_state.session["onGround"] = true
	else:
		_on_ground = false
		_state.session["onGround"] = false

	# 服务器权威校正: 误差过大 (重生/传送) 直接瞬移; 否则限时平滑逼近 (而非每帧永久拉扯)
	var server_pos = _state.store.get("serverPos", Vector3.ZERO)
	local_pos = _server_authority_move(local_pos, server_pos, delta)
	_state.store["localPos"] = local_pos

## 服务器权威校正: 偏差 > CORRECTION_SNAP 直接瞬移 (重生/传送),
## 否则以 CORRECTION_BLEND 速率平滑逼近 — 误差小时几乎无感, 误差大时快速收敛。
func _server_authority_move(local_pos: Vector3, server_pos: Vector3, delta: float) -> Vector3:
	var dx = server_pos.x - local_pos.x
	var dz = server_pos.z - local_pos.z
	var dist_sq = dx * dx + dz * dz

	if dist_sq > Config.TELEPORT_SNAP_DIST_SQ:
		# 重生/传送: 直接落到服务器权威位置(含高度)并清零速度,
		# 避免"像没死一样"平滑滑向出生点
		_vel = Vector3.ZERO
		return server_pos

	# 平滑逼近: 速率 CORRECTION_BLEND (1/秒), 帧率无关
	local_pos.x = Motion.smooth(local_pos.x, server_pos.x, Config.CORRECTION_BLEND, delta)
	local_pos.z = Motion.smooth(local_pos.z, server_pos.z, Config.CORRECTION_BLEND, delta)
	return local_pos

## AABB 碰撞解析: 每次把重叠按 X/Z 中穿透较浅的一轴完全移出,
## 保证人物绝不进入墙体/建筑, 也不会从墙角滑穿到墙外; 贴墙时可平滑滑动。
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

## 相机: 位置经指数平滑跟随玩家 (吸收碰撞/校正的微小抖动), 首帧直接落位避免飞入;
## yaw/pitch 直接跟随鼠标 (1:1, 保证瞄准精准), 仅 strafe 倾斜 (roll) 做平滑。
## 附加头部晃动/落地冲击/速度 FOV 增强存在感。
func _update_camera(delta: float) -> void:
	if _state == null:
		return
	if _state.session.get("selfId", null) == null:
		return

	var store_local_pos: Vector3 = _state.store.get("localPos", Vector3.ZERO)
	var camera: Camera3D = _scene_builder.get_camera()
	if camera == null:
		return

	# 目标眼位
	var eye := Vector3(store_local_pos.x, store_local_pos.y + Config.EYE_HEIGHT, store_local_pos.z)

	# 头部晃动: 随水平速度缩放
	var h_speed := Vector2(_vel.x, _vel.z).length()
	var h_dir := Vector2.ZERO
	if h_speed > 0.01:
		h_dir = Vector2(_vel.x, _vel.z).normalized()
		_bob_phase += delta * Config.HEADBOB_FREQ * (h_speed / Config.MOVE_SPEED)
		var bob := Vector3.RIGHT * cos(_bob_phase) * Config.HEADBOB_AMP * (h_speed / Config.MOVE_SPEED)
		bob.y = abs(sin(_bob_phase)) * Config.HEADBOB_AMP * 0.5 * (h_speed / Config.MOVE_SPEED)
		eye += bob

	# 落地冲击下沉 (弹簧恢复)
	_land_impact = Motion.smooth(_land_impact, 0.0, Config.LAND_IMPACT_DECAY, delta)
	eye.y -= _land_impact

	# 相机位置: 首帧直接落位 (避免从原点飞入), 之后指数平滑 (帧率无关)
	if not _cam_pos_set:
		_cam_pos = eye
		_cam_pos_set = true
	else:
		_cam_pos = Motion.smooth_vec(_cam_pos, eye, Config.CAM_POS_SMOOTH, delta)
	camera.position = _cam_pos

	# 相机角度: yaw/pitch 直接跟随鼠标 (1:1, 保证瞄准精准); 仅 roll 平滑
	var yaw: float = _state.session.get("yaw", 0.0)
	var pitch: float = _state.session.get("pitch", 0.0)

	# strafe 倾斜: 横移时相机轻微 roll (平滑过渡)
	var target_roll := 0.0
	if h_speed > 0.01 and h_dir.length() > 0.01:
		var strafe_dir := Vector2(-h_dir.y, h_dir.x)  # 垂直于移动方向
		target_roll = strafe_dir.x * Config.STRAFE_TILT * (h_speed / Config.MOVE_SPEED)
	_cam_roll = Motion.smooth(_cam_roll, target_roll, Config.CAM_ROT_SMOOTH, delta)

	camera.rotation = Vector3(pitch, yaw, _cam_roll)

	# 速度 FOV: 首帧读取相机当前 FOV 作为基准, 之后随速度平滑增减
	if not _fov_base_set:
		_fov_base = camera.fov
		_fov_base_set = true
	var target_fov := _fov_base + Config.SPEED_FOV * (h_speed / Config.MOVE_SPEED)
	_fov_extra = Motion.smooth(_fov_extra, target_fov - _fov_base, Config.CAM_ROT_SMOOTH, delta)
	camera.fov = _fov_base + _fov_extra

func _update_player_models_delta(delta: float) -> void:
	var players = _state.store.get("players", {})
	var my_id := _my_id()
	var camera: Camera3D = _scene_builder.get_camera()
	if camera == null:
		return

	var now := Time.get_ticks_msec() / 1000.0

	# 清理已离开玩家的快照缓冲
	var stale: Array = []
	for uid in _remote_buffers.keys():
		if not players.has(uid):
			stale.append(uid)
	for uid in stale:
		_remote_buffers.erase(uid)

	for uid in players.keys():
		if uid == my_id:
			continue
		var pm = players[uid]
		if pm.get("group") == null:
			continue
		var group: Node3D = pm.get("group")

		# 快照缓冲: 记录带时间戳的位置快照
		var buf: Motion.SnapshotBuffer = _remote_buffers.get(uid)
		if buf == null:
			buf = Motion.SnapshotBuffer.new()
			_remote_buffers[uid] = buf
		var target_pos: Vector3 = pm.get("target_pos", Vector3.ZERO)
		buf.push(now, target_pos)

		# 固定延迟插值: 渲染"过去"的快照, 消除包到达抖动
		var render_t := now - Config.REMOTE_INTERP_DELAY
		var sampled := buf.sample(render_t)
		if sampled.is_empty():
			continue

		var interp_pos: Vector3 = sampled["pos"]
		var move_dir: Vector3 = sampled["dir"]

		# 位置突变检测 (重生/传送): 直接同步而非插值
		var group_pos: Vector3 = group.position
		var dist_sq = (interp_pos.x - group_pos.x) * (interp_pos.x - group_pos.x) + (interp_pos.z - group_pos.z) * (interp_pos.z - group_pos.z)

		if dist_sq > Config.TELEPORT_SNAP_DIST_SQ:
			group.position = interp_pos
		else:
			# 插值位置再经一层平滑 (消除快照区间边界的折角)
			group.position = Motion.smooth_vec(group.position, interp_pos, 20.0, delta)
		group.position = _collide(group.position)

		# 朝向: 从插值移动方向推导; 静止时保持当前朝向 (不更新)
		if move_dir.length_squared() > 0.0001:
			var target_rot := atan2(move_dir.x, move_dir.z)
			group.rotation.y = Motion.smooth_angle(group.rotation.y, target_rot, 12.0, delta)

		# 墙体遮挡: 视线被建筑挡住时隐藏敌人, 防止"隔墙透视"
		if camera:
			var eye_pos = camera.global_position
			var source: Vector3 = group.global_position + Vector3(0, 1.8, 0)
			var direction: Vector3 = (source - eye_pos).normalized()
			var target_dist = (source - eye_pos).length()

			if target_dist > 0.5:
				var wall_hits = _ray_intersects_obstacles(eye_pos, direction, target_dist - 0.2)
				group.visible = not wall_hits

func _send_input_to_server() -> void:
	if _state == null:
		return
	if not _state.session.get("entered_map", false):
		return
	if _state.session.get("selfId", null) == null:
		return
	if _state.session.get("selfSleeping", false):
		return

	var yaw: float = _state.session.get("yaw", 0.0)
	var _f = Vector3(sin(yaw), 0, cos(yaw))
	var _r = Vector3(cos(yaw), 0, -sin(yaw))
	var mv = compute_move(_f, _r)
	var my = 0.0
	if not _on_ground and _get_vel_y() > 0:
		my = Config.INPUT_SEND_SPEED
	elif _is_shift_pressed() or _is_crouch_pressed():
		my = -Config.INPUT_SEND_SPEED

	# 本地预测方向探测: 权威碰撞(防穿墙)在服务器执行, 客户端用服务器下发的同一份盒数据做本地预测。
	# 从本机当前位置向 X / Z 各轴独立做小步探测, 被 collide 推回 = 该轴有墙 → 该轴方向置零,
	# 只把可通行方向发给服务器, 使本机预测与服务器权威位置在贴墙时保持一致(漂移最小)。
	var PROBE := 1.0  # ≥ 服务器单帧最大位移，确保服务器不会冲过探测范围
	var dir_x = mv.dx * mv.mag
	var dir_z = mv.dz * mv.mag

	if abs(dir_x) > 0.001:
		var test_pos = _state.store.get("localPos", Vector3.ZERO)
		test_pos.x += sign(dir_x) * PROBE
		var before_x = test_pos.x
		test_pos = _collide(test_pos)
		if abs(test_pos.x - before_x) > 0.001:
			dir_x = 0.0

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

func _get_vel_y() -> float:
	var vel_y = _state.store.get("velY", {"v": 0.0})
	if typeof(vel_y) == TYPE_DICTIONARY:
		return vel_y.v
	return 0.0

func _is_shift_pressed() -> bool:
	if _is_typing_in_text_input():
		return false
	return Input.is_key_pressed(KEY_SHIFT)

func _is_crouch_pressed() -> bool:
	var crouch = _state.store.get("crouch", {"on": false})
	if typeof(crouch) == TYPE_DICTIONARY:
		return crouch.get("on", false)
	return false

## 当前是否有文本输入框 (聊天/控制台的 LineEdit) 获得键盘焦点。
## 此时按键应视为"打字", 不驱动角色移动 (与 HTML 版 e.target.tagName === INPUT 守卫一致)。
func _is_typing_in_text_input() -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	var owner := vp.gui_get_focus_owner()
	if owner == null:
		return false
	return owner is LineEdit or owner is TextEdit

## 射线-AABB 相交测试: 射线与任何障碍盒相交时返回 true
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
			return true

	return false

func create_player_mesh(is_self: bool, pid: String) -> Dictionary:
	var group := Node3D.new()
	group.name = "Player_" + pid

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

	var gun_mat := StandardMaterial3D.new()
	gun_mat.albedo_color = Color(0.133, 0.157, 0.192)
	gun_mat.metallic = 0.6
	gun_mat.roughness = 0.5

	# --- 加载 AK-47 模型 (GLB) 替代方块 ---
	var model_path := "res://assets/weapons/ak47.glb"
	var model_loaded := false
	if ResourceLoader.exists(model_path):
		var model_res: Resource = load(model_path)
		if model_res is PackedScene:
			var packed: PackedScene = model_res
			var gun_model: Node = packed.instantiate()
			gun_model.name = "GunModel"
			# 调整模型大小以匹配第三人称视角 (原模型 ~0.9m, 缩放到 ~0.5m)
			gun_model.scale = Vector3(0.55, 0.55, 0.55)
			gun_model.position = Vector3(0.5, 1.2, -0.25)
			group.add_child(gun_model)
			model_loaded = true
	if not model_loaded:
		push_warning("[player_controller] AK-47 模型未找到: " + model_path)
		# 回退到方块
		var gun_mesh := MeshInstance3D.new()
		var gun_box := BoxMesh.new()
		gun_box.size = Vector3(0.12, 0.14, 0.5)
		gun_mesh.mesh = gun_box
		gun_mesh.material_override = gun_mat
		gun_mesh.position = Vector3(0.5, 1.2, -0.25)
		group.add_child(gun_mesh)

	var label := Label3D.new()
	label.text = pid
	label.font_size = 32
	label.pixel_size = 0.005
	label.position = Vector3(0, 2.6, 0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = false
	group.add_child(label)

	if is_self:
		group.visible = false

	if _scene:
		_scene.add_child(group)
		# 场景使用本地坐标 (x/z 已减去地图中心), 初始位置为本机原点;
		# 远端玩家的实际位置由状态同步的 target_pos 驱动。
		group.position = Vector3.ZERO

	return {"group": group, "mesh": body_mesh, "label": label}
