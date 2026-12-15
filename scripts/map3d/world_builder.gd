extends Node3D
# ============================================================
# world_builder.gd — 地图/床: 由服务器下发配置构建
# (mirror 3d-shooter/src/world.js)
#
# 墙体/建筑唯一数据源是服务器 Lua 配置 (lua/Map3D/Map3DMapConfig.lua),
# 权威碰撞(人物/子弹 vs 墙体)在服务器执行;
# 客户端用同一份盒数据渲染地图, 并做本地移动预测
#
# 架构 (D-006): 场景单例 — 由 game_main.gd (orchestrator) 实例化为子节点,
#   生命周期与 3D 客户端场景树一致 (mirror JS 的 module 单例)。
#   不注册为 project.godot 的 autoload, 以保持与现有 2D/demo 代码隔离。
#
# 与 world.js 的对应:
#   · JS 的 scene (THREE.Scene) → Godot 的场景根节点 (由 orchestrator 注入的 _scene)
#   · JS 的 store.mapMeshes / obstacles / obstacleMeshes / beds → state.gd 的 store
#   · JS 的 session.GROUND_Y / session.mapName → state.gd 的 session
#   · JS 的 import { scene, ground, gridHelper, sun } from "./scene.js" →
#     通过 _scene_builder 访问 (get_ground()/get_grid()/get_sun())
# ============================================================

const Config = preload("res://scripts/map3d/config.gd")

## 场景根节点 (three.js 的 scene)。由 orchestrator 注入 (Main 节点)。
var _scene: Node3D
## 共享状态节点 (持有 session/store)。由 orchestrator 注入。
var _state: Node
## 场景构建器 (持有 ground/grid/sun 等静态场景节点)。由 orchestrator 注入。
var _scene_builder: Node
## UI 管理器 (用于日志输出)。由 orchestrator 注入。
var _ui: Node

# ============================================================
# 初始化 (由 orchestrator 调用 init 注入依赖)
# ============================================================
func init(scene: Node3D, state: Node, scene_builder: Node, ui: Node = null) -> void:
	_scene = scene
	_state = state
	_scene_builder = scene_builder
	_ui = ui

# ============================================================
# 公共 API (mirror world.js 的 export)
# ============================================================

## 创建一个盒体 mesh (mirror world.js 的 addBox)。
## 参数与 world.js 完全一致: x, yRel, z, w, h, d, color, collide。
## 位置 (x, GROUND_Y + yRel, z); 若 collide, 加入 store.obstacles / obstacleMeshes。
func add_box(x: float, y_rel: float, z: float, w: float, h: float, d: float, color: Color, collide: bool = true) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(w, h, d)

	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.82
	mat.metallic = 0.05

	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.material_override = mat
	m.position = Vector3(x, _ground_y() + y_rel, z)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_scene.add_child(m)
	_store_map_meshes().append(m)

	if collide:
		_store_obstacles().append({
			"mesh": m,
			"half": Vector3(w / 2.0, h / 2.0, d / 2.0),
		})
		_store_obstacle_meshes().append(m)
	return m

## 由服务器下发的地图数据构建地图 (mirror world.js 的 buildMapFromServer)。
## data 为 {name, groundY, boxes, beds, centerX, centerZ, mapId} 的字典。
func build_map_from_server(data: Dictionary) -> void:
	# 清理旧地图 (mirror world.js: for (const m of store.mapMeshes) scene.remove(m))
	_clear_map_meshes()
	_store_obstacles().clear()
	_store_obstacle_meshes().clear()
	clear_beds()

	# 更新 ground/grid/sun 的位置 (mirror world.js: ground.position.y = session.GROUND_Y 等)
	var ground_y: float = _ground_y()
	_update_scene_for_ground_y(ground_y)

	# 服务器坐标 ×1000, 客户端除以 1000 得本地单位 (mirror world.js: b.x / MAP_DATA_SCALE)
	var boxes: Array = data.get("boxes", [])
	var beds: Array = data.get("beds", [])
	var map_name: String = str(data.get("name", ""))

	for b in boxes:
		# b 是 ProtoMap3DBoxData 对象, 需要通过 data[tag].field.value 访问字段
		var bx: float = 0.0
		var by: float = 0.0
		var bz: float = 0.0
		var bw: float = 0.0
		var bh: float = 0.0
		var bd: float = 0.0
		var col: int = 0
		var has_col: bool = false
		var collide: bool = true
		var c: Color = Color(0.5, 0.5, 0.5)

		if b is Dictionary:
			# 兼容字典格式
			bx = float(b.get("x", 0)) / Config.MAP_DATA_SCALE
			by = float(b.get("y", 0)) / Config.MAP_DATA_SCALE
			bz = float(b.get("z", 0)) / Config.MAP_DATA_SCALE
			bw = float(b.get("w", 0)) / Config.MAP_DATA_SCALE
			bh = float(b.get("h", 0)) / Config.MAP_DATA_SCALE
			bd = float(b.get("d", 0)) / Config.MAP_DATA_SCALE
			col = int(b.get("color", 0))
			has_col = b.get("color") != null
			collide = b.get("collide") != false
		else:
			# protobuf 对象格式
			var box_data = b.get("data") if b.has_method("get") else {}
			if box_data.has("x"):
				bx = float(box_data["x"].field.value) / Config.MAP_DATA_SCALE
			if box_data.has("y"):
				by = float(box_data["y"].field.value) / Config.MAP_DATA_SCALE
			if box_data.has("z"):
				bz = float(box_data["z"].field.value) / Config.MAP_DATA_SCALE
			if box_data.has("w"):
				bw = float(box_data["w"].field.value) / Config.MAP_DATA_SCALE
			if box_data.has("h"):
				bh = float(box_data["h"].field.value) / Config.MAP_DATA_SCALE
			if box_data.has("d"):
				bd = float(box_data["d"].field.value) / Config.MAP_DATA_SCALE
			if box_data.has("color"):
				col = int(box_data["color"].field.value)
				has_col = true
			if box_data.has("collide"):
				collide = box_data["collide"].field.value != false

		add_box(bx, by, bz, bw, bh, bd, c, collide)

	# 床 (mirror world.js: for (const bd of data.beds) buildBed(bd))
	for bed_data in beds:
		# 将 protobuf 对象转换为字典格式
		var bed_dict := {}
		if bed_data is Dictionary:
			# 如果已经是字典，直接使用
			bed_dict = bed_data
		else:
			# protobuf 对象，提取字段
			var bed_data_obj = bed_data.get("data") if bed_data.has_method("get") else {}
			if bed_data_obj.has("bedId"):
				bed_dict["bedId"] = bed_data_obj["bedId"].field.value
			if bed_data_obj.has("x"):
				bed_dict["x"] = bed_data_obj["x"].field.value
			if bed_data_obj.has("y"):
				bed_dict["y"] = bed_data_obj["y"].field.value
			if bed_data_obj.has("z"):
				bed_dict["z"] = bed_data_obj["z"].field.value
			if bed_data_obj.has("w"):
				bed_dict["w"] = bed_data_obj["w"].field.value
			if bed_data_obj.has("h"):
				bed_dict["h"] = bed_data_obj["h"].field.value
			if bed_data_obj.has("d"):
				bed_dict["d"] = bed_data_obj["d"].field.value
			if bed_data_obj.has("color"):
				bed_dict["color"] = bed_data_obj["color"].field.value
			if bed_data_obj.has("rotY"):
				bed_dict["rotY"] = bed_data_obj["rotY"].field.value
			# 兼容、确保 compbedData 字段存在
			if not bed_dict.has("bedId"):
				bed_dict["bedId"] = ""
			if not bed_dict.has("x"):
				bed_dict["x"] = 0.0
			if not bed_dict.has("y"):
				bed_dict["y"] = 0.0
			if not bed_dict.has("z"):
				bed_dict["z"] = 0.0
			if not bed_dict.has("w"):
				bed_dict["w"] = 0.0
			if not bed_dict.has("h"):
				bed_dict["h"] = 0.0
			if not bed_dict.has("d"):
				bed_dict["d"] = 0.0
			if not bed_dict.has("color"):
				bed_dict["color"] = 0
			if not bed_dict.has("rotY"):
				bed_dict["rotY"] = 0.0
		
		build_bed(bed_dict)

	if _state:
		_state.session["mapName"] = map_name
		_state.session["groundY"] = ground_y
		_state.session["mapSpaceScale"] = Config.MAP_DATA_SCALE

	# 日志 (mirror world.js: log("✓ 地图配置已下发: " + ...))
	var log_text := "地图配置已下发: %s 盒数=%d 床数=%d (地面Y=%.1f)" % [map_name, boxes.size(), beds.size(), ground_y]
	_log(log_text)

## 清空床数据 (mirror world.js 的 clearBeds)。
func clear_beds() -> void:
	var beds_store = _store_beds()
	for key in beds_store.keys():
		var bd = beds_store[key]
		if bd.get("group") != null:
			_scene.remove_child(bd["group"])
			(bd["group"] as Node).queue_free()
	beds_store.clear()

## 更新床的占用状态 (mirror world.js 的 setBedSleeper)。
## bed_id 为 String; userId 为 null 表示空闲, 否则为占用者 ID。
func set_bed_sleeper(bed_id: String, user_id: Variant) -> void:
	var beds_store = _store_beds()
	if not beds_store.has(bed_id):
		return
	var bd: Dictionary = beds_store[bed_id]
	if not bd.get("group"):
		return

	# 占用: 床垫高亮 (琥珀色); 空闲: 恢复原色 (mirror world.js 的 setBedSleeper)
	var mattress_mat: StandardMaterial3D = bd["mat"]
	var occupied := user_id != null
	if mattress_mat:
		mattress_mat.albedo_color = Color(0xc / 255.0, 0x86 / 255.0, 0x2a / 255.0) if occupied else (bd["base_color"] as Color)
		mattress_mat.emission = Color(0x3a / 255.0, 0x24 / 255.0, 0x08 / 255.0) if occupied else Color(0, 0, 0)
		mattress_mat.emission_energy_multiplier = 0.85 if occupied else 0.0

	# 更新 store.beds 的占用状态 (mirror world.js: bd.sleeper = userId)
	bd["sleeper"] = user_id

## 更新场景所有节点的位置以反映新的 groundY (mirror world.js 的 buildMapFromServer 中的 sunTarget 等)。
func _update_scene_for_ground_y(ground_y: float) -> void:
	# three.js: 仅更新 sun.position.y 和 sunTarget.position.y (scene.js:37-38)。
	# Godot 无 sunTarget, 且 ground/grid 的位置在 scene_builder 中已固定 (不随 GROUND_Y 变化)。
	# 这里仅更新太阳的 y 坐标 (mirror world.js: sun.position.y = session.GROUND_Y + 120)。
	if _scene_builder and _scene_builder.has_method("get_sun"):
		var sun: Node3D = _scene_builder.call("get_sun")
		if sun:
			sun.position.y = ground_y + 120.0  # 与 scene_builder._build_lights 中的 sun.position.y 一致

# ============================================================
# 床构建 (mirror world.js 的 buildBed)
# ============================================================

## 创建一张床 (mirror world.js 的 buildBed): 床架 + 床垫 + 枕头 + 床头板。
## 不参与碰撞 (服务器权威)。
func build_bed(bd: Dictionary) -> void:
	var S: float = Config.MAP_DATA_SCALE
	var w: float = float(bd.get("w", 0)) / S
	var d: float = float(bd.get("d", 0)) / S
	var h: float = float(bd.get("h", 0)) / S
	var x: float = float(bd.get("x", 0)) / S
	var z: float = float(bd.get("z", 0)) / S
	var rotY: float = float(bd.get("rotY", 0)) / Config.MAP_DATA_SCALE  # world.js: rotY / 1000 (弧度)

	var group := Node3D.new()
	group.position = Vector3(x, _ground_y(), z)
	group.rotation.y = rotY
	_scene.add_child(group)

	# 床架 (底座): BoxGeometry(w, 0.3, d) @ y=0.15, material 0x4a3826, roughness 0.8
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

	# 床垫: BoxGeometry(w*0.96, 0.22, d*0.96) @ y=0.42, material color (default 0x7a5c3e), roughness 0.9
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

	# 枕头: BoxGeometry(w*0.7, 0.14, d*0.22) @ y=0.56, z=-d*0.32, material 0xe8e0d0, roughness 0.95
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

	# 床头板: BoxGeometry(w, 0.7, 0.12) @ y=0.55, z=-d/2+0.06, material 0x4a3826, roughness 0.8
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

	# 存储床数据 (mirror world.js: store.beds.set(...))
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
		"surfaceY": _ground_y() + 0.5,  # 床面高度 (世界坐标), 与 player.js 的 BED_SURFACE_Y 一致
	}

# ============================================================
# 内部辅助
# ============================================================

## 从 groundY 读取地面高度 (mirror state.js 的 session.GROUND_Y)。
func _ground_y() -> float:
	if _state:
		var v = _state.session.get("GROUND_Y")
		if v != null:
			return float(v)
	return Config.GROUND_Y_DEFAULT

## 从 store 读取 mapMeshes (mirror state.js 的 store.mapMeshes)。
func _store_map_meshes() -> Array:
	if _state == null:
		return []
	return _state.store.get("mapMeshes", [])

## 从 store 读取 obstacles (mirror state.js 的 store.obstacles)。
func _store_obstacles() -> Array:
	if _state == null:
		return []
	return _state.store.get("obstacles", [])

## 从 store 读取 obstacleMeshes (mirror state.js 的 store.obstacleMeshes)。
func _store_obstacle_meshes() -> Array:
	if _state == null:
		return []
	return _state.store.get("obstacleMeshes", [])

## 从 store 读取 beds (mirror state.js 的 store.beds)。
func _store_beds() -> Dictionary:
	if _state == null:
		return {}
	return _state.store.get("beds", {})

## 清空已构建的地图网格 (mirror world.js 的 buildMapFromServer 中的清理逻辑)。
func _clear_map_meshes() -> void:
	var meshes := _store_map_meshes()
	for m in meshes:
		if m is Node:
			(m as Node).get_parent().remove_child(m)
			(m as Node).queue_free()
	meshes.clear()

	_store_obstacles().clear()
	_store_obstacle_meshes().clear()

## 颜色从十六进制整数转 Color (mirror colors.js 的 parseColor)。
## 兼容 "RRGGBB" (0xRRGGBB) 和 "AARRGGBB" (0xAARRGGBB) 两种格式。
func _color_from_hex(hex: int) -> Color:
	# 取 hex 的纯 RGB 部分 (去掉可能的 alpha 段) — 与 colors.js 的 getRGB 等价。
	var v := hex & 0xFFFFFF
	var r := float((v >> 16) & 0xFF) / 255.0
	var g := float((v >> 8) & 0xFF) / 255.0
	var b := float(v & 0xFF) / 255.0
	return Color(r, g, b, 1.0)

## 日志 (mirror world.js 的 log, 通过 ui_manager)。
func _log(text: String) -> void:
	# world.js 用 log(), Godot 无全局 log, 通过 ui_manager 转发到控制台。
	if _ui and _ui.has_method("log"):
		_ui.call("log", text)
	else:
		print("[world] ", text)