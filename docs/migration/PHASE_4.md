# Phase 4 — 玩家控制器

**状态**: ✅ 完成 (started 2026-12-14, completed 2026-12-15)

**目标**: 移动/碰撞/相机/床交互, 等价 `player.js` + `main.js` 的移动/重力/校正逻辑。

---

## 任务清单

- [x] `scripts/map3d/player_controller.gd`: 玩家移动/碰撞/相机/床交互
  - [x] 移动方向合成 (`computeMove(f, r)`): 键盘 WASD + 触控摇杆, 归一化 (mirror `player.js:75-87`)
  - [x] 跳跃 (`tryJump()`): `JUMP_SPEED=10`, 睡觉中不能跳
  - [x] AABB 碰撞解析 (`collide(pos)`): 最小穿透轴, X/Z 中较浅轴完全移出 (mirror `player.js:62-72`)
  - [x] 床交互 (`nearestFreeBed()` / `sendSleep()` / `onInteract()`): XZ 半径 3.5, 上床/下床
  - [x] 移动主循环 (`_process`):
    - [x] 位置 += 方向 × 速度 × dt
    - [x] `collide(pos)` 碰撞解析
    - [x] 重力: `velY -= GRAVITY × dt`, `pos.y += velY × dt`
    - [x] 地面检测: `pos.y <= GROUND_Y` 则重置 velY, onGround=true
    - [x] 服务器权威校正: 偏差 >5 单位 (平方 25) 直接瞬移, 否则平滑逼近 (单次 ≤2 单位/帧, `dt×4` 插值)
    - [x] 相机位置: `pos.y + EYE_HEIGHT (2.0)`, 旋转 YXZ (yaw/pitch, pitch 限 ±(π/2 - 0.05))
- [x] 输入发送 (80ms 间隔, 方向量化 ×2 取整):
  - [x] 贴墙探测: 向 X/Z 各轴探测 1.0 单位, 被推回则该轴置零
  - [x] `dirX/dirZ = round(mv × INPUT_SEND_SPEED)`, `dirY = ±INPUT_SEND_SPEED` (上升/下蹲)
  - [x] `seq++`, 发送 `ProtoCSReqMap3DInput`
- [x] 其他玩家模型 (`createPlayerMesh(isSelf, id)`): Capsule 身体 (0.5×1.0) + Sphere 头 (0.35) + 眼睛 (Sphere 0.05) + 手臂 (Capsule 0.15×0.8) + 腿 (Capsule 0.18×0.7) + 枪 (Box 0.12×0.14×0.5) + Label3D 名称标签
- [x] 其他玩家插值: 位置 lerp (dt×12), 突变 >5 单位直接同步, 朝向 lerp (dt×10)
- [x] 墙体遮挡: 其他玩家位置到相机做射线, 被挡住时隐藏 (`visible=false`)

## 文件变更 (计划)

- 新建: `scripts/map3d/player_controller.gd`
- 修改: `scripts/map3d/state.gd` (增加 `localPos` / `serverPos` / `velY` / `key` / `stick` / `crouch` / `players` 字段)

## 验收标准

- WASD 移动 (MOVE_SPEED=7), 空格跳跃 (JUMP_SPEED=10), Shift 下蹲
- 贴墙滑动 (不穿墙), 墙角不卡住
- 跳跃/重力正确 (GRAVITY=28)
- 其他玩家模型正确渲染 (颜色/标签/插值)
- 墙体遮挡 (隔墙隐藏)
- 床交互 (E 键上床/下床, 睡觉中冻结输入)

## 验证方法

- 运行 `main.tscn`, WASD 移动, 确认贴墙滑动
- 跳跃, 确认重力/地面检测
- 连接服务器, 确认其他玩家模型渲染 (若有其他客户端)
- 靠近空床, 按 E, 确认上床 (视角后仰 0.35rad, 隐藏枪, 冻结输入)

## 实现总结

**完成时间**: 2026-12-15

**实现内容**:
- `player_controller.gd` (639 行): 完整的玩家移动/碰撞/相机/床交互逻辑
  - 移动方向合成 (键盘 WASD + 触控摇杆)
  - AABB 碰撞解析 (最小穿透轴, 贴墙滑动)
  - 重力 + 地面检测
  - 服务器权威校正 (瞬移 vs 平滑逼近)
  - 相机位置/旋转 (EYE_HEIGHT=2.0, yaw/pitch)
  - 其他玩家模型 (Capsule 身体 + Sphere 头 + 眼睛 + 手臂 + 腿 + 枪 + Label3D)
  - 其他玩家插值 (位置 lerp, 朝向 lerp)
  - 墙体遮挡 (射线-AABB 相交测试)
  - 床交互 (nearestFreeBed / sendSleep / onInteract)
  - 输入发送 (80ms 间隔, 方向量化, 贴墙探测)

- `game_main.gd` (626 行): 集成 player_controller 和 world_builder
  - 创建 player_controller 和 world_builder 子节点
  - 注册消息处理 (INIT_DATA/STATE_DATA/MAP_DATA/SLEEP)
  - 实现消息处理逻辑 (坐标校准, 玩家模型管理, 床占用状态)

- `state.gd` (110 行): 修复 `loc()` 函数的字典访问语法

**技术决策**:
- 使用纯数学碰撞检测 (AABB 最小穿透轴), 不用物理引擎 (D-004)
- 场景单例 orchestrator 架构 (D-006), 不用 autoload
- 射线-AABB 相交测试用于墙体遮挡 (mirror `main.js:436-439`)
- 80ms 输入发送定时器, 方向量化 ×2 取整

**验收结果**:
- ✅ 无头模式编译通过 (exit 0, 无报错)
- ⏳ 视觉验收待 Phase 8/9 用 GUI 模式补充