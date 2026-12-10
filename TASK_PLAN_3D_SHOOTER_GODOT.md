# AVANT · MAPSVR 3D 服务器权威客户端 —— Godot 移植任务计划

> 目标：把 `websocket_pb_3d_shooter.html`（Three.js + WebSocket + Protobuf 的服务器权威 3D 射击客户端）的**全部功能**，移植为本项目的 **Godot 4.x（GDScript）3D 游戏版本**，并复用项目现有基础设施（protobuf 生成代码、WebSocket 客户端、状态机、全局数据类型）。
>
> 约定：
> - 本计划中的"服务器权威"指：位置/碰撞/伤害/床占用等**判定以服务器为准**，客户端只做**本地预测 + 平滑校正**。
> - 坐标系：服务器以地图中心 `(500000, 500000)` 为绝对坐标基准，且 `MAP_DATA_SCALE = 1000`（本地单位 × 1000）。移植时必须保留**坐标校准/平移**逻辑，使人物出生点落在建筑地图中心 `(0,0)`。
> - 所有新增代码遵循项目现有风格：`class_name` 全局类、`snake_case` 文件名、LF 行尾、文件名大小写与引用完全一致（`.gitattributes` 已强制 `case-sensitive`）。

---

## 0. 现状盘点（可直接复用的资产）

在动手前，先确认项目里**已经存在**、可以直接拿来用的东西，避免重复造轮子：

| 现有资产 | 路径 | 用途 |
| --- | --- | --- |
| 信号式 WebSocket 客户端 | `scenes/proto_test/ws_proto_client.gd` | `WebSocketPeer` 轮询 + `ProtoPackage` 拆/封包，向上暴露 `signal_connected / signal_disconnected / signal_message(cmd, payload)`。**建议提升为公共网络层**。 |
| 原始 WS 客户端（带自动登录） | `scripts/networking/ws_demo.gd` | `class_name WSDemo`，演示登录请求流程，可作为参考。 |
| Protobuf 生成代码 | `scripts/proto_res/*.gd` | 已包含 `ProtoPackage`、`ProtoCSReqLogin`、`ProtoCSMap3DNotifyInitData`、`ProtoCSMap3DNotifyStateData`、`ProtoMap3DPlayerPayload`、`ProtoCSReqMap3DShoot`、`ProtoCSMap3DNotifyMapData`、`ProtoCSMap3DNotifySleep` 等**全部 Map3D 消息类**。**不要手改**，只能经 godobuf 重新生成。 |
| 协议命令/字段元数据 | `scripts/proto_res/proto_cmd.gd`、`proto_message_head.gd` | `ProtoCmd` 常量、`PBField/PBPacker` 等。 |
| 状态机基类 | `scripts/state_machine/node_state_machine.gd`、`node_state.gd` | `class_name NodeStateMachine / NodeState`，用于玩家状态（idle/walk/jump/crouch/sleep/dead）管理。 |
| 全局数据类型 | `scripts/globals/data_types.gd` | `class_name DataTypes`。 |
| 2D/3D 测试场景 | `scenes/test/test_scene_3d.tscn` 等 | 现有 3D 场景参考。 |
| 交互/伤害组件 | `scenes/components/hit_component.gd`、`hurt_component.gd`、`interactable_component.gd` | 可参考其"组件挂载"思路来做床交互、受击判定。 |

**关键命令号速查**（与服务器 `protocol/proto_*.proto` 一致，HTML 与 `proto_test_ui.gd` 的 `CMD_TO_CLASS` 已对齐）：

```
2001 CS_REQ_LOGIN        2002 CS_RES_LOGIN
2012 CS_MAP3D_NOTIFY_INIT_DATA      2013 CS_REQ_MAP3D_PING
2014 CS_RES_MAP3D_PONG             2015 CS_REQ_MAP3D_INPUT
2016 CS_MAP3D_NOTIFY_STATE_DATA   2017 CS_MAP3D_ENTER_REQ
2018 CS_MAP3D_ENTER_RES           2019 CS_MAP3D_LEAVE_REQ
2020 CS_MAP3D_LEAVE_RES           2021 CS_REQ_MAP3D_SHOOT
2022 CS_RES_MAP3D_SHOOT           2023 CS_MAP3D_NOTIFY_BULLET
2024 CS_MAP3D_NOTIFY_HIT_PLAYER  2025 CS_MAP3D_NOTIFY_PLAYER_HURT
2026 CS_MAP3D_NOTIFY_MAP_DATA    2027 CS_MAP3D_NOTIFY_BULLET_WALL_HIT
2028 CS_REQ_MAP3D_CHAT            2029 CS_MAP3D_NOTIFY_CHAT
2030 CS_REQ_MAP3D_SLEEP          2031 CS_MAP3D_NOTIFY_SLEEP
3003 CS_REQ_CREATE_USER          3004 CS_RES_CREATE_USER
```

---

## 1. 目标目录结构（建议）

为 3D 版本单独开一个命名空间，避免与现有 2D demo 混淆：

```
scenes/avant3d/
  avant3d_main.tscn            # 主场景：3D 世界 + HUD + 控制台 的根
  console_ui.tscn               # 左侧连接控制台（可折叠）
  hud.tscn                     # HUD 层（准星/血条/小地图/聊天/统计/击杀播报）
  player_rig.tscn               # 玩家骨架：CharacterBody3D + Camera3D + 手部视图模型
  gun_viewmodel.tscn            # 第一人称枪械模型
  bed.tscn                     # 床（床架/床垫/枕头/床头板）
  bullet.tscn                   # 子弹（球 + 曳光拖尾）
  chat.tscn                    # 聊天面板

scripts/avant3d/
  net/
    proto_gateway.gd             # 消息路由：cmd -> 处理函数；封装 send_inner(type, obj, cmd)
    net_session.gd               # 会话状态：selfId / 连接状态 / RTT / seq / 在线数
  world/
    map_builder.gd               # 由服务器 MAP_DATA 构建盒体/床/地面/网格
    coord_calibrator.gd          # 坐标校准（绝对 -> 本地，MAP_DATA_SCALE）
  player/
    player_controller.gd         # 移动/重力/碰撞/AABB 解析/服务器校正
    player_camera.gd             # yaw/pitch、指针锁定、鼠标/触屏视角
    input_manager.gd             # 键鼠/触屏输入归一化为 dirX/dirY/dirZ
    player_state.gd              # 继承 NodeState：idle/walk/jump/crouch/sleep/dead
  combat/
    weapon.gd                   # 射击冷却、射线、曳光、后坐力
    projectile.gd                # 子弹飞行/生命期/清理
    hit_effects.gd               # 命中特效、墙体火花、伤害数字
  ui/
    telemetry_bar.gd             # 顶部遥测条
    drift_meter.gd               # 签名仪表：服务器权威漂移监控
    minimap.gd                   # 小地图
    hp_bar.gd                   # 生命条
    stats_panel.gd               # K/D/在线 统计
    killfeed.gd                  # 击杀播报
    chat_panel.gd                # 房间文字聊天

assets/avant3d/                  # 纹理/材质/音效（如有）
```

> 说明：`scripts/proto_res/` 与 `addons/godobuf/` 保持**只读/生成物**定位，不在其内新增手写代码。

---

## 2. 分阶段任务计划

### 阶段 P0 —— 基础设施与网络层（先打通"连得上、收得到、发得出"）

**目标**：在 Godot 里建立稳定的 WebSocket + Protobuf 双向通信，能完成登录/注册/进入地图的完整握手。

- [ ] **P0-1 提升网络层为公共模块**
  - 将 `scenes/proto_test/ws_proto_client.gd` 的逻辑提炼为 `scripts/avant3d/net/`（或直接在 `scripts/networking/` 下新建 `ws_proto_client.gd` 全局类），保持信号式 API：`signal_connected / signal_disconnected / signal_message(cmd, payload)`。
  - 提供 `connect_to_url(url)`、`close()`、`send(cmd, payload: PackedByteArray)`。
- [ ] **P0-2 封装 `proto_gateway.gd`**
  - 实现 `send_inner(type, obj, cmd)`：用 `PBPacker` 把消息对象编码为字节，塞进 `ProtoPackage.protocol`，再整体 `to_bytes()` 发送。
  - 实现接收侧 `cmd -> 处理函数` 的分发表（对应 HTML 的 `handlePkg(msg)`）。
- [ ] **P0-3 会话状态 `net_session.gd`**
  - 维护 `selfId`、连接状态机（offline/connecting/online/error）、`lastSeq`、`rtt`、在线人数。
- [ ] **P0-4 登录/注册/进入地图流程**
  - `CS_REQ_LOGIN(2001)` / `CS_REQ_CREATE_USER(3003)` / `CS_MAP3D_ENTER_REQ(2017)`。
  - 处理 `CS_RES_LOGIN(2002)`（含 `ERR_CLIENT_VERSION_MISMATCH=1006` 分支）、`CS_MAP3D_ENTER_RES(2018)`（含 `ERR_MAP_FULL=1005`）。
- [ ] **P0-5 RTT 探测**
  - 每 2.5s 发 `CS_REQ_MAP3D_PING(2013)`，用 `CS_RES_MAP3D_PONG(2014)` 的 `clientTime` 计算 `rtt = 本地时间 - clientTime`，`0 <= rtt < 60000` 才显示。

**验收**：能连上 `wss://mfavant.duckdns.org:20026`，完成登录，收到 `INIT_DATA(2012)` 与 `STATE_DATA(2016)`，控制台日志正确打印。

---

### 阶段 P1 —— 坐标校准与地图构建（服务器权威世界的落地）

**目标**：把服务器下发的地图数据（盒体/床/地面）在 Godot 里 1:1 重建，并保证坐标与服务器一致。

- [ ] **P1-1 坐标校准器 `coord_calibrator.gd`**
  - 复刻 HTML 的 `coordOffset / loc()` 逻辑：收到 `INIT_DATA(2012)` 时，若 `|x|>10000 || |z|>10000` 判定为绝对坐标，建立偏移锚点。
  - 收到 `MAP_DATA(2026)` 时用 `centerX/centerZ` **重新锚定到地图中心**，并平移所有已放置的人物/子弹位置（`localPos / serverPos / players / bullets`）。
  - 常量：`MAP_DATA_SCALE = 1000`，`GROUND_Y` 以服务器 `groundY` 为准。
- [ ] **P1-2 地图构建器 `map_builder.gd`**
  - 解析 `ProtoCSMap3DNotifyMapData`：`boxes[]`（`x,y,z,w,h,d,color,collide`）、`beds[]`、`groundY`、`centerX/centerZ`、`name`。
  - 每个盒体生成 `StaticBody3D + CollisionShape3D(BoxShape3D) + MeshInstance3D(BoxMesh)`，`color` 转 `Color`，`collide` 决定是否参与碰撞。
  - 地面：大 `PlaneMesh`（或 `BoxMesh` 压扁）+ 网格纹理（复刻 `makeGroundTexture()` 的 512×512 网格，`repeat 40×40`）。
  - 重建地图前先清理旧网格/碰撞体（复刻 `buildMapFromServer` 的清理逻辑）。
- [ ] **P1-3 光照与雾**
  - `WorldEnvironment` + `DirectionalLight3D`（太阳，`cast_shadow`，阴影贴图 2048，正交范围 ±120）、`OmniLight3D`（月亮冷色补光，不投影）、`DirectionalLight3D`（环境半球光可用 `WorldEnvironment` 的环境光替代）。
  - "提灯"：跟随相机的 `OmniLight3D`（暖色，进入地图后生效）。
  - 雾：`WorldEnvironment.fog_distance` / `FogProximity` 复刻 `THREE.Fog(0x0a1322, 80, 400)`。

**验收**：进入地图后能看到与服务器配置一致的盒体建筑、地面网格、床；坐标校准日志正确（"坐标校准(地图中心): (centerX,centerZ)→(0,0)"）。

---

### 阶段 P2 —— 玩家控制器（移动/碰撞/相机/状态机）

**目标**：实现第一人称移动、视角、跳跃、下蹲、重力、碰撞，以及与服务器位置的一致性。

- [ ] **P2-1 玩家骨架 `player_rig.tscn`**
  - `CharacterBody3D`（根）→ `Camera3D`（眼睛，`EYE_HEIGHT=2.0`）→ 手部视图模型挂点。
  - `PLAYER_RADIUS=0.6`，`MOVE_SPEED=7`，`GRAVITY=28`，`JUMP_SPEED=10`，`INPUT_SEND_SPEED=2`。
- [ ] **P2-2 视角控制 `player_camera.gd`**
  - 指针锁定（`Input.set_mouse_mode` / `Input.mouse_mode`），`mousemove` 累积 `yaw/pitch`，`pitch` 夹在 `±(π/2 - 0.05)`。
  - 灵敏度：鼠标 `0.0022`，触屏 `LOOK_TOUCH_SENS=0.0045`。
- [ ] **P2-3 移动与碰撞 `player_controller.gd`**
  - `computeMove(_f,_r)`：WASD/摇杆 → 相对 yaw 的前后左右，归一化 `mag`。
  - **AABB 最小穿透轴解析**（复刻 `collide(pos)`）：对每个障碍盒，按 X/Z 中穿透较浅的一轴完全移出，保证贴墙滑动、不穿墙、不从墙角滑穿。
  - 重力：`velY.v -= GRAVITY*dt`；落地 `localPos.y <= GROUND_Y` 时置 `onGround=true`。
- [ ] **P2-4 服务器权威校正**
  - 复刻 HTML 的校正：`corr = clamp(serverPos - localPos, -2, 2) * min(1, dt*4)`，逐轴平滑拉回，并**再次做碰撞钳制**（防止被拉进墙体）。
- [ ] **P2-5 玩家状态机 `player_state.gd`**
  - 继承 `NodeState`，用现有 `NodeStateMachine` 管理：`idle / walk / jump / crouch / sleep / dead`。
  - `tryJump()`：`selfSleeping` 时禁止；`onGround` 时 `velY.v = JUMP_SPEED`。
- [ ] **P2-6 其他玩家渲染**
  - 复刻 `createPlayerMesh()`：胶囊身体 + 球头 + 眼睛 + 手臂/腿 + 枪 + 名字 Sprite 标签。
  - 插值：`group.position.lerp(targetPos, dt*12)`，朝向按移动方向 `atan2` 平滑旋转。
  - **墙体遮挡剔除**：从相机向目标做射线，被建筑挡住则隐藏（`occlusionRay`，`far = occDist - 0.2`），防"隔墙透视"。

**验收**：能流畅移动/跳跃/下蹲，贴墙不穿墙；其他玩家位置/朝向平滑；被墙挡住时隐藏。

---

### 阶段 P3 —— 网络同步循环（输入发送 + 本地预测 + 方向探测）

**目标**：复刻 HTML 的 80ms 输入发送循环与"方向探测"防穿墙逻辑。

- [ ] **P3-1 输入发送循环**
  - 每 80ms（`INPUT_SEND_SPEED` 相关）发 `CS_REQ_MAP3D_INPUT(2015)`：`dirX/dirY/dirZ`（`round(dir * INPUT_SEND_SPEED)`）、`seq`（`lastSeq++`）、`clientTime`。
  - `selfSleeping` 时**不发送**移动输入（服务器已冻结）。
- [ ] **P3-2 本地预测方向探测**
  - 复刻 HTML 的 `PROBE=1.0` 逻辑：从当前位置向 X / Z 各轴独立做小步探测，被 `collide` 推回 = 该轴有墙 → 该轴方向置零，只把可通行方向发给服务器，使本机预测与服务器权威位置在贴墙时一致（漂移最小）。
- [ ] **P3-3 状态同步接收**
  - 处理 `CS_MAP3D_NOTIFY_STATE_DATA(2016)`：更新在线人数、各玩家 `targetPos`、HP（`hp/maxHp`）。
  - **击杀/死亡计数**：自己 HP 从 >0 降到 0 → `deaths++`；其他玩家 HP 从 >0 降到 0 → `kills++`（并触发击杀播报）。
  - 清理已不在列表中的玩家（`seen` 集合）。

**验收**：移动输入稳定上行，服务器位置回传后本地平滑校正，漂移仪表数值合理（`< 3` 为 good）。

---

### 阶段 P4 —— 战斗系统（射击/子弹/特效/生命）

**目标**：完整复刻射击、曳光、命中、伤害、生命与统计。

- [ ] **P4-1 武器与射击 `weapon.gd`**
  - 射击冷却 `SHOOT_COOLDOWN=140ms`；`SHOOT_DIST=200`。
  - 发 `CS_REQ_MAP3D_SHOOT(2021)`：`shooterId`、`dirX/dirY/dirZ`（`round(dir * 10000)`）、`shootDist`、`clientTime`。
  - 本地即时特效：从枪口（`muzzle` 世界坐标）到射线命中点画曳光线；命中则播放墙体火花。
  - 处理 `CS_RES_MAP3D_SHOOT(2022)`：`ret != 0` 时提示"射击被拒绝"（开火冷却/子弹上限/睡觉中/无效距离）。**注意**：`damage` 字段是子弹伤害(100)，不是击杀指示。
- [ ] **P4-2 子弹 `projectile.gd`**
  - 处理 `CS_MAP3D_NOTIFY_BULLET(2023)`：为其他玩家的子弹建球 + 拖尾（`points[]`，最多 20 点）。
  - 生命期：`>2000ms` 开始淡出，`>2500ms` 清理（`cleanupBullet`）。
  - 自己的子弹**不渲染球**（服务器从眼睛前 1m 生成，会在屏幕中心留残留黄球），只用曳光 + 命中特效。
- [ ] **P4-3 命中与伤害**
  - `CS_MAP3D_NOTIFY_HIT_PLAYER(2024)`：击杀播报"你被击中 → -{damage}HP"，播放命中特效，清理子弹。
  - `CS_MAP3D_NOTIFY_PLAYER_HURT(2025)`：更新自己 HP、`flashDamage()` 泛红、显示伤害数字；`hp<=0` 时 `deaths++` 并"你已阵亡"。
  - `CS_MAP3D_NOTIFY_BULLET_WALL_HIT(2027)`：非自己的子弹播放墙体火花，立即清理子弹。
- [ ] **P4-4 生命与统计**
  - `hp_bar.gd`：`hpfill` 宽度 = `hp/maxHp*100%`，文本 `HP {hp}/{maxHp}`（服务器初始 200/200）。
  - `stats_panel.gd`：`KILLS / DIES / ON-LINE`。
  - `killfeed.gd`：右侧播报，3.4s 后淡出。
  - `hit_effects.gd`：命中特效（10 个粒子 + 扩散环）、墙体火花（7 个碎屑）、伤害数字 Sprite（上浮 + 淡出）。

**验收**：能射击、有曳光/火花/伤害数字；HP 变化正确驱动血条与泛红；K/D 计数与击杀播报正确。

---

### 阶段 P5 —— HUD 与签名仪表（遥测/漂移/小地图/聊天）

**目标**：复刻全部 HUD 元素，尤其是"服务器权威漂移监控"这一签名仪表。

- [ ] **P5-1 顶部遥测条 `telemetry_bar.gd`**
  - 连接状态点（offline/connecting/online/error 四态配色）、USER、MAP、SEQ、RTT、在线人数。
- [ ] **P5-2 漂移仪表 `drift_meter.gd`（签名元素）**
  - 复刻 `drawDrift()`：采样 `|本机预测 - 服务器权威|`，`<3` 为 good（薄荷绿），否则 warn（琥珀）。
  - 显示：漂移值、本机(预测)坐标、服务器坐标、我的 ID、其他玩家列表（可折叠）。
  - 在 Godot 里用一个自定义 `Control` 的 `_draw()` 画曲线（基线 + 漂移曲线 + 当前采样点），替代 HTML 的 `<canvas>`。
- [ ] **P5-3 小地图 `minimap.gd`**
  - 复刻 `drawMinimap()`：墙体（`rgba(120,150,190,.6)`）、本机（绿色 + 朝向线）、其他玩家（蓝色）、边界。
  - `MAP_EXTENT=60`，`MM_SCALE = MM_HALF / MAP_EXTENT`。
- [ ] **P5-4 聊天 `chat_panel.gd`**
  - T 键开/关，Enter 发送，Esc 关闭；最长 120 字符，最多保留 60 行。
  - 走服务器广播 `CS_REQ_MAP3D_CHAT(2028)` / `CS_MAP3D_NOTIFY_CHAT(2029)`，本机也回显，不做本地 echo。
- [ ] **P5-5 准星与受击反馈**
  - 准星（十字 + 中心点），射击时 `kick` 后坐力动画（`scale 1.9→1`，0.14s）。
  - 受击泛红 `dmgflash`：径向渐变红晕，0.5s 淡出。
- [ ] **P5-6 底部提示与床交互提示**
  - `hint`（操作提示，可隐藏）、`bedprompt`（靠近空床时显示"按 E 上床睡觉"，脉冲动画）。

**验收**：所有 HUD 元素可见且随状态更新；漂移仪表实时反映预测 vs 权威的偏差。

---

### 阶段 P6 —— 床与睡眠系统

**目标**：复刻床的渲染、交互、占用状态与睡眠冻结。

- [ ] **P6-1 床渲染 `bed.tscn`**
  - 复刻 `buildBed()`：床架（底座）+ 床垫（床面 `y≈0.5`，与服务器 `BED_SURFACE_Y` 一致）+ 枕头（床头一侧，`rotY` 决定朝向）+ 床头板。
  - 材质：床架 `0x4a3826`、床垫 `bd.color || 0x7a5c3e`、枕头 `0xe8e0d0`。
- [ ] **P6-2 床交互**
  - `nearestFreeBed()`：找最近空床（XZ 距离，交互半径 `3.5`，与服务器一致）。
  - E 键（PC）/ BED 按钮（触屏）触发 `onInteract()`：睡觉中 → 下床；否则上床。
  - 发 `CS_REQ_MAP3D_SLEEP(2030)`：`bedId`、`sleep`。
- [ ] **P6-3 睡眠状态同步**
  - 处理 `CS_MAP3D_NOTIFY_SLEEP(2031)`：更新床占用（`setBedSleeper`，被占用=琥珀色高亮，空床=原色）。
  - 本人睡觉时：冻结本地输入、位置锁定在床上、隐藏枪（`viewModel.visible=false`）、视角后仰 `-0.35`（躺在床上）。
  - 起床时恢复枪可见与操作提示。

**验收**：能上床/下床，床占用状态正确，睡觉时输入冻结、视角固定。

---

### 阶段 P7 —— 移动端触控（可选，但 HTML 已支持）

**目标**：复刻触屏操作（仅触屏设备显示，PC 布局不受影响）。

- [ ] **P7-1 虚拟摇杆**
  - 左半屏触摸生成摇杆（`joyBase` 128×128，`joyKnob` 52×52），`R=56` 归一化 `stick.x/y`。
- [ ] **P7-2 视角拖拽**
  - 右半屏拖拽 → `yaw/pitch`（`LOOK_TOUCH_SENS=0.0045`）。
- [ ] **P7-3 触控按钮**
  - `FIRE`（射击，92×92，红色）、`JUMP`（64×64，薄荷绿）、`CROUCH`（58×58，琥珀，可切换 `active`）、`BED`（58×58，薄荷绿）。
- [ ] **P7-4 触屏 HUD 重排**
  - 血条/统计/击杀播报/提示上移，避开右下触控按钮区（最高约 194px）；聊天上移避开按钮。
  - 隐藏遥测条的部分段（`wordmark-sub / seg-map / seg-seq / seg-rtt / seg-online`）与漂移仪表。

**验收**：在触屏设备上能摇杆移动、拖拽视角、按钮射击/跳跃/下蹲/上床；PC 布局不受影响。

---

### 阶段 P8 —— 集成、测试与优化

**目标**：把所有模块拼成完整可玩版本，并做性能/稳定性验证。

- [ ] **P8-1 主场景组装**
  - `avant3d_main.tscn`：3D 世界 + 玩家骨架 + HUD（`CanvasLayer`）+ 控制台（可折叠）+ 进入遮罩（blocker，"点击进入第一人称"）。
  - 进入流程：点击/触摸 → 指针锁定 → 隐藏遮罩 → 显示操作提示。
- [ ] **P8-2 无人值守冒烟测试**
  - 用 `godot --headless --path . --quit-after 2` 快速验证场景能加载、无脚本错误。
- [ ] **P8-3 连接真实服务器联调**
  - 连 `wss://mfavant.duckdns.org:20026`，走通 注册 → 登录 → 进入地图 → 移动 → 射击 → 聊天 → 上床 全流程。
- [ ] **P8-4 性能优化**
  - 阴影贴图、粒子数量、拖尾点数、射线检测频率按需要在 `GL Compatibility` 渲染下调优。
  - 整数缩放视口（640×360 → 1280×720）在 3D 下是否保留，需产品确认（3D 通常用原生分辨率）。
- [ ] **P8-5 无障碍与响应式**
  - `prefers-reduced-motion`（关闭动画）、窄屏（`<760px`）隐藏小地图/部分遥测段。

**验收**：全流程可玩，无崩溃/明显卡顿，HUD 与仪表实时准确。

---

## 3. 关键技术决策（移植时必须对齐的语义）

| 主题 | HTML 行为 | Godot 移植要点 |
| --- | --- | --- |
| **坐标基准** | 服务器绝对坐标 `(500000,500000)`，`MAP_DATA_SCALE=1000` | 保留 `coordOffset/loc()` 校准；`MAP_DATA` 下发后重新锚定到地图中心并平移已放置位置 |
| **权威碰撞** | 服务器做人物/子弹 vs 墙体判定 | 客户端只用同一份盒数据做**本地预测**，方向探测防穿墙 |
| **位置校正** | `corr = clamp(err,-2,2)*min(1,dt*4)` | 逐轴平滑拉回 + 再次碰撞钳制 |
| **HP 来源** | 服务器每 tick 下发 `hp/maxHp` | 以 `STATE_DATA` 为准，检测 HP 变化驱动 K/D |
| **子弹渲染** | 自己的子弹不画球（防屏幕中心残留） | 只用曳光 + 命中特效；他人子弹才画球 + 拖尾 |
| **伤害字段** | `RES_SHOOT.damage` 是子弹伤害(100)，非击杀指示 | 击杀需追踪目标 HP 从 >0 降到 0 |
| **床占用** | 服务器权威 | 客户端只渲染高亮（被占用=琥珀），不本地判定 |
| **聊天** | 走服务器广播，本机回显 | 不做本地 echo，统一 `NOTIFY_CHAT` |

---

## 4. 里程碑与优先级建议

| 里程碑 | 内容 | 优先级 | 依赖 |
| --- | --- | --- | --- |
| M1 | P0 网络层 + P1 坐标/地图 | 高 | 无 |
| M2 | P2 玩家控制 + P3 同步循环 | 高 | M1 |
| M3 | P4 战斗 + P5 HUD | 高 | M2 |
| M4 | P6 床/睡眠 | 中 | M2 |
| M5 | P7 移动端触控 | 中 | M2 |
| M6 | P8 集成/测试/优化 | 高 | 全部 |

> 建议先做 **M1→M2→M3** 打通"能进地图、能移动、能射击"的最小可玩闭环，再逐步补床、触控、优化。

---

## 5. 风险与注意事项

- **protobuf 生成代码不可手改**：`scripts/proto_res/` 是 godobuf 生成物，只能改 `.proto` 源后重新生成（UI dock 或 `addons/godobuf/godobuf_cmdln.gd`）。
- **addons 只读**：`godobuf/`、`godot_ai/` 为 vendored，勿改。
- **行尾/大小写**：`.gitattributes` 强制 `* text=auto eol=lf` 与 `* case-sensitive`；macOS 默认文件系统大小写不敏感，**仅改大小写的重命名不会被 Git 跟踪**，务必保持文件名大小写与引用完全一致。
- **Godot 的 WebSocket 必须轮询**：`WebSocketPeer` 需在 `_process`/`_physics_process` 里 `poll()`，否则收不到数据（现有 `ws_proto_client.gd` 已处理）。
- **物理层命名**：项目 2D 物理层已占用 `Ground/Player/Interactable/Tool/Object/Collectable`；3D 版本建议另起 3D 物理层命名空间，避免冲突。
- **输入动作**：现有 `walk_up/walk_down/walk_left/walk_right/hit` 为 2D demo 服务；3D 版本建议新增独立的 3D 输入映射（如 `move_forward/back/left/right`、`jump`、`crouch`、`shoot`、`chat`、`interact`），不要复用 2D 动作名。

---

## 6. 验收总清单（DoD）

- [ ] 能连接/登录/注册/进入地图，连接状态点与遥测条正确。
- [ ] 地图/床/地面/光照/雾与服务器配置一致，坐标校准正确。
- [ ] 第一人称移动/跳跃/下蹲/视角流畅，贴墙不穿墙。
- [ ] 输入稳定上行，服务器位置回传后平滑校正，漂移仪表准确。
- [ ] 射击/曳光/火花/伤害数字/血条/泛红/K/D/击杀播报全部正确。
- [ ] 聊天、床/睡眠、其他玩家渲染与遮挡剔除正确。
- [ ] （可选）移动端触控可用，PC 布局不受影响。
- [ ] 全流程可玩，无崩溃/明显卡顿。