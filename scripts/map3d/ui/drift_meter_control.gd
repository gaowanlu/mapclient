class_name DriftMeterControl
extends Control
# drift_meter_control.gd — 漂移仪表绘制 (只经 HudViewModel 读取)。

var _vm: HudViewModel

const CANVAS_W := 440
const CANVAS_H := 80
const DRIFT_MAX := 20.0

const C_BASELINE := Color(0.561, 0.651, 0.784, 0.18)
const C_GOOD := Color(0.435, 0.914, 0.690)
const C_WARN := Color(1.0, 0.784, 0.341)

func init(view_model: HudViewModel) -> void:
	_vm = view_model

func _draw() -> void:
	if _vm == null or not _vm.is_bound():
		return
	draw_line(Vector2(0, CANVAS_H - 4), Vector2(CANVAS_W, CANVAS_H - 4), C_BASELINE, 1.0)
	if _vm.self_id().is_empty():
		return
	var drift_buf: Array = _vm.store_value("driftBuf", [])
	if drift_buf.is_empty():
		return
	var color := C_GOOD if _vm.drift_good() else C_WARN
	var points := PackedVector2Array()
	for i in range(drift_buf.size()):
		points.append(Vector2(2.0 + (float(i) / 39.0) * (CANVAS_W - 4.0),
			CANVAS_H - 4.0 - min(float(drift_buf[i]), DRIFT_MAX) / DRIFT_MAX * (CANVAS_H - 10.0)))
	for i in range(points.size() - 1):
		draw_line(points[i], points[i + 1], color, 2.0)
	if not points.is_empty():
		draw_circle(points[points.size() - 1], 3.0, color)
