extends Control
# ============================================================
# authority_panel.gd — 坐标校准面板 (镜像 3d-shooter/src/ui.js 的 updateCoordPanel)
#
# 职责: 管理"其他玩家"面板的展开/收起, 更新坐标显示。
#
# 与 ui.js 的等价:
#   · JS 的 dom.toggleOthers → Godot 的 Button.pressed 信号
#   · JS 的 session.othersOpen → Godot 的 state.session["othersOpen"]
#   · JS 的 dom.othersWrap.classList.toggle("open") → Godot 的 visible 切换
# ============================================================

## 引用 state (由 orchestrator 注入)。
var _state: Node

## "其他玩家"面板 (ScrollContainer)。
var _others_wrap: ScrollContainer

## "其他玩家"列表 (VBoxContainer)。
var _cp_others: VBoxContainer

## "其他玩家"按钮。
var _toggle_btn: Button

## 坐标显示标签。
var _cp_self_local: Label
var _cp_self_server: Label
var _cp_self_id: Label

## 由 orchestrator 调用注入 state。
func init(state: Node) -> void:
	_state = state
	_cache_nodes()
	_wire_signals()

func _cache_nodes() -> void:
	_others_wrap = get_node_or_null("VBox/OthersWrap")
	_cp_others = get_node_or_null("VBox/OthersWrap/CpOthers")
	_toggle_btn = get_node_or_null("VBox/ToggleOthers")
	_cp_self_local = get_node_or_null("VBox/CpSelfLocal")
	_cp_self_server = get_node_or_null("VBox/CpSelfServer")
	_cp_self_id = get_node_or_null("VBox/CpSelfId")

func _wire_signals() -> void:
	if _toggle_btn:
		_toggle_btn.pressed.connect(_on_toggle_others_pressed)

func _on_toggle_others_pressed() -> void:
	if not _state:
		return
	var session: Dictionary = _state.session
	var others_open: bool = not session.get("othersOpen", false)
	session["othersOpen"] = others_open
	if _others_wrap:
		_others_wrap.visible = others_open
	if _toggle_btn:
		var count := _get_others_count()
		_toggle_btn.text = "其他玩家 (%d) %s" % [count, "▴" if others_open else "▾"]

func _get_others_count() -> int:
	if not _state:
		return 0
	var store: Dictionary = _state.store
	var players: Dictionary = store.get("players", {})
	var self_id: String = str(_state.session.get("selfId", ""))
	var count := 0
	for pid in players.keys():
		if pid != self_id:
			count += 1
	return count

## 更新坐标显示 (由 ui_manager 调用)。
func update_display() -> void:
	if not _state:
		return
	var session: Dictionary = _state.session
	var store: Dictionary = _state.store
	
	# 更新"其他玩家"按钮文本
	var others_open: bool = session.get("othersOpen", false)
	var count := _get_others_count()
	if _toggle_btn:
		_toggle_btn.text = "其他玩家 (%d) %s" % [count, "▴" if others_open else "▾"]
	
	# 更新其他玩家列表
	if _cp_others:
		_cp_others.get_child(0).free()  # 移除"暂无其他玩家"标签
		var players: Dictionary = store.get("players", {})
		var self_id: String = str(session.get("selfId", ""))
		var has_others := false
		for pid in players.keys():
			if pid != self_id:
				has_others = true
				var p: Dictionary = players[pid]
				var target_pos: Vector3 = p.get("targetPos", Vector3.ZERO)
				var line := Label.new()
				line.text = "[%s] X%.2f Y%.2f Z%.2f" % [pid, target_pos.x, target_pos.y, target_pos.z]
				_cp_others.add_child(line)
				if not line.meta_received.is_connected(_on_others_label_clicked):
					line.meta_received.connect(_on_others_label_clicked)
		if not has_others:
			var empty_label := Label.new()
			empty_label.text = "暂无其他玩家"
			empty_label.add_theme_color_override("font_color", Color(0.317, 0.384, 0.490, 1))
			empty_label.add_theme_font_size_override("font_size", 10)
			empty_label.name = "Placeholder"  # 设置节点名, 方便 via get_node_or_null() 访问
			_cp_others.add_child(empty_label)
	
	# 更新坐标显示
	if _cp_self_id:
		_cp_self_id.text = "我的ID: %s" % [session.get("selfId", "--")]
	if _cp_self_local:
		var local_pos: Vector3 = store.get("localPos", Vector3.ZERO)
		_cp_self_local.text = "本机(预测): X%.2f Y%.2f Z%.2f" % [local_pos.x, local_pos.y, local_pos.z]
	if _cp_self_server:
		var server_pos: Vector3 = store.get("serverPos", Vector3.ZERO)
		_cp_self_server.text = "服务器: X%.2f Y%.2f Z%.2f" % [server_pos.x, server_pos.y, server_pos.z]

func _on_others_label_clicked(_meta: Dictionary) -> void:
	var pid := _meta.get("id", "")
	if pid.is_empty():
		return
