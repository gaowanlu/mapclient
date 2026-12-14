extends Node
# ============================================================
# game_main.gd — orchestrator (镜像 3d-shooter/src/main.js)
#
# 职责: 装配 state/net/ui_manager 节点, 连接控制台按钮, 注册消息处理,
#   启动 RTT/输入发送定时器。
#
# 依赖注入 (D-006): orchestrator 在 _ready() 创建 state/net 子节点,
#   通过 init() 注入引用。ui_manager 由 HUD 场景提供, 通过 get_node() 访问。
# ============================================================

const Config = preload("res://scripts/map3d/config.gd")
const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")
const StateScript = preload("res://scripts/map3d/state.gd")
const NetScript = preload("res://scripts/map3d/net.gd")

# ---- 子节点引用 ----
var _state: Node
var _net: Node
var _ui: Node

# ---- 控制台按钮 (缓存) ----
var _btn_connect: Button
var _btn_login: Button
var _btn_enter: Button
var _btn_create_user: Button

# ---- 控制台输入框 (缓存) ----
var _edit_url: LineEdit
var _edit_user_id: LineEdit
var _edit_password: LineEdit
var _edit_version: LineEdit

# ---- RTT 探测定时器 ----
var _rtt_timer: Timer

# ---- 输入发送定时器 ----
var _input_timer: Timer

# ============================================================
# 初始化
# ============================================================
func _ready() -> void:
	# 创建 state/net 子节点
	_state = StateScript.new()
	_state.name = "State"
	add_child(_state)

	_net = NetScript.new()
	_net.name = "Net"
	add_child(_net)
	_net.init(_state)

	# 获取 UI 管理器引用 (hud.tscn 的根 Control, 挂载 ui_manager.gd)
	_ui = get_node_or_null("HUD/Hud")
	if _ui:
		_ui.init(_net, _state)

	# 缓存控制台节点
	_cache_console_nodes()

	# 连接控制台按钮
	_wire_console_buttons()

	# 注册消息处理
	_register_message_handlers()

	# 启动 RTT 探测定时器
	_rtt_timer = Timer.new()
	_rtt_timer.wait_time = Config.RTT_INTERVAL / 1000.0
	_rtt_timer.timeout.connect(_on_rtt_timer_timeout)
	add_child(_rtt_timer)
	_rtt_timer.start()

	# 启动输入发送定时器 (Phase 1 stub)
	_input_timer = Timer.new()
	_input_timer.wait_time = Config.INPUT_SEND_INTERVAL / 1000.0
	_input_timer.timeout.connect(_on_input_timer_timeout)
	add_child(_input_timer)
	_input_timer.start()

	# 初始日志
	if _ui:
		_ui.log("✓ AVANT FPS 已初始化 (地面 Y=" + str(_state.session.get("GROUND_Y")) + ")")

# ============================================================
# 控制台节点缓存
# ============================================================
func _cache_console_nodes() -> void:
	if not _ui:
		return

	var console := _ui.get_node_or_null("ConsolePanel")
	if console == null:
		return

	var vbox := console.get_node_or_null("VBox")
	if vbox == null:
		return

	# 按钮
	var actions := vbox.get_node_or_null("Actions")
	if actions:
		_btn_connect = actions.get_node_or_null("BtnConnect")
		_btn_login = actions.get_node_or_null("BtnLogin")
		_btn_enter = actions.get_node_or_null("BtnEnter")
		_btn_create_user = actions.get_node_or_null("BtnCreateUser")

	# 输入框
	var field_url := vbox.get_node_or_null("FieldUrl")
	if field_url:
		_edit_url = field_url.get_node_or_null("FeditUrl")

	var field_user := vbox.get_node_or_null("FieldRow/FieldUserId")
	if field_user:
		_edit_user_id = field_user.get_node_or_null("FeditUserId")

	var field_password := vbox.get_node_or_null("FieldRow/FieldPassword")
	if field_password:
		_edit_password = field_password.get_node_or_null("FeditPassword")

	var field_version := vbox.get_node_or_null("FieldVersion")
	if field_version:
		_edit_version = field_version.get_node_or_null("FeditVersion")

# ============================================================
# 控制台按钮 wiring
# ============================================================
func _wire_console_buttons() -> void:
	if _btn_connect:
		_btn_connect.pressed.connect(_on_btn_connect_pressed)

	if _btn_login:
		_btn_login.pressed.connect(_on_btn_login_pressed)

	if _btn_enter:
		_btn_enter.pressed.connect(_on_btn_enter_pressed)

	if _btn_create_user:
		_btn_create_user.pressed.connect(_on_btn_create_user_pressed)

# ============================================================
# 消息处理注册
# ============================================================
func _register_message_handlers() -> void:
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_LOGIN, _on_message_login)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_CREATE_USER, _on_message_create_user)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_CHAT, _on_message_chat)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_MAP3D_PONG, _on_message_pong)

# ============================================================
# 控制台按钮回调
# ============================================================
func _on_btn_connect_pressed() -> void:
	if _net.is_socket_connected():
		return

	if _edit_user_id:
		_ui.update_user(_edit_user_id.text.strip_edges())

	_ui.set_conn("connecting")

	if _edit_url:
		var url := _edit_url.text.strip_edges()
		if url.is_empty():
			_ui.set_conn("error")
			_ui.log("✗ 连接失败: URL 不可为空")
			return
		_net.open(url)

func _on_btn_login_pressed() -> void:
	if not _net.is_socket_connected():
		return
	if not _edit_user_id or not _edit_password or not _edit_version:
		_ui.log("✗ 登录失败: 输入不完整")
		return

	var user_id := _edit_user_id.text.strip_edges()
	if user_id.is_empty():
		_ui.log("✗ 登录失败: 用户名不可为空")
		return
	var version := _edit_version.text.strip_edges()
	if version.is_empty():
		_ui.log("✗ 登录失败: 版本不可为空")
		return

	_ui.update_user(user_id)

	var msg := {
		"userId": user_id,
		"password": _edit_password.text,
		"version": version,
	}
	_net.send("ProtoCSReqLogin", msg, ProtoCmdScript.ProtoCmd.CS_REQ_LOGIN)

func _on_btn_enter_pressed() -> void:
	if not _net.is_socket_connected():
		return
	if _state.session.get("selfId") == null:
		_ui.log("✗ 进入地图失败: 尚未登录")
		return

	var msg := {
		"mapId": Config.DEFAULT_MAP_ID,
	}
	_net.send("ProtoCSMap3DEnterReq", msg, ProtoCmdScript.ProtoCmd.CS_MAP3D_ENTER_REQ)

func _on_btn_create_user_pressed() -> void:
	if not _net.is_socket_connected():
		return
	if not _edit_user_id or not _edit_password:
		return

	var user_id := _edit_user_id.text.strip_edges()
	if user_id.is_empty():
		return
	if _edit_password.text.is_empty():
		return

	var msg := {
		"userId": user_id,
		"password": _edit_password.text,
	}
	_net.send("ProtoCSReqCreateUser", msg, ProtoCmdScript.ProtoCmd.CS_REQ_CREATE_USER)

# ============================================================
# 消息处理
# ============================================================
func _on_message_login(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSResLogin")
	if data.is_empty():
		_ui.log("✗ 登录失败: 解码失败")
		return

	var ret := int(data.get("ret"))
	if ret != 0:
		_ui.log("✗ 登录失败: ret=%d" % ret)
		return

	var sid := str(data.get("sessionId"))
	if sid.is_empty() or sid == "—":
		_ui.log("✗ 登录失败: 未获取到 sessionId")
		_ui.set_conn("error")
		return

	_state.session["selfId"] = sid
	_state.session["userId"] = _edit_user_id.text.strip_edges()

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

	var server_time := int(data.get("serverTime"))
	var client_time := int(data.get("clientTime"))
	var rtt := server_time - client_time
	if rtt < 0:
		return

	if rtt < 60000:
		_ui.update_rtt(rtt)

# ============================================================
# RTT 探测定时器
# ============================================================
func _on_rtt_timer_timeout() -> void:
	if not _net.is_socket_connected():
		return

	var last_seq: int = _state.session.get("lastSeq")
	if last_seq == null:
		last_seq = 0
	_state.session["lastSeq"] = int(last_seq) + 1

	var msg := {
		"clientTime": Time.get_ticks_msec(),
	}
	_net.send("ProtoCSReqMap3DPing", msg, ProtoCmdScript.ProtoCmd.CS_REQ_MAP3D_PING)

# ============================================================
# 输入发送定时器 (Phase 1 stub)
# ============================================================
func _on_input_timer_timeout() -> void:
	# Phase 1: 没有玩家, 所以只更新 lastSeq
	var last_seq: int = _state.session.get("lastSeq")
	if last_seq == null:
		last_seq = 0
	_state.session["lastSeq"] = int(last_seq) + 1

# ============================================================
# 工具函数
# ============================================================
func _decode_message(payload: PackedByteArray, type_name: String) -> Dictionary:
	# 需要 ProtoAdapter 实例
	var adapter := _get_proto_adapter()
	if adapter == null:
		return {}

	var message: Object = adapter.decode_message(payload, type_name)
	if message == null:
		return {}

	# 返回一个 dictionary with all properties
	var result := {}
	for prop in message.get_property_list():
		var prop_name: String = prop["name"]
		if prop_name.begins_with("_"):
			continue
		var prop_value = message.get(prop_name)
		if prop_value != null:
			result[prop_name] = prop_value

	return result

func _get_proto_adapter() -> RefCounted:
	# 从 net 节点获取 ProtoAdapter 实例
	if _net and _net.has_method("get_proto_adapter"):
		return _net.get_proto_adapter()
	return null