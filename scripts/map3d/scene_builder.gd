extends Node
# scene_builder.gd — 静态 3D 场景: 灯光/地面/网格/相机/视角模型(枪)/提灯

const Config = preload("res://scripts/map3d/config.gd")

# ---- 颜色常量 ----
# 背景/雾效 (用于环境光)
const COLOR_BACKGROUND := Color(0.55, 0.72, 0.92)  # 0x8cb8eb (白天天空: 浅蓝白)
const COLOR_FOG := Color(0.65, 0.75, 0.85)          # 0xa6c0d9 (雾效: 淡蓝灰)
# 天空渐变 (用于程序化天空材质)
const COLOR_SKY_TOP := Color(0.12, 0.32, 0.72)          # 天顶: 深蓝
const COLOR_SKY_HORIZON := Color(0.55, 0.72, 0.92)       # 地平线: 浅蓝白
const COLOR_SKY_GROUND := Color(0.35, 0.42, 0.35)         # 地面反射: 灰绿
const COLOR_SKY := Color(0x88 / 255.0, 0xaa / 255.0, 0xff / 255.0)  # 0x88aaff (环境光·天空色, 兼容旧代码)
const COLOR_GROUND_AMBIENT := Color(0x22 / 255.0, 0x33 / 255.0, 0x44 / 255.0)  # 0x223344 (环境光·地面色, 兼容旧代码)
# 光照颜色
const COLOR_SUN := Color(0xff / 255.0, 0xf5 / 255.0, 0xe8 / 255.0)  # 0xfff5e8 (白天阳光: 微暖白)
const COLOR_MOON := Color(0x5f / 255.0, 0x7f / 255.0, 0xb8 / 255.0)  # 0x5f7fb8 (冷色补光, 兼容旧代码)
const COLOR_TORCH := Color(0xff / 255.0, 0xc9 / 255.0, 0x8a / 255.0)  # 0xffc98a (提灯)
const COLOR_GRID_MAIN := Color(0x1a / 255.0, 0x3a / 255.0, 0x5c / 255.0)   # 0x1a3a5c (网格主线)
const COLOR_GRID_SUB := Color(0x0f / 255.0, 0x24 / 255.0, 0x3f / 255.0)    # 0x0f243f (网格辅线)
const COLOR_GROUND_BASE := Color(0x0e / 255.0, 0x1a / 255.0, 0x2e / 255.0) # #0e1a2e (地面底色)
const COLOR_GROUND_LINE := Color(0x1a / 255.0, 0x2f / 255.0, 0x4e / 255.0) # #1a2f4e (地面网格线)

# ---- 光照强度 (白天场景) ----
const LIGHT_HEMI_ENERGY := 0.5 * PI   # 半球光: 蓝灰 (天空光)
const LIGHT_SUN_ENERGY := 1.3 * PI   # 太阳: 明亮的白天阳光
const LIGHT_MOON_ENERGY := 0.05 * PI # 月亮: 大幅减弱 (白天不该有月亮光)
const LIGHT_AMBIENT_ENERGY := 0.3 * PI # 环境光: 蓝灰 (天空光)
const LIGHT_TORCH_ENERGY := 17.5    # 提灯 (暖色点光源, 保留用于暗处)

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

# ---- 视角模型手臂参数 (第一人称持枪手臂) ----
const ARM_UPPER_LEN := 0.30   # 上臂长
const ARM_FORE_LEN := 0.27   # 前臂长
const ARM_HAND_LEN := 0.10   # 手长
const ARM_RADIUS := 0.052    # 手臂半径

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

# ---- 环境: 程序化天空 / 雾效 / ACES tone mapping ----
var _sky_material: ProceduralSkyMaterial
var _sky_dome: MeshInstance3D

func _build_environment() -> void:
	var env := Environment.new()

	# 天空材质: 白天渐变 (天顶深蓝 → 地平线浅蓝白)
	_sky_material = ProceduralSkyMaterial.new()
	_sky_material.sky_top_color = COLOR_SKY_TOP
	_sky_material.sky_horizon_color = COLOR_SKY_HORIZON
	_sky_material.ground_bottom_color = COLOR_SKY_GROUND
	_sky_material.ground_horizon_color = COLOR_SKY_HORIZON
	_sky_material.sky_curve = 0.15
	_sky_material.ground_curve = 0.15
	_sky_material.sky_energy_multiplier = 1.2
	_sky_material.ground_energy_multiplier = 1.2
	_sky_material.sun_angle_max = 30.0
	_sky_material.sun_curve = 0.15
	_sky_material.use_debanding = true

	# 天空穹顶: 大球体, 跟随相机
	var sky_mesh := SphereMesh.new()
	sky_mesh.radius = 1000.0
	sky_mesh.height = 2000.0
	sky_mesh.radial_segments = 64
	sky_mesh.rings = 32

	_sky_dome = MeshInstance3D.new()
	_sky_dome.name = "SkyDome"
	_sky_dome.mesh = sky_mesh
	_sky_dome.material_override = _sky_material
	_sky_dome.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_sky_dome)

	# 环境光: 从天空采样 (白天: 蓝色环境光)
	# ambient_light_source: 0=DISABLED, 1=ENABLED, 2=BG, 3=SCENE
	env.ambient_light_source = 2  # 2 = BG (从背景/天空采样)
	env.ambient_light_color = COLOR_SKY_HORIZON
	env.ambient_light_energy = 1.0
	env.ambient_light_sky_contribution = 0.7

	# 反射光: 2 = BG (从背景/天空采样)
	env.reflected_light_source = 2

	# 雾效: 大气散射 (淡蓝灰, 远山朦胧感)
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
	# rig 不带任何偏移, 相机位置完全由 player_controller._update_camera() 设置为世界坐标
	rig.position = Vector3.ZERO
	add_child(rig)

	_camera = Camera3D.new()
	_camera.name = "Camera"
	_camera.fov = CAMERA_FOV
	_camera.near = CAMERA_NEAR
	_camera.far = CAMERA_FAR
	_camera.current = true
	_camera.position = Vector3(0, Config.EYE_HEIGHT, 0)  # 初始眼高
	rig.add_child(_camera)

	_camera.rotation = Vector3(0, 0, 0)  # 初始朝向 -Z (地图中心方向)

# ---- 视角模型 (枪 + 持枪手臂) ----
func _build_view_model() -> void:
	_view_model = Node3D.new()
	_view_model.name = "ViewModel"
	_view_model.position = VIEWMODEL_OFFSET
	_camera.add_child(_view_model)

	# --- 加载 AK-47 模型 (GLB) ---
	var model_path := "res://assets/weapons/ak47.glb"
	if ResourceLoader.exists(model_path):
		var model_res: Resource = load(model_path)
		if model_res is PackedScene:
			var packed: PackedScene = model_res
			var model_inst: Node = packed.instantiate()
			_view_model.add_child(model_inst)
	else:
		push_warning("[scene_builder] AK-47 模型未找到: " + model_path)

	# --- 持枪手臂 (右/左): 从画面下缘伸向握把/护木, 营造"真人持枪"感 ---
	_view_model.add_child(_build_view_arm(true))   # 右臂 (握把)
	_view_model.add_child(_build_view_arm(false))  # 左臂 (护木)

	# --- Muzzle (枪口节点, 特效起点) ---
	_muzzle = Node3D.new()
	_muzzle.name = "Muzzle"
	_muzzle.position = MUZZLE_OFFSET
	_view_model.add_child(_muzzle)

## 构建一条第一人称视角手臂 (肩→上臂→肘→前臂→腕→手), 挂载到视角模型。
## is_right: true=右臂 (握把侧), false=左臂 (护木侧)。
## 手臂从画面下缘伸入, 经肘部弯曲指向枪身, 手部位置对应握把/护木。
func _build_view_arm(is_right: bool) -> Node3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.35, 0.38, 0.27)  # 作战服 (橄榄绿)
	mat.roughness = 0.85

	var glove_mat := StandardMaterial3D.new()
	glove_mat.albedo_color = Color(0.15, 0.13, 0.11)  # 手套 (深棕黑)
	glove_mat.roughness = 0.7

	var side := 1.0 if is_right else -1.0

	# 手臂根节点: 位于肩部 (画面下缘外侧), 旋转使手臂指向枪身
	var root := Node3D.new()
	root.name = "ViewArm" + ("R" if is_right else "L")
	# 肩部位置: 下方偏外, 略靠前; 旋转: 手臂向前上方指向枪
	root.position = Vector3(side * 0.32, -0.42, 0.18)
	root.rotation = Vector3(-0.9, side * 0.25, side * -0.2)

	# 上臂 (从肩指向肘)
	var upper := _make_arm_cylinder(ARM_UPPER_LEN, mat)
	upper.position = Vector3(0, -ARM_UPPER_LEN * 0.5, 0)
	root.add_child(upper)

	# 肘关节
	var elbow := Node3D.new()
	elbow.name = "Elbow"
	elbow.position = Vector3(0, -ARM_UPPER_LEN, 0)
	# 肘部弯曲: 前臂向内收向枪身
	elbow.rotation = Vector3(-0.5, 0, side * 0.3)
	root.add_child(elbow)

	# 前臂 (从肘指向腕)
	var forearm := _make_arm_cylinder(ARM_FORE_LEN, mat)
	forearm.position = Vector3(0, -ARM_FORE_LEN * 0.5, 0)
	elbow.add_child(forearm)

	# 腕关节
	var wrist := Node3D.new()
	wrist.name = "Wrist"
	wrist.position = Vector3(0, -ARM_FORE_LEN, 0)
	elbow.add_child(wrist)

	# 手 (手套): 握住枪身
	var hand := MeshInstance3D.new()
	var hand_mesh := BoxMesh.new()
	hand_mesh.size = Vector3(0.07, ARM_HAND_LEN, 0.06)
	hand.mesh = hand_mesh
	hand.material_override = glove_mat
	hand.position = Vector3(0, -ARM_HAND_LEN * 0.5, 0)
	wrist.add_child(hand)

	return root

## 构建一段手臂圆柱 (沿 local -Y 延伸)
func _make_arm_cylinder(length: float, mat: Material) -> MeshInstance3D:
	var cyl := CylinderMesh.new()
	cyl.top_radius = ARM_RADIUS
	cyl.bottom_radius = ARM_RADIUS * 0.85
	cyl.height = length
	cyl.radial_segments = 10
	var inst := MeshInstance3D.new()
	inst.mesh = cyl
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return inst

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

	# 天空穹顶跟随相机 (只跟随位置, 不跟随旋转)
	if _sky_dome and _camera:
		_sky_dome.global_position = _camera.global_position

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
