class_name MinimapControl
extends Control
# minimap_control.gd — 小地图绘制: 墙体 + 本机 + 其他玩家 + 边界。
# 数据只经 HudViewModel 读取 (原先直接读 _state.session/_state.store)。

const Config = preload("res://scripts/map3d/config.gd")

var _vm: HudViewModel

const CANVAS_SIZE := 160
const CANVAS_HALF := CANVAS_SIZE / 2.0
const MM_SCALE := CANVAS_HALF / Config.MAP_EXTENT

const C_WALL := Color(0.471, 0.588, 0.745, 0.6)
const C_SELF := Color(0.435, 0.914, 0.690)
const C_OTHER := Color(0.239, 0.608, 1.0)
const C_BOUNDARY := Color(0.435, 0.914, 0.690, 0.4)
const C_BG := Color(0.027, 0.039, 0.071, 0.55)

## 由 HudRoot 注入 ViewModel。
func init(view_model: HudViewModel) -> void:
	_vm = view_model

func _draw() -> void:
	if _vm == null or not _vm.is_bound():
		return
	draw_rect(Rect2(0, 0, CANVAS_SIZE, CANVAS_SIZE), C_BG)
	for o in _vm.store_value("obstacles", []):
		var mesh: Node3D = o.get("mesh")
		var half: Vector3 = o.get("half")
		if mesh and half:
			draw_rect(Rect2(CANVAS_HALF + (mesh.position.x - half.x) * MM_SCALE,
				CANVAS_HALF + (mesh.position.z - half.z) * MM_SCALE,
				half.x * 2.0 * MM_SCALE, half.z * 2.0 * MM_SCALE), C_WALL)
	var self_id := _vm.self_id()
	if not self_id.is_empty():
		var local_pos := _vm.local_position()
		var sx := CANVAS_HALF + local_pos.x * MM_SCALE
		var sz := CANVAS_HALF + local_pos.z * MM_SCALE
		draw_circle(Vector2(sx, sz), 4.0, C_SELF)
		var yaw := float(_vm.session_value("yaw", 0.0))
		draw_line(Vector2(sx, sz), Vector2(sx - sin(yaw) * 11.0, sz - cos(yaw) * 11.0), C_SELF, 2.0)
	for pid in _vm.players().keys():
		if pid == self_id:
			continue
		var target_pos: Vector3 = _vm.players()[pid].get("target_pos", Vector3.ZERO)
		draw_circle(Vector2(CANVAS_HALF + target_pos.x * MM_SCALE, CANVAS_HALF + target_pos.z * MM_SCALE), 3.5, C_OTHER)
	draw_rect(Rect2(CANVAS_HALF - Config.MAP_EXTENT * MM_SCALE, CANVAS_HALF - Config.MAP_EXTENT * MM_SCALE,
		Config.MAP_EXTENT * 2.0 * MM_SCALE, Config.MAP_EXTENT * 2.0 * MM_SCALE), C_BOUNDARY, false, 2.0)
