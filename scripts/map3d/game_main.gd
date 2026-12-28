extends Node
# game_main.gd — orchestrator

const Config = preload("res://scripts/map3d/config.gd")
const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")
const ProtoAdapterScript = preload("res://scripts/map3d/proto_adapter.gd")
const StateScript = preload("res://scripts/map3d/state.gd")
const NetScript = preload("res://scripts/map3d/net.gd")
const PlayerControllerScript = preload("res://scripts/map3d/player_controller.gd")
const WorldBuilderScript = preload("res://scripts/map3d/world_builder.gd")
const WeaponsScript = preload("res://scripts/map3d/weapons.gd")
const InputManagerScript = preload("res://scripts/map3d/input_manager.gd")
const Map2DControllerScript = preload("res://scripts/map2d/map2d_controller.gd")

var _state: Node
var _net: Node
var _ui: Node
var _scene_builder: Node
var _player_controller: Node
var _world_builder: Node
var _weapons: Node
var _input_manager: Node
var _map2d: Node

var _disconnecting := false ## 手动断开已发起, 等待 on_close 清理 (防重复点击)
var _leave_pending := false ## LEAVE_REQ 已发出, 等待 LEAVE_RES 确认后才本地清理
var _disconnect_after_leave := false ## 在地图内断开: 先发 LEAVE_REQ, 确认/超时后关连接


var _rtt_timer: Timer

func _ready() -> void:
	_state = StateScript.new()
	_state.name = "State"
	add_child(_state)

	_net = NetScript.new()
	_net.name = "Net"
	add_child(_net)
	_net.init(_state)

	_scene_builder = get_node_or_null("SceneBuilder")
	if _scene_builder and _scene_builder.has_method("init"):
		_scene_builder.init(_state)

	# 注意: 必须先获取 _ui 引用, 再传给 world_builder/player_controller/weapons 的 init()
	_ui = get_node_or_null("HUD/Hud")
	if _ui:
		_ui.init(_net, _state)

	_world_builder = WorldBuilderScript.new()
	_world_builder.name = "WorldBuilder"
	add_child(_world_builder)
	_world_builder.init(self, _state, _scene_builder, _ui)

	_player_controller = PlayerControllerScript.new()
	_player_controller.name = "PlayerController"
	add_child(_player_controller)
	_player_controller.init(self, _state, _net, _scene_builder, _ui, _world_builder)
	if _ui and _ui.has_method("set_player_controller"):
		_ui.set_player_controller(_player_controller)

	_weapons = WeaponsScript.new()
	_weapons.name = "Weapons"
	add_child(_weapons)
	_weapons.init(self, _state, _net, _scene_builder, _ui)

	_input_manager = InputManagerScript.new()
	_input_manager.name = "InputManager"
	add_child(_input_manager)
	_input_manager.init(_state, _net, _weapons, _player_controller, _ui)

	_map2d = Map2DControllerScript.new()
	_map2d.name = "Map2D"
	add_child(_map2d)
	_map2d.init(_state, _net, _ui)

	_wire_hud()
	_register_message_handlers()
	_wire_net_callbacks()

	_rtt_timer = Timer.new()
	_rtt_timer.wait_time = Config.RTT_INTERVAL / 1000.0
	_rtt_timer.timeout.connect(_on_rtt_timer_timeout)
	add_child(_rtt_timer)
	_rtt_timer.start()

	if _ui:
		_ui.log("✓ AVANT FPS 已初始化 (地面 Y=" + str(_state.session.get("GROUND_Y")) + ")")

## 订阅 HudRoot 的用户意图信号: 表单与按钮归 ConsolePanel 所有,
## game_main 只处理网络动作 (与 UI 解耦)。
func _wire_hud() -> void:
	if not _ui:
		return
	_ui.connect_requested.connect(_on_connect_requested)
	_ui.login_requested.connect(_on_login_requested)
	_ui.enter_requested.connect(_on_enter_requested)
	_ui.enter2d_requested.connect(_on_enter2d_requested)
	_ui.create_user_requested.connect(_on_create_user_requested)
	_ui.disconnect_requested.connect(_on_disconnect_requested)
	_ui.leave_requested.connect(_on_leave_requested)
	_ui.leave2d_requested.connect(_on_leave2d_requested)

func _register_message_handlers() -> void:
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_LOGIN, _on_message_login)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_CREATE_USER, _on_message_create_user)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_CHAT, _on_message_chat)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_MAP3D_PONG, _on_message_pong)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_INIT_DATA, _on_message_init_data)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_STATE_DATA, _on_message_state_data)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_ENTER_RES, _on_message_enter_res)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_LEAVE_RES, _on_message_leave_res)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_MAP_DATA, _on_message_map_data)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_SLEEP, _on_message_sleep)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_MAP3D_SHOOT, _on_message_shoot)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_BULLET, _on_message_bullet)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_BULLET_WALL_HIT, _on_message_bullet_wall_hit)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_HIT_PLAYER, _on_message_hit_player)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_PLAYER_HURT, _on_message_player_hurt)
	# Map2D (HTML demo protocols 2003-2011), independent of 3D handlers.
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP_NOTIFY_INIT_DATA, _on_message_map2d_init_data)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP_NOTIFY_STATE_DATA, _on_message_map2d_state_data)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP_ENTER_RES, _on_message_map2d_enter_res)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP_LEAVE_RES, _on_message_map2d_leave_res)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_MAP_PONG, _on_message_map2d_pong)

func _wire_net_callbacks() -> void:
	_net.on_open(_on_net_open)
	_net.on_close(_on_net_close)
	_net.on_error(_on_net_error)
	_net.on_decode_fail(_on_net_decode_fail)
	_net.on_sent(_on_net_sent)

func _on_net_open() -> void:
	if _ui:
		_ui.log("✓ WS 已连接")
		_ui.set_conn("online")

func _on_net_close(code: int, reason: String) -> void:
	_disconnecting = false
	_leave_pending = false
	_disconnect_after_leave = false
	# 任意断开 (手动/服务器/异常) 都清地图与登录态: 换账号重新登录必须从干净状态起步。
	# 若当前已手动清理过, _exit_map_locally 幂等, 重复调用无副作用。
	_exit_map_locally(false)
	if _ui:
		_ui.log("✗ WS 断开 [%d] %s" % [code, reason])
		_ui.set_conn("offline")

func _on_net_error(err: String) -> void:
	if _ui:
		_ui.log("✗ WS 错误: %s" % err)
		_ui.set_conn("error")

func _on_net_decode_fail(err: String) -> void:
	if _ui:
		_ui.log("✗ 解包失败: %s" % err)

func _on_net_sent() -> void:
	if _ui:
		_ui.mark_seq()

func _on_connect_requested(url: String, user_id: String) -> void:
	if _net.is_socket_active():
		return
	_disconnecting = false
	if not user_id.is_empty() and _ui:
		_ui.update_user(user_id)
	if _ui:
		_ui.set_conn("connecting")
	if url.is_empty():
		if _ui:
			_ui.set_conn("error")
			_ui.log("✗ 连接失败: URL 不可为空")
		return
	_net.open(url)

func _on_login_requested(user_id: String, password: String) -> void:
	if not _net.is_socket_connected():
		return
	if user_id.is_empty():
		_ui.log("✗ 登录失败: 用户名不可为空")
		return
	_ui.update_user(user_id)
	# 版本由发行定版 (Config.CLIENT_VERSION), 不取任何用户输入。
	var msg := {
		"userId": user_id,
		"password": password,
		"version": Config.CLIENT_VERSION,
	}
	_net.send("ProtoCSReqLogin", msg, ProtoCmdScript.ProtoCmd.CS_REQ_LOGIN)

func _on_enter_requested(map_id_text: String) -> void:
	if Config.DEBUG_LOG:
		print("[EnterMap] ▶ 点击了'进入3D地图'按钮")
	
	if _net == null:
		push_error("[EnterMap] ✗ _net 为 null, 无法发送消息")
		return
	
	var self_id = _state.session.get("selfId")
	if Config.DEBUG_LOG:
		print("[EnterMap] 检查登录状态, selfId=" + str(self_id))
	if self_id == null:
		if Config.DEBUG_LOG:
			print("[EnterMap] ✗ 尚未登录 (selfId 为 null)")
		return
	
	if Config.DEBUG_LOG:
		print("[EnterMap] ✓ 已登录, selfId=" + str(self_id))
	
	var map_id := 4
	if Config.DEBUG_LOG:
		print("[EnterMap] 地图 ID 输入: '" + map_id_text + "'")
	if map_id_text.is_empty():
		if Config.DEBUG_LOG:
			print("[EnterMap] ✗ 地图 ID 不可为空")
		return
	if not map_id_text.is_valid_int():
		if Config.DEBUG_LOG:
			print("[EnterMap] ✗ 地图 ID 必须为整数, 但得到: '" + map_id_text + "'")
		return
	map_id = map_id_text.to_int()
	if Config.DEBUG_LOG:
		print("[EnterMap] 地图 ID  来自输入: '" + map_id_text + "' → " + str(map_id))
	
	if Config.DEBUG_LOG:
		print("[EnterMap] → 发送进入地图请求: mapId=" + str(map_id))
	_state.session["map_mode"] = "3d"
	if _player_controller and _player_controller.has_method("prepare_enter_map"):
		_player_controller.prepare_enter_map()
	var msg := {
		"mapId": map_id,
	}
	_net.send("ProtoCSMap3DEnterReq", msg, ProtoCmdScript.ProtoCmd.CS_MAP3D_ENTER_REQ)

## 是否已在地图内或正在进入 (ENTER_REQ 已发出, INIT/ENTER_RES 尚未确认)。
## 进入窗口期 map_mode 已置位、entered_map 尚未置位, 此时离开/断开同样要发 LEAVE_REQ。
func _in_map_or_entering() -> bool:
	return bool(_state.session.get("entered_map", false)) or str(_state.session.get("map_mode", "")) != ""

## 进入 2D 地图 (HTML demo 协议): 复用同一登录态, 表单地图 ID 留空时默认 2。
func _on_enter2d_requested(map_id_text: String) -> void:
	if not _net.is_socket_connected() or _state.session.get("selfId") == null:
		if _ui:
			_ui.log("✗ 进入 2D 地图失败: 尚未登录")
		return
	if _in_map_or_entering():
		if _ui:
			_ui.log("✗ 已在地图内, 请先离开当前地图")
		return
	var map_id := 2 # HTML demo 默认 mapId=2
	if not map_id_text.is_empty():
		if not map_id_text.is_valid_int():
			if _ui:
				_ui.log("✗ 地图 ID 必须为整数")
			return
		map_id = map_id_text.to_int()
	if _scene_builder:
		_scene_builder.visible = false # 2D 视图不遮挡 3D 场景层
	_map2d.enter(map_id)

func _on_create_user_requested(user_id: String, password: String) -> void:
	if not _net.is_socket_connected() or user_id.is_empty() or password.is_empty():
		return
	var msg := {
		"userId": user_id,
		"password": password,
	}
	_net.send("ProtoCSReqCreateUser", msg, ProtoCmdScript.ProtoCmd.CS_REQ_CREATE_USER)

## 手动断开连接: 允许改 userId/password 换账号重新登录。
## 在地图内时先发 LEAVE_REQ (best-effort), 等确认或 1.5s 超时后再关连接,
## 避免直接断开时服务器仍认为玩家在图内; 不在地图内直接关连接。
## 本地状态清理统一交给 _on_net_close (close 后 _poll 触发一次), 保证单点清理。
func _on_disconnect_requested() -> void:
	if _disconnecting or not _net.is_socket_active():
		return
	_disconnecting = true
	if _ui:
		_ui.log("正在断开连接…")
	if _in_map_or_entering():
		_disconnect_after_leave = true
		# 断开是内部流程 (非控制台按钮): 按当前模式发对应 LEAVE_REQ。
		if str(_state.session.get("map_mode", "")) == "2d":
			_request_leave_2d()
		else:
			_request_leave_3d()
		# LEAVE_RES 未到达的兜底: 超时后强制关连接 (on_close 完成清理)。
		get_tree().create_timer(1.5).timeout.connect(func() -> void:
			if _disconnect_after_leave and _net.is_socket_connected():
				_disconnect_after_leave = false
				_net.close()
		)
		return
	_net.close()

## 手动离开 3D 地图 (CS_MAP3D_LEAVE_REQ; 仍保持连接与登录态, 可直接再进地图或换地图)。
## 等 LEAVE_RES 确认后才本地清理; 若连接先断开, _on_net_close 会完成清理。
## 与 2D 离开 (CS_MAP_LEAVE_REQ) 是两个独立协议, 不共用入口, 仅在 3D 模式下可用。
func _on_leave_requested() -> void:
	if not _net.is_socket_connected():
		return
	if str(_state.session.get("map_mode", "")) != "3d":
		if _ui:
			_ui.log("✗ 离开失败: 当前不在 3D 地图中")
		return
	_request_leave_3d()

## 手动离开 2D 地图 (CS_MAP_LEAVE_REQ; 仍保持连接与登录态, 可直接再进地图或换地图)。
## 等 LEAVE_RES 确认后才本地清理; 若连接先断开, _on_net_close 会完成清理。
func _on_leave2d_requested() -> void:
	if not _net.is_socket_connected():
		return
	if str(_state.session.get("map_mode", "")) != "2d":
		if _ui:
			_ui.log("✗ 离开失败: 当前不在 2D 地图中")
		return
	_request_leave_2d()

## 发送 3D 离开请求。ProtoCSMap3DLeaveReq 仅含可选 int32 nothing, 发送 0 即可。
func _request_leave_3d() -> void:
	if _leave_pending:
		return
	_leave_pending = true
	_net.send("ProtoCSMap3DLeaveReq", {"nothing": 0}, ProtoCmdScript.ProtoCmd.CS_MAP3D_LEAVE_REQ)
	_after_leave_sent("3D")

## 发送 2D 离开请求。ProtoCSMapLeaveReq 仅含可选 int32 nothing, 发送 0 即可。
func _request_leave_2d() -> void:
	if _leave_pending:
		return
	_leave_pending = true
	_map2d.request_leave()
	_after_leave_sent("2D")

## 离开请求已发出后的公共收尾: 提示与确认超时兜底 (不本地清理)。
func _after_leave_sent(label: String) -> void:
	if _disconnect_after_leave:
		return
	if _ui:
		_ui.log("正在离开 %s 地图…" % label)
	# 确认丢失时不本地清理 (服务器仍可能认为在图内), 只解除等待并提示。
	get_tree().create_timer(3.0).timeout.connect(func() -> void:
		if _leave_pending and not _disconnect_after_leave:
			_leave_pending = false
			if _ui:
				_ui.log("✗ 离开确认超时: 服务器未回 LEAVE_RES, 请重试或手动断开")
	)

## 离开地图响应: ret==0 才本地清理; 在地图内断开时无论结果都关连接。
func _on_message_leave_res(_cmd: int, payload: PackedByteArray) -> void:
	var was_disconnect := _disconnect_after_leave
	_leave_pending = false
	_disconnect_after_leave = false
	var data := _decode_message(payload, "ProtoCSMap3DLeaveRes")
	var ret := int(data.get("ret", -1)) if not data.is_empty() else -1
	if was_disconnect:
		# on_close 会统一清理 (含登录态), 此处直接关连接。
		_net.close()
		return
	if ret == 0:
		_exit_map_locally(true)
		if _ui:
			_ui.log("✓ 已离开 3D 地图")
			_ui.set_console(true)
	else:
		if _ui:
			_ui.log("✗ 离开地图失败: ret=%d" % ret)

## 本地退出地图状态 (幂等): 清预测/远端/地图/特效, entered_map=false。
## keep_login=true 时保留 selfId (离开地图可再进); false 时连登录态一并清 (断开/连接丢失)。
func _exit_map_locally(keep_login: bool) -> void:
	if _player_controller and _player_controller.has_method("exit_map"):
		_player_controller.exit_map()
	# 角色网格: 遍历副本, 已 queue_free 的节点不再重复释放。
	var players: Dictionary = _state.store.get("players", {})
	for pid in players.keys():
		var pm: Dictionary = players[pid]
		var group = pm.get("group")
		if group and is_instance_valid(group):
			group.queue_free()
	_state.store["players"] = {}
	_state.store["bullets"] = {}
	_state.store["localPos"] = Vector3.ZERO
	_state.store["serverPos"] = Vector3.ZERO
	_state.store["coordOffset"] = {"x": 0.0, "y": 0.0, "z": 0.0}
	_state.store["driftBuf"] = []
	_state.store["dmgNums"] = []
	if _world_builder and _world_builder.has_method("clear_map"):
		_world_builder.clear_map()
	if _weapons and _weapons.has_method("clear_all"):
		_weapons.clear_all()
	if _map2d and _map2d.has_method("exit_locally"):
		_map2d.exit_locally()
	if _scene_builder:
		_scene_builder.visible = true
	_state.session["entered_map"] = false
	_state.session["map_mode"] = ""
	_state.session["selfSleeping"] = false
	_state.session["selfSleepBedId"] = null
	_state.session["firing"] = false
	_state.session["chatOpen"] = false
	_state.session["offsetReady"] = false
	_state.session["lastSeq"] = 0
	_state.session["rtt"] = -1
	_state.session["GROUND_Y"] = Config.GROUND_Y_DEFAULT
	if not keep_login:
		_state.session["selfId"] = null
		_state.session["userId"] = ""
		_state.session["current_id"] = ""
	if _ui and _ui.has_method("reset_telemetry"):
		_ui.reset_telemetry()
	if _ui and _ui.has_method("update_sleep_ui"):
		_ui.update_sleep_ui(false)

func _on_message_login(_cmd: int, payload: PackedByteArray) -> void:
	if Config.DEBUG_LOG:
		print("[Login] 收到登录响应, payload 长度: " + str(payload.size()))
	
	var data := _decode_message(payload, "ProtoCSResLogin")
	if Config.DEBUG_LOG:
		print("[Login] 解码后的数据: " + str(data))
	
	if data.is_empty():
		print("[Login] ✗ 登录失败: 解码失败")
		return

	var ret := int(data.get("ret"))
	if Config.DEBUG_LOG:
		print("[Login] 返回码 ret=" + str(ret))
	
	if ret != 0:
		if Config.DEBUG_LOG:
			print("[Login] ✗ 登录失败: ret=" + str(ret))
		if _ui:
			if ret == Config.ERR_CLIENT_VERSION_MISMATCH:
				_ui.log("✗ 登录失败: 客户端版本不匹配 (当前版本 %s, 请升级客户端)" % Config.CLIENT_VERSION)
			else:
				_ui.log("✗ 登录失败: ret=%d" % ret)
		return

	var sid := str(data.get("sessionId"))
	if Config.DEBUG_LOG:
		print("[Login] 原始 sessionId: '" + sid + "'")
	
	if sid.is_empty() or sid == "—":
		if Config.DEBUG_LOG:
			print("[Login] ✗ 登录失败: 未获取到 sessionId (为空或为 '—')")
		_ui.set_conn("error")
		return

	if Config.DEBUG_LOG:
		print("[Login] ✓ 成功获取 sessionId: " + sid)
		print("[Login] 更新状态: selfId=" + sid)
	
	_state.session["selfId"] = sid
	_state.session["userId"] = _ui.console_user_id() if _ui and _ui.has_method("console_user_id") else ""
	
	if Config.DEBUG_LOG:
		print("[Login] 状态已更新, 当前 selfId=" + str(_state.session.get("selfId")) + ", userId=" + str(_state.session.get("userId")))
		print("[Login] 登录处理完毕, 输出请求: " + str(data))
	
	_ui.log("✓ 登录成功, sessionId=" + sid)
	_ui.set_conn("online")
	_ui.update_user(sid)

func _on_message_create_user(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSResCreateUser")
	if data.is_empty():
		_ui.log("✗ 注册失败: 解码失败")
		return

	var ret := int(data.get("ret"))
	if ret != 0:
		_ui.log("✗ 注册失败: ret=%d" % ret)
		return

	var user_id := str(data.get("userId"))
	if user_id.is_empty() or user_id == "—":
		_ui.log("✓ 注册成功, 但未获取到 userId")
		return

	_ui.log("✓ 注册成功, userId=" + user_id)

func _on_message_chat(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyChat")
	if data.is_empty():
		_ui.log("✗ 聊天失败: 解码失败")
		return

	var sender_id := str(data.get("senderId"))
	var msg := str(data.get("msg"))
	if sender_id == "—" or msg == "—":
		return

	_ui.add_chat_line(sender_id, msg)

func _on_message_pong(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSResMap3DPong")
	if data.is_empty():
		return

	# rtt 为客户端时钟的往返 elapsed, 不是 serverTime - clientTime
	var client_time := int(data.get("clientTime"))
	var rtt := Time.get_ticks_msec() - client_time
	if rtt < 0:
		return

	if rtt < 60000:
		_ui.update_rtt(rtt)

func _on_rtt_timer_timeout() -> void:
	if not _net.is_socket_connected():
		return

	if not _state.session.get("entered_map", false):
		return

	# 注意: lastSeq 由固定步预测 tick 独占递增 (输入 seq 即服务器 ack 确认号),
	# 心跳不得改动 lastSeq, 否则会跳过输入序号并破坏预测回滚。
	var msg := {
		"clientTime": Time.get_ticks_msec(),
	}
	if str(_state.session.get("map_mode", "")) == "2d":
		_net.send("ProtoCSReqMapPing", {"clientTime": Time.get_ticks_msec()}, ProtoCmdScript.ProtoCmd.CS_REQ_MAP_PING)
		return
	_net.send("ProtoCSReqMap3DPing", msg, ProtoCmdScript.ProtoCmd.CS_REQ_MAP3D_PING)

func _on_message_init_data(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyInitData")
	if data.is_empty():
		return

	# 服务器坐标/尺寸协议: 出生点绝对坐标×1000; 地图尺寸为绝对尺寸。
	# 首次收到位置时检测坐标基准: 服务器返回绝对坐标(约 500000)则建立本地偏移。
	# 注意: 玩家可能出生在环状防重叠偏移点上(不等于地图中心), 此处只是临时锚点,
	# MAP_DATA 下发地图中心绝对坐标后会重新校准并平移已放置的位置。
	# y 锚点取出生点高度(= 服务器地面绝对高度), 本地地面即 0。
	var world_x: float = float(data.get("x", 0)) / float(Config.MAP_DATA_SCALE)
	var world_y: float = float(data.get("y", 0)) / float(Config.MAP_DATA_SCALE)
	var world_z: float = float(data.get("z", 0)) / float(Config.MAP_DATA_SCALE)

	_state.session["mapSize"] = Vector3(
		float(data.get("xSize", 0)),
		float(data.get("ySize", 0)),
		float(data.get("zSize", 0)))

	if not _state.session.get("offsetReady", false) and (abs(world_x) > 10000 or abs(world_z) > 10000):
		var coord_offset = _state.store.get("coordOffset", {"x": 0.0, "y": 0.0, "z": 0.0})
		coord_offset.x = world_x
		coord_offset.y = world_y
		coord_offset.z = world_z
		_state.store["coordOffset"] = coord_offset
		_state.session["offsetReady"] = true
		if _ui:
			_ui.log("✓ 坐标预校准(出生点锚点): (" + str(world_x) + "," + str(world_y) + "," + str(world_z) + ")→(0,0,0), 等待地图中心精确校准")

	var coord_offset_now = _state.store.get("coordOffset", {"x": 0.0, "y": 0.0, "z": 0.0})
	var local_pos = _state.store.get("localPos", Vector3.ZERO)
	local_pos.x = world_x - coord_offset_now.get("x", 0.0)
	local_pos.y = world_y - coord_offset_now.get("y", 0.0)
	local_pos.z = world_z - coord_offset_now.get("z", 0.0)
	_state.store["localPos"] = local_pos

	var server_pos = _state.store.get("serverPos", Vector3.ZERO)
	server_pos = local_pos
	_state.store["serverPos"] = server_pos

	_state.session["selfId"] = str(data.get("userId", ""))
	_state.session["entered_map"] = true
	_state.session["current_id"] = str(data.get("userId", ""))
	_state.session["selfSleeping"] = false
	_state.session["selfSleepBedId"] = null

	var players = _state.store.get("players", {})
	var my_id = _my_id()
	if not players.has(my_id):
		if _player_controller:
			var pm = _player_controller.create_player_mesh(true, my_id)
			players[my_id] = pm

	if players.has(my_id):
		var pm = players[my_id]
		if pm.get("group") and is_instance_valid(pm["group"]):
			pm["group"].position = local_pos
		if pm.get("prev_pos") != null:
			pm["prev_pos"] = local_pos
		if pm.get("target_pos") != null:
			pm["target_pos"] = local_pos

	# 重置本地预测基线 (lastSeq 归零, 与服务器新玩家 lastSeq=0 对齐)
	if _player_controller and _player_controller.has_method("reset_prediction"):
		_player_controller.reset_prediction(local_pos)

	if _world_builder:
		_world_builder.build_map_from_server(data)

func _on_message_state_data(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyStateData")
	if data.is_empty():
		return

	# players 是 repeated ProtoMap3DPlayerPayload, 解码后为消息对象数组,
	# 字段必须通过 get_<name>() 读取 (消息对象内部 data 以 tag 整数为键, 用字段名下标取不到值)。
	var players_data = data.get("players", [])
	var local_player_id := _my_id()
	var players: Dictionary = _state.store.get("players", {})
	var offset_ready: bool = _state.session.get("offsetReady", false)
	var coord_offset: Dictionary = _state.store.get("coordOffset", {"x": 0.0, "y": 0.0, "z": 0.0})
	var server_time := int(data.get("serverTime", 0))
	var scale := float(Config.MAP_DATA_SCALE)

	# 服务器时间样本 → 远端玩家快照插值的服务器时间轴
	if _player_controller and _player_controller.has_method("update_server_clock"):
		_player_controller.update_server_clock(server_time)

	if _ui:
		_ui.update_online(players_data.size())

	var current_ids := []
	for p in players_data:
		var pd := _player_payload_to_dict(p)
		var pid := str(pd.get("userId", ""))
		if pid.is_empty():
			continue
		current_ids.append(pid)

		# 协议坐标/速度均为 ×1000 整数, 还原为世界单位
		var world_x := float(pd.get("x", 0)) / scale
		var world_y := float(pd.get("y", 0)) / scale
		var world_z := float(pd.get("z", 0)) / scale
		var vx := float(pd.get("vX", 0)) / scale
		var vy := float(pd.get("vY", 0)) / scale
		var vz := float(pd.get("vZ", 0)) / scale
		# 角色朝向 (弧度): 输入/状态同步与服务器统一为 ×ANGLE_DATA_SCALE 量化
		var yaw := float(pd.get("yaw", 0)) / float(Config.ANGLE_DATA_SCALE)
		var pitch := float(pd.get("pitch", 0)) / float(Config.ANGLE_DATA_SCALE)
		var hp := int(pd.get("hp", 200))
		var max_hp := int(pd.get("maxHp", 200))

		# 服务器绝对坐标 → 本地坐标 (x/z 减去地图中心, y 减去地面绝对高度)
		var local_pos := Vector3(world_x, world_y, world_z)
		if offset_ready:
			local_pos.x = world_x - float(coord_offset.get("x", 0.0))
			local_pos.y = world_y - float(coord_offset.get("y", 0.0))
			local_pos.z = world_z - float(coord_offset.get("z", 0.0))

		var is_local := pid == local_player_id

		# 服务器只下发视野内玩家; 本地玩家模型也可能尚未创建 (例如 INIT_DATA 丢失)。
		if not players.has(pid):
			if _player_controller == null:
				continue
			var new_pm: Dictionary = _player_controller.create_player_mesh(is_local, pid)
			players[pid] = new_pm
			# 首次出现直接落到同步位置, 避免从原点滑过来/闪现。
			var new_group = new_pm.get("group")
			if new_group and is_instance_valid(new_group):
				new_group.position = local_pos

		if is_local:
			# 本地玩家: serverPos 为服务器权威位置; 位置本身由本地确定性预测推进。
			_state.store["serverPos"] = local_pos
			if not _state.session.get("selfSleeping", false) and _player_controller:
				if _player_controller.has_method("reconcile_self"):
					_player_controller.reconcile_self(local_pos, vy, int(pd.get("lastSeq", 0)))

			var old_hp := int(_state.session.get("myHp", 0))
			_state.session["myHp"] = hp
			_state.session["myMaxHp"] = max_hp

			if _ui:
				_ui.update_hp_ui()

			if old_hp > 0 and hp == 0:
				_state.session["deaths"] = int(_state.session.get("deaths", 0)) + 1
				if _ui:
					_ui.killfeed("你已阵亡")
		else:
			var pm: Dictionary = players[pid]
			pm["target_pos"] = local_pos
			if _player_controller and _player_controller.has_method("push_remote_state"):
				_player_controller.push_remote_state(pid, server_time, local_pos, Vector3(vx, vy, vz), yaw, pitch)

			var old_hp := int(pm.get("hp", 0))
			pm["hp"] = hp
			pm["max_hp"] = max_hp

			if old_hp > 0 and hp == 0:
				_state.session["kills"] = int(_state.session.get("kills", 0)) + 1
				if _ui:
					_ui.killfeed("你击杀了 " + pid)

	_state.store["players"] = players

	# 服务器只同步视野内玩家, 不在列表中的其他玩家即离开视野/离开地图。
	var to_remove := []
	for pid in players.keys():
		if not current_ids.has(pid) and pid != local_player_id:
			to_remove.append(pid)

	for pid in to_remove:
		var pm: Dictionary = players[pid]
		if pm.get("group") and is_instance_valid(pm["group"]):
			pm["group"].queue_free()
		players.erase(pid)
	_state.store["players"] = players

## 状态同步中的单个玩家条目 → 字段字典 (兼容 protobuf 消息对象与普通字典)。
## ProtoMap3DPlayerPayload 的 data 字典以 tag 整数为键, 必须通过 get_<field>() 取字段值。
func _player_payload_to_dict(p) -> Dictionary:
	if p is Dictionary:
		return p
	var result := {}
	if p == null:
		return result
	for field in ["userId", "x", "y", "z", "vX", "vY", "vZ", "lastSeq", "lastClientTime", "hp", "maxHp", "yaw", "pitch"]:
		var getter := "get_" + str(field)
		if p.has_method(getter):
			result[field] = p.call(getter)
	return result

func _my_id() -> String:
	return str(_state.session.get("selfId", ""))

## 进入地图结果
func _on_message_enter_res(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DEnterRes")
	if data.is_empty():
		return
	var ret := int(data.get("ret", 0))
	if ret == 0:
		_state.session["entered_map"] = true
		if _player_controller:
			_player_controller.start_input_timer()
		if _ui:
			_ui.update_map(int(data.get("mapId", 0)))
			_ui.set_console(false)
		# 进入地图后锁定鼠标, 开启 FPS 视角控制
		if _input_manager and _input_manager.has_method("enter_game"):
			_input_manager.enter_game()
	else:
		if _ui:
			var extra := "(地图人数已满)" if ret == 1005 else ""
			_ui.log("✗ 进入地图失败: ret=%d%s" % [ret, extra])

func _on_message_map_data(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyMapData")
	if data.is_empty():
		return

	# 用服务器下发的地图中心绝对坐标精确校准本地原点。
	# INIT_DATA 的锚点是玩家自己的出生点(环状防重叠, 可能偏离中心最多约 14 单位),
	# 这里重新锚定到地图中心, 并按锚点差平移所有已放置的位置(人物/子弹), 保证与服务器坐标一致。
	var center_x: float = float(data.get("centerX", 0))
	var center_z: float = float(data.get("centerZ", 0))

	if abs(center_x) > 10000 or abs(center_z) > 10000:
		var coord_offset = _state.store.get("coordOffset", {"x": 0.0, "z": 0.0})
		var old_offset_x: float = coord_offset.x
		var old_offset_z: float = coord_offset.z
		var dx: float = center_x - old_offset_x
		var dz: float = center_z - old_offset_z

		coord_offset.x = center_x
		coord_offset.z = center_z
		_state.store["coordOffset"] = coord_offset
		_state.session["offsetReady"] = true

		if dx != 0 or dz != 0:
			var local_pos = _state.store.get("localPos", Vector3.ZERO)
			local_pos.x -= dx
			local_pos.z -= dz
			_state.store["localPos"] = local_pos

			var server_pos = _state.store.get("serverPos", Vector3.ZERO)
			server_pos.x -= dx
			server_pos.z -= dz
			_state.store["serverPos"] = server_pos

			var players = _state.store.get("players", {})
			for pid in players.keys():
				var pm = players[pid]
				if pm.get("group") and is_instance_valid(pm["group"]):
					var group_pos = pm["group"].position
					group_pos.x -= dx
					group_pos.z -= dz
				if pm.get("prev_pos") != null:
					pm["prev_pos"].x -= dx
					pm["prev_pos"].z -= dz
				if pm.get("target_pos") != null:
					pm["target_pos"].x -= dx
					pm["target_pos"].z -= dz

			# 本地预测位置与远端快照缓冲同步平移 (与服务器本地坐标基准保持一致)
			if _player_controller and _player_controller.has_method("shift_world"):
				_player_controller.shift_world(dx, dz)

			if _ui:
				_ui.log("✓ 坐标校准(地图中心): (" + str(center_x) + "," + str(center_z) + ")→(0,0), 平移已放置位置 (" + str(-dx) + "," + str(-dz) + ")")

	if _world_builder:
		_world_builder.build_map_from_server(data)

func _on_message_sleep(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifySleep")
	if data.is_empty():
		return

	var bed_id = str(data.get("bedId", ""))
	var user_id = str(data.get("userId", ""))
	var sleeping = bool(data.get("sleeping", false))

	if _world_builder:
		_world_builder.set_bed_sleeper(bed_id, user_id if sleeping else null)

	# NOTIFY_SLEEP 坐标: 绝对坐标×1000 (上床与下床都携带当前权威位置)
	var scale := float(Config.MAP_DATA_SCALE)
	var raw_x: float = float(data.get("x", 0)) / scale
	var raw_y: float = float(data.get("y", 0)) / scale
	var raw_z: float = float(data.get("z", 0)) / scale
	var local_pos := Vector3(raw_x, raw_y, raw_z)
	if _state.session.get("offsetReady", false):
		local_pos = _loc(raw_x, raw_y, raw_z)

	if user_id == _my_id() or user_id == _state.session.get("selfId", null):
		var will_sleep = sleeping
		_state.session["selfSleeping"] = will_sleep
		_state.session["selfSleepBedId"] = bed_id if will_sleep else null

		if _player_controller and _player_controller.has_method("on_self_sleep"):
			_player_controller.on_self_sleep(will_sleep, local_pos)

		var players: Dictionary = _state.store.get("players", {})
		if players.has(user_id) and players[user_id].get("group") and is_instance_valid(players[user_id]["group"]):
			players[user_id]["group"].position = local_pos
		if players.has(user_id):
			if players[user_id].get("prev_pos") != null:
				players[user_id]["prev_pos"] = local_pos
			if players[user_id].get("target_pos") != null:
				players[user_id]["target_pos"] = local_pos

		if will_sleep:
			_state.store["localPos"] = local_pos
			_state.store["serverPos"] = local_pos
			var vel_y = _state.store.get("velY", {"v": 0.0})
			vel_y.v = 0.0
			_state.store["velY"] = vel_y
			_state.session["onGround"] = false
			if _scene_builder:
				var view_model = _scene_builder.get_view_model()
				if view_model:
					view_model.visible = false
			if _ui:
				_ui.update_sleep_ui(true)
		else:
			if _scene_builder:
				var view_model = _scene_builder.get_view_model()
				if view_model:
					view_model.visible = true
			if _ui:
				_ui.update_sleep_ui(false)
	else:
		var players: Dictionary = _state.store.get("players", {})
		if players.has(user_id):
			var pm: Dictionary = players[user_id]
			if pm.get("group") and is_instance_valid(pm["group"]):
				pm["group"].position = local_pos
			if pm.get("prev_pos") != null:
				pm["prev_pos"] = local_pos
			if pm.get("target_pos") != null:
				pm["target_pos"] = local_pos
		if _player_controller and _player_controller.has_method("snap_remote"):
			_player_controller.snap_remote(user_id, local_pos)

## 坐标转换: 服务器绝对坐标 → 本地坐标 (y 减去地面绝对高度)
func _loc(x: float, y: float, z: float) -> Vector3:
	if _state.session.get("offsetReady", false):
		var coord_offset = _state.store.get("coordOffset", {"x": 0.0, "y": 0.0, "z": 0.0})
		return Vector3(x - coord_offset.x, y - coord_offset.get("y", 0.0), z - coord_offset.z)
	return Vector3(x, y, z)

## 射击结果
## 注意: damage字段是子弹伤害(100), 不是击杀指示
## 击杀需通过状态同步追踪目标HP变化来判断
func _on_message_shoot(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSResMap3DShoot")
	if data.is_empty():
		return
	var ret := int(data.get("ret", 0))
	if ret != 0:
		if _ui:
			_ui.log("✗ 射击被拒绝: ret=%d" % ret)

## 子弹实体 (其他玩家视野中的子弹球)
## 自己的子弹: 服务器从眼睛前1m(身体半径)处生成, 第一人称下正好在准星/射线起点,
## 渲染子弹球会在屏幕中心留一个残留黄球; 自己的射击已有命中特效, 不再画球
func _on_message_bullet(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyBullet")
	if data.is_empty():
		return
	var shooter_id := str(data.get("shooterId", ""))
	var my_id := _my_id()
	if shooter_id == my_id:
		return
	var local_pos := _loc(
		float(data.get("x", 0)),
		float(data.get("y", 0)),
		float(data.get("z", 0))
	)
	var bullet := {
		"bulletId": str(data.get("bulletId", "")),
		"shooterId": shooter_id,
		"x": local_pos.x,
		"y": local_pos.y,
		"z": local_pos.z,
		"dirX": int(data.get("dirX", 0)),
		"dirY": int(data.get("dirY", 0)),
		"dirZ": int(data.get("dirZ", 0)),
		"lifeTime": int(data.get("lifeTime", 0)),
		"spawnTime": int(data.get("spawnTime", 0)),
	}
	if _weapons:
		_weapons.handle_bullet(bullet)

## 墙体火花
## 权威碰撞点在服务器计算; 本机射击已有本地即时特效,
## 服务器碰撞点用于其他玩家视角的墙体火花
func _on_message_bullet_wall_hit(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyBulletWallHit")
	if data.is_empty():
		return
	var raw_x := float(data.get("x", 0))
	var raw_y := float(data.get("y", 0))
	var raw_z := float(data.get("z", 0))
	var local_pos := _loc(raw_x, raw_y, raw_z)
	var shooter_id := str(data.get("shooterId", ""))
	var my_id := _my_id()
	if shooter_id != my_id and _weapons:
		_weapons.create_wall_impact(local_pos.x, local_pos.y, local_pos.z)
	var bullet_id := str(data.get("bulletId", ""))
	if _weapons:
		_weapons.cleanup_bullet(bullet_id)

## 命中玩家
func _on_message_hit_player(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyHitPlayer")
	if data.is_empty():
		return
	var target_x := float(data.get("targetX", 0))
	var target_y := float(data.get("targetY", 0))
	var target_z := float(data.get("targetZ", 0))
	var local_pos := _loc(target_x, target_y, target_z)
	var damage := int(data.get("damage", 0))
	var bullet_id := str(data.get("bulletId", ""))
	if _ui:
		_ui.killfeed("你被击中 → -%dHP" % damage)
	if _weapons:
		_weapons.create_hit_effect(local_pos.x, local_pos.y, local_pos.z)
		_weapons.cleanup_bullet(bullet_id)

## 玩家受伤
func _on_message_player_hurt(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyPlayerHurt")
	if data.is_empty():
		return
	var hurt_x := float(data.get("x", 0))
	var hurt_y := float(data.get("y", 0))
	var hurt_z := float(data.get("z", 0))
	var local_pos := _loc(hurt_x, hurt_y, hurt_z)
	var target_id := str(data.get("targetId", ""))
	var my_id := _my_id()
	var damage := int(data.get("damage", 0))
	var hp := int(data.get("hp", 0))
	var max_hp := int(data.get("maxHp", 0))

	# 只更新自己的 HP; 其他玩家的 HP 由 STATE_DATA 周期同步
	if target_id == my_id:
		_state.session["myHp"] = hp
		_state.session["myMaxHp"] = max_hp
		if _ui:
			_ui.update_hp_ui()
			_ui.flash_damage()
		if hp <= 0:
			_state.session["deaths"] = int(_state.session.get("deaths", 0)) + 1
			if _ui:
				_ui.killfeed("你已阵亡")

	var players: Dictionary = _state.store.get("players", {})
	if players.has(target_id):
		if _weapons:
			_weapons.show_damage_number(local_pos.x, local_pos.y + 3.0, local_pos.z, damage)

## ---- Map2D 处理器 (转发给 Map2D 控制器, 解码方式与 3D 一致) ----

func _on_message_map2d_init_data(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMapNotifyInitData")
	if not data.is_empty():
		_map2d.on_init_data(data)

func _on_message_map2d_state_data(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMapNotifyStateData")
	if data.is_empty():
		return
	var players := []
	for p in data.get("players", []):
		var d := {}
		for field in ["userId", "x", "y", "vX", "vY", "lastSeq", "lastClientTime"]:
			var getter: String = "get_" + str(field)
			if p.has_method(getter):
				d[field] = p.call(getter)
		players.append(d)
	data["players"] = players
	_map2d.on_state_data(data)

func _on_message_map2d_enter_res(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMapEnterRes")
	if not data.is_empty():
		_map2d.on_enter_res(data)

func _on_message_map2d_leave_res(_cmd: int, payload: PackedByteArray) -> void:
	var was_disconnect := _disconnect_after_leave
	_leave_pending = false
	_disconnect_after_leave = false
	if was_disconnect:
		_net.close() # on_close 统一清理
		return
	var data := _decode_message(payload, "ProtoCSMapLeaveRes")
	if data.is_empty():
		if _ui:
			_ui.log("✗ 离开 2D 地图失败: 解码失败")
		return
	var ret := int(data.get("ret", -1))
	if ret == 0:
		# 与 3D 统一: _exit_map_locally 内部会调用 _map2d.exit_locally 并恢复场景层。
		_exit_map_locally(true)
		if _ui:
			_ui.log("✓ 已离开 2D 地图")
			_ui.set_console(true)
	elif _ui:
		_ui.log("✗ 离开 2D 地图失败: ret=%d" % ret)

func _on_message_map2d_pong(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSResMapPong")
	if not data.is_empty():
		_map2d.on_pong(data)

func _decode_message(payload: PackedByteArray, type_name: String) -> Dictionary:
	if Config.DEBUG_LOG:
		print("[Decode] 开始解码消息, 类型: " + type_name + ", payload 长度: " + str(payload.size()))
	
	var adapter := _get_proto_adapter()
	if adapter == null:
		if Config.DEBUG_LOG:
			print("[Decode] ✗ 获取 adapter 失败")
		return {}

	if Config.DEBUG_LOG:
		print("[Decode] 调用 adapter.decode_message...")
	var message: Object = adapter.decode_message(payload, type_name)
	if message == null:
		if Config.DEBUG_LOG:
			print("[Decode] ✗ decode_message 返回 null")
		return {}

	var result := {}
	var data: Dictionary = message.get("data")
	for tag in data:
		var field = data[tag].field
		result[field.name] = field.value

	if Config.DEBUG_LOG:
		print("[Decode] 解码完成, 返回字典: " + str(result))
	return result

func _get_proto_adapter() -> RefCounted:
	if Config.DEBUG_LOG:
		print("[Adapter] 获取 ProtoAdapter 实例...")
	if _net and _net.has_method("get_proto_adapter"):
		var adapter = _net.get_proto_adapter()
		if Config.DEBUG_LOG:
			print("[Adapter] 获取到 adapter: " + str(adapter))
		return adapter
	if Config.DEBUG_LOG:
		print("[Adapter] ✗ _net 或 get_proto_adapter 方法不存在")
	return null
