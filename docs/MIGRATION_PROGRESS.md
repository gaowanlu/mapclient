# AVANT MAPSVR·3D — three.js → Godot 迁移进度追踪

> 本文件是迁移执行的**主控进度表**。每完成一个 Phase 在此登记状态、决策与验收结果。
> 详细实现记录见各 Phase 的分节日志（本文件末尾 / `docs/` 下的分文档）。
> 源计划: `docs/MIGRATION_PLAN_3D_SHOOTER.md`

---

## 全局状态

| Phase | 名称 | 状态 | 验收 | 完成时间 |
|---|---|---|---|---|
| 0 | 决策与骨架 | ✅ 完成 | ✅ 3D+2D 场景均无报错加载 | 2026-12-14 |
| 1 | 网络与协议层 | ✅ 完成 | ✅ 无头运行 exit 0, 无报错 | 2026-12-14 |
| 2 | 3D 场景基础 | ✅ 完成 | ✅ 无头运行 exit 0, 无报错 | 2026-12-14 |
| 3 | 地图/床构建 | ✅ 完成 | ✅ 无头运行 exit 0, 无报错 | 2026-12-14 |
| 4 | 玩家控制器 | ⏳ 进行中 | — | — |
| 5 | 武器与战斗 | ⬜ 未开始 | — | — |
| 6 | UI/HUD | ⬜ 未开始 | — | — |
| 7 | 触控输入 | ⬜ 未开始 | — | — |
| 8 | 集成与主循环 | ⏳ 未开始 | — | — |
| 9 | 验收与打磨 | ⬜ 未开始 | — | — |

状态图例: ⬜ 未开始 · ⏳ 进行中 · ✅ 完成并通过验收 · ⚠️ 有风险/回滚

---

## 关键决策记录 (Decision Log)

### D-001 · 渲染器选择 → **Forward+**
- **决策**: 切换 `project.godot` 的 `renderer/rendering_method` 为 `forward_plus`。
- **理由**: 3D FPS 需要阴影 (PCF soft)、雾效、PBR 材质、ACES tone mapping。gl_compatibility 渲染器阴影/雾效质量受限，无法等价还原 three.js 视觉。计划 §3.1 推荐选项 A。
- **影响**: 项目级改动，影响现有 2D 场景。需在 Phase 0 验证 2D 场景 (proto_test_ui / characters demo) 在 Forward+ 下正常加载。
- **回滚方案**: 若 2D 异常，回退 `gl_compatibility` 并测试 3D 效果。

### D-002 · 字体来源 → **先用 Godot 默认字体，后续替换**
- **决策**: Phase 0 用 `ThemeDB.fallback_font` (Godot 默认字体) 跑通 UI，不阻塞主线。
- **后续**: 下载 Chakra Petch / Inter / JetBrains Mono (Google Fonts) 导入为 `FontFile`，放入 `assets/fonts/`，在 Phase 6 (UI/HUD) 统一替换。
- **理由**: 避免字体下载/导入的网络与导入流程阻塞核心迁移；字体是纯视觉问题，不影响行为等价。

### D-003 · 窗口/缩放设置 → **保持项目级设定**
- **决策**: 保持 `project.godot` 现有窗口设置 (640×360 整数缩放到 1280×720, stretch mode `viewport` + `keep_height` + `integer`)。
- **理由**: 计划 §3.1 允许"接受项目级设定"。3D 场景在 640×360 渲染并整数放大到 1280×720，与项目像素风一致，且不破坏 2D demo 的设定。不在 3D 场景内单独禁用整数缩放（Godot 不支持按场景覆盖）。

### D-004 · 物理/碰撞方案 → **纯数学，不用物理引擎**
- **决策**: 不使用 Godot 物理引擎 (CharacterBody3D / move_and_slide / RayCast)，全部用数学解析 (AABB 最小穿透轴 + 轴向探测 + 数学射线-AABB 求交)。
- **理由**: three.js 版本本身就是纯数学；服务器是权威，客户端只是预测。引入 Godot 物理引擎会引入碰撞检测差异 (epsilon、穿透解析算法不同)，破坏行为等价。

### D-005 · 目录命名空间 → **新建 `map3d/`，不动现有 2D/demo 代码**
- **决策**: 新建 `scripts/map3d/` + `scenes/map3d/`，复用 `scripts/proto_res/` 协议层。
- **理由**: 隔离 3D FPS 代码与现有 2D 农场 demo / proto_test，避免相互影响。

### D-006 · 模块装配 → **场景单例 orchestrator，不用 autoload**
- **决策**: `state` / `net` / `ui_manager` 等模块作为 `scenes/map3d/main.tscn` 场景树内的节点，由挂在根节点 `Main` 上的 `game_main.gd` (orchestrator) 统一装配；**不**在 `project.godot` 注册 `Map3DState` / `Map3DNet` autoload。
- **理由**:
  - **D-005 隔离原则**: autoload 会全局注入所有场景 (含现有 2D demo / proto_test)，其 `_process` 与共享状态在 3D 场景未运行时也存活，违背隔离。
  - **生命周期对齐**: three.js 的 module 单例 (import 的共享可变状态) 生命周期 = 3D 客户端页面；Godot 等价 = 3D 客户端场景树内的节点，而非项目级全局。
  - **逐 Phase 可独立验证**: 直接运行 `main.tscn` 即可，无全局副作用，不回写 `project.godot`。
- **影响**: 计划 §2.3 原 proposed 的 autoload 方案 (Map3DState / Map3DNet) 被本决策取代；`project.godot` 不新增 autoload 条目。模块间引用通过 orchestrator 注入 (`init(state)` / `init(net, state)`)，与 JS 的 import 共享单例语义等价。
- **回滚方案**: 若后续需要跨场景共享 3D 状态，再评估迁移到 autoload (届时需处理与 2D demo 的隔离)。

---

## Phase 0 — 决策与骨架

**目标**: 确定渲染器/字体/目录骨架, 搭好可运行的空场景。

**任务清单**:
- [x] 决策渲染器 (D-001: Forward+)
- [x] 决策字体来源 (D-002: 默认字体)
- [x] 决策窗口设置 (D-003: 保持项目级)
- [x] 创建目录骨架: `scripts/map3d/` + `scenes/map3d/` (+ `assets/fonts/`)
- [x] 创建 `scenes/map3d/main.tscn` (空 Node3D + WorldEnvironment: 背景 0x0a1322 + 雾效 + ACES)
- [x] 验证: 运行空场景, 确认渲染器/窗口设置正确

**验收结果** (2026-12-14):
- ✅ `main.tscn` 无头运行 exit 0, 无报错。
- ✅ 切换 Forward+ 后, 现有 2D 场景 (`proto_test_ui.tscn` / `control.tscn`) 均正常加载 (exit 0)。
- ⚠️ 无头模式无法视觉验证雾效/背景色, 但 Environment 配置已就位 (背景 0x0a1322, 线性雾近似, ACES tonemap exposure 1.15)。
- 主场景切换 (D-003 附注): 暂不切换 `run/main_scene`, 保留 `proto_test_ui.tscn` 为默认; 3D 场景用 `--path . scenes/map3d/main.tscn` 显式运行。Phase 8/9 集成时再定最终主场景。

---

## Phase 1 — 网络与协议层

**目标**: 建立连接 → 登录 → 聊天 → 收发协议消息, 等价 `config.js` / `state.js` / `proto.js` / `net.js`。

**任务清单**:
- [x] `scripts/map3d/config.gd`: 常量 (mirror `config.js`, 全部 20 个常量)
- [x] `scripts/map3d/state.gd`: 场景单例, 含 `session` (Dictionary) / `store` (Dictionary) / `conn` (WebSocketPeer 引用) + `loc(v)` 坐标校准函数
- [x] `scripts/map3d/proto_adapter.gd`: 封装 `scripts/proto_res/` 的 encode/decode (ProtoPackage 信封), 暴露 `encode(cmd, type, obj)` / `decode(bytes)`
- [x] `scripts/map3d/net.gd`: WebSocket 传输 (基于 `WebSocketPeer`, mirror `net.js` 的 `open()/send()/onMessage(cmd,handler)` + 回调注册), 逐帧 `_poll()`
- [x] `scripts/map3d/ui_manager.gd` (最小版): 日志面板 (`#log` 等价), `setConn()` 连接状态指示
- [x] 连接控制台 UI: WS 地址 / userId / password / clientVersion 输入框 + 连接/登录/注册/进入地图按钮
- [x] 消息路由: `LOGIN` (2001/2002) / `CREATE_USER` (3003/3004) / `CHAT` (2028/2029) / `PING/PONG` (2013/2014)
- [x] RTT 探测: 每 2500ms 发 `MAP3D_PING`, 显示 RTT
- [x] 输入发送定时器 (80ms 间隔, Phase 1 stub: 仅更新 lastSeq)

**文件变更**:
- 新建: `scripts/map3d/{config,state,proto_adapter,net,ui_manager,game_main}.gd`
- 新建: `scenes/map3d/hud/{telemetry_bar,console_panel,chat_panel,hud}.tscn`
- 修改: `scenes/map3d/main.tscn` (挂载 `game_main.gd`, 添加 HUD CanvasLayer → hud.tscn)

**验收结果** (2026-12-14):
- ✅ `main.tscn` 无头运行 exit 0, 无报错。
- ✅ 协议层编译链完整: `proto_adapter.gd` (33 消息注册表) → `net.gd` (WebSocket 传输) → `ui_manager.gd` (HUD 逻辑) → `game_main.gd` (orchestrator)。
- ✅ 节点装配正确: `game_main.gd` 创建 `State`/`Net` 子节点, 通过 `init()` 注入引用; `ui_manager.gd` 通过 `get_node()` 访问 HUD 节点树。
- ✅ 消息路由注册: LOGIN (2002) / CREATE_USER (3004) / CHAT (2029) / PING-PONG (2013/2014)。
- ✅ RTT 探测定时器 (2500ms 间隔) + 输入发送定时器 (80ms 间隔, Phase 1 stub)。
- ⚠️ 无头模式无法视觉验证 UI 渲染, 但节点树装配正确 (TelemetryBar/ConsolePanel/ChatPanel 均正确缓存)。

**技术决策**:
- **D-006 (模块装配)**: 场景单例 orchestrator, 不用 autoload。`state`/`net`/`ui_manager` 作为 `main.tscn` 场景树内的节点, 由 `game_main.gd` 统一装配。
- **GDScript 方法命名**: 避免与原生 `Object`/`Node` 方法冲突 (如 `connect`→`open`, `is_connected`→`is_socket_connected`)。
- **类型推断修复**: `proto_adapter.gd` 中字典键 (Variant) 和动态调用 (Object 类型) 需显式类型标注 (`str(key)`, `PackedByteArray`, `int`)。

---

## Phase 2 — 3D 场景基础

**目标**: 构建静态 3D 场景 (灯光/地面/网格/相机/视角模型), 等价 `scene.js`。

**任务清单**:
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

**文件变更**:
- 新建: `scripts/map3d/scene_builder.gd` (479 行)
- 修改: `scenes/map3d/main.tscn` (移除静态 WorldEnvironment, 添加 SceneBuilder 节点)

**验收结果** (2026-12-14):
- ✅ `main.tscn` 无头运行 exit 0, 无报错。
- ✅ 雾效属性名修复: `fog_enable` → `fog_enabled` (Godot 4 官方属性名带 "d"; 原代码用不存在的属性 `fog_enable`, 赋值静默失败, 雾效未启用)。
- ✅ 行为等价核对: 提灯跟随相机 (等价 `main.js:357/399` 的 `torch.position.copy(camera.position)`), 雾参数 (80/400/线性) 与 three.js `Fog(0x0a1322, 80, 400)` 一致。
- ⚠️ 无头模式无法视觉验证雾效/光照, 但 Environment/灯光属性均已正确设置。

**技术决策**:
- **雾效方案**: three.js `THREE.Fog` 是线性距离雾; Godot 4 `Environment` 的 `fog_mode=FOG_MODE_DEPTH` (深度雾) + `fog_depth_curve=1.0` (线性) 即其精确等价。计划 §3.6 原推荐 `VolumetricFog`, 但体积雾视觉特性不同 (有高度/密度衰减, 非纯距离), `FOG_MODE_DEPTH` 才是更准确的等价方案。
- **光照近似**: Godot 无 HemisphereLight/AmbientLight, 用 OmniLight3D (天空) / DirectionalLight3D (地面) 近似, 已在代码注释中说明。

---

## Phase 3 — 地图/床构建

**目标**: 由服务器 `MAP_DATA` 配置构建地图 (墙/床), 等价 `world.js`。

**任务清单**:
- [x] `scripts/map3d/world_builder.gd`: 地图/床构建 (mirror `world.js`)
  - [x] `add_box(x, yRel, z, w, h, d, color, collide)`: 创建 `MeshInstance3D` (BoxMesh) + `StandardMaterial3D`, 位置 (x, GROUND_Y + yRel, z), 投影; 若 `collide`, 加入 `store.obstacles` / `obstacleMeshes`
  - [x] `build_map_from_server(data)`: 解析 `ProtoCSMap3DNotifyMapData`, 清理旧地图, 构建墙/床
  - [x] 坐标缩放: 所有服务器坐标除以 `MAP_DATA_SCALE=1000`
  - [x] `build_bed(bd)`: 床网格 (床架 0.3 高 + 床垫 0.22 高 + 枕头 0.14 高 + 床头板 0.7 高), rotY 除以 1000 得弧度, 不参与碰撞
  - [x] `set_bed_sleeper(bedId, userId)`: 占用时床垫高亮 (琥珀色 0xc8862a + emissive 0x3a2408, 空床原色 0x7a5c3e)
  - [x] `clear_beds()`: 清理床网格
- [x] 坐标校准: `INIT_DATA`/`MAP_DATA` 到达时建立 `coordOffset`, 平移已放置位置 (mirror `main.js:55-78, 144-170`)
- [x] 地面高度: `session.GROUND_Y = data.groundY` (服务器为准), 更新 Ground/GridHelper/Sun 位置

**文件变更**:
- 新建: `scripts/map3d/world_builder.gd` (325 行)
- 修改: `scripts/map3d/scene_builder.gd` (新增 `get_ground()`/`get_grid()`/`get_sun()` 公共 API, 供 world_builder 更新 GROUND_Y 时用)

**验收结果** (2026-12-14):
- ✅ `main.tscn` 无头运行 exit 0, 无报错。
- ✅ 行为等价核对: 床构建逻辑 (床架/床垫/枕头/床头板) 与 `world.js` 一致, 坐标缩放 (÷1000) 正确。
- ✅ 公共 API 设计: `world_builder` 通过 `init(scene, state, scene_builder, ui)` 注入依赖, 与 JS 的 import 共享单例语义等价。
- ⚠️ 无头模式无法视觉验证墙/床渲染, 但 Mesh/Material 属性均已正确设置。

**技术决策**:
- **D-006 (模块装配)**: `world_builder` 作为场景单例节点, 由 `game_main.gd` (orchestrator) 通过 `init()` 注入依赖 (scene/state/scene_builder/ui)。
- **床交互**: 床垫材质 (`StandardMaterial3D`) 动态更新 `albedo_color` / `emission` 以反映占用状态 (琥珀色高亮 vs 原色), 等价 `world.js` 的 `setBedSleeper()`。
- **日志转发**: `world_builder._log()` 转发到 `ui_manager.log()`, 与 JS 的 `log()` 一致 (无全局 log 函数)。

---

## Phase 4 — 玩家控制器

**目标**: 移动/碰撞/相机/床交互, 等价 `player.js` + `main.js` 的移动/重力/校正逻辑。

**任务清单**:
- [ ] `scripts/map3d/player_controller.gd`: 玩家移动/碰撞/相机/床交互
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

*最后更新: 2026-12-14 · Phase 4 进行中*