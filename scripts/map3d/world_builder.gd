extends Node3D
# world_builder.gd — 地图/床: 由服务器下发配置构建

const Config = preload("res://scripts/map3d/config.gd")
const BRICK_WALL_SHADER := preload("res://scripts/map3d/shaders/brick_wall.gdshader")

## 砖墙材质缓存 (按服务器下发的颜色共享, 砖块尺寸按米在世界空间投影)
var _brick_materials: Dictionary = {}

## 场景根节点。由 orchestrator 注入 (Main 节点)。
var _scene: Node3D
## 共享状态节点 (持有 session/store)。由 orchestrator 注入。
var _state: Node
## 场景构建器 (持有 ground/grid/sun 等静态场景节点)。由 orchestrator 注入。
var _scene_builder: Node
## UI 管理器 (用于日志输出)。由 orchestrator 注入。
var _ui: Node

## 初始化: 由 orchestrator 注入依赖。
func init(scene: Node3D, state: Node, scene_builder: Node, ui: Node = null) -> void:
	_scene = scene
	_state = state
	_scene_builder = scene_builder
	_ui = ui

## 按服务器颜色获取砖墙材质 (同色共享; 以服务器颜色为基准生成深浅砖色, 保留砖缝纹理)
func _get_brick_material(color: Color) -> ShaderMaterial:
	var key := color.to_html(false)
	if not _brick_materials.has(key):
		var mat := ShaderMaterial.new()
		mat.shader = BRICK_WALL_SHADER
		mat.set_shader_parameter("brick_color_base", color)
		mat.set_shader_parameter("brick_color_dark", color.darkened(0.42))
		mat.set_shader_parameter("brick_color_light", color.lightened(0.28))
		_brick_materials[key] = mat
	return _brick_materials[key]

## 创建盒体 mesh, 位置 (x, GROUND_Y + yRel, z); collide 时加入 store.obstacles / obstacleMeshes。
## 障碍物 / 建筑 / 围墙使用程序化砖墙材质, 颜色取服务器下发的 color 字段。
func add_box(x: float, y_rel: float, z: float, w: float, h: float, d: float, color: Color, collide: bool = true, boundary: bool = false) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(w, h, d)

	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.material_override = _get_brick_material(color)
	m.position = Vector3(x, _ground_y() + y_rel, z)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_scene.add_child(m)
	_store_map_meshes().append(m)

	if collide:
		_store_obstacles().append({
			"mesh": m,
			"half": Vector3(w / 2.0, h / 2.0, d / 2.0),
			"boundary": boundary,
		})
		_store_obstacle_meshes().append(m)
	return m

## 由服务器下发的地图数据构建地图。
## data 为 {name, groundY, boxes, beds, centerX, centerZ, mapId} 的字典。
func build_map_from_server(data: Dictionary) -> void:
	_clear_map_meshes()
	_store_obstacles().clear()
	_store_obstacle_meshes().clear()
	clear_beds()

	var ground_y: float = _ground_y()
	_update_scene_for_ground_y(ground_y)

	# 服务器坐标 ×1000, 客户端除以 1000 得本地单位。
	var boxes: Array = data.get("boxes", [])
	var beds: Array = data.get("beds", [])
	var map_name: String = str(data.get("name", ""))

	# 地图内容包围盒 (本地 XZ 平面): 地图尺寸不固定, 由服务器下发的盒体/床动态计算,
	# 小地图据此自适应缩放/居中。使用 Rect2(x=minX, y=minZ, w, d)。
	var min_x := INF
	var min_z := INF
	var max_x := -INF
	var max_z := -INF

	for box_data in boxes:
		var b := _msg_to_dict(box_data)
		var bx: float = float(b.get("x", 0)) / Config.MAP_DATA_SCALE
		var by: float = float(b.get("y", 0)) / Config.MAP_DATA_SCALE
		var bz: float = float(b.get("z", 0)) / Config.MAP_DATA_SCALE
		var bw: float = float(b.get("w", 0)) / Config.MAP_DATA_SCALE
		var bh: float = float(b.get("h", 0)) / Config.MAP_DATA_SCALE
		var bd: float = float(b.get("d", 0)) / Config.MAP_DATA_SCALE
		var col: int = int(b.get("color", 0))
		var collide: bool = bool(b.get("collide", true))
		var boundary: bool = bool(b.get("boundary", false))
		var c: Color = _color_from_hex(col)

		add_box(bx, by, bz, bw, bh, bd, c, collide, boundary)
		min_x = minf(min_x, bx - bw * 0.5)
		max_x = maxf(max_x, bx + bw * 0.5)
		min_z = minf(min_z, bz - bd * 0.5)
		max_z = maxf(max_z, bz + bd * 0.5)

	for bed_data in beds:
		var bd_dict := _msg_to_dict(bed_data)
		build_bed(bd_dict)
		# 床可能旋转: 按旋转后的 XZ 轴对齐包围盒扩展地图范围。
		var bed_x: float = float(bd_dict.get("x", 0)) / Config.MAP_DATA_SCALE
		var bed_z: float = float(bd_dict.get("z", 0)) / Config.MAP_DATA_SCALE
		var bed_hw: float = float(bd_dict.get("w", 0)) / Config.MAP_DATA_SCALE * 0.5
		var bed_hd: float = float(bd_dict.get("d", 0)) / Config.MAP_DATA_SCALE * 0.5
		var bed_rot: float = float(bd_dict.get("rotY", 0)) / Config.MAP_DATA_SCALE
		var rc: float = absf(cos(bed_rot))
		var rs: float = absf(sin(bed_rot))
		var ex: float = rc * bed_hw + rs * bed_hd
		var ez: float = rs * bed_hw + rc * bed_hd
		min_x = minf(min_x, bed_x - ex)
		max_x = maxf(max_x, bed_x + ex)
		min_z = minf(min_z, bed_z - ez)
		max_z = maxf(max_z, bed_z + ez)

	var map_bounds := Rect2()
	if min_x <= max_x and min_z <= max_z:
		map_bounds = Rect2(min_x, min_z, max_x - min_x, max_z - min_z)

	if _state:
		_state.session["mapName"] = map_name
		_state.session["groundY"] = ground_y
		_state.session["mapSpaceScale"] = Config.MAP_DATA_SCALE
		_state.store["mapBounds"] = map_bounds

	var log_text := "地图配置已下发: %s 盒数=%d 床数=%d (地面Y=%.1f)" % [map_name, boxes.size(), beds.size(), ground_y]
	_log(log_text)

## 离开地图/断开连接时清空已构建的地图 (网格/碰撞盒/床), 与 build_map_from_server 的清理部分一致。
func clear_map() -> void:
	_clear_map_meshes()
	_store_obstacles().clear()
	_store_obstacle_meshes().clear()
	clear_beds()
	if _state:
		_state.session["mapName"] = ""
		_state.session["mapSize"] = Vector3.ZERO
		_state.store["mapBounds"] = Rect2()

func clear_beds() -> void:
	var beds_store = _store_beds()
	for key in beds_store.keys():
		var bd = beds_store[key]
		if bd.get("group") != null:
			_scene.remove_child(bd["group"])
			(bd["group"] as Node).queue_free()
	beds_store.clear()

## 更新床的占用状态: user_id 为 null 表示空闲, 否则为占用者 ID。
func set_bed_sleeper(bed_id: String, user_id: Variant) -> void:
	var beds_store = _store_beds()
	if not beds_store.has(bed_id):
		return
	var bd: Dictionary = beds_store[bed_id]
	if not bd.get("group"):
		return

	# 占用: 床垫高亮 (琥珀色); 空闲: 恢复原色。
	var mattress_mat: StandardMaterial3D = bd["mat"]
	var occupied := user_id != null
	if mattress_mat:
		mattress_mat.albedo_color = Color(0xc / 255.0, 0x86 / 255.0, 0x2a / 255.0) if occupied else (bd["base_color"] as Color)
		mattress_mat.emission = Color(0x3a / 255.0, 0x24 / 255.0, 0x08 / 255.0) if occupied else Color(0, 0, 0)
		mattress_mat.emission_energy_multiplier = 0.85 if occupied else 0.0

	bd["sleeper"] = user_id

## 更新场景所有节点的位置以反映新的 groundY。
func _update_scene_for_ground_y(ground_y: float) -> void:
	if _scene_builder and _scene_builder.has_method("get_sun"):
		var sun: Node3D = _scene_builder.call("get_sun")
		if sun:
			sun.position.y = ground_y + 120.0  # 与 scene_builder._build_lights 中的 sun.position.y 一致

## 创建一张床: 床架 + 床垫 + 枕头 + 床头板。不参与碰撞 (服务器权威)。
func build_bed(bd: Dictionary) -> void:
	var S: float = Config.MAP_DATA_SCALE
	var w: float = float(bd.get("w", 0)) / S
	var d: float = float(bd.get("d", 0)) / S
	var h: float = float(bd.get("h", 0)) / S
	var x: float = float(bd.get("x", 0)) / S
	var z: float = float(bd.get("z", 0)) / S
	var rotY: float = float(bd.get("rotY", 0)) / Config.MAP_DATA_SCALE  # rotY 换算为弧度

	var group := Node3D.new()
	group.position = Vector3(x, _ground_y(), z)
	group.rotation.y = rotY
	_scene.add_child(group)

	var frame_mat := StandardMaterial3D.new()
	frame_mat.albedo_color = Color(0x4a / 255.0, 0x38 / 255.0, 0x26 / 255.0)
	frame_mat.roughness = 0.8
	var frame := MeshInstance3D.new()
	var frame_mesh := BoxMesh.new()
	frame_mesh.size = Vector3(w, 0.3, d)
	frame.mesh = frame_mesh
	frame.material_override = frame_mat
	frame.position = Vector3(0, 0.15, 0)
	frame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	group.add_child(frame)

	var mattress_mat := StandardMaterial3D.new()
	var mattress_color := Color(0x7a / 255.0, 0x5c / 255.0, 0x3e / 255.0)
	if bd.get("color") != null:
		mattress_color = _color_from_hex(int(bd["color"]))
	mattress_mat.albedo_color = mattress_color
	mattress_mat.roughness = 0.9
	var mattress := MeshInstance3D.new()
	var mattress_mesh := BoxMesh.new()
	mattress_mesh.size = Vector3(w * 0.96, 0.22, d * 0.96)
	mattress.mesh = mattress_mesh
	mattress.material_override = mattress_mat
	mattress.position = Vector3(0, 0.42, 0)
	mattress.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	group.add_child(mattress)

	var pillow_mat := StandardMaterial3D.new()
	pillow_mat.albedo_color = Color(0xe8 / 255.0, 0xe0 / 255.0, 0xd0 / 255.0)
	pillow_mat.roughness = 0.95
	var pillow := MeshInstance3D.new()
	var pillow_mesh := BoxMesh.new()
	pillow_mesh.size = Vector3(w * 0.7, 0.14, d * 0.22)
	pillow.mesh = pillow_mesh
	pillow.material_override = pillow_mat
	pillow.position = Vector3(0, 0.56, -d * 0.32)
	pillow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	group.add_child(pillow)

	var headboard_mat := StandardMaterial3D.new()
	headboard_mat.albedo_color = Color(0x4a / 255.0, 0x38 / 255.0, 0x26 / 255.0)
	headboard_mat.roughness = 0.8
	var headboard := MeshInstance3D.new()
	var headboard_mesh := BoxMesh.new()
	headboard_mesh.size = Vector3(w, 0.7, 0.12)
	headboard.mesh = headboard_mesh
	headboard.material_override = headboard_mat
	headboard.position = Vector3(0, 0.55, -d / 2.0 + 0.06)
	headboard.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	group.add_child(headboard)

	var beds_store = _store_beds()
	beds_store[str(bd.get("bedId", ""))] = {
		"id": str(bd.get("bedId", "")),
		"node": group,
		"mat": mattress_mat,
		"base_color": mattress_color,
		"frame": frame,
		"mattress": mattress,
		"pillow": pillow,
		"headboard": headboard,
		"x": x, "z": z,
		"w": w, "d": d,
		"rotY": rotY,
		"color": bd.get("color"),
		"sleeper": null,
		"surfaceY": _ground_y() + 0.5,  # 床面高度 (世界坐标)
	}

## 读取地面高度 (groundY)。
func _ground_y() -> float:
	if _state:
		var v = _state.session.get("GROUND_Y")
		if v != null:
			return float(v)
	return Config.GROUND_Y_DEFAULT

func _store_map_meshes() -> Array:
	if _state == null:
		return []
	return _state.store.get("mapMeshes", [])

func _store_obstacles() -> Array:
	if _state == null:
		return []
	return _state.store.get("obstacles", [])

func _store_obstacle_meshes() -> Array:
	if _state == null:
		return []
	return _state.store.get("obstacleMeshes", [])

func _store_beds() -> Dictionary:
	if _state == null:
		return {}
	return _state.store.get("beds", {})

## 清空已构建的地图网格。
func _clear_map_meshes() -> void:
	var meshes := _store_map_meshes()
	for m in meshes:
		if m is Node:
			(m as Node).get_parent().remove_child(m)
			(m as Node).queue_free()
	meshes.clear()

## 将消息对象转换为字典 (通过 getter 方法提取字段值)。
func _msg_to_dict(msg) -> Dictionary:
	var result := {}
	var box_fields = ["x", "y", "z", "w", "h", "d", "color", "collide", "boundary"]
	var bed_fields = ["bedId", "x", "y", "z", "w", "h", "d", "rotY", "color"]

	if msg.has_method("get_x"):
		for field in box_fields:
			var getter_name = "get_" + field
			if msg.has_method(getter_name):
				var value = msg.call(getter_name)
				result[field] = value

	if msg.has_method("get_bedId"):
		for field in bed_fields:
			var getter_name = "get_" + field
			if msg.has_method(getter_name):
				var value = msg.call(getter_name)
				result[field] = value

	return result

## 颜色从十六进制整数转 Color, 兼容 RRGGBB 与 AARRGGBB 两种格式。
func _color_from_hex(hex: int) -> Color:
	var v := hex & 0xFFFFFF
	var r := float((v >> 16) & 0xFF) / 255.0
	var g := float((v >> 8) & 0xFF) / 255.0
	var b := float(v & 0xFF) / 255.0
	return Color(r, g, b, 1.0)

## 日志: 通过 HudRoot 转发到控制台。
func _log(text: String) -> void:
	if _ui and _ui.has_method("log"):
		_ui.call("log", text)
	else:
		print("[world] ", text)
