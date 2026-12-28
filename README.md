# MapClient

一款基于 Godot Engine 的 **3D RPG FPS** 多人在线游戏客户端：在 3D 场景中探索、移动、战斗、聊天与休息，
支持第一 / 第三人称视角、真骨骼蒙皮角色、完整 HUD 与键鼠 / 触控操作。
客户端通过 WebSocket 连接游戏服务器 **MapSvr**，使用 protobuf 收发游戏协议。

- 引擎版本：Godot **4.8**（`project.godot` 的 `config/features`；桌面为默认渲染器，移动端 GL Compatibility）
- 视口：1280×720，`stretch/mode = canvas_items`
- 主场景：`scenes/map3d/main.tscn`
- 引擎官网：https://godotengine.org/

## 功能要点

- **网络同步**：20 Hz 固定步确定性预测（与服务器 `Map3DPhysicsLogic` 对齐）+ 回滚校正；
  远端玩家走服务器时间轴快照插值（120 ms 延迟缓冲），漂移仪表显示预测误差
- **视角**：第一 / 第三人称切换（`V` 键或触屏 VIEW 按钮），第三人称轨道跟随相机
- **角色**：真骨骼蒙皮模型 `assets/characters/soldier_skinned.glb`（Blender 导出，21 根骨骼 + Idle/Walk/Run/Jump 剪辑，`AnimationPlayer` 驱动；由 `tools/build_soldier_skinned.py` 生成）；加载失败时回退程序化关节 rig；视角与角色均加载 AK-47 GLB 模型
- **场景**：程序化物理天空、双层 MultiMesh 草地、世界空间投影的红砖墙着色器
- **HUD**：控制台、遥测（用户 / 地图 / SEQ / 在线人数 / RTT）、聊天、HP 与击杀统计、击杀播报、
  小地图、漂移仪表、设置（含操作帮助）、触控按钮、伤害闪屏、床位提示等

## 运行

需要安装 Godot 4.8。macOS 上引擎默认不在 `PATH` 中：

```bash
GODOT=/Applications/Godot.app/Contents/MacOS/Godot

"$GODOT" --path . --editor                    # 打开编辑器
"$GODOT" --path .                             # 运行主场景
"$GODOT" --headless --path . --quit-after 2   # 无界面冒烟测试（验证脚本可解析、场景可加载）
```

> 注意：`addons/` 已被 `.gitignore` 忽略，两个插件（`godobuf`、`godot_ai`）**不随仓库分发**，
> 仅存在于本地工作区。`project.godot` 默认启用了它们，克隆后若缺失会在编辑器中报错，
> 需自行安装，或禁用插件并移除 `_mcp_game_helper` autoload。
>
> | 插件 | 作用 |
> | --- | --- |
> | `godobuf` | protobuf → GDScript 代码生成 |
> | `godot_ai` | MCP 服务器，供 AI 助手驱动编辑器；依赖 Python 3.11–3.15 与 `uv` |

导出：`export_presets.cfg` 已配 macOS 预设（universal，输出 `export/MapClient.app`，该目录同样被忽略）。

## 使用流程

1. 启动后 HUD 默认显示「控制台」面板，选择 WebSocket 地址预设（线上 `wss://mfavant.duckdns.org:20026` / 本地调试 `ws://127.0.0.1:20026`，也可手动编辑），上次使用的地址会被记住
2. 填写用户名 / 密码 / 协议版本，依次点「连接」→「登录」
3. 登录成功后填写地图 ID（默认 `4`），点「进入3D地图」；或点「进入2D地图」（地图 ID 留空默认 `2`，与 HTML demo 一致）
4. 3D：服务器下发初始化数据与地图数据后，客户端构建地面、墙体、床等场景，随后即可移动、射击、聊天
   2D：服务器下发 INIT/STATE 后显示像素网格地图，WASD 移动（80ms 变化才发送输入）、方向键平移相机；离开走 2D LEAVE 协议

RTT 每 1.5 s 探测一次（`Config.RTT_INTERVAL`）。

## 操作

| 操作 | 键鼠 | 触屏 |
| --- | --- | --- |
| 移动 | `W` `A` `S` `D` | 左侧摇杆 |
| 跳跃 | `空格` | 跳跃按钮 |
| 下蹲 | —（键盘暂无绑定） | 蹲下按钮 |
| 切换第一 / 第三人称 | `V` | VIEW 按钮 |
| 瞄准 | 移动鼠标 | 右侧拖动 |
| 射击 | 鼠标左键 | 射击按钮 |
| 聊天 | `T` | — |
| 上床 / 起床 | `E` | 床按钮 |
| 释放鼠标 | `Esc` | — |

## 目录结构

```text
scenes/map3d/              主场景 main.tscn、调试场景 debug_runner.tscn 与 HUD 子场景
                           （hud/ 下：console / chat / minimap / settings / telemetry_bar /
                            hp_bar / killfeed / crosshair / touch_controls / hint_bar /
                            authority_panel / damage_flash / bed_prompt）
scripts/map2d/             2D 地图玩法 (移植自 mapsvr/testing/html/websocket_pb_demo.html): map2d_controller.gd (2003-2011 协议/输入/相机) + map2d_view.gd (网格/玩家绘制)
scripts/map3d/             3D 游戏客户端逻辑
  config.gd                常量：射程、移动速度、固定步预测、插值、相机手感、默认地图等
  state.gd                 共享状态：session（标量）/ store（容器）/ conn（连接）
  net.gd                   WebSocket 传输层，逐帧 poll 收发并回调上层
  proto_adapter.gd         protobuf 编解码（消息体 + cmd 信封）
  game_main.gd             orchestrator：组装各模块、注册消息处理器与连接回调
  scene_builder.gd         静态 3D 场景：物理天空 / 地面 / 相机 / 视角模型（AK-47 GLB）
  world_builder.gd         按服务器下发的配置构建地图与床（红砖墙材质）
  player_controller.gd     移动 / 碰撞 / 相机 / 床交互、固定步预测与远端插值
  motion.gd                运动平滑原语：帧率无关指数 / 角度平滑、快照插值缓冲
  skeletal_avatar.gd       角色骨骼 rig、程序化动画与持枪姿势
  grass_field.gd           跟随相机的双层 MultiMesh 草地
  weapons.gd               射击、命中与墙体特效
  ui_manager.gd            HUD 逻辑：日志、遥测、聊天、面板切换
  input_manager.gd         键盘 / 鼠标 / 触控输入
  minimap_control.gd       小地图绘制
  crosshair.gd             准星绘制
  drift_meter_control.gd   漂移仪表绘制
  shaders/                 grass_blade / grass_ground / brick_wall 着色器
scripts/globals/           ProtoLog：协议收发调试日志（全局类）
scripts/proto_res/         由 .proto 生成的 GDScript，请勿手改
assets/                    模型资源：weapons/ak47.glb、characters/soldier_skinned.glb（蒙皮角色）；
                            characters/soldier.glb 为旧无权重导出，未被引用
scripts/test_decode_debug.gd  一次性的协议解码调试脚本（SceneTree），不属于主流程
docs/                      设计与调试文档（agent_debugging.md、骨骼动画 / 角色品质方案等）
export_presets.cfg         macOS 导出预设
```

## proto 生成 GDScript

服务器协议定义在 MapSvr 侧，本仓库只保存生成结果（`scripts/proto_res/`）。
生成工具为 [godobuf](https://github.com/oniksan/godobuf)，本地插件位于 `addons/godobuf/`（见上文分发说明）。

- 编辑器内：打开 Godobuf 插件 Dock，选择 `.proto` 文件后生成到 `res://scripts/proto_res/`
- 命令行：

  ```bash
  "$GODOT" --headless --path . --script addons/godobuf/godobuf_cmdln.gd \
    --input=../proto/example.proto \
    --output=res://scripts/proto_res/proto_example.gd
  ```

  注意：`--input` 请用相对工作目录的文件系统路径（写成 `res://...` 会被工具误解析），
  `--output` 用 `res://` 路径；参数直接跟在命令后，不要再加 `--` 分隔符。

新增协议后，还需在 `scripts/map3d/proto_adapter.gd` 的类型注册表中登记消息类，
并在 `scripts/map3d/game_main.gd` 中注册对应的 cmd 处理器。

## 调试

- `Config.DEBUG_LOG`（`scripts/map3d/config.gd`）：开关 `[Net]` / `[Console]` 等调试输出（默认 `false`）
- `ProtoLog`（`scripts/globals/proto_log.gd`）：打印每条协议收发，例如
  `[Proto >>] cmd=2001 ProtoCSReqLogin (23 B) 0a 03 ...`；`ProtoLog.enabled = false` 可整体关闭
- 收到未注册处理器的 cmd 时会打印 `cmd=N 无处理器, 已丢弃`，便于定位缺失的协议号
- AI 助手驱动运行客户端（连接 → 登录 → 进图 → 操作）的完整手册见 `docs/agent_debugging.md`

## 约定

- `scripts/proto_res/` 是生成代码，不要手改；改协议请重新生成
- `addons/` 为本地安装的第三方插件（已被 git 忽略），视为只读
- 文件名大小写敏感（`.gitattributes` 设了 `* case-sensitive`），并统一使用 LF 换行
