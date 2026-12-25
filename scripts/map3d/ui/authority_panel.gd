class_name AuthorityPanel
extends Control
# authority_panel.gd — 漂移监控视图。
# 接收 HudRoot 推送的快照字典 (由 HudViewModel 组装), 不直接读 state。
# 快照字段: drift(float), drift_good(bool), self_id(String),
#           local_pos(Vector3), server_pos(Vector3),
#           others(Array of {id, target_pos}), others_open(bool)

signal close_requested
signal others_toggled

const Config = preload("res://scripts/map3d/config.gd")

var _drift_val: Label
var _cp_self_local: Label
var _cp_self_server: Label
var _cp_self_id: Label
var _toggle_others: Button
var _others_wrap: ScrollContainer
var _cp_others: VBoxContainer
var _drift_meter: Control
var _others_open := false

func _ready() -> void:
	_drift_val = get_node_or_null("VBox/DriftRow/DriftVal")
	_cp_self_local = get_node_or_null("VBox/CpSelfLocal")
	_cp_self_server = get_node_or_null("VBox/CpSelfServer")
	_cp_self_id = get_node_or_null("VBox/CpSelfId")
	_toggle_others = get_node_or_null("VBox/ToggleOthers")
	_others_wrap = get_node_or_null("VBox/OthersWrap")
	_cp_others = get_node_or_null("VBox/OthersWrap/CpOthers")
	_drift_meter = get_node_or_null("VBox/DriftMeter")
	var back := get_node_or_null("VBox/Head/BtnBack")
	if back:
		back.pressed.connect(func() -> void: close_requested.emit())
	if _toggle_others:
		_toggle_others.pressed.connect(func() -> void:
			_others_open = not _others_open
			if _others_wrap:
				_others_wrap.visible = _others_open
			others_toggled.emit(_others_open))

func render(snapshot: Dictionary) -> void:
	var drift := float(snapshot.get("drift", 0.0))
	var good := bool(snapshot.get("drift_good", true))
	if _drift_val:
		_drift_val.text = "%.1f" % drift
		_drift_val.add_theme_color_override("font_color", HudTheme.SIGNAL if good else HudTheme.AMBER)
	var local_pos: Vector3 = snapshot.get("local_pos", Vector3.ZERO)
	var server_pos: Vector3 = snapshot.get("server_pos", Vector3.ZERO)
	if _cp_self_id:
		_cp_self_id.text = "我的ID: %s" % str(snapshot.get("self_id", ""))
	if _cp_self_local:
		_cp_self_local.text = "本机(预测): X%.1f Y%.1f Z%.1f" % [local_pos.x, local_pos.y, local_pos.z]
	if _cp_self_server:
		_cp_self_server.text = "服务器: X%.1f Y%.1f Z%.1f" % [server_pos.x, server_pos.y, server_pos.z]
	_render_others(snapshot)
	if _drift_meter:
		_drift_meter.queue_redraw()

func _render_others(snapshot: Dictionary) -> void:
	if not _cp_others:
		return
	for child in _cp_others.get_children():
		_cp_others.remove_child(child)
		child.queue_free()
	var others: Array = snapshot.get("others", [])
	if _toggle_others:
		_toggle_others.text = "其他玩家 (%d) %s" % [others.size(), "▴" if _others_open else "▾"]
	if others.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "暂无其他玩家"
		empty_lbl.add_theme_font_size_override("font_size", 10)
		empty_lbl.add_theme_color_override("font_color", HudTheme.SYS)
		_cp_others.add_child(empty_lbl)
		return
	for other in others:
		var t: Vector3 = other.get("target_pos", Vector3.ZERO)
		var line := Label.new()
		line.text = "[%s] X%.2f Y%.2f Z%.2f" % [str(other.get("id", "")), t.x, t.y, t.z]
		line.add_theme_font_size_override("font_size", 10)
		line.add_theme_color_override("font_color", HudTheme.STEEL)
		_cp_others.add_child(line)
