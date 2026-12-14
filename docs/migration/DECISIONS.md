# 迁移决策日志 (Decision Log)

> 详细决策记录，按 D-NNN 编号。
> 主进度追踪见: [`docs/MIGRATION_PROGRESS.md`](../MIGRATION_PROGRESS.md)
> 源计划: [`docs/MIGRATION_PLAN_3D_SHOOTER.md`](../MIGRATION_PLAN_3D_SHOOTER.md)

---

## D-001 · 渲染器选择 → **Forward+**

- **决策**: 切换 `project.godot` 的 `renderer/rendering_method` 为 `forward_plus`。
- **理由**: 3D FPS 需要阴影 (PCF soft)、雾效、PBR 材质、ACES tone mapping。gl_compatibility 渲染器阴影/雾效质量受限，无法等价还原 three.js 视觉。计划 §3.1 推荐选项 A。
- **影响**: 项目级改动，影响现有 2D 场景。需在 Phase 0 验证 2D 场景 (proto_test_ui / characters demo) 在 Forward+ 下正常加载。
- **回滚方案**: 若 2D 异常，回退 `gl_compatibility` 并测试 3D 效果。

## D-002 · 字体来源 → **先用 Godot 默认字体，后续替换**

- **决策**: Phase 0 用 `ThemeDB.fallback_font` (Godot 默认字体) 跑通 UI，不阻塞主线。
- **后续**: 下载 Chakra Petch / Inter / JetBrains Mono (Google Fonts) 导入为 `FontFile`，放入 `assets/fonts/`，在 Phase 6 (UI/HUD) 统一替换。
- **理由**: 避免字体下载/导入的网络与导入流程阻塞核心迁移；字体是纯视觉问题，不影响行为等价。

## D-003 · 窗口/缩放设置 → **保持项目级设定**

- **决策**: 保持 `project.godot` 现有窗口设置 (640×360 整数缩放到 1280×720, stretch mode `viewport` + `keep_height` + `integer`)。
- **理由**: 计划 §3.1 允许"接受项目级设定"。3D 场景在 640×360 渲染并整数放大到 1280×720，与项目像素风一致，且不破坏 2D demo 的设定。不在 3D 场景内单独禁用整数缩放（Godot 不支持按场景覆盖）。

## D-004 · 物理/碰撞方案 → **纯数学，不用物理引擎**

- **决策**: 不使用 Godot 物理引擎 (CharacterBody3D / move_and_slide / RayCast)，全部用数学解析 (AABB 最小穿透轴 + 轴向探测 + 数学射线-AABB 求交)。
- **理由**: three.js 版本本身就是纯数学；服务器是权威，客户端只是预测。引入 Godot 物理引擎会引入碰撞检测差异 (epsilon、穿透解析算法不同)，破坏行为等价。

## D-005 · 目录命名空间 → **新建 `map3d/`，不动现有 2D/demo 代码**

- **决策**: 新建 `scripts/map3d/` + `scenes/map3d/`，复用 `scripts/proto_res/` 协议层。
- **理由**: 隔离 3D FPS 代码与现有 2D 农场 demo / proto_test，避免相互影响。

## D-006 · 模块装配 → **场景单例 orchestrator，不用 autoload**

- **决策**: `state` / `net` / `ui_manager` 等模块作为 `scenes/map3d/main.tscn` 场景树内的节点，由挂在根节点 `Main` 上的 `game_main.gd` (orchestrator) 统一装配；**不**在 `project.godot` 注册 `Map3DState` / `Map3DNet` autoload。
- **理由**:
  - **D-005 隔离原则**: autoload 会全局注入所有场景 (含现有 2D demo / proto_test)，其 `_process` 与共享状态在 3D 场景未运行时也存活，违背隔离。
  - **生命周期对齐**: three.js 的 module 单例 (import 的共享可变状态) 生命周期 = 3D 客户端页面；Godot 等价 = 3D 客户端场景树内的节点，而非项目级全局。
  - **逐 Phase 可独立验证**: 直接运行 `main.tscn` 即可，无全局副作用，不回写 `project.godot`。
- **影响**: 计划 §2.3 原 proposed 的 autoload 方案 (Map3DState / Map3DNet) 被本决策取代；`project.godot` 不新增 autoload 条目。模块间引用通过 orchestrator 注入 (`init(state)` / `init(net, state)`)，与 JS 的 import 共享单例语义等价。
- **回滚方案**: 若后续需要跨场景共享 3D 状态，再评估迁移到 autoload (届时需处理与 2D demo 的隔离)。