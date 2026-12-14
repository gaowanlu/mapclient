extends Control
# ============================================================
# minimap_control.gd — 小地图绘制 (镜像 3d-shooter/src/ui.js 的 drawMinimap)
#
# 职责: 在 Canvas 上绘制墙体 (矩形) + 本机 (绿点 + 朝向线) + 其他玩家 (蓝点) + 边界。
#
# 与 ui.js 的 drawMinimap 等价:
#   · JS 用 Canvas 2D context; Godot 用 Control._draw() + Drawing API
#   · JS 的 store.obstacles / store.players / session.yaw → 从 state 读取
#   · MAP_EXTENT=60, 画布 316×316 (CSS 158×158, 2x 缩放)
# ============================================================

const Config = preload("res://scripts/map3d/config.gd")

## 引用 state (由 orchestrator 注入)。
var _state: Node

## 画布尺寸 (mirror JS: 316×316, CSS 158×158 的 2x 版本)。
const CANVAS_SIZE := 316
const CANVAS_HALF := CANVAS_SIZE / 2.0
const MM_SCALE := CANVAS_HALF / Config.MAP_EXTENT

# ---- 颜色 (mirror CSS) ----
const C_WALL := Color(0.471, 0.588, 0.745, 0.6)      # rgba(120,150,190,.6)
const C_SELF := Color(0.435, 0.914, 0.690)            # #6fe9b0
const C_OTHER := Color(0.239, 0.608, 1.0)             # #3d9bff
const C_BOUNDARY := Color(0.435, 0.914, 0.690, 0.4)   # rgba(111,233,176,.4)
const C_BG := Color(0.027, 0.039, 0.071, 0.55)        # rgba(7,10,18,.55)

## 由 orchestrator 调用注入 state。
func init(state: Node) -> void:
	_state = state

func _draw() -> void:
	if not _state:
		return
	
	var session: Dictionary = _state.session
	var store: Dictionary = _state.store
	
	# 背景
	draw_rect(Rect2(0, 0, CANVAS_SIZE, CANVAS_SIZE), C_BG)
	
	# 墙体
	var obstacles: Array = store.get("obstacles", [])
	for o in obstacles:
		var mesh: Node3D = o.get("mesh")
		var half: Vector3 = o.get("half")
		if mesh and half:
			var px: float = CANVAS_HALF + (mesh.position.x - half.x) * MM_SCALE
			var py: float = CANVAS_HALF + (mesh.position.z - half.z) * MM_SCALE
			draw_rect(Rect2(px, py, half.x * 2.0 * MM_SCALE, half.z * 2.0 * MM_SCALE), C_WALL)
	
	# 本机 (绿色 + 朝向)
	var self_id: String = str(session.get("selfId", ""))
	if not self_id.is_empty():
		var local_pos: Vector3 = store.get("localPos", Vector3.ZERO)
		var sx: float = CANVAS_HALF + local_pos.x * MM_SCALE
		var sz: float = CANVAS_HALF + local_pos.z * MM_SCALE
		
		# 绿点
		draw_circle(Vector2(sx, sz), 4.0, C_SELF)
		
		# 朝向线
		var yaw: float = session.get("yaw", 0.0)
		var line_end := Vector2(sx + sin(yaw) * 11.0, sz + cos(yaw) * 11.0)
		draw_line(Vector2(sx, sz), line_end, C_SELF, 2.0)
	
	# 其他玩家 (蓝色)
	var players: Dictionary = store.get("players", {})
	for pid in players.keys():
		if pid == self_id:
			continue
		var p: Dictionary = players[pid]
		var target_pos: Vector3 = p.get("target_pos", Vector3.ZERO)
		var px: float = CANVAS_HALF + target_pos.x * MM_SCALE
		var pz: float = CANVAS_HALF + target_pos.z * MM_SCALE
		draw_circle(Vector2(px, pz), 3.5, C_OTHER)
	
	# 边界
	var boundary_rect := Rect2(
		CANVAS_HALF - Config.MAP_EXTENT * MM_SCALE,
		CANVAS_HALF - Config.MAP_EXTENT * MM_SCALE,
		Config.MAP_EXTENT * 2.0 * MM_SCALE,
		Config.MAP_EXTENT * 2.0 * MM_SCALE
	)
	draw_rect(boundary_rect, C_BOUNDARY, false, 2.0)
