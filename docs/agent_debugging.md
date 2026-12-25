# Agent 调试手册 — 驱动运行中的客户端

面向 AI agent / 调试者：如何用 MCP 或脚本驱动运行中的 MapClient，
走通「连接 → 登录 → 进入地图 → 操作」并读取状态。本文记录 2026-12-17 实测验证过的流程与坑。

## 0. 前置：MCP 工具面

- `editor_state`：确认编辑器/游戏进程状态（`game_status.status == "live"` 表示游戏在跑）。
- `game_manage`：输入注入（`input_key` / `type_text` / `input_mouse` / `input_action` /
  `input_sequence`）与运行时检查（`get_scene_tree` / `get_node_info` / `get_ui_elements`）。
- `editor_manage` 的 `game_eval`：在运行中的游戏里执行 GDScript，**读取状态最可靠的方式**
  （直接读 `State` / `ui_manager` 的内部变量）。
- `logs_read(source="game")`：读游戏 stdout / `push_error`。

## 1. 最大的坑：鼠标注入的坐标空间

- `game_manage` 的 `input_mouse` / `input_key` 坐标是**窗口物理空间**（真实窗口尺寸，
  实测机器为 1852×854）。
- 而 `get_ui_elements()` / `get_global_rect()` 返回的坐标是 **canvas 空间**
  （stretch `canvas_items` 下的 1280×720 逻辑布局）。
- 两者换算（运行时读真实值，勿硬编码）：

```gdscript
var win := get_window()
var S := float(win.size.y) / 720.0          # 实测 854/720 = 1.18611
var OX := (float(win.size.x) - 1280.0 * S) / 2.0   # 实测 (1852-1518.2)/2 = 166.9
# canvas -> 窗口: win = canvas * S + (OX, 0)
```

- 直接用 canvas 坐标注入会"点空"（落点偏到遥测条空白/letterbox 区），按钮不响应。
  症状：`input_mouse` 回复 `sent: true` 但目标面板状态不变。
- 代码模式（code mode）**没有 `setTimeout`**；需要等待时用多次 MCP 调用制造间隔，
  或在游戏内轮询状态。

## 2. 标准调试流程

### 2.1 打开控制台面板

- `ui_manager.gd::_ready()` 默认 `set_console(true)`，但运行中可能被收起。
- 打开方式二选一：
  - 点顶部「控制台 ▸」页签（canvas 中心约 (1176, 21)，换算成窗口坐标后注入）；
  - `game_eval`: `hud.set_console(true)`（`hud` = `/Main/HUD/Hud`）。
- 注意全屏覆盖层互斥：Console / Authority / Settings 三个面板 z_index=100 置顶，
  打开一个会盖住其余页签以下的 UI。

### 2.2 连接

- 点 `ConsolePanel/Scroll/VBox/Actions/BtnConnect`（canvas 中心约 (79, 341)）。
- 成功标志：日志出现 `✓ WS 已连接`；遥测 `ConnState` 由「离线」→「连接中」→「已连接」；
  `Main/Net` 的 `is_socket_connected()` 为 true。
- URL 默认 `wss://mfavant.duckdns.org:20026`（`FieldUrl/FeditUrl`）。

### 2.3 登录

- 字段：`FeditUserId` / `FeditPassword`。客户端版本不可编辑，由 `config.gd` 的 `CLIENT_VERSION` 定版（控制台 `VersionValue` 只读显示）。
- 点 `Actions/BtnLogin`（canvas 中心约 (169, 341)）。
- 成功标志：日志出现 `✓ 登录成功, sessionId=<sid>`；`State.session["selfId"]` 被写入 sid。
- 失败标志：`✗ 登录失败: ...`（输入不完整 / ret != 0 / sessionId 为空）。

### 2.4 进入地图

- 字段：`FeditMapId`（默认 `4`）。
- 点 `Actions/BtnEnter`（canvas 中心约 (79, 380)）。
- 成功标志：
  - 日志出现 `✓ 坐标预校准(出生点锚点): ...` 与 `地图配置已下发: ARENA-4 ...`；
  - `State.session["entered_map"] == true`；
  - 控制台面板自动收起（`set_console(false)`），鼠标被捕获（`MOUSE_MODE_CAPTURED`）。
- 进入地图后**鼠标已锁定**：要先按 `Esc` 释放鼠标才能点控制台/页签
  （`input_manager.gd` 的 `_unhandled_input` 处理 Esc 释放）。

### 2.5 操作游戏

- 移动/跳跃/蹲：逐帧轮询 `Input.is_key_pressed(KEY_W/A/S/D/SPACE/SHIFT)`，
  用 `input_key(pressed=true/false)` 注入即可生效（实测按 W 一秒位移约 4.6 单位）。
- 视角：鼠标移动（捕获模式下用相对位移）；射击：鼠标左键（捕获模式下）。
- 聊天：`T` 开合；交互/上床：`E`。

## 3. 状态读取速查（game_eval 片段）

```gdscript
# 连接状态
var hud = get_tree().root.get_node("Main/HUD/Hud")
var lbl = hud.get_node("TelemetryBar/MainRow/LeftSection/SegConn/ConnState")
return lbl.text   # 离线 / 连接中 / 已连接 / 错误

# 会话状态
var state = get_tree().root.get_node("Main/State")
return state.session   # selfId / userId / entered_map / myHp / coordOffset ...

# 控制台日志尾部
var console = hud.get_node("ConsolePanel")
var txt = console.get_node("Scroll/VBox/LogEdit").text
return txt.substr(maxi(0, txt.length() - 800))
```

## 4. 已验证结果（2026-12-17）

- 服务器 `wss://mfavant.duckdns.org:20026` 可用：连接 → 登录（sessionId
  `7719959141942296577_1`）→ 进入地图（mapId=4，ARENA-4，60 盒 / 4 床）全链路通。
- 遥测：RTT 183ms，ONLINE 1。
- 注入按键移动生效（W 一秒 ≈ 4.6 单位）。