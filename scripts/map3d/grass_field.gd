extends Node3D
# grass_field.gd — 跟随相机的 3D 草地 (双层 MultiMesh 分块草丛 + 风吹着色器)
#
# 设计:
#   - 双层 LOD 正交网格 (每层世界对齐分块, 各自围绕相机网格铺设):
#       近层 5m 分块, 11.6 丛/m², 8 叶/丛, 12→14.8m 淡出 (近景浓密);
#       远层 10m 分块, 3.0 丛/m², 6 叶/丛, 13.5→27m 淡出 (远景体积感)。
#   - 分块按世界格坐标缓存: 相机跨格时只重排离开/进入边缘的分块 (边缘距离 >=
#     GRID_RADIUS × tile_size, 位于该层淡出半径之外), 已存在分块保持不动, 无可见跳变。
#   - 每块按整数格坐标确定性播种, 草叶分布固定于世界, 走远再回来不会变样。
#   - 草丛网格程序化生成 (弯曲 3D 草叶), 颜色/风摆/干枯斑块由着色器基于实例随机数 +
#     世界坐标驱动; 移动端/Web 自动降档 (近层 5m×5、4 叶, 远层 0.8 丛/m²、4 叶)。

const GRASS_BLADE_SHADER := preload("res://scripts/map3d/shaders/grass_blade.gdshader")

# ---- 分块层配置 ----
# fade_end 必须 < grid_radius * tile_size, 保证分块在不可见区重排。
const LAYER_CONFIGS_DESKTOP := [
	{
		"label": "Near",
		"tile_size": 5.0,
		"grid_radius": 3,
		"clumps_per_tile": 290,   # 11.6 丛/m² × 25m² (≈93 叶/m²)
		"blades": 8,
		"fade_start": 12.0,
		"fade_end": 14.8,
	},
	{
		"label": "Far",
		"tile_size": 10.0,
		"grid_radius": 3,
		"clumps_per_tile": 300,   # 3.0 丛/m² × 100m² (≈18 叶/m²)
		"blades": 6,
		"fade_start": 13.5,
		"fade_end": 27.0,
	},
]
const LAYER_CONFIGS_LOW_POWER := [
	{
		"label": "Near",
		"tile_size": 5.0,
		"grid_radius": 2,
		"clumps_per_tile": 120,   # 4.8 丛/m² × 25m²
		"blades": 4,
		"fade_start": 7.0,
		"fade_end": 9.5,
	},
	{
		"label": "Far",
		"tile_size": 10.0,
		"grid_radius": 3,
		"clumps_per_tile": 80,    # 0.8 丛/m² × 100m²
		"blades": 4,
		"fade_start": 10.0,
		"fade_end": 27.0,
	},
]

# ---- 单叶几何 ----
const BLADE_HEIGHT := 0.30                  # 草叶基准高度 (实例纵向缩放前)
const BLADE_WIDTH := 0.030                  # 叶片基部宽度
const BLADE_BEND := 0.13                    # 叶片自然弯曲外倾量
const CLUMP_RADIUS := 0.16                  # 草丛根部散布半径
const BLADE_RING_S := [0.0, 0.40, 0.75]     # 叶片四边环高度比例 (尖端 s=1 单顶点)
const BLADE_VERTS_PER_BLADE := 7            # 3 环 × 2 顶点 + 尖端 1 顶点
const BLADE_TRIS_PER_BLADE := 5             # 2 四边形 (4 三角) + 尖端 1 三角
const TILE_REBUILDS_PER_FRAME := 2          # 跨格时每帧重建的边缘分块数 (分摊 CPU 卡顿)

# ---- 状态 ----
var _layers: Array = []     # [{ config, root, mesh, material, tiles, pending, built, last_cell }]
var _camera: Camera3D

func _ready() -> void:
	var low_power: bool = OS.has_feature("mobile") or OS.has_feature("web")
	var configs: Array = LAYER_CONFIGS_LOW_POWER if low_power else LAYER_CONFIGS_DESKTOP
	for cfg in configs:
		_build_layer(cfg)

func _build_layer(cfg: Dictionary) -> void:
	var root := Node3D.new()
	root.name = str(cfg.get("label", "Grass"))
	add_child(root)

	var mesh := _make_clump_mesh(int(cfg["blades"]))
	var mat := ShaderMaterial.new()
	mat.shader = GRASS_BLADE_SHADER
	mat.set_shader_parameter("u_fade_start", float(cfg["fade_start"]))
	mat.set_shader_parameter("u_fade_end", float(cfg["fade_end"]))

	_layers.append({
		"config": cfg,
		"root": root,
		"mesh": mesh,
		"material": mat,
		"tiles": [],
		"pending": [],
		"built": false,
		"last_cell": Vector2i(999999, 999999),
	})

func _process(_delta: float) -> void:
	if _camera == null or not is_instance_valid(_camera):
		_camera = get_viewport().get_camera_3d()
		if _camera == null:
			return

	var cam_pos := _camera.global_position
	for layer in _layers:
		(layer["material"] as ShaderMaterial).set_shader_parameter("u_camera_xz", Vector2(cam_pos.x, cam_pos.z))
		_update_layer_tiles(layer, cam_pos)
		_process_pending(layer)

func _process_pending(layer: Dictionary) -> void:
	var pending: Array = layer["pending"]
	for _i in range(mini(TILE_REBUILDS_PER_FRAME, pending.size())):
		var item: Dictionary = pending.pop_front()
		_fill_tile(layer, item["slot"], item["cell"])

func _flush_pending(layer: Dictionary) -> void:
	var pending: Array = layer["pending"]
	while not pending.is_empty():
		var item: Dictionary = pending.pop_front()
		_fill_tile(layer, item["slot"], item["cell"])

# ---- 分块管理 (按世界格缓存, 只重排边缘分块) ----

func _update_layer_tiles(layer: Dictionary, cam_pos: Vector3) -> void:
	var cfg: Dictionary = layer["config"]
	var tile_size: float = float(cfg["tile_size"])
	var radius: int = int(cfg["grid_radius"])
	var prev_cell: Vector2i = layer["last_cell"]
	var cell := Vector2i(floori(cam_pos.x / tile_size), floori(cam_pos.z / tile_size))

	if layer["built"] and cell == layer["last_cell"]:
		return
	if not layer["built"]:
		layer["built"] = true
		layer["last_cell"] = cell
		_create_layer_slots(layer, cell)
		return

	layer["last_cell"] = cell
	var jumped := absi(cell.x - prev_cell.x) > 1 or absi(cell.y - prev_cell.y) > 1
	if not (layer["pending"] as Array).is_empty():
		_flush_pending(layer)

	# 新的期望世界格集合
	var desired := {}
	for oz in range(-radius, radius + 1):
		for ox in range(-radius, radius + 1):
			desired[cell + Vector2i(ox, oz)] = true

	# 保留仍在集合内的分块; 离开边缘的槽位回收给新进入的边缘格
	var tiles: Array = layer["tiles"]
	var present := {}
	var freed: Array = []
	for slot in tiles:
		if desired.has(slot["cell"]):
			present[slot["cell"]] = true
		else:
			freed.append(slot)

	var missing: Array = []
	for c in desired:
		if not present.has(c):
			missing.append(c)
	if missing.is_empty():
		return

	# 稳定排序便于调试 (内容由格坐标播种, 顺序不影响画面)
	missing.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.y < b.y or (a.y == b.y and a.x < b.x))

	for i in missing.size():
		if i >= freed.size():
			_append_tile_slot(layer, missing[i])
			continue
		if jumped:
			_fill_tile(layer, freed[i], missing[i])
		else:
			# 常规跨格: 失配分块都在淡出区之外, 分帧重建摊平 CPU 开销
			(layer["pending"] as Array).append({"slot": freed[i], "cell": missing[i]})

func _create_layer_slots(layer: Dictionary, cam_cell: Vector2i) -> void:
	var root: Node3D = layer["root"]
	for slot in layer["tiles"]:
		var old_node: Node = slot.get("node")
		if old_node and is_instance_valid(old_node):
			old_node.queue_free()
	layer["tiles"] = []
	layer["pending"] = []

	var radius: int = int(layer["config"]["grid_radius"])
	for oz in range(-radius, radius + 1):
		for ox in range(-radius, radius + 1):
			_append_tile_slot(layer, cam_cell + Vector2i(ox, oz))

func _append_tile_slot(layer: Dictionary, cell: Vector2i) -> void:
	var cfg: Dictionary = layer["config"]
	var root: Node3D = layer["root"]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = layer["mesh"]
	mm.instance_count = int(cfg["clumps_per_tile"])

	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = layer["material"]
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(node)

	var slot := {
		"node": node,
		"mm": mm,
		"cell": Vector2i(999999, 999999),
	}
	layer["tiles"].append(slot)
	_fill_tile(layer, slot, cell)

func _fill_tile(layer: Dictionary, slot: Dictionary, cell: Vector2i) -> void:
	var cfg: Dictionary = layer["config"]
	var tile_size: float = float(cfg["tile_size"])
	var node: MultiMeshInstance3D = slot["node"]
	var mm: MultiMesh = slot["mm"]
	node.position = Vector3(float(cell.x) * tile_size, 0.0, float(cell.y) * tile_size)

	var rng := RandomNumberGenerator.new()
	rng.seed = _cell_seed(cell, str(cfg.get("label", "")))
	for i in mm.instance_count:
		var px := rng.randf_range(0.0, tile_size)
		var pz := rng.randf_range(0.0, tile_size)
		var yaw := rng.randf_range(0.0, TAU)
		var height_scale := rng.randf_range(0.72, 1.24)
		var width_scale := rng.randf_range(0.85, 1.35)
		var phase := rng.randf()
		var stiff := rng.randf()
		var tint := rng.randf()
		var dry_bias := rng.randf()

		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(width_scale, height_scale, width_scale))
		mm.set_instance_transform(i, Transform3D(basis, Vector3(px, 0.0, pz)))
		mm.set_instance_custom_data(i, Color(phase, stiff, tint, dry_bias))

	slot["cell"] = cell

func _cell_seed(cell: Vector2i, label: String) -> int:
	var salt := 17 if label == "Near" else 53
	var h: int = ((cell.x * 73856093) ^ (cell.y * 19349663) ^ (salt * 83492791)) & 0x7FFFFFFF
	return h if h != 0 else 1

# ---- 程序化草丛网格 ----

## 生成一丛草: blade_count 片弯曲 3D 草叶 (每片 7 顶点 / 5 三角) 合并为单个 ArrayMesh。
## 顶点 UV.y = 沿叶高度 (0 根 → 1 尖), 供着色器做渐变色/风摆权重;
## 顶点 COLOR = 单叶随机色调 (亮度/冷暖微差), 由着色器读取 v_blade_tint。
func _make_clump_mesh(blade_count: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var rng := RandomNumberGenerator.new()
	rng.seed = 0x5EED1234
	var indices: PackedInt32Array = PackedInt32Array()

	for b in blade_count:
		var base_idx := b * BLADE_VERTS_PER_BLADE

		# 根部在圆盘内均匀散布
		var ang := rng.randf_range(0.0, TAU)
		var rad := sqrt(rng.randf()) * CLUMP_RADIUS
		var base := Vector3(cos(ang) * rad, 0.0, sin(ang) * rad)

		# 叶片朝向 (弯曲方向) 与高度/宽度/弯曲度随机
		var yaw := rng.randf_range(0.0, TAU)
		var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
		var side := Vector3(cos(yaw), 0.0, -sin(yaw))
		var height := BLADE_HEIGHT * rng.randf_range(0.66, 1.30)
		var width := BLADE_WIDTH * rng.randf_range(0.80, 1.24)
		var bend := BLADE_BEND * rng.randf_range(0.55, 1.50) * (height / BLADE_HEIGHT)
		var curl := rng.randf_range(-0.055, 0.055)

		# 单叶随机色调: 亮度微差 + 冷暖倾向 (COLOR)
		var shade := rng.randf_range(0.80, 1.0)
		var blade_color := Color(
				shade * rng.randf_range(0.86, 1.0),
				shade * rng.randf_range(0.92, 1.04),
				shade * rng.randf_range(0.80, 1.02), 1.0)

		# 3 个双顶点环
		for s in BLADE_RING_S:
			var center := _blade_center(base, fwd, side, height, bend, curl, s)
			var tangent := _blade_tangent(fwd, side, height, bend, curl, s).normalized()
			var normal := side.cross(tangent).normalized()
			var half_w := width * 0.5 * (1.0 - pow(s, 2.4))

			st.set_color(blade_color)
			st.set_normal(normal)
			st.set_uv(Vector2(0.0, s))
			st.add_vertex(center - side * half_w)

			st.set_color(blade_color)
			st.set_normal(normal)
			st.set_uv(Vector2(1.0, s))
			st.add_vertex(center + side * half_w)

		# 尖端单顶点
		var tip_center := _blade_center(base, fwd, side, height, bend, curl, 1.0)
		var tip_tangent := _blade_tangent(fwd, side, height, bend, curl, 1.0).normalized()
		var tip_normal := side.cross(tip_tangent).normalized()
		st.set_color(blade_color)
		st.set_normal(tip_normal)
		st.set_uv(Vector2(0.5, 1.0))
		st.add_vertex(tip_center)

		# 索引: 环0-环1, 环1-环2 各 2 三角; 环2-尖端 1 三角
		for ring in 2:
			var v0 := base_idx + ring * 2
			var v1 := v0 + 1
			var v2 := v0 + 2
			var v3 := v0 + 3
			indices.append(v0); indices.append(v1); indices.append(v3)
			indices.append(v0); indices.append(v3); indices.append(v2)
		var tip_idx := base_idx + 6
		indices.append(base_idx + 4); indices.append(base_idx + 5); indices.append(tip_idx)

	for idx in indices:
		st.add_index(idx)
	return st.commit()

## 叶片中心线: 向 fwd 二次弯曲, 并略微侧弯/压低高度。
func _blade_center(base: Vector3, fwd: Vector3, side: Vector3, height: float, bend: float, curl: float, s: float) -> Vector3:
	var horizontal := bend * pow(s, 1.75) + height * 0.045 * s
	var up := height * s * (1.0 - 0.14 * s)
	return base + fwd * horizontal + side * (curl * s * s) + Vector3.UP * up

## 叶片中心线切线 (用于近似法线)。
func _blade_tangent(fwd: Vector3, side: Vector3, height: float, bend: float, curl: float, s: float) -> Vector3:
	var dh := bend * 1.75 * pow(maxf(s, 0.0001), 0.75) + height * 0.045
	var du := height * (1.0 - 0.28 * s)
	return fwd * dh + side * (curl * 2.0 * s) + Vector3.UP * du

# ---- 公共查询 ----

## 当前草丛实例总数 (各层合计), 供调试/性能面板使用。
func get_clump_count() -> int:
	var total := 0
	for layer in _layers:
		var cfg: Dictionary = layer["config"]
		total += (layer["tiles"] as Array).size() * int(cfg["clumps_per_tile"])
	return total

## 当前草叶三角形总数估计 (供调试/性能面板使用)。
func get_triangle_count() -> int:
	var total := 0
	for layer in _layers:
		var cfg: Dictionary = layer["config"]
		total += (layer["tiles"] as Array).size() * int(cfg["clumps_per_tile"]) * int(cfg["blades"]) * BLADE_TRIS_PER_BLADE
	return total
