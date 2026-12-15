extends Control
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
var _console_back: Button
var _chat_log: RichTextLabel
var _chat_input: LineEdit
var _chat_send: Button
var _chat_input_bar: Control
var _console_tab: Button

# ---- Phase 6: 新增节点引用 ----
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
var _stats: Control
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
var _settings_help_btn: Button
var _settings_content: RichTextLabel
var _crosshair: Control
var _crosshair_tween: Tween  ## 准星 kick 动画 (重触发时先 kill 旧 tween)

# ---- 在线玩家计数 (mirror ui.js 的 dom.online / dom.telemOnline) ----
var _online_players := 0

# ---- 日志缓冲 (mirror dom.log 的 textContent, 上限 3000 字符) ----
var _log_text := ""
const LOG_MAX_LEN := 3000

# ---- 聊天行缓冲 (mirror dom.chatLog 的 children, 上限 CHAT_LINE_MAX 行) ----
var _chat_lines: Array = []

# ---- 控制台展开/收起状态 (mirror dom.console 的 collapsed class) ----
var _console_open := true

# ---- 漂移面板(独立页面)展开/收起状态 ----
var _authority_open := false

# ---- 设置页面(独立页面)展开/收起状态 ----
var _settings_open := false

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
		var left := telem.get_node_or_null("MainRow/LeftSection")
		var right := telem.get_node_or_null("MainRow/RightSection")
		_conn_dot = left.get_node_or_null("SegConn/ConnDot") if left else null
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
	
	# ---- Phase 6: 新增节点 ----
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
	
	var kf := get_node_or_null("Killfeed")
	if kf:
		_killfeed = kf
		_killfeed_vbox = kf.get_node_or_null("VBox")
	
	var stats := get_node_or_null("StatsBar")
	if stats:
		_stats = stats
		_stat_kills = stats.get_node_or_null("HBox/StatKills/ValKills")
		_stat_deaths = stats.get_node_or_null("HBox/StatDeaths/ValDeaths")
		_stat_online = stats.get_node_or_null("HBox/StatOnline/ValOnline")
	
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
		_settings_back = settings.get_node_or_null("VBox/Head/BtnBack")
		_settings_help_btn = settings.get_node_or_null("VBox/MenuRow/BtnHelp")
		_settings_content = settings.get_node_or_null("VBox/Content")
	
	var ch := get_node_or_null("Crosshair")
	if ch:
		_crosshair = ch

func _wire_signals() -> void:
	# 聊天输入: Enter 发送 (mirror ui.js 的 chatInput keydown → sendChat)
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
	if _settings_help_btn:
		_settings_help_btn.pressed.connect(show_operation_help)
	if _toggle_others:
		_toggle_others.pressed.connect(_on_toggle_others_pressed)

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
# 控制台独立界面 展开/收起 (控制台为全屏覆盖层, 打开时置顶盖住其它 HUD 层)
# ============================================================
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

func _on_console_tab_pressed() -> void:
	set_console(not _console_open)

func _on_console_back_pressed() -> void:
	set_console(false)

# ============================================================
# 漂移面板独立页面 展开/收起 (全屏覆盖层, 打开时置顶盖住其它 HUD 层)
# ============================================================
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

func _on_authority_tab_pressed() -> void:
	set_authority(not _authority_open)

func _on_authority_back_pressed() -> void:
	set_authority(false)

# ============================================================
# 设置页面独立页面 展开/收起 (全屏覆盖层, 打开时置顶盖住其它 HUD 层)
# ============================================================
func set_settings(open: bool) -> void:
	_settings_open = open
	if _settings_panel:
		_settings_panel.visible = open
		if open:
			# 置顶: 移到兄弟节点最上层, 防止被其它 HUD 层覆盖
			_settings_panel.move_to_front()
			_settings_panel.z_index = 100
	if _settings_tab:
		_settings_tab.text = "◂ 设置" if open else "设置 ▸"

func _on_settings_tab_pressed() -> void:
	set_settings(not _settings_open)

func _on_settings_back_pressed() -> void:
	set_settings(false)

## 显示操作帮助内容 (从设置页面的"操作帮助"菜单进入)。
func show_operation_help() -> void:
	if _settings_content:
		_settings_content.text = "[b]操作帮助[/b]\n\nWASD / 方向键 — 移动\n空格 — 跳跃\n鼠标 — 瞄准\n鼠标左键 — 射击\nT — 聊天\nE — 上床/起床\nESC — 解锁鼠标"

# ============================================================
# 遥测 (mirror ui.js 的 markSeq / updateHpUI 及 state_data 的在线数)
# ============================================================
func mark_seq() -> void:
	if _tval_seq and _state:
		_tval_seq.text = str(_state.session.get("lastSeq"))

## 更新在线玩家计数 (mirror ui.js: dom.online + dom.telemOnline)。
func update_online(n: int) -> void:
	_online_players = n
	if _tval_online:
		_tval_online.text = str(n)
	if _stat_online:
		_stat_online.text = str(n)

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
# 聊天 (TF2/Overwatch 风格: 日志常驻左侧, 输入仅在使用时出现)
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
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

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
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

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

# ============================================================
# Phase 6: 击杀播报 (mirror ui.js 的 killfeed)
# ============================================================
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
	# 4 秒后自动移除 (mirror ui.js: setTimeout(() => d.remove(), 4000))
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

# ============================================================
# Phase 6: 生命条 (mirror ui.js 的 updateHpUI / flashDamage)
# ============================================================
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

## 受击闪红 (mirror ui.js 的 flashDamage: opacity 0.8 → 0, 0.5s 淡出)。
func flash_damage() -> void:
	if _damage_flash_rect:
		_damage_flash_rect.color.a = 0.8
		var tween := _damage_flash_rect.create_tween()
		tween.tween_property(_damage_flash_rect, "color:a", 0.0, 0.5)
		tween.set_ease(Tween.EASE_OUT)
		tween.set_trans(Tween.TRANS_QUAD)

## 准星后坐力动画 (mirror css/main.css: #crosshair.kick { animation: recoil .14s ease; })
## @keyframes recoil: 0% { transform: scale(1.9); opacity: .35; } 100% { transform: scale(1); opacity: 1; }
## Godot 等价: Tween (scale 1.9→1, modulate.a 0.35→1, 0.14s, ease-out)。
## mirror weapons.js:22-24 的 classList.remove/add("kick") 重触发动画语义。
func kick_crosshair() -> void:
	if not _crosshair:
		return
	# 重触发: 先 kill 旧 tween (mirror JS 的 remove→reflow→add 强制重启动画)
	if _crosshair_tween and _crosshair_tween.is_valid():
		_crosshair_tween.kill()
	_crosshair.scale = Vector2(1.9, 1.9)
	_crosshair.modulate.a = 0.35
	_crosshair_tween = _crosshair.create_tween()
	_crosshair_tween.set_ease(Tween.EASE_OUT)
	_crosshair_tween.set_trans(Tween.TRANS_QUAD)
	_crosshair_tween.tween_property(_crosshair, "scale", Vector2.ONE, 0.14)
	_crosshair_tween.parallel().tween_property(_crosshair, "modulate:a", 1.0, 0.14)

# ============================================================
# Phase 6: 睡眠/床交互提示 (mirror ui.js 的 updateSleepUI / updateBedPrompt)
# ============================================================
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
		if dist_sq <= 12.25:  # 3.5^2 = 12.25 (interaction_range^2, mirror player.js)
			in_range = true
			break
	if _bed_prompt:
		_bed_prompt.visible = in_range
	if _bed_prompt_label:
		_bed_prompt_label.text = "按 E 上床睡觉" if in_range else ""

# ============================================================
# Phase 6: 坐标校准/漂移仪表 (mirror ui.js 的 drawDrift / updateCoordPanel)
# ============================================================
func update_coord_panel(dt: float) -> void:
	if not _state:
		return
	var session: Dictionary = _state.session
	var store: Dictionary = _state.store

	# 累积时间, 每 0.1s 更新一次 (mirror ui.js: session.cpAccum >= 0.1)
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

	# 漂移采样: |本机预测 - 服务器权威|
	var local_pos: Vector3 = store.get("localPos", Vector3.ZERO)
	var server_pos: Vector3 = store.get("serverPos", Vector3.ZERO)
	var drift := local_pos.distance_to(server_pos)
	session["lastDrift"] = drift

	# 更新漂移值颜色 (mirror ui.js: good=signal, warn=amber)
	var drift_good: bool = drift < 3.0
	session["driftGood"] = drift_good
	if _drift_val:
		_drift_val.text = "%.1f" % drift
		_drift_val.add_theme_color_override("font_color", C_SIGNAL if drift_good else C_AMBER)

	# 推动画条 (driftBuf, 40 点缓冲, mirror ui.js: store.driftBuf.push)
	# 注意: JS 用 store.driftBuf (容器), 不是 session; Array 是引用类型, append/remove_at 直接修改 store 中的数组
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
	if _cp_self_id:
		_cp_self_id.text = "我的ID: %s" % [self_id]
	if _cp_self_local:
		_cp_self_local.text = "本机(预测): X%.1f Y%.1f Z%.1f" % [local_pos.x, local_pos.y, local_pos.z]
	if _cp_self_server:
		_cp_self_server.text = "服务器: X%.1f Y%.1f Z%.1f" % [server_pos.x, server_pos.y, server_pos.z]

	# 更新其他玩家列表 (mirror ui.js: dom.cpOthers.innerHTML = ...)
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
				# mirror ui.js: const t = p.targetPos; X${fmt(t.x)} Y${fmt(t.y)} Z${fmt(t.z)}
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
	# mirror ui.js: 点击只切换可见性; 按钮文本由 updateCoordPanel 每 100ms 刷新

# ============================================================
# Phase 6: 小地图 (mirror ui.js 的 drawMinimap)
# ============================================================
func draw_minimap() -> void:
	if not _state or not _minimap:
		return
	# 触发小地图重绘
	_minimap.queue_redraw()
