extends RefCounted
# skeletal_avatar.gd — 角色模型系统 (关节层级 + 分段蒙皮网格 + 程序化动画)
#
# 架构:
#   - 关节层级 (Node3D): Pelvis→Spine→Chest→Neck→Head, 双臂/双腿链
#   - 每个关节挂载对应分段网格 (圆柱/盒/球), 网格沿 -Y 悬挂, 旋转轴在关节处
#   - 动画由控制器每帧驱动关节旋转/位移 (走/跑/跳/落地/待机), 指数平滑过渡
#
# 坐标约定: 角色朝 -Z (Godot 前方), Y 向上; 关节节点位于肢体根部 (pivot)。

const Config = preload("res://scripts/map3d/config.gd")
const Motion = preload("res://scripts/map3d/motion.gd")

# ---- 人体比例 (米, 参考成年男性士兵) ----
const PELVIS_Y := 0.98          # 骨盆高度
const TORSO_H := 0.58           # 躯干高度 (骨盆→颈根)
const NECK_H := 0.09            # 颈高
const HEAD_R := 0.115           # 头部半径
const SHOULDER_W := 0.46        # 肩宽 (两肩中心距)
const UPPER_ARM_LEN := 0.30    # 上臂长
const FOREARM_LEN := 0.27      # 前臂长
const HAND_LEN := 0.10          # 手长
const THIGH_LEN := 0.42        # 大腿长
const SHIN_LEN := 0.40          # 小腿长
const FOOT_H := 0.09            # 靴高
const FOOT_LEN := 0.26          # 靴长

# ---- 动画参数 ----
const IDLE_BREATH_AMP := 0.012     # 呼吸起伏幅度 (米)
const IDLE_BREATH_FREQ := 0.35    # 呼吸频率 (Hz)
const IDLE_SWAY_AMP := 0.018      # 待机重心摇摆幅度 (弧度)
const WALK_CYCLE_FREQ := 1.8      # 走路周期频率 (Hz)
const RUN_CYCLE_FREQ := 3.2       # 跑步周期频率 (Hz)
const WALK_HIP_SWING := 0.45     # 走路髋摆幅 (弧度)
const RUN_HIP_SWING := 0.85      # 跑步髋摆幅 (弧度)
const WALK_KNEE_BEND := 0.65     # 走路屈膝幅度
const RUN_KNEE_BEND := 1.25     # 跑步屈膝幅度
const WALK_TORSO_LEAN := 0.08    # 走路前倾角
const RUN_TORSO_LEAN := 0.20    # 跑步前倾角
const RUN_BOB_AMP := 0.060       # 跑步垂直起伏幅度 (米)
const JUMP_TUCK := 0.50           # 跳跃抱膝髋屈幅度 (弧度)
const JUMP_KNEE := 1.10          # 跳跃屈膝幅度 (弧度)
const FALL_POSE := 0.30          # 下落伸腿幅度 (弧度)
const GUN_AIM_PITCH := 0.15     # 持枪俯仰 (平举瞄准)
const GUN_AIM_YAW := 0.0        # 持枪偏航
const GUN_RAISE_HEIGHT := 0.12  # 持枪高度 (米)

# ---- 关节引用键 ----
const _JOINT_KEYS := [
	"pelvis", "chest", "neck", "head",
	"left_shoulder", "left_elbow", "left_wrist",
	"right_shoulder", "right_elbow", "right_wrist",
	"left_hip", "left_knee", "left_ankle",
	"right_hip", "right_knee", "right_ankle",
]

static func _make_mat(color: Color, roughness := 0.8, metallic := 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	return mat

# ---------------------------------------------------------------------------
# 公共 API
# ---------------------------------------------------------------------------

const SKINNED_MODEL_PATH := "res://assets/characters/soldier_skinned.glb"

## 创建完整角色模型。返回 {group, rig, mesh, label}。
## 优先加载真骨骼蒙皮模型 (Blender 导出, Skeleton3D + AnimationPlayer);
## 加载失败时回退到下方程序化关节 rig。
static func build(is_self: bool, pid: String) -> Dictionary:
	if ResourceLoader.exists(SKINNED_MODEL_PATH):
		var skinned := _build_skinned(is_self, pid)
		if not skinned.is_empty():
			return skinned
	return _build_primitive(is_self, pid)

## 蒙皮模型: 实例化 GLB, 驱动 AnimationPlayer 剪辑, 枪挂在右手骨骼上。
static func _build_skinned(is_self: bool, pid: String) -> Dictionary:
	var res: Resource = load(SKINNED_MODEL_PATH)
	if not (res is PackedScene):
		push_warning("[skeletal_avatar] 蒙皮模型不是 PackedScene: " + SKINNED_MODEL_PATH)
		return {}
	var instance: Node = (res as PackedScene).instantiate()
	instance.name = "Player_" + pid

	var found := {"player": null, "skeleton": null}
	_find_skinned_parts(instance, found)
	var player: AnimationPlayer = found["player"]
	var skeleton: Skeleton3D = found["skeleton"]
	if player == null:
		push_warning("[skeletal_avatar] 蒙皮模型缺少 AnimationPlayer")
		return {}

	# 循环剪辑 (glTF 导出不带 loop 标记, 在运行时补上)
	for anim_name in ["Idle", "Walk", "Run", "Jump"]:
		if player.has_animation(anim_name):
			player.get_animation(anim_name).loop_mode = Animation.LOOP_LINEAR

	# 队伍色: 远程玩家把臂章染蓝 (本地保持绿色)
	if not is_self:
		_tint_team_patch(instance, Color(0.15, 0.45, 0.9))

	# 枪: BoneAttachment3D 挂在右手骨骼, 跟随蒙皮动画
	if skeleton != null and skeleton.find_bone("r_hand") >= 0:
		var attach := BoneAttachment3D.new()
		attach.bone_name = "r_hand"
		skeleton.add_child(attach)
		attach.add_child(_build_gun())
	else:
		push_warning("[skeletal_avatar] 未找到 r_hand 骨骼, 枪未挂载")

	var label := Label3D.new()
	label.text = pid
	label.font_size = 32
	label.pixel_size = 0.005
	label.position = Vector3(0, 2.35, 0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = false
	instance.add_child(label)

	if is_self:
		instance.visible = false
	player.play("Idle")
	return {"group": instance, "rig": {"skinned": true, "player": player, "clip": "Idle"},
			"mesh": null, "label": label}

static func _find_skinned_parts(node: Node, found: Dictionary) -> void:
	if found["player"] == null and node is AnimationPlayer:
		found["player"] = node
	if found["skeleton"] == null and node is Skeleton3D:
		found["skeleton"] = node
	for child in node.get_children():
		_find_skinned_parts(child, found)

static func _tint_team_patch(node: Node, color: Color) -> void:
	if node is MeshInstance3D and node.name.contains("TeamPatch"):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mat.roughness = 0.6
		(node as MeshInstance3D).material_override = mat
	for child in node.get_children():
		_tint_team_patch(child, color)

## 程序化关节 rig (回退路径, 旧实现)。
static func _build_primitive(is_self: bool, pid: String) -> Dictionary:
	var root := Node3D.new()
	root.name = "Player_" + pid

	var mats := _build_materials(is_self)
	var rig := {}

	# ---- 骨盆/腰部 ----
	var pelvis := Node3D.new()
	pelvis.name = "Pelvis"
	pelvis.position = Vector3(0, PELVIS_Y, 0)
	root.add_child(pelvis)
	rig["pelvis"] = pelvis

	var pelvis_mesh := _make_box_mesh("PelvisMesh", 0.34, 0.20, 0.22, mats["uniform"])
	pelvis_mesh.position = Vector3(0, 0.02, 0)
	pelvis.add_child(pelvis_mesh)

	var belt_mesh := _make_box_mesh("BeltMesh", 0.36, 0.05, 0.24, mats["strap"])
	belt_mesh.position = Vector3(0, 0.12, 0)
	pelvis.add_child(belt_mesh)

	# ---- 胸廓 ----
	var chest := Node3D.new()
	chest.name = "Chest"
	chest.position = Vector3(0, 0.12, 0)
	pelvis.add_child(chest)
	rig["chest"] = chest

	var torso_mesh := _make_torso_mesh(mats["uniform"])
	torso_mesh.position = Vector3(0, TORSO_H * 0.5, 0)
	chest.add_child(torso_mesh)

	var vest := _make_vest(mats)
	chest.add_child(vest)

	var pouch_front := _make_box_mesh("PouchFrontMesh", 0.16, 0.12, 0.06, mats["pouch"])
	pouch_front.position = Vector3(0, 0.20, -0.15)
	chest.add_child(pouch_front)
	var pouch_back := _make_box_mesh("PouchBackMesh", 0.18, 0.14, 0.06, mats["pouch"])
	pouch_back.position = Vector3(0, 0.18, 0.15)
	chest.add_child(pouch_back)

	# ---- 颈/头 ----
	var neck := Node3D.new()
	neck.name = "Neck"
	neck.position = Vector3(0, TORSO_H, 0)
	chest.add_child(neck)
	rig["neck"] = neck

	var neck_mesh := _make_cyl_mesh("NeckMesh", 0.055, NECK_H, mats["skin"], 10)
	neck_mesh.position = Vector3(0, NECK_H * 0.5, 0)
	neck.add_child(neck_mesh)

	var head := Node3D.new()
	head.name = "Head"
	head.position = Vector3(0, NECK_H, 0)
	neck.add_child(head)
	rig["head"] = head
	_build_head(head, mats)

	# ---- 手臂 (肩→肘→腕) ----
	_build_arm(chest, mats, "Left", rig)
	_build_arm(chest, mats, "Right", rig)

	# ---- 腿 (髋→膝→踝) ----
	_build_leg(pelvis, mats, "Left", rig)
	_build_leg(pelvis, mats, "Right", rig)

	# ---- 武器 (挂在右手腕, 跟随手臂动画) ----
	var gun := _build_gun()
	rig["right_wrist"].add_child(gun)

	# ---- 名字标签 ----
	var label := Label3D.new()
	label.text = pid
	label.font_size = 32
	label.pixel_size = 0.005
	label.position = Vector3(0, 2.35, 0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = false
	root.add_child(label)

	if is_self:
		root.visible = false

	return {"group": root, "rig": rig, "mesh": torso_mesh, "label": label}

## 每帧驱动动画。state 参数:
##   speed_norm: 移动速度归一化 (0=静止, 1=满速)
##   on_ground: 是否在地面
##   vel_y: 垂直速度 (米/秒, 向上为正)
##   time: 累计时间 (秒, 用于周期动画)
##   delta: 帧时长 (秒)
static func animate(rig: Dictionary, state: Dictionary, delta: float) -> void:
	if bool(rig.get("skinned", false)):
		_animate_skinned(rig, state)
		return
	var speed: float = clampf(float(state.get("speed_norm", 0.0)), 0.0, 1.0)
	var on_ground: bool = bool(state.get("on_ground", true))
	var vel_y: float = float(state.get("vel_y", 0.0))
	var time: float = float(state.get("time", 0.0))

	# ---- 目标姿态 (跑/走周期 / 跳跃 / 落地 / 待机) ----
	var target := {}
	for key in _JOINT_KEYS:
		target[key] = {"rx": 0.0, "ry": 0.0, "rz": 0.0, "pos_y": 0.0}

	if speed > 0.02:
		# ---- 跑/走周期: 髋摆 + 屈膝 + 躯干前倾 + 垂直起伏 ----
		var phase := time * (WALK_CYCLE_FREQ if speed < 0.5 else RUN_CYCLE_FREQ) * TAU
		var hip_swing := WALK_HIP_SWING if speed < 0.5 else RUN_HIP_SWING
		var knee_bend := WALK_KNEE_BEND if speed < 0.5 else RUN_KNEE_BEND
		var torso_lean := WALK_TORSO_LEAN if speed < 0.5 else RUN_TORSO_LEAN
		var swing := sin(phase)
		var swing2 := sin(phase + PI)  # 反相 (对侧腿)

		# X 轴正旋转: 下垂肢体 (-Y) 转向前方 (-Z), 上身 (+Y) 转向后方。
		# 故手臂前举/躯干前倾取负号翻正 (此前手臂指向后方、胸部向后仰),
		# 膝关节屈曲取负号 (小腿向后收), 髋摆动符号不变。
		target["left_hip"]["rx"] = swing * hip_swing * speed
		target["right_hip"]["rx"] = swing2 * hip_swing * speed
		target["left_knee"]["rx"] = -maxf(0.0, -swing) * knee_bend * speed
		target["right_knee"]["rx"] = -maxf(0.0, -swing2) * knee_bend * speed
		target["left_ankle"]["rx"] = -swing * 0.35 * speed
		target["right_ankle"]["rx"] = -swing2 * 0.35 * speed
		target["chest"]["rx"] = -torso_lean * speed
		target["chest"]["ry"] = -swing * 0.12 * speed
		target["head"]["rx"] = torso_lean * 0.5 * speed
		target["left_shoulder"]["rx"] = 0.8
		target["left_shoulder"]["ry"] = -0.3
		target["right_shoulder"]["rx"] = 0.8
		target["right_shoulder"]["ry"] = 0.3
		target["left_elbow"]["rx"] = 0.6
		target["right_elbow"]["rx"] = 0.6
		target["left_wrist"]["rx"] = 0.3
		target["right_wrist"]["rx"] = 0.3
		target["pelvis"]["pos_y"] = abs(sin(phase)) * (RUN_BOB_AMP if speed >= 0.5 else 0.04) * speed
	else:
		# ---- 待机: 呼吸 + 重心摇摆 + 持枪瞄准姿势 ----
		var breath := sin(time * IDLE_BREATH_FREQ * TAU)
		target["chest"]["rx"] = breath * 0.02
		target["pelvis"]["pos_y"] = breath * IDLE_BREATH_AMP
		target["head"]["rx"] = sin(time * 0.23 * TAU) * IDLE_SWAY_AMP
		target["neck"]["rz"] = sin(time * 0.17 * TAU) * IDLE_SWAY_AMP * 0.5
		target["left_shoulder"]["rx"] = 0.8
		target["left_shoulder"]["ry"] = -0.3
		target["right_shoulder"]["rx"] = 0.8
		target["right_shoulder"]["ry"] = 0.3
		target["left_elbow"]["rx"] = 0.6
		target["right_elbow"]["rx"] = 0.6
		target["left_wrist"]["rx"] = 0.3
		target["right_wrist"]["rx"] = 0.3

	if not on_ground:
		# ---- 空中: 抱膝 (上升) / 伸腿 (下落) ----
		if vel_y > 0.0:
			# 抱膝: 大腿向前收 (髋正), 小腿向后屈 (膝负)
			target["left_hip"]["rx"] = JUMP_TUCK
			target["right_hip"]["rx"] = JUMP_TUCK
			target["left_knee"]["rx"] = -JUMP_KNEE
			target["right_knee"]["rx"] = -JUMP_KNEE
			target["left_ankle"]["rx"] = 0.3
			target["right_ankle"]["rx"] = 0.3
		else:
			target["left_hip"]["rx"] = FALL_POSE
			target["right_hip"]["rx"] = FALL_POSE
			target["left_knee"]["rx"] = -0.4
			target["right_knee"]["rx"] = -0.4
			target["left_ankle"]["rx"] = -0.2
			target["right_ankle"]["rx"] = -0.2

	# ---- 指数平滑逼近目标姿态 (帧率无关, 消除抖动) ----
	var rate := 14.0
	for key in _JOINT_KEYS:
		var node: Node3D = rig.get(key)
		if node == null:
			continue
		var t: Dictionary = target[key]
		node.rotation.x = Motion.smooth(node.rotation.x, float(t["rx"]), rate, delta)
		node.rotation.y = Motion.smooth(node.rotation.y, float(t["ry"]), rate, delta)
		node.rotation.z = Motion.smooth(node.rotation.z, float(t["rz"]), rate, delta)
		if key == "pelvis":
			node.position.y = PELVIS_Y + float(t["pos_y"])

## 蒙皮动画驱动: 按速度/着地选剪辑, 交叉淡入淡出; 走/跑按速度缩放播放速率。
static func _animate_skinned(rig: Dictionary, state: Dictionary) -> void:
	var player: AnimationPlayer = rig.get("player")
	if player == null:
		return
	var speed: float = clampf(float(state.get("speed_norm", 0.0)), 0.0, 1.0)
	var on_ground: bool = bool(state.get("on_ground", true))
	var clip := "Idle"
	if not on_ground:
		clip = "Jump"
	elif speed >= 0.5:
		clip = "Run"
	elif speed > 0.02:
		clip = "Walk"
	if not player.has_animation(clip):
		return
	if rig.get("clip", "") != clip:
		player.play(clip, 0.15, 1.0, false)
		rig["clip"] = clip
	player.speed_scale = 0.6 + 0.8 * speed if clip in ["Walk", "Run"] else 1.0

# ---------------------------------------------------------------------------
# 材质
# ---------------------------------------------------------------------------
static func _build_materials(is_self: bool) -> Dictionary:
	var mats := {}
	mats["skin"] = _make_mat(Color(0.87, 0.68, 0.53), 0.75)           # 肤色
	var uniform_color := Color(0.35, 0.38, 0.27) if not is_self else Color(0.28, 0.33, 0.24)
	mats["uniform"] = _make_mat(uniform_color, 0.85)                    # 作战服 (橄榄绿)
	mats["uniform_dark"] = _make_mat(uniform_color.darkened(0.25), 0.85) # 袖口/裤脚
	mats["vest"] = _make_mat(Color(0.22, 0.25, 0.18), 0.8)              # 战术背心 (深橄榄)
	mats["pouch"] = _make_mat(Color(0.28, 0.30, 0.22), 0.82)            # 腰包
	mats["boot"] = _make_mat(Color(0.12, 0.10, 0.08), 0.6)              # 作战靴 (深棕黑)
	mats["glove"] = _make_mat(Color(0.15, 0.13, 0.11), 0.7)             # 手套
	mats["helmet"] = _make_mat(Color(0.25, 0.27, 0.20), 0.55)           # 头盔
	mats["strap"] = _make_mat(Color(0.18, 0.16, 0.12), 0.75)            # 装具带
	# 队伍标识: 本地=绿, 他人=蓝 (臂章)
	var team_color := Color(0.12, 0.78, 0.35) if is_self else Color(0.15, 0.45, 0.9)
	mats["team"] = _make_mat(team_color, 0.6)
	return mats

# ---------------------------------------------------------------------------
# 网格构建 helpers (每个网格都设置 material_override, 保证颜色正确)
# ---------------------------------------------------------------------------
static func _make_box_mesh(name: String, w: float, h: float, d: float, mat: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(w, h, d)
	var inst := MeshInstance3D.new()
	inst.name = name
	inst.mesh = mesh
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return inst

static func _make_cyl_mesh(name: String, radius: float, height: float, mat: Material, segs := 12) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = segs
	var inst := MeshInstance3D.new()
	inst.name = name
	inst.mesh = mesh
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return inst

static func _make_sphere_mesh(name: String, radius: float, mat: Material, segs := 12, rings := 8) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = segs
	mesh.rings = rings
	var inst := MeshInstance3D.new()
	inst.name = name
	inst.mesh = mesh
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return inst

## 躯干: 下宽上窄圆台 (腰→胸)
static func _make_torso_mesh(mat: Material) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.19
	mesh.bottom_radius = 0.16
	mesh.height = TORSO_H
	mesh.radial_segments = 12
	var inst := MeshInstance3D.new()
	inst.name = "TorsoMesh"
	inst.mesh = mesh
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return inst

## 战术背心: 前胸/后背护板 + 侧围 + 肩带
static func _make_vest(mats: Dictionary) -> Node3D:
	var vest := Node3D.new()
	vest.name = "Vest"

	var front := _make_box_mesh("VestFront", 0.30, 0.34, 0.05, mats["vest"])
	front.position = Vector3(0, 0.32, -0.13)
	vest.add_child(front)

	var back := _make_box_mesh("VestBack", 0.32, 0.36, 0.05, mats["vest"])
	back.position = Vector3(0, 0.34, 0.13)
	vest.add_child(back)

	for side in [-1.0, 1.0]:
		var side_mesh := _make_box_mesh("VestSide" + str(int(side)), 0.05, 0.30, 0.22, mats["vest"])
		side_mesh.position = Vector3(side * 0.17, 0.32, 0)
		vest.add_child(side_mesh)

		var strap := _make_box_mesh("VestStrap" + str(int(side)), 0.055, 0.035, 0.24, mats["strap"])
		strap.position = Vector3(side * 0.11, 0.50, 0)
		vest.add_child(strap)
	return vest

## 头部: 头颅 + 面部 (眼/鼻/耳) + 头盔 + 护目镜带 + 队伍臂章
static func _build_head(head: Node3D, mats: Dictionary) -> void:
	var skull := _make_sphere_mesh("Skull", HEAD_R, mats["skin"], 14, 10)
	skull.position = Vector3(0, HEAD_R, 0)
	head.add_child(skull)

	var face_mat := _make_mat(Color(0.1, 0.08, 0.06), 0.5)
	var eye_l := _make_sphere_mesh("EyeL", 0.018, face_mat, 8, 6)
	eye_l.position = Vector3(-0.045, HEAD_R + 0.02, -0.095)
	head.add_child(eye_l)
	var eye_r := _make_sphere_mesh("EyeR", 0.018, face_mat, 8, 6)
	eye_r.position = Vector3(0.045, HEAD_R + 0.02, -0.095)
	head.add_child(eye_r)

	var nose := _make_box_mesh("Nose", 0.03, 0.05, 0.04, mats["skin"])
	nose.position = Vector3(0, HEAD_R - 0.015, -0.105)
	head.add_child(nose)

	for side in [-1.0, 1.0]:
		var ear := _make_sphere_mesh("Ear" + str(int(side)), 0.025, mats["skin"], 8, 6)
		ear.position = Vector3(side * (HEAD_R - 0.01), HEAD_R, 0)
		head.add_child(ear)

	# 作战头盔 (半球 + 护目镜带)
	var helmet := _make_sphere_mesh("Helmet", HEAD_R + 0.028, mats["helmet"], 14, 8)
	helmet.position = Vector3(0, HEAD_R + 0.030, 0.012)
	helmet.scale = Vector3(1.0, 0.80, 1.05)
	head.add_child(helmet)

	var goggle_strap := _make_box_mesh("GoggleStrap", 0.245, 0.032, 0.245, mats["strap"])
	goggle_strap.position = Vector3(0, HEAD_R + 0.055, 0)
	head.add_child(goggle_strap)

	# 队伍臂章 (左上臂)
	var patch := _make_box_mesh("TeamPatch", 0.05, 0.06, 0.012, mats["team"])
	patch.position = Vector3(-0.235, 0.02, 0)
	head.add_child(patch)

## 手臂: 肩→上臂→肘→前臂→腕→手 (手套)。同时写入 rig 引用。
static func _build_arm(chest: Node3D, mats: Dictionary, side_name: String, rig: Dictionary) -> void:
	var side := -1.0 if side_name == "Left" else 1.0

	var shoulder := Node3D.new()
	shoulder.name = side_name + "Shoulder"
	shoulder.position = Vector3(side * SHOULDER_W * 0.5, TORSO_H - 0.05, 0)
	# 默认瞄准姿势: 肩上抬 (手臂向前平举, X 正旋转使 -Y 转向前方 -Z)
	shoulder.rotation = Vector3(0.8, side * 0.3, 0.0)
	chest.add_child(shoulder)
	rig[side_name.to_lower() + "_shoulder"] = shoulder

	var upper_mesh := _make_cyl_mesh(side_name + "UpperArmMesh", 0.055, UPPER_ARM_LEN, mats["uniform"], 10)
	upper_mesh.position = Vector3(0, -UPPER_ARM_LEN * 0.5, 0)
	shoulder.add_child(upper_mesh)

	var elbow := Node3D.new()
	elbow.name = side_name + "Elbow"
	elbow.position = Vector3(0, -UPPER_ARM_LEN, 0)
	# 默认瞄准姿势: 肘部弯曲 (前臂向前收)
	elbow.rotation = Vector3(0.6, 0.0, 0.0)
	shoulder.add_child(elbow)
	rig[side_name.to_lower() + "_elbow"] = elbow

	var elbow_ball := _make_sphere_mesh(side_name + "ElbowBall", 0.055, mats["uniform_dark"], 10, 8)
	elbow.add_child(elbow_ball)

	var forearm := Node3D.new()
	forearm.name = side_name + "Forearm"
	forearm.position = Vector3(0, -0.02, 0)
	elbow.add_child(forearm)

	var forearm_mesh := _make_cyl_mesh(side_name + "ForearmMesh", 0.048, FOREARM_LEN, mats["uniform"], 10)
	forearm_mesh.position = Vector3(0, -FOREARM_LEN * 0.5, 0)
	forearm.add_child(forearm_mesh)

	var wrist := Node3D.new()
	wrist.name = side_name + "Wrist"
	wrist.position = Vector3(0, -FOREARM_LEN, 0)
	# 默认瞄准姿势: 手腕定位 (手握住枪)
	wrist.rotation = Vector3(0.3, 0.0, 0.0)
	forearm.add_child(wrist)
	rig[side_name.to_lower() + "_wrist"] = wrist

	var hand := _make_box_mesh(side_name + "HandMesh", 0.07, HAND_LEN, 0.05, mats["glove"])
	hand.position = Vector3(0, -HAND_LEN * 0.5, 0)
	wrist.add_child(hand)

## 腿: 髋→大腿→膝→小腿→踝→靴。同时写入 rig 引用。
static func _build_leg(pelvis: Node3D, mats: Dictionary, side_name: String, rig: Dictionary) -> void:
	var side := -1.0 if side_name == "Left" else 1.0

	var hip := Node3D.new()
	hip.name = side_name + "Hip"
	hip.position = Vector3(side * 0.11, 0, 0)
	pelvis.add_child(hip)
	rig[side_name.to_lower() + "_hip"] = hip

	var thigh_mesh := _make_cyl_mesh(side_name + "ThighMesh", 0.075, THIGH_LEN, mats["uniform"], 10)
	thigh_mesh.position = Vector3(0, -THIGH_LEN * 0.5, 0)
	hip.add_child(thigh_mesh)

	var knee := Node3D.new()
	knee.name = side_name + "Knee"
	knee.position = Vector3(0, -THIGH_LEN, 0)
	hip.add_child(knee)
	rig[side_name.to_lower() + "_knee"] = knee

	var knee_ball := _make_sphere_mesh(side_name + "KneeBall", 0.065, mats["uniform_dark"], 10, 8)
	knee.add_child(knee_ball)

	var shin := Node3D.new()
	shin.name = side_name + "Shin"
	shin.position = Vector3(0, -0.02, 0)
	knee.add_child(shin)

	var shin_mesh := _make_cyl_mesh(side_name + "ShinMesh", 0.058, SHIN_LEN, mats["uniform"], 10)
	shin_mesh.position = Vector3(0, -SHIN_LEN * 0.5, 0)
	shin.add_child(shin_mesh)

	var ankle := Node3D.new()
	ankle.name = side_name + "Ankle"
	ankle.position = Vector3(0, -SHIN_LEN, 0)
	shin.add_child(ankle)
	rig[side_name.to_lower() + "_ankle"] = ankle

	var boot_shaft := _make_cyl_mesh(side_name + "BootShaftMesh", 0.062, FOOT_H, mats["boot"], 10)
	boot_shaft.position = Vector3(0, -FOOT_H * 0.5, 0)
	ankle.add_child(boot_shaft)

	var boot_sole := _make_box_mesh(side_name + "BootSoleMesh", 0.09, 0.05, FOOT_LEN, mats["boot"])
	boot_sole.position = Vector3(0, -FOOT_H - 0.02, -0.045)
	ankle.add_child(boot_sole)

## 武器: 加载 AK-47 GLB (缩放 0.55), 挂在右手腕, 平举胸前姿势
static func _build_gun() -> Node3D:
	var gun := Node3D.new()
	gun.name = "Gun"

	var model_path := "res://assets/weapons/ak47.glb"
	var model_loaded := false
	if ResourceLoader.exists(model_path):
		var model_res: Resource = load(model_path)
		if model_res is PackedScene:
			var packed: PackedScene = model_res
			var gun_model: Node = packed.instantiate()
			gun_model.name = "GunModel"
			gun_model.scale = Vector3(0.55, 0.55, 0.55)
			gun.add_child(gun_model)
			model_loaded = true
	if not model_loaded:
		push_warning("[skeletal_avatar] AK-47 模型未找到: " + model_path)
		var gun_mat := _make_mat(Color(0.13, 0.15, 0.19), 0.5, 0.6)
		var gun_box := _make_box_mesh("GunBox", 0.12, 0.14, 0.5, gun_mat)
		gun.add_child(gun_box)

	# 持枪姿势: 枪身正对前方, 举起在胸前
	gun.rotation = Vector3(GUN_AIM_PITCH, GUN_AIM_YAW, 0.0)
	gun.position = Vector3(0.0, GUN_RAISE_HEIGHT, -0.15)

	return gun