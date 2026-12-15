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
const ProtoAdapterScript = preload("res://scripts/map3d/proto_adapter.gd")
const StateScript = preload("res://scripts/map3d/state.gd")
const NetScript = preload("res://scripts/map3d/net.gd")
const PlayerControllerScript = preload("res://scripts/map3d/player_controller.gd")
const WorldBuilderScript = preload("res://scripts/map3d/world_builder.gd")
const WeaponsScript = preload("res://scripts/map3d/weapons.gd")
const InputManagerScript = preload("res://scripts/map3d/input_manager.gd")

# ---- 子节点引用 ----
var _state: Node
var _net: Node
var _ui: Node
var _scene_builder: Node
var _player_controller: Node
var _world_builder: Node
var _weapons: Node
var _input_manager: Node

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
var _edit_map_id: LineEdit

# ---- RTT 探测定时器 ----
var _rtt_timer: Timer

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

	# 缓存 SceneBuilder 引用 (用于访问 camera/view_model 等节点)
	_scene_builder = get_node_or_null("SceneBuilder")
	if _scene_builder and _scene_builder.has_method("init"):
		_scene_builder.init(_state)

	# 获取 UI 管理器引用 (hud.tscn 的根 Control, 挂载 ui_manager.gd)
	# 注意: 必须先获取 _ui 引用, 再传给 world_builder/player_controller/weapons 的 init()
	_ui = get_node_or_null("HUD/Hud")
	if _ui:
		_ui.init(_net, _state)

	# 创建 world_builder 子节点 (用于构建地图/床)
	_world_builder = WorldBuilderScript.new()
	_world_builder.name = "WorldBuilder"
	add_child(_world_builder)
	_world_builder.init(self, _state, _scene_builder, _ui)

	# 创建 player_controller 子节点 (用于玩家移动/碰撞/相机/床交互)
	_player_controller = PlayerControllerScript.new()
	_player_controller.name = "PlayerController"
	add_child(_player_controller)
	_player_controller.init(self, _state, _net, _scene_builder, _ui, _world_builder)

	# 创建 weapons 子节点 (用于射击/曳光/墙体火花/命中特效/伤害数字/子弹实体)
	_weapons = WeaponsScript.new()
	_weapons.name = "Weapons"
	add_child(_weapons)
	_weapons.init(self, _state, _net, _scene_builder, _ui)

	# 创建 input_manager 子节点 (用于键盘/鼠标/触控输入)
	_input_manager = InputManagerScript.new()
	_input_manager.name = "InputManager"
	add_child(_input_manager)
	_input_manager.init(_state, _net, _weapons, _player_controller, _ui)

	# 缓存控制台节点
	_cache_console_nodes()

	# 连接控制台按钮
	_wire_console_buttons()

	# 注册消息处理
	_register_message_handlers()

	# 注册连接状态回调 (mirror main.js:37-41)
	_wire_net_callbacks()

	# 启动 RTT 探测定时器
	_rtt_timer = Timer.new()
	_rtt_timer.wait_time = Config.RTT_INTERVAL / 1000.0
	_rtt_timer.timeout.connect(_on_rtt_timer_timeout)
	add_child(_rtt_timer)
	_rtt_timer.start()

	# 初始日志
	if _ui:
		_ui.log("✓ AVANT FPS 已初始化 (地面 Y=" + str(_state.session.get("GROUND_Y")) + ")")

# ============================================================
# 控制台节点缓存
# ============================================================
func _cache_console_nodes() -> void:
	if not _ui:
		if Config.DEBUG_LOG:
			print("[Console] ✗ _ui 为 null")
		return

	var console := _ui.get_node_or_null("ConsolePanel")
	if console == null:
		if Config.DEBUG_LOG:
			print("[Console] ✗ ConsolePanel 节点不存在")
		return

	var vbox := console.get_node_or_null("Scroll/VBox")
	if vbox == null:
		if Config.DEBUG_LOG:
			print("[Console] ✗ Scroll/VBox 节点不存在")
		return

	# 按钮
	var actions := vbox.get_node_or_null("Actions")
	if actions:
		_btn_connect = actions.get_node_or_null("BtnConnect")
		_btn_login = actions.get_node_or_null("BtnLogin")
		_btn_enter = actions.get_node_or_null("BtnEnter")
		_btn_create_user = actions.get_node_or_null("BtnCreateUser")
		if Config.DEBUG_LOG:
			print("[Console] ✓ 按钮节点缓存完成: connect=" + str(_btn_connect != null) + ", login=" + str(_btn_login != null) + ", enter=" + str(_btn_enter != null) + ", createUser=" + str(_btn_create_user != null))
	else:
		if Config.DEBUG_LOG:
			print("[Console] ✗ Actions 节点不存在")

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

	var field_map_id := vbox.get_node_or_null("FieldMapId")
	if field_map_id:
		_edit_map_id = field_map_id.get_node_or_null("FeditMapId")

# ============================================================
# 控制台按钮 wiring
# ============================================================
func _wire_console_buttons() -> void:
	if _btn_connect:
		_btn_connect.pressed.connect(_on_btn_connect_pressed)
		if Config.DEBUG_LOG:
			print("[Console] ✓ 已连接按钮: 连接")

	if _btn_login:
		_btn_login.pressed.connect(_on_btn_login_pressed)
		if Config.DEBUG_LOG:
			print("[Console] ✓ 已连接按钮: 登录")

	if _btn_enter:
		_btn_enter.pressed.connect(_on_btn_enter_pressed)
		if Config.DEBUG_LOG:
			print("[Console] ✓ 已连接按钮: 进入3D地图")

	if _btn_create_user:
		_btn_create_user.pressed.connect(_on_btn_create_user_pressed)
		if Config.DEBUG_LOG:
			print("[Console] ✓ 已连接按钮: 注册账号")

# ============================================================
# 消息处理注册
# ============================================================
func _register_message_handlers() -> void:
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_LOGIN, _on_message_login)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_CREATE_USER, _on_message_create_user)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_CHAT, _on_message_chat)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_MAP3D_PONG, _on_message_pong)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_INIT_DATA, _on_message_init_data)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_STATE_DATA, _on_message_state_data)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_ENTER_RES, _on_message_enter_res)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_MAP_DATA, _on_message_map_data)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_SLEEP, _on_message_sleep)
	# ---- Phase 5: 武器与战斗 ----
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_RES_MAP3D_SHOOT, _on_message_shoot)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_BULLET, _on_message_bullet)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_BULLET_WALL_HIT, _on_message_bullet_wall_hit)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_HIT_PLAYER, _on_message_hit_player)
	_net.on_message(ProtoCmdScript.ProtoCmd.CS_MAP3D_NOTIFY_PLAYER_HURT, _on_message_player_hurt)

# ============================================================
# 连接状态回调 (mirror main.js:37-41)
# ============================================================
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
	if Config.DEBUG_LOG:
		print("[EnterMap] ▶ 点击了'进入3D地图'按钮")
	
	# 检查 _net 是否注入
	if _net == null:
		push_error("[EnterMap] ✗ _net 为 null, 无法发送消息")
		return
	
	# 检查登录状态
	var self_id = _state.session.get("selfId")
	if Config.DEBUG_LOG:
		print("[EnterMap] 检查登录状态, selfId=" + str(self_id))
	if self_id == null:
		if Config.DEBUG_LOG:
			print("[EnterMap] ✗ 尚未登录 (selfId 为 null)")
		return
	
	if Config.DEBUG_LOG:
		print("[EnterMap] ✓ 已登录, selfId=" + str(self_id))
	
	# 获取地图 ID
	var map_id := 4  # 默认值
	if _edit_map_id:
		var map_id_str := _edit_map_id.text.strip_edges()
		if Config.DEBUG_LOG:
			print("[EnterMap] 地图 ID 输入: '" + map_id_str + "'")
		if map_id_str.is_empty():
			if Config.DEBUG_LOG:
				print("[EnterMap] ✗ 地图 ID 不可为空")
			return
		if not map_id_str.is_valid_int():
			if Config.DEBUG_LOG:
				print("[EnterMap] ✗ 地图 ID 必须为整数, 但得到: '" + map_id_str + "'")
			return
		map_id = map_id_str.to_int()
		if Config.DEBUG_LOG:
			print("[EnterMap] 地图 ID  来自输入: '" + map_id_str + "' → " + str(map_id))
	else:
		if Config.DEBUG_LOG:
			print("[EnterMap] ✗ _edit_map_id 为 null")
	
	# 发送进入地图请求
	if Config.DEBUG_LOG:
		print("[EnterMap] → 发送进入地图请求: mapId=" + str(map_id))
	var msg := {
		"mapId": map_id,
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
	_state.session["userId"] = _edit_user_id.text.strip_edges()
	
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

	# mirror main.js:259: rtt = Date.now() - Number(o.clientTime)
	# (客户端时钟的往返 elapsed, 不是 serverTime - clientTime)
	var client_time := int(data.get("clientTime"))
	var rtt := Time.get_ticks_msec() - client_time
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

	# 检查是否真正进入地图 (entered_map 标志)
	if not _state.session.get("entered_map", false):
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
# 初始化/状态/地图/睡眠 消息处理 (mirror main.js:55-254)
# ============================================================
func _on_message_init_data(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyInitData")
	if data.is_empty():
		return

	# 首次收到位置时检测坐标基准: 服务器返回绝对坐标(约 500000)则建立本地偏移。
	# 注意: 玩家可能出生在环状防重叠偏移点上(不等于地图中心), 此处只是临时锚点,
	# MAP_DATA 下发地图中心绝对坐标后会重新校准并平移已放置的位置。
	var world_x: float = float(data.get("x", 0))
	var world_z: float = float(data.get("z", 0))

	if not _state.session.get("offsetReady", false) and (abs(world_x) > 10000 or abs(world_z) > 10000):
		var coord_offset = _state.store.get("coordOffset", {"x": 0.0, "z": 0.0})
		coord_offset.x = world_x
		coord_offset.z = world_z
		_state.store["coordOffset"] = coord_offset
		_state.session["offsetReady"] = true
		if _ui:
			_ui.log("✓ 坐标预校准(出生点锚点): (" + str(world_x) + "," + str(world_z) + ")→(0,0), 等待地图中心精确校准")

	# 本地坐标 (已偏移)
	var local_pos = _state.store.get("localPos", Vector3.ZERO)
	local_pos.x = world_x - _state.store.get("coordOffset", {"x": 0.0}).x
	local_pos.y = float(data.get("y", 0)) / Config.MAP_DATA_SCALE
	local_pos.z = world_z - _state.store.get("coordOffset", {"z": 0.0}).z
	_state.store["localPos"] = local_pos

	var server_pos = _state.store.get("serverPos", Vector3.ZERO)
	server_pos = local_pos
	_state.store["serverPos"] = server_pos

	_state.session["selfId"] = str(data.get("userId", ""))
	_state.session["entered_map"] = true
	_state.session["current_id"] = str(data.get("userId", ""))

	# 创建自己玩家的模型 (mirror main.js:68-77)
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

	# 构建地图 (mirror main.js:169)
	if _world_builder:
		_world_builder.build_map_from_server(data)

func _on_message_state_data(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyStateData")
	if data.is_empty():
		return

	var players_data = data.get("players", [])
	var local_player_id = _my_id()
	var server_pos = _state.store.get("serverPos", Vector3.ZERO)

	# 更新在线玩家计数 (mirror main.js: dom.online + dom.telemOnline)
	if _ui:
		_ui.update_online(players_data.size())

	for p in players_data:
		# p 可能是 ProtoMap3DPlayerPayload 对象或字典
		var player_id = ""
		var world_x = 0.0
		var world_y = 0.0
		var world_z = 0.0
		var hp = 200
		var max_hp = 200
		
		if p is Dictionary:
			# 字典格式
			player_id = str(p.get("userId", ""))
			world_x = float(p.get("x", 0))
			world_y = float(p.get("y", 0))
			world_z = float(p.get("z", 0))
			hp = int(p.get("hp", 200))
			max_hp = int(p.get("maxHp", 200))
		else:
			# protobuf 对象格式
			var player_data = p.get("data") if p.has_method("get") else {}
			if player_data.has("userId"):
				player_id = str(player_data["userId"].field.value)
			if player_data.has("x"):
				world_x = float(player_data["x"].field.value)
			if player_data.has("y"):
				world_y = float(player_data["y"].field.value)
			if player_data.has("z"):
				world_z = float(player_data["z"].field.value)
			if player_data.has("hp"):
				hp = int(player_data["hp"].field.value)
			if player_data.has("maxHp"):
				max_hp = int(player_data["maxHp"].field.value)
		
		var pid = player_id

		# 坐标转换 (mirror state.js 的 loc())
		var local_x = world_x
		var local_y = world_y
		var local_z = world_z
		if _state.session.get("offsetReady", false):
			var coord_offset = _state.store.get("coordOffset", {"x": 0.0, "z": 0.0})
			local_x = world_x - coord_offset.x
			local_z = world_z - coord_offset.z

		var is_local = (pid == local_player_id)

		if is_local:
			# 本地玩家: 更新 serverPos (用于服务器权威校正)
			server_pos = Vector3(local_x, local_y, local_z)
			_state.store["serverPos"] = server_pos

			# 更新 HP (mirror main.js: session.myHp = p.hp; updateHpUI())
			var old_hp = int(_state.session.get("myHp", 0))
			var new_hp = hp
			var new_max_hp = max_hp
			_state.session["myHp"] = new_hp
			_state.session["myMaxHp"] = new_max_hp

			if _ui:
				_ui.update_hp_ui()

			# 检测 HP 变化 (用于击杀/死亡计数, mirror main.js: killfeed("你已阵亡"))
			if old_hp > 0 and new_hp == 0:
				_state.session["deaths"] = int(_state.session.get("deaths", 0)) + 1
				if _ui:
					_ui.killfeed("你已阵亡")
		else:
			# 其他玩家: 更新 targetPos (用于插值)
			var players = _state.store.get("players", {})
			if not players.has(pid):
				# 创建玩家模型
				if _player_controller:
					var pm = _player_controller.create_player_mesh(false, pid)
					players[pid] = pm
					_state.store["players"] = players

			if players.has(pid):
				var pm = players[pid]
				pm["target_pos"] = Vector3(local_x, local_y, local_z)

				# 更新 HP
				var old_hp = int(pm.get("hp", 0))
				var new_hp = hp
				pm["hp"] = new_hp
				pm["max_hp"] = max_hp

				# 检测击杀: 其他玩家 HP 从 >0 降到 0 (被击杀, mirror main.js: killfeed)
				if old_hp > 0 and new_hp == 0:
					_state.session["kills"] = int(_state.session.get("kills", 0)) + 1
					if _ui:
						_ui.killfeed("你击杀了 " + pid)

	# 移除不再在线的玩家
	var current_ids := []
	for p in players_data:
		# 提取 player_id
		var pid = ""
		if p is Dictionary:
			pid = str(p.get("userId", ""))
		else:
			var player_data = p.get("data") if p.has_method("get") else {}
			if player_data.has("userId"):
				pid = str(player_data["userId"].field.value)
		if not pid.is_empty():
			current_ids.append(pid)

	var players = _state.store.get("players", {})
	var to_remove := []
	for pid in players.keys():
		if not current_ids.has(pid) and pid != local_player_id:
			to_remove.append(pid)

	for pid in to_remove:
		var pm = players[pid]
		if pm.get("group") and is_instance_valid(pm["group"]):
			pm["group"].queue_free()
		players.erase(pid)
	_state.store["players"] = players

func _my_id() -> String:
	return str(_state.session.get("selfId", ""))

## 进入地图结果 (mirror main.js:132-142)
func _on_message_enter_res(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DEnterRes")
	if data.is_empty():
		return
	var ret := int(data.get("ret", 0))
	if ret == 0:
		# 标记已进入地图
		_state.session["entered_map"] = true
		# 启动输入定时器
		if _player_controller:
			_player_controller.start_input_timer()
		if _ui:
			_ui.update_map(int(data.get("mapId", 0)))
			_ui.set_console(false)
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
			# 平移所有已放置的位置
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

			if _ui:
				_ui.log("✓ 坐标校准(地图中心): (" + str(center_x) + "," + str(center_z) + ")→(0,0), 平移已放置位置 (" + str(-dx) + "," + str(-dz) + ")")

	# 构建地图 (mirror main.js:169)
	if _world_builder:
		_world_builder.build_map_from_server(data)

func _on_message_sleep(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifySleep")
	if data.is_empty():
		return

	var bed_id = str(data.get("bedId", ""))
	var user_id = str(data.get("userId", ""))
	var sleeping = bool(data.get("sleeping", false))

	# 床占用状态
	if _world_builder:
		_world_builder.set_bed_sleeper(bed_id, user_id if sleeping else null)

	if user_id == _my_id() or user_id == _state.session.get("selfId", null):
		var will_sleep = sleeping
		_state.session["selfSleeping"] = will_sleep
		_state.session["selfSleepBedId"] = bed_id if will_sleep else null

		if will_sleep:
			# 睡觉中: 位置锁定在床上 (mirror main.js: store.localPos.set / serverPos.set / velY.v=0 / onGround=true)
			var world_x: float = float(data.get("x", 0))
			var world_y: float = float(data.get("y", 0))
			var world_z: float = float(data.get("z", 0))
			var local_pos = _state.store.get("localPos", Vector3.ZERO)
			if _state.session.get("offsetReady", false):
				var coord_offset = _state.store.get("coordOffset", {"x": 0.0, "z": 0.0})
				local_pos.x = world_x - coord_offset.x
				local_pos.z = world_z - coord_offset.z
			else:
				local_pos.x = world_x
				local_pos.z = world_z
			local_pos.y = world_y
			_state.store["localPos"] = local_pos
			_state.store["serverPos"] = local_pos
			var vel_y = _state.store.get("velY", {"v": 0.0})
			vel_y.v = 0.0
			_state.store["velY"] = vel_y
			_state.session["onGround"] = true
			# 隐藏枪 (mirror main.js: viewModel.visible = false)
			if _scene_builder:
				var view_model = _scene_builder.get_view_model()
				if view_model:
					view_model.visible = false
			if _ui:
				_ui.update_sleep_ui(true)
		else:
			# 显示枪 (mirror main.js: viewModel.visible = true)
			if _scene_builder:
				var view_model = _scene_builder.get_view_model()
				if view_model:
					view_model.visible = true
			if _ui:
				_ui.update_sleep_ui(false)

# ============================================================
# Phase 5: 武器与战斗 消息处理 (mirror main.js:172-226)
# ============================================================
## 坐标转换 (mirror state.js 的 loc()): 服务器绝对坐标 → 本地坐标
func _loc(x: float, y: float, z: float) -> Vector3:
	if _state.session.get("offsetReady", false):
		var coord_offset = _state.store.get("coordOffset", {"x": 0.0, "z": 0.0})
		return Vector3(x - coord_offset.x, y, z - coord_offset.z)
	return Vector3(x, y, z)

## 射击结果 (mirror main.js:218-226)
## 注意: damage字段是子弹伤害(100), 不是击杀指示
## 击杀需通过状态同步追踪目标HP变化来判断
func _on_message_shoot(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSResMap3DShoot")
	if data.is_empty():
		return
	var ret := int(data.get("ret", 0))
	if ret != 0:
		# 射击被拒绝 (开火冷却/子弹上限/睡觉中/无效距离)
		if _ui:
			_ui.log("✗ 射击被拒绝: ret=%d" % ret)

## 子弹实体 (其他玩家视野中的子弹球) (mirror main.js:172-180)
## 自己的子弹: 服务器从眼睛前1m(身体半径)处生成, 第一人称下正好在准星/射线起点,
## 渲染子弹球会在屏幕中心留一个残留黄球; 自己的射击已有曳光线+命中特效, 不再画球
func _on_message_bullet(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyBullet")
	if data.is_empty():
		return
	# 检测是否为自己的子弹 (不渲染)
	var shooter_id := str(data.get("shooterId", ""))
	var my_id := _my_id()
	if shooter_id == my_id:
		return
	# 坐标转换 (服务器绝对坐标 → 本地坐标)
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

## 墙体火花 (mirror main.js:182-189)
## 权威碰撞点在服务器计算; 本机射击已有本地即时特效,
## 服务器碰撞点用于其他玩家视角的墙体火花
func _on_message_bullet_wall_hit(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyBulletWallHit")
	if data.is_empty():
		return
	# 坐标转换
	var raw_x := float(data.get("x", 0))
	var raw_y := float(data.get("y", 0))
	var raw_z := float(data.get("z", 0))
	var local_pos := _loc(raw_x, raw_y, raw_z)
	var shooter_id := str(data.get("shooterId", ""))
	var my_id := _my_id()
	# only for other players' bullets (own tracers already shown locally)
	if shooter_id != my_id and _weapons:
		_weapons.create_wall_impact(local_pos.x, local_pos.y, local_pos.z)
	var bullet_id := str(data.get("bulletId", ""))
	if _weapons:
		_weapons.cleanup_bullet(bullet_id)

## 命中玩家 (mirror main.js:191-197)
func _on_message_hit_player(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyHitPlayer")
	if data.is_empty():
		return
	# 坐标转换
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
		_weapons.cleanup_bullet(bullet_id) # 服务器已判灭, 立即移除子弹球, 避免残留

## 玩家受伤 (mirror main.js:199-216)
func _on_message_player_hurt(_cmd: int, payload: PackedByteArray) -> void:
	var data := _decode_message(payload, "ProtoCSMap3DNotifyPlayerHurt")
	if data.is_empty():
		return
	# 坐标转换
	var hurt_x := float(data.get("x", 0))
	var hurt_y := float(data.get("y", 0))
	var hurt_z := float(data.get("z", 0))
	var local_pos := _loc(hurt_x, hurt_y, hurt_z)
	var target_id := str(data.get("targetId", ""))
	var my_id := _my_id()
	var damage := int(data.get("damage", 0))
	var hp := int(data.get("hp", 0))
	var max_hp := int(data.get("maxHp", 0))

	# mirror main.js: 只更新自己的 HP; 其他玩家的 HP 由 STATE_DATA 周期同步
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

	# 伤害数字 (mirror main.js: 对任何目标显示, 包括自己)
	var players: Dictionary = _state.store.get("players", {})
	if players.has(target_id):
		if _weapons:
			_weapons.show_damage_number(local_pos.x, local_pos.y + 3.0, local_pos.z, damage)

# ============================================================
# 工具函数
# ============================================================
func _decode_message(payload: PackedByteArray, type_name: String) -> Dictionary:
	if Config.DEBUG_LOG:
		print("[Decode] 开始解码消息, 类型: " + type_name + ", payload 长度: " + str(payload.size()))
	
	# 需要 ProtoAdapter 实例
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

	# 消息类的字段存放在 data 字典 (tag -> PBServiceField), 每个 PBServiceField
	# 持有 .field (PBField, 含 .name / .value)。脚本属性只有 data 与私有 __xxx,
	# 因此不能用 get_property_list() 取字段, 必须遍历 data 提取 name/value。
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
	# 从 net 节点获取 ProtoAdapter 实例
	if _net and _net.has_method("get_proto_adapter"):
		var adapter = _net.get_proto_adapter()
		if Config.DEBUG_LOG:
			print("[Adapter] 获取到 adapter: " + str(adapter))
		return adapter
	if Config.DEBUG_LOG:
		print("[Adapter] ✗ _net 或 get_proto_adapter 方法不存在")
	return null

# ============================================================
# Phase 6: 主循环 (mirror main.js 的 animate 循环)
# ============================================================
func _process(delta: float) -> void:
	# 更新床提示 (mirror main.js: updateBedPrompt())
	if _ui and _ui.has_method("update_bed_prompt"):
		_ui.update_bed_prompt()
	
	# 更新坐标面板 (mirror main.js: updateCoordPanel(dt))
	if _ui and _ui.has_method("update_coord_panel"):
		_ui.update_coord_panel(delta)
	
	# 更新小地图 (mirror main.js: drawMinimap())
	if _ui and _ui.has_method("draw_minimap"):
		_ui.draw_minimap()
