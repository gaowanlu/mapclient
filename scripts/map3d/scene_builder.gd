extends Node
# scene_builder.gd — 静态 3D 场景: 灯光/地面/网格/相机/视角模型(枪)/提灯

const Config = preload("res://scripts/map3d/config.gd")

# ---- 颜色常量 ----
const COLOR_BACKGROUND := Color(0x0a / 255.0, 0x13 / 255.0, 0x22 / 255.0)  # 0x0a1322
const COLOR_FOG := Color(0x0a / 255.0, 0x13 / 255.0, 0x22 / 255.0)          # 0x0a1322
const COLOR_SKY := Color(0x88 / 255.0, 0xaa / 255.0, 0xff / 255.0)          # 0x88aaff (环境光·天空色)
const COLOR_GROUND_AMBIENT := Color(0x22 / 255.0, 0x33 / 255.0, 0x44 / 255.0)  # 0x223344 (环境光·地面色)
const COLOR_SUN := Color(0xff / 255.0, 0xee / 255.0, 0xcc / 255.0)          # 0xffeecc (暖色主光)
const COLOR_MOON := Color(0x5f / 255.0, 0x7f / 255.0, 0xb8 / 255.0)        # 0x5f7fb8 (冷色补光)
const COLOR_TORCH := Color(0xff / 255.0, 0xc9 / 255.0, 0x8a / 255.0)        # 0xffc98a (提灯)
const COLOR_GRID_MAIN := Color(0x1a / 255.0, 0x3a / 255.0, 0x5c / 255.0)   # 0x1a3a5c (网格主线)
const COLOR_GRID_SUB := Color(0x0f / 255.0, 0x24 / 255.0, 0x3f / 255.0)    # 0x0f243f (网格辅线)
const COLOR_GROUND_BASE := Color(0x0e / 255.0, 0x1a / 255.0, 0x2e / 255.0) # #0e1a2e (地面底色)
const COLOR_GROUND_LINE := Color(0x1a / 255.0, 0x2f / 255.0, 0x4e / 255.0) # #1a2f4e (地面网格线)

# ---- 光照强度 (Godot 光照单位为物理单位, 数值需视觉调参) ----
const LIGHT_HEMI_ENERGY := 0.7 * PI
const LIGHT_SUN_ENERGY := 1.0 * PI
const LIGHT_MOON_ENERGY := 0.35 * PI
const LIGHT_AMBIENT_ENERGY := 0.25 * PI
const LIGHT_TORCH_ENERGY := 17.5  # 提灯 (暖色点光源)

# ---- 相机参数 ----
const CAMERA_FOV := 78.0
const CAMERA_NEAR := 0.1
const CAMERA_FAR := 2000.0

# ---- 地面/网格参数 ----
const GROUND_SIZE := 2000.0        # PlaneMesh 2000×2000
const GROUND_TEXTURE_SIZE := 512  # 程序化纹理 512×512
const GROUND_TEXTURE_GRID := 64  # 网格线间距 (512/64 = 8 像素/格)
const GROUND_TEXTURE_REPEAT := 40  # repeat 40×40
const GRID_HELPER_SIZE := 400.0
const GRID_HELPER_DIVISIONS := 80

# ---- 视角模型 (枪) 参数 ----
const VIEWMODEL_OFFSET := Vector3(0.18, -0.18, 0)  # 枪在屏幕右下的位置
const MUZZLE_OFFSET := Vector3(0, 0.02, -0.9)      # 枪口位置 (特效起点)

# ---- 提灯参数 ----
const TORCH_RANGE := 30.0  # 提灯照射距离

# ---- 阴影参数 ----
# Godot 阴影贴图尺寸是项目设置 (rendering/lights_and_shadows/...),
#   非 per-light; shadow camera 范围用 directional_shadow_max_distance 近似。
const SHADOW_MAP_SIZE := 2048
const SHADOW_CAMERA_EXTENT := 120.0
const SHADOW_CAMERA_NEAR := 1.0
const SHADOW_CAMERA_FAR := 400.0

# ---- 节点引用 ----
var _world_env: WorldEnvironment
var _sun: DirectionalLight3D
var _moon: DirectionalLight3D
var _hemisphere: OmniLight3D
var _ambient: DirectionalLight3D
var _torch: OmniLight3D
var _ground: MeshInstance3D
var _grid: MeshInstance3D
var _camera: Camera3D
var _view_model: Node3D
var _muzzle: Node3D

# ---- 内部状态 ----
var _ground_material: StandardMaterial3D
var _grid_material: StandardMaterial3D
var _state: Node  # 共享状态引用 (由 orchestrator 注入)

# ---- 初始化 ----
## 注入共享状态节点 (用于读取 GROUND_Y 等配置)
func init(state: Node) -> void:
	_state = state

func _ready() -> void:
	_build_environment()
	_build_lights()
	_build_ground()
	_build_grid()
	_build_camera_rig()
	_build_view_model()
	_build_torch()

# ---- 环境: 背景色 / 雾效 / ACES tone mapping ----
func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BGMode.BG_COLOR
	env.background_color = COLOR_BACKGROUND

	# 雾效: 线性深度雾 (80 → 400)
	env.fog_enabled = true
	env.fog_mode = Environment.FogMode.FOG_MODE_DEPTH
	env.fog_light_color = COLOR_FOG
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.5
	env.fog_depth_begin = 80.0
	env.fog_depth_end = 400.0
	env.fog_depth_curve = 1.0

	# ACES tone mapping, exposure 1.15
	env.tonemap_mode = Environment.ToneMapper.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.15
	env.tonemap_white = 1.0

	_world_env = WorldEnvironment.new()
	_world_env.name = "WorldEnvironment"
	_world_env.environment = env
	add_child(_world_env)

# ---- 灯光 ----
func _build_lights() -> void:
	# --- Sun (暖色主光, 投影) ---
	_sun = DirectionalLight3D.new()
	_sun.name = "Sun"
	_sun.light_color = COLOR_SUN
	_sun.light_energy = LIGHT_SUN_ENERGY
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.ShadowMode.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_max_distance = SHADOW_CAMERA_FAR
	_sun.position = Vector3(60, Config.GROUND_Y_DEFAULT + 120, 40)
	_sun.rotation_degrees = Vector3(-45, 60, 0)
	add_child(_sun)

	# --- Moon (冷色补光, 不投影) ---
	_moon = DirectionalLight3D.new()
	_moon.name = "Moon"
	_moon.light_color = COLOR_MOON
	_moon.light_energy = LIGHT_MOON_ENERGY
	_moon.shadow_enabled = false
	_moon.position = Vector3(-80, Config.GROUND_Y_DEFAULT + 160, -60)
	_moon.rotation_degrees = Vector3(-30, -120, 0)
	add_child(_moon)

	# --- Hemisphere (环境光: sky/ground) ---
	_hemisphere = OmniLight3D.new()
	_hemisphere.name = "Hemisphere"
	_hemisphere.light_color = COLOR_SKY
	_hemisphere.light_energy = LIGHT_HEMI_ENERGY
	_hemisphere.omni_range = GROUND_SIZE  # 覆盖整个场景
	_hemisphere.shadow_enabled = false
	_hemisphere.position = Vector3(0, Config.GROUND_Y_DEFAULT + 50, 0)
	add_child(_hemisphere)

	# --- Ambient (环境光: flat) ---
	_ambient = DirectionalLight3D.new()
	_ambient.name = "Ambient"
	_ambient.light_color = Color(1, 1, 1)  # 0xffffff
	_ambient.light_energy = LIGHT_AMBIENT_ENERGY
	_ambient.shadow_enabled = false
	_ambient.position = Vector3(0, Config.GROUND_Y_DEFAULT + 10, 0)
	_ambient.rotation_degrees = Vector3(180, 0, 0)  # 从上方照射
	add_child(_ambient)

# ---- 地面 ----
func _build_ground() -> void:
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(GROUND_SIZE, GROUND_SIZE)
	mesh.subdivide_depth = 1
	mesh.subdivide_width = 1

	_ground_material = StandardMaterial3D.new()
	_ground_material.albedo_texture = _make_ground_texture()
	_ground_material.roughness = 0.95
	_ground_material.metallic = 0.0
	_ground_material.uv1_scale = Vector3(GROUND_TEXTURE_REPEAT, GROUND_TEXTURE_REPEAT, 1)

	_ground = MeshInstance3D.new()
	_ground.name = "Ground"
	_ground.mesh = mesh
	_ground.material_override = _ground_material
	_ground.position = Vector3(0, Config.GROUND_Y_DEFAULT, 0)
	add_child(_ground)

# ---- 程序化地面纹理 ----
func _make_ground_texture() -> ImageTexture:
	var size := GROUND_TEXTURE_SIZE
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	image.fill(COLOR_GROUND_BASE)

	# 网格线
	var line_color := COLOR_GROUND_LINE
	var step := GROUND_TEXTURE_GRID
	for i in range(0, size, step):
		# 横线
		for x in range(size):
			image.set_pixel(x, i, line_color)
		# 竖线
		for y in range(size):
			image.set_pixel(i, y, line_color)

	var tex := ImageTexture.create_from_image(image)
	return tex

# ---- 网格辅助线 ----
func _build_grid() -> void:
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(GRID_HELPER_SIZE, GRID_HELPER_SIZE)
	mesh.subdivide_depth = GRID_HELPER_DIVISIONS
	mesh.subdivide_width = GRID_HELPER_DIVISIONS

	_grid_material = StandardMaterial3D.new()
	_grid_material.albedo_color = COLOR_GRID_MAIN
	_grid_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_grid_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_grid_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_grid_material.vertex_color_use_as_albedo = true

	_grid = MeshInstance3D.new()
	_grid.name = "GridHelper"
	_grid.mesh = mesh
	_grid.material_override = _grid_material
	_grid.position = Vector3(0, Config.GROUND_Y_DEFAULT + 0.01, 0)  # 略高于地面, 避免 z-fighting
	add_child(_grid)

# ---- 相机 rig ----
func _build_camera_rig() -> void:
	var rig := Node3D.new()
	rig.name = "CameraRig"
	rig.position = Vector3(0, Config.GROUND_Y_DEFAULT + Config.EYE_HEIGHT, 0)
	add_child(rig)

	_camera = Camera3D.new()
	_camera.name = "Camera"
	_camera.fov = CAMERA_FOV
	_camera.near = CAMERA_NEAR
	_camera.far = CAMERA_FAR
	_camera.current = true
	_camera.position = Vector3(0, 0, 0)
	rig.add_child(_camera)

	# 相机位于 (0, GROUND_Y+EYE_HEIGHT, 0), lookAt 目标在同一垂直线上, look_at() 会失败, 故直接设置初始旋转 (朝向 -Z)。
	_camera.rotation = Vector3(0, 0, 0)  # 初始朝向 -Z (地图中心方向)

# ---- 视角模型 (枪) ----
func _build_view_model() -> void:
	_view_model = Node3D.new()
	_view_model.name = "ViewModel"
	_view_model.position = VIEWMODEL_OFFSET
	_camera.add_child(_view_model)

	# --- 材质 ---
	var gun_mat := StandardMaterial3D.new()
	gun_mat.albedo_color = Color(0x22 / 255.0, 0x28 / 255.0, 0x31 / 255.0)
	gun_mat.roughness = 0.5
	gun_mat.metallic = 0.7

	var gun_mat2 := StandardMaterial3D.new()
	gun_mat2.albedo_color = Color(0x11 / 255.0, 0x15 / 255.0, 0x1c / 255.0)
	gun_mat2.roughness = 0.6
	gun_mat2.metallic = 0.6

	var gun_mat3 := StandardMaterial3D.new()
	gun_mat3.albedo_color = Color(0x3a / 255.0, 0x3f / 255.0, 0x4a / 255.0)
	gun_mat3.roughness = 0.4
	gun_mat3.metallic = 0.8

	# --- body ---
	var body := MeshInstance3D.new()
	body.name = "Body"
	var body_mesh := BoxMesh.new()
	body_mesh.size = Vector3(0.12, 0.14, 0.5)
	body.mesh = body_mesh
	body.material_override = gun_mat
	body.position = Vector3(0, -0.05, -0.35)
	_view_model.add_child(body)

	# --- barrel ---
	var barrel := MeshInstance3D.new()
	barrel.name = "Barrel"
	var barrel_mesh := CylinderMesh.new()
	barrel_mesh.top_radius = 0.025
	barrel_mesh.bottom_radius = 0.025
	barrel_mesh.height = 0.45
	barrel_mesh.radial_segments = 12
	barrel.mesh = barrel_mesh
	barrel.material_override = gun_mat2
	barrel.rotation_degrees = Vector3(90, 0, 0)
	barrel.position = Vector3(0, 0.02, -0.65)
	_view_model.add_child(barrel)

	# --- grip ---
	var grip := MeshInstance3D.new()
	grip.name = "Grip"
	var grip_mesh := BoxMesh.new()
	grip_mesh.size = Vector3(0.09, 0.18, 0.12)
	grip.mesh = grip_mesh
	grip.material_override = gun_mat
	grip.position = Vector3(0, -0.16, -0.18)
	grip.rotation_degrees = Vector3(0.3 * 180.0 / PI, 0, 0)
	_view_model.add_child(grip)

	# --- mag ---
	var mag := MeshInstance3D.new()
	mag.name = "Mag"
	var mag_mesh := BoxMesh.new()
	mag_mesh.size = Vector3(0.07, 0.16, 0.1)
	mag.mesh = mag_mesh
	mag.material_override = gun_mat3
	mag.position = Vector3(0, -0.14, -0.32)
	_view_model.add_child(mag)

	# --- sight ---
	var sight := MeshInstance3D.new()
	sight.name = "Sight"
	var sight_mesh := BoxMesh.new()
	sight_mesh.size = Vector3(0.04, 0.05, 0.08)
	sight.mesh = sight_mesh
	sight.material_override = gun_mat2
	sight.position = Vector3(0, 0.08, -0.35)
	_view_model.add_child(sight)

	# --- Muzzle (枪口节点, 特效起点) ---
	_muzzle = Node3D.new()
	_muzzle.name = "Muzzle"
	_muzzle.position = MUZZLE_OFFSET
	_view_model.add_child(_muzzle)

# ---- 提灯 ----
func _build_torch() -> void:
	# 跟随视角的暖色"提灯": 夜间照亮近处墙体/建筑, 增强空间层次 (进入地图后生效)
	_torch = OmniLight3D.new()
	_torch.name = "Torch"
	_torch.light_color = COLOR_TORCH
	_torch.light_energy = LIGHT_TORCH_ENERGY
	_torch.omni_range = TORCH_RANGE
	_torch.shadow_enabled = false
	_torch.visible = false  # 默认隐藏 (进入地图后生效)
	_torch.position = Vector3(0, 0, 0)  # 跟随相机 (在 _process 中更新位置)
	add_child(_torch)

# ---- 每帧更新 ----
func _process(_delta: float) -> void:
	if _camera:
		var vp := _camera.get_viewport()
		if vp:
			var vp_size := vp.get_visible_rect().size
			if vp_size.x > 0 and vp_size.y > 0:
				var new_aspect := vp_size.x / vp_size.y
				# Godot 的 Camera3D aspect 由 viewport 自动处理, 无需手动更新 (留作扩展点)。
				pass

	# 提灯跟随相机
	if _torch and _torch.visible:
		_torch.global_position = _camera.global_position

# ---- 公共 API ----

## 获取相机节点
func get_camera() -> Camera3D:
	return _camera

## 获取枪口位置 (特效起点)
func get_muzzle() -> Node3D:
	return _muzzle

## 获取视角模型节点
func get_view_model() -> Node3D:
	return _view_model

## 获取地面节点 (world_builder 更新 GROUND_Y 时用)
func get_ground() -> MeshInstance3D:
	return _ground

## 获取网格辅助线节点 (world_builder 更新 GROUND_Y 时用)
func get_grid() -> MeshInstance3D:
	return _grid

## 获取主光源节点 (world_builder 更新 GROUND_Y 时用)
func get_sun() -> DirectionalLight3D:
	return _sun

## 设置提灯可见性 (进入地图后生效)
func set_torch_visible(visible_flag: bool) -> void:
	if _torch:
		_torch.visible = visible_flag

## 获取当前时间 (毫秒)
func get_time_millis() -> int:
	return Time.get_ticks_msec()

## 动态创建场景类型 (用于 world_builder 的地图实体)
func create_mesh_instance(mesh: Mesh, material: Material) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	inst.material_override = material
	return inst

## 动态创建平面网格 (用于代码实体补充)
func create_plane_mesh(size_x: float, size_z: float) -> PlaneMesh:
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(size_x, size_z)
	return mesh
