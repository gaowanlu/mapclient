# AVANT MAPSVR·3D — three.js → Godot 迁移进度追踪

> 本文件是迁移执行的**主控进度表**。每完成一个 Phase 在此登记状态、决策与验收结果。
> 详细实现记录见各 Phase 的分节日志（本文件末尾 / `docs/` 下的分文档）。
> 源计划: `docs/MIGRATION_PLAN_3D_SHOOTER.md`

---

## 全局状态

| Phase | 名称 | 状态 | 验收 | 完成时间 |
|---|---|---|---|---|
| 0 | 决策与骨架 | ✅ 完成 | ✅ 3D+2D 场景均无报错加载 | 2026-12-14 |
| 1 | 网络与协议层 | ⬜ 未开始 | — | — |
| 2 | 3D 场景基础 | ⬜ 未开始 | — | — |
| 3 | 地图/床构建 | ⬜ 未开始 | — | — |
| 4 | 玩家控制器 | ⬜ 未开始 | — | — |
| 5 | 武器与战斗 | ⬜ 未开始 | — | — |
| 6 | UI/HUD | ⬜ 未开始 | — | — |
| 7 | 触控输入 | ⬜ 未开始 | — | — |
| 8 | 集成与主循环 | ⏳ 未开始 | — | — |
| 9 | 验收与打磨 | ⬜ 未开始 | — | — |

状态图例: ⬜ 未开始 · ⏳ 进行中 · ✅ 完成并通过验收 · ⚠️ 有风险/回滚

---

## 关键决策记录 (Decision Log)

### D-001 · 渲染器选择 → **Forward+**
- **决策**: 切换 `project.godot` 的 `renderer/rendering_method` 为 `forward_plus`。
- **理由**: 3D FPS 需要阴影 (PCF soft)、雾效、PBR 材质、ACES tone mapping。gl_compatibility 渲染器阴影/雾效质量受限，无法等价还原 three.js 视觉。计划 §3.1 推荐选项 A。
- **影响**: 项目级改动，影响现有 2D 场景。需在 Phase 0 验证 2D 场景 (proto_test_ui / characters demo) 在 Forward+ 下正常加载。
- **回滚方案**: 若 2D 异常，回退 `gl_compatibility` 并测试 3D 效果。

### D-002 · 字体来源 → **先用 Godot 默认字体，后续替换**
- **决策**: Phase 0 用 `ThemeDB.fallback_font` (Godot 默认字体) 跑通 UI，不阻塞主线。
- **后续**: 下载 Chakra Petch / Inter / JetBrains Mono (Google Fonts) 导入为 `FontFile`，放入 `assets/fonts/`，在 Phase 6 (UI/HUD) 统一替换。
- **理由**: 避免字体下载/导入的网络与导入流程阻塞核心迁移；字体是纯视觉问题，不影响行为等价。

### D-003 · 窗口/缩放设置 → **保持项目级设定**
- **决策**: 保持 `project.godot` 现有窗口设置 (640×360 整数缩放到 1280×720, stretch mode `viewport` + `keep_height` + `integer`)。
- **理由**: 计划 §3.1 允许"接受项目级设定"。3D 场景在 640×360 渲染并整数放大到 1280×720，与项目像素风一致，且不破坏 2D demo 的设定。不在 3D 场景内单独禁用整数缩放（Godot 不支持按场景覆盖）。

### D-004 · 物理/碰撞方案 → **纯数学，不用物理引擎**
- **决策**: 不使用 Godot 物理引擎 (CharacterBody3D / move_and_slide / RayCast)，全部用数学解析 (AABB 最小穿透轴 + 轴向探测 + 数学射线-AABB 求交)。
- **理由**: three.js 版本本身就是纯数学；服务器是权威，客户端只是预测。引入 Godot 物理引擎会引入碰撞检测差异 (epsilon、穿透解析算法不同)，破坏行为等价。

### D-005 · 目录命名空间 → **新建 `map3d/`，不动现有 2D/demo 代码**
- **决策**: 新建 `scripts/map3d/` + `scenes/map3d/`，复用 `scripts/proto_res/` 协议层。
- **理由**: 隔离 3D FPS 代码与现有 2D 农场 demo / proto_test，避免相互影响。

---

## Phase 0 — 决策与骨架

**目标**: 确定渲染器/字体/目录骨架, 搭好可运行的空场景。

**任务清单**:
- [x] 决策渲染器 (D-001: Forward+)
- [x] 决策字体来源 (D-002: 默认字体)
- [x] 决策窗口设置 (D-003: 保持项目级)
- [x] 创建目录骨架: `scripts/map3d/` + `scenes/map3d/` (+ `assets/fonts/`)
- [x] 创建 `scenes/map3d/main.tscn` (空 Node3D + WorldEnvironment: 背景 0x0a1322 + 雾效 + ACES)
- [x] 验证: 运行空场景, 确认渲染器/窗口设置正确

**验收结果** (2026-12-14):
- ✅ `main.tscn` 无头运行 exit 0, 无报错。
- ✅ 切换 Forward+ 后, 现有 2D 场景 (`proto_test_ui.tscn` / `control.tscn`) 均正常加载 (exit 0)。
- ⚠️ 无头模式无法视觉验证雾效/背景色, 但 Environment 配置已就位 (背景 0x0a1322, 线性雾近似, ACES tonemap exposure 1.15)。
- 主场景切换 (D-003 附注): 暂不切换 `run/main_scene`, 保留 `proto_test_ui.tscn` 为默认; 3D 场景用 `--path . scenes/map3d/main.tscn` 显式运行。Phase 8/9 集成时再定最终主场景。

---

*最后更新: 2026-12-14 · Phase 0 启动*