class_name TelemetryBar
extends Control
# telemetry_bar.gd — 顶部遥测条 (视图)。
# 只负责显示与页签信号, 不读 state、不发请求。HudRoot 推送数据。

signal console_tab_pressed
signal authority_tab_pressed
signal settings_tab_pressed

enum ConnState { OFFLINE, CONNECTING, ONLINE, ERROR }

var _conn_state: Label
var _tval_user: Label
var _tval_map: Label
var _tval_seq: Label
var _tval_rtt: Label
var _tval_online: Label
var _console_tab: Button
var _authority_tab: Button
var _settings_tab: Button

func _ready() -> void:
	_conn_state = _find("MainRow/LeftSection/SegConn/ConnState")
	_tval_user = _find("MainRow/LeftSection/SegUser/TvalUser")
	_tval_map = _find("MainRow/LeftSection/SegMap/TvalMap")
	_tval_seq = _find("MainRow/LeftSection/SegSeq/TvalSeq")
	_tval_rtt = _find("MainRow/LeftSection/SegRtt/TvalRtt")
	_tval_online = _find("MainRow/LeftSection/SegOnline/TvalOnline")
	_console_tab = _find("MainRow/RightSection/ConsoleTab")
	_authority_tab = _find("MainRow/RightSection/AuthorityTab")
	_settings_tab = _find("MainRow/RightSection/SettingsTab")
	if _console_tab:
		_console_tab.pressed.connect(func() -> void: console_tab_pressed.emit())
	if _authority_tab:
		_authority_tab.pressed.connect(func() -> void: authority_tab_pressed.emit())
	if _settings_tab:
		_settings_tab.pressed.connect(func() -> void: settings_tab_pressed.emit())
	reset()

func _find(path: String) -> Node:
	return get_node_or_null(path)

func set_connection(state: ConnState) -> void:
	if not _conn_state:
		return
	match state:
		ConnState.OFFLINE:
			_conn_state.text = "离线"
			_conn_state.add_theme_color_override("font_color", HudTheme.STEEL)
		ConnState.CONNECTING:
			_conn_state.text = "连接中"
			_conn_state.add_theme_color_override("font_color", HudTheme.STEEL)
		ConnState.ONLINE:
			_conn_state.text = "已连接"
			_conn_state.add_theme_color_override("font_color", HudTheme.SIGNAL)
		ConnState.ERROR:
			_conn_state.text = "错误"
			_conn_state.add_theme_color_override("font_color", HudTheme.EMBER)

func set_user(id: String) -> void:
	if _tval_user:
		_tval_user.text = id

func set_map(index: int) -> void:
	if _tval_map:
		_tval_map.text = str(index)

func set_sequence(seq: int) -> void:
	if _tval_seq:
		_tval_seq.text = str(seq)

func set_rtt(ms: int) -> void:
	if _tval_rtt:
		_tval_rtt.text = str(ms) + "ms"
		_tval_rtt.add_theme_color_override("font_color", HudTheme.SIGNAL)

func set_online(n: int) -> void:
	if _tval_online:
		_tval_online.text = str(n)

func set_console_open(open: bool) -> void:
	if _console_tab:
		_console_tab.text = "◂ 控制台" if open else "控制台 ▸"

func set_authority_open(open: bool) -> void:
	if _authority_tab:
		_authority_tab.text = "◂ 漂移" if open else "漂移 ▸"

func set_settings_open(open: bool) -> void:
	if _settings_tab:
		_settings_tab.text = "◂ 设置" if open else "设置 ▸"

func reset() -> void:
	set_connection(ConnState.OFFLINE)
	set_user("—")
	if _tval_map:
		_tval_map.text = "—"
	set_sequence(0)
	if _tval_rtt:
		_tval_rtt.text = "—"
		_tval_rtt.remove_theme_color_override("font_color")
	set_online(0)
