extends Node
# ============================================================
# ui_manager.gd — HUD 逻辑 (镜像 3d-shooter/src/ui.js)
#
# 职责: 日志面板 / 连接状态指示 / 遥测条 (USER/MAP/SEQ/RTT/在线) /
#   聊天面板 (输入+发送+日志) / 控制台面板折叠。拥有全部 UI 显示逻辑。
#
# 依赖注入 (D-006): orchestrator (game_main.gd) 通过 init(net, state) 注入引用。
#   ui_manager 不 import net/state (避免循环依赖, 与 JS 的 import 共享单例等价)。
#
# 与 ui.js 的差异:
#   · JS 用 DOM (dom.log.textContent 等); Godot 用 Control 树 (get_node 引用)。
#   · JS 的 log() 把新消息 prepend 到顶部; 这里用 RichTextLabel 重现 (新消息在顶)。
#   · JS 的聊天行用 div + span 着色; 这里用 RichTextLabel bbcode。
#   · JS 的 setConn 文本色 {online:signal, error:ember, 其余:steel}; 圆点色来自
#     .dot.<state> CSS 类, 两者独立, 这里分别用 _dot_color / _text_color 重现。
# ============================================================

const Config = preload("res://scripts/map3d/config.gd")
const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")

## 连接状态机 (mirror setConn 的 state: offline/connecting/online/error)。
const CONN_OFFLINE := "offline"
const CONN_CONNECTING := "connecting"
const CONN_ONLINE := "online"
const CONN_ERROR := "error"

# ---- 颜色 (mirror CSS 变量: --signal --amber --ember --steel 及 chat 配色) ----
const C_SIGNAL := Color(0.435, 0.914, 0.690)   # #6fe9b0
const C_AMBER := Color(1.0, 0.784, 0.341)      # #ffc857
const C_EMBER := Color(1.0, 0.365, 0.365)      # #ff5d5d
const C_STEEL := Color(0.561, 0.651, 0.784)   # #8fa6c8
const C_OFFLINE_DOT := Color(0.227, 0.275, 0.349)  # .dot 基色 #3a4659
const C_CHAT_TEXT := Color(0.776, 0.839, 0.941)    # #c6d6f0
const C_SYS := Color(0.318, 0.384, 0.490)         # #51627d

# ---- 注入的依赖 (由 orchestrator 调用 init 注入) ----
var _net: Node
var _state: Node

# ---- 缓存的节点引用 (_ready 时缓存) ----
var _log: RichTextLabel
var _conn_dot: ColorRect
var _conn_state: Label
var _tval_user: Label
var _tval_map: Label
var _tval_seq: Label
var _tval_rtt: Label
var _tval_online: Label
var _console_panel: Control
var _chat_log: RichTextLabel
var _chat_input: LineEdit
var _chat_send: Button
var _console_tab: Button

# ---- 日志缓冲 (mirror dom.log 的 textContent, 上限 3000 字符) ----
var _log_text := ""
const LOG_MAX_LEN := 3000

# ---- 聊天行缓冲 (mirror dom.chatLog 的 children, 上限 CHAT_LINE_MAX 行) ----
var _chat_lines: Array = []

# ---- 控制台展开/收起状态 (mirror dom.console 的 collapsed class) ----
var _console_open := true

# ============================================================
# 初始化 (由 orchestrator 调用)
# ============================================================
func init(net: Node, state: Node) -> void:
	_net = net
	_state = state

func _ready() -> void:
	_cache_nodes()
	# 初始连接状态指示 (mirror setConn("offline") 的初始态)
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
		_conn_dot = telem.get_node_or_null("Row/SegConn/ConnDot")
		_conn_state = telem.get_node_or_null("Row/SegConn/ConnState")
		_tval_user = telem.get_node_or_null("Row/SegUser/TvalUser")
		_tval_map = telem.get_node_or_null("Row/SegMap/TvalMap")
		_tval_seq = telem.get_node_or_null("Row/SegSeq/TvalSeq")
		_tval_rtt = telem.get_node_or_null("Row/SegRtt/TvalRtt")
		_tval_online = telem.get_node_or_null("Row/SegOnline/TvalOnline")
		_console_tab = telem.get_node_or_null("Row/ConsoleTab")
	var console := get_node_or_null("ConsolePanel")
	if console:
		_console_panel = console
		_log = console.get_node_or_null("VBox/LogEdit")
	var chat := get_node_or_null("ChatPanel")
	if chat:
		_chat_log = chat.get_node_or_null("VBox/ChatLog")
		_chat_input = chat.get_node_or_null("VBox/ChatRow/ChatInput")
		_chat_send = chat.get_node_or_null("VBox/ChatRow/ChatSend")

func _wire_signals() -> void:
	# 聊天输入: Enter 发送 (mirror ui.js 的 chatInput keydown → sendChat)
	if _chat_input:
		_chat_input.text_submitted.connect(_on_chat_input_submitted)
	if _chat_send:
		_chat_send.pressed.connect(_on_chat_send_pressed)
	if _console_tab:
		_console_tab.pressed.connect(_on_console_tab_pressed)

# ============================================================
# 日志 (mirror ui.js 的 log)
# ============================================================
## 前置一行带时间戳的日志; 超过 LOG_MAX_LEN 时清空 (与原版一致)。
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

# ============================================================
# 连接状态指示 (mirror ui.js 的 setConn)
# ============================================================
func set_conn(state: String) -> void:
	if _conn_dot:
		_conn_dot.color = _dot_color(state)
	if _conn_state:
		_conn_state.text = _state_text(state)
		_conn_state.add_theme_color_override("font_color", _text_color(state))

func _dot_color(state: String) -> Color:
	match state:
		CONN_ONLINE:
			return C_SIGNAL
		CONN_CONNECTING:
			return C_AMBER
		CONN_ERROR:
			return C_EMBER
		_:
			return C_OFFLINE_DOT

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

# ============================================================
# 控制台展开/收起 (mirror ui.js 的 setConsole)
# ============================================================
func set_console(open: bool) -> void:
	_console_open = open
	if _console_panel:
		_console_panel.visible = open
	if _console_tab:
		_console_tab.text = "控制台 ▸" if open else "◂ 控制台"

func _on_console_tab_pressed() -> void:
	set_console(not _console_open)

# ============================================================
# 遥测 (mirror ui.js 的 markSeq / updateHpUI 及 state_data 的在线数)
# ============================================================
func mark_seq() -> void:
	if _tval_seq and _state:
		_tval_seq.text = str(_state.session.get("lastSeq"))

func update_online(n: int) -> void:
	if _tval_online:
		_tval_online.text = str(n)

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

# ============================================================
# 聊天 (mirror ui.js 的 chat 段)
# ============================================================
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
	if _chat_input:
		_chat_input.text = ""
		_chat_input.grab_focus()

func _on_chat_input_submitted(_text: String) -> void:
	send_chat()

func _on_chat_send_pressed() -> void:
	send_chat()