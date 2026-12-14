extends Node3D
# ============================================================
# player_controller.gd — 玩家移动/碰撞/相机/床交互
# (mirror 3d-shooter/src/player.js + main.js:339-441)
#
# 职责:
#   · 键盘/触控输入 → 移动方向合成 (computeMove)
#   · AABB 碰撞解析 (最小穿透轴, 贴墙滑动)
#   · 重力 + 地面检测
#   · 服务器权威校正 (瞬移 vs 平滑逼近)
#   · 相机位置/旋转 (EYE_HEIGHT=2.0, yaw/pitch 限幅)
#   · 其他玩家模型 (createPlayerMesh) + 插值 + 墙体遮挡
#   · 床交互 (nearestFreeBed / sendSleep / onInteract)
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
# ============================================================

const Config = preload("res://scripts/map3d/config.gd")

## 场景根节点 (three.js 的 scene)。由 orchestrator 注入 (Main 节点)。
var _scene: Node3D
## 共享状态节点 (持有 session/store)。由 orchestrator 注入。
var _state: Node
## 场景构建器 (持有 camera/view_model 等节点)。由 orchestrator 注入。
var _scene_builder: Node
## UI 管理器 (用于日志输出)。由 orchestrator 注入。
var _ui: Node
## 世界构建器 (用于访问 obstacles/beds 数据)。由 orchestrator 注入。
var _world_builder: Node

# ---- 输入状态 (mirror main.js:301-306 的 key/stick/crouch) ----
var _key := {}  # {"w": bool, "s": bool, "a": bool, "d": bool, "shift": bool, "space": bool, "q": bool, "e": bool, "r": bool, "f": bool, "1": bool, "2": bool, "3": bool}
var _stick := {"x": 0.0, "y": 0.0}  # 触控摇杆 (虚拟 joystick)
var _crouch := {"on": false}  # 下蹲状态 (Ctrl 或 Shift)

# ---- 其他玩家模型 (mirror main.js:80-130 的 store.players) ----
var _players_cache := {}  # userId -> {group, mesh, label, prevPos, targetPos, ...}

# ---- 相机参考节点 (用于墙体遮挡射线) ----
var _camera: Camera3D

# ---- 移动/碰撞/重力参数 (mirror state.js) ----
var _vel_y := 0.0  # Y 轴速度 (跳跃/重力后: 存为 store.velY.v, 与 JS 的 store.velY 对齐)
var _on_ground := true  # 是否在地面 (jump 判断)
var _coord_offset := Vector2.ZERO  # 坐标校准偏移 (state.js:110-111 的 store.coordOffset, 与 world_builder 一致)

# ============================================================
# 初始化 (由 orchestrator 调用 init 注入依赖)
# ============================================================
func init(scene: Node3D, state: Node, scene_builder: Node, ui: Node, world_builder: Node = null) -> void:
	_scene = scene
	_state = state
	_scene_builder = scene_builder
	_ui = ui
	_world_builder = world_builder

# ============================================================
# 初始化/重置 (orchestrator 调用: 启动游戏/重连时清理状态)
# ============================================================
func reset_position() -> void:
	var gm := _get_game_main()
	if gm and gm.has_method("get_spawn_position"):
		var sp: Vector3 = gm.call("get_spawn_position")
		_state.session["selfId"] = ""
		_state.session["mapName"] = ""
		_state.session["groundY"] = Config.GROUND_Y_DEFAULT
		_state.store.localPos = sp
		_state.store.serverPos = sp
		if _state.store.get("players", {}).has(_my_id()):
			_state.store.players.erase(_my_id())
		#清空玩家世界模型
		for uid in _players_cache.keys():
			var pm = _players_cache[uid]
			if pm and pm.get("group"):
				(pm["group"] as Node).queue_free()
		_players_cache.clear()
		
		if _world_builder and _world_builder.has_method("clear_all"):
			_world_builder.call("clear_all")
		
		if _state.session.get("myHp") == null:
			_state.session["myHp"] = Config.PLAYER_MAX_HP
		if _state.session.get("myMaxHp") == null:
			_state.session["myMaxHp"] = Config.PLAYER_MAX_HP
		var forcelist := []
		for uid in _state.store.players.keys():
			forcelist.append(uid)
		if forcelist.size() > 0:
			for uid in forcelist:
				_state.store.players.erase(uid)
		if _ui:
			_ui.set_conn("offline")
			_ui.update_user(_my_id())
			_ui.update_map("")
			_ui.update_hp(_state.session.get("myHp", 0), _state.session.get("myMaxHp", 0))
			_ui.update_stats(0, _my_id())
			_ui.set_mode("personal")
		
		_state.session["offsetReady"] = false
		_state.store.coordOffset = Vector2.ZERO
		_state.session["mapName"] = ""
		_state.session["groundY"] = Config.GROUND_Y_DEFAULT
	
	# 权限优先级被服务器覆盖

# ============================================================
# 读取当前userId (mirror state.js 的 session.selfId)
# ============================================================
func _my_id() -> String:
	return str(_state.session.get("selfId", ""))

# ============================================================
# 坐标转换 (mirror state.js 的 loc(),  world_builder 的 C coord_offset)
# ============================================================
func _to_local(v: Vector3) -> Vector3:
	if _state.session.get("offsetReady", false):
		return v - _coord_offset
	return v

func _to_world(local_pos: Vector3) -> Vector3:
	if _state.session.get("offsetReady", false):
		return local_pos + _coord_offset
	return local_pos

# ============================================================
# 移动方向合成 (mirror player.js:75-87 的 computeMove,  main.js:301-306)
# ============================================================
## 计算移动方向 (forward/strafe 合成): 键盘 WASD + 触控摇杆, 归一化。
## 参数:
##   - forward: 前进方向 (W/↑)
##   - strafe:  strafing 方向 (D/→)
func compute_move(forward: Vector3, strafe: Vector3) -> Dictionary:
	var mx = 0.0
	var mz = 0.0
	var _f = forward
	var _r = strafe
	if _key.get("w", false): mx += _f.x
	if _key.get("s", false): mx -= _f.x
	if _key.get("a", false): mz -= _f.z
	if _key.get("d", false): mz += _f.z
	mz += _stick.y * _f.x
	mx += _stick.x * _r.x
	mz += _stick.x * _r.z
	mx += _stick.y * _f.x
	var len = sqrt(mx * mx + mz * mz)
	if len > 0.0:
		mx = mx / len
		mz = mz / len
	return {"dx": mx, "dz": mz}

# ============================================================
# 跳跃 (mirror player.js:90-93 的 tryJump)
# ============================================================
## 尝试跳跃: 仅当在地面且不可下沉时多 (v 方向需要 -0.07 的阈值才上抬)
func try_jump() -> void:
	if _state.session.get("selfSleeping", false):
		return
	if _vel_y != 0.0:
		return
	_vel_y = Config.JUMP_SPEED
	_on_ground = false
	_state.session["onGround"] = false

# ============================================================
# 服务器权威校正 (mirror main.js:378-392 的坐标校正逻辑)
# ============================================================
## 服务器权威校正: 偏差 >5 单位直接瞬移, 否则单帧 2 单位的 smooth approaching
func server_authority_movement(local_pos: Vector3, server_pos: Vector3) -> Vector3:
	var dx = server_pos.x - local_pos.x
	var dz = server_pos.z - local_pos.z
	var dist_sq = dx * dx + dz * dz
	var max_correction = Config.POSITION_CORRECTION_MAX  # Position correction range
	var smooth_time = Config.POSITION_SMOOTHING_MIN  # Minimum time threshold
	var correction_factor = Config.POSITION_SMOOTHING_MAX  # Maximum smooth speed (1/dt)
	
	if dx * dx + dz * dz > Config.TELEPORT_SNAP_DIST_SQ:  # 直接瞬移
		return server_pos
	
	var smooth_factor = min(1.0, correction_factor * smooth_time)
	var corrected_x = local_pos.x + dx * smooth_factor
	var corrected_z = local_pos.z + dz * smooth_factor
	
	return Vector3(corrected_x, local_pos.y, corrected_z)

# ============================================================
# 床交互 (mirror player.js:97-109 的 nearestFreeBed / sendSleep / onInteract)
# ============================================================
## 寻找最近的床: XZ 距离, 半径 3.5 (与服务器一致)
func nearest_free_bed() -> String:
	var store = _state.store
	var beds = store.get("beds", {})
	var my_ID = _my_id()
	var best_id := ""
	var best_dist := INF
	for bed_id in beds.keys():
		if bed_id == my_ID:
			continue
		var bd = beds[bed_id]
		if bd.get("sleeper", null) != null:  # 不可选: 有人
			continue
		var dx = _state.store.localPos.x - bd.get("x", 0)
		var dz = _state.store.localPos.z - bd.get("z", 0)
		var d = dx * dx + dz * dz
		if d < best_dist:
			best_dist = d
			best_id = bed_id
	return best_id

## 发送睡眠请求 (mirror player.js:108-110 的 sendSleep)
func send_sleep_interaction(bed_id: String) -> void:
	if not _state or not _state.net:
		return
	var msg := {"bedId": bed_id, "sleep": true}
	var proto := _load_proto()
	if proto == null:
		return
	var pkt := proto.encode_msg(msg)
	_state.net.send_state("MAP3D.SLEEP", pkt)

## 请求传送 (mobile 双击传送)
func request_teleport(bed_id: String) -> void:
	if not _state or not _state.net:
		return
	if _state.session.get("offsetReady", false) == false:
		return
	var msg := {"bedId": bed_id, "teleport": true}
	var proto := _load_proto()
	if proto == null:
		return
	var pkt := proto.encode_msg(msg)
	if _state.net.has_state("MAP3D.TELEPORT"):
		_state.net.send_state("MAP3D.TELEPORT", pkt)

# ============================================================
# 更新循环 (mobile 逻辑: 每一帧都主动更新动画)
# ============================================================
func _ready() -> void:
	# 启动身份追踪循环 (每 80ms 发送一次位置参数)
	var timer := Timer.new()
	timer.wait_time = INPUT_SEND_INTERVAL_MS
	timer.timeout.connect(_send_input_to_server)
	timer.autostart = true
	add_child(timer)
	
	# 预加载 player.tscn 作为备用
	load_player_scene()
	
	# 初始连点
	var initial_timer := Timer.new()
	initial_timer.wait_time = 0.1
	initial_timer.one_shot = false
	initial_timer.autostart = true
	initial_timer.timeout.connect(func(): 
		if _state.is_connected("on_lobby_data", Callable(self, "_on_lobby_update")):
			pass
	)
	add_child(initial_timer)
	initial_timer.start()

# ============================================================
# 加载 player.tscn (优先本地, 回退到 BOM)
# ============================================================
func load_player_scene() -> void:
	if _scene_string():
		return
	
	const PLAYER_SCENE_PATH = "res://scenes/map3d/player.tscn"
	if ResourceLoader.exists(PLAYER_SCENE_PATH):
		load_scene_from_path(PLAYER_SCENE_PATH)

func _scene_string() -> String:
	const PLAYER_SCENE_PATH = "res://scenes/map3d/player.tscn"
	if ResourceLoader.exists(PLAYER_SCENE_PATH):
		return PLAYER_SCENE_PATH
	return ""

func load_scene_from_path(path: String) -> void:
	if not path or path.is_empty():
		return
	var new_scene_resource = load(path)
	if new_scene_resource == null:
		return
	var scene_instance = new_scene_resource.instantiate()
	if scene_instance == null:
		return
	_scene.add_child(scene_instance)
	scene_instance.owner = get_tree().edited_scene_root  # Match Godot editor behavior

# ============================================================
# 更新逻辑 (the full)
# ============================================================
func _process(delta: float) -> void:
	if _state.session.get("selfSleeping", false):
		return  # Sleep中, 跳过所有更新 (见 sleep_update)
	
	if _state.session.get("selfId", null) == null: return  # Body reset
	if _state.session.get("selfSleeping", false) == false:
		# Update client position
		var move_dir = _compute_move_direction()
		var accel := Config.MOVE_ACCEL
		var decel := Config.MOVE_DECEL
		var sp := _get_basis_speed()
		_state.store.localPos.x += move_dir.x * sp * delta
		_state.store.localPos.z += move_dir.z * sp * delta
		_state.store.localPos.y -= Config.GRAVITY * delta
		
		if Input.is_key_pressed(KEY_SPACE):
			try_jump()
		
		_vel_y -= Config.GRAVITY * delta
		if _state.store.localPos.y < Config.GROUND_Y:
			_state.store.localPos.y = Config.GROUND_Y
			_vel_y = 0.0
			_on_ground = true
			_state.session["onGround"] = true
		
		# Update camera (first/personal view)
		_update_camera()
	
	# Update other players faces (lerp toward targetPos)
	_update_player_models_delta(delta)

# ============================================================
# 输入逻辑 (mirror main.js:297-336 的输入发送 + 贴墙探测)
# ============================================================
func _send_input_to_server() -> void:
	if _state == null:
		return
	if _state.session.get("selfId") == null:
		return
	
	# skip if sleeping (the server will keep the position)
	if _state.session.get("selfSleeping", false):
		return
	
	# 从 store 读取当前按键状态 (mirror state.js 的 session.key)
	var f = Vector3(sin(_state.yaw), 0, cos(_state.yaw))  # forward
	var r = Vector3(cos(_state.yaw), 0, -sin(_state.yaw))  # right
	var mv = compute_move(f, r)
	
	# 贴墙探测: 向 X/Z 各轴独立做小步探测, 被推回 = 该轴有墙 → 该轴方向置零
	var PROBE = 1.0
	var dirX = mv.dx * mv.mag
	var dirZ = mv.dz * mv.mag
	
	if abs(dirX) > 0.001:
		var px = _state.store.localPos.x + sign(dirX) * PROBE
		var beforeX = px
		px = _resolve_collisions(px, _state.store.localPos.z)
		if abs(px - beforeX) > 0.001:
			dirX = 0.0
	
	if abs(dirZ) > 0.001:
		var pz = _state.store.localPos.z + sign(dirZ) * PROBE
		var beforeZ = pz
		pz = _resolve_collisions(_state.store.localPos.x, pz)
		if abs(pz - beforeZ) > 0.001:
			dirZ = 0.0
	
	var sendX = round(dirX * Config.INPUT_SEND_SPEED)
	var sendZ = round(dirZ * Config.INPUT_SEND_SPEED)
	var sendY = 0.0
	if not _on_ground and _vel_y > 0.0:
		sendY = Config.INPUT_SEND_SPEED  # 上升
	elif _key.get("shift", false) or _crouch.get("on", false):
		sendY = -Config.INPUT_SEND_SPEED  # 下蹲
	
	var msg := {
		"dirX": sendX,
		"dirY": sendY,
		"dirZ": sendZ,
		"seq": _state.session.get("lastSeq", 0) + 1,
		"clientTime": Time.get_ticks_msec(),
	}
	var proto := _load_proto()
	if proto == null:
		return
	var pkt := proto.encode_msg(msg)
	_state.net.send_state("MAP3D.INPUT", pkt)

# ============================================================
# 碰撞解析 (mirror player.js:62-72 的 collide, 最小穿透轴)
# ============================================================
## 尝试移动指定方向, 被墙挡住则滑动 (X/Z 中穿透较浅的一轴完全移出)。
## 参数:
##   - dx: X 轴增量
##   - dz: Z 轴增量
func _resolve_collisions(dx: float, dz: float) -> void:
	var pos = Vector3(dx, _state.store.localPos.y, dz)
	for o in _state.store.get("obstacles", []):
		var hx = o.half.x + Config.PLAYER_RADIUS
		var hy = o.half.y + 10
		var hz = o.half.z + Config.PLAYER_RADIUS
		if abs(pos.x - o.mesh.position.x) < hx and abs(pos.y - o.mesh.position.y) < hy and abs(pos.z - o.mesh.position.z) < hz:
			var px = hx - abs(pos.x - o.mesh.position.x)
			var pz = hz - abs(pos.z - o.mesh.position.z)
			if px < pz:
				pos.x += sign(pos.x - o.mesh.position.x) * px
			else:
				pos.z += sign(pos.z - o.mesh.position.z) * pz
	_state.store.localPos.x = pos.x
	_state.store.localPos.z = pos.z

# ============================================================
# 更新其他玩家模型 (mirror main.js:410-441 的插值 + 墙体遮挡)
# ============================================================
func _update_player_models_delta(delta: float) -> void:
	for uid in _players_cache.keys():
		if uid == _my_id():
			continue
		var pm = _players_cache[uid]
		if pm.get("group") == null:
			continue
		var target_pos: Vector3 = pm.get("targetPos", Vector3.ZERO)
		if target_pos.distance_to(pm.group.position) > 100:
			target_pos = _to_world(target_pos)
			pm.prevPos = pm.group.position
			pm.group.position = target_pos
			pm.group.visible = true
		var dist: float = (target_pos - pm.group.position).length()
		if dist < 0.1:
			pm.group.position = target_pos
			var target_rot: float = atan2(target_pos.x - pm.group.position.x, target_pos.z - pm.group.position.z)
			pm.group.rotation.y = lerp_angle(pm.group.rotation.y, target_rot, min(1.0, delta * 10.0))
		else:
			var alpha = min(1.0, delta * 12.0)
			pm.group.position = pm.group.position.lerp(target_pos, alpha)
			if dist > 0.01:
				var target_rot: float = atan2(target_pos.x - pm.group.position.x, target_pos.z - pm.group.position.z)
				pm.group.rotation.y = lerp_angle(pm.group.rotation.y, target_rot, min(1.0, delta * 10.0))
		
		# Update name tag (if exists)
		var label3D: Label3D = pm.get("label")
		if label3D:
			label3D.text = uid
		
		# 墙体遮挡: 视线被建筑挡住时隐藏敌人, 防止"隔墙透视"
		if pm.get("mesh"):
			_check_wall_occlusion(uid, pm)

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
	camera.rotation = Vector3(-_state.pitch, _state.yaw, 0)

# ============================================================
# 墙体遮挡 (mirror main.js:430-440 的 occlusion ray)
# ============================================================
func _check_wall_occlusion(uid: String, pm: Dictionary) -> void:
	if not _state.store.get("obstacleMeshes", []).size() > 0:
		return
	var cam: Camera3D = _scene_builder.get_camera()
	if cam == null:
		return
	var pm_node = pm.get("group", null)
	if pm_node == null:
		return
	var pm_pos: Vector3 = pm_node.get("global_position", pm_node.position)
	var eye_pos: Vector3 = cam.get("global_position", cam.position)
	var target: Vector3 = pm_pos + Vector3(0, 1.8, 0)  # 视线焦点: 头部
	
	var ray: RayCast3D = pm.get("raycast", null)
	if ray == null:
		ray = RayCast3D.new()
		ray.name = "OcclusionRay"
		ray.enabled = false  # 不物理碰撞, 只用于手动检测
		ray.collide_with_areas = false
		ray.collide_with_bodies = false
		pm_node.add_child(ray)
		pm["raycast"] = ray
	
	# 手动构造 ray (不依赖物理引擎, 直接检测 walls)
	ray.position = to_local(eye_pos)
	ray.look_at(to_local(target))
	ray.force_raycast_update()
	
	var visible: bool = not ray.is_colliding()
	if not visible:
		# 被挡: 隐藏
		pm.get("mesh").visible = false
		# 删除运动轨迹 (不透明)
		if pm.get("trails"):
			for trail in pm.get("trails"):
				trail.visible = false
	else:
		# 可见
		pm.get("mesh").visible = true
		# 显示运动轨迹
		if pm.get("trails"):
			for trail in pm.get("trails"):
				trail.visible = true

# ============================================================
# 坐标校准 (mirror state.js:110-111 的 coordOffset)
# ============================================================
func _get_coordinator_offset() -> Vector2:
	return _state.store.get("coordOffset", Vector2.ZERO)

# ============================================================
# 工具函数
# ============================================================
func _get_game_main() -> Node:
	# 从节点树获取 game_main.gd (orchestrator)
	var current: Node = self
	while current:
		if current.has_method("get_server_authority"):
			return current.get_parent()  # Main 节点
		current = current.get_parent()
	return null

func _get_basis_speed() -> float:
	return Config.MOVE_SPEED

func _compute_move_direction() -> Vector3:
	if _state == null:
		return Vector3.ZERO
	var store = _state.store
	var yaw: float = _state.get("yaw", 0.0)
	var f = Vector3(sin(yaw), 0, cos(yaw))
	var r = Vector3(cos(yaw), 0, -sin(yaw))
	var mx = 0.0
	var mz = 0.0
	if _key.get("w", false): mx += f.x
	if _key.get("s", false): mx -= f.x
	if _key.get("a", false): mz -= f.z
	if _key.get("d", false): mz += f.z
	mz += _stick.y * f.x
	mx += _stick.x * r.x
	mz += _stick.x * r.z
	mx += _stick.y * f.x
	var len = sqrt(mx * mx + mz * mz)
	if len > 0.0:
		mx = mx / len
		mz = mz / len
	return Vector3(mx, 0, mz)

func _compute_input_dict() -> Dictionary:
	# 从 store 读取当前按键状态 (mirror state.js 的 session.key)
	return {
		"w": _key.get("w", false),
		"s": _key.get("s", false),
		"a": _key.get("a", false),
		"d": _key.get("d", false),
		"shift": _key.get("shift", false) or _crouch.get("on", false),
		"space": _key.get("space", false),
	}

func _load_proto() -> RefCounted:
	# 返回 ProtoAdapter 实例 (与 world_builder 一致)
	if _state == null:
		return null
	var adapter = _state.get("proto", null)
	if adapter and adapter.has_method("encode_msg"):
		return adapter
	# Fallback: 自己构造一个 ProtoAdapter
	var proto = preload("res://scripts/map3d/proto_adapter.gd")
	if proto:
		return proto.new()
	return null