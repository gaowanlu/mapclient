# build_soldier.py — 程序化构建写实士兵角色模型 + 骨骼动画
# 用法: /Applications/Blender.app/Contents/MacOS/Blender --background --python build_soldier.py
# 输出: assets/characters/soldier.glb
#
# 坐标约定 (匹配 Godot/glTF 的 Y-up 右手系):
#   glTF/Godot: +X=右, +Y=上, +Z=后 (-Z=前)
#   Blender 导出器把 Blender 的 +Y 映射到 glTF 的 -Z
#   所以在本脚本里: +Y=前, +Z=上, +X=右
#   即: 在 Blender 里沿 +Y 建角色 (前), 导出后角色朝 glTF 的 -Z (Godot 的前)

import bpy
import bmesh
import math
import os
from mathutils import Vector, Matrix

# ---------------------------------------------------------------------------
# 路径
# ---------------------------------------------------------------------------
PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(PROJECT_ROOT, "assets", "characters")
os.makedirs(OUT_DIR, exist_ok=True)
OUT_PATH = os.path.join(OUT_DIR, "soldier.glb")

# ---------------------------------------------------------------------------
# 材质 (PBR, 导出到 glTF)
# ---------------------------------------------------------------------------
def make_mat(name, base_color, metallic=0.0, roughness=0.5):
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = None
    for n in nt.nodes:
        if n.type == 'BSDF_PRINCIPLED':
            bsdf = n
            break
    if bsdf is None:
        bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (*base_color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    mat.diffuse_color = (*base_color, 1.0)
    return mat

# 调色板 (参考现代士兵: 橄榄绿作战服 + 战术背心 + 护具)
COLOR_SKIN      = (0.87, 0.68, 0.53)   # 肤色
COLOR_UNIFORM  = (0.35, 0.38, 0.27)   # 作战服 (橄榄绿)
COLOR_UNIFORM_DK = (0.22, 0.25, 0.18) # 深色作战服 (袖口/裤脚)
COLOR_VEST     = (0.22, 0.25, 0.18)   # 战术背心 (深橄榄)
COLOR_POUCH    = (0.28, 0.30, 0.22)   # 腰包
COLOR_BOOT     = (0.12, 0.10, 0.08)   # 作战靴 (深棕黑)
COLOR_GLOVE   = (0.15, 0.13, 0.11)   # 手套
COLOR_HELMET  = (0.25, 0.27, 0.20)   # 头盔
COLOR_STRAP   = (0.18, 0.16, 0.12)   # 装具带
COLOR_TEAM    = (0.12, 0.78, 0.35)   # 队伍标识 (绿)

_mats = {}
def get_mats():
    if not _mats:
        _mats['skin'] = make_mat("Skin", COLOR_SKIN, metallic=0.0, roughness=0.75)
        _mats['uniform'] = make_mat("Uniform", COLOR_UNIFORM, metallic=0.0, roughness=0.85)
        _mats['uniform_dark'] = make_mat("UniformDark", COLOR_UNIFORM_DK, metallic=0.0, roughness=0.85)
        _mats['vest'] = make_mat("Vest", COLOR_VEST, metallic=0.0, roughness=0.8)
        _mats['pouch'] = make_mat("Pouch", COLOR_POUCH, metallic=0.0, roughness=0.82)
        _mats['boot'] = make_mat("Boot", COLOR_BOOT, metallic=0.0, roughness=0.6)
        _mats['glove'] = make_mat("Glove", COLOR_GLOVE, metallic=0.0, roughness=0.7)
        _mats['helmet'] = make_mat("Helmet", COLOR_HELMET, metallic=0.0, roughness=0.55)
        _mats['strap'] = make_mat("Strap", COLOR_STRAP, metallic=0.0, roughness=0.75)
        _mats['team'] = make_mat("Team", COLOR_TEAM, metallic=0.0, roughness=0.6)
    return _mats

# ---------------------------------------------------------------------------
# 网格构建 helpers
# 本脚本坐标: +X=右, +Y=前, +Z=上
# ---------------------------------------------------------------------------
def box_mesh(name, sx, sy, sz):
    """创建轴对齐长方体 mesh, 尺寸 (sx, sy, sz), 中心在原点."""
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co.x *= sx
        v.co.y *= sy
        v.co.z *= sz
    bm.to_mesh(mesh)
    bm.free()
    return mesh

def cyl_mesh(name, radius, depth, verts=12):
    """创建圆柱 mesh, 轴沿 Z."""
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False,
                          segments=verts, radius1=radius, radius2=radius,
                          depth=depth)
    bm.to_mesh(mesh)
    bm.free()
    return mesh

def sphere_mesh(name, radius, segs=12, rings=8):
    """创建球体 mesh."""
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=radius)
    bm.to_mesh(mesh)
    bm.free()
    return mesh

def add_part(name, mesh, loc, rot=(0, 0, 0), mat=None):
    """创建对象, 设置 mesh/位置/旋转/材质."""
    obj = bpy.data.objects.new(name, mesh)
    obj.location = loc
    obj.rotation_euler = rot
    if mat:
        obj.data.materials.append(mat)
    return obj

# ---------------------------------------------------------------------------
# 人体比例 (米, 参考成年男性士兵)
# ---------------------------------------------------------------------------
PELVIS_Y = 0.98          # 骨盆高度
TORSO_H = 0.58           # 躯干高度
NECK_H = 0.09            # 颈高
HEAD_R = 0.115           # 头部半径
SHOULDER_W = 0.46        # 肩宽
UPPER_ARM_LEN = 0.30     # 上臂长
FOREARM_LEN = 0.27       # 前臂长
HAND_LEN = 0.10          # 手长
THIGH_LEN = 0.42         # 大腿长
SHIN_LEN = 0.40          # 小腿长
FOOT_H = 0.09            # 靴高
FOOT_LEN = 0.26          # 靴长

# ---------------------------------------------------------------------------
# 构建士兵模型
# ---------------------------------------------------------------------------
def build_soldier():
    mats = get_mats()
    parts = []

    # === 骨盆/腰部 ===
    pelvis_mesh = box_mesh("PelvisMesh", 0.34, 0.22, 0.20)
    pelvis = add_part("Pelvis", pelvis_mesh, (0, 0, PELVIS_Y + 0.02), mat=mats['uniform'])
    parts.append(pelvis)

    belt_mesh = box_mesh("BeltMesh", 0.36, 0.24, 0.05)
    belt = add_part("Belt", belt_mesh, (0, 0, PELVIS_Y + 0.12), mat=mats['strap'])
    parts.append(belt)

    # === 胸廓 ===
    torso_mesh = cyl_mesh("TorsoMesh", 0.19, TORSO_H, verts=12)
    torso = add_part("Torso", torso_mesh, (0, 0, PELVIS_Y + 0.12 + TORSO_H * 0.5), mat=mats['uniform'])
    parts.append(torso)

    # === 战术背心 ===
    vest_front = box_mesh("VestFront", 0.30, 0.05, 0.34)
    vest_front_obj = add_part("VestFront", vest_front, (0, -0.13, PELVIS_Y + 0.12 + 0.32), mat=mats['vest'])
    parts.append(vest_front_obj)

    vest_back = box_mesh("VestBack", 0.32, 0.05, 0.36)
    vest_back_obj = add_part("VestBack", vest_back, (0, 0.13, PELVIS_Y + 0.12 + 0.34), mat=mats['vest'])
    parts.append(vest_back_obj)

    for side in [-1.0, 1.0]:
        side_mesh = box_mesh(f"VestSide{int(side)}", 0.05, 0.22, 0.30)
        side_obj = add_part(f"VestSide{int(side)}", side_mesh, (side * 0.17, 0, PELVIS_Y + 0.12 + 0.32), mat=mats['vest'])
        parts.append(side_obj)

        # 肩带
        strap_mesh = box_mesh(f"VestStrap{int(side)}", 0.055, 0.24, 0.035)
        strap_obj = add_part(f"VestStrap{int(side)}", strap_mesh, (side * 0.11, 0, PELVIS_Y + 0.12 + 0.50), mat=mats['strap'])
        parts.append(strap_obj)

    # === 腰包 ===
    pouch_front = box_mesh("PouchFrontMesh", 0.16, 0.06, 0.12)
    pouch_front_obj = add_part("PouchFrontMesh", pouch_front, (0, -0.15, PELVIS_Y + 0.12 + 0.20), mat=mats['pouch'])
    parts.append(pouch_front_obj)

    pouch_back = box_mesh("PouchBackMesh", 0.18, 0.06, 0.14)
    pouch_back_obj = add_part("PouchBackMesh", pouch_back, (0, 0.15, PELVIS_Y + 0.12 + 0.18), mat=mats['pouch'])
    parts.append(pouch_back_obj)

    # === 颈/头 ===
    neck_mesh = cyl_mesh("NeckMesh", 0.055, NECK_H, verts=10)
    neck = add_part("Neck", neck_mesh, (0, 0, PELVIS_Y + 0.12 + TORSO_H + NECK_H * 0.5), mat=mats['skin'])
    parts.append(neck)

    head_y = PELVIS_Y + 0.12 + TORSO_H + NECK_H
    skull = sphere_mesh("Skull", HEAD_R, segs=14, rings=10)
    skull_obj = add_part("Skull", skull, (0, 0, head_y + HEAD_R), mat=mats['skin'])
    parts.append(skull_obj)

    # 面部 (眼/鼻/耳)
    face_mat = make_mat("Face", (0.1, 0.08, 0.06), metallic=0.0, roughness=0.5)
    eye_l = sphere_mesh("EyeL", 0.018, segs=8, rings=6)
    eye_l_obj = add_part("EyeL", eye_l, (-0.045, -0.095, head_y + HEAD_R + 0.02), mat=face_mat)
    parts.append(eye_l_obj)

    eye_r = sphere_mesh("EyeR", 0.018, segs=8, rings=6)
    eye_r_obj = add_part("EyeR", eye_r, (0.045, -0.095, head_y + HEAD_R + 0.02), mat=face_mat)
    parts.append(eye_r_obj)

    nose = box_mesh("Nose", 0.03, 0.04, 0.05)
    nose_obj = add_part("Nose", nose, (0, -0.105, head_y + HEAD_R - 0.015), mat=mats['skin'])
    parts.append(nose_obj)

    for side in [-1.0, 1.0]:
        ear = sphere_mesh(f"Ear{int(side)}", 0.025, segs=8, rings=6)
        ear_obj = add_part(f"Ear{int(side)}", ear, (side * (HEAD_R - 0.01), 0, head_y + HEAD_R), mat=mats['skin'])
        parts.append(ear_obj)

    # 作战头盔
    helmet = sphere_mesh("Helmet", HEAD_R + 0.028, segs=14, rings=8)
    helmet_obj = add_part("Helmet", helmet, (0, 0.012, head_y + HEAD_R + 0.030), mat=mats['helmet'])
    helmet_obj.scale = (1.0, 1.05, 0.80)
    parts.append(helmet_obj)

    goggle_strap = box_mesh("GoggleStrap", 0.245, 0.245, 0.032)
    goggle_strap_obj = add_part("GoggleStrap", goggle_strap, (0, 0, head_y + HEAD_R + 0.055), mat=mats['strap'])
    parts.append(goggle_strap_obj)

    # 队伍臂章
    patch = box_mesh("TeamPatch", 0.05, 0.012, 0.06)
    patch_obj = add_part("TeamPatch", patch, (-0.235, 0, head_y + 0.02), mat=mats['team'])
    parts.append(patch_obj)

    # === 手臂 (肩→肘→腕→手) ===
    for side_name, side in [("Left", -1.0), ("Right", 1.0)]:
        # 肩
        shoulder_x = side * SHOULDER_W * 0.5
        shoulder_z = PELVIS_Y + 0.12 + TORSO_H - 0.05

        # 上臂
        upper_mesh = cyl_mesh(f"{side_name}UpperArmMesh", 0.055, UPPER_ARM_LEN, verts=10)
        upper_obj = add_part(f"{side_name}UpperArmMesh", upper_mesh, 
                            (shoulder_x, 0, shoulder_z - UPPER_ARM_LEN * 0.5), 
                            rot=(0, 0, side * 0.3), mat=mats['uniform'])
        parts.append(upper_obj)

        # 肘
        elbow_z = shoulder_z - UPPER_ARM_LEN
        elbow_ball = sphere_mesh(f"{side_name}ElbowBall", 0.055, segs=10, rings=8)
        elbow_obj = add_part(f"{side_name}ElbowBall", elbow_ball, (shoulder_x, 0, elbow_z), mat=mats['uniform_dark'])
        parts.append(elbow_obj)

        # 前臂
        forearm_mesh = cyl_mesh(f"{side_name}ForearmMesh", 0.048, FOREARM_LEN, verts=10)
        forearm_obj = add_part(f"{side_name}ForearmMesh", forearm_mesh,
                              (shoulder_x, 0, elbow_z - 0.02 - FOREARM_LEN * 0.5),
                              rot=(0, 0, side * 0.3), mat=mats['uniform'])
        parts.append(forearm_obj)

        # 腕
        wrist_z = elbow_z - 0.02 - FOREARM_LEN
        wrist_mesh = cyl_mesh(f"{side_name}WristMesh", 0.045, 0.05, verts=8)
        wrist_obj = add_part(f"{side_name}WristMesh", wrist_mesh, (shoulder_x, 0, wrist_z - 0.025), mat=mats['glove'])
        parts.append(wrist_obj)

        # 手
        hand_mesh = box_mesh(f"{side_name}HandMesh", 0.07, 0.05, HAND_LEN)
        hand_obj = add_part(f"{side_name}HandMesh", hand_mesh, (shoulder_x, 0, wrist_z - 0.02 - HAND_LEN * 0.5), mat=mats['glove'])
        parts.append(hand_obj)

    # === 腿 (髋→膝→踝→靴) ===
    for side_name, side in [("Left", -1.0), ("Right", 1.0)]:
        # 髋
        hip_x = side * 0.11
        hip_z = PELVIS_Y

        # 大腿
        thigh_mesh = cyl_mesh(f"{side_name}ThighMesh", 0.075, THIGH_LEN, verts=10)
        thigh_obj = add_part(f"{side_name}ThighMesh", thigh_mesh,
                            (hip_x, 0, hip_z - THIGH_LEN * 0.5), mat=mats['uniform'])
        parts.append(thigh_obj)

        # 膝
        knee_z = hip_z - THIGH_LEN
        knee_ball = sphere_mesh(f"{side_name}KneeBall", 0.065, segs=10, rings=8)
        knee_obj = add_part(f"{side_name}KneeBall", knee_ball, (hip_x, 0, knee_z), mat=mats['uniform_dark'])
        parts.append(knee_obj)

        # 小腿
        shin_mesh = cyl_mesh(f"{side_name}ShinMesh", 0.058, SHIN_LEN, verts=10)
        shin_obj = add_part(f"{side_name}ShinMesh", shin_mesh,
                           (hip_x, 0, knee_z - 0.02 - SHIN_LEN * 0.5), mat=mats['uniform'])
        parts.append(shin_obj)

        # 踝
        ankle_z = knee_z - 0.02 - SHIN_LEN

        # 靴筒
        boot_shaft = cyl_mesh(f"{side_name}BootShaftMesh", 0.062, FOOT_H, verts=10)
        boot_shaft_obj = add_part(f"{side_name}BootShaftMesh", boot_shaft, (hip_x, 0, ankle_z - FOOT_H * 0.5), mat=mats['boot'])
        parts.append(boot_shaft_obj)

        # 靴底
        boot_sole = box_mesh(f"{side_name}BootSoleMesh", 0.09, FOOT_LEN, 0.05)
        boot_sole_obj = add_part(f"{side_name}BootSoleMesh", boot_sole, (hip_x, -0.045, ankle_z - FOOT_H - 0.02), mat=mats['boot'])
        parts.append(boot_sole_obj)

    return parts

# ---------------------------------------------------------------------------
# 骨骼动画系统
# ---------------------------------------------------------------------------
def create_armature():
    """创建角色骨骼."""
    bpy.ops.object.armature_add(enter_editmode=True, location=(0, 0, 0))
    armature = bpy.context.active_object
    armature.name = "SoldierArmature"
    
    # 进入编辑模式, 清理默认骨骼
    bpy.ops.armature.select_all(action='SELECT')
    bpy.ops.armature.delete()
    
    # 创建骨骼层级
    bones = {}
    
    # 根骨骼 (骨盆)
    bone = armature.data.edit_bones.new("Pelvis")
    bone.head = (0, 0, PELVIS_Y)
    bone.tail = (0, 0, PELVIS_Y + 0.2)
    bones['pelvis'] = bone
    
    # 脊柱
    bone = armature.data.edit_bones.new("Spine")
    bone.head = (0, 0, PELVIS_Y + 0.2)
    bone.tail = (0, 0, PELVIS_Y + 0.4)
    bone.parent = bones['pelvis']
    bones['spine'] = bone
    
    # 胸廓
    bone = armature.data.edit_bones.new("Chest")
    bone.head = (0, 0, PELVIS_Y + 0.4)
    bone.tail = (0, 0, PELVIS_Y + 0.7)
    bone.parent = bones['spine']
    bones['chest'] = bone
    
    # 颈
    bone = armature.data.edit_bones.new("Neck")
    bone.head = (0, 0, PELVIS_Y + 0.7)
    bone.tail = (0, 0, PELVIS_Y + 0.79)
    bone.parent = bones['chest']
    bones['neck'] = bone
    
    # 头
    bone = armature.data.edit_bones.new("Head")
    bone.head = (0, 0, PELVIS_Y + 0.79)
    bone.tail = (0, 0, PELVIS_Y + 1.1)
    bone.parent = bones['neck']
    bones['head'] = bone
    
    # 手臂 (左/右)
    for side_name, side in [("Left", -1.0), ("Right", 1.0)]:
        # 肩
        shoulder_x = side * SHOULDER_W * 0.5
        shoulder_z = PELVIS_Y + 0.12 + TORSO_H - 0.05
        
        bone = armature.data.edit_bones.new(f"{side_name}Shoulder")
        bone.head = (shoulder_x, 0, shoulder_z)
        bone.tail = (shoulder_x, 0, shoulder_z - 0.1)
        bone.parent = bones['chest']
        bones[f'{side_name.lower()}_shoulder'] = bone
        
        # 上臂
        bone = armature.data.edit_bones.new(f"{side_name}UpperArm")
        bone.head = (shoulder_x, 0, shoulder_z - 0.1)
        bone.tail = (shoulder_x, 0, shoulder_z - 0.4)
        bone.parent = bones[f'{side_name.lower()}_shoulder']
        bones[f'{side_name.lower()}_upper_arm'] = bone
        
        # 前臂
        bone = armature.data.edit_bones.new(f"{side_name}Forearm")
        bone.head = (shoulder_x, 0, shoulder_z - 0.4)
        bone.tail = (shoulder_x, 0, shoulder_z - 0.67)
        bone.parent = bones[f'{side_name.lower()}_upper_arm']
        bones[f'{side_name.lower()}_forearm'] = bone
        
        # 手
        bone = armature.data.edit_bones.new(f"{side_name}Hand")
        bone.head = (shoulder_x, 0, shoulder_z - 0.67)
        bone.tail = (shoulder_x, 0, shoulder_z - 0.77)
        bone.parent = bones[f'{side_name.lower()}_forearm']
        bones[f'{side_name.lower()}_hand'] = bone
    
    # 腿 (左/右)
    for side_name, side in [("Left", -1.0), ("Right", 1.0)]:
        # 髋
        hip_x = side * 0.11
        hip_z = PELVIS_Y
        
        bone = armature.data.edit_bones.new(f"{side_name}Hip")
        bone.head = (hip_x, 0, hip_z)
        bone.tail = (hip_x, 0, hip_z - 0.1)
        bone.parent = bones['pelvis']
        bones[f'{side_name.lower()}_hip'] = bone
        
        # 大腿
        bone = armature.data.edit_bones.new(f"{side_name}Thigh")
        bone.head = (hip_x, 0, hip_z - 0.1)
        bone.tail = (hip_x, 0, hip_z - 0.52)
        bone.parent = bones[f'{side_name.lower()}_hip']
        bones[f'{side_name.lower()}_thigh'] = bone
        
        # 小腿
        bone = armature.data.edit_bones.new(f"{side_name}Shin")
        bone.head = (hip_x, 0, hip_z - 0.52)
        bone.tail = (hip_x, 0, hip_z - 0.92)
        bone.parent = bones[f'{side_name.lower()}_thigh']
        bones[f'{side_name.lower()}_shin'] = bone
        
        # 踝
        bone = armature.data.edit_bones.new(f"{side_name}Ankle")
        bone.head = (hip_x, 0, hip_z - 0.92)
        bone.tail = (hip_x, 0, hip_z - 1.01)
        bone.parent = bones[f'{side_name.lower()}_shin']
        bones[f'{side_name.lower()}_ankle'] = bone
    
    # 退出编辑模式
    bpy.ops.object.mode_set(mode='OBJECT')
    
    return armature, bones

def bind_mesh_to_armature(mesh_obj, armature):
    """将网格绑定到骨骼."""
    # 设置父级为骨骼
    mesh_obj.parent = armature
    
    # 添加骨骼修改器
    armature_mod = mesh_obj.modifiers.new(name="Armature", type='ARMATURE')
    armature_mod.object = armature
    
    return mesh_obj

def create_animation_clips(armature):
    """创建动画剪辑."""
    # 切换到姿态模式
    bpy.context.view_layer.objects.active = armature
    bpy.ops.object.mode_set(mode='POSE')
    
    # 获取姿态骨骼
    pose_bones = armature.pose.bones
    
    # === 待机动画 (呼吸 + 轻微摇摆) ===
    scene = bpy.context.scene
    scene.frame_start = 1
    scene.frame_end = 120  # 2秒 @ 60fps
    
    # 插入关键帧
    for frame in range(1, 121, 10):
        scene.frame_set(frame)
        
        # 呼吸: 胸部轻微起伏
        if "Chest" in pose_bones:
            chest = pose_bones["Chest"]
            chest.rotation_euler = (math.sin(frame * 0.1) * 0.02, 0, 0)
            chest.keyframe_insert(data_path="rotation_euler", frame=frame)
        
        # 轻微摇摆
        if "Pelvis" in pose_bones:
            pelvis = pose_bones["Pelvis"]
            pelvis.rotation_euler = (0, 0, math.sin(frame * 0.05) * 0.03)
            pelvis.keyframe_insert(data_path="rotation_euler", frame=frame)
    
    # === 跑步动画 ===
    scene.frame_start = 121
    scene.frame_end = 181  # 1秒 @ 60fps (跑步周期)
    
    for frame in range(121, 182, 5):
        scene.frame_set(frame)
        phase = (frame - 121) * 0.1
        
        # 髋: 前后摆
        for side in ["Left", "Right"]:
            if f"{side}Hip" in pose_bones:
                hip = pose_bones[f"{side}Hip"]
                swing = math.sin(phase + (0 if side == "Left" else math.pi))
                hip.rotation_euler = (swing * 0.62, 0, 0)
                hip.keyframe_insert(data_path="rotation_euler", frame=frame)
            
            # 膝: 后摆时屈膝
            if f"{side}Shin" in pose_bones:
                knee = pose_bones[f"{side}Shin"]
                bend = max(0.0, -math.sin(phase + (0 if side == "Left" else math.pi)))
                knee.rotation_euler = (bend * 0.95, 0, 0)
                knee.keyframe_insert(data_path="rotation_euler", frame=frame)
            
            # 踝: 蹬地/回勾
            if f"{side}Ankle" in pose_bones:
                ankle = pose_bones[f"{side}Ankle"]
                ankle.rotation_euler = (-math.sin(phase + (0 if side == "Left" else math.pi)) * 0.25, 0, 0)
                ankle.keyframe_insert(data_path="rotation_euler", frame=frame)
        
        # 躯干前倾
        if "Chest" in pose_bones:
            chest = pose_bones["Chest"]
            chest.rotation_euler = (0.14, 0, 0)
            chest.keyframe_insert(data_path="rotation_euler", frame=frame)
        
        # 垂直起伏
        if "Pelvis" in pose_bones:
            pelvis = pose_bones["Pelvis"]
            pelvis.location = (0, 0, PELVIS_Y + abs(math.sin(phase)) * 0.04)
            pelvis.keyframe_insert(data_path="location", frame=frame)
    
    # === 行走动画 ===
    scene.frame_start = 182
    scene.frame_end = 242  # 1秒 @ 60fps (行走周期)
    
    for frame in range(182, 243, 5):
        scene.frame_set(frame)
        phase = (frame - 182) * 0.1
        
        # 髋: 前后摆 (幅度小于跑步)
        for side in ["Left", "Right"]:
            if f"{side}Hip" in pose_bones:
                hip = pose_bones[f"{side}Hip"]
                swing = math.sin(phase + (0 if side == "Left" else math.pi))
                hip.rotation_euler = (swing * 0.4, 0, 0)
                hip.keyframe_insert(data_path="rotation_euler", frame=frame)
            
            # 膝: 后摆时屈膝
            if f"{side}Shin" in pose_bones:
                knee = pose_bones[f"{side}Shin"]
                bend = max(0.0, -math.sin(phase + (0 if side == "Left" else math.pi)))
                knee.rotation_euler = (bend * 0.6, 0, 0)
                knee.keyframe_insert(data_path="rotation_euler", frame=frame)
        
        # 躯干直立
        if "Chest" in pose_bones:
            chest = pose_bones["Chest"]
            chest.rotation_euler = (0.05, 0, 0)
            chest.keyframe_insert(data_path="rotation_euler", frame=frame)
    
    # 退出姿态模式
    bpy.ops.object.mode_set(mode='OBJECT')
    
    return armature.animation_data.action

def main():
    # 清理场景
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.delete()
    for block_list in (bpy.data.meshes, bpy.data.materials, bpy.data.images,
                      bpy.data.collections, bpy.data.actions):
        for block in list(block_list):
            if block.users == 0:
                block_list.remove(block)

    # 构建角色模型
    parts = build_soldier()

    # 创建骨骼
    armature, bones = create_armature()

    # 创建动画
    action = create_animation_clips(armature)

    # 创建集合并链接
    coll = bpy.data.collections.new("Soldier")
    bpy.context.scene.collection.children.link(coll)
    for obj in parts:
        for c in obj.users_collection:
            c.objects.unlink(obj)
        coll.objects.link(obj)
    
    # 将骨骼链接到集合
    coll.objects.link(armature)
    
    # 绑定所有网格到骨骼
    for obj in parts:
        bind_mesh_to_armature(obj, armature)

    # 导出 GLB (包含骨骼和动画)
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.export_scene.gltf(
        filepath=OUT_PATH,
        export_format='GLB',
        use_selection=True,
        export_apply=True,
        export_yup=True,
        export_materials='EXPORT',
        export_normals=True,
        export_tangents=True,
        export_animations=True,
        export_skins=True,
    )
    print(f"[build_soldier] exported: {OUT_PATH}")
    print(f"[build_soldier] parts: {len(parts)}")
    print(f"[build_soldier] bones: {len(armature.data.bones)}")
    if armature.animation_data and armature.animation_data.action:
        print(f"[build_soldier] animations: {len(armature.animation_data.action.fcurves)}")

if __name__ == "__main__":
    main()