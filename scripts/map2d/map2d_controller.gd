extends Node
# map2d_controller.gd — Map2D 玩法 (移植自 mapsvr/testing/html/websocket_pb_demo.html)。
# 与 3D 完全独立的模式: 复用 Net (WebSocket + ProtoAdapter) 与登录流程,
# 只处理 2D 协议 (2003 INIT / 2004-2005 PING-PONG / 2006 INPUT / 2007 STATE /
# 2008-2009 ENTER / 2010-2011 LEAVE)。坐标/速度均为像素整数, 无 ×1000 缩放,
# 无碰撞/重力/预测回滚 — 与 HTML 一致, 由服务器权威同步。
# 输入: WASD 每 80ms 检查一次, 方向变化时才发 ProtoCSReqMapInput (HTML 同款去抖);
# 方向键平移相机 (仅未初始化/跟随前有用, STATE 下发后相机重新跟随自己)。

const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")
const Map2DViewScript = preload("res://scripts/map2d/map2d_view.gd")

const MOVE_SPEED := 200 ## 像素/秒 (HTML MOVE_SPEED)
const SEND_INTERVAL := 0.08 ## 输入发送检查间隔 (秒, HTML 80ms)
const CAM_PAN_STEP := 100 ## 方向键单次平移像素 (HTML 100)

var _state: Node
var _net: Node
var _ui: Node

var _view: Node2D
var _active := false ## 已发出 ENTER_REQ (等待 INIT/ENTER_RES)
var _inited := false
var _map_info := {"inited": false, "tileSize": 50, "width": 80, "height": 80, "mapId": 0, "serverTime": 0}
var _players: Dictionary = {} # userId -> {x,y,vX,vY,lastSeq,lastClientTime}
var _cam := Vector2.ZERO
var _last_seq := 0
var _pending_dir := Vector2.ZERO
var _sent_dir := Vector2.ZERO
var _send_accum := 0.0
var _self_id := ""

func init(state: Node, net: Node, ui: Node) -> void:
	_state = state
	_net = net
	_ui = ui
	if _view == null:
		_view = Map2DViewScript.new()
		_view.name = "Map2DView"
		_view.visible = false
		add_child(_view) # Node2D 作普通 Node 的子节点仍渲染在画布上
	_push_view()

func is_active() -> bool:
	return _active

## 进入 2D 地图: 重置本地状态并发送 ENTER_REQ (game_main 负责登录/参数校验)。
func enter(map_id: int) -> void:
	_active = true
	_inited = false
	_players = {}
	_cam = Vector2.ZERO
	_last_seq = 0
	_pending_dir = Vector2.ZERO
	_sent_dir = Vector2.ZERO
	_map_info = {"inited": false, "tileSize": 50, "width": 80, "height": 80, "mapId": map_id, "serverTime": 0}
	_self_id = str(_state.session.get("selfId", ""))
	_view.visible = true
	_state.session["map_mode"] = "2d"
	_push_view()
	_net.send("ProtoCSMapEnterReq", {"mapId": map_id}, ProtoCmdScript.ProtoCmd.CS_MAP_ENTER_REQ)
	if _ui:
		_ui.log("发送进入 2D 地图 mapId=%d" % map_id)

func request_leave() -> void:
	if not _active:
		return
	_net.send("ProtoCSMapLeaveReq", {"nothing": 0}, ProtoCmdScript.ProtoCmd.CS_MAP_LEAVE_REQ)

## ENTER_RES: ret==0 时才算真正入图 (HTML 仅记日志, 这里沿用 3D 的收起控制台)。
func on_enter_res(data: Dictionary) -> void:
	if int(data.get("ret", -1)) != 0:
		if _ui:
			_ui.log("✗ 进入 2D 地图失败: ret=%d" % int(data.get("ret", -1)))
		_active = false
		_state.session["map_mode"] = ""
		_view.visible = false
		return
	_state.session["entered_map"] = true
	_state.session["map_mode"] = "2d"
	if _ui:
		_ui.update_map(int(data.get("mapId", 0)))
		_ui.set_console(false)

## INIT_DATA: 像素坐标出生点, 相机居中并钳制到地图内。
func on_init_data(data: Dictionary) -> void:
	_inited = true
	_map_info = {
		"inited": true,
		"tileSize": int(data.get("tileSize", 50)),
		"width": int(data.get("width", 80)),
		"height": int(data.get("height", 80)),
		"mapId": int(data.get("mapId", 0)),
		"serverTime": int(data.get("serverTime", 0)),
	}
	_self_id = str(data.get("userId", _self_id))
	_state.session["selfId"] = _self_id
	_state.session["entered_map"] = true
	_state.session["map_mode"] = "2d"
	var pos := Vector2(float(data.get("x", 0)), float(data.get("y", 0)))
	_players[_self_id] = {"x": pos.x, "y": pos.y, "vX": 0, "vY": 0, "lastSeq": 0, "lastClientTime": 0}
	_center_cam_on(pos)
	if _ui:
		_ui.log("✓ 2D 地图初始化: mapId=%d tile=%dpx size=%dx%d 出生点=(%d,%d)" % [
			_map_info["mapId"], _map_info["tileSize"],
			_map_info["width"] * _map_info["tileSize"], _map_info["height"] * _map_info["tileSize"],
			int(pos.x), int(pos.y)])
		_ui.set_console(false)
	_push_view()

## STATE_DATA: 全量覆盖玩家表 (服务器只下发视野内玩家), 相机跟随自己。
func on_state_data(data: Dictionary) -> void:
	if not _inited:
		return
	_map_info["serverTime"] = int(data.get("serverTime", 0))
	var next: Dictionary = {}
	for p in data.get("players", []):
		if not (p is Dictionary):
			continue
		var uid := str(p.get("userId", ""))
		if uid.is_empty():
			continue
		next[uid] = {
			"x": float(p.get("x", 0)), "y": float(p.get("y", 0)),
			"vX": int(p.get("vX", 0)), "vY": int(p.get("vY", 0)),
			"lastSeq": int(p.get("lastSeq", 0)), "lastClientTime": int(p.get("lastClientTime", 0)),
		}
	_players = next
	if _ui:
		_ui.update_online(next.size())
	if _players.has(_self_id):
		_center_cam_on(Vector2(float(_players[_self_id]["x"]), float(_players[_self_id]["y"])))
	_push_view()

func on_pong(data: Dictionary) -> void:
	var rtt := Time.get_ticks_msec() - int(data.get("clientTime", 0))
	if rtt >= 0 and rtt < 60000 and _ui:
		_ui.update_rtt(rtt)

## 本地退出 (keep_login=true 时保留 selfId, 由 game_main 统一决定)。
func exit_locally() -> void:
	_active = false
	_inited = false
	_players = {}
	_cam = Vector2.ZERO
	_pending_dir = Vector2.ZERO
	_sent_dir = Vector2.ZERO
	_last_seq = 0
	_state.session["entered_map"] = false
	_state.session["map_mode"] = ""
	_state.session["lastSeq"] = 0
	_view.visible = false
	_push_view()

func _process(delta: float) -> void:
	if not _active:
		return
	if not _inited or _is_typing():
		return
	_send_accum += delta
	if _send_accum < SEND_INTERVAL:
		return
	_send_accum = 0.0
	var dx := 0.0
	var dy := 0.0
	if Input.is_key_pressed(KEY_W): dy -= MOVE_SPEED
	if Input.is_key_pressed(KEY_S): dy += MOVE_SPEED
	if Input.is_key_pressed(KEY_A): dx -= MOVE_SPEED
	if Input.is_key_pressed(KEY_D): dx += MOVE_SPEED
	_pending_dir = Vector2(dx, dy)
	if _pending_dir == _sent_dir:
		return
	_last_seq += 1
	_net.send("ProtoCSReqMapInput", {
		"dirX": int(_pending_dir.x), "dirY": int(_pending_dir.y),
		"seq": _last_seq, "clientTime": Time.get_ticks_msec(),
	}, ProtoCmdScript.ProtoCmd.CS_REQ_MAP_INPUT)
	_sent_dir = _pending_dir

func _input(event: InputEvent) -> void:
	# 方向键单次平移 (pressed 非 echo), 与 HTML keydown 一致。
	# 注: STATE 下发后相机会被重新居中, 故主要在未初始化时有用, 保留原行为。
	if not _active or not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	match key.keycode:
		KEY_LEFT: _clamp_cam(_cam + Vector2(-CAM_PAN_STEP, 0))
		KEY_RIGHT: _clamp_cam(_cam + Vector2(CAM_PAN_STEP, 0))
		KEY_UP: _clamp_cam(_cam + Vector2(0, -CAM_PAN_STEP))
		KEY_DOWN: _clamp_cam(_cam + Vector2(0, CAM_PAN_STEP))
		_: return
	_push_view()

func _center_cam_on(pos: Vector2) -> void:
	var vp: Vector2 = _viewport_size()
	_clamp_cam(pos - vp * 0.5)

func _clamp_cam(cam: Vector2) -> void:
	if not _inited:
		_cam = cam
		return
	var tile := float(_map_info.get("tileSize", 50))
	var max_cam: Vector2 = Vector2(float(_map_info.get("width", 80)) * tile, float(_map_info.get("height", 80)) * tile) - _viewport_size()
	_cam = Vector2(clampf(cam.x, 0.0, maxf(0.0, max_cam.x)), clampf(cam.y, 0.0, maxf(0.0, max_cam.y)))

func _push_view() -> void:
	if _view:
		_view.set_state(_map_info, _players, _cam, _self_id)

func _is_typing() -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	var owner := vp.gui_get_focus_owner()
	return owner is LineEdit or owner is TextEdit

func _viewport_size() -> Vector2:
	return get_viewport().get_visible_rect().size if get_viewport() else Vector2(1280, 720)
