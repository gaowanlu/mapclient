class_name DamageFlash
extends Control
# damage_flash.gd — 受击闪红视图。

var _rect: ColorRect

func _ready() -> void:
	_rect = get_node_or_null("Flash")

func flash() -> void:
	if not _rect:
		return
	_rect.color.a = 0.8
	var tween := _rect.create_tween()
	tween.tween_property(_rect, "color:a", 0.0, 0.5)
	tween.set_ease(Tween.EASE_OUT)
	tween.set_trans(Tween.TRANS_QUAD)
