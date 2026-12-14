# Phase 5 — 武器与战斗

**状态**: ✅ 完成 (started 2026-12-15, completed 2026-12-15)

**目标**: 射击/曳光/墙体火花/命中特效/伤害数字/子弹实体, 等价 `weapons.js` + `main.js` 的武器相关主循环逻辑。

---

## 任务清单

- [x] `scripts/map3d/weapons.gd`: 射击/曳光/墙体火花/命中特效/伤害数字/子弹实体
  - [x] 射击 (`shoot()`): 冷却 140ms, 射程 200; 方向量化 ×10000; 发送 `ProtoCSReqMap3DShoot`; 本地射线检测
  - [x] 本地射线检测 (`_raycast_obstacles`): 数学射线-AABB 求交 (slab method), 返回最近命中点
  - [x] 曳光线 (`create_tracer`): 颜色 0xffee66, opacity 0.8, 0.8s 淡出
  - [x] 墙体火花 (`create_wall_impact`): 7 个 Sphere (0.06) + 随机速度 (×3.2), 颜色 0xcfd8e4, 0.4s 淡出, 重力 -4
  - [x] 命中特效 (`create_hit_effect`): 10 个 Sphere (0.08) + Ring (0.3-0.8), 颜色 0xff6633/0xff3333, 0.6s 淡出, 重力 -9.8
  - [x] 伤害数字 (`show_damage_number`): Label3D (billboard), 颜色 #ff4444, 飘升 (vy=2, 重力 -2), 1s 淡出
  - [x] 子弹实体 (`create_bullet_mesh` / `handle_bullet` / `cleanup_bullet`): Sphere (0.18) + 轨迹线, 颜色 0xffee44/0xffaa33
  - [x] 视角模型回弹 (z 轴 lerp, dt×12)
  - [x] 连发 (鼠标按下时 `session.firing=true`, 冷却到则 `shoot()`)
  - [x] 子弹实体生命周期 (2000ms 淡出, 2500ms 清除)
  - [x] 伤害数字飘升 (vy=2, 重力 -2, 1s 淡出)
- [x] 鼠标输入处理 (`_input`): 左键按下 → `shoot()` + `firing=true`, 松开 → `firing=false`
- [x] `scripts/map3d/game_main.gd`: 集成 weapons 模块并注册消息处理
  - [x] 创建 weapons 子节点, 注入依赖 (scene/state/net/scene_builder/ui)
  - [x] 注册消息处理: BULLET (2023) / BULLET_WALL_HIT (2027) / HIT_PLAYER (2024) / PLAYER_HURT (2025) / SHOOT (2022)
  - [x] 消息处理逻辑 (坐标转换, 墙体火花, 命中特效, 伤害数字, HP 更新)

## 文件变更 (计划)

- 新建: `scripts/map3d/weapons.gd` (618 行)
- 修改: `scripts/map3d/game_main.gd` (集成 weapons 模块, 注册消息处理)

## 验收标准

- 射击有曳光线 (从枪口到命中点, 0.8s 淡出)
- 墙体火花 (7 个球 + 随机速度, 0.4s 淡出)
- 命中特效 (10 个球 + Ring, 0.6s 淡出)
- 伤害数字 (Label3D 飘升, 1s 淡出)
- 子弹实体 (其他玩家视野中的子弹球 + 轨迹线, 2000ms 淡出)
- 准星后坐力反馈 (CSS kick 动画 → Godot 用 Tween 动画, 留作扩展点)
- 连发 (鼠标持续按下, 每 140ms 自动射击)

## 验证方法

- 运行 `main.tscn`, 鼠标左键射击, 确认曳光线/墙体火花/命中特效
- 连接服务器, 确认子弹实体渲染 (若有其他玩家)
- 确认伤害数字飘升 (若有其他玩家受伤)

## 实现总结

**完成时间**: 2026-12-15

**实现内容**:
- `weapons.gd` (618 行): 完整的射击/曳光/墙体火花/命中特效/伤害数字/子弹实体逻辑
  - 射击 (冷却 140ms, 射程 200, 方向量化 ×10000, 发送 `ProtoCSReqMap3DShoot`)
  - 本地射线检测 (数学射线-AABB 求交, slab method)
  - 曳光线 (颜色 0xffee66, opacity 0.8, 0.8s 淡出)
  - 墙体火花 (7 个 Sphere, 颜色 0xcfd8e4, 0.4s 淡出, 重力 -4)
  - 命中特效 (10 个 Sphere + Ring, 颜色 0xff6633/0xff3333, 0.6s 淡出, 重力 -9.8)
  - 伤害数字 (Label3D billboard, 颜色 #ff4444, 飘升, 1s 淡出)
  - 子弹实体 (Sphere 0.18 + 轨迹线, 颜色 0xffee44/0xffaa33)
  - 视角模型回弹 (z 轴 lerp, dt×12)
  - 连发 (鼠标按下时自动射击)
  - 子弹实体生命周期 (2000ms 淡出, 2500ms 清除)
  - 伤害数字飘升 (vy=2, 重力 -2, 1s 淡出)

- `game_main.gd` (783 行): 集成 weapons 模块
  - 创建 weapons 子节点, 注入依赖
  - 注册消息处理 (BULLET/BULLET_WALL_HIT/HIT_PLAYER/PLAYER_HURT/SHOOT)
  - 实现消息处理逻辑 (坐标转换, 墙体火花, 命中特效, 伤害数字, HP 更新)

**技术决策**:
- 使用纯数学射线-AABB 求交 (slab method), 不用物理引擎 (D-004)
- 场景单例 orchestrator 架构 (D-006), 不用 autoload
- 鼠标输入处理: 左键按下 → `shoot()` + `firing=true`, 松开 → `firing=false` (更符合 FPS 游戏习惯)
- 子弹实体生命周期: 2000ms 淡出, 2500ms 清除 (mirror `main.js:443-449`)
- 伤害数字飘升: vy=2, 重力 -2, 1s 淡出 (mirror `main.js:451-458`)

**验收结果**:
- ✅ 无头模式编译通过 (exit 0, 无报错)
- ⏳ 视觉验收待 Phase 8/9 用 GUI 模式补充