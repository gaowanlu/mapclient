class_name ConsolePanel
extends Control
# console_panel.gd — 控制台/连接表单视图。
# 持有连接与登录表单字段与日志区, 只发意图信号, 不访问 Net/State。
# (原先这些按钮由 game_main 直接缓存接管, 现收归本面板, 边界唯一。)

signal close_requested
signal connect_requested(url: String, user_id: String)
signal login_requested(user_id: String, password: String)
signal enter_requested(map_id_text: String)
signal enter2d_requested(map_id_text: String)
signal create_user_requested(user_id: String, password: String)
signal disconnect_requested
signal leave_requested

const Config = preload("res://scripts/map3d/config.gd")

const LOG_MAX_LEN := 3000

var _log: RichTextLabel
var _edit_url: LineEdit
var _edit_user_id: LineEdit
var _edit_password: LineEdit
var _edit_map_id: LineEdit
var _log_text := ""

func _ready() -> void:
	_log = get_node_or_null("Scroll/VBox/LogEdit")
	_edit_url = get_node_or_null("Scroll/VBox/FieldUrl/FeditUrl")
	_edit_user_id = get_node_or_null("Scroll/VBox/FieldRow/FieldUserId/FeditUserId")
	_edit_password = get_node_or_null("Scroll/VBox/FieldRow/FieldPassword/FeditPassword")
	_edit_map_id = get_node_or_null("Scroll/VBox/FieldMapId/FeditMapId")
	var version := get_node_or_null("Scroll/VBox/FieldVersion/VersionValue")
	if version:
		version.text = Config.CLIENT_VERSION
	var actions := get_node_or_null("Scroll/VBox/Actions")
	if actions:
		_connect_button(actions, "BtnConnect", func() -> void:
			connect_requested.emit(_text(_edit_url).strip_edges(), _text(_edit_user_id).strip_edges()))
		_connect_button(actions, "BtnLogin", func() -> void:
			login_requested.emit(_text(_edit_user_id).strip_edges(), _text(_edit_password)))
		_connect_button(actions, "BtnEnter", func() -> void:
			enter_requested.emit(_text(_edit_map_id).strip_edges()))
		_connect_button(actions, "BtnEnter2D", func() -> void:
			enter2d_requested.emit(_text(_edit_map_id).strip_edges()))
		_connect_button(actions, "BtnCreateUser", func() -> void:
			create_user_requested.emit(_text(_edit_user_id).strip_edges(), _text(_edit_password)))
		_connect_button(actions, "BtnDisconnect", func() -> void: disconnect_requested.emit())
		_connect_button(actions, "BtnLeave", func() -> void: leave_requested.emit())
	var back := get_node_or_null("Scroll/VBox/Header/BtnBack")
	if back:
		back.pressed.connect(func() -> void: close_requested.emit())

func _connect_button(actions: Node, button_name: String, handler: Callable) -> void:
	var btn := actions.get_node_or_null(button_name)
	if btn:
		btn.pressed.connect(handler)

## 当前表单中的 userId (登录响应处理需回填 state["userId"], 仍由表单所有者提供)。
func user_id() -> String:
	return _text(_edit_user_id).strip_edges()

func _text(edit: LineEdit) -> String:
	return edit.text if edit else ""

func append_log(msg: String) -> void:
	var line := "  " + Time.get_time_string_from_system() + " " + msg
	_log_text = line + "\n" + _log_text
	if _log_text.length() > LOG_MAX_LEN:
		_log_text = ""
	if _log:
		_log.text = _log_text
		_log.scroll_to_line(0)
