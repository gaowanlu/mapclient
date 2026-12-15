extends Node
# ============================================================
# state.gd — 共享可变状态 (镜像 3d-shooter/src/state.js)
#
# 架构: 场景单例 — 由 game_main.gd (orchestrator) 实例化为子节点, 生命周期
#   与 3D 客户端场景树一致 (mirror JS 的 module 单例: 页面级共享可变状态)。
#   不注册为 project.godot 的 autoload, 以保持与现有 2D/demo 代码隔离 (D-005/D-006)。
#
# 约定 (全局一致):
#   · 会变的基本类型/布尔/字符串 一律放进可变持有对象 `session`
#   · 会变长的容器 (Map / Array / 对象) 一律放进 `store`
#   · 连接对象单独放 `conn`
#   · three.js 的 `dom` 对象 (DOM 引用) 在 Godot 中没有对应物 —
#     UI 是 Control 树, 通过节点路径访问 (见 ui_manager.gd / hud 场景)。
# 其它模块只访问本单例, 不各自维护副本。
# ============================================================

const Config = preload("res://scripts/map3d/config.gd")

## 连接持有 (mirror state.js 的 `export const conn = { ws: null }`)。
## three.js 把 WebSocket 放在 conn.ws; Godot 里 conn 直接是 WebSocketPeer 引用
## (由 Map3DNet 在 connect 时赋值, 未连接时为 null)。
var conn: WebSocketPeer

## 可变标量 (会话/战斗/视角/界面) — mirror state.js 的 session。
## 注意: three.js 用 JS 对象, 这里用 Dictionary; 键名与 config.js 对齐。
var session := {
	# 身份
	"selfId": null,
	"lastSeq": 0,
	# 战斗
	"myHp": 200,
	"myMaxHp": 200,
	"kills": 0,
	"deaths": 0,
	"lastShootTime": 0,
	"firing": false,
	# 地图
	"GROUND_Y": Config.GROUND_Y_DEFAULT,
	"mapName": "",
	"entered_map": false,  # 是否已进入地图
	# 床
	"selfSleeping": false,
	"selfSleepBedId": null,
	# 视角 / 移动
	"yaw": 0.0,
	"pitch": 0.0,
	"onGround": true,
	# 触控
	"joyTouchId": null,
	"lookTouchId": null,
	"lastTouchTime": 0,
	# 界面
	"chatOpen": false,
	"othersOpen": false,
	# 漂移仪表
	"lastDrift": 0.0,
	"driftGood": true,
	"cpAccum": 0.0,
	# 坐标校准
	"offsetReady": false,
	# 网络 (RTT 探测)
	"rtt": -1,
}

## 可变容器 — mirror state.js 的 store。
## three.js 用 Map/Array/Vector3, Godot 里 Map→Dictionary, Vector3→Vector3。
var store := {
	# 实体 (userId/bulletId/bedId -> 数据)
	"players": {},
	"bullets": {},
	"beds": {},
	# 地图几何
	"obstacles": [],          ## 参与碰撞的 AABB 盒
	"obstacleMeshes": [],     ## 参与射线检测的网格 (射击/遮挡)
	"mapMeshes": [],           ## 地图网格 (重建地图时清理)
	# 坐标校准
	"coordOffset": { "x": 0.0, "z": 0.0 },
	# 输入
	"key": {},
	"stick": { "x": 0.0, "y": 0.0 },
	"crouch": { "on": false },
	"joyOrigin": { "x": 0.0, "y": 0.0 },
	"lookLast": null,
	# 位置
	"localPos": Vector3.ZERO,
	"serverPos": Vector3.ZERO,
	"velY": { "v": 0.0 },
	# 特效
	"driftBuf": [],
	"dmgNums": [],
}

## 坐标校准 — mirror state.js 的 loc()。
## 服务器以地图中心 (500000,500000) 为绝对坐标基准; 客户端收到后平移到本地原点,
## 使人物出生点落在建筑地图中心 (0,0)。仅在检测到绝对坐标时启用, 兼容本地坐标服务器。
##
## three.js: loc(v) 接受带 x/y/z 的对象, 返回校准后的新对象。
## Godot: 接受带 x/y/z 键的 Dictionary, 返回校准后的 Dictionary。
func loc(v: Dictionary) -> Dictionary:
	if session.offsetReady:
		var coord_offset = store.get("coordOffset", {"x": 0.0, "z": 0.0})
		return {
			"x": v.get("x", 0.0) - coord_offset.x,
			"y": v.get("y", 0.0),
			"z": v.get("z", 0.0) - coord_offset.z,
		}
	return {
		"x": v.get("x", 0.0),
		"y": v.get("y", 0.0),
		"z": v.get("z", 0.0),
	}
