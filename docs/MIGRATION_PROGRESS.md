# AVANT MAPSVR·3D — three.js → Godot 迁移进度

> 主控索引: 全局状态 + 各 Phase 简要进度。
> 详细任务/文件变更/验收结果/技术决策见 `docs/migration/` 下分文档。
> 源计划: [`docs/MIGRATION_PLAN_3D_SHOOTER.md`](./MIGRATION_PLAN_3D_SHOOTER.md)

---

## 全局状态

| Phase | 名称 | 状态 | 验收 | 完成时间 | 详细日志 |
|---|---|---|---|---|---|
| 0 | 决策与骨架 | ✅ 完成 | ✅ 无报错加载 | 2026-12-14 | [PHASE_0.md](./migration/PHASE_0.md) |
| 1 | 网络与协议层 | ✅ 完成 | ✅ exit 0, 无报错 | 2026-12-14 | [PHASE_1.md](./migration/PHASE_1.md) |
| 2 | 3D 场景基础 | ✅ 完成 | ✅ exit 0, 无报错 | 2026-12-14 | [PHASE_2.md](./migration/PHASE_2.md) |
| 3 | 地图/床构建 | ✅ 完成 | ✅ exit 0, 无报错 | 2026-12-14 | [PHASE_3.md](./migration/PHASE_3.md) |
| 4 | 玩家控制器 | ✅ 完成 | ✅ exit 0, 无报错 | 2026-12-15 | [PHASE_4.md](./migration/PHASE_4.md) |
| 5 | 武器与战斗 | ✅ 完成 | ✅ exit 0, 无报错 | 2026-12-15 | [PHASE_5.md](./migration/PHASE_5.md) |
| 6 | UI/HUD | ✅ 完成 | ✅ exit 0, 无报错 | 2026-12-15 | [PHASE_6.md](./migration/PHASE_6.md) |
| 7 | 触控输入 | ✅ 完成 | ✅ exit 0, 无报错 | 2026-12-15 | [PHASE_7.md](./migration/PHASE_7.md) |
| 8 | 集成与主循环 | ✅ 完成 | ✅ exit 0, 无报错 | 2026-12-15 | [PHASE_8.md](./migration/PHASE_8.md) |
| 9 | 验收与打磨 | ✅ 完成 | ✅ exit 0, 无报错 | 2026-12-15 | [PHASE_9.md](./migration/PHASE_9.md) |

状态图例: ⬜ 未开始 · ⏳ 进行中 · ✅ 完成并通过验收 · ⚠️ 有风险/回滚

## 决策日志

完整决策记录 (D-001 ~ D-006): [`docs/migration/DECISIONS.md`](./migration/DECISIONS.md)

| 编号 | 主题 | 决策 |
|---|---|---|
| D-001 | 渲染器 | Forward+ (PCF soft / 雾 / PBR / ACES) |
| D-002 | 字体 | 先用 Godot 默认, Phase 6 替换 |
| D-003 | 窗口/缩放 | 保持项目级 (640×360 → 1280×720, integer) |
| D-004 | 物理/碰撞 | 纯数学 (AABB 最小穿透轴 + 轴向探测), 不用物理引擎 |
| D-005 | 目录 | 新建 `map3d/`, 不动 2D/demo |
| D-006 | 模块装配 | 场景单例 orchestrator, 不用 autoload |

## 当前进度速览

- **已完成**: Phase 0 ~ Phase 9 (协议层 + 3D 场景基础 + 地图/床 + 玩家控制器 + 武器与战斗 + UI/HUD + 触控输入 + 集成与主循环 + 验收与打磨)
- **下一步**: 视觉/手感验收待 GUI 模式补充 (当前环境无 GUI); 性能优化 (MultiMesh/对象池) 留作后续

## 备注

- 暂不切换 `run/main_scene`, 3D 场景用 `--path . scenes/map3d/main.tscn` 显式运行。Phase 8/9 集成时再定最终主场景。
- 无头模式 (`--headless`) 只能验证 exit code, 无法视觉验证渲染, 视觉验收需在 Phase 8/9 用 GUI 模式补充。