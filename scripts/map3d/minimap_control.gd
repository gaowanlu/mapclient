extends Control
# minimap_control.gd — 小地图绘制: 墙体 + 本机 + 其他玩家 + 边界

const Config = preload("res://scripts/map3d/config.gd")

var _state: Node

const CANVAS_SIZE := 160
const CANVAS_HALF := CANVAS_SIZE / 2.0
const MM_SCALE := CANVAS_HALF / Config.MAP_EXTENT

const C_WALL := Color(0.471, 0.588, 0.745, 0.6)
const C_SELF := Color(0.435, 0.914, 0.690)
const C_OTHER := Color(0.239, 0.608, 1.0)
const C_BOUNDARY := Color(0.435, 0.914, 0.690, 0.4)
const C_BG := Color(0.027, 0.039, 0.071, 0.55)

## 由 orchestrator 调用注入 state。
func init(state: Node) -> void:
	_state = state

func _draw() -> void:
	if not _state:
		return
	
	var session: Dictionary = _state.session
	var store: Dictionary = _state.store
	
	draw_rect(Rect2(0, 0, CANVAS_SIZE, CANVAS_SIZE), C_BG)
	
	var obstacles: Array = store.get("obstacles", [])
	for o in obstacles:
		var mesh: Node3D = o.get("mesh")
		var half: Vector3 = o.get("half")
		if mesh and half:
			var px: float = CANVAS_HALF + (mesh.position.x - half.x) * MM_SCALE
			var py: float = CANVAS_HALF + (mesh.position.z - half.z) * MM_SCALE
			draw_rect(Rect2(px, py, half.x * 2.0 * MM_SCALE, half.z * 2.0 * MM_SCALE), C_WALL)
	
	var self_id: String = str(session.get("selfId", ""))
	if not self_id.is_empty():
		var local_pos: Vector3 = store.get("localPos", Vector3.ZERO)
		var sx: float = CANVAS_HALF + local_pos.x * MM_SCALE
		var sz: float = CANVAS_HALF + local_pos.z * MM_SCALE
		
		draw_circle(Vector2(sx, sz), 4.0, C_SELF)
		
		var yaw: float = session.get("yaw", 0.0)
		# 前向为 (-sin(yaw), -cos(yaw)) (与相机/角色 -Z 朝向一致);
		# 小地图 canvas X=世界 X、canvas Y=世界 Z, 故朝向线取负值。
		var line_end := Vector2(sx - sin(yaw) * 11.0, sz - cos(yaw) * 11.0)
		draw_line(Vector2(sx, sz), line_end, C_SELF, 2.0)
	
	var players: Dictionary = store.get("players", {})
	for pid in players.keys():
		if pid == self_id:
			continue
		var p: Dictionary = players[pid]
		var target_pos: Vector3 = p.get("target_pos", Vector3.ZERO)
		var px: float = CANVAS_HALF + target_pos.x * MM_SCALE
		var pz: float = CANVAS_HALF + target_pos.z * MM_SCALE
		draw_circle(Vector2(px, pz), 3.5, C_OTHER)
	
	var boundary_rect := Rect2(
		CANVAS_HALF - Config.MAP_EXTENT * MM_SCALE,
		CANVAS_HALF - Config.MAP_EXTENT * MM_SCALE,
		Config.MAP_EXTENT * 2.0 * MM_SCALE,
		Config.MAP_EXTENT * 2.0 * MM_SCALE
	)
	draw_rect(boundary_rect, C_BOUNDARY, false, 2.0)
