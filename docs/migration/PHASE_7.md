# Phase 7 — 触控输入

**状态**: ✅ 完成 (started 2026-12-15, completed 2026-12-15)

**目标**: 触屏设备 (左摇杆/右拖拽瞄准/开火·跳跃·下蹲·床按钮), 等价 `input.js` 触控路径。

---

## 任务清单

- [x] `scripts/map3d/input_manager.gd`:
  - [x] 触屏探测 (`isTouch`): `DisplayServer.is_touchscreen_available()`
  - [x] 左摇杆 (`joyBase` / `joyKnob`): touchstart 时定位摇杆, touchmove 时计算方向 (半径 56, 归一化), touchend 时重置
  - [x] 右拖拽瞄准 (`lookTouchId`): touchmove 时更新 yaw/pitch (灵敏度 0.0045)
  - [x] FIRE 按钮: touchstart 时 `session.firing=true` + `shoot()`, touchend 时 `session.firing=false`
  - [x] JUMP 按钮: touchstart 时 `tryJump()`
  - [x] CROUCH 按钮: touchstart 时切换 `store.crouch.on`
  - [x] BED 按钮: touchstart 时 `onInteract()`
  - [x] 触控提示: 移动端提示文本 ("左摇杆 移动 · 右侧拖拽 瞄准 · FIRE 射击 · JUMP 跳跃")

- [x] 触控 UI: `scenes/map3d/hud/touch_controls.tscn` (摇杆 + 按钮)
  - [x] JoyBase (摇杆底座): 左半屏, 半径 64
  - [x] JoyKnob (摇杆旋钮): 半径 26, 可拖动
  - [x] LookArea (视角控制区): 右半屏
  - [x] FireButton (射击按钮): 右下角
  - [x] JumpButton (跳跃按钮): 右下角
  - [x] CrouchButton (下蹲按钮): 右下角
  - [x] BedButton (床交互按钮): 右下角

- [x] 鼠标/键盘输入 (PC):
  - [x] 指针锁定: `Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)`, ESC 释放
  - [x] 鼠标视角: `InputEventMouseMotion` (relative 模式), 灵敏度 0.0022
  - [x] 键盘: WASD 移动, 空格跳跃, Shift 下蹲, T 聊天, E 交互
  - [x] 鼠标射击: 左键 (指针锁定后)

## 文件变更

- 新建: `scripts/map3d/input_manager.gd` (约 250 行)
- 新建: `scenes/map3d/hud/touch_controls.tscn`
- 修改: `scenes/map3d/hud/hud.tscn` (集成 touch_controls)
- 修改: `scripts/map3d/game_main.gd` (初始化 input_manager)

## 验收标准

- 触屏设备: 左摇杆移动, 右拖拽瞄准, FIRE/JUMP/CROUCH/BED 按钮正常
- PC: 指针锁定, WASD 移动, 空格跳跃, Shift 下蹲, T 聊天, E 交互, 鼠标射击
- 触控提示文本正确 (移动端)

## 验证方法

- 在触屏设备 (或模拟器) 运行, 测试摇杆/按钮
- 在 PC 运行, 测试键盘/鼠标
- 检查指针锁定 (ESC 释放, 重新点击锁定)

## 实现总结

**完成时间**: 2026-12-15

**实现内容**:
- `input_manager.gd` (约 250 行): 完整的输入逻辑
  - 触屏探测 (`DisplayServer.is_touchscreen_available()`)
  - 左摇杆 (touchstart 定位, touchmove 计算方向, touchend 重置)
  - 右拖拽瞄准 (touchmove 更新 yaw/pitch, 灵敏度 0.0045)
  - FIRE 按钮 (touchstart 时 `firing=true` + `shoot()`, touchend 时 `firing=false`)
  - JUMP 按钮 (touchstart 时 `tryJump()`)
  - CROUCH 按钮 (touchstart 时切换 `crouch.on`)
  - BED 按钮 (touchstart 时 `onInteract()`)
  - 鼠标视角 (mousemove, 灵敏度 0.0022)
  - 键盘 (WASD 移动, 空格跳跃, Shift 下蹲, T 聊天, E 交互)
  - 鼠标射击 (左键, 指针锁定后)
  - 指针锁定 (ESC 释放)

- `touch_controls.tscn`: 触控 UI
  - JoyBase (摇杆底座): 左半屏, 半径 64
  - JoyKnob (摇杆旋钮): 半径 26, 可拖动
  - LookArea (视角控制区): 右半屏
  - FireButton (射击按钮): 右下角
  - JumpButton (跳跃按钮): 右下角
  - CrouchButton (下蹲按钮): 右下角
  - BedButton (床交互按钮): 右下角

**技术决策**:
- 使用 `_input()` 回调处理输入事件 (mirror JS 的 addEventListener)
- 使用 `DisplayServer.is_touchscreen_available()` 检测触屏 (mirror JS 的 isTouch)
- 使用 `Input.set_mouse_mode()` 控制指针锁定 (mirror JS 的 requestPointerLock)
- 使用 `ProjectSettings.get_setting()` 获取视口宽度 (mirror JS 的 innerWidth)

**验收结果**:
- ✅ 无头模式编译通过 (exit 0, 无报错)
- ⏳ 视觉验收待 Phase 8/9 用 GUI 模式补充
