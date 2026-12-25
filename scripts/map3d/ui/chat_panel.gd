class_name ChatPanel
extends Control
# chat_panel.gd — 聊天视图 (日志 + 输入栏)。
# 只负责渲染与提交信号; 是否可打开、发送到网络由 HudRoot / game_main 决定。

signal send_requested(text: String)
signal closed

const MAX_LINES := 50

var _chat_log: RichTextLabel
var _chat_input_bar: Control
var _chat_input: LineEdit
var _chat_send: Button
var _lines: Array[Dictionary] = []

func _ready() -> void:
	_chat_log = get_node_or_null("ChatLog")
	_chat_input_bar = get_node_or_null("ChatInputBar")
	_chat_input = get_node_or_null("ChatInputBar/Row/ChatInput")
	_chat_send = get_node_or_null("ChatInputBar/Row/ChatSend")
	if _chat_log:
		_chat_log.scroll_following = true
	if _chat_input:
		_chat_input.text_submitted.connect(_submit)
	if _chat_send:
		_chat_send.pressed.connect(_submit)

func add_line(sender_id: String, text: String, is_self: bool) -> void:
	_lines.append({"id": sender_id, "text": text, "self": is_self})
	while _lines.size() > MAX_LINES:
		_lines.remove_at(0)
	if _chat_log:
		_chat_log.scroll_following = true
		_rebuild()

func _rebuild() -> void:
	if not _chat_log:
		return
	var bbcode := ""
	for line in _lines:
		var color := "6fe9b0" if bool(line["self"]) else "ffc857"
		bbcode += "[color=#%s]%s[/color] [color=#c6d6f0]%s[/color]\n" % [color, String(line["id"]), String(line["text"])]
	_chat_log.text = bbcode

func set_input_open(open: bool) -> void:
	if _chat_input_bar:
		_chat_input_bar.visible = open
	if open:
		if _chat_input:
			_chat_input.text = ""
			_chat_input.grab_focus()
	else:
		if _chat_input:
			_chat_input.text = ""
			_chat_input.release_focus()

func _submit(_text: String = "") -> void:
	var text := ""
	if _chat_input:
		text = _chat_input.text.strip_edges()
	if text.is_empty():
		return
	send_requested.emit(text)
