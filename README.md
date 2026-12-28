# MapClient

一款基于 Godot Engine 的 **3D RPG FPS** 多人在线游戏客户端：在 3D 场景中探索、移动、战斗、聊天与休息，
支持第一 / 第三人称视角、真骨骼蒙皮角色、完整 HUD 与键鼠 / 触控操作。
客户端通过 WebSocket 连接游戏服务器 **MapSvr**，使用 protobuf 收发游戏协议。

- 引擎版本：Godot **4.8**（`project.godot` 的 `config/features`；桌面为默认渲染器，移动端 GL Compatibility）
- 视口：1280×720，`stretch/mode = canvas_items`
- 主场景：`scenes/main.tscn`（外壳：连接/登录/HUD；玩法为独立场景 `scenes/map2d/game.tscn` 与 `scenes/map3d/game.tscn`）
- 引擎官网：https://godotengine.org/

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
并在对应场景脚本（`scripts/shell/main.gd` 或 `scripts/map2d/` / `scripts/map3d/map3d_game.gd`）中注册对应的 cmd 处理器。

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
