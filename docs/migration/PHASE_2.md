# Phase 2 — 3D 场景基础

**状态**: ✅ 完成 (2026-12-14)

**目标**: 构建静态 3D 场景 (灯光/地面/网格/相机/视角模型), 等价 `scene.js`。

---

## 任务清单

- [x] `scripts/map3d/scene_builder.gd`: 构建场景 (灯光/地面/网格/相机/视角模型)
  - [x] `WorldEnvironment`: 背景色 0x0a1322, ACES tone mapping, exposure 1.15
  - [x] 雾效: `fog_enabled` + `FOG_MODE_DEPTH` (fog_depth_begin=80, fog_depth_end=400, fog_depth_curve=1.0), 等价 three.js `Fog(0x0a1322, 80, 400)` 线性距离雾
  - [x] `DirectionalLight3D` (Sun): 暖色 0xffeecc, 投影
  - [x] `DirectionalLight3D` (Moon): 冷色 0x5f7fb8, 不投影
  - [x] `OmniLight3D` (Hemisphere 近似): 天空色 0x88aaff
  - [x] `DirectionalLight3D` (Ambient 近似): 0xffffff
  - [x] `OmniLight3D` (Torch): 暖色 0xffc98a, 距离 30, 跟随相机, 默认隐藏
  - [x] `MeshInstance3D` (Ground): PlaneMesh 2000×2000 + 程序化纹理, roughness 0.95
  - [x] 网格辅助线: PlaneMesh 400×400 + 80×80 细分 + 加法混合材质
- [x] `Camera3D`: fov=78, near=0.1, far=2000, 挂在 CameraRig 下
- [x] 视角模型 (枪): Box/Cylinder 网格组合 (body/barrel/grip/mag/sight), 挂在 Camera3D 下
- [x] `Muzzle` (Node3D): 枪口位置 (0, 0.02, -0.9)
- [x] 自适应窗口: `_process` 中更新相机 aspect (等价 `resize()`)

## 文件变更

- 新建: `scripts/map3d/scene_builder.gd` (479 行)
- 修改: `scenes/map3d/main.tscn` (移除静态 WorldEnvironment, 添加 SceneBuilder 节点)

## 验收结果 (2026-12-14)

- ✅ `main.tscn` 无头运行 exit 0, 无报错。
- ✅ 雾效属性名修复: `fog_enable` → `fog_enabled` (Godot 4 官方属性名带 "d"; 原代码用不存在的属性 `fog_enable`, 赋值静默失败, 雾效未启用)。
- ✅ 行为等价核对: 提灯跟随相机 (等价 `main.js:357/399` 的 `torch.position.copy(camera.position)`), 雾参数 (80/400/线性) 与 three.js `Fog(0x0a1322, 80, 400)` 一致。
- ⚠️ 无头模式无法视觉验证雾效/光照, 但 Environment/灯光属性均已正确设置。

## 技术决策 (本 Phase)

- **雾效方案**: three.js `THREE.Fog` 是线性距离雾; Godot 4 `Environment` 的 `fog_mode=FOG_MODE_DEPTH` (深度雾) + `fog_depth_curve=1.0` (线性) 即其精确等价。计划 §3.6 原推荐 `VolumetricFog`, 但体积雾视觉特性不同 (有高度/密度衰减, 非纯距离), `FOG_MODE_DEPTH` 才是更准确的等价方案。
- **光照近似**: Godot 无 HemisphereLight/AmbientLight, 用 OmniLight3D (天空) / DirectionalLight3D (地面) 近似, 已在代码注释中说明。