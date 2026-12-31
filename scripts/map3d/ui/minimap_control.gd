class_name MinimapControl
extends Control
# minimap_control.gd — 小地图绘制: 墙体 + 本机 + 其他玩家 + 边界。
# 数据只经 HudViewModel 读取 (原先直接读 _state.session/_state.store)。
# 地图范围不写死: 按服务器下发内容的实际包围盒自适应缩放/居中。

const Config = preload("res://scripts/map3d/config.gd")

var _vm: HudViewModel

const CANVAS_SIZE := 160
const CANVAS_HALF := CANVAS_SIZE / 2.0
const CANVAS_MARGIN := 2.0          ## 玩家/标记距画布边缘最小留白 (px)
const MAP_PADDING_RATIO := 0.08     ## 地图内容四周留白占画布比例 (防止边界贴边)

const C_WALL := Color(0.6, 0.6, 0.58, 0.55)
const C_SELF := Color(0.91, 0.902, 0.874)
const C_OTHER := Color(0.65, 0.68, 0.72)
const C_BOUNDARY := Color(0.55, 0.55, 0.52, 0.5)
const C_BG := Color(0.06, 0.06, 0.065, 0.6)

## 由 HudRoot 注入 ViewModel。
func init(view_model: HudViewModel) -> void:
	_vm = view_model

func _draw() -> void:
	if _vm == null or not _vm.is_bound():
		return
	draw_rect(Rect2(0, 0, CANVAS_SIZE, CANVAS_SIZE), C_BG)

	var bounds := _map_bounds()
	var center: Vector2 = bounds.get_center()
	var fit: float = 1.0 - MAP_PADDING_RATIO
	var scale: float = minf(
		CANVAS_SIZE * fit / maxf(bounds.size.x, 0.001),
		CANVAS_SIZE * fit / maxf(bounds.size.y, 0.001))

	for o in _vm.store_value("obstacles", []):
		var mesh: Node3D = o.get("mesh")
		var half: Vector3 = o.get("half")
		if mesh and half:
			var tl := _world_to_canvas(mesh.position.x - half.x, mesh.position.z - half.z, center, scale)
			var br := _world_to_canvas(mesh.position.x + half.x, mesh.position.z + half.z, center, scale)
			draw_rect(Rect2(tl, br - tl), C_WALL)

	var self_id := _vm.self_id()
	if not self_id.is_empty():
		var local_pos := _vm.local_position()
		var self_pos := _clamp_canvas(_world_to_canvas(local_pos.x, local_pos.z, center, scale))
		draw_circle(self_pos, 4.0, C_SELF)
		var yaw := float(_vm.session_value("yaw", 0.0))
		draw_line(self_pos, self_pos + Vector2(-sin(yaw), -cos(yaw)) * 11.0, C_SELF, 2.0)

	for pid in _vm.players().keys():
		if pid == self_id:
			continue
		var target_pos: Vector3 = _vm.players()[pid].get("target_pos", Vector3.ZERO)
		var other_pos := _clamp_canvas(_world_to_canvas(target_pos.x, target_pos.z, center, scale))
		draw_circle(other_pos, 3.5, C_OTHER)

	# 地图边界 = 服务器下发内容包围盒
	var btl := _world_to_canvas(bounds.position.x, bounds.position.y, center, scale)
	var bbr := _world_to_canvas(bounds.position.x + bounds.size.x, bounds.position.y + bounds.size.y, center, scale)
	draw_rect(Rect2(btl, bbr - btl), C_BOUNDARY, false, 2.0)

## 服务器下发内容的包围盒; 尚未收到地图数据时回退到默认范围。
func _map_bounds() -> Rect2:
	var bounds: Rect2 = _vm.map_bounds()
	if bounds.size.x > 0.0 and bounds.size.y > 0.0:
		return bounds
	var e := float(Config.MAP_EXTENT)
	return Rect2(-e, -e, e * 2.0, e * 2.0)

## 本地 XZ 坐标 → 小地图画布坐标 (X→右, Z→下)。
func _world_to_canvas(x: float, z: float, center: Vector2, scale: float) -> Vector2:
	return Vector2(CANVAS_HALF + (x - center.x) * scale, CANVAS_HALF + (z - center.y) * scale)

func _clamp_canvas(p: Vector2) -> Vector2:
	return Vector2(
		clampf(p.x, CANVAS_MARGIN, CANVAS_SIZE - CANVAS_MARGIN),
		clampf(p.y, CANVAS_MARGIN, CANVAS_SIZE - CANVAS_MARGIN))
