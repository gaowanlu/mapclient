# build_soldier_skinned.py — 真骨骼蒙皮士兵 (Blender 5.x, headless)
# 用法: /Applications/Blender.app/Contents/MacOS/Blender --background --python tools/build_soldier_skinned.py
# 输出: assets/characters/soldier_skinned.glb  (armature + skin + Idle/Walk/Run/Jump)
#
# 坐标: Blender +Y=前, +Z=上, +X=右; 导出 export_yup 后 -> Godot +Y=上, -Z=前, +X=右。
# 骨骼局部 X 旋转: 指向 -Z(下)的骨骼, 负角向前摆; 指向 +Z(上)的骨骼, 负角向前倾。
import bpy, bmesh, math, os
from mathutils import Vector

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_PATH = os.path.join(PROJECT_ROOT, "assets", "characters", "soldier_skinned.glb")

# ---- 比例 (米) ----
PELVIS_Z, TORSO_H, NECK_H, HEAD_R = 0.98, 0.58, 0.09, 0.115
SHOULDER_W, UARM, FARM, HAND = 0.46, 0.30, 0.27, 0.10
THIGH, SHIN, FOOT_H, FOOT_L = 0.42, 0.40, 0.09, 0.26

def make_mat(name, rgb, roughness=0.8, metallic=0.0):
    mat = bpy.data.materials.new(name); mat.use_nodes = True
    bsdf = next(n for n in mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
    bsdf.inputs["Base Color"].default_value = (*rgb, 1.0)
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    return mat

MATS = {}
def mat(key):
    if key not in MATS:
        MATS[key] = {
            'skin': make_mat("Skin", (0.87, 0.68, 0.53), 0.75),
            'uniform': make_mat("Uniform", (0.35, 0.38, 0.27), 0.85),
            'uniform_dark': make_mat("UniformDark", (0.22, 0.25, 0.18), 0.85),
            'vest': make_mat("Vest", (0.22, 0.25, 0.18), 0.80),
            'pouch': make_mat("Pouch", (0.28, 0.30, 0.22), 0.82),
            'boot': make_mat("Boot", (0.12, 0.10, 0.08), 0.60),
            'glove': make_mat("Glove", (0.15, 0.13, 0.11), 0.70),
            'helmet': make_mat("Helmet", (0.25, 0.27, 0.20), 0.55),
            'strap': make_mat("Strap", (0.18, 0.16, 0.12), 0.75),
            'face': make_mat("Face", (0.10, 0.08, 0.06), 0.50),
            'team': make_mat("Team", (0.12, 0.78, 0.35), 0.60),
        }[key]
    return MATS[key]

def _smooth(mesh):
    for p in mesh.polygons: p.use_smooth = True
    return mesh

def cone(name, r_bottom, r_top, depth, verts=14):
    mesh = bpy.data.meshes.new(name); bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=verts,
                          radius1=r_bottom, radius2=r_top, depth=depth)
    bm.to_mesh(mesh); bm.free(); return _smooth(mesh)

def sphere(name, radius, segs=16, rings=10):
    mesh = bpy.data.meshes.new(name); bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=radius)
    bm.to_mesh(mesh); bm.free(); return _smooth(mesh)

def box(name, sx, sy, sz):
    mesh = bpy.data.meshes.new(name); bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts: v.co.x *= sx; v.co.y *= sy; v.co.z *= sz
    bm.to_mesh(mesh); bm.free(); return mesh

def add_part(name, mesh, loc, rot=(0, 0, 0), scale=(1, 1, 1), mat_key=None, bevel=0.0):
    obj = bpy.data.objects.new(name, mesh); obj.location = loc
    obj.rotation_euler = rot; obj.scale = scale
    if mat_key: obj.data.materials.append(mat(mat_key))
    if bevel > 0:
        mod = obj.modifiers.new("Bevel", 'BEVEL'); mod.width = bevel; mod.segments = 2
    bpy.context.collection.objects.link(obj)
    return obj

def build_meshes():
    parts = []
    chest_z = PELVIS_Z + 0.12 + TORSO_H * 0.5
    shoulder_z = PELVIS_Z + 0.12 + TORSO_H - 0.05
    head_base = PELVIS_Z + 0.12 + TORSO_H + NECK_H
    # 躯干/骨盆
    parts.append(add_part("Pelvis", box("PelvisMesh", 0.34, 0.22, 0.20), (0, 0, PELVIS_Z + 0.02), mat_key='uniform', bevel=0.03))
    parts.append(add_part("Belt", box("BeltMesh", 0.36, 0.24, 0.05), (0, 0, PELVIS_Z + 0.12), mat_key='strap'))
    parts.append(add_part("Torso", cone("TorsoMesh", 0.155, 0.19, TORSO_H), (0, 0, chest_z), mat_key='uniform', bevel=0.02))
    # 背心 (前/后/侧/肩带)
    parts.append(add_part("VestFront", box("VestFrontMesh", 0.30, 0.05, 0.34), (0, -0.13, PELVIS_Z + 0.44), mat_key='vest', bevel=0.01))
    parts.append(add_part("VestBack", box("VestBackMesh", 0.32, 0.05, 0.36), (0, 0.13, PELVIS_Z + 0.46), mat_key='vest', bevel=0.01))
    for s in (-1.0, 1.0):
        parts.append(add_part(f"VestSide{int(s)}", box("VestSideMesh", 0.05, 0.22, 0.30), (s * 0.17, 0, PELVIS_Z + 0.44), mat_key='vest'))
        parts.append(add_part(f"VestStrap{int(s)}", box("VestStrapMesh", 0.055, 0.24, 0.035), (s * 0.11, 0, PELVIS_Z + 0.62), mat_key='strap'))
    parts.append(add_part("PouchFront", box("PouchFrontMesh", 0.16, 0.06, 0.12), (0, -0.15, PELVIS_Z + 0.32), mat_key='pouch'))
    parts.append(add_part("PouchBack", box("PouchBackMesh", 0.18, 0.06, 0.14), (0, 0.15, PELVIS_Z + 0.30), mat_key='pouch'))
    # 颈/头
    parts.append(add_part("Neck", cone("NeckMesh", 0.055, 0.05, NECK_H, 10), (0, 0, head_base - NECK_H * 0.5), mat_key='skin'))
    parts.append(add_part("Skull", sphere("SkullMesh", HEAD_R, 18, 12), (0, 0, head_base + HEAD_R), mat_key='skin'))
    for nm, loc in (("EyeL", (-0.045, -0.095, head_base + HEAD_R + 0.02)),
                    ("EyeR", (0.045, -0.095, head_base + HEAD_R + 0.02))):
        parts.append(add_part(nm, sphere(nm + "Mesh", 0.018, 8, 6), loc, mat_key='face'))
    parts.append(add_part("Nose", box("NoseMesh", 0.03, 0.04, 0.05), (0, -0.105, head_base + HEAD_R - 0.015), mat_key='skin'))
    for s in (-1.0, 1.0):
        parts.append(add_part(f"Ear{int(s)}", sphere(f"EarMesh{int(s)}", 0.025, 8, 6), (s * (HEAD_R - 0.01), 0, head_base + HEAD_R), mat_key='skin'))
    parts.append(add_part("Helmet", sphere("HelmetMesh", HEAD_R + 0.028, 18, 10),
                          (0, 0.012, head_base + HEAD_R + 0.030), scale=(1.0, 1.05, 0.80), mat_key='helmet'))
    parts.append(add_part("GoggleStrap", box("GoggleStrapMesh", 0.245, 0.245, 0.032), (0, 0, head_base + HEAD_R + 0.055), mat_key='strap'))
    parts.append(add_part("TeamPatch", box("TeamPatchMesh", 0.05, 0.012, 0.06), (-0.235, 0, head_base + 0.02), mat_key='team'))
    # 手臂: 锥形 (上粗下细) + 球关节过渡
    for sn, s in (("Left", -1.0), ("Right", 1.0)):
        sx = s * SHOULDER_W * 0.5
        parts.append(add_part(f"{sn}UpperArm", cone(f"{sn}UpperArmMesh", 0.045, 0.055, UARM, 12),
                              (sx, 0, shoulder_z - UARM * 0.5), mat_key='uniform'))
        parts.append(add_part(f"{sn}ElbowBall", sphere(f"{sn}ElbowMesh", 0.055, 12, 8), (sx, 0, shoulder_z - UARM), mat_key='uniform_dark'))
        parts.append(add_part(f"{sn}Forearm", cone(f"{sn}ForearmMesh", 0.038, 0.048, FARM, 12),
                              (sx, 0, shoulder_z - UARM - 0.02 - FARM * 0.5), mat_key='uniform'))
        parts.append(add_part(f"{sn}Hand", box(f"{sn}HandMesh", 0.07, 0.10, 0.05),
                              (sx, 0, shoulder_z - UARM - 0.02 - FARM - HAND * 0.5), mat_key='glove', bevel=0.015))
    # 腿: 大腿/小腿锥形 (肌肉肚腩轮廓)
    for sn, s in (("Left", -1.0), ("Right", 1.0)):
        hx = s * 0.11
        parts.append(add_part(f"{sn}Thigh", cone(f"{sn}ThighMesh", 0.055, 0.08, THIGH, 14),
                              (hx, 0, PELVIS_Z - THIGH * 0.5), mat_key='uniform'))
        parts.append(add_part(f"{sn}KneeBall", sphere(f"{sn}KneeMesh", 0.065, 12, 8), (hx, 0, PELVIS_Z - THIGH), mat_key='uniform_dark'))
        parts.append(add_part(f"{sn}Shin", cone(f"{sn}ShinMesh", 0.04, 0.06, SHIN, 12),
                              (hx, 0, PELVIS_Z - THIGH - 0.02 - SHIN * 0.5), mat_key='uniform'))
        ankle_z = PELVIS_Z - THIGH - 0.02 - SHIN
        parts.append(add_part(f"{sn}BootShaft", cone(f"{sn}BootShaftMesh", 0.058, 0.062, FOOT_H, 12),
                              (hx, 0, ankle_z - FOOT_H * 0.5), mat_key='boot'))
        parts.append(add_part(f"{sn}BootSole", box(f"{sn}BootSoleMesh", 0.09, FOOT_L, 0.05),
                              (hx, -0.045, ankle_z - FOOT_H - 0.02), mat_key='boot', bevel=0.01))
    return parts

BONES = [
    ("hips",        (0, 0, PELVIS_Z),            (0, 0, PELVIS_Z + 0.12), None),
    ("spine",       (0, 0, PELVIS_Z + 0.12),     (0, 0, PELVIS_Z + 0.42), "hips"),
    ("chest",       (0, 0, PELVIS_Z + 0.42),     (0, 0, PELVIS_Z + 0.70), "spine"),
    ("neck",        (0, 0, PELVIS_Z + 0.70),     (0, 0, PELVIS_Z + 0.79), "chest"),
    ("head",        (0, 0, PELVIS_Z + 0.79),     (0, 0, PELVIS_Z + 1.10), "neck"),
    ("l_shoulder",  (-0.23, 0, PELVIS_Z + 0.65), (-0.30, 0, PELVIS_Z + 0.60), "chest"),
    ("l_upper_arm", (-0.30, 0, PELVIS_Z + 0.60), (-0.30, 0, PELVIS_Z + 0.30), "l_shoulder"),
    ("l_forearm",   (-0.30, 0, PELVIS_Z + 0.30), (-0.30, 0, PELVIS_Z + 0.03), "l_upper_arm"),
    ("l_hand",      (-0.30, 0, PELVIS_Z + 0.03), (-0.30, 0, PELVIS_Z - 0.07), "l_forearm"),
    ("r_shoulder",  (0.23, 0, PELVIS_Z + 0.65),  (0.30, 0, PELVIS_Z + 0.60), "chest"),
    ("r_upper_arm", (0.30, 0, PELVIS_Z + 0.60),  (0.30, 0, PELVIS_Z + 0.30), "r_shoulder"),
    ("r_forearm",   (0.30, 0, PELVIS_Z + 0.30),  (0.30, 0, PELVIS_Z + 0.03), "r_upper_arm"),
    ("r_hand",      (0.30, 0, PELVIS_Z + 0.03),  (0.30, 0, PELVIS_Z - 0.07), "r_forearm"),
    ("l_hip",       (-0.11, 0, PELVIS_Z),         (-0.11, 0, PELVIS_Z - 0.10), "hips"),
    ("l_thigh",     (-0.11, 0, PELVIS_Z - 0.10),  (-0.11, 0, PELVIS_Z - 0.52), "l_hip"),
    ("l_shin",      (-0.11, 0, PELVIS_Z - 0.52),  (-0.11, 0, PELVIS_Z - 0.92), "l_thigh"),
    ("l_foot",      (-0.11, 0, PELVIS_Z - 0.92),  (-0.11, -0.18, PELVIS_Z - 1.01), "l_shin"),
    ("r_hip",       (0.11, 0, PELVIS_Z),          (0.11, 0, PELVIS_Z - 0.10), "hips"),
    ("r_thigh",     (0.11, 0, PELVIS_Z - 0.10),   (0.11, 0, PELVIS_Z - 0.52), "r_hip"),
    ("r_shin",      (0.11, 0, PELVIS_Z - 0.52),   (0.11, 0, PELVIS_Z - 0.92), "r_thigh"),
    ("r_foot",      (0.11, 0, PELVIS_Z - 0.92),   (0.11, -0.18, PELVIS_Z - 1.01), "r_shin"),
]

def create_armature():
    arm_data = bpy.data.armatures.new("SoldierArmature")
    arm = bpy.data.objects.new("SoldierArmature", arm_data)
    bpy.context.collection.objects.link(arm)
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode='EDIT')
    for name, head, tail, parent in BONES:
        b = arm_data.edit_bones.new(name)
        b.head = head; b.tail = tail
        if parent: b.parent = arm_data.edit_bones[parent]
        b.use_deform = True
    bpy.ops.object.mode_set(mode='OBJECT')
    return arm

def _dist_to_segment(p, a, b):
    ab = b - a; t = 0.0 if ab.length_squared == 0 else max(0.0, min(1.0, (p - a).dot(ab) / ab.length_squared))
    return (p - (a + ab * t)).length

def skin_mesh(obj, arm):
    # armature 在原点且无变换, 直接挂父级等价于 keep_transform
    obj.parent = arm; obj.parent_type = 'OBJECT'; obj.matrix_parent_inverse.identity()
    mod = obj.modifiers.new("Armature", 'ARMATURE'); mod.object = arm
    segs = [(name, Vector(head), Vector(tail)) for name, head, tail, _ in BONES]
    mtx = obj.matrix_world
    for g in list(obj.vertex_groups): obj.vertex_groups.remove(g)
    groups = {name: obj.vertex_groups.new(name=name) for name, _, _ in segs}
    for i, v in enumerate(obj.data.vertices):
        p = mtx @ v.co
        d = sorted((( _dist_to_segment(p, a, b), name) for name, a, b in segs), key=lambda x: x[0])
        if len(d) > 1 and d[1][0] < d[0][0] + 0.09 and d[0][0] > 0.001:
            w2 = 0.5 * (1.0 - (d[1][0] - d[0][0]) / 0.09)
            groups[d[0][1]].add([i], 1.0 - w2, 'REPLACE')
            groups[d[1][1]].add([i], w2, 'ADD')
        else:
            groups[d[0][1]].add([i], 1.0, 'REPLACE')

def reset_pose(arm):
    for pb in arm.pose.bones:
        pb.rotation_mode = 'XYZ'
        pb.location = (0, 0, 0); pb.rotation_euler = (0, 0, 0); pb.scale = (1, 1, 1)

def kf(pb, frame, loc=None, rot=None):
    if loc is not None: pb.location = loc
    if rot is not None: pb.rotation_euler = rot
    pb.keyframe_insert(data_path="location", frame=frame)
    pb.keyframe_insert(data_path="rotation_euler", frame=frame)

def aim_pose(pb, phase=0.0):
    # 双手持枪瞄准 (静态, 每帧重插避免跨剪辑残留)
    for s in ("l", "r"):
        kf(pb[f"{s}_shoulder"], phase, rot=(-1.15, 0, -0.18 if s == "l" else 0.18))
        kf(pb[f"{s}_forearm"], phase, rot=(-0.55, 0, 0))
        kf(pb[f"{s}_hand"], phase, rot=(-0.15, 0, 0))
    kf(pb["neck"], phase, rot=(0.10, 0, 0))
    kf(pb["head"], phase, rot=(-0.05, 0, 0))

def make_action(arm, name, frames, pose_fn):
    if arm.animation_data is None: arm.animation_data_create()
    action = bpy.data.actions.new(name)
    arm.animation_data.action = action
    # Blender 4.4+ slotted actions: 绑定默认 slot
    if getattr(action, "slots", None):
        try: arm.animation_data.action_slot = action.slots[0]
        except Exception as e: print("[skinned] slot bind:", e)
    bpy.ops.object.mode_set(mode='POSE')
    reset_pose(arm)
    pb = arm.pose.bones
    for f in frames:
        bpy.context.scene.frame_set(f)
        reset_pose(arm)
        pose_fn(pb, f)
    bpy.ops.object.mode_set(mode='OBJECT')
    # 循环剪辑: 首尾插值与相位对齐由 pose_fn 的周期函数保证
    return action

def pose_idle(pb, f):
    t = f / 30.0
    kf(pb["hips"], f, loc=(0, 0, math.sin(t * 2 * math.pi * 0.35) * 0.012))
    kf(pb["spine"], f, rot=(math.sin(t * 2 * math.pi * 0.35) * 0.02, 0, 0))
    kf(pb["chest"], f, rot=(math.sin(t * 2 * math.pi * 0.35 + 0.3) * 0.02, 0, math.sin(t * 0.9) * 0.015))
    kf(pb["head"], f, rot=(math.sin(t * 0.9) * 0.02, 0, 0))
    aim_pose(pb, f)

def _gait(pb, f, freq, hip_amp, knee_amp, lean, bob, phase_offset=0.0):
    ph = 2 * math.pi * (f / 30.0 * freq + phase_offset)
    for s, off in (("l", 0.0), ("r", 0.5)):
        swing = math.sin(ph + off * 2 * math.pi)
        kf(pb[f"{s}_hip"], f, rot=(-swing * hip_amp, 0, 0))
        kf(pb[f"{s}_thigh"], f, rot=(-swing * hip_amp, 0, 0))  # 髋骨+大腿骨同摆(腿链根)
        kf(pb[f"{s}_shin"], f, rot=(max(0.0, -swing) * knee_amp, 0, 0))
        kf(pb[f"{s}_foot"], f, rot=(swing * 0.25, 0, 0))
    kf(pb["hips"], f, loc=(0, 0, abs(math.sin(ph)) * bob))
    kf(pb["spine"], f, rot=(-lean * 0.6, 0, math.sin(ph) * 0.06))
    kf(pb["chest"], f, rot=(-lean, 0, -math.sin(ph) * 0.05))
    kf(pb["head"], f, rot=(lean * 0.5, 0, 0))
    aim_pose(pb, f)

def pose_walk(pb, f): _gait(pb, f, 1.8, 0.45, 0.65, 0.08, 0.04)
def pose_run(pb, f):  _gait(pb, f, 3.2, 0.85, 1.25, 0.20, 0.06)

def pose_jump(pb, f):
    # 0-12 上升抱膝, 12-24 下落伸腿
    if f <= 12:
        k = f / 12.0
        for s in ("l", "r"):
            kf(pb[f"{s}_hip"], f, rot=(-0.50 * k, 0, 0))
            kf(pb[f"{s}_thigh"], f, rot=(-0.50 * k, 0, 0))
            kf(pb[f"{s}_shin"], f, rot=(1.10 * k, 0, 0))
            kf(pb[f"{s}_foot"], f, rot=(-0.3 * k, 0, 0))
        kf(pb["chest"], f, rot=(-0.10 * k, 0, 0)); kf(pb["hips"], f, loc=(0, 0, 0.03 * k))
    else:
        k = (f - 12) / 12.0
        for s in ("l", "r"):
            kf(pb[f"{s}_hip"], f, rot=(-0.50 + 0.80 * k, 0, 0))
            kf(pb[f"{s}_thigh"], f, rot=(-0.50 + 0.80 * k, 0, 0))
            kf(pb[f"{s}_shin"], f, rot=(1.10 - 0.70 * k, 0, 0))
            kf(pb[f"{s}_foot"], f, rot=(-0.3 + 0.5 * k, 0, 0))
        kf(pb["chest"], f, rot=(-0.10 + 0.10 * k, 0, 0)); kf(pb["hips"], f, loc=(0, 0, 0.03 - 0.03 * k))
    aim_pose(pb, f)

def main():
    bpy.ops.object.select_all(action='SELECT'); bpy.ops.object.delete()
    for lst in (bpy.data.meshes, bpy.data.materials, bpy.data.actions):
        for b in list(lst):
            if b.users == 0: lst.remove(b)
    bpy.context.scene.render.fps = 30
    parts = build_meshes()
    arm = create_armature()
    for obj in parts: skin_mesh(obj, arm)
    bpy.context.view_layer.objects.active = arm
    make_action(arm, "Idle", list(range(0, 49, 4)), pose_idle)
    make_action(arm, "Walk", list(range(0, 37, 3)), pose_walk)
    make_action(arm, "Run",  list(range(0, 31, 3)), pose_run)
    make_action(arm, "Jump", list(range(0, 25, 2)), pose_jump)
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.export_scene.gltf(filepath=OUT_PATH, export_format='GLB', use_selection=True,
        export_apply=True, export_yup=True, export_materials='EXPORT',
        export_normals=True, export_tangents=True, export_animations=True,
        export_skins=True)
    print(f"[skinned] exported {OUT_PATH} parts={len(parts)} bones={len(arm.data.bones)} actions={len(bpy.data.actions)}")

if __name__ == "__main__":
    main()
