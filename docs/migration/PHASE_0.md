# Phase 0 — 决策与骨架

**状态**: ✅ 完成 (2026-12-14)

**目标**: 确定渲染器/字体/目录骨架, 搭好可运行的空场景。

---

## 任务清单

- [x] 决策渲染器 (D-001: Forward+)
- [x] 决策字体来源 (D-002: 默认字体)
- [x] 决策窗口设置 (D-003: 保持项目级)
- [x] 创建目录骨架: `scripts/map3d/` + `scenes/map3d/` (+ `assets/fonts/`)
- [x] 创建 `scenes/map3d/main.tscn` (空 Node3D + WorldEnvironment: 背景 0x0a1322 + 雾效 + ACES)
- [x] 验证: 运行空场景, 确认渲染器/窗口设置正确

## 文件变更

- 新建: `scenes/map3d/main.tscn`

## 验收结果 (2026-12-14)

- ✅ `main.tscn` 无头运行 exit 0, 无报错。
- ✅ 切换 Forward+ 后, 现有 2D 场景 (`proto_test_ui.tscn` / `control.tscn`) 均正常加载 (exit 0)。
- ⚠️ 无头模式无法视觉验证雾效/背景色, 但 Environment 配置已就位 (背景 0x0a1322, 线性雾近似, ACES tonemap exposure 1.15)。

## 主场景切换 (D-003 附注)

暂不切换 `run/main_scene`, 保留 `proto_test_ui.tscn` 为默认; 3D 场景用 `--path . scenes/map3d/main.tscn` 显式运行。Phase 8/9 集成时再定最终主场景。