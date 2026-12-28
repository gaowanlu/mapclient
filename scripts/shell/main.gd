extends Node
# shell/main.gd — 外壳: 只持有连接/登录态与 HUD, 不含任何玩法逻辑。
# 2D 与 3D 是两个独立的 PackedScene:
#   res://scenes/map2d/game.tscn   (Map2DController, 协议 2003-2011)
#   res://scenes/map3d/game.tscn   (Map3DGame, Map3D 协议)
# 点击进入时按需实例化对应场景, 注入共享的 State/Net/HUD 后调用其 enter();
# 离图后该场景自行 exit_locally() 清理, 再经 on_map_exited() 释放实例。
# 2D 与 3D 的协议注册、进/离图、输入、渲染均不互相调用。

const Config = preload("res://scripts/map3d/config.gd")
const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")
const StateScript = preload("res://scripts/map3d/state.gd")
const NetScript = preload("res://scripts/map3d/net.gd")

const MAP2D_SCENE := "res://scenes/map2d/game.tscn"
const MAP3D_SCENE := "res://scenes/map3d/game.tscn"

var _state: Node
var _net: Node
var _ui: Node
var _active_map: Node ## 当前已实例化的地图场景 (2D 或 3D, 互斥)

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
	_ui = get_node_or_null("HUD/Hud")
	if _ui:
		_ui.init(_net, _state)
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
	# 仅外壳级协议: 登录/注册。地图协议由各地图场景自注册。
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_LOGIN, _on_message_login)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_CREATE_USER, _on_message_create_user)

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
	# 任意断开都清地图与登录态: 换账号重新登录必须从干净状态起步。
	# 有活跃地图场景时由其 exit_locally(false) 清理并释放; 无则直接走通用收尾。
	if _active_map and is_instance_valid(_active_map):
		_active_map.exit_locally(false)
	else:
		on_map_exited(false)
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


func _on_enter_requested(map_id_text: String) -> void:
	if _net == null:
		push_error("[EnterMap] ✗ _net 为 null, 无法发送消息")
		return
	if _state.session.get("selfId") == null:
		if _ui:
			_ui.log("✗ 进入 3D 地图失败: 尚未登录")
		return
	if _in_map_or_entering():
		if _ui:
			_ui.log("✗ 已在地图内, 请先离开当前地图")
		return
	if map_id_text.is_empty():
		if _ui:
			_ui.log("✗ 地图 ID 不可为空")
		return
	if not map_id_text.is_valid_int():
		if _ui:
			_ui.log("✗ 地图 ID 必须为整数")
		return
	_load_map(MAP3D_SCENE, map_id_text.to_int())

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
	_load_map(MAP2D_SCENE, map_id)

## 实例化独立地图场景并交给它进图。同一时间只允许一个地图场景存在。
func _load_map(path: String, map_id: int) -> void:
	var packed := load(path) as PackedScene
	if packed == null:
		push_error("✗ 地图场景加载失败: " + path)
		if _ui:
			_ui.log("✗ 地图场景加载失败: " + path)
		return
	var instance := packed.instantiate()
	add_child(instance)
	_active_map = instance
	instance.setup(_state, _net, _ui, self)
	instance.enter(map_id)

func _in_map_or_entering() -> bool:
	return bool(_state.session.get("entered_map", false)) or str(_state.session.get("map_mode", "")) != ""

func _on_create_user_requested(user_id: String, password: String) -> void:
	if not _net.is_socket_connected() or user_id.is_empty() or password.is_empty():
		return
	var msg := {
		"userId": user_id,
		"password": password,
	}
	_net.send("ProtoCSReqCreateUser", msg, ProtoCmdScript.ProtoCmd.CS_REQ_CREATE_USER)

func _on_disconnect_requested() -> void:
	if _disconnecting or not _net.is_socket_active():
		return
	_disconnecting = true
	if _ui:
		_ui.log("正在断开连接…")
	if _in_map_or_entering():
		_disconnect_after_leave = true
		_request_leave_active()
		# LEAVE_RES 未到达的兜底: 超时后强制关连接 (on_close 完成清理)。
		get_tree().create_timer(1.5).timeout.connect(func() -> void:
			if _disconnect_after_leave and _net.is_socket_connected():
				_disconnect_after_leave = false
				_net.close()
		)
		return
	_net.close()

## 离开 3D 地图 (CS_MAP3D_LEAVE_REQ, 由 3D 场景发送)。
func _on_leave_requested() -> void:
	if not _net.is_socket_connected():
		return
	if str(_state.session.get("map_mode", "")) != "3d":
		if _ui:
			_ui.log("✗ 离开失败: 当前不在 3D 地图中")
		return
	_request_leave_active()

## 离开 2D 地图 (CS_MAP_LEAVE_REQ, 由 2D 场景发送)。
func _on_leave2d_requested() -> void:
	if not _net.is_socket_connected():
		return
	if str(_state.session.get("map_mode", "")) != "2d":
		if _ui:
			_ui.log("✗ 离开失败: 当前不在 2D 地图中")
		return
	_request_leave_active()

## 向活跃地图场景请求离开; 等待态与超时兜底由外壳统一管理。
func _request_leave_active() -> void:
	if _leave_pending or _active_map == null or not is_instance_valid(_active_map):
		return
	_leave_pending = true
	_active_map.request_leave()
	_after_leave_sent()

func _after_leave_sent() -> void:
	if _disconnect_after_leave:
		return
	if _ui:
		_ui.log("正在离开地图…")
	get_tree().create_timer(3.0).timeout.connect(func() -> void:
		if _leave_pending and not _disconnect_after_leave:
			_leave_pending = false
			if _ui:
				_ui.log("✗ 离开确认超时: 服务器未回 LEAVE_RES, 请重试或手动断开")
	)

## 地图场景 exit_locally() 的收尾: 清登录态 (keep_login=false 时) 并释放实例。
func on_map_exited(keep_login: bool) -> void:
	_leave_pending = false
	_disconnect_after_leave = false
	if not keep_login:
		_state.session["selfId"] = null
		_state.session["userId"] = ""
		_state.session["current_id"] = ""
	if _ui and _ui.has_method("reset_telemetry"):
		_ui.reset_telemetry()
	if _ui and _ui.has_method("update_sleep_ui"):
		_ui.update_sleep_ui(false)
	var m := _active_map
	_active_map = null
	if m and is_instance_valid(m):
		m.queue_free()

## 地图场景 LEAVE_RES 处理: 读取并清掉"断开后离开"标记。
func consume_disconnect_after_leave() -> bool:
	var v := _disconnect_after_leave
	_disconnect_after_leave = false
	return v

func clear_leave_pending() -> void:
	_leave_pending = false

func close_connection() -> void:
	_net.close()

func _on_rtt_timer_timeout() -> void:
	if not _net.is_socket_connected():
		return
	if not _state.session.get("entered_map", false):
		return
	if _active_map and is_instance_valid(_active_map) and _active_map.has_method("ping"):
		_active_map.ping()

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
