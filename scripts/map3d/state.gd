extends Node
# state.gd — 共享可变状态 (会话/战斗/视角/界面 标量放 session, 可变容器放 store, 连接放 conn)

const Config = preload("res://scripts/map3d/config.gd")

## 连接持有 (由 Map3DNet 在 connect 时赋值, 未连接时为 null)。
var conn: WebSocketPeer

## 可变标量 (会话/战斗/视角/界面)。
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
	"mapSize": Vector3.ZERO,
	"entered_map": false,
	"map_mode": "", # "" / "3d" / "2d" (当前模式; 2D 与 3D 互斥)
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

## 可变容器 (实体/几何/输入/位置/特效)。
var store := {
	# 实体 (userId/bulletId/bedId -> 数据)
	"players": {},
	"bullets": {},
	"beds": {},
	# 地图几何
	"obstacles": [],          ## 参与碰撞的 AABB 盒
	"obstacleMeshes": [],     ## 参与射线检测的网格 (射击/遮挡)
	"mapMeshes": [],           ## 地图网格 (重建地图时清理)
	"mapBounds": Rect2(),      ## 地图内容包围盒 (本地 XZ 平面: position=(minX,minZ), size=(宽,深))
	# 坐标校准 (y 为服务器地面绝对高度, 本地以地面为 0)
	"coordOffset": { "x": 0.0, "y": 0.0, "z": 0.0 },
	# 输入 (触控摇杆/下蹲; 键盘按键改为在 player_controller 中直接轮询 Input.is_key_pressed)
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

## 坐标校准 — 服务器以地图中心 (500000,500000) 为绝对坐标基准; 客户端收到后平移到本地原点,
## 使人物出生点落在建筑地图中心 (0,0)。仅在检测到绝对坐标时启用, 兼容本地坐标服务器。
## y 同样减去服务器地面绝对高度, 本地地面为 0。
func loc(v: Dictionary) -> Dictionary:
	if session.offsetReady:
		var coord_offset = store.get("coordOffset", {"x": 0.0, "y": 0.0, "z": 0.0})
		return {
			"x": v.get("x", 0.0) - coord_offset.x,
			"y": v.get("y", 0.0) - coord_offset.get("y", 0.0),
			"z": v.get("z", 0.0) - coord_offset.z,
		}
	return {
		"x": v.get("x", 0.0),
		"y": v.get("y", 0.0),
		"z": v.get("z", 0.0),
	}
