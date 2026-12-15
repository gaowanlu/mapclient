# MapClient

用于测试 **MapSvr** 的 Godot Engine 3D 客户端：通过 WebSocket 连接服务器，用 protobuf 收发协议，
在 3D 场景中验证登录、进出地图、移动、射击、聊天、睡觉等玩法。

- 引擎版本：Godot **4.7.2**（桌面 forward_plus，移动端 GL Compatibility）
- 主场景：`scenes/map3d/main.tscn`
- 引擎官网：https://godotengine.org/

## 运行

需要安装 Godot 4.7.2。macOS 上引擎默认不在 `PATH` 中：

```bash
GODOT=/Applications/Godot.app/Contents/MacOS/Godot

"$GODOT" --path . --editor                    # 打开编辑器
"$GODOT" --path .                             # 运行主场景
"$GODOT" --headless --path . --quit-after 2   # 无界面冒烟测试（验证脚本可解析、场景可加载）
```

仓库内置两个插件（`addons/`）：

| 插件 | 作用 |
| --- | --- |
| `godobuf` | protobuf → GDScript 代码生成 |
| `godot_ai` | MCP 服务器，供 AI 助手驱动编辑器；依赖 Python 3.11–3.15 与 `uv`，不需要时可禁用插件并移除 `_mcp_game_helper` autoload |

## 使用流程

1. 启动后 HUD 默认显示「控制台」面板，填入 WebSocket 地址（默认 `wss://mfavant.duckdns.org:20026`）
2. 填写用户名 / 密码 / 协议版本，依次点「连接」→「登录」
3. 登录成功后填写地图 ID（默认 `4`），点「进入3D地图」
4. 服务器下发初始化数据与地图数据后，客户端构建地面、墙体、床等场景，随后即可移动、射击、聊天

HUD 包含：控制台、遥测（用户 / 地图 / SEQ / 在线人数 / RTT）、聊天、HP 与击杀统计、击杀播报、
小地图、漂移仪表、设置（含操作帮助）、触控按钮等。RTT 每 2.5 s 探测一次。

## 操作

| 操作 | 键鼠 | 触屏 |
| --- | --- | --- |
| 移动 | `W` `A` `S` `D` | 左侧摇杆 |
| 跳跃 | `空格` | 跳跃按钮 |
| 下蹲 | `Shift` | 蹲下按钮 |
| 瞄准 | 移动鼠标 | 右侧拖动 |
| 射击 | 鼠标左键 | 射击按钮 |
| 聊天 | `T` | — |
| 上床 / 起床 | `E` | 床按钮 |
| 释放鼠标 | `Esc` | — |

## 目录结构

```text
scenes/map3d/              主场景 main.tscn 与 HUD 子场景（chat / console / minimap / settings 等）
scripts/map3d/             3D 客户端逻辑
  config.gd                常量：射程、移动速度、网络间隔、默认地图等
  state.gd                 共享状态：session（标量）/ store（容器）/ conn（连接）
  net.gd                   WebSocket 传输层，逐帧 poll 收发并回调上层
  proto_adapter.gd         protobuf 编解码（消息体 + cmd 信封）
  game_main.gd             orchestrator：组装各模块、注册消息处理器与连接回调
  scene_builder.gd         静态 3D 场景：灯光 / 地面 / 相机 / 视角模型
  world_builder.gd         按服务器下发的配置构建地图与床
  player_controller.gd     移动 / 碰撞 / 相机 / 床交互
  weapons.gd               射击、曳光、命中与墙体特效
  ui_manager.gd            HUD 逻辑：日志、遥测、聊天、面板切换
  input_manager.gd         键盘 / 鼠标 / 触控输入
  minimap_control.gd       小地图绘制
  crosshair.gd             准星绘制
  drift_meter_control.gd   漂移仪表绘制
scripts/globals/           ProtoLog：协议收发调试日志（全局类）
scripts/proto_res/         由 .proto 生成的 GDScript，请勿手改
addons/                    随仓库内置的插件（godobuf、godot_ai）
```

## proto 生成 GDScript

服务器协议定义在 MapSvr 侧，本仓库只保存生成结果（`scripts/proto_res/`）。
生成工具为 [godobuf](https://github.com/oniksan/godobuf)，已内置在 `addons/godobuf/`。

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

- `Config.DEBUG_LOG`（`scripts/map3d/config.gd`）：开关 `[Net]` / `[Console]` 等调试输出
- `ProtoLog`（`scripts/globals/proto_log.gd`）：打印每条协议收发，例如
  `[Proto >>] cmd=2001 ProtoCSReqLogin (23 B) 0a 03 ...`；`ProtoLog.enabled = false` 可整体关闭
- 收到未注册处理器的 cmd 时会打印 `cmd=N 无处理器, 已丢弃`，便于定位缺失的协议号

## 约定

- `scripts/proto_res/` 是生成代码，不要手改；改协议请重新生成
- `addons/` 为随仓库内置的第三方插件，视为只读
- 文件名大小写敏感（`.gitattributes` 设了 `* case-sensitive`），并统一使用 LF 换行
