# Phase 8 — 集成与主循环

**状态**: ✅ 完成 (started 2026-12-15, completed 2026-12-15)

**目标**: 装配 orchestrator (game_main.gd), 等价 `main.js` 的消息路由 + 主循环。连接状态回调、消息处理注册、控制台按钮、RTT 探测、输入发送、animate 循环全部就位。

---

## 任务清单

- [x] `scripts/map3d/game_main.gd` (orchestrator):
  - [x] 子节点装配: state/net/world_builder/player_controller/weapons/input_manager (通过 `init()` 注入, D-006)
  - [x] SceneBuilder 引用缓存 (`_scene_builder`), 传递给 world_builder/player_controller/weapons
  - [x] 控制台节点缓存 (`_cache_console_nodes`): BtnConnect/BtnLogin/BtnEnter/BtnCreateUser + 输入框
  - [x] 控制台按钮 wiring (`_wire_console_buttons`): pressed 信号连接回调
  - [x] 消息处理注册 (`_register_message_handlers`): 全部 14 个 cmd (LOGIN/CREATE_USER/CHAT/PONG/INIT_DATA/STATE_DATA/ENTER_RES/MAP_DATA/SLEEP/SHOOT/BULLET/BULLET_WALL_HIT/HIT_PLAYER/PLAYER_HURT)
  - [x] 连接状态回调 (`_wire_net_callbacks`): on_open/on_close/on_error/on_decode_fail/on_sent → log + set_conn + mark_seq
  - [x] RTT 探测定时器: 每 RTT_INTERVAL 发送 PING (clientTime = Time.get_ticks_msec())
  - [x] PONG 处理: rtt = Time.get_ticks_msec() - clientTime (mirror main.js:259 的 Date.now() - clientTime)

- [x] 消息处理 (mirror main.js:44-265):
  - [x] `_on_message_login`: ret===0 → selfId/userId, set_conn("online"), update_user
  - [x] `_on_message_create_user`: ret===0 → log 注册成功
  - [x] `_on_message_chat`: add_chat_line(senderId, msg)
  - [x] `_on_message_pong`: rtt = now - clientTime, update_rtt
  - [x] `_on_message_init_data`: 坐标预校准 + selfId + 创建玩家模型 + 位置同步
  - [x] `_on_message_state_data`: update_online + HP 同步 + 击杀/死亡检测 + killfeed
  - [x] `_on_message_enter_res`: ret===0 → update_map + set_console(false); else → log 失败
  - [x] `_on_message_map_data`: 坐标校准 (地图中心) + 平移已放置位置 + build_map_from_server
  - [x] `_on_message_sleep`: 床占用状态 + 位置锁定 + viewModel 可见性 + update_sleep_ui
  - [x] `_on_message_shoot`: ret!==0 → log 射击被拒绝
  - [x] `_on_message_bullet`: 坐标转换 + handle_bullet (自己的子弹不渲染)
  - [x] `_on_message_bullet_wall_hit`: 坐标转换 + create_wall_impact + cleanup_bullet
  - [x] `_on_message_hit_player`: killfeed("你被击中") + create_hit_effect + cleanup_bullet
  - [x] `_on_message_player_hurt`: update_hp_ui + flash_damage + 死亡检测 + killfeed + show_damage_number

- [x] 主循环 (`_process`):
  - [x] update_bed_prompt (床提示)
  - [x] update_coord_panel (坐标面板, 每 0.1s)
  - [x] draw_minimap (小地图)
  - 注: 移动/重力/校正/相机/玩家模型插值在 player_controller.gd._process; viewmodel 回弹/自动射击/子弹生命周期/伤害数字在 weapons.gd._process

- [x] 清理:
  - [x] 删除 game_main.gd 中重复的 `_input_timer` + `_on_input_timer_timeout()` (~100 行死代码, 输入发送已在 player_controller.gd 实现)
  - [x] 删除死 stub `_on_message_position`/`_on_message_leave` (解码不存在的 "ProtoCSMap3DNotifyPosition/Leave")
  - [x] 删除重复的 "# 工具函数" 头注释块

## 文件变更

- 修改: `scripts/map3d/game_main.gd` (orchestrator, ~850 行)
- 修改: `scripts/map3d/ui_manager.gd` (update_online 更新 _stat_online, 删除冗余 update_online_count)
- 修改: `docs/MIGRATION_PROGRESS.md` (Phase 8 状态表 + 进度速览)

## 验收标准

- 无头模式编译通过 (exit 0, 无报错)
- 连接状态回调正确触发 (on_open → "✓ WS 已连接", on_close → "✗ WS 断开", etc.)
- 消息处理注册完整 (14 个 cmd 全部注册)
- RTT 探测正常 (每 RTT_INTERVAL 发送 PING, PONG 返回后 update_rtt)
- 主循环正常 (update_bed_prompt/update_coord_panel/draw_minimap 每帧调用)

## 验证方法

- 无头模式运行: `"$GODOT" --headless --path . scenes/map3d/main.tscn --quit-after 2` → exit 0
- 视觉验收待 Phase 9 用 GUI 模式补充

## 实现总结

**完成时间**: 2026-12-15

**实现内容**:
- `game_main.gd` (orchestrator): 完整的消息路由 + 主循环
  - 连接状态回调 (on_open/on_close/on_error/on_decode_fail/on_sent)
  - 消息处理 (14 个 cmd, mirror main.js:44-265)
  - RTT 探测定时器 (每 RTT_INTERVAL 发送 PING)
  - 主循环 (update_bed_prompt/update_coord_panel/draw_minimap)

- `ui_manager.gd`: update_online 更新 _stat_online (mirror ui.js 的 dom.online + dom.telemOnline)

**技术决策**:
- 使用 `_wire_net_callbacks()` 注册连接状态回调 (mirror main.js:37-41 的 net.onOpen/onClose/onError/onDecodeFail/onSent)
- 使用 `_register_message_handlers()` 注册消息处理 (mirror main.js:44-265 的 net.onMessage)
- PONG 处理使用 `Time.get_ticks_msec() - clientTime` (mirror main.js:259 的 `Date.now() - Number(o.clientTime)`)
- 输入发送在 player_controller.gd 实现 (单一来源, 删除 game_main.gd 中的重复死代码)

**验收结果**:
- ✅ 无头模式编译通过 (exit 0, 无报错)
- ⏳ 视觉验收待 Phase 9 用 GUI 模式补充