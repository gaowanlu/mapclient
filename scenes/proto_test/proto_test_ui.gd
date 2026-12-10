extends Control
# =========================================================
#  协议通信测试 UI
#   左：命令选择 -> 动态字段编辑器 -> 发送
#   右：实时收发日志
#
#  字段编辑器依据消息类的字段元数据（PBField 的 name/type/rule）
#  动态生成输入控件，新增消息类型无需改动本脚本。
# =========================================================

const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")
const ProtoExampleScript = preload("res://scripts/proto_res/proto_example.gd")
const WsProtoClientScript = preload("res://scenes/proto_test/ws_proto_client.gd")

const DEFAULT_URL := "wss://mfavant.duckdns.org:20026"

# cmd -> 消息类名（用于动态实例化与解析）
const CMD_TO_CLASS := {
	0: "ProtoCSReqExample",
	1: "ProtoCSResExample",
	2001: "ProtoCSReqLogin",
	2002: "ProtoCSResLogin",
	2003: "ProtoCSMapNotifyInitData",
	2004: "ProtoCSReqMapPing",
	2005: "ProtoCSResMapPong",
	2006: "ProtoCSReqMapInput",
	2007: "ProtoCSMapNotifyStateData",
	2008: "ProtoCSMapEnterReq",
	2009: "ProtoCSMapEnterRes",
	2010: "ProtoCSMapLeaveReq",
	2011: "ProtoCSMapLeaveRes",
	2012: "ProtoCSMap3DNotifyInitData",
	2013: "ProtoCSReqMap3DPing",
	2014: "ProtoCSResMap3DPong",
	2015: "ProtoCSReqMap3DInput",
	2016: "ProtoCSMap3DNotifyStateData",
	2017: "ProtoCSMap3DEnterReq",
	2018: "ProtoCSMap3DEnterRes",
	2019: "ProtoCSMap3DLeaveReq",
	2020: "ProtoCSMap3DLeaveRes",
	2021: "ProtoCSReqMap3DShoot",
	2022: "ProtoCSResMap3DShoot",
	2023: "ProtoCSMap3DNotifyBullet",
	2024: "ProtoCSMap3DNotifyHitPlayer",
	2025: "ProtoCSMap3DNotifyPlayerHurt",
	2026: "ProtoCSMap3DNotifyMapData",
	2027: "ProtoCSMap3DNotifyBulletWallHit",
	2028: "ProtoCSReqMap3DChat",
	2029: "ProtoCSMap3DNotifyChat",
	2030: "ProtoCSReqMap3DSleep",
	2031: "ProtoCSMap3DNotifySleep",
	3003: "ProtoCSReqCreateUser",
	3004: "ProtoCSResCreateUser",
}

var client: Node

var url_edit: LineEdit
var connect_button: Button
var status_label: Label
var cmd_option: OptionButton
var cmd_value_edit: LineEdit
var hex_mode_check: CheckBox
var hex_edit: LineEdit
var fields_scroll: ScrollContainer
var fields_container: VBoxContainer
var log_text: RichTextLabel

var _field_widgets := {}
var _current_cmd := -1
var _class_registry := {}
var _ws_connected := false
# 防止程序化设置 cmd_value_edit.text 时再次触发 _on_cmd_value_changed 造成重复重建
var _updating_cmd := false

# =========================================================
#  工具函数
# =========================================================

## 解析十六进制字符串为整数（支持 "0x" 前缀）
func _parse_hex(hex: String) -> int:
	var h := hex.strip_edges()
	if h.begins_with("0x") or h.begins_with("0X"):
		h = h.substr(2)
	if h.is_empty():
		return 0
	var result := 0
	for i in h.length():
		var c := h.unicode_at(i)
		if c >= 48 and c <= 57:  # '0'-'9'
			result = result * 16 + (c - 48)
		elif c >= 65 and c <= 70:  # 'A'-'F'
			result = result * 16 + (c - 55)
		elif c >= 97 and c <= 102:  # 'a'-'f'
			result = result * 16 + (c - 87)
		else:
			return -1  # 无效字符
	return result

## 解析十六进制字符串为字节数组
func _parse_hex_to_bytes(hex: String) -> PackedByteArray:
	var h := hex.strip_edges()
	if h.begins_with("0x") or h.begins_with("0X"):
		h = h.substr(2)
	var bytes := PackedByteArray()
	for i in range(0, h.length(), 2):
		if i + 1 < h.length():
			var byte_str := h.substr(i, 2)
			var byte_value := _parse_hex(byte_str)
			if byte_value >= 0:
				bytes.append(byte_value & 0xFF)
	return bytes

func _ready() -> void:
	_build_ui()
	_build_class_registry()
	_create_client()
	_populate_cmd_options()
	_set_status("未连接", Color(0.9, 0.5, 0.5))

# GDScript 无法通过字符串动态取回内部类（script.get("X") 会与 Object.get()
# 冲突而解析失败），因此用静态引用建一张 "类名 -> 类" 的注册表。
func _build_class_registry() -> void:
	_class_registry["ProtoCSReqExample"] = ProtoExampleScript.ProtoCSReqExample
	_class_registry["ProtoCSResExample"] = ProtoExampleScript.ProtoCSResExample
	_class_registry["ProtoCSReqLogin"] = ProtoExampleScript.ProtoCSReqLogin
	_class_registry["ProtoCSResLogin"] = ProtoExampleScript.ProtoCSResLogin
	_class_registry["ProtoCSMapNotifyInitData"] = ProtoExampleScript.ProtoCSMapNotifyInitData
	_class_registry["ProtoCSReqMapPing"] = ProtoExampleScript.ProtoCSReqMapPing
	_class_registry["ProtoCSResMapPong"] = ProtoExampleScript.ProtoCSResMapPong
	_class_registry["ProtoCSReqMapInput"] = ProtoExampleScript.ProtoCSReqMapInput
	_class_registry["ProtoCSMapNotifyStateData"] = ProtoExampleScript.ProtoCSMapNotifyStateData
	_class_registry["ProtoCSMapEnterReq"] = ProtoExampleScript.ProtoCSMapEnterReq
	_class_registry["ProtoCSMapEnterRes"] = ProtoExampleScript.ProtoCSMapEnterRes
	_class_registry["ProtoCSMapLeaveReq"] = ProtoExampleScript.ProtoCSMapLeaveReq
	_class_registry["ProtoCSMapLeaveRes"] = ProtoExampleScript.ProtoCSMapLeaveRes
	_class_registry["ProtoCSMap3DNotifyInitData"] = ProtoExampleScript.ProtoCSMap3DNotifyInitData
	_class_registry["ProtoCSReqMap3DPing"] = ProtoExampleScript.ProtoCSReqMap3DPing
	_class_registry["ProtoCSResMap3DPong"] = ProtoExampleScript.ProtoCSResMap3DPong
	_class_registry["ProtoCSReqMap3DInput"] = ProtoExampleScript.ProtoCSReqMap3DInput
	_class_registry["ProtoCSMap3DNotifyStateData"] = ProtoExampleScript.ProtoCSMap3DNotifyStateData
	_class_registry["ProtoCSMap3DEnterReq"] = ProtoExampleScript.ProtoCSMap3DEnterReq
	_class_registry["ProtoCSMap3DEnterRes"] = ProtoExampleScript.ProtoCSMap3DEnterRes
	_class_registry["ProtoCSMap3DLeaveReq"] = ProtoExampleScript.ProtoCSMap3DLeaveReq
	_class_registry["ProtoCSMap3DLeaveRes"] = ProtoExampleScript.ProtoCSMap3DLeaveRes
	_class_registry["ProtoCSReqMap3DShoot"] = ProtoExampleScript.ProtoCSReqMap3DShoot
	_class_registry["ProtoCSResMap3DShoot"] = ProtoExampleScript.ProtoCSResMap3DShoot
	_class_registry["ProtoCSMap3DNotifyBullet"] = ProtoExampleScript.ProtoCSMap3DNotifyBullet
	_class_registry["ProtoCSMap3DNotifyHitPlayer"] = ProtoExampleScript.ProtoCSMap3DNotifyHitPlayer
	_class_registry["ProtoCSMap3DNotifyPlayerHurt"] = ProtoExampleScript.ProtoCSMap3DNotifyPlayerHurt
	_class_registry["ProtoCSMap3DNotifyMapData"] = ProtoExampleScript.ProtoCSMap3DNotifyMapData
	_class_registry["ProtoCSMap3DNotifyBulletWallHit"] = ProtoExampleScript.ProtoCSMap3DNotifyBulletWallHit
	_class_registry["ProtoCSReqMap3DChat"] = ProtoExampleScript.ProtoCSReqMap3DChat
	_class_registry["ProtoCSMap3DNotifyChat"] = ProtoExampleScript.ProtoCSMap3DNotifyChat
	_class_registry["ProtoCSReqMap3DSleep"] = ProtoExampleScript.ProtoCSReqMap3DSleep
	_class_registry["ProtoCSMap3DNotifySleep"] = ProtoExampleScript.ProtoCSMap3DNotifySleep
	_class_registry["ProtoCSReqCreateUser"] = ProtoExampleScript.ProtoCSReqCreateUser
	_class_registry["ProtoCSResCreateUser"] = ProtoExampleScript.ProtoCSResCreateUser

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var root := MarginContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(root)

	var outer := VBoxContainer.new()
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(outer)

	# ---------- 连接区 ----------
	var conn_bar := HBoxContainer.new()
	conn_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer.add_child(conn_bar)

	var url_label := Label.new()
	url_label.text = " 服务器地址:"
	conn_bar.add_child(url_label)

	url_edit = LineEdit.new()
	url_edit.text = DEFAULT_URL
	url_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	url_edit.select_all_on_focus = true
	url_edit.placeholder_text = "例如: wss://example.com:8080"
	conn_bar.add_child(url_edit)

	status_label = Label.new()
	status_label.name = "ConnectionStatus"
	status_label.text = "未连接"
	status_label.modulate = Color(0.9, 0.5, 0.5)
	conn_bar.add_child(status_label)

	connect_button = Button.new()
	connect_button.text = "连接"
	connect_button.connect("pressed", _on_connect_pressed)
	connect_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	conn_bar.add_child(connect_button)

	# ---------- 命令输入区 ----------
	var cmd_bar := HBoxContainer.new()
	cmd_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer.add_child(cmd_bar)

	var cmd_label := Label.new()
	cmd_label.text = " 命令:"
	cmd_bar.add_child(cmd_label)

	cmd_option = OptionButton.new()
	cmd_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cmd_option.connect("item_selected", _on_cmd_option_selected)
	cmd_bar.add_child(cmd_option)

	var cmd_value_label := Label.new()
	cmd_value_label.text = " cmd号:"
	cmd_bar.add_child(cmd_value_label)

	cmd_value_edit = LineEdit.new()
	cmd_value_edit.placeholder_text = "如 2001"
	cmd_value_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cmd_value_edit.connect("text_changed", _on_cmd_value_changed)
	cmd_bar.add_child(cmd_value_edit)
	_current_cmd = 2001
	cmd_value_edit.text = "2001"

	var hex_mode := CheckBox.new()
	hex_mode.text = "原始字节 (hex)"
	hex_mode.tooltip_text = "勾选后命令号按十进制或十六进制 (0xNNN) 解析，协议体直接填 hex 发送"
	hex_mode.connect("pressed", _on_hex_mode_toggled)
	outer.add_child(hex_mode)
	hex_mode_check = hex_mode

	# ---------- 协议体输入区 ----------
	var input_split := HSplitContainer.new()
	input_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	input_split.split_offset = 320
	outer.add_child(input_split)

	# 左侧：字段编辑器 / 原始字节输入
	var editor_box := VBoxContainer.new()
	editor_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	editor_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	input_split.add_child(editor_box)

	# 字段编辑模式：滚动容器 + 动态字段
	fields_scroll = ScrollContainer.new()
	fields_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fields_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	fields_scroll.size_flags_stretch_ratio = 0.9
	editor_box.add_child(fields_scroll)

	fields_container = VBoxContainer.new()
	fields_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fields_container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	fields_scroll.add_child(fields_container)

	# 原始字节模式：hex 输入框（默认隐藏）
	hex_edit = LineEdit.new()
	hex_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hex_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hex_edit.size_flags_stretch_ratio = 0.9
	hex_edit.placeholder_text = "输入 hex 字节流 (如 0a 1b 2c)"
	hex_edit.visible = false
	editor_box.add_child(hex_edit)

	var send_btn := Button.new()
	send_btn.text = "发送"
	send_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	send_btn.connect("pressed", _on_send_pressed)
	editor_box.add_child(send_btn)

	# 右侧：日志
	var log_box := VBoxContainer.new()
	log_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	log_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	input_split.add_child(log_box)

	var log_header := HBoxContainer.new()
	log_box.add_child(log_header)

	var log_label := Label.new()
	log_label.text = " 消息日志"
	log_header.add_child(log_label)

	var clear_log_btn := Button.new()
	clear_log_btn.text = "清空"
	clear_log_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
	clear_log_btn.connect("pressed", _on_clear_log_pressed)
	log_header.add_child(clear_log_btn)

	log_text = RichTextLabel.new()
	log_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	log_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_text.size_flags_stretch_ratio = 0.9
	log_text.scroll_following = true
	log_text.fit_content = true
	log_box.add_child(log_text)

func _create_client() -> void:
	if client:
		client.queue_free()
	client = WsProtoClientScript.new()
	add_child(client)
	client.connect("signal_connected", _on_client_connected)
	client.connect("signal_disconnected", _on_client_disconnected)
	client.connect("signal_message", _on_client_message)

func _populate_cmd_options() -> void:
	cmd_option.clear()
	# 按 cmd 数字升序
	var cmds := CMD_TO_CLASS.keys()
	cmds.sort()
	var default_index := -1
	for i in range(cmds.size()):
		var cmd: int = cmds[i]
		var msg_class: String = CMD_TO_CLASS[cmd]
		cmd_option.add_item("%d (%s)" % [cmd, msg_class], cmd)
		if cmd == 2001:
			default_index = i
	if default_index < 0 and cmd_option.item_count > 0:
		default_index = 0
	if default_index >= 0:
		cmd_option.select(default_index)
		_on_cmd_option_selected(default_index)

func _on_cmd_option_selected(index: int) -> void:
	var cmd: int = cmd_option.get_item_id(index)
	_updating_cmd = true
	cmd_value_edit.text = str(cmd)
	_updating_cmd = false
	_current_cmd = cmd
	_build_field_editor(cmd)

func _on_cmd_value_changed(new_text: String) -> void:
	# 用户直接在输入框修改 cmd 号
	if _updating_cmd:
		return
	var text := new_text.strip_edges()
	if text.is_empty():
		return
	var cmd := -1
	if text.begins_with("0x") or text.begins_with("0X"):
		cmd = _parse_hex(text.substr(2))
	elif text.is_valid_int():
		cmd = int(text)
	if cmd > 0:
		_current_cmd = cmd
		_build_field_editor(cmd)

func _build_field_editor(cmd: int) -> void:
	if fields_container == null:
		return
	# 清空现有字段：先立即摘除旧控件（避免 queue_free 延迟一帧导致新旧字段同屏），再排队释放
	for child in fields_container.get_children():
		fields_container.remove_child(child)
		child.queue_free()
	_field_widgets.clear()

	var msg_class: String = CMD_TO_CLASS.get(cmd, "")
	if msg_class == "":
		var label := Label.new()
		label.text = "未知命令号 (cmd=%d)，请使用原始字节模式" % cmd
		label.modulate = Color(0.9, 0.5, 0.5)
		fields_container.add_child(label)
		return

	var msg: Object = _make_message_instance(msg_class)
	if msg == null:
		push_error("无法创建消息类: %s" % msg_class)
		return

	# 遍历消息的所有字段（PBField 元数据）
	var field_dict: Dictionary = msg.data
	var tags := field_dict.keys()
	# 按 tag 排序，保证字段显示顺序稳定
	tags.sort()
	for tag in tags:
		var service = field_dict[tag]
		var field_name: String = service.field.name
		var field_type: int = service.field.type
		# 类型名（用于显示）
		var type_string := _field_type_to_string(field_type)
		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		fields_container.add_child(row)

		# 字段名标签
		var name_label := Label.new()
		name_label.text = "%s (%s):" % [field_name, type_string]
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.custom_minimum_size.x = 120
		row.add_child(name_label)

		# 根据类型生成输入控件（_make_field_widget 内部已 add_child 并登记到 _field_widgets）
		_make_field_widget(field_name, field_type, row)

func _field_type_to_string(type: int) -> String:
	match type:
		ProtoCmdScript.PB_DATA_TYPE.INT32, \
		ProtoCmdScript.PB_DATA_TYPE.INT64, \
		ProtoCmdScript.PB_DATA_TYPE.UINT32, \
		ProtoCmdScript.PB_DATA_TYPE.UINT64, \
		ProtoCmdScript.PB_DATA_TYPE.FIXED32, \
		ProtoCmdScript.PB_DATA_TYPE.FIXED64, \
		ProtoCmdScript.PB_DATA_TYPE.SFIXED32, \
		ProtoCmdScript.PB_DATA_TYPE.SFIXED64, \
		ProtoCmdScript.PB_DATA_TYPE.SINT32, \
		ProtoCmdScript.PB_DATA_TYPE.SINT64:
			return "number"
		ProtoCmdScript.PB_DATA_TYPE.FLOAT, \
		ProtoCmdScript.PB_DATA_TYPE.DOUBLE:
			return "number"
		ProtoCmdScript.PB_DATA_TYPE.BOOL:
			return "bool"
		ProtoCmdScript.PB_DATA_TYPE.STRING:
			return "string"
		ProtoCmdScript.PB_DATA_TYPE.BYTES:
			return "bytes"
		ProtoCmdScript.PB_DATA_TYPE.MESSAGE:
			return "message"
		ProtoCmdScript.PB_DATA_TYPE.MAP:
			return "map"
		_:
			return "unknown"

func _make_field_widget(field_name: String, field_type: int, parent: Control) -> Control:
	match field_type:
		ProtoCmdScript.PB_DATA_TYPE.STRING:
			var edit := LineEdit.new()
			edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			edit.placeholder_text = "输入 %s 值" % field_name
			parent.add_child(edit)
			_field_widgets[field_name] = edit
			return edit

		ProtoCmdScript.PB_DATA_TYPE.INT32, \
		ProtoCmdScript.PB_DATA_TYPE.UINT32, \
		ProtoCmdScript.PB_DATA_TYPE.INT64, \
		ProtoCmdScript.PB_DATA_TYPE.UINT64, \
		ProtoCmdScript.PB_DATA_TYPE.FIXED32, \
		ProtoCmdScript.PB_DATA_TYPE.FIXED64, \
		ProtoCmdScript.PB_DATA_TYPE.SFIXED32, \
		ProtoCmdScript.PB_DATA_TYPE.SFIXED64, \
		ProtoCmdScript.PB_DATA_TYPE.SINT32, \
		ProtoCmdScript.PB_DATA_TYPE.SINT64, \
		ProtoCmdScript.PB_DATA_TYPE.FLOAT, \
		ProtoCmdScript.PB_DATA_TYPE.DOUBLE, \
		ProtoCmdScript.PB_DATA_TYPE.ENUM:
			var edit := LineEdit.new()
			edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			edit.placeholder_text = "输入数字"
			parent.add_child(edit)
			_field_widgets[field_name] = edit
			return edit

		ProtoCmdScript.PB_DATA_TYPE.BOOL:
			var check := CheckBox.new()
			check.text = " "
			check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			parent.add_child(check)
			_field_widgets[field_name] = check
			return check

		ProtoCmdScript.PB_DATA_TYPE.BYTES:
			var edit := LineEdit.new()
			edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			edit.placeholder_text = "输入字节 (hex 或 0x..)"
			parent.add_child(edit)
			_field_widgets[field_name] = edit
			return edit

		ProtoCmdScript.PB_DATA_TYPE.MESSAGE, \
		ProtoCmdScript.PB_DATA_TYPE.MAP:
			var label := Label.new()
			label.text = "(暂不支持嵌套消息/地图)"
			label.modulate = Color(0.7, 0.7, 0.7)
			parent.add_child(label)
			return null

		_:
			var label := Label.new()
			label.text = "未知类型"
			parent.add_child(label)
			return null

func _read_field_value(field_name: String, widget: Node, field_type: int):
	match field_type:
		ProtoCmdScript.PB_DATA_TYPE.STRING:
			var text: String = ""
			if widget is LineEdit:
				text = widget.text
			elif widget is TextEdit:
				text = widget.text
			return text
		ProtoCmdScript.PB_DATA_TYPE.BOOL:
			if widget is Button:
				return widget.button_pressed
			return false
		ProtoCmdScript.PB_DATA_TYPE.INT32, \
		ProtoCmdScript.PB_DATA_TYPE.INT64, \
		ProtoCmdScript.PB_DATA_TYPE.UINT32, \
		ProtoCmdScript.PB_DATA_TYPE.UINT64, \
		ProtoCmdScript.PB_DATA_TYPE.FIXED32, \
		ProtoCmdScript.PB_DATA_TYPE.FIXED64, \
		ProtoCmdScript.PB_DATA_TYPE.SFIXED32, \
		ProtoCmdScript.PB_DATA_TYPE.SFIXED64, \
		ProtoCmdScript.PB_DATA_TYPE.SINT32, \
		ProtoCmdScript.PB_DATA_TYPE.SINT64:
			var text: String = ""
			if widget is LineEdit:
				text = widget.text.strip_edges()
			elif widget is TextEdit:
				text = widget.text.strip_edges()
			if text.is_empty():
				return 0
			if text.begins_with("0x") or text.begins_with("0X"):
				return _parse_hex(text.substr(2))
			return int(text)
		ProtoCmdScript.PB_DATA_TYPE.FLOAT, \
		ProtoCmdScript.PB_DATA_TYPE.DOUBLE:
			var text: String = ""
			if widget is LineEdit:
				text = widget.text.strip_edges()
			elif widget is TextEdit:
				text = widget.text.strip_edges()
			if text.is_empty():
				return 0.0
			return float(text)
		ProtoCmdScript.PB_DATA_TYPE.BYTES:
			var text: String = ""
			if widget is LineEdit:
				text = widget.text.strip_edges()
			elif widget is TextEdit:
				text = widget.text.strip_edges()
			if text.begins_with("0x") or text.begins_with("0X"):
				text = text.substr(2)
			var bytes_raw: PackedByteArray = PackedByteArray()
			for i in range(0, text.length(), 2):
				if i + 1 < text.length():
					var byte_str: String = text.substr(i, 2)
					var byte_value: int = _parse_hex(byte_str)
					if byte_value >= 0:
						bytes_raw.append(byte_value & 0xFF)
			return bytes_raw
		_:
			return null

func _on_hex_mode_toggled() -> void:
	var hex_on := hex_mode_check.button_pressed
	# 原始字节模式下隐藏字段编辑器，显示 hex 输入框
	fields_scroll.visible = not hex_on
	hex_edit.visible = hex_on
	if hex_on:
		_set_status("原始字节模式：协议体直接填 hex", Color(0.8, 0.8, 0.5))
	else:
		_set_status("字段编辑模式", Color(0.5, 0.8, 0.5))

func _on_clear_log_pressed() -> void:
	log_text.clear()

func _on_send_pressed() -> void:
	var cmd := _get_cmd_value()
	if cmd == 0:
		_set_status("错误: 命令号不能为 0", Color(1, 0.5, 0.5))
		return
	var payload_result := _build_payload()
	if not (payload_result is PackedByteArray):
		return
	var payload := payload_result
	if client.send(cmd, payload):
		_set_status("已发送 cmd=%d (%d bytes)" % [cmd, payload.size()], Color(0.5, 0.8, 0.5))
		_log_send(cmd, payload)
	else:
		_set_status("发送失败", Color(1, 0.5, 0.5))

func _get_cmd_value() -> int:
	var text: String = cmd_value_edit.text.strip_edges()
	if text.is_empty():
		return 0
	if text.begins_with("0x") or text.begins_with("0X"):
		return _parse_hex(text.substr(2))
	if text.is_valid_int():
		return int(text)
	_set_status("错误: 命令号必须为十进制或 0x 开头的十六进制", Color(1, 0.5, 0.5))
	return -1

func _build_payload() -> PackedByteArray:
	# 如果是原始字节模式
	if hex_mode_check.button_pressed:
		var hex_str: String = hex_edit.text.strip_edges()
		if hex_str.begins_with("0x") or hex_str.begins_with("0X"):
			hex_str = hex_str.substr(2)
		var bytes_raw: PackedByteArray = PackedByteArray()
		for i in range(0, hex_str.length(), 2):
			if i + 1 < hex_str.length():
				var byte_str: String = hex_str.substr(i, 2)
				var byte_value: int = _parse_hex(byte_str)
				if byte_value >= 0:
					bytes_raw.append(byte_value & 0xFF)
		return bytes_raw

	# 如果是字段编辑模式
	var msg: Object = _make_message_instance(_get_class_name_for_cmd(_current_cmd))
	if msg == null:
		_set_status("错误: 无法创建消息实例", Color(1, 0.5, 0.5))
		return PackedByteArray()

	# 读取字段值
	for field_name in _field_widgets:
		var widget = _field_widgets[field_name]
		if widget == null:
			continue
		var field_value = _read_field_value(field_name, widget, _get_field_type(field_name))
		if field_value == null:
			continue
		var setter_name = "set_" + field_name
		if msg.has_method(setter_name):
			msg.call(setter_name, field_value)

	var payload: PackedByteArray = msg.to_bytes()
	return payload

func _get_class_name_for_cmd(cmd: int) -> String:
	return CMD_TO_CLASS.get(cmd, "")

func _get_field_type(field_name: String) -> int:
	# 需要查询字段类型。这里通过遍历当前消息的 data 字段。
	var msg: Object = _make_message_instance(_get_class_name_for_cmd(_current_cmd))
	if msg == null:
		return -1
	var field_dict: Dictionary = msg.data
	for tag in field_dict:
		var service = field_dict[tag]
		if service.field.name == field_name:
			return service.field.type
	return -1

func _make_message_instance(msg_class: String) -> Object:
	if msg_class == "" or not _class_registry.has(msg_class):
		push_warning("无法识别的消息类: %s" % msg_class)
		return null
	return _class_registry[msg_class].new()

# -----------------------------------------------------------
#  客户端信号
# -----------------------------------------------------------
func _on_client_connected() -> void:
	_ws_connected = true
	_set_status("已连接", Color(0.5, 0.8, 0.5))
	_update_connect_button()

func _on_client_disconnected() -> void:
	_ws_connected = false
	_set_status("连接已断开", Color(0.9, 0.5, 0.5))
	_update_connect_button()

func _update_connect_button() -> void:
	if connect_button == null:
		return
	connect_button.text = "断开" if _ws_connected else "连接"

func _on_client_message(cmd: int, payload: PackedByteArray) -> void:
	var text := "[recv] cmd=%d (%d bytes)" % [cmd, payload.size()]
	_log_raw(text)
	var decoded := _decode_message(cmd, payload)
	if decoded != "":
		_log_raw(decoded)

func _decode_message(cmd: int, payload: PackedByteArray) -> String:
	var msg_class: String = CMD_TO_CLASS.get(cmd, "")
	if msg_class == "":
		return "  [未知消息类型 cmd=%d]" % cmd
	var msg: Object = _make_message_instance(msg_class)
	if msg == null:
		return "  [无法创建消息类型 %s]" % msg_class
	var err = msg.from_bytes(payload)
	if err != ProtoCmdScript.PB_ERR.NO_ERRORS:
		return "  [解析失败 err=%d]" % err
	var field_dict: Dictionary = msg.data
	var lines: Array = []
	for tag in field_dict:
		var service = field_dict[tag]
		var field_name: String = service.field.name
		var field_value = service.field.value
		var value_str := _field_value_to_string(field_value, service.field)
		lines.append("    %s: %s" % [field_name, value_str])
	if lines.is_empty():
		return "  (无字段)"
	return "\n".join(lines)

func _field_value_to_string(value, field) -> String:
	match field.type:
		ProtoCmdScript.PB_DATA_TYPE.STRING:
			if value.is_empty():
				return '""'
			return '"%s"' % value
		ProtoCmdScript.PB_DATA_TYPE.BOOL:
			return str(value)
		ProtoCmdScript.PB_DATA_TYPE.INT32, \
		ProtoCmdScript.PB_DATA_TYPE.INT64, \
		ProtoCmdScript.PB_DATA_TYPE.UINT32, \
		ProtoCmdScript.PB_DATA_TYPE.UINT64, \
		ProtoCmdScript.PB_DATA_TYPE.FLOAT, \
		ProtoCmdScript.PB_DATA_TYPE.DOUBLE, \
		ProtoCmdScript.PB_DATA_TYPE.FIXED32, \
		ProtoCmdScript.PB_DATA_TYPE.FIXED64, \
		ProtoCmdScript.PB_DATA_TYPE.SFIXED32, \
		ProtoCmdScript.PB_DATA_TYPE.SFIXED64, \
		ProtoCmdScript.PB_DATA_TYPE.SINT32, \
		ProtoCmdScript.PB_DATA_TYPE.SINT64:
			return str(value)
		ProtoCmdScript.PB_DATA_TYPE.BYTES:
			var hex := ""
			for b in value:
				hex += "%02x" % b
			return "0x" + hex
		ProtoCmdScript.PB_DATA_TYPE.MESSAGE, \
		ProtoCmdScript.PB_DATA_TYPE.MAP:
			return str(value)
		_:
			return str(value)

func _log_send(cmd: int, payload: PackedByteArray) -> void:
	var text := "[send] cmd=%d (%d bytes)" % [cmd, payload.size()]
	_log_raw(text)

func _log_raw(text: String) -> void:
	log_text.add_text(text + "\n")

func _set_status(text: String, color: Color) -> void:
	status_label.text = text
	status_label.modulate = color

func _on_connect_pressed() -> void:
	if _ws_connected:
		client.close()
	else:
		var url := url_edit.text.strip_edges()
		if url.is_empty():
			_set_status("错误: 服务器地址不能为空", Color(1, 0.5, 0.5))
			return
		_set_status("正在连接...", Color(1, 1, 0.5))
		var err = client.connect_to_url(url)
		if err != OK:
			_set_status("连接失败", Color(1, 0.5, 0.5))
