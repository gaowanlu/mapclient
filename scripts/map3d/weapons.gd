extends Node
# ============================================================
# weapons.gd — 射击/曳光/墙体火花/命中特效/伤害数字/子弹实体
# (镜像 3d-shooter/src/weapons.js + main.js 的武器相关主循环逻辑)
#
# 职责:
#   · 射击 (shoot): 冷却 140ms, 射程 200; 方向量化 ×10000; 发送 ProtoCSReqMap3DShoot
#   · 本地射线检测: 数学射线-AABB 求交 (slab method), 返回最近命中点
#   · 曳光线 (create_tracer): 颜色 0xffee66, opacity 0.8, 0.8s 淡出
#   · 墙体火花 (create_wall_impact): 7 个 Sphere (0.06) + 随机速度 (×3.2), 0.4s 淡出, 重力 -4
#   · 命中特效 (create_hit_effect): 10 个 Sphere (0.08) + Ring (0.3-0.8), 0.6s 淡出, 重力 -9.8
#   · 伤害数字 (show_damage_number): Label3D (billboard), 颜色 #ff4444, 飘升 (vy=2, 重力 -2), 1s 淡出
#   · 子弹实体 (create_bullet_mesh / handle_bullet / cleanup_bullet): Sphere (0.18) + 轨迹线
#   · 视角模型回弹 (z 轴 lerp, dt×12) + 连发 (冷却到则 shoot())
#   · 子弹实体生命周期 (2000ms 淡出, 2500ms 清除)
#   · 伤害数字飘升 (vy=2, 重力 -2, 1s 淡出)
#
# 架构 (D-006): 场景单例 — 由 game_main.gd (orchestrator) 实例化为子节点,
#   生命周期与 3D 客户端场景树一致 (mirror JS 的 module 单例)。
#   不注册为 project.godot 的 autoload, 以保持与现有 2D/demo 代码隔离。
#
# 与 weapons.js 的对应:
#   · JS 的 scene (THREE.Scene) → Godot 的场景根节点 (由 orchestrator 注入的 _scene)
#   · JS 的 camera → scene_builder.gd 的 _camera (通过 get_camera() 访问)
#   · JS 的 viewModel → scene_builder.gd 的 _view_model (通过 get_view_model() 访问)
#   · JS 的 muzzle → scene_builder.gd 的 _muzzle (通过 get_muzzle() 访问)
#   · JS 的 store.bullets / store.dmgNums → state.gd 的 store
#   · JS 的 session.lastShootTime / session.firing → state.gd 的 session
# ============================================================

const Config = preload("res://scripts/map3d/config.gd")
const ProtoCmdScript = preload("res://scripts/proto_res/proto_cmd.gd")

## 场景根节点 (three.js 的 scene)。由 orchestrator 注入。
var _scene: Node3D
## 共享状态节点 (持有 session/store)。由 orchestrator 注入。
var _state: Node
## 网络节点 (用于发送消息)。由 orchestrator 注入。
var _net: Node
## 场景构建器 (持有 camera/view_model/muzzle 等节点)。由 orchestrator 注入。
var _scene_builder: Node
## UI 管理器 (用于日志输出)。由 orchestrator 注入。
var _ui: Node

# ---- 特效节点引用 (用于 _process 中更新) ----
var _tracers: Array = []       ## [{node, mat, life}]
var _wall_impacts: Array = []  ## [{group, particles, life}]
var _hit_effects: Array = []   ## [{group, particles, ring, life}]
var _damage_numbers: Array = [] ## [{label, life, vy}]
var _bullets: Dictionary = {} ## bulletId -> {mesh, trail, points, born}

# ============================================================
# 初始化 (由 orchestrator 调用 init 注入依赖)
# ============================================================
func init(scene: Node3D, state: Node, net: Node, scene_builder: Node, ui: Node) -> void:
	_scene = scene
	_state = state
	_net = net
	_scene_builder = scene_builder
	_ui = ui

# ============================================================
# 鼠标输入处理 (mirror input.js:84-86 的鼠标射击)
# ============================================================
## 鼠标左键: 按下时 shoot() + 设置 firing=true, 松开时 firing=false
## 注意: JS 版本只在 mousedown 时 shoot(), 没有 mouseup 处理 (无自动连发)
## Godot 版本添加自动连发 (更符合 FPS 游戏习惯)
func _input(event: InputEvent) -> void:
	if _state == null:
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			# 只在指针捕获状态下响应 (mirror JS: document.pointerLockElement === renderer.domElement)
			if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
				if event.pressed:
					_state.session["firing"] = true
					shoot()
				else:
					_state.session["firing"] = false

# ============================================================
# 更新循环 (mirror main.js:407-458 的武器相关主循环逻辑)
# ============================================================
func _process(delta: float) -> void:
	if _state == null:
		return

	# ---- 视角模型回弹 (mirror main.js:407) ----
	# viewModel.position.z += (0 - viewModel.position.z) * Math.min(1, dt * 12)
	var view_model: Node3D = _scene_builder.get_view_model() if _scene_builder else null
	if view_model:
		var current_z: float = view_model.position.z
		var target_z: float = 0.0
		var t: float = min(1.0, delta * 12.0)
		view_model.position.z = current_z + (target_z - current_z) * t

	# ---- 连发 (mirror main.js:408) ----
	# if (session.firing && session.selfId && Date.now() - session.lastShootTime >= SHOOT_COOLDOWN) shoot();
	var session: Dictionary = _state.session
	var firing: bool = session.get("firing", false)
	var self_id = session.get("selfId", null)
	var now_msec: int = Time.get_ticks_msec()
	if firing and self_id != null:
		var last_shoot_time: int = int(session.get("lastShootTime", 0))
		if now_msec - last_shoot_time >= Config.SHOOT_COOLDOWN:
			shoot()

	# ---- 子弹实体生命周期 (mirror main.js:443-449) ----
	# store.bullets.forEach((bl, id) => {
	#     if (now - bl.born > 2000) {
	#         bl.mesh.material.opacity = Math.max(0, 1 - (now - bl.born - 2000) / 500);
	#         if (now - bl.born > 2500) cleanupBullet(id);
	#     }
	# })
	var to_remove: Array = []
	for bullet_id in _bullets.keys():
		var bl: Dictionary = _bullets[bullet_id]
		var born: int = int(bl.get("born", 0))
		var mesh: MeshInstance3D = bl.get("mesh")
		if mesh == null:
			continue
		var mat: StandardMaterial3D = mesh.material_override
		if now_msec - born > 2000:
			# 淡出: opacity = max(0, 1 - (now - born - 2000) / 500)
			var fade := 1.0 - (now_msec - born - 2000) / 500.0
			if mat:
				mat.albedo_color.a = clamp(fade, 0.0, 1.0)
			if now_msec - born > 2500:
				to_remove.append(bullet_id)
	for rid in to_remove:
		cleanup_bullet(rid)

	# ---- 伤害数字飘升 (mirror main.js:451-458) ----
	# for (let i = store.dmgNums.length - 1; i >= 0; i--) {
	#     const s = store.dmgNums[i];
	#     s.userData.life -= dt;
	#     s.position.y += s.userData.vy * dt;
	#     s.userData.vy -= 2 * dt;
	#     s.material.opacity = Math.max(0, s.userData.life);
	#     if (s.userData.life <= 0) { scene.remove(s); store.dmgNums.splice(i, 1); }
	# })
	var dmg_to_remove: Array = []
	for i in range(_damage_numbers.size() - 1, -1, -1):
		var dn: Dictionary = _damage_numbers[i]
		var label: Label3D = dn.get("label")
		if label == null:
			dmg_to_remove.append(i)
			continue
		var life: float = dn.get("life", 0.0)
		var vy: float = dn.get("vy", 0.0)
		life -= delta
		var pos: Vector3 = label.position
		pos.y += vy * delta
		vy -= 2.0 * delta
		dn["life"] = life
		dn["vy"] = vy
		label.position = pos
		# 透明度: opacity = max(0, life)
		var mat: StandardMaterial3D = label.material_override as StandardMaterial3D
		if mat:
			mat.albedo_color.a = clamp(life, 0.0, 1.0)
		if life <= 0.0:
			label.queue_free()
			dmg_to_remove.append(i)
	for i in dmg_to_remove:
		_damage_numbers.remove_at(i)

	# ---- 曳光线淡出 ----
	var tracer_to_remove: Array = []
	for i in range(_tracers.size() - 1, -1, -1):
		var tr: Dictionary = _tracers[i]
		var node: MeshInstance3D = tr.get("node")
		if node == null:
			tracer_to_remove.append(i)
			continue
		var life: float = tr.get("life", 0.0)
		life -= delta
		tr["life"] = life
		var mat: StandardMaterial3D = tr.get("mat")
		if mat:
			# JS: opacity = 0.8 - t, 其中 t 是已流逝时间; life 是剩余时间 = 0.8 - t
			# 所以 opacity = life (从 0.8 线性降到 0)
			mat.albedo_color.a = clamp(life, 0.0, 0.8)
		if life <= 0.0:
			node.queue_free()
			tracer_to_remove.append(i)
	for i in tracer_to_remove:
		_tracers.remove_at(i)

	# ---- 墙体火花/命中特效淡出 ----
	var impact_to_remove: Array = []
	for i in range(_wall_impacts.size() - 1, -1, -1):
		var wi: Dictionary = _wall_impacts[i]
		var group: Node3D = wi.get("group")
		if group == null:
			impact_to_remove.append(i)
			continue
		var life: float = wi.get("life", 0.0)
		life -= delta
		wi["life"] = life
		# 更新粒子位置/速度
		var particles: Array = wi.get("particles", [])
		var velocities: Array = wi.get("velocities", [])
		for j in range(particles.size()):
			var p: MeshInstance3D = particles[j]
			var v: Vector3 = velocities[j]
			p.position += v * delta
			v.y -= 4.0 * delta  # 重力 -4
			velocities[j] = v
			var mat: StandardMaterial3D = p.material_override
			if mat:
				mat.albedo_color.a = clamp(life / 0.4, 0.0, 1.0)
		if life <= 0.0:
			group.queue_free()
			impact_to_remove.append(i)
	for i in impact_to_remove:
		_wall_impacts.remove_at(i)

	var effect_to_remove: Array = []
	for i in range(_hit_effects.size() - 1, -1, -1):
		var he: Dictionary = _hit_effects[i]
		var group: Node3D = he.get("group")
		if group == null:
			effect_to_remove.append(i)
			continue
		var life: float = he.get("life", 0.0)
		life -= delta
		he["life"] = life
		# 更新粒子位置/速度
		var particles: Array = he.get("particles", [])
		var velocities: Array = he.get("velocities", [])
		for j in range(particles.size()):
			var p: MeshInstance3D = particles[j]
			var v: Vector3 = velocities[j]
			p.position += v * delta
			v.y -= 9.8 * delta  # 重力 -9.8
			velocities[j] = v
			var mat: StandardMaterial3D = p.material_override
			if mat:
				mat.albedo_color.a = clamp(life / 0.6, 0.0, 1.0)
		# 更新 ring 缩放
		var ring: MeshInstance3D = he.get("ring")
		if ring:
			var scale := 1.0 + (1.0 - life / 0.6) * 3.0
			ring.scale = Vector3(scale, scale, scale)
			var mat: StandardMaterial3D = ring.material_override
			if mat:
				mat.albedo_color.a = clamp(life / 0.6, 0.0, 1.0)
		if life <= 0.0:
			group.queue_free()
			effect_to_remove.append(i)
	for i in effect_to_remove:
		_hit_effects.remove_at(i)

# ============================================================
# 射击 (mirror weapons.js:14-49 的 shoot)
# ============================================================
## 射击: 冷却 140ms, 射程 200; 方向量化 ×10000; 发送 ProtoCSReqMap3DShoot; 本地射线检测
func shoot() -> void:
	if _state == null:
		return
	var session: Dictionary = _state.session
	var self_id = session.get("selfId", null)
	if self_id == null:
		return
	var now_msec: int = Time.get_ticks_msec()
	var last_shoot_time: int = int(session.get("lastShootTime", 0))
	if now_msec - last_shoot_time < Config.SHOOT_COOLDOWN:
		return
	session["lastShootTime"] = now_msec

	# 视角模型回弹 (mirror weapons.js:19: viewModel.position.z = 0.06)
	var view_model: Node3D = _scene_builder.get_view_model() if _scene_builder else null
	if view_model:
		view_model.position.z = 0.06

	# 准星后坐力反馈 (mirror weapons.js:22-24: dom.crosshair.classList.remove("kick"); ... add("kick"))
	# CSS: #crosshair.kick { animation: recoil .14s ease; }
	# recoil: 0% { transform: scale(1.9); opacity: .35; } 100% { transform: scale(1); opacity: 1; }
	# Godot 等价: Tween 动画 (scale 1.9→1, opacity 0.35→1)
	_kick_crosshair()

	# 方向量化 ×10000 (mirror weapons.js:26-30)
	var camera: Camera3D = _scene_builder.get_camera() if _scene_builder else null
	if camera == null:
		return
	var dir: Vector3 = -camera.global_basis.z  # 相机前进方向 (-Z)
	var dir_xn: int = round(dir.x * 10000.0)
	var dir_yn: int = round(dir.y * 10000.0)
	var dir_zn: int = round(dir.z * 10000.0)

	# 发送射击消息 (mirror weapons.js:32-36)
	var msg := {
		"shooterId": str(self_id),
		"dirX": dir_xn,
		"dirY": dir_yn,
		"dirZ": dir_zn,
		"shootDist": Config.SHOOT_DIST,
		"clientTime": now_msec,
	}
	if _net:
		_net.send("ProtoCSReqMap3DShoot", msg, ProtoCmdScript.ProtoCmd.CS_REQ_MAP3D_SHOOT)

	# 本地射线检测 (mirror weapons.js:38-48)
	# const ray = new THREE.Raycaster();
	# ray.setFromCamera(new THREE.Vector2(0, 0), camera);
	# const hit = ray.intersectObjects(store.obstacleMeshes, false);
	var origin: Vector3 = camera.global_position
	var forward: Vector3 = dir
	var hit_result: Dictionary = _raycast_obstacles(origin, forward, Config.SHOOT_DIST)
	var muzzle: Node3D = _scene_builder.get_muzzle() if _scene_builder else null
	var muzzle_pos: Vector3 = muzzle.global_position if muzzle else origin

	if hit_result.get("hit", false):
		var hit_point: Vector3 = hit_result["point"]
		create_tracer(muzzle_pos, hit_point)
		create_wall_impact(hit_point.x, hit_point.y, hit_point.z)
	else:
		# 无命中: 取相机前方 120 单位 (mirror weapons.js:46)
		var end: Vector3 = origin + forward * 120.0
		create_tracer(muzzle_pos, end)

# ============================================================
# 准星后坐力反馈 (mirror weapons.js:22-24 的 CSS kick 动画)
# ============================================================
## CSS: #crosshair.kick { animation: recoil .14s ease; }
## recoil: 0% { transform: scale(1.9); opacity: .35; } 100% { transform: scale(1); opacity: 1; }
## Godot 等价: Tween 动画 (scale 1.9→1, opacity 0.35→1, 0.14s)
func _kick_crosshair() -> void:
	# TODO: Phase 6 实现准星 UI 后, 这里触发准星的 kick 动画
	# 目前准星 UI 尚未实现, 留作扩展点
	pass

# ============================================================
# 曳光线 (mirror weapons.js:51-57 的 createTracer)
# ============================================================
## 创建曳光线: 颜色 0xffee66, opacity 0.8, 0.8s 淡出
func create_tracer(a: Vector3, b: Vector3) -> void:
	# three.js: BufferGeometry().setFromPoints([a, b]) + LineBasicMaterial
	# Godot 等价: MeshInstance3D + PrismMesh (细长棱柱) 或 Line3D
	# 这里用 MeshInstance3D + BoxMesh (细长盒) 近似曳光线
	var tracer_mesh := BoxMesh.new()
	tracer_mesh.size = Vector3(0.01, 0.01, a.distance_to(b))
	var tracer_mat := StandardMaterial3D.new()
	tracer_mat.albedo_color = Color(1.0, 0.933, 0.4, 0.8)  # 0xffee66, opacity 0.8
	tracer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tracer_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var tracer := MeshInstance3D.new()
	tracer.name = "Tracer"
	tracer.mesh = tracer_mesh
	tracer.material_override = tracer_mat
	# 定位曳光线: 从中点开始, 朝向 b
	var mid: Vector3 = (a + b) / 2.0
	tracer.position = mid
	# 朝向: 让局部 Z 轴指向 b (look_at 使 -Z 指向目标, 但 BoxMesh 对称, 效果相同)
	if (b - a).length() > 0.0:
		tracer.look_at(b, Vector3.UP)
	if _scene:
		_scene.add_child(tracer)
	_tracers.append({"node": tracer, "mat": tracer_mat, "life": 0.8})

# ============================================================
# 墙体火花 (mirror weapons.js:60-85 的 createWallImpact)
# ============================================================
## 子弹打在墙上的火花/碎屑: 7 个 Sphere (0.06) + 随机速度 (×3.2), 颜色 0xcfd8e4, 0.4s 淡出, 重力 -4
func create_wall_impact(x: float, y: float, z: float) -> void:
	var group := Node3D.new()
	group.name = "WallImpact"
	group.position = Vector3(x, y, z)
	var particles: Array = []
	var velocities: Array = []

	for i in range(7):
		var p := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.06
		sphere.height = 0.12
		p.mesh = sphere
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.812, 0.847, 0.894, 1.0)  # 0xcfd8e4
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		p.material_override = mat
		p.position = Vector3(0, 0, 0)
		group.add_child(p)
		particles.append(p)
		# 随机速度 (mirror weapons.js:66): v = new THREE.Vector3((Math.random() - 0.5), Math.random() * 0.7, (Math.random() - 0.5)).multiplyScalar(3.2)
		var vx: float = (randf() - 0.5) * 3.2
		var vy: float = randf() * 0.7 * 3.2
		var vz: float = (randf() - 0.5) * 3.2
		velocities.append(Vector3(vx, vy, vz))

	if _scene:
		_scene.add_child(group)
	_wall_impacts.append({"group": group, "particles": particles, "velocities": velocities, "life": 0.4})

# ============================================================
# 命中特效 (mirror weapons.js:88-116 的 createHitEffect)
# ============================================================
## 命中特效: 10 个 Sphere (0.08) + Ring (0.3-0.8), 颜色 0xff6633/0xff3333, 0.6s 淡出, 重力 -9.8
func create_hit_effect(x: float, y: float, z: float) -> void:
	var group := Node3D.new()
	group.name = "HitEffect"
	group.position = Vector3(x, y, z)
	var particles: Array = []
	var velocities: Array = []

	# 10 个 Sphere (mirror weapons.js:90-95)
	for i in range(10):
		var p := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.08
		sphere.height = 0.16
		p.mesh = sphere
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(1.0, 0.4, 0.2, 1.0)  # 0xff6633
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		p.material_override = mat
		p.position = Vector3(0, 0, 0)
		group.add_child(p)
		particles.append(p)
		# 随机速度 (mirror weapons.js:93): v = new THREE.Vector3((Math.random() - 0.5), Math.random(), (Math.random() - 0.5)).multiplyScalar(6)
		var vx: float = (randf() - 0.5) * 6.0
		var vy: float = randf() * 6.0
		var vz: float = (randf() - 0.5) * 6.0
		velocities.append(Vector3(vx, vy, vz))

	# Ring (mirror weapons.js:96-97): RingGeometry(0.3, 0.8, 16), 颜色 0xff3333, DoubleSide
	var ring := MeshInstance3D.new()
	var ring_mesh := CylinderMesh.new()  # Godot 无 RingMesh, 用 CylinderMesh 近似 (薄圆柱)
	ring_mesh.top_radius = 0.8
	ring_mesh.bottom_radius = 0.8
	ring_mesh.height = 0.01
	ring.mesh = ring_mesh
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = Color(1.0, 0.2, 0.2, 1.0)  # 0xff3333
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_mat.cull_mode = BaseMaterial3D.CULL_DISABLED  # DoubleSide
	ring.material_override = ring_mat
	ring.position = Vector3(0, 0, 0)
	group.add_child(ring)

	if _scene:
		_scene.add_child(group)
	_hit_effects.append({"group": group, "particles": particles, "velocities": velocities, "ring": ring, "life": 0.6})

# ============================================================
# 伤害数字 (mirror weapons.js:119-128 的 showDamageNumber)
# ============================================================
## 伤害数字: Label3D (billboard), 颜色 #ff4444, 飘升 (vy=2, 重力 -2), 1s 淡出
func show_damage_number(x: float, y: float, z: float, dmg: int) -> void:
	# three.js: CanvasTexture (128×64) + Sprite (scale 1.5, 0.75, 1)
	# Godot 等价: Label3D (billboard 模式)
	var label := Label3D.new()
	label.text = "-" + str(dmg)
	label.font_size = 48
	label.pixel_size = 0.005
	label.position = Vector3(x, y, z)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = false
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.267, 0.267, 1.0)  # #ff4444
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	label.material_override = mat
	if _scene:
		_scene.add_child(label)
	_damage_numbers.append({"label": label, "life": 1.0, "vy": 2.0})

# ============================================================
# 子弹实体 (mirror weapons.js:131-156 的 createBulletMesh / handleBullet / cleanupBullet)
# ============================================================
## 创建子弹实体: Sphere (0.18) + 轨迹线, 颜色 0xffee44/0xffaa33
func create_bullet_mesh() -> Dictionary:
	# three.js: SphereGeometry(0.18, 8, 8) + MeshBasicMaterial (0xffee44)
	var mesh := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.18
	sphere.height = 0.36
	sphere.radial_segments = 8
	sphere.rings = 8
	mesh.mesh = sphere
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.933, 0.267, 1.0)  # 0xffee44
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.material_override = mat
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# 轨迹线 (mirror weapons.js:135): LineBasicMaterial (0xffaa33, opacity 0.7)
	# Godot 等价: Line3D 或 MeshInstance3D (细长盒)
	var trail := MeshInstance3D.new()
	trail.name = "Trail"
	# 初始轨迹线: 从原点指向 -Z (子弹飞行方向)
	var trail_mesh := BoxMesh.new()
	trail_mesh.size = Vector3(0.02, 0.02, 1.0)
	trail.mesh = trail_mesh
	var trail_mat := StandardMaterial3D.new()
	trail_mat.albedo_color = Color(1.0, 0.667, 0.2, 0.7)  # 0xffaa33, opacity 0.7
	trail_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	trail_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	trail.material_override = trail_mat

	return {"mesh": mesh, "trail": trail, "points": []}

## 处理子弹消息 (mirror weapons.js:140-149 的 handleBullet)
func handle_bullet(b: Dictionary) -> void:
	# three.js: store.bullets.get(b.bulletId); 若不存在则 createBulletMesh()
	var bullet_id: String = str(b.get("bulletId", ""))
	if bullet_id.is_empty():
		return

	if not _bullets.has(bullet_id):
		var bm := create_bullet_mesh()
		_bullets[bullet_id] = bm
		if _scene:
			_scene.add_child(bm["mesh"])
			_scene.add_child(bm["trail"])

	var bl: Dictionary = _bullets[bullet_id]
	var mesh: MeshInstance3D = bl.get("mesh")
	var trail: MeshInstance3D = bl.get("trail")
	var points: Array = bl.get("points", [])

	# 位置 (mirror weapons.js:143-144): bl.mesh.position.copy(pos)
	# 注意: b.x/y/z 已转换为本地坐标 (由 game_main.gd 的坐标转换处理)
	var pos := Vector3(
		float(b.get("x", 0)),
		float(b.get("y", 0)),
		float(b.get("z", 0))
	)
	if mesh:
		mesh.position = pos

	# 轨迹线 (mirror weapons.js:145-147)
	# bl.points.push(pos.clone());
	# if (bl.points.length > 20) bl.points.shift();
	# bl.trail.geometry.setFromPoints(bl.points);
	points.append(pos)
	if points.size() > 20:
		points.remove_at(0)
	bl["points"] = points
	if trail:
		# 更新轨迹线: 从第一个点到最后一个点
		if points.size() >= 2:
			var start: Vector3 = points[0]
			var end: Vector3 = points[points.size() - 1]
			trail.position = (start + end) / 2.0
			var dir: Vector3 = end - start
			if dir.length() > 0.0:
				trail.look_at(end, Vector3.UP)
				# 调整轨迹线长度
				var trail_mesh: BoxMesh = trail.mesh as BoxMesh
				if trail_mesh:
					trail_mesh.size.z = max(0.1, dir.length())

	# 出生时间 (mirror weapons.js:148): bl.born = performance.now()
	bl["born"] = Time.get_ticks_msec()

## 清除子弹实体 (mirror weapons.js:151-156 的 cleanupBullet)
func cleanup_bullet(id: String) -> void:
	# three.js: scene.remove(bl.mesh); scene.remove(bl.trail); ... store.bullets.delete(id)
	if not _bullets.has(id):
		return
	var bl: Dictionary = _bullets[id]
	var mesh: MeshInstance3D = bl.get("mesh")
	var trail: MeshInstance3D = bl.get("trail")
	if mesh:
		mesh.queue_free()
	if trail:
		trail.queue_free()
	_bullets.erase(id)

# ============================================================
# 工具函数
# ============================================================
## 射线-AABB 相交测试 (slab method), 返回最近命中点
## 参数:
##   - from: 射线起点 (相机位置)
##   - dir: 射线方向 (归一化)
##   - max_dist: 最大距离 (射程 200)
## 返回: {"hit": bool, "point": Vector3, "dist": float}
func _raycast_obstacles(from: Vector3, dir: Vector3, max_dist: float) -> Dictionary:
	var obstacles: Array = _state.store.get("obstacles", [])
	var best_dist := max_dist
	var best_point := Vector3.ZERO
	var hit := false

	for o in obstacles:
		var mesh: MeshInstance3D = o.get("mesh")
		if mesh == null:
			continue
		# 使用 global_position 确保与世界坐标一致
		var box_pos: Vector3 = mesh.global_position
		var box_half: Vector3 = o.get("half", Vector3.ZERO)
		var box_min: Vector3 = box_pos - box_half
		var box_max: Vector3 = box_pos + box_half

		# AABB 相交测试 (slab method)
		var t_min := 0.0
		var t_max := max_dist
		var intersects := true

		for axis in range(3):
			var _origin: float = [from.x, from.y, from.z][axis]
			var _dir: float = [dir.x, dir.y, dir.z][axis]
			var _min: float = [box_min.x, box_min.y, box_min.z][axis]
			var _max: float = [box_max.x, box_max.y, box_max.z][axis]

			if abs(_dir) < 1e-8:
				# 射线平行于该轴, 检查起点是否在 slab 范围内
				if _origin < _min or _origin > _max:
					intersects = false
					break
			else:
				var inv_dir := 1.0 / _dir
				var t1 := (_min - _origin) * inv_dir
				var t2 := (_max - _origin) * inv_dir
				if t1 > t2:
					var temp := t1
					t1 = t2
					t2 = temp
				t_min = max(t_min, t1)
				t_max = min(t_max, t2)
				if t_min > t_max:
					intersects = false
					break

		if intersects and t_min >= 0.0 and t_min < best_dist:
			best_dist = t_min
			best_point = from + dir * t_min
			hit = true

	return {"hit": hit, "point": best_point, "dist": best_dist}