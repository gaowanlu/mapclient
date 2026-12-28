extends Node2D
# map2d_view.gd — Map2D 渲染 (移植自 HTML demo 的 canvas 绘制)。
# 世界坐标即像素坐标; 本节点 position = -cam (左上角), _draw 在世界坐标系绘制。
# 只画可视范围内的网格线, 玩家画圆 + userId + 坐标, 自身绿色、他人蓝色。
# 背景画不透明色块覆盖整个可视世界矩形, 遮住背后的 3D 场景。

var _map_info := {"inited": false, "tileSize": 50, "width": 80, "height": 80, "mapId": 0, "serverTime": 0}
var _players: Dictionary = {} # userId -> {x, y, vX, vY, lastSeq, lastClientTime}
var _cam := Vector2.ZERO ## 相机左上角 (世界像素)
var _self_id := ""

func set_state(map_info: Dictionary, players: Dictionary, cam: Vector2, self_id: String) -> void:
	_map_info = map_info
	_players = players
	_cam = cam
	_self_id = self_id
	position = -cam
	queue_redraw()

func _process(_delta: float) -> void:
	# 输入/同步由控制器每帧更新 _cam; 这里只负责重绘 (数据未变时重绘无副作用)。
	queue_redraw()

func _draw() -> void:
	var tile := int(_map_info.get("tileSize", 50))
	if tile <= 0:
		tile = 50
	var vp := get_viewport_rect().size
	if vp.x <= 0 or vp.y <= 0:
		return
	# 背景 (世界矩形 = 可视矩形 + cam)
	draw_rect(Rect2(_cam, vp), Color(0.06, 0.09, 0.14))
	# 地图边界 (已初始化时)
	if bool(_map_info.get("inited", false)):
		var map_size := Vector2(float(_map_info.get("width", 80)) * tile, float(_map_info.get("height", 80)) * tile)
		draw_rect(Rect2(Vector2.ZERO, map_size), Color(0.0, 0.0, 0.0, 0.35), false, 2.0)
	# 网格 (仅可视范围, 与 HTML 一致的对齐偏移)
	var offset := Vector2(fposmod(_cam.x, tile), fposmod(_cam.y, tile))
	var cols := int(ceil(vp.x / tile)) + 2
	var rows := int(ceil(vp.y / tile)) + 2
	var grid_color := Color(0.12, 0.23, 0.29, 0.5)
	for i in range(-1, cols):
		var x: float = _cam.x + i * tile - offset.x
		draw_line(Vector2(x, _cam.y - tile), Vector2(x, _cam.y + vp.y + tile), grid_color, 1.0)
	for j in range(-1, rows):
		var y: float = _cam.y + j * tile - offset.y
		draw_line(Vector2(_cam.x - tile, y), Vector2(_cam.x + vp.x + tile, y), grid_color, 1.0)
	# 玩家
	var font := ThemeDB.fallback_font
	for uid in _players:
		var p: Dictionary = _players[uid]
		var pos := Vector2(float(p.get("x", 0)), float(p.get("y", 0)))
		if not Rect2(_cam - Vector2(tile, tile), vp + Vector2(tile * 2, tile * 2)).has_point(pos):
			continue
		var is_self := str(uid) == _self_id
		var radius := maxf(4.0, tile * 0.22)
		draw_circle(pos + Vector2(0, radius * 1.1), radius * 0.8, Color(0, 0, 0, 0.14))
		draw_circle(pos, radius, Color(0.13, 0.79, 0.59) if is_self else Color(0.23, 0.63, 1.0))
		draw_string(font, pos + Vector2(radius + 8, -6), str(uid), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.9, 0.96, 1.0))
		draw_string(font, pos + Vector2(radius + 8, 8), "(%d,%d)" % [int(round(pos.x)), int(round(pos.y))], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.81, 0.91, 1.0))
	# HUD (世界坐标系: 左上角 = _cam)
	var hud_bg := Rect2(_cam + Vector2(8, 8), Vector2(320, 72))
	draw_rect(hud_bg, Color(0.01, 0.03, 0.05, 0.6))
	var hud_text := "Map: %s  Tile: %d px  Size: %dx%d" % [
		_map_info.get("mapId", "-"), tile,
		int(_map_info.get("width", 80)) * tile, int(_map_info.get("height", 80)) * tile]
	draw_string(font, _cam + Vector2(16, 30), hud_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.9, 0.96, 1.0))
	draw_string(font, _cam + Vector2(16, 48), "Players: %d" % _players.size(), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.9, 0.96, 1.0))
	draw_string(font, _cam + Vector2(16, 66), "Cam: %d, %d  WASD 移动 / 方向键平移相机" % [int(_cam.x), int(_cam.y)], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.9, 0.96, 1.0))
