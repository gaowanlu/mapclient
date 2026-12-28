class_name HudRoot
extends Control
# hud_root.gd — HUD 协调层 (原 ui_manager.gd)。
#
# 架构 (MVVM + 信号单向流):
#   View:   TelemetryBar / ChatPanel / ConsolePanel / AuthorityPanel /
#           SettingsPanel / HpBar / Killfeed / DamageFlash / BedPrompt /
#           MinimapControl / DriftMeterControl / Crosshair —— 只渲染,
#           用户意图只通过信号上行, 不访问 Net/State/PlayerController。
#   ViewModel: HudViewModel —— UI 访问游戏状态的唯一入口。
#   协调层: 本类 —— 持有 Net/Settings/PlayerController 引用, 负责
#           面板开关与层级、鼠标模式、聊天发送、设置持久化与应用、
#           周期性刷新 (床提示/漂移面板/小地图)。
#   外部调用: game_main / input_manager 通过本类的公开 API
#           (log / set_conn / update_* / open_chat ...) 推送数据,
#           并订阅 connect_requested / login_requested 等信号。
#
# 本类不直接操作任何面板内部节点, 只通过面板的公开方法。

signal connect_requested(url: String, user_id: String)
signal login_requested(user_id: String, password: String)
signal enter_requested(map_id_text: String)
signal enter2d_requested(map_id_text: String)
signal create_user_requested(user_id: String, password: String)
signal disconnect_requested
signal leave_requested ## 离开 3D 地图 (CS_MAP3D_LEAVE_REQ)
signal leave2d_requested ## 离开 2D 地图 (CS_MAP_LEAVE_REQ, 与 3D 独立协议)
signal chat_send_requested(text: String)

const Config = preload("res://scripts/map3d/config.gd")
const Settings = preload("res://scripts/map3d/settings.gd")
const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")

# ---- 依赖 (由 orchestrator 调用 init 注入) ----
var _net: Node
var _vm := HudViewModel.new()
var _player_controller: Node

# ---- 面板 (typed, 由 _ready 绑定) ----
var _telemetry: TelemetryBar
var _console: ConsolePanel
var _chat: ChatPanel
var _authority: AuthorityPanel
var _hp_bar: HpBar
var _killfeed: Killfeed
var _damage_flash: DamageFlash
var _bed_prompt: BedPrompt
var _settings_panel: SettingsPanel
var _minimap: MinimapControl
var _crosshair: Crosshair

# ---- 协调状态 ----
var _console_open := true
var _authority_open := false
var _settings_open := false
var _online_players := 0
var _settings: Dictionary = {}
var _chat_lines: Array[Dictionary] = []  # 保留发送者列表以便关闭时复位; 渲染在 ChatPanel
var _coord_accum := 0.0
var _applied_mode := "" ## 上次已应用到面板的 map_mode; 初始未应用时为哨兵值
var _mode_applied := false

# ---- 初始化 (由 orchestrator 调用; 子节点 _ready 已先执行) ----
func init(net: Node, state: Node) -> void:
	_net = net
	_vm.bind(state)
	_apply_mode_ui()
	if _minimap:
		_minimap.init(_vm)
	var drift_meter := _authority.get_node_or_null("VBox/DriftMeter") if _authority else null
	if drift_meter and drift_meter.has_method("init"):
		drift_meter.init(_vm)
	_load_settings()
	_wire_panels()
	_sync_settings_to_state()

func set_player_controller(pc: Node) -> void:
	_player_controller = pc

func _ready() -> void:
	_apply_theme()
	_bind_panels()
	# ViewModel 尚未绑定 (init 随后才调用), 模式未知: 先隐藏全部 3D 专属面板,
	# 避免在大厅/2D 场景中闪现, init() 绑定后按真实模式再应用一次。
	_apply_mode_ui()
	if _telemetry:
		_telemetry.reset()
	if _console:
		_console.append_log("等待连接…")
	_load_settings()
	set_console(true)

## 统一按钮/输入/滑杆外观: 平面深灰、2px 直角、无荧光描边。
## 子场景里未单独覆写样式的控件自动继承; 遥测页签保留自己的 StyleBox。
func _apply_theme() -> void:
	var ui_theme := Theme.new()
	ui_theme.set_color("font_color", "Button", HudTheme.TEXT)
	ui_theme.set_color("font_hover_color", "Button", HudTheme.TEXT)
	ui_theme.set_color("font_pressed_color", "Button", HudTheme.TEXT)
	ui_theme.set_color("font_focus_color", "Button", HudTheme.TEXT)
	ui_theme.set_color("font_disabled_color", "Button", HudTheme.FAINT)
	ui_theme.set_font_size("font_size", "Button", 12)
	var normal := StyleBoxFlat.new()
	normal.bg_color = HudTheme.BUTTON_BG
	normal.set_border_width_all(1)
	normal.border_color = HudTheme.FIELD_BORDER
	normal.set_corner_radius_all(2)
	normal.content_margin_left = 12.0
	normal.content_margin_right = 12.0
	normal.content_margin_top = 6.0
	normal.content_margin_bottom = 6.0
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = HudTheme.BUTTON_HOVER
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.09, 0.09, 0.10, 0.95)
	ui_theme.set_stylebox("normal", "Button", normal)
	ui_theme.set_stylebox("hover", "Button", hover)
	ui_theme.set_stylebox("pressed", "Button", pressed)
	ui_theme.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	ui_theme.set_stylebox("disabled", "Button", normal)
	for ctrl in ["LineEdit", "CheckButton", "OptionButton"]:
		ui_theme.set_color("font_color", ctrl, HudTheme.TEXT)
		ui_theme.set_color("font_hover_color", ctrl, HudTheme.TEXT)
		ui_theme.set_color("font_pressed_color", ctrl, HudTheme.TEXT)
		ui_theme.set_font_size("font_size", ctrl, 12)
	var field := StyleBoxFlat.new()
	field.bg_color = HudTheme.FIELD_BG
	field.set_border_width_all(1)
	field.border_color = HudTheme.FIELD_BORDER
	field.set_corner_radius_all(2)
	field.content_margin_left = 8.0
	field.content_margin_right = 8.0
	field.content_margin_top = 5.0
	field.content_margin_bottom = 5.0
	ui_theme.set_stylebox("normal", "LineEdit", field)
	var field_focus := field.duplicate() as StyleBoxFlat
	field_focus.border_color = HudTheme.DIM
	ui_theme.set_stylebox("focus", "LineEdit", field_focus)
	ui_theme.set_stylebox("normal", "CheckButton", StyleBoxEmpty.new())
	ui_theme.set_stylebox("hover", "CheckButton", StyleBoxEmpty.new())
	ui_theme.set_stylebox("pressed", "CheckButton", StyleBoxEmpty.new())
	ui_theme.set_stylebox("normal", "OptionButton", normal)
	ui_theme.set_stylebox("hover", "OptionButton", hover)
	ui_theme.set_stylebox("pressed", "OptionButton", pressed)
	ui_theme.set_stylebox("focus", "OptionButton", StyleBoxEmpty.new())
	ui_theme.set_color("font_color", "HSlider", HudTheme.DIM)
	ui_theme.set_color("font_hover_color", "HSlider", HudTheme.TEXT)
	var groove := StyleBoxFlat.new()
	groove.bg_color = Color(0.2, 0.2, 0.21)
	groove.set_corner_radius_all(1)
	ui_theme.set_stylebox("groove", "HSlider", groove)
	ui_theme.set_stylebox("grabber_area", "HSlider", StyleBoxEmpty.new())
	ui_theme.set_color("font_color", "Label", HudTheme.TEXT)
	ui_theme.set_font_size("font_size", "Label", 12)
	theme = ui_theme

func _bind_panels() -> void:
	_telemetry = get_node_or_null("TelemetryBar") as TelemetryBar
	_console = get_node_or_null("ConsolePanel") as ConsolePanel
	_chat = get_node_or_null("ChatPanel") as ChatPanel
	_authority = get_node_or_null("AuthorityPanel") as AuthorityPanel
	_hp_bar = get_node_or_null("HPBar") as HpBar
	_killfeed = get_node_or_null("Killfeed") as Killfeed
	_damage_flash = get_node_or_null("DamageFlash") as DamageFlash
	_bed_prompt = get_node_or_null("BedPrompt") as BedPrompt
	_settings_panel = get_node_or_null("SettingsPanel") as SettingsPanel
	_minimap = get_node_or_null("Minimap") as MinimapControl
	_crosshair = get_node_or_null("Crosshair") as Crosshair

func _wire_panels() -> void:
	if _telemetry:
		_telemetry.console_tab_pressed.connect(func() -> void: set_console(not _console_open))
		_telemetry.authority_tab_pressed.connect(func() -> void: set_authority(not _authority_open))
		_telemetry.settings_tab_pressed.connect(func() -> void: set_settings(not _settings_open))
	if _console:
		_console.close_requested.connect(func() -> void: set_console(false))
		_console.connect_requested.connect(func(url: String, uid: String) -> void: connect_requested.emit(url, uid))
		_console.login_requested.connect(func(u: String, p: String) -> void: login_requested.emit(u, p))
		_console.enter_requested.connect(func(t: String) -> void: enter_requested.emit(t))
		_console.enter2d_requested.connect(func(t: String) -> void: enter2d_requested.emit(t))
		_console.create_user_requested.connect(func(u: String, p: String) -> void: create_user_requested.emit(u, p))
		_console.disconnect_requested.connect(func() -> void: disconnect_requested.emit())
		_console.leave_requested.connect(func() -> void: leave_requested.emit())
		_console.leave2d_requested.connect(func() -> void: leave2d_requested.emit())
		_console.server_url_changed.connect(func(url: String) -> void: _on_server_url_changed(url))
	if _chat:
		_chat.send_requested.connect(_on_chat_send_requested)
	if _authority:
		_authority.close_requested.connect(func() -> void: set_authority(false))
		_authority.others_toggled.connect(func(open: bool) -> void: _vm.set_session_value("othersOpen", open))
	if _settings_panel:
		_settings_panel.close_requested.connect(func() -> void: set_settings(false))
		_settings_panel.settings_changed.connect(_on_settings_changed)
		_settings_panel.reset_requested.connect(_on_settings_reset)

func _process(delta: float) -> void:
	if not _vm.is_bound():
		return
	# map_mode 由 game_main / Map2D 直接写入 state, 轮询检测切换并同步面板显隐。
	_apply_mode_ui()
	if not _vm.is_3d_mode():
		# 2D / 未入图: 3D 专属面板已隐藏, 其周期刷新也一并跳过。
		return
	update_bed_prompt()
	update_coord_panel(delta)
	draw_minimap()

## 按当前 map_mode 隔离 3D 专属 UI: 仅 "3d" 时显示, "2d"/未入图一律隐藏。
## TelemetryBar / ConsolePanel / ChatPanel / SettingsPanel 是共享 UI, 不受此影响。
func _apply_mode_ui() -> void:
	var mode := _vm.map_mode() if _vm.is_bound() else ""
	if _mode_applied and mode == _applied_mode:
		return
	_mode_applied = true
	_applied_mode = mode
	var show_3d := mode == "3d"
	if _hp_bar:
		_hp_bar.visible = show_3d
	if _minimap:
		_minimap.visible = show_3d
	if _crosshair:
		_crosshair.visible = show_3d
	if _damage_flash:
		_damage_flash.visible = show_3d
	if _killfeed:
		_killfeed.visible = show_3d
	# BedPrompt 的显隐由 set_prompt 自管, 非 3D 时直接强制隐藏并清提示文本。
	if _bed_prompt:
		_bed_prompt.visible = false
		if not show_3d:
			_bed_prompt.set_prompt("")
	# 漂移/预测面板是 3D 专用: 切出 3D 时若开着则收起。
	if not show_3d and _authority_open:
		set_authority(false)

# ---- 面板开关 / 层级 / 鼠标模式 ----
func is_game_input_active() -> bool:
	if not _vm.is_bound() or not _vm.entered_map():
		return false
	# 2D 模式不锁定鼠标、不驱动 3D 视角/射击 (Map2D 控制器自行处理输入)。
	if _vm.is_2d_mode():
		return false
	if _vm.chat_open():
		return false
	return not (_console_open or _authority_open or _settings_open)

func _sync_mouse_mode() -> void:
	if DisplayServer.is_touchscreen_available():
		return
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED if is_game_input_active() else Input.MOUSE_MODE_VISIBLE)

func set_console(open: bool) -> void:
	_console_open = open
	if _console:
		_console.visible = open
		if open:
			_console.move_to_front()
			_console.z_index = 100
	if _telemetry:
		_telemetry.set_console_open(open)
	_sync_mouse_mode()

func set_authority(open: bool) -> void:
	_authority_open = open
	if _authority:
		_authority.visible = open
		if open:
			_authority.move_to_front()
			_authority.z_index = 100
	if _telemetry:
		_telemetry.set_authority_open(open)
	_sync_mouse_mode()

func set_settings(open: bool) -> void:
	_settings_open = open
	if _settings_panel:
		_settings_panel.visible = open
		if open:
			_settings_panel.move_to_front()
			_settings_panel.z_index = 100
			_refresh_settings()
	if _telemetry:
		_telemetry.set_settings_open(open)
	_sync_mouse_mode()

func is_settings_open() -> bool:
	return _settings_open

## 透传 ConsolePanel 当前表单 userId (登录响应回填 state["userId"] 用)。
func console_user_id() -> String:
	return _console.user_id() if _console else ""

# ---- 日志 / 连接 / 遥测 ----
func log(msg: String) -> void:
	if _console:
		_console.append_log(msg)

func set_conn(state: String) -> void:
	if not _telemetry:
		return
	match state:
		"online":
			_telemetry.set_connection(TelemetryBar.ConnState.ONLINE)
		"connecting":
			_telemetry.set_connection(TelemetryBar.ConnState.CONNECTING)
		"error":
			_telemetry.set_connection(TelemetryBar.ConnState.ERROR)
		_:
			_telemetry.set_connection(TelemetryBar.ConnState.OFFLINE)

func mark_seq() -> void:
	if _telemetry:
		_telemetry.set_sequence(_vm.last_sequence())

func update_online(n: int) -> void:
	_online_players = n
	if _telemetry:
		_telemetry.set_online(n)
	update_hp_ui()

func update_user(id: String) -> void:
	if _telemetry:
		_telemetry.set_user(id)

func update_map(index: int) -> void:
	if _telemetry:
		_telemetry.set_map(index)

func update_rtt(ms: int) -> void:
	if _telemetry:
		_telemetry.set_rtt(ms)

func reset_telemetry() -> void:
	if _telemetry:
		_telemetry.reset()
	_vm.set_session_value("myHp", 200)
	_vm.set_session_value("myMaxHp", 200)
	_vm.set_session_value("kills", 0)
	_vm.set_session_value("deaths", 0)
	update_hp_ui()

# ---- 聊天 ----
func add_chat_line(sender_id: String, text: String) -> void:
	if _chat:
		_chat.add_line(sender_id, text, sender_id == _vm.self_id())

func open_chat() -> void:
	if not _vm.is_bound() or _vm.chat_open() or not _vm.is_logged_in():
		return
	_vm.set_chat_open(true)
	if _chat:
		_chat.set_input_open(true)
	_sync_mouse_mode()

func close_chat() -> void:
	if not _vm.chat_open():
		return
	_vm.set_chat_open(false)
	if _chat:
		_chat.set_input_open(false)
	_sync_mouse_mode()

func send_chat() -> void:
	# 保留给旧调用方; 实际发送走 ChatPanel.send_requested 信号。
	pass

func _on_chat_send_requested(text: String) -> void:
	if not _net:
		return
	_net.send("ProtoCSReqMap3DChat", {"msg": text.substr(0, Config.CHAT_MAX_LEN)}, ProtoCmdScript.ProtoCmd.CS_REQ_MAP3D_CHAT)
	chat_send_requested.emit(text)
	close_chat()

# ---- 战斗 / 提示 ----
func killfeed(text: String) -> void:
	if _vm.is_bound() and not _vm.is_3d_mode():
		return
	if _killfeed:
		_killfeed.push(text)

func update_hp_ui() -> void:
	# 2D 无 HP/击杀概念, 且 update_online 会在 2D 状态同步时调用到此: 非 3D 时不刷新、不复现。
	if _vm.is_bound() and not _vm.is_3d_mode():
		if _hp_bar:
			_hp_bar.visible = false
		return
	if _hp_bar:
		_hp_bar.render(_vm.hp(), _vm.max_hp(), _vm.kills(), _vm.deaths(), _online_players)

func flash_damage() -> void:
	if _vm.is_bound() and not _vm.is_3d_mode():
		return
	if _damage_flash:
		_damage_flash.flash()

func kick_crosshair() -> void:
	if _vm.is_bound() and not _vm.is_3d_mode():
		return
	if _crosshair:
		_crosshair.kick()

func update_sleep_ui(sleeping: bool) -> void:
	if _vm.is_bound() and not _vm.is_3d_mode():
		return
	if _bed_prompt:
		_bed_prompt.set_prompt("睡觉中 · 按 E 起床" if sleeping else "按 E 上床睡觉")

func update_bed_prompt() -> void:
	if not _vm.is_bound() or not _vm.is_3d_mode() or not _vm.is_logged_in():
		return
	if bool(_vm.session_value("selfSleeping", false)):
		if _bed_prompt:
			_bed_prompt.set_prompt("睡觉中 · 按 E 起床")
		return
	if _bed_prompt:
		_bed_prompt.set_prompt("按 E 上床睡觉" if _vm.near_empty_bed() else "")

# ---- 漂移面板 / 小地图 ----
func update_coord_panel(dt: float) -> void:
	if not _vm.is_bound() or not _vm.is_3d_mode():
		return
	_coord_accum += dt
	if _coord_accum < 0.1:
		return
	_coord_accum = 0.0
	if not _vm.is_logged_in():
		if _authority:
			_authority.render({"drift": 0.0, "drift_good": true, "self_id": "", "local_pos": Vector3.ZERO, "server_pos": Vector3.ZERO, "others": []})
		return
	var drift := _vm.last_drift()
	_vm.set_session_value("driftGood", drift < Config.DRIFT_GOOD_THRESHOLD)
	var drift_buf: Array = _vm.store_value("driftBuf", [])
	drift_buf.append(drift)
	while drift_buf.size() > 40:
		drift_buf.remove_at(0)
	var others: Array = []
	for pid in _vm.players().keys():
		if pid != _vm.self_id():
			others.append({"id": pid, "target_pos": _vm.players()[pid].get("target_pos", Vector3.ZERO)})
	if _authority:
		_authority.render({
			"drift": drift,
			"drift_good": _vm.drift_good(),
			"self_id": _vm.self_id(),
			"local_pos": _vm.local_position(),
			"server_pos": _vm.server_position(),
			"others": others,
		})

func draw_minimap() -> void:
	if _vm.is_bound() and not _vm.is_3d_mode():
		return
	if _minimap:
		_minimap.queue_redraw()

# ---- 设置 (协调层负责持久化与应用, 面板只负责表单) ----
func _load_settings() -> void:
	_settings = Settings.load_settings()
	if _console and _console.has_method("set_server_url"):
		_console.set_server_url(str(_settings.get(Settings.KEY_SERVER_URL, Config.WS_URL_DEFAULT)))
	_sync_settings_to_state()

func _on_server_url_changed(url: String) -> void:
	if _settings.get(Settings.KEY_SERVER_URL) == url:
		return
	_settings[Settings.KEY_SERVER_URL] = url
	_persist_settings()

func _sync_settings_to_state() -> void:
	if _vm.is_bound():
		_vm.set_session_value("settings", _settings)

func _persist_settings() -> void:
	_sync_settings_to_state()
	Settings.save_settings(_settings)

func _on_settings_changed(new_settings: Dictionary) -> void:
	_settings = new_settings
	_persist_settings()
	if _player_controller and _player_controller.has_method("set_view_mode"):
		_player_controller.set_view_mode(int(_settings.get(Settings.KEY_VIEW_MODE, 0)))

func _on_settings_reset() -> void:
	_settings = Settings.defaults()
	_persist_settings()
	if _player_controller and _player_controller.has_method("set_view_mode"):
		_player_controller.set_view_mode(int(_settings.get(Settings.KEY_VIEW_MODE, 0)))
	if _settings_panel:
		_settings_panel.show_settings(_settings)

func _refresh_settings() -> void:
	if _player_controller and _player_controller.has_method("get_view_mode"):
		var mode := int(_player_controller.get_view_mode())
		if int(_settings.get(Settings.KEY_VIEW_MODE, 0)) != mode:
			_settings[Settings.KEY_VIEW_MODE] = mode
			_sync_settings_to_state()
	if _settings_panel:
		_settings_panel.show_settings(_settings)
