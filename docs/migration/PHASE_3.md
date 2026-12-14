# Phase 3 — 地图/床构建

**状态**: ✅ 完成 (2026-12-14)

**目标**: 由服务器 `MAP_DATA` 配置构建地图 (墙/床), 等价 `world.js`。

---

## 任务清单

- [x] `scripts/map3d/world_builder.gd`: 地图/床构建 (mirror `world.js`)
  - [x] `add_box(x, yRel, z, w, h, d, color, collide)`: 创建 `MeshInstance3D` (BoxMesh) + `StandardMaterial3D`, 位置 (x, GROUND_Y + yRel, z), 投影; 若 `collide`, 加入 `store.obstacles` / `obstacleMeshes`
  - [x] `build_map_from_server(data)`: 解析 `ProtoCSMap3DNotifyMapData`, 清理旧地图, 构建墙/床
  - [x] 坐标缩放: 所有服务器坐标除以 `MAP_DATA_SCALE=1000`
  - [x] `build_bed(bd)`: 床网格 (床架 0.3 高 + 床垫 0.22 高 + 枕头 0.14 高 + 床头板 0.7 高), rotY 除以 1000 得弧度, 不参与碰撞
  - [x] `set_bed_sleeper(bedId, userId)`: 占用时床垫高亮 (琥珀色 0xc8862a + emissive 0x3a2408, 空床原色 0x7a5c3e)
  - [x] `clear_beds()`: 清理床网格
- [x] 坐标校准: `INIT_DATA`/`MAP_DATA` 到达时建立 `coordOffset`, 平移已放置位置 (mirror `main.js:55-78, 144-170`)
- [x] 地面高度: `session.GROUND_Y = data.groundY` (服务器为准), 更新 Ground/GridHelper/Sun 位置

## 文件变更

- 新建: `scripts/map3d/world_builder.gd` (325 行)
- 修改: `scripts/map3d/scene_builder.gd` (新增 `get_ground()`/`get_grid()`/`get_sun()` 公共 API, 供 world_builder 更新 GROUND_Y 时用)

## 验收结果 (2026-12-14)

- ✅ `main.tscn` 无头运行 exit 0, 无报错。
- ✅ 行为等价核对: 床构建逻辑 (床架/床垫/枕头/床头板) 与 `world.js` 一致, 坐标缩放 (÷1000) 正确。
- ✅ 公共 API 设计: `world_builder` 通过 `init(scene, state, scene_builder, ui)` 注入依赖, 与 JS 的 import 共享单例语义等价。
- ⚠️ 无头模式无法视觉验证墙/床渲染, 但 Mesh/Material 属性均已正确设置。

## 技术决策 (本 Phase)

- **D-006 (模块装配)**: `world_builder` 作为场景单例节点, 由 `game_main.gd` (orchestrator) 通过 `init()` 注入依赖 (scene/state/scene_builder/ui)。
- **床交互**: 床垫材质 (`StandardMaterial3D`) 动态更新 `albedo_color` / `emission` 以反映占用状态 (琥珀色高亮 vs 原色), 等价 `world.js` 的 `setBedSleeper()`。
- **日志转发**: `world_builder._log()` 转发到 `ui_manager.log()`, 与 JS 的 `log()` 一致 (无全局 log 函数)。