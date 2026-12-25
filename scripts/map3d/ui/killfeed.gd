class_name Killfeed
extends Control
# killfeed.gd — 击杀播报视图: 4 秒自动移除, 最多 6 行。

const MAX_LINES := 6
const LIFETIME := 4.0

var _vbox: VBoxContainer

func _ready() -> void:
	_vbox = get_node_or_null("VBox")

func push(text: String) -> void:
	if not _vbox:
		return
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_color_override("font_color", HudTheme.CHAT_TEXT)
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vbox.add_child(lbl)
	while _vbox.get_child_count() > MAX_LINES:
		var old := _vbox.get_child(0)
		_vbox.remove_child(old)
		old.queue_free()
	get_tree().create_timer(LIFETIME).timeout.connect(func() -> void:
		if is_instance_valid(lbl) and lbl.get_parent() == _vbox:
			_vbox.remove_child(lbl)
			lbl.queue_free())
