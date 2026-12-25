class_name BedPrompt
extends Control
# bed_prompt.gd — 床交互提示视图。HudRoot 判定状态后推送, 本面板不算距离。

var _label: Label

func _ready() -> void:
	_label = get_node_or_null("Label")

func set_prompt(text: String) -> void:
	visible = not text.is_empty()
	if _label:
		_label.text = text
