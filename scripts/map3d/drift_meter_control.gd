extends Control
# drift_meter_control.gd — 漂移仪表绘制

var _state: Node

const CANVAS_W := 440
const CANVAS_H := 80
const DRIFT_MAX := 20.0

const C_BASELINE := Color(0.561, 0.651, 0.784, 0.18)
const C_GOOD := Color(0.435, 0.914, 0.690)
const C_WARN := Color(1.0, 0.784, 0.341)

func init(state: Node) -> void:
	_state = state

func _draw() -> void:
	if not _state:
		return
	
	var session: Dictionary = _state.session
	var store: Dictionary = _state.store
	
	draw_line(Vector2(0, CANVAS_H - 4), Vector2(CANVAS_W, CANVAS_H - 4), C_BASELINE, 1.0)
	
	var self_id: String = str(session.get("selfId", ""))
	var drift_buf: Array = store.get("driftBuf", [])
	
	if self_id.is_empty() or drift_buf.is_empty():
		return
	
	var max_val: float = DRIFT_MAX
	var color: Color = C_GOOD if session.get("driftGood", true) else C_WARN
	var n: int = drift_buf.size()
	
	var points := PackedVector2Array()
	for i in range(n):
		var x: float = 2.0 + (float(i) / 39.0) * (CANVAS_W - 4.0)
		var y: float = CANVAS_H - 4.0 - min(drift_buf[i], max_val) / max_val * (CANVAS_H - 10.0)
		points.append(Vector2(x, y))
	
	if points.size() >= 2:
		for i in range(points.size() - 1):
			draw_line(points[i], points[i + 1], color, 2.0)
	
	if points.size() > 0:
		var last_point: Vector2 = points[points.size() - 1]
		draw_circle(last_point, 3.0, color)
