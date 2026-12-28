extends Node
# player_controller.gd — 玩家移动/碰撞/相机/床交互
#
# 移动管线 (与服务器 Map3DPhysicsLogic 固定步确定性对齐):
#   1. 本地预测: 固定 20Hz tick 累积 (TICK_DT=0.05), 每 tick 生成一条输入命令 (seq 递增)
#      并发送服务器, 本地用与服务器完全一致的积分顺序模拟单步:
#      跳跃判定 -> X/Z 位移 -> 立体水平碰撞(可自动上台阶) -> 重力/Y 位移
#      (上升撞盒底 / 落地盒顶或地面 / 下台阶吸附) -> 世界边界夹取 -> 收尾水平碰撞。
#   2. 服务器确认/回滚重放: 状态同步带 lastSeq 确认号; 收到后丢弃已确认输入,
#      从服务器权威状态重放未确认输入, 预测误差吸收到视觉平滑偏移 (指数衰减),
#      误差过大 (重生/传送) 直接瞬移。
#   3. 远端玩家: 服务器时间轴快照缓冲 + 固定延迟插值 (防过冲 Hermite + 有限速度外推)。

const Config = preload("res://scripts/map3d/config.gd")
const Settings = preload("res://scripts/map3d/settings.gd")
const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")
const Motion = preload("res://scripts/map3d/motion.gd")
const SkeletalAvatar = preload("res://scripts/map3d/skeletal_avatar.gd")

var _scene: Node3D
var _state: Node
var _net: Node
var _scene_builder: Node
var _ui: Node
var _world_builder: Node

# ---- 固定步确定性预测状态 ----
var _pred_pos := Vector3.ZERO        ## 预测位置 (当前 tick 结束时刻)
var _pred_prev_pos := Vector3.ZERO   ## 预测位置 (上一 tick 结束时刻, 用于渲染插值)
var _pred_vy := 0.0                  ## 预测垂直速度 (服务器 v.y)
var _pred_on_ground := true          ## 是否站在地面/盒顶上 (允许起跳/自动上台阶, 腾空为 false)
var _pred_ready := false             ## 是否已收到 INIT_DATA 建立预测基线
var _pred_last_acked_seq := 0        ## 服务器已确认的最后输入 seq
var _tick_accum := 0.0               ## 固定步时间累积
var _input_history: Array = []       ## 未确认输入命令 [{seq,x,z,jump}]
var _reconcile_offset := Vector3.ZERO ## 回滚校正视觉偏移 (指数衰减到 0)
var _jump_queued := false            ## 下一个预测 tick 是否携带跳跃输入
var _last_drift := 0.0               ## 最近一次回滚预测误差 (漂移仪表指标)

# ---- 服务器时钟 (远端玩家快照插值) ----
var _server_clock_valid := false
var _server_clock_offset := 0.0      ## serverTime - 本地时钟 (ms)
var _render_server_time_valid := false
var _render_server_time := 0.0       ## 单调递增的服务器渲染时间轴 (ms)

# ---- 本地移动视觉状态 ----
var _vel := Vector3.ZERO          ## 当前水平速度 (世界单位/秒, 由预测输入即时驱动)
var _on_ground := true
var _cam_pos := Vector3.ZERO     ## 平滑后的相机位置
var _cam_pos_set := false       ## 首帧是否已初始化相机位置 (避免从原点飞入)
var _cam_roll := 0.0            ## 平滑后的相机横滚角 (strafe 倾斜)
var _bob_phase := 0.0           ## 头部晃动相位
var _land_impact := 0.0         ## 当前落地冲击下沉量
var _fov_base := 78.0           ## 基础 FOV (首帧从相机读取)
var _fov_base_set := false
var _fov_extra := 0.0           ## 速度附加 FOV (平滑值)

# ---- 视角模式 (第一/第三人称) ----
var _view_mode: int = Config.VIEW_MODE_FIRST  ## 当前视角模式
var _tpp_blend := 0.0           ## 第三人称混合系数 0..1 (模式切换过渡, 平滑)

# ---- 远端玩家快照缓冲 (userId -> SnapshotBuffer) ----
var _remote_buffers: Dictionary = {}
# ---- 远端玩家动画状态 (userId -> {prev_pos, prev_time}) ----
var _remote_anim: Dictionary = {}

func init(scene: Node3D, state: Node, net: Node, scene_builder: Node, ui: Node, world_builder: Node = null) -> void:
	_scene = scene
	_state = state
	_net = net
	_scene_builder = scene_builder
	_ui = ui
	_world_builder = world_builder

func _ready() -> void:
	pass

## 兼容旧调用: 输入发送已改为固定步预测 tick 驱动 (_process), 不再使用独立 Timer。
func start_input_timer() -> void:
	pass

func stop_input_timer() -> void:
	pass

func _my_id() -> String:
	if _state == null:
		return ""
	return str(_state.session.get("selfId", ""))

## 读取 session["settings"] (HudRoot 写入); 缺失时用 fallback。
func _settings_flag(key: String, fallback: bool) -> bool:
	if _state == null:
		return fallback
	var s: Variant = _state.session.get("settings", null)
	return bool(s.get(key, fallback)) if s is Dictionary else fallback

func _settings_float(key: String, fallback: float) -> float:
	if _state == null:
		return fallback
	var s: Variant = _state.session.get("settings", null)
	return float(s.get(key, fallback)) if s is Dictionary else fallback

func _ground_y() -> float:
	if _state:
		return float(_state.session.get("GROUND_Y", Config.GROUND_Y_DEFAULT))
	return Config.GROUND_Y_DEFAULT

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

	var vlen := sqrt(mx * mx + mz * mz)
	var dx := 0.0
	var dz := 0.0
	var mag := 0.0
	if vlen > 0.0:
		dx = mx / vlen
		dz = mz / vlen
		mag = min(vlen, 1.0)
	return {"dx": dx, "dz": dz, "mag": mag}

## 跳跃输入: 排队到下一个预测 tick 的输入命令 (服务器在同一 tick 消费并起跳)。
func try_jump() -> void:
	if _state == null:
		return
	if _state.session.get("selfSleeping", false):
		return
	_jump_queued = true

## 量化水平朝向角: 归一化到 [-π, π) 后 ×ANGLE_DATA_SCALE (与服务器 NormalizeYaw 一致)。
func quantize_yaw(angle: float) -> int:
	var a := fposmod(angle, TAU)
	if a >= PI:
		a -= TAU
	return int(round(a * float(Config.ANGLE_DATA_SCALE)))

## 量化俯仰角: 夹取到 [-π/2, π/2] 后 ×ANGLE_DATA_SCALE (与服务器 ClampPitch 一致)。
func quantize_pitch(angle: float) -> int:
	var a := clampf(angle, -PI / 2.0, PI / 2.0)
	return int(round(a * float(Config.ANGLE_DATA_SCALE)))

func nearest_free_bed() -> String:
	var store = _state.store
	var beds = store.get("beds", {})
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

## ---- 视角模式 (第一/第三人称) ----

## 当前视角模式 (Config.VIEW_MODE_FIRST / VIEW_MODE_THIRD)。
func get_view_mode() -> int:
	return _view_mode

## 设置视角模式 (切换时 _tpp_blend 平滑过渡, 避免相机跳变)。
func set_view_mode(mode: int) -> void:
	if mode != Config.VIEW_MODE_FIRST and mode != Config.VIEW_MODE_THIRD:
		return
	if _view_mode == mode:
		return
	_view_mode = mode
	# 同步本地模型可见性 (第一人称隐藏身体, 第三人称显示)
	var players: Dictionary = _state.store.get("players", {})
	var my_id := _my_id()
	if not my_id.is_empty() and players.has(my_id):
		var pm: Dictionary = players[my_id]
		var group: Node3D = pm.get("group")
		if group:
			group.visible = mode != Config.VIEW_MODE_FIRST

## 切换第一/第三人称 (V 键 / 触屏按钮)。
func toggle_view_mode() -> void:
	if _view_mode == Config.VIEW_MODE_FIRST:
		set_view_mode(Config.VIEW_MODE_THIRD)
	else:
		set_view_mode(Config.VIEW_MODE_FIRST)

func _process(delta: float) -> void:
	if _state == null:
		return
	if str(_state.session.get("map_mode", "")) == "2d":
		return # 2D 模式由 Map2D 控制器独占输入, 不跑 3D 预测 tick
	if _state.session.get("selfId", null) == null:
		return
	if _state.session.get("selfSleeping", false):
		var camera: Camera3D = _scene_builder.get_camera()
		if camera:
			var local_pos = _state.store.get("localPos", Vector3.ZERO)
			camera.position = Vector3(local_pos.x, local_pos.y + 1.2, local_pos.z)
			var yaw: float = _state.session.get("yaw", 0.0)
			camera.rotation = Vector3(-0.35, yaw, 0)
		# 睡觉中本地预测冻结, 但远端玩家/角色模型仍需继续更新
		_update_player_models_delta(delta)
		return

	_advance_prediction(delta)
	_decay_reconcile_offset(delta)
	_update_rendered_local_pos()
	_update_camera(delta)
	_update_player_models_delta(delta)

## 固定 20Hz 预测 tick + 输入发送 (与服务器固定步一致)。
## 每帧按真实流逝时间累积, 每满 TICK_DT 执行一个确定性预测 tick (单帧最多追 4 步)。
func _advance_prediction(delta: float) -> void:
	if not _pred_ready:
		return
	_tick_accum += delta
	var steps := 0
	while _tick_accum >= Config.TICK_DT and steps < Config.MAX_PREDICTION_STEPS:
		_tick_accum -= Config.TICK_DT
		_run_prediction_tick()
		steps += 1
	if steps == Config.MAX_PREDICTION_STEPS and _tick_accum > Config.TICK_DT:
		_tick_accum = Config.TICK_DT

## 生成并应用一条预测 tick: 采样输入 -> 量化 moveX/moveZ -> 本地确定性模拟 -> 发送协议。
func _run_prediction_tick() -> void:
	if _state == null:
		return
	var yaw: float = _state.session.get("yaw", 0.0)
	var pitch: float = _state.session.get("pitch", 0.0)
	var _f = Vector3(sin(yaw), 0, cos(yaw))
	var _r = Vector3(cos(yaw), 0, -sin(yaw))
	var mv = compute_move(_f, _r)

	var ix := int(round(float(mv.dx) * float(mv.mag) * Config.INPUT_MOVE_SCALE))
	var iz := int(round(float(mv.dz) * float(mv.mag) * Config.INPUT_MOVE_SCALE))
	var fx: float = float(ix) / float(Config.INPUT_MOVE_SCALE)
	var fz: float = float(iz) / float(Config.INPUT_MOVE_SCALE)
	var input_len: float = sqrt(fx * fx + fz * fz)
	if input_len > 1.0:
		fx /= input_len
		fz /= input_len

	var jump: bool = _jump_queued
	_jump_queued = false
	var seq := int(_state.session.get("lastSeq", 0)) + 1
	_state.session["lastSeq"] = seq

	var cmd := {"seq": seq, "x": fx, "z": fz, "jump": jump}
	_input_history.append(cmd)
	if _input_history.size() > Config.MAX_INPUT_HISTORY:
		_input_history = _input_history.slice(_input_history.size() - Config.MAX_INPUT_HISTORY)

	# 记录落地冲击 (视觉): 腾空 -> 落地 (地面或盒顶) 且下落速度足够大
	var was_air := not _pred_on_ground
	var fall_vy := _pred_vy
	_pred_prev_pos = _pred_pos
	var sim := {"pos": _pred_pos, "vy": _pred_vy, "onGround": _pred_on_ground}
	_simulate_step(sim, fx, fz, jump)
	_pred_pos = sim["pos"]
	_pred_vy = float(sim["vy"])
	_pred_on_ground = bool(sim["onGround"])
	if was_air and _pred_on_ground and fall_vy < -2.0:
		_land_impact = min(1.0, -fall_vy / Config.JUMP_SPEED) * Config.LAND_IMPACT

	# 水平速度 (服务器模型: 速度 = 输入向量 × maxSpeed, 无平滑)
	_vel = Vector3(fx * Config.MOVE_SPEED, 0.0, fz * Config.MOVE_SPEED)

	# 仅连接可用时发送 (与参考实现 readyState===OPEN 守卫一致, 避免未连接时刷告警)。
	# 即使没有移动输入也每 tick 发送, 以便静止时转向的 yaw/pitch 及时同步。
	if _net and _net.is_socket_connected():
		var msg := {
			"moveX": ix,
			"moveZ": iz,
			"jump": jump,
			"yaw": quantize_yaw(yaw),
			"pitch": quantize_pitch(pitch),
			"seq": seq,
			"clientTime": Time.get_ticks_msec(),
		}
		_net.send("ProtoCSReqMap3DInput", msg, ProtoCmdScript.ProtoCmd.CS_REQ_MAP3D_INPUT)

## 确定性物理单步 (与服务器 Map3DPhysicsLogic.PlayerPhysicsMove 完全一致):
##   1. 速度直接取输入向量×maxSpeed (无平滑)
##   2. 跳跃判定 (在支撑面上且未上升时由本 tick 输入命令触发)
##   3. X/Z 位移 + 立体水平碰撞 (低矮台阶自动上台)
##   4. 重力与 Y 位移: 上升撞盒底 / 下落落到盒顶或地面 / 下台阶吸附
##   5. 世界边界夹取
##   6. 墙体碰撞收尾 (处理世界边界夹取后的残余重叠)
func _simulate_step(st: Dictionary, mx: float, mz: float, jump: bool) -> void:
	var dt: float = Config.TICK_DT
	var r: float = Config.PLAYER_RADIUS
	var body_height: float = Config.BODY_HEIGHT
	var pos: Vector3 = st["pos"]
	var vy: float = float(st["vy"])
	var was_on_ground: bool = bool(st.get("onGround", false))
	var jumped := false

	if jump and was_on_ground and vy <= 0.0:
		vy = Config.JUMP_SPEED
		st["onGround"] = false
		jumped = true

	pos.x += mx * Config.MOVE_SPEED * dt
	pos.z += mz * Config.MOVE_SPEED * dt
	st["vy"] = vy

	# 立体水平碰撞 (含自动上台阶: 需在地面且未起跳)
	pos = _resolve_horizontal(pos, r, true, st)

	# Y 轴重力积分 + 上下表面碰撞
	var prev_y := pos.y
	vy = float(st["vy"])
	vy -= Config.GRAVITY * dt
	var new_y := prev_y + vy * dt
	var final_y := new_y
	var grounded := false

	if vy > 0.0:
		# 上升: 检测头顶盒底
		var ceiling = _find_ceiling_bottom(pos.x, pos.z, r, prev_y + body_height, new_y + body_height)
		if ceiling != null:
			final_y = float(ceiling) - body_height
			vy = 0.0
	else:
		# 下落/静止: 检测落地支撑面 (地面或盒顶)
		var support = _find_landing_support(pos.x, pos.z, r, prev_y, new_y)
		if support != null:
			final_y = float(support)
			vy = 0.0
			grounded = true
		elif was_on_ground and not jumped:
			# 下台阶: 落差不超过 MAX_STEP_HEIGHT 时吸附到下一级表面
			var step_top = _find_step_down_top(pos.x, pos.z, r, prev_y, Config.MAX_STEP_HEIGHT)
			if step_top != null:
				final_y = float(step_top)
				vy = 0.0
				grounded = true

	pos.y = final_y
	st["vy"] = vy
	st["onGround"] = grounded

	# 地图边界控制
	pos = _clamp_to_world(pos)

	# 墙体/建筑碰撞收尾 (防止世界边界夹取后重叠)
	pos = _resolve_horizontal(pos, r, false, null)

	st["pos"] = pos

## 世界边界夹取: X/Z 夹回地图边界内 (留身体半径余量), 与服务器 ClampPlayerToWorld 一致。
## 地图尺寸为绝对尺寸, 本地坐标以地图中心为原点, 故半宽即本地边界。
func _clamp_to_world(pos: Vector3) -> Vector3:
	if _state == null:
		return pos
	var ms = _state.session.get("mapSize", null)
	if typeof(ms) != TYPE_VECTOR3:
		return pos
	var size: Vector3 = ms
	if size.x <= 0.0 or size.z <= 0.0:
		return pos
	var r: float = Config.PLAYER_RADIUS
	# 服务器边界夹取基于绝对坐标 [r, size-r]; 本地坐标 = 绝对坐标 - coordOffset。
	var off_x := 0.0
	var off_z := 0.0
	if _state.session.get("offsetReady", false):
		var coord_offset = _state.store.get("coordOffset", {"x": 0.0, "z": 0.0})
		off_x = float(coord_offset.get("x", 0.0))
		off_z = float(coord_offset.get("z", 0.0))
	var min_x: float = r - off_x
	var max_x: float = size.x - r - off_x
	var min_z: float = r - off_z
	var max_z: float = size.z - r - off_z
	if pos.x < min_x:
		pos.x = min_x
	if pos.x > max_x:
		pos.x = max_x
	if pos.z < min_z:
		pos.z = min_z
	if pos.z > max_z:
		pos.z = max_z
	var ground_y := _ground_y()
	if pos.y < ground_y:
		pos.y = ground_y
	return pos

## 回滚校正视觉偏移指数衰减。
func _decay_reconcile_offset(delta: float) -> void:
	if _reconcile_offset.length_squared() > 1e-10:
		_reconcile_offset *= exp(-Config.RECONCILE_SMOOTH_RATE * delta)
	else:
		_reconcile_offset = Vector3.ZERO

## 渲染时刻本机位置: 预测关键帧插值 (prev -> curr) + 平滑校正偏移。
func _update_rendered_local_pos() -> void:
	if _state == null or not _pred_ready:
		return
	var alpha: float = clampf(_tick_accum / Config.TICK_DT, 0.0, 1.0)
	var local_pos: Vector3 = _pred_prev_pos.lerp(_pred_pos, alpha) + _reconcile_offset
	local_pos = _collide(local_pos, _pred_pos.y)
	_state.store["localPos"] = local_pos
	_state.store["velY"] = {"v": _pred_vy}
	_on_ground = _pred_on_ground
	_state.session["onGround"] = _on_ground

## ---- 服务器同步/预测回滚 API (由 map3d_game 消息处理调用) ----

## 进入地图请求发出时重置: 等待新的 INIT_DATA 建立预测基线。
func prepare_enter_map() -> void:
	_pred_ready = false
	_input_history.clear()
	_tick_accum = 0.0
	_jump_queued = false
	_reconcile_offset = Vector3.ZERO
	_vel = Vector3.ZERO
	# 重新估计服务器时钟 (重连/换服时避免旧时间轴导致远端插值冻结)
	_server_clock_valid = false
	_render_server_time_valid = false
	_render_server_time = 0.0

## 离开地图/断开连接时重置: 停预测, 清远端快照/动画缓冲, 恢复第一人称视模型可见性。
## 角色网格本体由 map3d_game 清理 store.players 时 queue_free, 本函数只复位预测与缓冲状态。
func exit_map() -> void:
	prepare_enter_map()
	_remote_buffers.clear()
	_remote_anim.clear()
	_last_drift = 0.0
	_cam_pos_set = false
	if _state:
		_state.session["lastDrift"] = 0.0
		_state.session["driftGood"] = true
	if _scene_builder and _scene_builder.has_method("get_view_model"):
		var view_model = _scene_builder.get_view_model()
		if view_model:
			view_model.visible = true

## 收到 INIT_DATA: 重置预测基线 (lastSeq 归零, 等待服务器从此 seq 继续确认)。
func reset_prediction(pos: Vector3) -> void:
	if _state == null:
		return
	_state.session["lastSeq"] = 0
	_jump_queued = false
	_tick_accum = 0.0
	_input_history.clear()
	_pred_pos = pos
	_pred_prev_pos = pos
	_pred_vy = 0.0
	_pred_on_ground = true
	_pred_ready = true
	_pred_last_acked_seq = 0
	_reconcile_offset = Vector3.ZERO
	_last_drift = 0.0
	_vel = Vector3.ZERO
	_state.session["lastDrift"] = 0.0
	_state.session["driftGood"] = true
	_state.store["localPos"] = pos
	_state.store["serverPos"] = pos
	_state.store["velY"] = {"v": 0.0}
	_on_ground = true
	_state.session["onGround"] = true
	_cam_pos_set = false

## 收到自身状态同步: 按 lastSeq 确认 + 从权威状态重放未确认输入 (rollback & replay)。
func reconcile_self(server_pos: Vector3, server_vy: float, ack_seq: int) -> void:
	if _state == null:
		return
	# 由服务器位置/速度反推是否站在支撑面上 (地面或盒顶), 用于回滚重放时恢复 onGround
	var server_on_ground: bool = absf(server_vy) <= 0.0005 and _is_supported_at(server_pos.x, server_pos.y, server_pos.z)
	if not _pred_ready:
		_pred_pos = server_pos
		_pred_prev_pos = server_pos
		_pred_vy = server_vy
		_pred_on_ground = server_on_ground
		_pred_ready = true
		_pred_last_acked_seq = ack_seq
		return
	if ack_seq < _pred_last_acked_seq:
		return  # 过期/乱序快照
	var last_seq_sent := int(_state.session.get("lastSeq", 0))
	if ack_seq > last_seq_sent:
		return  # 确认号超过已发送输入 (异常)

	# 移除服务器已确认的输入历史
	while not _input_history.is_empty() and int(_input_history[0]["seq"]) <= ack_seq:
		_input_history.pop_front()

	var old_prev: Vector3 = _pred_prev_pos
	var old_curr: Vector3 = _pred_pos

	var replay := {"pos": server_pos, "vy": server_vy, "onGround": server_on_ground}
	var new_prev: Vector3 = server_pos
	var new_curr: Vector3 = server_pos
	var new_vy: float = server_vy
	var new_on_ground: bool = server_on_ground
	if _input_history.is_empty():
		new_curr = server_pos
		new_prev = new_curr + old_prev - old_curr
		new_vy = server_vy
	else:
		for i in range(_input_history.size()):
			var cmd: Dictionary = _input_history[i]
			if i == _input_history.size() - 1:
				new_prev = replay["pos"]
			_simulate_step(replay, float(cmd["x"]), float(cmd["z"]), bool(cmd["jump"]))
		new_curr = replay["pos"]
		new_vy = float(replay["vy"])
		new_on_ground = bool(replay["onGround"])
	_pred_last_acked_seq = ack_seq

	var err: Vector3 = new_curr - old_curr
	var err_sq: float = err.length_squared()
	_last_drift = sqrt(err_sq)
	_state.session["lastDrift"] = _last_drift

	if err_sq > Config.TELEPORT_SNAP_DIST_SQ:
		# 重生/传送: 直接瞬移 (相机同时落位, 避免横跨地图飞行)
		_pred_pos = new_curr
		_pred_prev_pos = new_curr
		_pred_vy = new_vy
		_pred_on_ground = new_on_ground
		_reconcile_offset = Vector3.ZERO
		_cam_pos_set = false
		return

	# 视觉连续性: 把新旧预测在渲染时刻的差值吸收到平滑偏移, 指数衰减
	var alpha: float = clampf(_tick_accum / Config.TICK_DT, 0.0, 1.0)
	var old_vis: Vector3 = old_prev.lerp(old_curr, alpha)
	var new_vis: Vector3 = new_prev.lerp(new_curr, alpha)
	_reconcile_offset += old_vis - new_vis

	_pred_pos = new_curr
	_pred_prev_pos = new_prev
	_pred_vy = new_vy
	_pred_on_ground = new_on_ground

## 收到状态同步的 serverTime 样本: 平滑估计服务器时钟偏移 (供远端快照插值)。
func update_server_clock(server_time_ms: int) -> void:
	if server_time_ms <= 0:
		return
	var now := float(Time.get_ticks_msec())
	var sample := float(server_time_ms) - now
	if not _server_clock_valid:
		_server_clock_offset = sample
		_server_clock_valid = true
	else:
		_server_clock_offset += (sample - _server_clock_offset) * 0.02

## 当前服务器渲染时间轴 (ms, 单调递增, 固定延迟 INTERP_DELAY_MS)。
func current_render_server_time() -> float:
	var rt := float(Time.get_ticks_msec()) + _server_clock_offset - float(Config.INTERP_DELAY_MS)
	if _render_server_time_valid and rt < _render_server_time:
		return _render_server_time
	_render_server_time = rt
	_render_server_time_valid = true
	return rt

## 收到远端玩家状态同步: 推入服务器时间轴快照缓冲 (含朝向 yaw/pitch, 弧度)。
func push_remote_state(pid: String, server_time_ms: int, local_pos: Vector3, vel: Vector3, yaw: float = 0.0, pitch: float = 0.0) -> void:
	var buf: Motion.SnapshotBuffer = _remote_buffers.get(pid)
	if buf == null:
		buf = Motion.SnapshotBuffer.new()
		_remote_buffers[pid] = buf
	buf.push_snapshot(server_time_ms, local_pos, vel, yaw, pitch)

## 远端玩家睡觉/传送等状态: 清空快照历史, 下一帧直接落位 (group 位置由调用方设置)。
func snap_remote(pid: String, _local_pos: Vector3) -> void:
	var buf: Motion.SnapshotBuffer = _remote_buffers.get(pid)
	if buf == null:
		buf = Motion.SnapshotBuffer.new()
		_remote_buffers[pid] = buf
	buf.reset_snap()
	_remote_anim.erase(pid)

## 本人睡觉/醒来: 冻结/重置预测 (服务器同步清空输入队列)。
func on_self_sleep(sleeping: bool, local_pos: Vector3) -> void:
	if _state == null:
		return
	_jump_queued = false
	_tick_accum = 0.0
	_input_history.clear()
	_reconcile_offset = Vector3.ZERO
	_vel = Vector3.ZERO
	_cam_pos_set = false
	if sleeping:
		_pred_pos = local_pos
		_pred_prev_pos = local_pos
		_pred_vy = 0.0
		_pred_on_ground = false
		_pred_ready = true
		_state.store["localPos"] = local_pos
		_state.store["serverPos"] = local_pos
		_state.store["velY"] = {"v": 0.0}
		_on_ground = false
		_state.session["onGround"] = false
	else:
		# 醒来: 以当前位置为基线继续预测 (服务器 WakePlayer 同样重置 onGround=false)
		_pred_prev_pos = _pred_pos
		_pred_vy = 0.0
		_pred_on_ground = false
		_pred_ready = true
		_state.store["velY"] = {"v": 0.0}
		_on_ground = false
		_state.session["onGround"] = false

## 地图中心重新校准: 本地坐标整体平移 (-dx, -dz)。
func shift_world(dx: float, dz: float) -> void:
	_pred_pos.x -= dx
	_pred_pos.z -= dz
	_pred_prev_pos.x -= dx
	_pred_prev_pos.z -= dz
	if _cam_pos_set:
		_cam_pos.x -= dx
		_cam_pos.z -= dz
	for uid in _remote_buffers.keys():
		var buf: Motion.SnapshotBuffer = _remote_buffers[uid]
		buf.shift(dx, dz)
	for uid in _remote_anim.keys():
		var anim: Dictionary = _remote_anim[uid]
		var p = anim.get("prev_pos", null)
		if typeof(p) == TYPE_VECTOR3:
			var pv: Vector3 = p
			anim["prev_pos"] = Vector3(pv.x - dx, pv.y, pv.z - dz)

## ---- 立体 AABB 碰撞辅助 (与服务器 Map3DPhysicsLogic 完全一致) ----
## 玩家碰撞体: XZ 平面为半边长 PLAYER_RADIUS 的方柱, Y 方向 [脚底, 脚底+BODY_HEIGHT];
## 碰撞盒为完整 AABB (含 Y 上下表面): 支持站上盒顶/楼顶、自动上下台阶(楼梯)、头顶碰撞。
## 边界围墙 (boundary): 脚底高于墙顶时仅钳制朝地图中心外侧的一面, 墙顶可站立、内侧可走下。

func _obstacles() -> Array:
	if _state == null:
		return []
	return _state.store.get("obstacles", [])

## 玩家 XZ 方柱与盒体 XZ 投影是否重叠 (盒体按身体半径向外扩展)
func _overlaps_xz(x: float, z: float, r: float, box_pos: Vector3, box_half: Vector3) -> bool:
	var dx := x - box_pos.x
	var dz := z - box_pos.z
	return dx > -(box_half.x + r) and dx < (box_half.x + r) and dz > -(box_half.z + r) and dz < (box_half.z + r)

## 玩家身体 [feet_y, feet_y + body_height] 与盒体 Y 范围是否相交
func _overlaps_body_vertical(feet_y: float, body_height: float, box_pos: Vector3, box_half: Vector3) -> bool:
	var top := box_pos.y + box_half.y
	var bottom := box_pos.y - box_half.y
	return feet_y < top - Config.COLLIDE_EPS and feet_y + body_height > bottom + Config.COLLIDE_EPS

## 在 (x,z,feet_y) 处玩家身体是否不与任何碰撞盒相交 (用于台阶上方的净空检查)
func _can_stand_at(x: float, z: float, feet_y: float, r: float, body_height: float) -> bool:
	for o in _obstacles():
		var mesh: MeshInstance3D = o.get("mesh")
		if mesh == null:
			continue
		var box_pos: Vector3 = mesh.position
		var box_half: Vector3 = o.get("half", Vector3.ZERO)
		if _overlaps_xz(x, z, r, box_pos, box_half) and _overlaps_body_vertical(feet_y, body_height, box_pos, box_half):
			return false
	return true

## 边界围墙外侧钳制 (与服务器 ClampBoundaryOuterSide 一致): 本地坐标原点即地图中心,
## 墙在中心西/北侧时外侧为 -X/-Z, 在东/南侧时外侧为 +X/+Z。把角色中心夹回墙体实际
## 投影 (half, 不含身体半径扩张), 只钳制朝地图中心外侧的一面: 墙顶可站立、内侧可走下,
## 但中心不得越过外侧面。仅在按身体半径扩张后仍与墙体 XZ 投影重叠时调用,
## 不把已在墙外的角色瞬移回墙内。
func _clamp_boundary_outer_side(pos: Vector3, box_pos: Vector3, box_half: Vector3) -> Vector3:
	if box_pos.x < -Config.COLLIDE_EPS and pos.x < box_pos.x - box_half.x:
		pos.x = box_pos.x - box_half.x
	elif box_pos.x > Config.COLLIDE_EPS and pos.x > box_pos.x + box_half.x:
		pos.x = box_pos.x + box_half.x
	if box_pos.z < -Config.COLLIDE_EPS and pos.z < box_pos.z - box_half.z:
		pos.z = box_pos.z - box_half.z
	elif box_pos.z > Config.COLLIDE_EPS and pos.z > box_pos.z + box_half.z:
		pos.z = box_pos.z + box_half.z
	return pos

## 水平碰撞解析 (含可选自动上台阶): 每次把重叠按 X/Z 中穿透较浅的一轴完全移出;
## 若满足上台阶条件则抬升脚底到盒顶, 避免被低矮台阶/楼梯挡住。
## st 为预测状态 ({vy, onGround}, 自动上台阶时清 vy); feet_y_override 可指定判定用脚底高度。
## 与服务器 Map3DPhysicsLogic.ResolveHorizontal 使用同一套顺序与判定。
func _resolve_horizontal(pos: Vector3, r: float, allow_step_up: bool, st = null, feet_y_override = null) -> Vector3:
	var can_step_up: bool = allow_step_up and st != null and bool(st.get("onGround", false)) and float(st.get("vy", 0.0)) <= 0.0
	var body_height: float = Config.BODY_HEIGHT

	for o in _obstacles():
		var mesh: MeshInstance3D = o.get("mesh")
		if mesh == null:
			continue
		var box_pos: Vector3 = mesh.position
		var box_half: Vector3 = o.get("half", Vector3.ZERO)
		var feet_y: float = pos.y if feet_y_override == null else float(feet_y_override)
		if not _overlaps_xz(pos.x, pos.z, r, box_pos, box_half):
			continue
		var top := box_pos.y + box_half.y
		if not _overlaps_body_vertical(feet_y, body_height, box_pos, box_half):
			# 脚底已高于墙顶 (站墙顶/越过墙顶): 仅钳制边界围墙外侧面, 堵住从墙顶向外走出、
			# 以及跳跃中脚底越过墙顶后向外漂移落到墙外侧的逃逸通道
			if bool(o.get("boundary", false)) and feet_y >= top - Config.COLLIDE_EPS:
				pos = _clamp_boundary_outer_side(pos, box_pos, box_half)
			continue
		var step_delta := top - feet_y
		if can_step_up and step_delta > Config.COLLIDE_EPS and step_delta <= Config.MAX_STEP_HEIGHT + Config.COLLIDE_EPS and _can_stand_at(pos.x, pos.z, top, r, body_height):
			# 自动上台阶: 抬到盒顶并清除竖直速度
			pos.y = top
			st["vy"] = 0.0
		else:
			var dx := pos.x - box_pos.x
			var dz := pos.z - box_pos.z
			var hx := box_half.x + r
			var hz := box_half.z + r
			var px := hx - absf(dx)
			var pz := hz - absf(dz)
			if px < pz:
				pos.x += px if dx > 0.0 else -px
			else:
				pos.z += pz if dz > 0.0 else -pz

	return pos

## 下落落地检测: 在 [new_y, prev_y] 之间寻找玩家 XZ 范围内的最高支撑面 (盒顶或地面);
## 只承受"上一帧脚底不低于该表面"的顶面, 防止从平台下方/侧面被吸附上去。
## 返回支撑面 Y; nil 表示本帧未落地。
func _find_landing_support(x: float, z: float, r: float, prev_y: float, new_y: float):
	var best = null
	var ground_y := _ground_y()
	if ground_y <= prev_y + Config.COLLIDE_EPS and ground_y >= new_y - Config.COLLIDE_EPS:
		best = ground_y
	for o in _obstacles():
		var mesh: MeshInstance3D = o.get("mesh")
		if mesh == null:
			continue
		var box_pos: Vector3 = mesh.position
		var box_half: Vector3 = o.get("half", Vector3.ZERO)
		if not _overlaps_xz(x, z, r, box_pos, box_half):
			continue
		var top := box_pos.y + box_half.y
		if top <= prev_y + Config.COLLIDE_EPS and top >= new_y - Config.COLLIDE_EPS:
			if best == null or top > float(best):
				best = top
	return best

## 上升头顶碰撞检测: 在 [prev_head_y, new_head_y] 之间寻找最低的盒底; nil 表示未撞头。
func _find_ceiling_bottom(x: float, z: float, r: float, prev_head_y: float, new_head_y: float):
	var best = null
	for o in _obstacles():
		var mesh: MeshInstance3D = o.get("mesh")
		if mesh == null:
			continue
		var box_pos: Vector3 = mesh.position
		var box_half: Vector3 = o.get("half", Vector3.ZERO)
		if not _overlaps_xz(x, z, r, box_pos, box_half):
			continue
		var bottom := box_pos.y - box_half.y
		if bottom >= prev_head_y - Config.COLLIDE_EPS and bottom <= new_head_y + Config.COLLIDE_EPS:
			if best == null or bottom < float(best):
				best = bottom
	return best

## 下台阶吸附检测: 在脚底下方 max_drop 范围内寻找最高支撑面;
## 仅当上一帧在地面且本帧未跳跃时使用, 走出高台(落差 > max_drop)不会触发, 正常受重力下落。
func _find_step_down_top(x: float, z: float, r: float, prev_y: float, max_drop: float):
	var best = null
	var ground_y := _ground_y()
	if ground_y <= prev_y + Config.COLLIDE_EPS and prev_y - ground_y <= max_drop + Config.COLLIDE_EPS:
		best = ground_y
	for o in _obstacles():
		var mesh: MeshInstance3D = o.get("mesh")
		if mesh == null:
			continue
		var box_pos: Vector3 = mesh.position
		var box_half: Vector3 = o.get("half", Vector3.ZERO)
		if not _overlaps_xz(x, z, r, box_pos, box_half):
			continue
		var top := box_pos.y + box_half.y
		if top <= prev_y + Config.COLLIDE_EPS and prev_y - top <= max_drop + Config.COLLIDE_EPS:
			if best == null or top > float(best):
				best = top
	return best

## 由位置反推是否站在支撑面上 (地面或盒顶), 用于回滚重放时恢复 onGround。
## 与服务器/HTML 客户端 isSupportedAt 一致: 默认容差 0.002。
func _is_supported_at(x: float, y: float, z: float, eps: float = 0.002) -> bool:
	if absf(y - _ground_y()) <= eps:
		return true
	var r: float = Config.PLAYER_RADIUS
	for o in _obstacles():
		var mesh: MeshInstance3D = o.get("mesh")
		if mesh == null:
			continue
		var box_pos: Vector3 = mesh.position
		var box_half: Vector3 = o.get("half", Vector3.ZERO)
		if _overlaps_xz(x, z, r, box_pos, box_half) and absf(y - (box_pos.y + box_half.y)) <= eps:
			return true
	return false

## 纯位置碰撞解析 (渲染校正/远端玩家用, 不自动上台阶; ref_y 可指定判定用脚底高度)。
## 与服务器 Map3DPhysics.PlayerCollide 一致: XZ 与 Y 同时判定, 身体与盒体相交时按 X/Z
## 中穿透较浅的一轴完全移出; 站在盒顶/从上方越过盒体时不会阻挡。
func _collide(pos: Vector3, ref_y = null) -> Vector3:
	return _resolve_horizontal(pos, Config.PLAYER_RADIUS, false, null, ref_y)

## 相机: 位置经指数平滑跟随玩家 (吸收碰撞/校正的微小抖动), 首帧直接落位避免飞入;
## yaw/pitch 直接跟随鼠标 (1:1, 保证瞄准精准), 仅 strafe 倾斜 (roll) 做平滑。
## 附加头部晃动/落地冲击/速度 FOV 增强存在感。
## 视角模式: 第一人称 (相机=眼位) / 第三人称 (轨道跟随+避障), _tpp_blend 0↔1 平滑过渡。
func _update_camera(delta: float) -> void:
	if _state == null:
		return
	if _state.session.get("selfId", null) == null:
		return

	var store_local_pos: Vector3 = _state.store.get("localPos", Vector3.ZERO)
	var camera: Camera3D = _scene_builder.get_camera()
	if camera == null:
		return

	var yaw: float = _state.session.get("yaw", 0.0)
	var pitch: float = _state.session.get("pitch", 0.0)

	# 头部晃动: 随水平速度缩放
	var h_speed := Vector2(_vel.x, _vel.z).length()
	var h_dir := Vector2.ZERO
	if h_speed > 0.01:
		h_dir = Vector2(_vel.x, _vel.z).normalized()
		_bob_phase += delta * Config.HEADBOB_FREQ * (h_speed / Config.MOVE_SPEED)

	# 模式过渡系数: 0=第一人称, 1=第三人称 (指数平滑, 帧率无关); 接近目标时吸附消除拖尾
	var target_blend: float = 1.0 if _view_mode == Config.VIEW_MODE_THIRD else 0.0
	_tpp_blend = Motion.smooth(_tpp_blend, target_blend, Config.TPP_MODE_SMOOTH, delta)
	if absf(_tpp_blend - target_blend) < 0.001:
		_tpp_blend = target_blend
	var blend := _tpp_blend

	# ---- 第一人称眼位 (含晃动/落地冲击) ----
	var eye := Vector3(store_local_pos.x, store_local_pos.y + Config.EYE_HEIGHT, store_local_pos.z)
	if h_speed > 0.01 and _settings_flag(Settings.KEY_HEADBOB, true):
		var bob := Vector3.RIGHT * cos(_bob_phase) * Config.HEADBOB_AMP * (h_speed / Config.MOVE_SPEED)
		bob.y = abs(sin(_bob_phase)) * Config.HEADBOB_AMP * 0.5 * (h_speed / Config.MOVE_SPEED)
		eye += bob
	# 落地冲击下沉 (弹簧恢复)
	_land_impact = Motion.smooth(_land_impact, 0.0, Config.LAND_IMPACT_DECAY, delta)
	eye.y -= _land_impact

	# strafe 倾斜: 横移时相机轻微 roll (平滑过渡)
	var target_roll := 0.0
	if h_speed > 0.01 and h_dir.length() > 0.01:
		var strafe_dir := Vector2(-h_dir.y, h_dir.x)  # 垂直于移动方向
		target_roll = strafe_dir.x * Config.STRAFE_TILT * (h_speed / Config.MOVE_SPEED)
	_cam_roll = Motion.smooth(_cam_roll, target_roll, Config.CAM_ROT_SMOOTH, delta)

	# ---- 两套相机目标: 第一人称眼位 / 第三人称轨道 ----
	var fp_pos := eye
	var tpp := _tpp_camera_transform(store_local_pos, yaw, pitch)
	var tpp_pos: Vector3 = tpp["pos"]
	var tpp_rot: Vector3 = tpp["rot"]

	# 位置: 首帧直接落位 (避免从原点飞入), 之后指数平滑 (帧率无关)
	if not _cam_pos_set:
		_cam_pos = fp_pos.lerp(tpp_pos, blend)
		_cam_pos_set = true
	else:
		_cam_pos = Motion.smooth_vec(_cam_pos, fp_pos.lerp(tpp_pos, blend), Config.CAM_POS_SMOOTH, delta)
	camera.position = _cam_pos

	# 角度: yaw/pitch 直接跟随鼠标 (1:1, 保证瞄准精准); 仅 roll 平滑; 模式切换经 blend 过渡
	camera.rotation = Vector3(
		lerpf(pitch, tpp_rot.x, blend),
		yaw,
		lerpf(_cam_roll, tpp_rot.z, blend))

	# 速度 FOV: 基础 FOV 取自设置 (变更时立即以新基准重算), 之后随速度平滑增减
	var desired_fov: float = _settings_float(Settings.KEY_FOV, camera.fov if not _fov_base_set else _fov_base)
	if not _fov_base_set or absf(desired_fov - _fov_base) > 0.01:
		_fov_base = desired_fov
		_fov_base_set = true
		_fov_extra = 0.0
	var boost: float = Config.SPEED_FOV if _settings_flag(Settings.KEY_SPEED_FOV, true) else 0.0
	var target_fov := _fov_base + boost * (h_speed / Config.MOVE_SPEED)
	_fov_extra = Motion.smooth(_fov_extra, target_fov - _fov_base, Config.CAM_ROT_SMOOTH, delta)
	camera.fov = _fov_base + _fov_extra

	# 视角模型 (第一人称枪/手臂): 第三人称下隐藏, 避免穿帮
	var view_model: Node3D = _scene_builder.get_view_model()
	if view_model:
		view_model.visible = blend < 0.1

## 第三人称轨道相机: 相机绕玩家轨道, 鼠标俯仰控制轨道俯仰 (相机升高/降低),
## 相机始终看向轨道中心 (玩家), 保证玩家始终位于屏幕中央。
## 返回 {pos: Vector3, rot: Vector3}。
func _tpp_camera_transform(player_pos: Vector3, yaw: float, pitch: float) -> Dictionary:
	var tpp_dist := Config.TPP_DIST

	# 轨道中心: 玩家位置 + 高度偏移 (看向胸口)
	var center := Vector3(player_pos.x, player_pos.y + Config.TPP_HEIGHT, player_pos.z)

	# 轨道俯仰角: 鼠标向下 (pitch<0) 时相机升高俯视玩家, 向上 (pitch>0) 时相机降低仰视
	# 轨道俯仰角 = -pitch (鼠标向下看 => 相机在上方俯视; 鼠标向上看 => 相机在下方仰视)
	# 限制轨道俯仰角在 [-TPP_PITCH_MAX, +TPP_PITCH_MAX], 防止相机过陡
	var orbit_pitch := clampf(-pitch, -Config.TPP_PITCH_MAX, Config.TPP_PITCH_MAX)

	# 轨道偏移: 水平向后拉 (视线反方向 = 玩家背后), 俯仰控制相机高低
	# 相机 forward = (-sin(yaw), 0, -cos(yaw)), 故"背后"取其反方向 (sin(yaw), 0, cos(yaw))
	var behind := Vector3(sin(yaw), 0.0, cos(yaw))
	var offset_horiz := cos(orbit_pitch) * tpp_dist
	var result := Vector3(
		center.x + behind.x * offset_horiz,
		center.y + sin(orbit_pitch) * tpp_dist,
		center.z + behind.z * offset_horiz)

	# 地面约束 (安全网): 相机最低不能低于地面 + 0.3 (避免贴地/穿地)
	var ground_y: float = _ground_y()
	var min_cam_y := ground_y + 0.3
	if result.y < min_cam_y:
		result.y = min_cam_y

	# 墙壁保护: 轨道点被墙挡时, 将相机拉回到墙内侧 (避免穿墙)
	result = _tpp_clamp_to_world(player_pos, result)

	# 相机朝向: 看向轨道中心 (保证玩家始终位于屏幕中央)
	# look_dir = center - result; Godot 中 rotation.x 负值=俯视 (look_dir.y<0 时 asin 为负)
	var look_dir := center - result
	var tpp_rot := Vector3(
		asin(clampf(look_dir.y / look_dir.length(), -1.0, 1.0)),
		atan2(-look_dir.x, -look_dir.z),
		0.0)
	return {"pos": result, "rot": tpp_rot}

## 第三人称相机避障: 从玩家头部向轨道点发射射线, 被墙挡时将相机拉回到墙内侧。
func _tpp_clamp_to_world(player_pos: Vector3, camera_pos: Vector3) -> Vector3:
	var camera_dir: Vector3 = camera_pos - player_pos
	var camera_dist: float = camera_dir.length()
	if camera_dist < 0.1:
		return camera_pos

	var dir: Vector3 = camera_dir / camera_dist
	var from: Vector3 = player_pos + Vector3(0, Config.EYE_HEIGHT, 0)
	var obstruction := _ray_obstruction(from, dir, camera_dist)
	if obstruction > 0.0:
		# 命中墙: 将相机拉回到墙表面内侧 (留 0.15 余量避免近剪切面穿墙)
		return from + dir * (obstruction - 0.15)
	return camera_pos

## 射线-AABB 相交检测 (slab method): 返回射线穿过的最近距离, 无碰撞返回 -1。
func _ray_obstruction(from: Vector3, dir: Vector3, max_dist: float) -> float:
	var obstacles: Array = _state.store.get("obstacles", [])
	var obstruction := -1.0

	for o in obstacles:
		var mesh: MeshInstance3D = o.get("mesh")
		if mesh == null:
			continue
		var box_pos: Vector3 = mesh.position
		var box_half: Vector3 = o.get("half", Vector3.ZERO)

		var t_min := 0.0
		var t_max := max_dist
		var hit := true

		for axis in 3:
			var origin: float = [from.x, from.y, from.z][axis]
			var direction: float = [dir.x, dir.y, dir.z][axis]
			var box_min: float = [box_pos.x, box_pos.y, box_pos.z][axis] - [box_half.x, box_half.y, box_half.z][axis]
			var box_max: float = [box_pos.x, box_pos.y, box_pos.z][axis] + [box_half.x, box_half.y, box_half.z][axis]

			if absf(direction) < 1e-8:
				# 射线平行于该轴: origin 在 slab 外则永远不相交 (跳过此盒)
				if origin < box_min or origin > box_max:
					hit = false
					break
			else:
				var inv_dir := 1.0 / direction
				var t1 := (box_min - origin) * inv_dir
				var t2 := (box_max - origin) * inv_dir
				if t1 > t2:
					var temp := t1
					t1 = t2
					t2 = temp
				t_min = maxf(t_min, t1)
				t_max = minf(t_max, t2)

				if t_min > t_max:
					hit = false
					break

		if hit and t_min <= t_max and t_min >= 0.0:
			obstruction = t_min
			break

	return obstruction

## 本地角色模型驱动 (第三人称): 位置/朝向直接跟随本地玩家状态, 动画由预测速度驱动。
## 第一人称下隐藏 (视角模型已接管画面), 避免相机穿进身体内部。
func _update_local_avatar(my_id: String, players: Dictionary, now: float, delta: float) -> void:
	if my_id.is_empty() or not players.has(my_id):
		return
	var pm: Dictionary = players[my_id]
	var group: Node3D = pm.get("group")
	if group == null:
		return

	# 自己的 ID 标签不在自己头顶显示
	var lbl: Node3D = pm.get("label")
	if lbl:
		lbl.visible = false

	if _view_mode == Config.VIEW_MODE_FIRST:
		if group.visible:
			group.visible = false
		return

	if not group.visible:
		group.visible = true

	# ---- 位置: 直接跟随本地预测位置 (渲染插值 + 平滑校正偏移) ----
	var lpos: Vector3 = _state.store.get("localPos", Vector3.ZERO)
	group.position = lpos

	# ---- 朝向: 直接跟随 yaw (角色朝 -Z, 与相机同一约定) ----
	var yaw := 0.0
	if _state.session:
		yaw = float(_state.session.get("yaw", 0.0))
	group.rotation.y = yaw

	# ---- 动画: 本地预测速度驱动骨骼 (走/跑/跳/落地/待机) ----
	var h_speed := Vector2(_vel.x, _vel.z).length()
	var speed_norm := clampf(h_speed / Config.MOVE_SPEED, 0.0, 1.0)
	var vel_y: float = _pred_vy
	var on_ground := _on_ground

	var rig: Dictionary = pm.get("rig", {})
	if rig.is_empty():
		return
	SkeletalAvatar.animate(rig, {
		"speed_norm": speed_norm,
		"on_ground": on_ground,
		"vel_y": vel_y,
		"time": now,
	}, delta)

func _update_player_models_delta(delta: float) -> void:
	var players = _state.store.get("players", {})
	var my_id := _my_id()
	var camera: Camera3D = _scene_builder.get_camera()
	if camera == null:
		return

	var now := Time.get_ticks_msec() / 1000.0

	# 本地角色模型 (第三人称下可见, 由本地预测状态驱动)
	_update_local_avatar(my_id, players, now, delta)

	# 清理已离开玩家的快照缓冲
	var stale: Array = []
	for uid in _remote_buffers.keys():
		if not players.has(uid):
			stale.append(uid)
	for uid in stale:
		_remote_buffers.erase(uid)
		_remote_anim.erase(uid)

	var render_time_ready := _server_clock_valid
	var render_time := 0
	if render_time_ready:
		render_time = int(current_render_server_time())

	for uid in players.keys():
		if uid == my_id:
			continue
		var pm = players[uid]
		if pm.get("group") == null:
			continue
		var group: Node3D = pm.get("group")

		var buf: Motion.SnapshotBuffer = _remote_buffers.get(uid)
		if buf == null:
			continue
		if not render_time_ready:
			continue

		var sampled: Dictionary = buf.sample(render_time, _ground_y())
		if sampled.is_empty():
			continue

		var interp_pos: Vector3 = sampled["pos"]
		if buf.force_snap:
			# 首次出现/传送/重生/睡觉: 直接落位
			group.position = interp_pos
			buf.force_snap = false
		else:
			# 与 HTML 版一致: 用服务器最新位置 y 作为 XZ 碰撞判定的脚底高度, 避免插值过程中高度过渡误判
			var ref_y = null
			var target_pos = pm.get("target_pos", null)
			if typeof(target_pos) == TYPE_VECTOR3:
				ref_y = (target_pos as Vector3).y
			group.position = _collide(interp_pos, ref_y)

		# ---- 朝向: 直接使用服务器同步 yaw (按快照最短弧插值), 静止转向也能同步, 不依赖移动方向 ----
		group.rotation.y = float(sampled.get("yaw", 0.0))

		# ---- 动画驱动: 从插值位置差分推导移动状态, 驱动骨骼动画 ----
		_update_remote_avatar_anim(uid, pm, group.position, now, delta)

		# 墙体遮挡: 视线被建筑挡住时隐藏敌人, 防止"隔墙透视"
		if camera:
			var eye_pos = camera.global_position
			var source: Vector3 = group.global_position + Vector3(0, 1.8, 0)
			var direction: Vector3 = (source - eye_pos).normalized()
			var target_dist = (source - eye_pos).length()

			if target_dist > 0.5:
				var wall_hits = _ray_intersects_obstacles(eye_pos, direction, target_dist - 0.2)
				group.visible = not wall_hits

## 远端玩家动画: 从插值位置差分直接推导速度/着地状态, 驱动程序化骨骼动画。
## 速度归一化到 MOVE_SPEED (0=静止, 1=满速); 着地判定基于当前位置下方是否有支撑面
## (地面或盒顶/楼顶, 容差 0.15), 站在建筑屋顶上时同样保持着地动画。
func _update_remote_avatar_anim(uid: String, pm: Dictionary, interp_pos: Vector3, now: float, delta: float) -> void:
	var anim: Dictionary = _remote_anim.get(uid, {})
	if anim.is_empty():
		anim = {"prev_pos": interp_pos, "prev_time": now, "speed": 0.0, "vel_y": 0.0}
		_remote_anim[uid] = anim

	# 从插值位置差分直接推导速度 (不经过额外平滑, 响应最快)
	var dt: float = now - float(anim.get("prev_time", now))
	if dt <= 0.0:
		dt = 1.0 / 60.0

	var prev_pos: Vector3 = anim.get("prev_pos", interp_pos)
	var vel: Vector3 = (interp_pos - prev_pos) / dt
	var h_speed: float = Vector2(vel.x, vel.z).length()
	var speed_norm: float = clampf(h_speed / Config.MOVE_SPEED, 0.0, 1.0)
	var vel_y: float = vel.y

	anim["speed"] = speed_norm
	anim["vel_y"] = vel_y
	anim["prev_pos"] = interp_pos
	anim["prev_time"] = now

	var on_ground: bool = _is_supported_at(interp_pos.x, interp_pos.y, interp_pos.z, 0.15)
	var rig: Dictionary = pm.get("rig", {})
	if rig.is_empty():
		return

	SkeletalAvatar.animate(rig, {
		"speed_norm": speed_norm,
		"on_ground": on_ground,
		"vel_y": vel_y,
		"time": now,
	}, delta)

func _get_vel_y() -> float:
	return _pred_vy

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
	# 构建角色模型 (骨骼系统: 关节层级 + 分段网格)
	var result: Dictionary = SkeletalAvatar.build(is_self, pid)

	var group: Node3D = result.get("group")

	if _scene and group:
		_scene.add_child(group)
		# 场景使用本地坐标 (x/z 已减去地图中心), 初始位置为本机原点;
		# 远端玩家的实际位置由状态同步的快照插值驱动。
		group.position = Vector3.ZERO

	return result
