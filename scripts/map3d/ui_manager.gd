extends Control
# ui_manager.gd — HUD 逻辑 (日志面板 / 连接状态 / 遥测 / 聊天 / 控制台)

const Config = preload("res://scripts/map3d/config.gd")
const Settings = preload("res://scripts/map3d/settings.gd")
const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")

## 连接状态机 (offline/connecting/online/error)。
const CONN_OFFLINE := "offline"
const CONN_CONNECTING := "connecting"
const CONN_ONLINE := "online"
const CONN_ERROR := "error"

# ---- 颜色 ----
const C_SIGNAL := Color(0.435, 0.914, 0.690)   # #6fe9b0
const C_AMBER := Color(1.0, 0.784, 0.341)      # #ffc857
const C_EMBER := Color(1.0, 0.365, 0.365)      # #ff5d5d
const C_STEEL := Color(0.561, 0.651, 0.784)   # #8fa6c8
const C_CHAT_TEXT := Color(0.776, 0.839, 0.941)    # #c6d6f0
const C_SYS := Color(0.318, 0.384, 0.490)         # #51627d

# ---- 注入的依赖 (由 orchestrator 调用 init 注入) ----
var _net: Node
var _state: Node

# ---- 缓存的节点引用 (_ready 时缓存) ----
var _log: RichTextLabel
var _conn_state: Label
var _tval_user: Label
var _tval_map: Label
var _tval_seq: Label
var _tval_rtt: Label
var _tval_online: Label
var _console_panel: Control
var _console_back: Button
var _chat_log: RichTextLabel
var _chat_input: LineEdit
var _chat_send: Button
var _chat_input_bar: Control
var _console_tab: Button

var _authority_panel: Control
var _authority_tab: Button
var _authority_back: Button
var _drift_meter: Control
var _drift_val: Label
var _cp_self_local: Label
var _cp_self_server: Label
var _cp_self_id: Label
var _toggle_others: Button
var _others_wrap: ScrollContainer
var _cp_others: VBoxContainer
var _hp_bar: Control
var _hp_fill: ColorRect
var _hp_text: Label
var _killfeed: Control
var _killfeed_vbox: VBoxContainer
var _stat_kills: Label
var _stat_deaths: Label
var _stat_online: Label
var _minimap: Control
var _damage_flash: Control
var _damage_flash_rect: ColorRect
var _bed_prompt: Control
var _bed_prompt_label: Label
var _settings_panel: Control
var _settings_tab: Button
var _settings_back: Button
var _settings_body: VBoxContainer
var _settings_reset: Button
var _settings_done: Button
var _player_controller: Node
var _settings := {}
var _settings_built := false
var _setting_sliders := {}   ## key -> HSlider
var _setting_slider_labels := {}  ## key -> Label (当前值)
var _setting_checks := {}    ## key -> CheckButton
var _setting_view_option: OptionButton
var _crosshair: Control
var _crosshair_tween: Tween  ## 准星 kick 动画 (重触发时先 kill 旧 tween)

var _online_players := 0

# ---- 日志缓冲 (上限 LOG_MAX_LEN 字符) ----
var _log_text := ""
const LOG_MAX_LEN := 3000

# ---- 聊天行缓冲 (上限 CHAT_LINE_MAX 行) ----
var _chat_lines: Array = []

# ---- 控制台展开/收起状态 ----
var _console_open := true

# ---- 漂移面板(独立页面)展开/收起状态 ----
var _authority_open := false

# ---- 设置页面(独立页面)展开/收起状态 ----
var _settings_open := false

# ---- 初始化 (由 orchestrator 调用) ----
func init(net: Node, state: Node) -> void:
	_net = net
	_state = state
	_sync_settings_to_state()
	_inject_state()

## 注入 player_controller: 设置页的视角模式需直接读写其当前模式 (V 键切换不经过 UI)。
func set_player_controller(pc: Node) -> void:
	_player_controller = pc

## 将 state 注入到需要自定义绘制的子控件 (小地图 / 漂移仪表)。
## 这些控件的 _draw() 依赖 _state, 未注入时直接返回导致空白。
func _inject_state() -> void:
	if _minimap and _minimap.has_method("init"):
		_minimap.init(_state)
	if _drift_meter and _drift_meter.has_method("init"):
		_drift_meter.init(_state)

func _ready() -> void:
	_cache_nodes()
	_settings = Settings.load_settings()
	_build_settings_ui()
	# 初始连接状态指示
	set_conn(CONN_OFFLINE)
	# 初始遥测 (与 tscn 默认一致, 显式设置以保证状态明确)
	if _tval_user:
		_tval_user.text = "—"
	if _tval_map:
		_tval_map.text = "—"
	if _tval_seq:
		_tval_seq.text = "0"
	if _tval_rtt:
		_tval_rtt.text = "—"
	if _tval_online:
		_tval_online.text = "0"
	if _chat_log:
		_chat_log.scroll_following = true
	# 控制台默认展开
	set_console(true)
	_wire_signals()

func _cache_nodes() -> void:
	var telem := get_node_or_null("TelemetryBar")
	if telem:
		var left := telem.get_node_or_null("MainRow/LeftSection")
		var right := telem.get_node_or_null("MainRow/RightSection")
		_conn_state = left.get_node_or_null("SegConn/ConnState") if left else null
		_tval_user = left.get_node_or_null("SegUser/TvalUser") if left else null
		_tval_map = left.get_node_or_null("SegMap/TvalMap") if left else null
		_tval_seq = left.get_node_or_null("SegSeq/TvalSeq") if left else null
		_tval_rtt = left.get_node_or_null("SegRtt/TvalRtt") if left else null
		_tval_online = left.get_node_or_null("SegOnline/TvalOnline") if left else null
		_console_tab = right.get_node_or_null("ConsoleTab") if right else null
		_authority_tab = right.get_node_or_null("AuthorityTab") if right else null
		_settings_tab = right.get_node_or_null("SettingsTab") if right else null
	var console := get_node_or_null("ConsolePanel")
	if console:
		_console_panel = console
		_console_back = console.get_node_or_null("Scroll/VBox/Header/BtnBack")
		_log = console.get_node_or_null("Scroll/VBox/LogEdit")
	var chat := get_node_or_null("ChatPanel")
	if chat:
		_chat_log = chat.get_node_or_null("ChatLog")
		_chat_input_bar = chat.get_node_or_null("ChatInputBar")
		_chat_input = chat.get_node_or_null("ChatInputBar/Row/ChatInput")
		_chat_send = chat.get_node_or_null("ChatInputBar/Row/ChatSend")
	
	var authority := get_node_or_null("AuthorityPanel")
	if authority:
		_authority_panel = authority
		_authority_back = authority.get_node_or_null("VBox/Head/BtnBack")
		_drift_meter = authority.get_node_or_null("VBox/DriftMeter")
		_drift_val = authority.get_node_or_null("VBox/DriftRow/DriftVal")
		_cp_self_local = authority.get_node_or_null("VBox/CpSelfLocal")
		_cp_self_server = authority.get_node_or_null("VBox/CpSelfServer")
		_cp_self_id = authority.get_node_or_null("VBox/CpSelfId")
		_toggle_others = authority.get_node_or_null("VBox/ToggleOthers")
		_others_wrap = authority.get_node_or_null("VBox/OthersWrap")
		_cp_others = authority.get_node_or_null("VBox/OthersWrap/CpOthers")
	
	var hp := get_node_or_null("HPBar")
	if hp:
		_hp_bar = hp
		_hp_fill = hp.get_node_or_null("VBox/Bar/Fill")
		_hp_text = hp.get_node_or_null("VBox/Text")
		_stat_kills = hp.get_node_or_null("VBox/StatKills/ValKills")
		_stat_deaths = hp.get_node_or_null("VBox/StatDeaths/ValDeaths")
		_stat_online = hp.get_node_or_null("VBox/StatOnline/ValOnline")
	
	var kf := get_node_or_null("Killfeed")
	if kf:
		_killfeed = kf
		_killfeed_vbox = kf.get_node_or_null("VBox")
	
	var mm := get_node_or_null("Minimap")
	if mm:
		_minimap = mm
	
	var df := get_node_or_null("DamageFlash")
	if df:
		_damage_flash = df
		_damage_flash_rect = df.get_node_or_null("Flash")
	
	var bp := get_node_or_null("BedPrompt")
	if bp:
		_bed_prompt = bp
		_bed_prompt_label = bp.get_node_or_null("Label")
	
	var settings := get_node_or_null("SettingsPanel")
	if settings:
		_settings_panel = settings
		var vbox := settings.get_node_or_null("Center/Panel/Margin/VBox")
		_settings_back = vbox.get_node_or_null("Head/BtnBack") if vbox else null
		_settings_body = vbox.get_node_or_null("Scroll/SettingsBody") if vbox else null
		_settings_reset = vbox.get_node_or_null("Footer/BtnReset") if vbox else null
		_settings_done = vbox.get_node_or_null("Footer/BtnDone") if vbox else null
	
	var ch := get_node_or_null("Crosshair")
	if ch:
		_crosshair = ch

func _wire_signals() -> void:
	# 聊天输入: Enter 发送
	if _chat_input:
		_chat_input.text_submitted.connect(_on_chat_input_submitted)
	if _chat_send:
		_chat_send.pressed.connect(_on_chat_send_pressed)
	if _console_tab:
		_console_tab.pressed.connect(_on_console_tab_pressed)
	if _console_back:
		_console_back.pressed.connect(_on_console_back_pressed)
	if _authority_tab:
		_authority_tab.pressed.connect(_on_authority_tab_pressed)
	if _authority_back:
		_authority_back.pressed.connect(_on_authority_back_pressed)
	if _settings_tab:
		_settings_tab.pressed.connect(_on_settings_tab_pressed)
	if _settings_back:
		_settings_back.pressed.connect(_on_settings_back_pressed)
	if _settings_reset:
		_settings_reset.pressed.connect(_on_settings_reset_pressed)
	if _settings_done:
		_settings_done.pressed.connect(_on_settings_back_pressed)
	if _toggle_others:
		_toggle_others.pressed.connect(_on_toggle_others_pressed)

# ---- 日志 ----
## 前置一行带时间戳的日志; 超过 LOG_MAX_LEN 时清空。
func log(msg: String) -> void:
	var ts := Time.get_time_string_from_system()
	var line := "  " + ts + " " + msg
	_log_text = line + "\n" + _log_text
	if _log_text.length() > LOG_MAX_LEN:
		_log_text = ""
	if _log:
		_log.text = _log_text
		# 滚动到顶部 (新消息在顶)
		_log.scroll_to_line(0)

# ---- 连接状态指示 ----
func set_conn(state: String) -> void:
	if _conn_state:
		_conn_state.text = _state_text(state)
		_conn_state.add_theme_color_override("font_color", _text_color(state))

func _text_color(state: String) -> Color:
	if state == CONN_ONLINE:
		return C_SIGNAL
	if state == CONN_ERROR:
		return C_EMBER
	return C_STEEL

func _state_text(state: String) -> String:
	match state:
		CONN_OFFLINE:
			return "离线"
		CONN_CONNECTING:
			return "连接中"
		CONN_ONLINE:
			return "已连接"
		CONN_ERROR:
			return "错误"
		_:
			return state

## 是否处于"游戏内"输入状态: 已进入地图, 且没有全屏面板/聊天输入占用鼠标。
func is_game_input_active() -> bool:
	if _state == null:
		return false
	if not _state.session.get("entered_map", false):
		return false
	if _state.session.get("chatOpen", false):
		return false
	return not (_console_open or _authority_open or _settings_open)

## 按当前界面状态同步鼠标模式: 游戏内锁定鼠标, 打开面板/聊天时释放鼠标。
func _sync_mouse_mode() -> void:
	if DisplayServer.is_touchscreen_available():
		return
	if is_game_input_active():
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	else:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

# ---- 控制台独立界面 展开/收起 (控制台为全屏覆盖层, 打开时置顶盖住其它 HUD 层) ----
func set_console(open: bool) -> void:
	_console_open = open
	if _console_panel:
		_console_panel.visible = open
		if open:
			# 置顶: 移到兄弟节点最上层, 防止被 TouchControls/ChatPanel 等 HUD 层覆盖
			_console_panel.move_to_front()
			_console_panel.z_index = 100
	if _console_tab:
		_console_tab.text = "◂ 控制台" if open else "控制台 ▸"
	_sync_mouse_mode()

func _on_console_tab_pressed() -> void:
	set_console(not _console_open)

func _on_console_back_pressed() -> void:
	set_console(false)

# ---- 漂移面板独立页面 展开/收起 (全屏覆盖层, 打开时置顶盖住其它 HUD 层) ----
func set_authority(open: bool) -> void:
	_authority_open = open
	if _authority_panel:
		_authority_panel.visible = open
		if open:
			# 置顶: 移到兄弟节点最上层, 防止被其它 HUD 层覆盖
			_authority_panel.move_to_front()
			_authority_panel.z_index = 100
	if _authority_tab:
		_authority_tab.text = "◂ 漂移" if open else "漂移 ▸"
	_sync_mouse_mode()

func _on_authority_tab_pressed() -> void:
	set_authority(not _authority_open)

func _on_authority_back_pressed() -> void:
	set_authority(false)

# ---- 设置页面独立页面 展开/收起 (全屏覆盖层, 打开时置顶盖住其它 HUD 层) ----
func set_settings(open: bool) -> void:
	_settings_open = open
	if _settings_panel:
		_settings_panel.visible = open
		if open:
			# 置顶: 移到兄弟节点最上层, 防止被其它 HUD 层覆盖
			_settings_panel.move_to_front()
			_settings_panel.z_index = 100
			_refresh_settings_ui()
	if _settings_tab:
		_settings_tab.text = "◂ 设置" if open else "设置 ▸"
	_sync_mouse_mode()

func is_settings_open() -> bool:
	return _settings_open

func _on_settings_tab_pressed() -> void:
	set_settings(not _settings_open)

func _on_settings_back_pressed() -> void:
	set_settings(false)

func _on_settings_reset_pressed() -> void:
	_settings = Settings.defaults()
	Settings.save_settings(_settings)
	_sync_settings_to_state()
	_refresh_settings_ui()
	if _player_controller and _player_controller.has_method("set_view_mode"):
		_player_controller.set_view_mode(int(_settings.get(Settings.KEY_VIEW_MODE, 0)))

func _sync_settings_to_state() -> void:
	if _state:
		_state.session["settings"] = _settings

func _persist_settings() -> void:
	_sync_settings_to_state()
	Settings.save_settings(_settings)

## ---- 设置页 UI 构建 (控件由代码生成, 避免 tscn 臃肿; 值来自 _settings) ----
func _build_settings_ui() -> void:
	if _settings_built or not _settings_body:
		return
	_settings_built = true
	# 与其它全屏面板一致的深色面板样式 (tscn 未设 theme, 默认 StyleBox 会偏灰)
	var panel := _settings_panel.get_node_or_null("Center/Panel") if _settings_panel else null
	if panel:
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.035, 0.055, 0.102, 0.98)
		style.border_color = Color(0.435, 0.914, 0.690, 0.45)
		style.set_border_width_all(1)
		style.set_corner_radius_all(8)
		panel.add_theme_stylebox_override("panel", style)

	var view := _make_section("视角")
	_settings_body.add_child(view)
	_make_view_row(view)
	_make_slider_row(view, "视野 (FOV)", Settings.KEY_FOV, Settings.FOV_MIN, Settings.FOV_MAX, 1.0, "%.0f°")
	_make_check_row(view, "移动时 FOV 增益", "奔跑时视野略微放大", Settings.KEY_SPEED_FOV)
	_make_check_row(view, "头部晃动", "移动时镜头轻微上下晃动", Settings.KEY_HEADBOB)
	_make_check_row(view, "上下视角反转", "鼠标上移看向下 (Y 轴翻转)", Settings.KEY_INVERT_Y)

	var sens := _make_section("灵敏度")
	_settings_body.add_child(sens)
	_make_slider_row(sens, "鼠标灵敏度", Settings.KEY_MOUSE_SENS, Settings.SENS_MIN, Settings.SENS_MAX, 0.05, "%.2f×")
	_make_slider_row(sens, "触屏灵敏度", Settings.KEY_TOUCH_SENS, Settings.SENS_MIN, Settings.SENS_MAX, 0.05, "%.2f×")

	var help := _make_section("操作帮助")
	_settings_body.add_child(help)
	var help_text := RichTextLabel.new()
	help_text.bbcode_enabled = true
	help_text.fit_content = true
	help_text.scroll_active = false
	help_text.add_theme_font_size_override("normal_font_size", 11)
	help_text.add_theme_color_override("default_color", C_CHAT_TEXT)
	help_text.text = "[b]移动[/b]  WASD / 方向键\n[b]跳跃[/b]  空格\n[b]瞄准[/b]  鼠标\n[b]射击[/b]  鼠标左键\n[b]视角[/b]  V 切换第一 / 第三人称\n[b]聊天[/b]  T\n[b]上床 / 起床[/b]  E\n[b]返回游戏[/b]  ESC (设置页) 或点击空白处重新锁定鼠标"
	help.add_child(help_text)

	_refresh_settings_ui()

func _make_section(title: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	var lbl := Label.new()
	lbl.text = title
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.add_theme_color_override("font_color", C_SIGNAL)
	box.add_child(lbl)
	box.add_child(HSeparator.new())
	return box

func _make_slider_row(parent: Control, title: String, key: String, min_v: float, max_v: float, step: float, fmt: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var lbl := Label.new()
	lbl.text = title
	lbl.custom_minimum_size = Vector2(120, 0)
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", C_CHAT_TEXT)
	row.add_child(lbl)
	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value_changed.connect(func(v: float) -> void:
		_settings[key] = v
		_persist_settings()
		_update_slider_label(key, v, fmt)
	)
	row.add_child(slider)
	var val := Label.new()
	val.custom_minimum_size = Vector2(52, 0)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val.add_theme_font_size_override("font_size", 11)
	val.add_theme_color_override("font_color", C_AMBER)
	row.add_child(val)
	parent.add_child(row)
	_setting_sliders[key] = slider
	_setting_slider_labels[key] = val

func _make_check_row(parent: Control, title: String, desc: String, key: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var check := CheckButton.new()
	check.text = title
	check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	check.add_theme_font_size_override("font_size", 11)
	check.add_theme_color_override("font_color", C_CHAT_TEXT)
	check.toggled.connect(func(on: bool) -> void:
		_settings[key] = on
		_persist_settings()
	)
	row.add_child(check)
	var d := Label.new()
	d.text = desc
	d.add_theme_font_size_override("font_size", 10)
	d.add_theme_color_override("font_color", C_STEEL)
	row.add_child(d)
	parent.add_child(row)
	_setting_checks[key] = check

func _make_view_row(parent: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var lbl := Label.new()
	lbl.text = "视角模式"
	lbl.custom_minimum_size = Vector2(120, 0)
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", C_CHAT_TEXT)
	row.add_child(lbl)
	var option := OptionButton.new()
	option.add_item("第一人称")
	option.add_item("第三人称")
	option.item_selected.connect(func(idx: int) -> void:
		_settings[Settings.KEY_VIEW_MODE] = idx
		_persist_settings()
		if _player_controller and _player_controller.has_method("set_view_mode"):
			_player_controller.set_view_mode(idx)
	)
	row.add_child(option)
	parent.add_child(row)
	_setting_view_option = option

func _update_slider_label(key: String, value: float, fmt: String) -> void:
	var lbl: Label = _setting_slider_labels.get(key)
	if lbl:
		lbl.text = fmt % value

## 打开/重置时把控件刷新为 _settings; 视角以 player_controller 实际模式为准 (V 键可能已切换)。
func _refresh_settings_ui() -> void:
	if _player_controller and _player_controller.has_method("get_view_mode"):
		var mode := int(_player_controller.get_view_mode())
		if _settings.get(Settings.KEY_VIEW_MODE, 0) != mode:
			_settings[Settings.KEY_VIEW_MODE] = mode
			_sync_settings_to_state()
	for key in _setting_sliders.keys():
		var slider: HSlider = _setting_sliders[key]
		slider.set_value_no_signal(float(_settings.get(key, 0.0)))
		var fmt := "%.0f°" if key == Settings.KEY_FOV else "%.2f×"
		_update_slider_label(key, slider.value, fmt)
	for key in _setting_checks.keys():
		var check: CheckButton = _setting_checks[key]
		check.set_pressed_no_signal(bool(_settings.get(key, false)))
	if _setting_view_option:
		_setting_view_option.select(int(_settings.get(Settings.KEY_VIEW_MODE, 0)))

# ---- 遥测 ----
func mark_seq() -> void:
	if _tval_seq and _state:
		_tval_seq.text = str(_state.session.get("lastSeq"))

## 更新在线玩家计数。
func update_online(n: int) -> void:
	_online_players = n
	if _tval_online:
		_tval_online.text = str(n)
	if _stat_online:
		_stat_online.text = str(n)

## 离开地图/断开连接后复位遥测: 清身份/地图/RTT/在线数, HP 回默认。
## 登录态清理 (selfId 置空) 由 game_main 的 _exit_map_locally 负责, 本函数只管显示。
func reset_telemetry() -> void:
	if _tval_user:
		_tval_user.text = "—"
	if _tval_map:
		_tval_map.text = "—"
	if _tval_seq:
		_tval_seq.text = "0"
	if _tval_rtt:
		_tval_rtt.text = "—"
	if _tval_rtt:
		_tval_rtt.remove_theme_color_override("font_color")
	update_online(0)
	if _state:
		_state.session["myHp"] = 200
		_state.session["myMaxHp"] = 200
		_state.session["kills"] = 0
		_state.session["deaths"] = 0
	update_hp_ui()

func update_user(id: String) -> void:
	if _tval_user:
		_tval_user.text = id

func update_map(index: int) -> void:
	if _tval_map:
		_tval_map.text = str(index)

func update_rtt(ms: int) -> void:
	if _tval_rtt:
		_tval_rtt.text = str(ms) + "ms"
		_tval_rtt.add_theme_color_override("font_color", C_SIGNAL)

# ---- 聊天 (日志常驻左侧, 输入仅在使用时出现) ----
## 追加一行聊天文本 (bbcode 着色: 自己的 cid 用 signal 绿, 他人用 amber)。
func add_chat_line(sender_id: String, text: String) -> void:
	_chat_lines.append({"id": sender_id, "text": text})
	while _chat_lines.size() > Config.CHAT_LINE_MAX:
		_chat_lines.remove_at(0)
	if _chat_log:
		_chat_log.scroll_following = true
		_rebuild_chat_text()

func _rebuild_chat_text() -> void:
	if not _chat_log:
		return
	var self_id: String = ""
	if _state:
		self_id = str(_state.session.get("selfId"))
	var bbcode := ""
	for line in _chat_lines:
		var cls := "self" if String(line["id"]) == self_id else "other"
		var cid := "[color=#%s]%s[/color]" % ["6fe9b0" if cls == "self" else "ffc857", String(line["id"])]
		var msg := "[color=#c6d6f0]%s[/color]" % String(line["text"])
		bbcode += cid + " " + msg + "\n"
	_chat_log.text = bbcode

func send_chat() -> void:
	if not _net:
		return
	var text := _chat_input.text.strip_edges()
	if text.is_empty():
		return
	var msg := {"msg": text.substr(0, Config.CHAT_MAX_LEN)}
	_net.send("ProtoCSReqMap3DChat", msg, ProtoCmdScript.ProtoCmd.CS_REQ_MAP3D_CHAT)
	close_chat()

## 打开聊天输入 (T 键): 显示输入栏, 释放鼠标以便点击发送按钮
func open_chat() -> void:
	var session: Dictionary = _state.session
	# 如果聊天已打开或尚未登录, 则忽略
	if session.get("chatOpen", false) or _my_id().is_empty():
		return
	if not _chat_input:
		return
	session["chatOpen"] = true
	if _chat_input_bar:
		_chat_input_bar.visible = true
	_chat_input.text = ""
	_chat_input.grab_focus()
	# 释放鼠标, 让用户能看到输入内容并点击发送按钮
	_sync_mouse_mode()

## 关闭聊天输入: 隐藏输入栏, 重新捕获鼠标恢复游戏
func close_chat() -> void:
	var session: Dictionary = _state.session
	if not session.get("chatOpen", false):
		return  # 聊天未打开, 则忽略
	if _chat_input:
		_chat_input.text = ""
		_chat_input.release_focus()
	if _chat_input_bar:
		_chat_input_bar.visible = false
	session["chatOpen"] = false
	# 重新捕获鼠标, 恢复游戏视角
	_sync_mouse_mode()

func _my_id() -> String:
	var state := _state
	if state == null:
		return ""
	if state.session == null:
		return ""
	return str(state.session.get("selfId", ""))

func _on_chat_input_submitted(_text: String) -> void:
	send_chat()

func _on_chat_send_pressed() -> void:
	send_chat()

# ---- 击杀播报 ----
## 添加一条击杀播报, 4 秒后自动移除。
func killfeed(text: String) -> void:
	if not _killfeed_vbox:
		return
	var line := _make_killfeed_line(text)
	_killfeed_vbox.add_child(line)
	# 限制最多 6 行
	while _killfeed_vbox.get_child_count() > 6:
		var old := _killfeed_vbox.get_child(0)
		_killfeed_vbox.remove_child(old)
		old.queue_free()
	# 4 秒后自动移除
	var timer := get_tree().create_timer(4.0)
	timer.timeout.connect(func():
		if is_instance_valid(line):
			_killfeed_vbox.remove_child(line)
			line.queue_free()
	)

func _make_killfeed_line(text: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_color_override("font_color", C_EMBER)
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return lbl

# ---- 生命条 ----
## 更新生命条 (width + 文本)。
func update_hp_ui() -> void:
	if not _state:
		return
	var session: Dictionary = _state.session
	var my_hp: int = int(session.get("myHp", 200))
	var my_max_hp: int = int(session.get("myMaxHp", 200))
	var hp_pct := clampf(float(my_hp) / float(max(1, my_max_hp)), 0.0, 1.0)
	if _hp_fill and _hp_fill.get_parent():
		var bar_width: float = _hp_fill.get_parent().size.x
		_hp_fill.size.x = bar_width * hp_pct
	if _hp_text:
		_hp_text.text = "HP %d / %d" % [my_hp, my_max_hp]
	if _stat_kills:
		_stat_kills.text = str(session.get("kills", 0))
	if _stat_deaths:
		_stat_deaths.text = str(session.get("deaths", 0))
	if _stat_online:
		_stat_online.text = str(_online_players)

## 受击闪红 (opacity 0.8 → 0, 0.5s 淡出)。
func flash_damage() -> void:
	if _damage_flash_rect:
		_damage_flash_rect.color.a = 0.8
		var tween := _damage_flash_rect.create_tween()
		tween.tween_property(_damage_flash_rect, "color:a", 0.0, 0.5)
		tween.set_ease(Tween.EASE_OUT)
		tween.set_trans(Tween.TRANS_QUAD)

## 准星后坐力动画 (scale 1.9→1, modulate.a 0.35→1, 0.14s, ease-out)。
func kick_crosshair() -> void:
	if not _crosshair:
		return
	# 重触发: 先 kill 旧 tween
	if _crosshair_tween and _crosshair_tween.is_valid():
		_crosshair_tween.kill()
	_crosshair.scale = Vector2(1.9, 1.9)
	_crosshair.modulate.a = 0.35
	_crosshair_tween = _crosshair.create_tween()
	_crosshair_tween.set_ease(Tween.EASE_OUT)
	_crosshair_tween.set_trans(Tween.TRANS_QUAD)
	_crosshair_tween.tween_property(_crosshair, "scale", Vector2.ONE, 0.14)
	_crosshair_tween.parallel().tween_property(_crosshair, "modulate:a", 1.0, 0.14)

# ---- 睡眠/床交互提示 ----
## 更新睡眠状态 UI (床提示)。
func update_sleep_ui(sleeping: bool) -> void:
	if _bed_prompt:
		_bed_prompt.visible = sleeping
	if _bed_prompt_label:
		_bed_prompt_label.text = "睡觉中 · 按 E 起床" if sleeping else "按 E 上床睡觉"

## 更新床提示 (靠近空床时显示)。
func update_bed_prompt() -> void:
	if not _state:
		return
	var session: Dictionary = _state.session
	var self_id: String = str(session.get("selfId", ""))
	if self_id.is_empty():
		return
	if session.get("selfSleeping", false):
		if _bed_prompt:
			_bed_prompt.visible = true
		return
	# 检查是否有空床 (最近床)
	var store: Dictionary = _state.store
	var beds: Dictionary = store.get("beds", {})
	var self_pos: Vector3 = store.get("localPos", Vector3.ZERO)
	var in_range := false
	for bed_id in beds.keys():
		var bed = beds[bed_id]
		if bed.get("sleeper", null) != null:
			continue  # 有人, 不可选
		var dist_sq: float = (self_pos.x - bed.x) * (self_pos.x - bed.x) + (self_pos.z - bed.z) * (self_pos.z - bed.z)
		if dist_sq <= 12.25:  # 3.5^2 = 12.25 (interaction_range^2)
			in_range = true
			break
	if _bed_prompt:
		_bed_prompt.visible = in_range
	if _bed_prompt_label:
		_bed_prompt_label.text = "按 E 上床睡觉" if in_range else ""

# ---- 坐标校准/漂移仪表 ----
func update_coord_panel(dt: float) -> void:
	if not _state:
		return
	var session: Dictionary = _state.session
	var store: Dictionary = _state.store

	# 累积时间, 每 0.1s 更新一次
	var accum: float = session.get("cpAccum", 0.0) + dt
	if accum < 0.1:
		session["cpAccum"] = accum
		return
	session["cpAccum"] = 0.0

	var self_id: String = str(session.get("selfId", ""))
	if self_id.is_empty():
		if _drift_val:
			_drift_val.text = "—"
		return

	# 漂移指标: 使用回滚重放时的预测误差 (同一 seq 的本机预测 vs 服务器权威),
	# 由 player_controller.reconcile_self 写入, 不受网络延迟影响。
	var drift: float = float(session.get("lastDrift", 0.0))

	# 更新漂移值颜色 (good=signal, warn=amber)
	var drift_good: bool = drift < Config.DRIFT_GOOD_THRESHOLD
	session["driftGood"] = drift_good
	if _drift_val:
		_drift_val.text = "%.1f" % drift
		_drift_val.add_theme_color_override("font_color", C_SIGNAL if drift_good else C_AMBER)

	# 推动画条 (40 点缓冲)
	var drift_buf: Array = store.get("driftBuf", [])
	drift_buf.append(drift)
	while drift_buf.size() > 40:
		drift_buf.remove_at(0)

	# 触发小地图重绘
	if _minimap:
		_minimap.queue_redraw()

	# 触发drift meter重绘
	if _drift_meter:
		_drift_meter.queue_redraw()

	# 更新坐标显示
	var local_pos: Vector3 = store.get("localPos", Vector3.ZERO)
	var server_pos: Vector3 = store.get("serverPos", Vector3.ZERO)
	if _cp_self_id:
		_cp_self_id.text = "我的ID: %s" % [self_id]
	if _cp_self_local:
		_cp_self_local.text = "本机(预测): X%.1f Y%.1f Z%.1f" % [local_pos.x, local_pos.y, local_pos.z]
	if _cp_self_server:
		_cp_self_server.text = "服务器: X%.1f Y%.1f Z%.1f" % [server_pos.x, server_pos.y, server_pos.z]

	# 更新其他玩家列表
	if _cp_others:
		for child in _cp_others.get_children():
			_cp_others.remove_child(child)
			child.queue_free()
		var players: Dictionary = store.get("players", {})
		var self_id_inner: String = str(session.get("selfId", ""))
		var other_count := 0
		var other_ids := []
		for pid in players.keys():
			if pid != self_id_inner:
				other_ids.append(pid)
				other_count += 1
		if _toggle_others:
			_toggle_others.text = "其他玩家 (%d) %s" % [other_count, "▴" if session.get("othersOpen", false) else "▾"]
		if other_count == 0:
			var empty_lbl := Label.new()
			empty_lbl.text = "暂无其他玩家"
			empty_lbl.add_theme_font_size_override("font_size", 10)
			empty_lbl.add_theme_color_override("font_color", C_SYS)
			_cp_others.add_child(empty_lbl)
		else:
			for pid in other_ids:
				var p: Dictionary = players[pid]
				var t: Vector3 = p.get("target_pos", Vector3.ZERO)
				var name_str := "[%s] X%.2f Y%.2f Z%.2f" % [pid, t.x, t.y, t.z]
				var line := Label.new()
				line.text = name_str
				line.add_theme_font_size_override("font_size", 10)
				line.add_theme_color_override("font_color", C_STEEL)
				_cp_others.add_child(line)

func _on_toggle_others_pressed() -> void:
	if not _state:
		return
	var session: Dictionary = _state.session
	var others_open: bool = not session.get("othersOpen", false)
	session["othersOpen"] = others_open
	if _others_wrap:
		_others_wrap.visible = others_open
	# 点击只切换可见性; 按钮文本由 update_coord_panel 每 100ms 刷新

# ---- 小地图 ----
func draw_minimap() -> void:
	if not _state or not _minimap:
		return
	# 触发小地图重绘
	_minimap.queue_redraw()
