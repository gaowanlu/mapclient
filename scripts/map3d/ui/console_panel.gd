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
signal leave_requested ## 离开 3D 地图 (CS_MAP3D_LEAVE_REQ)
signal leave2d_requested ## 离开 2D 地图 (CS_MAP_LEAVE_REQ, 与 3D 独立协议)
signal server_url_changed(url: String) ## 地址被切换/编辑后通知协调层持久化 (不触发连接)

const Config = preload("res://scripts/map3d/config.gd")

const LOG_MAX_LEN := 3000

var _log: RichTextLabel
var _preset_url: OptionButton
var _edit_url: LineEdit
var _last_emitted_url := ""
var _edit_user_id: LineEdit
var _edit_password: LineEdit
var _edit_map_id: LineEdit
var _log_text := ""

func _ready() -> void:
	_log = get_node_or_null("Scroll/VBox/LogEdit")
	_preset_url = get_node_or_null("Scroll/VBox/FieldUrl/PresetUrl")
	_edit_url = get_node_or_null("Scroll/VBox/FieldUrl/FeditUrl")
	_build_url_presets()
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
		_connect_button(actions, "BtnLeave2D", func() -> void: leave2d_requested.emit())
	var back := get_node_or_null("Scroll/VBox/Header/BtnBack")
	if back:
		back.pressed.connect(func() -> void: close_requested.emit())

## 预设下拉: 线上 / 本地调试 / 自定义 (最后项)。选预设回填输入框; 手动改输入框
## 且与所有预设不符时, 下拉自动切到「自定义」。
func _build_url_presets() -> void:
	if _preset_url == null or _edit_url == null:
		return
	for preset: Array in [["线上服务器", Config.WS_URL_PROD], ["本地调试", Config.WS_URL_LOCAL]]:
		var idx := _preset_url.item_count
		_preset_url.add_item(str(preset[0]))
		_preset_url.set_item_metadata(idx, str(preset[1]))
	_preset_url.add_item("自定义")
	_preset_url.item_selected.connect(_on_url_preset_selected)
	_edit_url.text_changed.connect(_on_url_text_changed)
	_edit_url.text = Config.WS_URL_DEFAULT
	_sync_url_preset()
	_last_emitted_url = _edit_url.text.strip_edges()

func _on_url_preset_selected(index: int) -> void:
	if index < 0 or index >= _preset_url.item_count - 1:
		return # 「自定义」项不回填, 保持输入框现状
	_edit_url.text = str(_preset_url.get_item_metadata(index))

func _on_url_text_changed(new_text: String) -> void:
	_sync_url_preset()
	var url := new_text.strip_edges()
	if url != "" and url != _last_emitted_url:
		_last_emitted_url = url
		server_url_changed.emit(url)

func _sync_url_preset() -> void:
	if _preset_url == null or _edit_url == null:
		return
	for i in range(_preset_url.item_count - 1):
		if str(_preset_url.get_item_metadata(i)) == _edit_url.text.strip_edges():
			_preset_url.select(i)
			return
	_preset_url.select(_preset_url.item_count - 1)

## 由协调层在加载持久化设置后调用: 回填上次使用的地址 (不发出变更信号)。
func set_server_url(url: String) -> void:
	if url.strip_edges() == "" or _edit_url == null:
		return
	_edit_url.text = url
	_sync_url_preset()
	_last_emitted_url = url.strip_edges()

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
