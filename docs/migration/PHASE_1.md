# Phase 1 — 网络与协议层

**状态**: ✅ 完成 (2026-12-14)

**目标**: 建立连接 → 登录 → 聊天 → 收发协议消息, 等价 `config.js` / `state.js` / `proto.js` / `net.js`。

---

## 任务清单

- [x] `scripts/map3d/config.gd`: 常量 (mirror `config.js`, 全部 20 个常量)
- [x] `scripts/map3d/state.gd`: 场景单例, 含 `session` (Dictionary) / `store` (Dictionary) / `conn` (WebSocketPeer 引用) + `loc(v)` 坐标校准函数
- [x] `scripts/map3d/proto_adapter.gd`: 封装 `scripts/proto_res/` 的 encode/decode (ProtoPackage 信封), 暴露 `encode(cmd, type, obj)` / `decode(bytes)`
- [x] `scripts/map3d/net.gd`: WebSocket 传输 (基于 `WebSocketPeer`, mirror `net.js` 的 `open()/send()/onMessage(cmd,handler)` + 回调注册), 逐帧 `_poll()`
- [x] `scripts/map3d/ui_manager.gd` (最小版): 日志面板 (`#log` 等价), `setConn()` 连接状态指示
- [x] 连接控制台 UI: WS 地址 / userId / password / clientVersion 输入框 + 连接/登录/注册/进入地图按钮
- [x] 消息路由: `LOGIN` (2001/2002) / `CREATE_USER` (3003/3004) / `CHAT` (2028/2029) / `PING/PONG` (2013/2014)
- [x] RTT 探测: 每 2500ms 发 `MAP3D_PING`, 显示 RTT
- [x] 输入发送定时器 (80ms 间隔, Phase 1 stub: 仅更新 lastSeq)

## 文件变更

- 新建: `scripts/map3d/{config,state,proto_adapter,net,ui_manager,game_main}.gd`
- 新建: `scenes/map3d/hud/{telemetry_bar,console_panel,chat_panel,hud}.tscn`
- 修改: `scenes/map3d/main.tscn` (挂载 `game_main.gd`, 添加 HUD CanvasLayer → hud.tscn)

## 验收结果 (2026-12-14)

- ✅ `main.tscn` 无头运行 exit 0, 无报错。
- ✅ 协议层编译链完整: `proto_adapter.gd` (33 消息注册表) → `net.gd` (WebSocket 传输) → `ui_manager.gd` (HUD 逻辑) → `game_main.gd` (orchestrator)。
- ✅ 节点装配正确: `game_main.gd` 创建 `State`/`Net` 子节点, 通过 `init()` 注入引用; `ui_manager.gd` 通过 `get_node()` 访问 HUD 节点树。
- ✅ 消息路由注册: LOGIN (2002) / CREATE_USER (3004) / CHAT (2029) / PING-PONG (2013/2014)。
- ✅ RTT 探测定时器 (2500ms 间隔) + 输入发送定时器 (80ms 间隔, Phase 1 stub)。
- ⚠️ 无头模式无法视觉验证 UI 渲染, 但节点树装配正确 (TelemetryBar/ConsolePanel/ChatPanel 均正确缓存)。

## 技术决策 (本 Phase)

- **D-006 (模块装配)**: 场景单例 orchestrator, 不用 autoload。`state`/`net`/`ui_manager` 作为 `main.tscn` 场景树内的节点, 由 `game_main.gd` 统一装配。
- **GDScript 方法命名**: 避免与原生 `Object`/`Node` 方法冲突 (如 `connect`→`open`, `is_connected`→`is_socket_connected`)。
- **类型推断修复**: `proto_adapter.gd` 中字典键 (Variant) 和动态调用 (Object 类型) 需显式类型标注 (`str(key)`, `PackedByteArray`, `int`)。

## 备注

完整决策日志见: [`docs/migration/DECISIONS.md`](./DECISIONS.md)