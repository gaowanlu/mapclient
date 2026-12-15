extends Control
# ============================================================
# crosshair.gd — 准星渲染 (镜像 3d-shooter 的 css/main.css #crosshair)
#
# 结构 (mirror CSS):
#   #crosshair          20×20 容器, 居中
#   #crosshair::before  竖线: 1.5px 宽 × 100% 高, rgba(255,93,93,.9)
#   #crosshair::after   横线: 1.5px 高 × 100% 宽, rgba(255,93,93,.9)
#   #crosshair .dot     圆点: 2.5px 圆 (border-radius:50%), 实心 #ff5d5d
#
# 与 JS 的差异:
#   · CSS 用 ::before/::after 伪元素画线, .dot div 画圆点; Godot 没有伪元素,
#     用 _draw() 在同一个 Control 上按相同几何/配色绘制 (20×20 容器内)。
#   · CSS 的 1.5px/2.5px 是亚像素值, 浏览器光栅化自带抗锯齿; Godot 2D 绘制
#     无内建 AA, 直接用 draw_rect 会出现硬边色块。这里用 4× 超采样 (每个输出
#     像素 4×4 子采样) 手工计算覆盖率生成带抗锯齿的纹理, 等价浏览器的光栅化
#     效果, 线条纤细、圆点圆润。
# ============================================================

## 容器边长 (mirror CSS #crosshair { width: 20px; height: 20px })
const SIZE := 20
## 每像素子采样数 (4 → 16 采样/像素), 用于手工抗锯齿
const SS := 4

## 线色 (mirror CSS: background: rgba(255, 93, 93, .9))
const C_LINE := Color(1.0, 0.365, 0.365, 0.9)
## 圆点色 (mirror CSS: background: #ff5d5d, 实心不透明)
const C_DOT := Color(1.0, 0.365, 0.365, 1.0)

var _tex: ImageTexture

func _ready() -> void:
	custom_minimum_size = Vector2(SIZE, SIZE)
	# 缩放中心 = 元素中心 (mirror CSS transform-origin 默认 50% 50%),
	# 否则 kick 动画的 scale 会从左上角缩放, 准星在屏幕上乱跳。
	pivot_offset = Vector2(SIZE, SIZE) / 2.0
	_tex = _build_texture()

func _draw() -> void:
	if _tex:
		draw_texture(_tex, Vector2.ZERO)

## 生成带抗锯齿的准星纹理 (4×4 子采样覆盖率)。
## 几何 (20×20 空间, 与原 CSS 完全一致):
##   竖线: x ∈ [9.25, 10.75] (1.5px 宽, 居中), y ∈ [0, 20]
##   横线: y ∈ [9.25, 10.75] (1.5px 高, 居中), x ∈ [0, 20]
##   圆点: 圆心 (10, 10), 半径 1.25 (2.5px 直径), 实心
## 按 CSS 的绘制顺序合成: 先画线 (alpha .9), 再在其上画圆点 (alpha 1)。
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
					# 十字线 (mirror ::before/::after): 贯穿整个容器的 1.5px 线
					var on_v := absf(fx - 10.0) <= 0.75
					var on_h := absf(fy - 10.0) <= 0.75
					if on_v or on_h:
						in_line += 1
					# 圆点 (mirror .dot): 半径 1.25 的圆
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