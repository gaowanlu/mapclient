# build_ak47.py — 程序化构建低多边形写实 AK-47 视角模型 (viewmodel)
# 用法: /Applications/Blender.app/Contents/MacOS/Blender --background --python build_ak47.py
# 输出: assets/weapons/ak47.glb
#
# 坐标约定 (匹配 Godot/glTF 的 Y-up 右手系):
#   glTF/Godot: +X=右, +Y=上, +Z=后 (-Z=前/枪口).
#   Blender 导出器把 Blender 的 +Y 映射到 glTF 的 -Z.
#   所以在本脚本里: +Y=枪口方向 (前), +Z=上, +X=右.
#   即: 在 Blender 里沿 +Y 建枪 (枪口在 +Y), 导出后枪口指向 glTF 的 -Z (Godot 的前).

import bpy
import math
import os
import bmesh

# ---------------------------------------------------------------------------
# 路径
# ---------------------------------------------------------------------------
PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(PROJECT_ROOT, "assets", "weapons")
os.makedirs(OUT_DIR, exist_ok=True)
OUT_PATH = os.path.join(OUT_DIR, "ak47.glb")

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

# 调色板 (参考 AK-47 经典配色: 木质枪托/护木 + 磷化发蓝钢)
COLOR_WOOD      = (0.42, 0.24, 0.11)   # 木质枪托/护木 (暖棕)
COLOR_WOOD_DK  = (0.28, 0.15, 0.06)   # 深色木纹
COLOR_STEEL    = (0.32, 0.33, 0.36)   # 发蓝钢 (机匣)
COLOR_DARK    = (0.13, 0.13, 0.15)   # 深色金属 (枪管/小件)
COLOR_MAG     = (0.22, 0.20, 0.18)   # 弹匣 (略带橄榄的磷化钢)

_mats = {}
def get_mats():
    if not _mats:
        _mats['wood']  = make_mat("AK_Wood",  COLOR_WOOD,  metallic=0.0, roughness=0.62)
        _mats['wood2'] = make_mat("AK_Wood2", COLOR_WOOD_DK, metallic=0.0, roughness=0.68)
        _mats['steel'] = make_mat("AK_Steel", COLOR_STEEL, metallic=0.85, roughness=0.42)
        _mats['dark']  = make_mat("AK_Dark",  COLOR_DARK, metallic=0.9, roughness=0.35)
        _mats['mag']   = make_mat("AK_Mag",   COLOR_MAG, metallic=0.8, roughness=0.52)
    return _mats

# ---------------------------------------------------------------------------
# 网格构建 helpers
# 本脚本坐标: +X=右, +Y=前(枪口), +Z=上
# box_mesh(name, sx, sy, sz): sx=宽(X), sy=长(Y), sz=高(Z)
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

def cyl_mesh(name, radius, depth, verts=20):
    """创建圆柱 mesh, 轴沿 Y (枪管方向)."""
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    # create_cone 默认沿 Z 轴, 绕 X 轴转 90° 让 Z->Y
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False,
                          segments=verts, radius1=radius, radius2=radius,
                          depth=depth)
    from mathutils import Matrix
    rot = Matrix.Rotation(math.radians(90), 4, 'X')
    bm.transform(rot)
    bm.to_mesh(mesh)
    bm.free()
    return mesh

def cone_mesh(name, r1, r2, depth, verts=20):
    """创建圆台 mesh, 轴沿 Y (枪管方向)."""
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False,
                          segments=verts, radius1=r1, radius2=r2, depth=depth)
    from mathutils import Matrix
    rot = Matrix.Rotation(math.radians(90), 4, 'X')
    bm.transform(rot)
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
# AK-47 低多边形写实模型
# 本脚本坐标: +Y 前 (枪口), -Y 后 (枪托), +X 右, +Z 上
# ---------------------------------------------------------------------------
def build_ak47():
    mats = get_mats()
    parts = []

    # === 机匣 (receiver) — 枪的主体, 沿 Y 轴延伸 ===
    # 机匣主体: 宽 0.058 (X), 长 0.32 (Y), 高 0.088 (Z)
    receiver_mesh = box_mesh("Receiver_mesh", 0.058, 0.32, 0.088)
    receiver = add_part("Receiver", receiver_mesh, (0, 0, 0), mat=mats['steel'])
    parts.append(receiver)

    # 机匣顶部轨道 (scope mount rail) — 在机匣上方 (+Z)
    rail_mesh = box_mesh("Rail_mesh", 0.038, 0.22, 0.022)
    rail = add_part("Rail", rail_mesh, (0, -0.03, 0.055), mat=mats['dark'])
    parts.append(rail)

    # === 枪管 (barrel) — 从机匣向前 (+Y) 延伸, 长 0.42m ===
    barrel_mesh = cyl_mesh("Barrel_mesh", 0.022, 0.42, verts=16)
    barrel = add_part("Barrel", barrel_mesh, (0, 0.37, 0), mat=mats['dark'])
    parts.append(barrel)

    # 枪口装置 (muzzle brake / 制退器)
    muzzle_mesh = cone_mesh("Muzzle_mesh", 0.028, 0.024, 0.09, verts=16)
    muzzle = add_part("Muzzle", muzzle_mesh, (0, 0.60, 0), mat=mats['dark'])
    parts.append(muzzle)

    # 导气管 (gas tube) — 位于枪管上方 (+Z)
    gas_tube_mesh = cyl_mesh("GasTube_mesh", 0.015, 0.22, verts=12)
    gas_tube = add_part("GasTube", gas_tube_mesh, (0, 0.28, 0.040), mat=mats['steel'])
    parts.append(gas_tube)

    # === 护木 (handguard, 木质) ===
    hg_low_mesh = box_mesh("HandguardLow_mesh", 0.058, 0.24, 0.055)
    hg_low = add_part("HandguardLow", hg_low_mesh, (0, 0.30, -0.030), mat=mats['wood'])
    parts.append(hg_low)

    hg_up_mesh = box_mesh("HandguardUpper_mesh", 0.052, 0.22, 0.038)
    hg_up = add_part("HandguardUpper", hg_up_mesh, (0, 0.31, 0.032), mat=mats['wood'])
    parts.append(hg_up)

    # 侧面散热孔装饰
    for i in range(3):
        y = 0.24 + i * 0.06
        vent_mesh = box_mesh(f"Vent_{i}_mesh", 0.062, 0.035, 0.012)
        vent = add_part(f"Vent_{i}", vent_mesh, (0, y, 0), mat=mats['wood2'])
        parts.append(vent)

    # === 准星 (front sight) ===
    fs_base_mesh = box_mesh("FrontSightBase_mesh", 0.028, 0.055, 0.035)
    fs_base = add_part("FrontSightBase", fs_base_mesh, (0, 0.50, 0.055), mat=mats['dark'])
    parts.append(fs_base)

    for side, suffix in ((-1, 'L'), (1, 'R')):
        wing_mesh = box_mesh(f"FrontSightWings_{suffix}_mesh", 0.012, 0.045, 0.012)
        wing = add_part(f"FrontSightWings_{suffix}", wing_mesh,
                        (side * 0.022, 0.50, 0.068), mat=mats['dark'])
        parts.append(wing)

    # === 表尺尺座/照门 (rear sight) ===
    rs_mesh = box_mesh("RearSight_mesh", 0.032, 0.048, 0.028)
    rs = add_part("RearSight", rs_mesh, (0, 0.10, 0.062), mat=mats['dark'])
    parts.append(rs)

    notch_mesh = box_mesh("RearSightNotch_mesh", 0.014, 0.028, 0.018)
    notch = add_part("RearSightNotch", notch_mesh, (0, 0.10, 0.078), mat=mats['dark'])
    parts.append(notch)

    # === 枪托 (stock, 木质) — 向后 (-Y) 延伸 ===
    stock_mesh = box_mesh("Stock_mesh", 0.048, 0.30, 0.085)
    stock = add_part("Stock", stock_mesh, (0, -0.26, -0.018),
                     rot=(math.radians(12), 0, 0), mat=mats['wood'])
    parts.append(stock)

    butt_mesh = box_mesh("ButtPlate_mesh", 0.052, 0.035, 0.095)
    butt = add_part("ButtPlate", butt_mesh, (0, -0.40, -0.028),
                    rot=(math.radians(12), 0, 0), mat=mats['dark'])
    parts.append(butt)

    # === 握把 (pistol grip, 木质) — 从机匣后部向后下突出, 约 20° 后倾 ===
    grip_mesh = box_mesh("Grip_mesh", 0.034, 0.060, 0.115)
    grip = add_part("Grip", grip_mesh, (0, -0.135, -0.095),
                    rot=(math.radians(20), 0, 0), mat=mats['wood2'])
    parts.append(grip)

    # === 扳机护圈 (trigger guard) — 握把前方的金属环 ===
    # 用三个细 box 拼出一个简化的护圈 (前后横杆 + 两侧竖杆)
    tg_front_mesh = box_mesh("TriggerGuardFront_mesh", 0.012, 0.012, 0.045)
    tg_front = add_part("TriggerGuardFront", tg_front_mesh, (0, -0.075, -0.075), mat=mats['dark'])
    parts.append(tg_front)
    tg_rear_mesh = box_mesh("TriggerGuardRear_mesh", 0.012, 0.012, 0.040)
    tg_rear = add_part("TriggerGuardRear", tg_rear_mesh, (0, -0.115, -0.072), mat=mats['dark'])
    parts.append(tg_rear)
    tg_bottom_mesh = box_mesh("TriggerGuardBottom_mesh", 0.012, 0.052, 0.010)
    tg_bottom = add_part("TriggerGuardBottom", tg_bottom_mesh, (0, -0.095, -0.095), mat=mats['dark'])
    parts.append(tg_bottom)

    # === 弹匣 (magazine) — 香蕉形曲弹匣, 从机匣中前部向下+向前弯曲突出 ===
    # 弹匣宽 (X) 0.036, 深 (Y) 0.058; 三节逐节向前偏移出香蕉弧度
    mag_top_mesh = box_mesh("MagTop_mesh", 0.036, 0.058, 0.080)
    mag_top = add_part("MagTop", mag_top_mesh, (0, 0.100, -0.070),
                       rot=(math.radians(6), 0, 0), mat=mats['mag'])
    parts.append(mag_top)

    mag_mid_mesh = box_mesh("MagMid_mesh", 0.036, 0.058, 0.075)
    mag_mid = add_part("MagMid", mag_mid_mesh, (0, 0.115, -0.135),
                       rot=(math.radians(14), 0, 0), mat=mats['mag'])
    parts.append(mag_mid)

    mag_bottom_mesh = box_mesh("MagBase_mesh", 0.040, 0.052, 0.060)
    mag_bottom = add_part("MagBase", mag_bottom_mesh, (0, 0.132, -0.195),
                          rot=(math.radians(20), 0, 0), mat=mats['dark'])
    parts.append(mag_bottom)

    # 弹匣底板 (floorplate)
    fp_mesh = box_mesh("MagFloor_mesh", 0.042, 0.058, 0.012)
    fp = add_part("MagFloor", fp_mesh, (0, 0.134, -0.223),
                  rot=(math.radians(20), 0, 0), mat=mats['dark'])
    parts.append(fp)

    # === 拉机柄 (charging handle) — 机匣右侧 (+X) ===
    ch_mesh = box_mesh("ChargingHandle_mesh", 0.018, 0.018, 0.055)
    ch = add_part("ChargingHandle", ch_mesh, (0.038, 0.07, 0.018), mat=mats['dark'])
    parts.append(ch)

    # === 抛壳口 (ejection port, 右侧) ===
    ep_mesh = box_mesh("EjectionPort_mesh", 0.012, 0.075, 0.035)
    ep = add_part("EjectionPort", ep_mesh, (0.032, 0.10, 0), mat=mats['dark'])
    parts.append(ep)

    # === 保险/快慢机 (selector switch, 右侧) ===
    sel_mesh = box_mesh("Selector_mesh", 0.012, 0.095, 0.018)
    sel = add_part("Selector", sel_mesh, (0.032, -0.02, 0), mat=mats['dark'])
    parts.append(sel)

    # === 刺刀座 (bayonet lug, 枪管下方) ===
    lug_mesh = box_mesh("BayonetLug_mesh", 0.020, 0.035, 0.020)
    lug = add_part("BayonetLug", lug_mesh, (0, 0.55, -0.030), mat=mats['dark'])
    parts.append(lug)

    return parts

# ---------------------------------------------------------------------------
# 主函数
# ---------------------------------------------------------------------------
def main():
    # 清理场景
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.delete()
    for block_list in (bpy.data.meshes, bpy.data.materials, bpy.data.images,
                      bpy.data.collections):
        for block in list(block_list):
            if block.users == 0:
                block_list.remove(block)

    parts = build_ak47()

    # 创建集合并链接
    coll = bpy.data.collections.new("AK47_viewmodel")
    bpy.context.scene.collection.children.link(coll)
    for obj in parts:
        for c in obj.users_collection:
            c.objects.unlink(obj)
        coll.objects.link(obj)

    # 导出 GLB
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
    )
    print(f"[build_ak47] exported: {OUT_PATH}")
    print(f"[build_ak47] parts: {len(parts)}")

if __name__ == "__main__":
    main()