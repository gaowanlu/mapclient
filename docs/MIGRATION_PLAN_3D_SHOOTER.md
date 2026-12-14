# AVANT MAPSVR·3D — three.js → Godot 迁移重构计划

> 版本: v1.0 · 2026-12-14
> 源: `3d-shooter/` (three.js 0.159 + protobufjs 7.2.5, 12 个 ES Module, 零构建)
> 目标: 在 `mapclient` (Godot 4.7.2 / GDScript) 中构建**行为完全等价**的 3D FPS 客户端
> 执行方式: 按 Phase 0→9 逐步推进, 每个 Phase 有独立验收标准, 通过后再进入下一阶段

---

## 0. 文档说明

本计划把 `3d-shooter/` 的 three.js 网页客户端迁移为 Godot 引擎原生客户端。核心原则:

1. **行为等价优先**: 网络消息、坐标校准、移动预测、碰撞解析、特效时序逐行对齐 three.js 版本, 不做"顺手优化"。
2. **复用现有基建**: 协议层 (`scripts/proto_res/`) 与 WebSocket 封装 (`scenes/proto_test/ws_proto_client.gd`) 已存在且覆盖全部 MAP3D 消息, 直接复用而非重写。
3. **纯数学碰撞, 不用物理引擎**: three.js 版本的移动/碰撞/射线全部基于服务器下发的同一份盒数据做数学解析 (最小穿透轴 + 轴向探测), 迁移时保持相同策略, 避免引入 Godot 物理引擎造成行为差异。
4. **可独立验证**: 每个 Phase 产出可运行的场景/模块, 有明确验收标准, 失败可回滚。

---

## 1. 现状盘点

### 1.1 three.js 版本架构 (模块依赖, 无环)

```
config, libs
   ↓
  state          (dom / conn / session / store / loc())
   ↓
  proto          (协议源模板 + protobufjs 运行时解析 + encode/decode)
   ↓
  net            (WebSocket 传输: connect/send/onMessage + 状态回调)
   ↓
scene, world, player, weapons, input, ui
   ↓
  main           (入口/orchestrator: 连接、消息路由、主循环)
```

| 模块 | 行数 | 职责 |
|---|---|---|
| `config.js` | 36 | 常量: 射程/冷却/速度/重力/缩放/灵敏度/网络间隔 |
| `libs.js` | 18 | three (ESM) / protobufjs (UMD) 收口 + 触屏探测 |
| `state.js` | 139 | 共享可变状态: `dom`/`conn`/`session`/`store` + `loc()` 坐标校准 |
| `proto.js` | 128 | 协议源 (模板字符串) + protobufjs 解析 + `encode()/decode()` 信封 |
| `net.js` | 57 | WebSocket 传输层 (叶子): `connect()/send()/onMessage(cmd,handler)` + 回调注册 |
| `scene.js` | 110 | 场景/相机/渲染器/灯光/地面/网格/视角模型 (枪) |
| `world.js` | 119 | 地图/床: 由服务器 `MAP_DATA` 配置构建 |
| `player.js` | 120 | 玩家网格/标签/AABB 碰撞解析/床交互 |
| `weapons.js` | 156 | 射击/曳光/墙体火花/命中特效/伤害数字/子弹实体 |
| `input.js` | 166 | 键盘/鼠标/触控 (副作用模块, 只注册监听器) |
| `ui.js` | 262 | 全部 DOM UI: 遥测/控制台/聊天/漂移仪表/小地图/坐标校准 |
| `main.js` | 469 | 入口/orchestrator: 连接、消息路由、主循环 (移动/重力/校正/插值/遮挡) |

**关键机制** (迁移时必须逐条对齐):

- **坐标校准**: 服务器以地图中心 (500000, 500000) 为绝对坐标基准; 客户端收到 `INIT_DATA`/`MAP_DATA` 后建立 `coordOffset`, 把绝对坐标平移到本地原点。`MAP_DATA_SCALE = 1000` (服务器坐标 ×1000)。
- **移动预测 + 服务器权威校正**: 客户端本地预测移动 (`MOVE_SPEED=7`, `GRAVITY=28`, `JUMP_SPEED=10`), 每 80ms 发送量化方向输入; 收到服务器位置后平滑逼近 (单次校正幅度 ≤2 单位/帧), 偏差 >5 单位 (平方 25) 直接瞬移 (重生/传送)。
- **贴墙探测**: 发送输入前从当前位置向 X/Z 各轴探测 1.0 单位, 被 `collide()` 推回则该轴方向置零, 使本地预测与服务器权威位置在贴墙时一致 (漂移最小)。
- **AABB 碰撞解析**: 最小穿透轴 — 每次把重叠按 X/Z 中穿透较浅的一轴完全移出, 保证不穿墙、贴墙平滑滑动。
- **墙体遮挡**: 其他玩家位置到相机做射线, 被建筑挡住时隐藏该玩家模型, 防"隔墙透视"。
- **子弹实体生命周期**: 其他玩家视野中的子弹球 (位置同步 + 轨迹线), 2000ms 后开始淡出, 2500ms 清除; 服务器 `BULLET_WALL_HIT`/`HIT_PLAYER` 到达时立即 `cleanupBullet()`。
- **坐标缩放**: 所有服务器坐标 (x/y/z, w/h/d) 除以 `MAP_DATA_SCALE=1000` 得本地单位; `rotY` 除以 1000 得弧度。
- **床交互**: `nearestFreeBed()` XZ 距离半径 3.5; 睡觉中冻结输入、位置锁定床上、隐藏枪、视角后仰 0.35rad。
- **RTT 探测**: 每 2500ms 发一次 `MAP3D_PING`; 输入发送间隔 80ms。
- **射击**: 冷却 140ms, 射程 200; 方向量化 ×10000 取整; 本地射线检测墙体命中点, 无命中则取相机前方 120 单位。

### 1.2 Godot 项目现状

| 资产 | 路径 | 状态 |
|---|---|---|
| 协议消息类 (MAP3D 全覆盖) | `scripts/proto_res/proto_example.gd` | ✅ 已生成, 含 `ProtoCSMap3DNotifyInitData` / `ProtoCSMap3DNotifyStateData` / `ProtoCSMap3DNotifyMapData` 等全部 24 个 MAP3D 消息类 |
| 协议信封 ProtoPackage | `scripts/proto_res/proto_message_head.gd` | ✅ 含 `ProtoPackage` 类 + `to_bytes()`/`from_bytes()` |
| 协议号枚举 | `scripts/proto_res/proto_cmd.gd` | ✅ 含全部 `PROTO_CMD_*` 常量 (2012-2031 为 MAP3D) |
| WebSocket 封装 | `scenes/proto_test/ws_proto_client.gd` (86 行) | ✅ `WebSocketPeer` + 信号 `signal_connected/disconnected/message(cmd, payload)`, 逐帧 `_poll()` |
| 协议测试 UI | `scenes/proto_test/proto_test_ui.tscn` | 当前主场景 (动态字段编辑器 + 收发日志) |
| 网络 demo | `scripts/networking/{ws,tcp,udp,http}_demo.gd` | 参考实现 |
| 2D 玩家 + 状态机 | `scenes/characters/player/` + `scripts/state_machine/` | 2D 农场 demo, 与 3D FPS 无关 |
| 2D 资产 | `assets/game/{objects,characters,tilesets}/` | 全部为 2D 精灵图 |
| 3D 场景 | `scenes/test/test_scene_3d.tscn` | **空 Node3D**, 无实际 3D 内容 |
| 字体 | — | **无** (three.js 版用 Google Fonts: Chakra Petch / Inter / JetBrains Mono) |

**渲染器**: 项目级 `rendering_method="gl_compatibility"` (见 `project.godot`), 窗口 640×360 整数缩放到 1280×720, stretch mode `viewport` + `keep_height` + `integer` 缩放 — 这是为 2D 像素风设定的。

### 1.3 可复用资产盘点

- **直接复用**: `scripts/proto_res/` 全部协议类 (零改动), `ws_proto_client.gd` 的 WebSocket 轮询模式 (可提取为独立传输模块)。
- **需新建**: 3D 场景、玩家控制器、地图构建器、武器/特效、HUD (Control 树)、触控输入、字体/纹理资产。
- **需决策**: 渲染器 (gl_compatibility vs Forward+)、字体来源、主场景切换方式。

---

## 2. 目标架构

### 2.1 目录结构 (新建 `map3d/` 命名空间, 不动现有 2D/demo 代码)

```
scripts/map3d/
├── config.gd              # 常量 (mirror config.js) — GDScript const
├── state.gd               # autoload 单例: session/store/conn + loc() (mirror state.js)
├── proto_adapter.gd        # 协议编解码适配 (复用 proto_res, mirror proto.js 的 encode/decode)
├── net.gd                 # WebSocket 传输 (mirror net.js, 基于 WebSocketPeer)
├── scene_builder.gd        # 场景/灯光/地面/视角模型构建 (mirror scene.js)
├── world_builder.gd        # 地图/床构建 (mirror world.js)
├── player_controller.gd    # 玩家移动/碰撞/相机/床交互 (mirror player.js)
├── weapons.gd              # 射击/曳光/特效/伤害数字/子弹实体 (mirror weapons.js)
├── input_manager.gd        # 键盘/鼠标/触控 (mirror input.js)
├── ui_manager.gd           # HUD 更新 (mirror ui.js)
└── game_main.gd            # orchestrator: 消息路由 + 主循环 (mirror main.js)

scenes/map3d/
├── main.tscn               # 3D 场景根 (Node3D) + 挂载 game_main.gd
├── hud/
│   ├── hud.tscn            # HUD 根 (CanvasLayer)
│   ├── telemetry_bar.tscn  # 顶部遥测条
│   ├── console_panel.tscn  # 连接控制台
│   ├── chat_panel.tscn     # 聊天
│   ├── authority_panel.tscn # 漂移仪表/坐标校准
│   ├── hp_bar.tscn         # 生命条
│   ├── killfeed.tscn       # 击杀播报
│   ├── stats_bar.tscn      # K/D/在线
│   ├── minimap.gd          # 小地图 (自定义 _draw)
│   └── drift_meter.gd      # 漂移仪表 (自定义 _draw)
└── models/                 # 枪/床/玩家网格 (程序化生成或导入)
```

### 2.2 模块映射总表 (three.js → Godot)

| three.js | Godot 等价 | 说明 |
|---|---|---|
| `import * as THREE` | 内置 (Node3D/Mesh/Material) | 无需第三方库 |
| `window.protobuf` (UMD) | `scripts/proto_res/` (godobuf 生成) | 已存在, 直接 preload |
| `new THREE.Scene()` + `fog` | `Node3D` + `WorldEnvironment` (Environment.fog) | 雾效通过 Environment 配置 |
| `PerspectiveCamera(78, ...)` | `Camera3D` (fov=78, near=0.1, far=2000) | 挂在玩家节点下 |
| `WebGLRenderer` + ACES tone mapping | Godot 渲染器 + `Environment.tonemap_operator` (ACES) | 渲染器选择见 §4.1 |
| `MeshStandardMaterial` | `StandardMaterial3D` | PBR 材质 |
| `BoxGeometry` / `PlaneGeometry` / `CapsuleGeometry` / `SphereGeometry` / `CylinderGeometry` / `RingGeometry` | `BoxMesh` / `PlaneMesh` / `CapsuleMesh` / `SphereMesh` / `CylinderMesh` / `RingMesh` (或 `PrismMesh`) | Godot 内置网格类型齐全 |
| `CanvasTexture` (地面网格/标签/伤害数字) | 程序化 `ImageTexture.create_from_image()` 或 `Label3D` | 标签/伤害数字用 `Label3D` 更简单 |
| `Sprite` (名称标签) | `Label3D` (billboard 模式) | 替代 Sprite+CanvasTexture |
| `Raycaster.intersectObjects()` | 数学射线-AABB 求交 (见 §4.2) | 不用物理引擎, 纯数学 |
| `requestAnimationFrame` 主循环 | `_process(delta)` / `_physics_process(delta)` | Godot 自动驱动 |
| `document.getElementById()` | `$NodePath` / `get_node()` | Control 树 |
| Canvas 2D (小地图/漂移仪表) | `Control._draw()` 自定义绘制 | 等价于 2D canvas |
| `WebSocket` (browser API) | `WebSocketPeer` | 已封装于 `ws_proto_client.gd` |
| `requestPointerLock()` | `Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)` | 指针锁定 |
| `mousemove` + `movementX/Y` | `InputEventMouseMotion` (relative 模式) | 捕获鼠标后取相对位移 |
| `touchstart/touchmove` | `InputEventScreenTouch` / `InputEventScreenDrag` | 触控输入 |
| `setTimeout` (killfeed 4s 移除) | `SceneTreeTimer` / `await get_tree().create_timer()` | 定时移除 |
| `performance.now()` / `Date.now()` | `Time.get_ticks_msec()` | 毫秒计时 |
| `setInterval` (RTT/输入发送) | `SceneTreeTimer` 循环 或 `_process` 累积 dt | 定时发送 |
| `element.classList.add/remove` | `Control` 的 visible / theme / modulate | UI 状态切换 |
| `innerHTML` / `textContent` | `Label.text` / `RichTextLabel` | 文本更新 |

### 2.3 Autoload 与场景架构

```
project.godot [autoload]
├── _mcp_game_helper  (现有, 不动)
├── Map3DState        (新增: scripts/map3d/state.gd — session/store/conn 单例)
└── Map3DNet          (新增: scripts/map3d/net.gd — WebSocket 传输单例, 或挂在 main 场景)
```

主场景 `scenes/map3d/main.tscn`:

```
Main (Node3D)  ← 挂载 game_main.gd (orchestrator)
├── WorldEnvironment (Environment: 背景色 0x0a1322, 雾效, ACES tonemap)
├── Sun (DirectionalLight3D)        ← 暖色主光, 投影
├── Moon (DirectionalLight3D)      ← 冷色补光, 不投影
├── Hemisphere (WorldEnvironment 环境光 或 OmniLight3D 替代)
├── Ambient (DirectionalLight3D)   ← 环境光
├── Ground (MeshInstance3D: PlaneMesh 2000×2000 + 程序化纹理)
├── GridHelper (MeshInstance3D 或自定义网格线)
├── MapContainer (Node3D)         ← 动态生成的墙/床
├── PlayersContainer (Node3D)    ← 动态生成的玩家模型
├── EffectsContainer (Node3D)    ← 曳光/粒子/伤害数字
├── CameraRig (Node3D)
│   └── Camera3D (fov=78)        ← 玩家视角
│       └── ViewModel (Node3D)  ← 枪模型 (box/cylinder 网格组合)
│           └── Muzzle (Node3D) ← 枪口位置 (特效起点)
├── Torch (OmniLight3D)          ← 跟随相机的暖色提灯
└── HUD (CanvasLayer)
    └── Hud (Control)            ← 挂载 hud.tscn
        ├── TelemetryBar
        ├── ConsolePanel
        ├── ChatPanel
        ├── AuthorityPanel (漂移仪表 + 坐标校准)
        ├── HpBar
        ├── Killfeed
        ├── StatsBar
        ├── Minimap (自定义 _draw)
        ├── DamageFlash (ColorRect 淡入淡出)
        └── BedPrompt
```

---

## 3. 关键技术决策

### 3.1 渲染器选择

**现状**: 项目级 `gl_compatibility` (为 2D 像素风设定, 整数缩放 640×360→1280×720)。

**决策点**: 3D FPS 需要阴影 (PCF soft)、雾效、PBR 材质、ACES tone mapping。

| 选项 | 优点 | 缺点 |
|---|---|---|
| **A. 切换 Forward+** (推荐) | 完整阴影/雾效/PBR 支持, 视觉等价 three.js 版本 | 项目级改动, 影响现有 2D 场景 (但 2D 在 Forward+ 下正常工作) |
| B. 保持 gl_compatibility | 不动项目配置 | 阴影/雾效质量受限, 可能无法等价还原 three.js 视觉 |

**建议**: Phase 0 做决策。若选 A, 修改 `project.godot`:
```
[rendering]
renderer/rendering_method="forward_plus"
```
注意: 整数缩放 (`stretch/mode=viewport` + `scale_mode=integer`) 是为 2D 像素风设定的; 3D 场景应使用原生分辨率渲染, 需在 3D 场景内禁用整数缩放 (或接受项目级设定)。Phase 0 需验证两种渲染器下的视觉输出。

### 3.2 物理/碰撞方案: 纯数学, 不用物理引擎

**决策**: **不使用 Godot 物理引擎** (CharacterBody3D / move_and_slide / RayCast), 全部用数学解析, 与 three.js 版本及服务器权威逻辑保持字节级等价。

**理由**:
1. three.js 版本本身就是纯数学 (服务器下发盒数据, 客户端做 AABB 解析 + 轴向探测), 服务器是权威, 客户端只是预测。
2. 引入 Godot 物理引擎会引入碰撞检测差异 (epsilon、穿透解析算法不同), 破坏行为等价。
3. 纯数学方案更简单: 墙/床/玩家都是 AABB, 射线检测是数学求交, 无需配置物理层。

**等价实现**:
- **AABB 碰撞解析** (`collide(pos)`): 遍历 `store.obstacles`, 对每个盒计算 X/Z 穿透深度, 取较浅轴完全移出 (mirror `player.js:62-72`)。
- **射线检测** (射击/遮挡): 数学射线-AABB 求交 (slab method), 返回最近命中点。three.js 用 `Raycaster.intersectObjects()`, Godot 版用相同盒数据做数学求交, 结果一致。
- **贴墙探测**: 发送输入前从当前位置向 X/Z 各轴探测 1.0 单位, 被 `collide()` 推回则该轴置零 (mirror `main.js:312-329`)。

### 3.3 坐标系与校准

**决策**: 完整复刻 three.js 版本的坐标校准机制。

- `MAP_DATA_SCALE = 1000`: 服务器坐标 ×1000, 客户端除以 1000 得本地单位。
- `coordOffset`: 首次收到 `INIT_DATA` 时若坐标绝对值 >10000 (即 ~500000 基准), 建立偏移; `MAP_DATA` 下发地图中心后重新校准并平移已放置位置。
- `loc(v)`: 把服务器绝对坐标转本地坐标的纯函数 (mirror `state.js:137-139`)。
- `GROUND_Y_DEFAULT = 500000`: 服务器未下发地面高度时的默认值; 实际以服务器 `MAP_DATA.groundY` 为准。

### 3.4 UI 实现方案

**决策**: Control 树 + 自定义 `_draw()` (小地图/漂移仪表), 等价 three.js 的 DOM + Canvas 2D。

- 静态布局: `Panel` / `Label` / `Button` / `LineEdit` / `ProgressBar` (HP 条)。
- 动态绘制 (小地图/漂移仪表): 继承 `Control`, 重写 `_draw()`, 用 `draw_rect()` / `draw_line()` / `draw_circle()` 等价 Canvas 2D 的 `fillRect` / `stroke` / `arc`。
- 样式: `Theme` 资源 (等价 CSS), 字体见 §3.5。
- 动画 (伤害数字飘升、HP 淡入淡出): `Tween` 或 `_process` 累积 dt。

### 3.5 资产策略 (字体/纹理)

- **字体**: three.js 版用 Google Fonts (Chakra Petch / Inter / JetBrains Mono)。Godot 需下载 TTF/OTF 导入为 `FontFile`, 或先用 Godot 默认字体 (ThemeDB.fallback_font) 跑通, 后续替换。Phase 0 决策。
- **地面纹理**: three.js 版程序化生成 512×512 canvas (深蓝底 #0e1a2e + 网格线 #1a2f4e)。Godot 版可用 `Image.create()` + `ImageTexture.create_from_image()` 程序化生成, 或预制 PNG 资产。
- **玩家/枪/床网格**: three.js 版用程序化网格 (Box/Capsule/Sphere/Cylinder 组合)。Godot 版相同策略: 程序化 `MeshInstance3D` 组合, 无需外部模型。

### 3.6 渲染等价陷阱: 雾效与光照单位

three.js 与 Godot 4 在雾效和光照单位上有**本质差异**, Phase 2 必须逐项处理, 否则视觉不等价:

**雾效**:
- three.js: `new THREE.Fog(0x0a1322, 80, 400)` — **线性距离雾** (物体随距离线性淡入雾色), 是全局属性。
- Godot 4: Environment **没有**直接的"线性距离雾"属性。等价方案:
  - `VolumetricFog` 节点 (体积雾, 视觉特性不同: 有高度/密度衰减, 非纯距离)
  - 或自定义 sky/fog shader (在 `WorldEnvironment` 的 shader 中按深度混合雾色)
  - 或 Forward+/Mobile 的 "aerial perspective" (仅特定渲染器可用)
- **决策**: Phase 2 验证三种方案的视觉输出, 选择最接近 three.js 线性雾效果的方案 (推荐先用 `VolumetricFog` 调参, 不满足再上 shader)。

**光照单位**:
- three.js: `Light.intensity` 是任意单位; 版本注释明确"旧版等效值 ×π"迁移到物理语义 (r155 起 `useLegacyLights` 移除)。
- Godot 4: 光照强度用**物理单位** — `DirectionalLight3D`/`OmniLight3D` 用 lux/candela, `energy` 属性含义不同; 且 Godot 默认**无距离衰减** (需手动设 `omni/spot` 的 `attenuation`)。
- **决策**: 不能直接照抄 three.js 的强度数值 (如 `1.0 × π`, `17.5`), 必须**视觉对照调参**: 先按 three.js 的相对比例设初值, 再在 Godot 中截图对比调整, 直到暖色主光/冷色补光/提灯的相对亮度与 three.js 版本一致。

**阴影**:
- three.js: `PCFSoftShadowMap`, `shadow.mapSize 2048×2048`, `shadow.camera ±120`, `near 1 / far 400`。
- Godot 4: `DirectionalLight3D.shadow` 有 `mesh`/`size`/`opacity` 等属性; gl_compatibility 渲染器阴影质量受限 (见 §3.1)。
- **决策**: Phase 0 渲染器决策时一并验证阴影效果 (Forward+ 阴影质量 > gl_compatibility)。

---

## 4. 分阶段执行计划

> 每个 Phase 有: **目标** / **前置** / **任务清单** / **文件变更** / **验收标准** / **验证方法**。
> 通过验收后再进入下一 Phase。

### Phase 0: 决策与骨架

**目标**: 确定渲染器/字体/目录骨架, 搭好可运行的空场景。

**任务清单**:
- [ ] 决策渲染器 (Forward+ vs gl_compatibility), 修改 `project.godot` (若切换)
- [ ] 决策字体来源 (Google Fonts 下载 vs 默认字体), 准备 `assets/fonts/`
- [ ] 创建目录骨架: `scripts/map3d/` + `scenes/map3d/`
- [ ] 创建 `scenes/map3d/main.tscn` (空 Node3D + WorldEnvironment)
- [ ] 切换主场景: `project.godot` → `run/main_scene="res://scenes/map3d/main.tscn"` (或保留 proto_test, 用 F6 运行 3D 场景)
- [ ] 验证: 运行空场景, 确认渲染器/窗口设置正确

**文件变更**:
- 新建: `scripts/map3d/` (空目录占位), `scenes/map3d/main.tscn`
- 修改: `project.godot` (渲染器/主场景, 可选)

**验收标准**:
- `main.tscn` 能运行, 显示深色背景 (0x0a1322) + 雾效
- 无报错, 帧率稳定

**验证方法**:
```bash
GODOT=/Applications/Godot.app/Contents/MacOS/Godot
"$GODOT" --path . scenes/map3d/main.tscn
```

---

### Phase 1: 网络与协议层

**目标**: 建立连接 → 登录 → 聊天 → 收发协议消息, 等价 `config.js` / `state.js` / `proto.js` / `net.js`。

**任务清单**:
- [ ] `scripts/map3d/config.gd`: 常量 (mirror `config.js`, 全部 16 个常量)
- [ ] `scripts/map3d/state.gd`: autoload 单例, 含 `session` (Dictionary) / `store` (Dictionary) / `conn` (WebSocketPeer 引用) + `loc(v)` 坐标校准函数
- [ ] `scripts/map3d/proto_adapter.gd`: 封装 `scripts/proto_res/` 的 encode/decode (ProtoPackage 信封), 暴露 `encode(cmd, type, obj)` / `decode(bytes)`
- [ ] `scripts/map3d/net.gd`: WebSocket 传输 (基于 `WebSocketPeer`, mirror `net.js` 的 `connect()/send()/onMessage(cmd,handler)` + 回调注册), 逐帧 `_poll()`
- [ ] `scripts/map3d/ui_manager.gd` (最小版): 日志面板 (`#log` 等价), `setConn()` 连接状态指示
- [ ] 连接控制台 UI: WS 地址 / userId / password / clientVersion 输入框 + 连接/登录/注册/进入地图按钮
- [ ] 消息路由: `LOGIN` (2001/2002) / `CREATE_USER` (3003/3004) / `CHAT` (2028/2029) / `PING/PONG` (2013/2014)
- [ ] RTT 探测: 每 2500ms 发 `MAP3D_PING`, 显示 RTT

**文件变更**:
- 新建: `scripts/map3d/{config,state,proto_adapter,net,ui_manager}.gd`
- 新建: `scenes/map3d/hud/{telemetry_bar,console_panel,chat_panel}.tscn`
- 修改: `project.godot` (注册 autoload `Map3DState` / `Map3DNet`)

**验收标准**:
- 能连接 `wss://mfavant.duckdns.org:20026`, 登录成功 (ret=0), 显示 sessionId
- 能发送聊天消息, 收到他人聊天
- RTT 探测正常 (显示 ms)
- 连接状态指示正确 (离线/连接中/已连接/错误)

**验证方法**:
- 运行 `main.tscn`, 在控制台输入 userId=1 / password=1, 点连接 → 登录
- 查看日志面板: "✓ WS 已连接" / "✓ 登录成功, sessionId=..."
- 发送聊天, 确认收到回显 (若有其他客户端)

---

### Phase 2: 3D 场景基础

**目标**: 场景/相机/灯光/地面/视角模型 (枪), 等价 `scene.js`。

> ⚠️ **前置**: 先读 §3.6 (雾效/光照单位/阴影的 three.js↔Godot 差异)。three.js 的 `THREE.Fog` 线性距离雾和光照强度数值**不能直接照搬**, 必须视觉对照调参。

**任务清单**:
- [ ] `scripts/map3d/scene_builder.gd`: 构建场景 (灯光/地面/网格/视角模型)
  - [ ] `WorldEnvironment`: 背景色 0x0a1322, ACES tone mapping, exposure 1.15
  - [ ] 雾效: three.js `Fog(0x0a1322, 80, 400)` 是线性距离雾; Godot 无直接等价, 用 `VolumetricFog` 调参或自定义 shader (见 §3.6), 视觉对照 three.js 版本
  - [ ] `DirectionalLight3D` (Sun): 暖色 0xffeecc, 投影 2048×2048, shadow camera ±120; **强度需视觉调参** (three.js 的 ×π 数值不能直接照搬, Godot 光照单位不同, 见 §3.6)
  - [ ] `DirectionalLight3D` (Moon): 冷色 0x5f7fb8, 不投影
  - [ ] 环境光 (HemisphereLight 等价: WorldEnvironment 环境光 或 OmniLight3D)
  - [ ] `OmniLight3D` (Torch): 暖色 0xffc98a, 距离 30, 跟随相机, 默认隐藏; **强度需视觉调参** (three.js 的 17.5 不能直接照搬)
  - [ ] `MeshInstance3D` (Ground): PlaneMesh 2000×2000 + 程序化纹理 (深蓝底 #0e1a2e + 网格线 #1a2f4e, repeat 40×40), roughness 0.95
  - [ ] 网格辅助线 (GridHelper 等价: 自定义 MeshInstance3D 或 Line3D)
- [ ] `Camera3D`: fov=78, near=0.1, far=2000, 挂在 CameraRig 下
- [ ] 视角模型 (枪): Box/Cylinder 网格组合 (body 0.12×0.14×0.5, barrel 半径0.025 长0.45, grip 0.09×0.18×0.12, mag 0.07×0.16×0.1, sight 0.04×0.05×0.08), 材质 (gunMat/gunMat2/gunMat3), 挂在 Camera3D 下
- [ ] `Muzzle` (Node3D): 枪口位置 (0, 0.02, -0.9), 特效起点
- [ ] 自适应窗口: `_process` 中更新相机 aspect (等价 `resize()`)

**文件变更**:
- 新建: `scripts/map3d/scene_builder.gd`
- 修改: `scenes/map3d/main.tscn` (挂载灯光/地面/相机/视角模型)

**验收标准**:
- 场景渲染正确: 深色背景 + 雾效 + 暖色主光 (投影) + 冷色补光
- 地面可见 (程序化纹理, 网格线)
- 第一人称视角, 枪模型在屏幕右下 (视角模型位置 0.18, -0.18, 0)
- 提灯 (OmniLight3D) 跟随相机, 默认隐藏 (进入地图后生效)

**验证方法**:
- 运行 `main.tscn`, 确认场景渲染
- 移动相机, 确认枪模型跟随
- 检查阴影 (Sun 投影), 雾效 (远距离变暗)

---

### Phase 3: 地图/床构建

**目标**: 由服务器 `MAP_DATA` 配置构建地图 (墙/床), 等价 `world.js`。

**任务清单**:
- [ ] `scripts/map3d/world_builder.gd`:
  - [ ] `buildMapFromServer(data)`: 解析 `ProtoCSMap3DNotifyMapData`, 清理旧地图, 构建墙/床
  - [ ] `addBox(x, yRel, z, w, h, d, color, collide)`: 创建 `MeshInstance3D` (BoxMesh) + `StandardMaterial3D`, 位置 (x, GROUND_Y + yRel, z), 投影/接收阴影; 若 `collide`, 加入 `store.obstacles` (盒数据: mesh 引用 + half-extents)
  - [ ] 坐标缩放: 所有服务器坐标除以 `MAP_DATA_SCALE=1000`
  - [ ] `buildBed(bd)`: 床网格 (床架 BoxMesh w×0.3×d + 床垫 0.96w×0.22×0.96d + 枕头 0.7w×0.14×0.22d + 床头板 w×0.7×0.12), rotY 除以 1000 得弧度, 不参与碰撞
  - [ ] `setBedSleeper(bedId, userId)`: 占用时床垫高亮 (琥珀色 0xc8862a + emissive 0x3a2408, 空床原色 0x7a5c3e)
  - [ ] `clearBeds()`: 清理床网格
- [ ] 坐标校准: `INIT_DATA`/`MAP_DATA` 到达时建立 `coordOffset`, 平移已放置位置 (mirror `main.js:55-78, 144-170`)
- [ ] 地面高度: `session.GROUND_Y = data.groundY` (服务器为准), 更新 Ground/GridHelper/Sun 位置

**文件变更**:
- 新建: `scripts/map3d/world_builder.gd`
- 修改: `scripts/map3d/state.gd` (增加 `obstacles` / `obstacleMeshes` / `beds` / `mapMeshes` 字段)

**验收标准**:
- 收到 `MAP_DATA` 后, 墙/床正确渲染 (位置/尺寸/颜色/旋转)
- 坐标校准正确 (服务器绝对坐标 → 本地原点)
- 床占用状态更新 (床垫高亮)
- 地面高度以服务器为准

**验证方法**:
- 连接服务器, 进入地图 (点"进入3D地图"), 确认墙/床渲染
- 查看日志: "✓ 地图配置已下发: ... 盒数=... 床数=... (地面Y=...)"
- 检查坐标校准日志 (若有偏移)

---

### Phase 4: 玩家控制器

**目标**: 移动/碰撞/相机/床交互, 等价 `player.js` + `main.js` 的移动/重力/校正逻辑。

**任务清单**:
- [ ] `scripts/map3d/player_controller.gd`:
  - [ ] 移动方向合成 (`computeMove(f, r)`): 键盘 WASD + 触控摇杆, 归一化 (mirror `player.js:75-87`)
  - [ ] 跳跃 (`tryJump()`): `JUMP_SPEED=10`, 睡觉中不能跳
  - [ ] AABB 碰撞解析 (`collide(pos)`): 最小穿透轴, X/Z 中较浅轴完全移出 (mirror `player.js:62-72`)
  - [ ] 床交互 (`nearestFreeBed()` / `sendSleep()` / `onInteract()`): XZ 半径 3.5, 上床/下床
  - [ ] 移动主循环 (`_process`): 
    - [ ] 位置 += 方向 × 速度 × dt
    - [ ] `collide(pos)` 碰撞解析
    - [ ] 重力: `velY -= GRAVITY × dt`, `pos.y += velY × dt`
    - [ ] 地面检测: `pos.y <= GROUND_Y` 则重置 velY, onGround=true
    - [ ] 服务器权威校正: 偏差 >5 单位 (平方 25) 直接瞬移, 否则平滑逼近 (单次 ≤2 单位/帧, `dt×4` 插值)
    - [ ] 相机位置: `pos.y + EYE_HEIGHT (2.0)`, 旋转 YXZ (yaw/pitch, pitch 限 ±(π/2 - 0.05))
- [ ] 输入发送 (80ms 间隔, 方向量化 ×2 取整): 
  - [ ] 贴墙探测: 向 X/Z 各轴探测 1.0 单位, 被推回则该轴置零
  - [ ] `dirX/dirZ = round(mv × INPUT_SEND_SPEED)`, `dirY = ±INPUT_SEND_SPEED` (上升/下蹲)
  - [ ] `seq++`, 发送 `ProtoCSReqMap3DInput`
- [ ] 其他玩家模型 (`createPlayerMesh(isSelf, id)`): Capsule 身体 (0.5×1.0) + Sphere 头 (0.35) + 眼睛 (Sphere 0.05) + 手臂 (Capsule 0.15×0.8) + 腿 (Capsule 0.18×0.7) + 枪 (Box 0.12×0.14×0.5) + Label3D 名称标签
- [ ] 其他玩家插值: 位置 lerp (dt×12), 突变 >5 单位直接同步, 朝向 lerp (dt×10)
- [ ] 墙体遮挡: 其他玩家位置到相机做射线, 被挡住时隐藏 (`visible=false`)

**文件变更**:
- 新建: `scripts/map3d/player_controller.gd`
- 修改: `scripts/map3d/state.gd` (增加 `localPos` / `serverPos` / `velY` / `key` / `stick` / `crouch` / `players` 字段)

**验收标准**:
- WASD 移动 (MOVE_SPEED=7), 空格跳跃 (JUMP_SPEED=10), Shift 下蹲
- 贴墙滑动 (不穿墙), 墙角不卡住
- 跳跃/重力正确 (GRAVITY=28)
- 其他玩家模型正确渲染 (颜色/标签/插值)
- 墙体遮挡 (隔墙隐藏)
- 床交互 (E 键上床/下床, 睡觉中冻结输入)

**验证方法**:
- 运行 `main.tscn`, WASD 移动, 确认贴墙滑动
- 跳跃, 确认重力/地面检测
- 连接服务器, 确认其他玩家模型渲染 (若有其他客户端)
- 靠近空床, 按 E, 确认上床 (视角后仰 0.35rad, 隐藏枪, 冻结输入)

---

### Phase 5: 武器与战斗

**目标**: 射击/曳光/墙体火花/命中特效/伤害数字/子弹实体, 等价 `weapons.js`。

**任务清单**:
- [ ] `scripts/map3d/weapons.gd`:
  - [ ] 射击 (`shoot()`): 冷却 140ms, 射程 200; 方向量化 ×10000 取整; 发送 `ProtoCSReqMap3DShoot`
  - [ ] 本地射线检测: 数学射线-AABB 求交 (slab method), 返回最近命中点; 无命中则取相机前方 120 单位
  - [ ] 曳光线 (`createTracer(a, b)`): Line3D (或 MeshInstance3D + PrismMesh), 颜色 0xffee66, opacity 0.8, 0.8s 淡出
  - [ ] 墙体火花 (`createWallImpact(x, y, z)`): 7 个 Sphere (0.06) + 随机速度 (×3.2), 颜色 0xcfd8e4, 0.4s 淡出, 重力 -4
  - [ ] 命中特效 (`createHitEffect(x, y, z)`): 10 个 Sphere (0.08) + Ring (0.3-0.8), 颜色 0xff6633/0xff3333, 0.6s 淡出, 重力 -9.8
  - [ ] 伤害数字 (`showDamageNumber(x, y, z, dmg)`): Label3D (billboard), 颜色 #ff4444, 飘升 (vy=2, 重力 -2), 1s 淡出
  - [ ] 子弹实体 (`createBulletMesh()` / `handleBullet(b)` / `cleanupBullet(id)`): Sphere (0.18) + 轨迹线 (Line3D), 颜色 0xffee44/0xffaa33, 2000ms 后淡出, 2500ms 清除
- [ ] 准星后坐力反馈: 射击时准星 `kick` 动画 (等价 CSS `#crosshair.kick`)
- [ ] 射击输入: 鼠标左键 (指针锁定后), 触控 FIRE 按钮
- [ ] 连发: `session.firing` 持续时, 每 140ms 自动射击 (冷却到则 `shoot()`)

**文件变更**:
- 新建: `scripts/map3d/weapons.gd`
- 修改: `scripts/map3d/state.gd` (增加 `bullets` / `dmgNums` / `lastShootTime` / `firing` 字段)

**验收标准**:
- 射击有曳光线 (从枪口到命中点, 0.8s 淡出)
- 墙体火花 (7 个球 + 随机速度, 0.4s 淡出)
- 命中特效 (10 个球 + Ring, 0.6s 淡出)
- 伤害数字 (Label3D 飘升, 1s 淡出)
- 子弹实体 (其他玩家视野中的子弹球 + 轨迹线, 2000ms 淡出)
- 准星后坐力反馈
- 连发 (鼠标持续按下, 每 140ms 自动射击)

**验证方法**:
- 运行 `main.tscn`, 鼠标左键射击, 确认曳光/火花/伤害数字
- 连接服务器, 确认其他玩家看到子弹实体 (若有其他客户端)
- 检查射击冷却 (140ms), 连发正常

---

### Phase 6: UI/HUD

**目标**: 全部 DOM UI 等价 (遥测/控制台/聊天/漂移仪表/小地图/坐标校准/床提示/HP 条/击杀播报/统计)。

**任务清单**:
- [ ] `scripts/map3d/ui_manager.gd` (完整版): 
  - [ ] 日志 (`log()`): 时间戳 + 消息, 3000 字符截断
  - [ ] 击杀播报 (`killfeed(text)`): 4s 自动移除
  - [ ] 连接状态 (`setConn(state)`): 离线/连接中/已连接/错误, 颜色指示
  - [ ] 聊天 (`addChatLine()` / `openChat()` / `closeChat()` / `sendChat()`): 输入框 + 发送按钮, Enter 发送, ESC 关闭, 120 字符上限, 60 行截断
  - [ ] HP 条 (`updateHpUI()` / `flashDamage()`): ProgressBar + 文本, 受伤时红色闪烁 (0.5s 淡出)
  - [ ] 床提示 (`updateSleepUI()` / `updateBedPrompt()`): 靠近空床显示"按 E 上床睡觉", 睡觉中显示"睡觉中 · 按 E 起床"
  - [ ] 坐标校准 (`updateCoordPanel(dt)`): 漂移采样 (|本机预测 - 服务器|), 100ms 更新, 40 点缓冲
  - [ ] 小地图 (`drawMinimap()`): 自定义 `_draw()`, 墙体 (矩形) + 本机 (绿点 + 朝向线) + 其他玩家 (蓝点) + 边界, MAP_EXTENT=60
  - [ ] 漂移仪表 (`drawDrift()`): 自定义 `_draw()`, 基线 + 折线 + 当前采样点, 颜色 (good=#6fe9b0, warn=#ffc857), max=20
  - [ ] 其他玩家面板 (`toggleOthers`): 展开/收起, 显示坐标
- [ ] `scenes/map3d/hud/` 全部子场景 (telemetry_bar / console_panel / chat_panel / authority_panel / hp_bar / killfeed / stats_bar / minimap / drift_meter / damage_flash / bed_prompt)
- [ ] 样式 (Theme): 等价 CSS (深色背景 #0a1322, 信号色 #6fe9b0, 琥珀色 #ffc857, 钢色 #8fa6c8)

**文件变更**:
- 新建: `scripts/map3d/ui_manager.gd`
- 新建: `scenes/map3d/hud/*.tscn` (11 个子场景)

**验收标准**:
- 全部 UI 元素正确渲染 (遥测/控制台/聊天/漂移仪表/小地图/坐标校准/床提示/HP 条/击杀播报/统计)
- 聊天: 输入/发送/关闭正常
- 小地图: 墙体/本机/其他玩家/边界正确绘制
- 漂移仪表: 折线 + 当前采样点正确绘制
- HP 条: 受伤时红色闪烁
- 床提示: 靠近空床显示, 睡觉中切换

**验证方法**:
- 运行 `main.tscn`, 确认全部 UI 元素
- 测试聊天 (输入/发送/关闭)
- 测试小地图/漂移仪表 (移动/旋转视角, 确认更新)
- 测试 HP 条 (受伤时闪烁)

---

### Phase 7: 触控输入

**目标**: 触屏设备 (左摇杆/右拖拽瞄准/开火·跳跃·下蹲·床按钮), 等价 `input.js` 触控路径。

**任务清单**:
- [ ] `scripts/map3d/input_manager.gd`: 
  - [ ] 触屏探测 (`isTouch`): `DisplayServer.is_touchscreen_available()` 或 `Input.get_max_touchpoints() > 0`
  - [ ] 左摇杆 (`joyBase` / `joyKnob`): touchstart 时定位摇杆, touchmove 时计算方向 (半径 56, 归一化), touchend 时重置
  - [ ] 右拖拽瞄准 (`lookTouchId`): touchmove 时更新 yaw/pitch (灵敏度 0.0045)
  - [ ] FIRE 按钮: touchstart 时 `session.firing=true` + `shoot()`, touchend 时 `session.firing=false`
  - [ ] JUMP 按钮: touchstart 时 `tryJump()`
  - [ ] CROUCH 按钮: touchstart 时切换 `store.crouch.on`
  - [ ] BED 按钮: touchstart 时 `onInteract()`
  - [ ] 触控提示: 移动端提示文本 ("左摇杆 移动 · 右侧拖拽 瞄准 · FIRE 射击 · JUMP 跳跃")
- [ ] 触控 UI: `scenes/map3d/hud/touch_controls.tscn` (摇杆 + 按钮)
- [ ] 鼠标/键盘输入 (PC): 
  - [ ] 指针锁定: `Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)`, ESC 释放
  - [ ] 鼠标视角: `InputEventMouseMotion` (relative 模式), 灵敏度 0.0022
  - [ ] 键盘: WASD 移动, 空格跳跃, Shift 下蹲, T 聊天, E 交互
  - [ ] 鼠标射击: 左键 (指针锁定后)

**文件变更**:
- 新建: `scripts/map3d/input_manager.gd`
- 新建: `scenes/map3d/hud/touch_controls.tscn`

**验收标准**:
- 触屏设备: 左摇杆移动, 右拖拽瞄准, FIRE/JUMP/CROUCH/BED 按钮正常
- PC: 指针锁定, WASD 移动, 空格跳跃, Shift 下蹲, T 聊天, E 交互, 鼠标射击
- 触控提示文本正确 (移动端)

**验证方法**:
- 在触屏设备 (或模拟器) 运行, 测试摇杆/按钮
- 在 PC 运行, 测试键盘/鼠标
- 检查指针锁定 (ESC 释放, 重新点击锁定)

---

### Phase 8: 集成与主循环

**目标**: orchestrator (消息路由 + 主循环), 等价 `main.js`。

**任务清单**:
- [ ] `scripts/map3d/game_main.gd` (orchestrator):
  - [ ] 连接状态回调 (`onOpen` / `onClose` / `onError` / `onDecodeFail` / `onSent`): 日志 + 连接状态指示
  - [ ] 消息路由:
    - [ ] `LOGIN` (2001/2002): 登录成功/失败
    - [ ] `INIT_DATA` (2012): 坐标预校准 (出生点锚点), 创建玩家模型
    - [ ] `STATE_DATA` (2016): 更新其他玩家位置/HP, 击杀/死亡计数
    - [ ] `ENTER_RES` (2018): 进入地图成功/失败
    - [ ] `MAP_DATA` (2026): 坐标校准 (地图中心), 构建地图
    - [ ] `BULLET` (2023): 子弹实体 (其他玩家视野)
    - [ ] `BULLET_WALL_HIT` (2027): 墙体火花 + 清除子弹
    - [ ] `HIT_PLAYER` (2024): 命中特效 + 清除子弹
    - [ ] `PLAYER_HURT` (2025): HP 更新 + 闪烁 + 死亡计数
    - [ ] `SHOOT` (2022): 射击被拒绝 (冷却/子弹上限/睡觉中/无效距离)
    - [ ] `CHAT` (2029): 聊天消息
    - [ ] `SLEEP` (2031): 床占用状态
    - [ ] `PONG` (2014): RTT 计算
  - [ ] 主循环 (`_process`):
    - [ ] 移动/重力/校正 (Phase 4)
    - [ ] 床交互提示 (Phase 6)
    - [ ] 视角模型回弹 (z 轴 lerp, dt×12)
    - [ ] 连发 (冷却到则 `shoot()`)
    - [ ] 其他玩家插值/遮挡 (Phase 4)
    - [ ] 子弹实体生命周期 (2000ms 淡出, 2500ms 清除)
    - [ ] 伤害数字飘升 (vy=2, 重力 -2, 1s 淡出)
    - [ ] 坐标校准面板 (100ms 更新)
    - [ ] 小地图 (每帧绘制)
    - [ ] 渲染 (`RenderingServer` 或自动)
- [ ] 控制台按钮 (连接/登录/注册/进入地图)
- [ ] RTT 探测 (每 2500ms 发 `MAP3D_PING`)
- [ ] 输入发送 (80ms 间隔, 方向量化, 贴墙探测)

**文件变更**:
- 新建: `scripts/map3d/game_main.gd`
- 修改: `scenes/map3d/main.tscn` (挂载 `game_main.gd`)

**验收标准**:
- 完整游戏循环: 连接 → 登录 → 进入地图 → 移动/射击/聊天/床交互
- 全部消息路由正确
- 主循环流畅 (移动/重力/校正/插值/遮挡/特效)
- 输入发送 (80ms 间隔, 贴墙探测)
- RTT 探测 (2500ms 间隔)

**验证方法**:
- 运行 `main.tscn`, 完整游戏循环
- 连接服务器, 确认消息路由正确
- 测试移动/射击/聊天/床交互
- 检查输入发送 (80ms 间隔), RTT 探测 (2500ms 间隔)

---

### Phase 9: 验收与打磨

**目标**: 行为等价性验收, 性能优化, 代码清理。

**任务清单**:
- [ ] 行为等价性验收清单 (§5)
- [ ] 性能优化:
  - [ ] 网格实例化 (墙/床/玩家/子弹): `MultiMeshInstance3D` 或对象池
  - [ ] 材质/纹理复用 (避免每帧创建)
  - [ ] 射线检测优化 (空间分区, 如四叉树)
- [ ] 代码清理:
  - [ ] 移除调试日志
  - [ ] 统一命名风格 (GDScript snake_case)
  - [ ] 添加注释 (等价 three.js 版本的注释)
- [ ] 文档更新:
  - [ ] README.md (运行方法/目录结构/模块依赖)
  - [ ] AGENTS.md (更新 3D 场景说明)

**验收标准**:
- 行为等价性清单全部通过 (§5)
- 性能: 60fps (中端设备), 无卡顿
- 代码: 无警告, 命名一致, 注释完整

**验证方法**:
- 运行完整游戏循环, 对照 three.js 版本逐项检查
- 性能分析 (Godot 内置 profiler 或 `--print-fps`)
- 代码审查 (无警告, 命名一致)

---

## 5. 行为等价性验收清单

> 逐项对照 three.js 版本, 确认行为一致。

### 5.1 网络协议

- [ ] 连接: `wss://mfavant.duckdns.org:20026`, binaryType=arraybuffer (Godot: `WebSocketPeer` 默认二进制)
- [ ] 登录: userId/password/version, ret=0 成功, ret=1006 版本不匹配
- [ ] 注册: userId/password, 返回 userRecordID
- [ ] 进入地图: mapId=4 (DEFAULT_MAP_ID), ret=0 成功, ret=1005 地图满
- [ ] 聊天: 120 字符上限, 60 行截断
- [ ] RTT 探测: 每 2500ms 发 `MAP3D_PING`, 显示 ms
- [ ] 输入发送: 80ms 间隔, 方向量化 ×2 取整

### 5.2 坐标校准

- [ ] `MAP_DATA_SCALE=1000`: 服务器坐标 ÷1000 得本地单位
- [ ] `coordOffset`: 首次收到 `INIT_DATA` 时若 |坐标| >10000 建立偏移
- [ ] `MAP_DATA` 重新校准: 地图中心 (centerX/centerZ), 平移已放置位置
- [ ] `loc(v)`: 绝对坐标 → 本地坐标
- [ ] `GROUND_Y_DEFAULT=500000`: 默认地面高度, 实际以服务器 `groundY` 为准

### 5.3 移动/碰撞

- [ ] `MOVE_SPEED=7`, `GRAVITY=28`, `JUMP_SPEED=10`, `EYE_HEIGHT=2.0`, `PLAYER_RADIUS=0.6`
- [ ] 移动方向合成: 键盘 WASD + 触控摇杆, 归一化
- [ ] AABB 碰撞解析: 最小穿透轴, X/Z 较浅轴完全移出
- [ ] 贴墙探测: 向 X/Z 各轴探测 1.0 单位, 被推回则该轴置零
- [ ] 服务器权威校正: 偏差 >5 单位 (平方 25) 瞬移, 否则平滑逼近 (单次 ≤2 单位/帧, dt×12 插值)
- [ ] 地面检测: `pos.y <= GROUND_Y` 重置 velY, onGround=true

### 5.4 战斗

- [ ] `SHOOT_DIST=200`, `SHOOT_COOLDOWN=140ms`
- [ ] 方向量化 ×10000 取整
- [ ] 本地射线检测: 数学射线-AABB 求交, 返回最近命中点
- [ ] 曳光线: 颜色 0xffee66, opacity 0.8, 0.8s 淡出
- [ ] 墙体火花: 7 个球 (0.06) + 随机速度 (×3.2), 颜色 0xcfd8e4, 0.4s 淡出, 重力 -4
- [ ] 命中特效: 10 个球 (0.08) + Ring (0.3-0.8), 颜色 0xff6633/0xff3333, 0.6s 淡出, 重力 -9.8
- [ ] 伤害数字: Label3D, 颜色 #ff4444, 飘升 (vy=2, 重力 -2), 1s 淡出
- [ ] 子弹实体: Sphere (0.18) + 轨迹线, 颜色 0xffee44/0xffaa33, 2000ms 淡出, 2500ms 清除
- [ ] 连发: `session.firing` 持续时, 每 140ms 自动射击

### 5.5 玩家模型

- [ ] 身体: Capsule (0.5×1.0), 颜色 0x20c997 (自己) / 0x3aa0ff (他人), emissive 0x0a4d3a/0x1a5080
- [ ] 头: Sphere (0.35), 颜色 0xf0c090
- [ ] 眼睛: Sphere (0.05), 颜色 0x111111
- [ ] 手臂: Capsule (0.15×0.8), 颜色 0x169970/0x2a7ad0
- [ ] 腿: Capsule (0.18×0.7), 颜色 0x1a2540
- [ ] 枪: Box (0.12×0.14×0.5), 颜色 0x222831, metalness 0.6
- [ ] 名称标签: Label3D, 颜色 #ffcc44, 位置 y=2.6
- [ ] 插值: 位置 lerp (dt×12), 突变 >5 单位直接同步, 朝向 lerp (dt×10)
- [ ] 墙体遮挡: 射线检测, 被挡住时隐藏

### 5.6 床交互

- [ ] `nearestFreeBed()`: XZ 半径 3.5
- [ ] 上床: 位置锁定床上, 冻结输入, 隐藏枪, 视角后仰 0.35rad
- [ ] 下床: 恢复输入, 显示枪
- [ ] 床占用状态: 床垫高亮 (琥珀色 0xc8862a + emissive 0x3a2408, 空床原色 0x7a5c3e)

### 5.7 UI

- [ ] 遥测条: 连接状态/userId/mapId/seq/rtt/在线
- [ ] 控制台: WS 地址/userId/password/clientVersion 输入框 + 连接/登录/注册/进入地图按钮
- [ ] 聊天: 输入框 + 发送按钮, Enter 发送, ESC 关闭
- [ ] HP 条: ProgressBar + 文本, 受伤时红色闪烁 (0.5s 淡出)
- [ ] 击杀播报: 4s 自动移除
- [ ] 统计: K/D/在线
- [ ] 小地图: 墙体 (矩形) + 本机 (绿点 + 朝向线) + 其他玩家 (蓝点) + 边界, MAP_EXTENT=60
- [ ] 漂移仪表: 基线 + 折线 + 当前采样点, 颜色 (good=#6fe9b0, warn=#ffc857), max=20
- [ ] 坐标校准: 100ms 更新, 40 点缓冲
- [ ] 床提示: 靠近空床显示"按 E 上床睡觉", 睡觉中显示"睡觉中 · 按 E 起床"
- [ ] 触控提示: 移动端提示文本

### 5.8 光照/渲染

- [ ] 背景色 0x0a1322
- [ ] 雾效: 80-400
- [ ] ACES tone mapping, exposure 1.15
- [ ] Sun (DirectionalLight3D): 暖色 0xffeecc, 强度 ×π, 投影 2048×2048, shadow camera ±120
- [ ] Moon (DirectionalLight3D): 冷色 0x5f7fb8, 强度 ×0.35π, 不投影
- [ ] 环境光 (HemisphereLight 等价)
- [ ] Torch (OmniLight3D): 暖色 0xffc98a, 强度 17.5, 距离 30, 跟随相机, 默认隐藏
- [ ] 地面: PlaneMesh 2000×2000 + 程序化纹理 (深蓝底 #0e1a2e + 网格线 #1a2f4e, repeat 40×40), roughness 0.95
- [ ] 网格辅助线 (GridHelper 等价)

---

## 6. 风险与回滚

### 6.1 风险

| 风险 | 影响 | 缓解 |
|---|---|---|
| 渲染器切换 (gl_compatibility → Forward+) | 影响现有 2D 场景 | Phase 0 验证 2D 场景在 Forward+ 下正常; 若异常, 回退 gl_compatibility 并测试 3D 效果 |
| 纯数学碰撞 vs 物理引擎 | 行为差异 | 严格对齐 three.js 版本的 AABB 解析逻辑, 逐行对照 |
| 字体/纹理资产缺失 | UI 渲染异常 | Phase 0 准备字体; 程序化生成纹理 (地面网格) |
| 触控输入 (移动端) | 测试困难 | 用模拟器 (Godot 内置 或 Android/iOS 模拟器) 测试 |
| 网络延迟/丢包 | 移动预测漂移 | 服务器权威校正 (平滑逼近 + 瞬移), 贴墙探测 |

### 6.2 回滚

- 每个 Phase 独立提交 (git commit), 失败可回滚到上一 Phase。
- 不动现有 2D 代码 (`scripts/networking/`, `scenes/proto_test/`, `scenes/characters/`), 新建 `map3d/` 命名空间。
- 主场景切换可选: 保留 `proto_test` 作为备用 (F6 运行), 主场景设为 `map3d/main.tscn`。

---

## 7. 附录

### 7.1 常量表 (config.js → config.gd)

| 常量 | 值 | 说明 |
|---|---|---|
| `SHOOT_DIST` | 200 | 射程 (单位) |
| `SHOOT_COOLDOWN` | 140 | 射击冷却 (ms) |
| `MOVE_SPEED` | 7 | 移动速度 (单位/秒) |
| `GRAVITY` | 28 | 重力加速度 |
| `JUMP_SPEED` | 10 | 跳跃初速度 |
| `INPUT_SEND_SPEED` | 2 | 输入发送方向量化步长 |
| `TELEPORT_SNAP_DIST_SQ` | 25 | 位置突变检测阈值 (平方, 5 世界单位) |
| `EYE_HEIGHT` | 2.0 | 视点高度 |
| `PLAYER_RADIUS` | 0.6 | 玩家碰撞半径 |
| `MAP_DATA_SCALE` | 1000 | 服务器坐标缩放 |
| `MAP_EXTENT` | 60 | 小地图半宽 (世界单位) |
| `GROUND_Y_DEFAULT` | 500000 | 地面高度默认值 |
| `LOOK_TOUCH_SENS` | 0.0045 | 触屏瞄准灵敏度 |
| `MOUSE_SENS` | 0.0022 | 鼠标灵敏度 |
| `CHAT_MAX_LEN` | 120 | 聊天字符上限 |
| `CHAT_LINE_MAX` | 60 | 聊天行数上限 |
| `RTT_INTERVAL` | 2500 | RTT 探测间隔 (ms) |
| `INPUT_SEND_INTERVAL` | 80 | 输入发送间隔 (ms) |
| `DEFAULT_MAP_ID` | 4 | 默认地图 ID |

### 7.2 协议消息清单 (MAP3D, cmd 2012-2031)

| cmd | 消息 | 方向 |
|---|---|---|
| 2012 | `ProtoCSMap3DNotifyInitData` | 服务器 → 客户端 |
| 2013 | `ProtoCSReqMap3DPing` | 客户端 → 服务器 |
| 2014 | `ProtoCSResMap3DPong` | 服务器 → 客户端 |
| 2015 | `ProtoCSReqMap3DInput` | 客户端 → 服务器 |
| 2016 | `ProtoCSMap3DNotifyStateData` | 服务器 → 客户端 |
| 2017 | `ProtoCSMap3DEnterReq` | 客户端 → 服务器 |
| 2018 | `ProtoCSMap3DEnterRes` | 服务器 → 客户端 |
| 2019 | `ProtoCSMap3DLeaveReq` | 客户端 → 服务器 |
| 2020 | `ProtoCSMap3DLeaveRes` | 服务器 → 客户端 |
| 2021 | `ProtoCSReqMap3DShoot` | 客户端 → 服务器 |
| 2022 | `ProtoCSResMap3DShoot` | 服务器 → 客户端 |
| 2023 | `ProtoCSMap3DNotifyBullet` | 服务器 → 客户端 |
| 2024 | `ProtoCSMap3DNotifyHitPlayer` | 服务器 → 客户端 |
| 2025 | `ProtoCSMap3DNotifyPlayerHurt` | 服务器 → 客户端 |
| 2026 | `ProtoCSMap3DNotifyMapData` | 服务器 → 客户端 |
| 2027 | `ProtoCSMap3DNotifyBulletWallHit` | 服务器 → 客户端 |
| 2028 | `ProtoCSReqMap3DChat` | 客户端 → 服务器 |
| 2029 | `ProtoCSMap3DNotifyChat` | 服务器 → 客户端 |
| 2030 | `ProtoCSReqMap3DSleep` | 客户端 → 服务器 |
| 2031 | `ProtoCSMap3DNotifySleep` | 服务器 → 客户端 |

### 7.3 运行方法

```bash
GODOT=/Applications/Godot.app/Contents/MacOS/Godot

# 运行 3D 场景
"$GODOT" --path . scenes/map3d/main.tscn

# 运行主场景 (若已切换)
"$GODOT" --path .

# 无头冒烟测试
"$GODOT" --headless --path . --quit-after 2
```

---

## 8. 执行顺序建议

1. **Phase 0-1**: 先搭骨架 + 网络层, 确保能连接服务器 (登录/聊天/RTT)。
2. **Phase 2-3**: 再构建 3D 场景 + 地图, 确保墙/床渲染正确。
3. **Phase 4-5**: 然后玩家控制器 + 武器, 确保移动/射击/碰撞正确。
4. **Phase 6-7**: 接着 UI/HUD + 触控输入, 确保全部 UI 元素正常。
5. **Phase 8-9**: 最后集成 + 验收, 确保完整游戏循环 + 行为等价。

每个 Phase 完成后提交 (git commit), 通过验收后再进入下一 Phase。失败可回滚到上一 Phase。

---

**文档结束**。开始执行时, 从 Phase 0 开始, 逐项推进。