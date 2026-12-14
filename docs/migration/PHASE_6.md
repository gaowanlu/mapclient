# Phase 6 — UI/HUD

**状态**: ✅ 完成 (started 2026-12-15, completed 2026-12-15)

**目标**: 全部 DOM UI 等价 (遥测/控制台/聊天/漂移仪表/小地图/坐标校准/床提示/HP 条/击杀播报/统计)。

---

## 任务清单

- [x] `scripts/map3d/ui_manager.gd` (完整版):
  - [x] 日志 (`log()`): 时间戳 + 消息, 3000 字符截断
  - [x] 击杀播报 (`killfeed(text)`): 4s 自动移除
  - [x] 连接状态 (`setConn(state)`): 离线/连接中/已连接/错误, 颜色指示
  - [x] 聊天 (`addChatLine()` / `openChat()` / `closeChat()` / `sendChat()`): 输入框 + 发送按钮, Enter 发送, ESC 关闭, 120 字符上限, 60 行截断
  - [x] HP 条 (`updateHpUI()` / `flashDamage()`): ProgressBar + 文本, 受伤时红色闪烁 (0.5s 淡出)
  - [x] 床提示 (`updateSleepUI()` / `updateBedPrompt()`): 靠近空床显示"按 E 上床睡觉", 睡觉中显示"睡觉中 · 按 E 起床"
  - [x] 坐标校准 (`updateCoordPanel(dt)`): 漂移采样 (|本机预测 - 服务器|), 100ms 更新, 40 点缓冲
  - [x] 小地图 (`drawMinimap()`): 自定义 `_draw()`, 墙体 (矩形) + 本机 (绿点 + 朝向线) + 其他玩家 (蓝点) + 边界, MAP_EXTENT=60
  - [x] 漂移仪表 (`drawDrift()`): 自定义 `_draw()`, 基线 + 折线 + 当前采样点, 颜色 (good=#6fe9b0, warn=#ffc857), max=20
  - [x] 其他玩家面板 (`toggleOthers`): 展开/收起, 显示坐标

- [x] `scenes/map3d/hud/` 全部子场景:
  - [x] telemetry_bar.tscn (已有)
  - [x] console_panel.tscn (已有)
  - [x] chat_panel.tscn (已有)
  - [x] authority_panel.tscn (新建): 坐标校准面板 (漂移仪表 + 坐标显示 + 其他玩家)
  - [x] hp_bar.tscn (新建): 生命条
  - [x] killfeed.tscn (新建): 击杀播报
  - [x] stats_bar.tscn (新建): K/D/在线 统计
  - [x] minimap.tscn (新建): 小地图
  - [x] damage_flash.tscn (新建): 受击泛红
  - [x] bed_prompt.tscn (新建): 床交互提示
  - [x] hint_bar.tscn (新建): 底部提示
  - [x] crosshair.tscn (新建): 准星

- [x] 自定义绘制控件:
  - [x] `scripts/map3d/minimap_control.gd`: 小地图绘制 (墙体/本机/其他玩家/边界)
  - [x] `scripts/map3d/drift_meter_control.gd`: 漂移仪表绘制 (基线/折线/当前采样点)
  - [x] `scripts/map3d/authority_panel.gd`: 坐标校准面板 (其他玩家切换)

## 文件变更

- 新建: `scripts/map3d/ui_manager.gd` (完整版, 约 600 行)
- 新建: `scripts/map3d/minimap_control.gd` (小地图绘制控件)
- 新建: `scripts/map3d/drift_meter_control.gd` (漂移仪表绘制控件)
- 新建: `scripts/map3d/authority_panel.gd` (坐标校准面板脚本)
- 新建: `scenes/map3d/hud/authority_panel.tscn`
- 新建: `scenes/map3d/hud/hp_bar.tscn`
- 新建: `scenes/map3d/hud/killfeed.tscn`
- 新建: `scenes/map3d/hud/stats_bar.tscn`
- 新建: `scenes/map3d/hud/minimap.tscn`
- 新建: `scenes/map3d/hud/damage_flash.tscn`
- 新建: `scenes/map3d/hud/bed_prompt.tscn`
- 新建: `scenes/map3d/hud/hint_bar.tscn`
- 新建: `scenes/map3d/hud/crosshair.tscn`
- 修改: `scenes/map3d/hud/hud.tscn` (集成所有新子场景)
- 修改: `scripts/map3d/game_main.gd` (添加主循环, 调用 UI 更新方法)

## 验收标准

- 全部 UI 元素正确渲染 (遥测/控制台/聊天/漂移仪表/小地图/坐标校准/床提示/HP 条/击杀播报/统计)
- 聊天: 输入/发送/关闭正常
- 小地图: 墙体/本机/其他玩家/边界正确绘制
- 漂移仪表: 折线 + 当前采样点正确绘制
- HP 条: 受伤时红色闪烁
- 床提示: 靠近空床显示, 睡觉中切换

## 验证方法

- 运行 `main.tscn`, 确认全部 UI 元素
- 测试聊天 (输入/发送/关闭)
- 测试小地图/漂移仪表 (移动/旋转视角, 确认更新)
- 测试 HP 条 (受伤时闪烁)

## 实现总结

**完成时间**: 2026-12-15

**实现内容**:
- `ui_manager.gd` (约 600 行): 完整的 UI 逻辑
  - 日志面板 (时间戳 + 消息, 3000 字符截断)
  - 连接状态指示 (离线/连接中/已连接/错误, 颜色指示)
  - 遥测条 (USER/MAP/SEQ/RTT/在线)
  - 聊天面板 (输入+发送+日志, 120 字符上限, 60 行截断)
  - 控制台面板折叠
  - 击杀播报 (4s 自动移除)
  - HP 条 (width + 文本, 受伤时红色闪烁)
  - 床提示 (靠近空床显示, 睡觉中切换)
  - 坐标校准 (漂移采样, 100ms 更新, 40 点缓冲)
  - 小地图 (墙体/本机/其他玩家/边界)
  - 漂移仪表 (基线/折线/当前采样点)
  - 其他玩家面板 (展开/收起, 显示坐标)

- `minimap_control.gd`: 小地图绘制控件
  - 墙体 (矩形, 颜色 rgba(120,150,190,.6))
  - 本机 (绿点 #6fe9b0 + 朝向线)
  - 其他玩家 (蓝点 #3d9bff)
  - 边界 (rgba(111,233,176,.4))
  - MAP_EXTENT=60

- `drift_meter_control.gd`: 漂移仪表绘制控件
  - 基线 (rgba(143,166,200,.18))
  - 折线 (good=#6fe9b0, warn=#ffc857)
  - 当前采样点 (圆点, 半径 3)
  - max=20, 40 点缓冲

- `authority_panel.gd`: 坐标校准面板脚本
  - 其他玩家切换 (展开/收起)
  - 坐标显示 (本机预测/服务器/我的ID)

**技术决策**:
- 使用自定义 Control 节点实现小地图和漂移仪表的绘制 (mirror JS 的 Canvas 2D context)
- 使用 `queue_redraw()` 触发重绘 (mirror JS 的 requestAnimationFrame)
- 使用 `Tween` 实现受击泛红的淡出效果 (0.5s)
- 使用 `Timer` 实现击杀播报的 4s 自动移除
- 主循环 (`_process()`) 调用 UI 更新方法 (mirror main.js 的 animate 循环)

**验收结果**:
- ✅ 无头模式编译通过 (exit 0, 无报错)
- ⏳ 视觉验收待 Phase 8/9 用 GUI 模式补充
