class_name Crosshair
extends Control
# crosshair.gd — 准星渲染: 4× 超采样手工抗锯齿绘制十字线 + 圆点。
# 后坐力动画归本控件 (原先由 ui_manager 驱动 scale/modulate)。

## 容器边长
const SIZE := 20
## 每像素子采样数 (4 → 16 采样/像素), 用于手工抗锯齿
const SS := 4

## 线色 (alpha .9)
const C_LINE := Color(1.0, 0.365, 0.365, 0.9)
## 圆点色 (实心不透明)
const C_DOT := Color(1.0, 0.365, 0.365, 1.0)

var _tex: ImageTexture
var _kick_tween: Tween

## 准星后坐力动画 (scale 1.9→1, modulate.a 0.35→1, 0.14s, ease-out)。
func kick() -> void:
	if _kick_tween and _kick_tween.is_valid():
		_kick_tween.kill()
	scale = Vector2(1.9, 1.9)
	modulate.a = 0.35
	_kick_tween = create_tween()
	_kick_tween.set_ease(Tween.EASE_OUT)
	_kick_tween.set_trans(Tween.TRANS_QUAD)
	_kick_tween.tween_property(self, "scale", Vector2.ONE, 0.14)
	_kick_tween.parallel().tween_property(self, "modulate:a", 1.0, 0.14)

func _ready() -> void:
	custom_minimum_size = Vector2(SIZE, SIZE)
	# 缩放中心 = 元素中心, 否则 kick 动画的 scale 会从左上角缩放, 准星乱跳。
	pivot_offset = Vector2(SIZE, SIZE) / 2.0
	_tex = _build_texture()

func _draw() -> void:
	if _tex:
		draw_texture(_tex, Vector2.ZERO)

## 生成带抗锯齿的准星纹理 (4×4 子采样覆盖率): 先画 1.5px 十字线, 再叠加圆点。
func _build_texture() -> ImageTexture:
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var inv_n_sq := 1.0 / float(SS * SS)
	for py in SIZE:
		for px in SIZE:
			var in_dot := 0
			var in_line := 0
			for sy in SS:
				var fy := float(py) + (float(sy) + 0.5) / float(SS)
				for sx in SS:
					var fx := float(px) + (float(sx) + 0.5) / float(SS)
					# 贯穿整个容器的 1.5px 线
					var on_v := absf(fx - 10.0) <= 0.75
					var on_h := absf(fy - 10.0) <= 0.75
					if on_v or on_h:
						in_line += 1
					# 圆点: 半径 1.25 的圆
					var dx := fx - 10.0
					var dy := fy - 10.0
					if dx * dx + dy * dy <= 1.5625:  # 1.25²
						in_dot += 1
			if in_dot == 0 and in_line == 0:
				continue
			# 合成: 圆点 (不透明) 画在线 (alpha .9) 上方
			var a_line := C_LINE.a * float(in_line) * inv_n_sq
			var a_dot := C_DOT.a * float(in_dot) * inv_n_sq
			var alpha := a_dot + a_line * (1.0 - a_dot)
			img.set_pixel(py, px, Color(C_LINE.r, C_LINE.g, C_LINE.b, alpha))
	return ImageTexture.create_from_image(img)
