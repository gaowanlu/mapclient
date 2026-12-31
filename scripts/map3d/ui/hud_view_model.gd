class_name HudViewModel
extends RefCounted
# hud_view_model.gd — UI 的唯一数据入口 (ViewModel)。
#
# 背景: 游戏状态仍由 state.gd 的 session/store 两个 Dictionary 持有,
# 但视图层禁止直接访问 state.gd / _state.session。所有读取/写入都经过
# 本类, 这样:
#   1) 面板脚本只依赖 HudViewModel, 可脱离游戏单独预览/测试;
#   2) 以后 state 从 Dictionary 换成 Resource/typed 模型时, 只改这一个文件;
#   3) 格式化与派生状态 (如"是否已登录") 收敛在这里, 不散落在各面板。
#
# 本类不发网络请求、不操作节点, 只做数据访问与纯计算。

var _state: Node

func _init(state: Node = null) -> void:
	_state = state

func bind(state: Node) -> void:
	_state = state

func is_bound() -> bool:
	return _state != null

# ---- 原始字典访问 (仅供 ViewModel 内部与极少数需要容器引用的场景) ----
func session() -> Dictionary:
	return _state.session if _state != null else {}

func store() -> Dictionary:
	return _state.store if _state != null else {}

func session_value(key: String, default: Variant = null) -> Variant:
	if _state == null:
		return default
	return _state.session.get(key, default)

func store_value(key: String, default: Variant = null) -> Variant:
	if _state == null:
		return default
	return _state.store.get(key, default)

func set_session_value(key: String, value: Variant) -> void:
	if _state != null:
		_state.session[key] = value

func set_store_value(key: String, value: Variant) -> void:
	if _state != null:
		_state.store[key] = value

# ---- 派生状态 (纯计算, 无副作用) ----
func self_id() -> String:
	return str(session_value("selfId", ""))

func is_logged_in() -> bool:
	return not self_id().is_empty()

func entered_map() -> bool:
	return bool(session_value("entered_map", false))

## 当前玩法模式: "" (未入图) / "3d" / "2d" (2D 与 3D 互斥)。
func map_mode() -> String:
	return str(session_value("map_mode", ""))

func is_3d_mode() -> bool:
	return map_mode() == "3d"

func is_2d_mode() -> bool:
	return map_mode() == "2d"

func chat_open() -> bool:
	return bool(session_value("chatOpen", false))

func set_chat_open(open: bool) -> void:
	set_session_value("chatOpen", open)

func last_sequence() -> int:
	return int(session_value("lastSeq", 0))

func hp() -> int:
	return int(session_value("myHp", 200))

func max_hp() -> int:
	return int(session_value("myMaxHp", 200))

func hp_ratio() -> float:
	return clampf(float(hp()) / float(maxi(1, max_hp())), 0.0, 1.0)

func kills() -> int:
	return int(session_value("kills", 0))

func deaths() -> int:
	return int(session_value("deaths", 0))

func last_drift() -> float:
	return float(session_value("lastDrift", 0.0))

func drift_good() -> bool:
	return bool(session_value("driftGood", true))

func local_position() -> Vector3:
	return store_value("localPos", Vector3.ZERO)

func server_position() -> Vector3:
	return store_value("serverPos", Vector3.ZERO)

func players() -> Dictionary:
	return store_value("players", {})

func beds() -> Dictionary:
	return store_value("beds", {})

## 地图内容包围盒 (本地 XZ 平面: position=(minX,minZ), size=(宽,深));
## 尺寸不固定, 由服务器下发内容动态计算; 未收到地图内容时为空矩形。
func map_bounds() -> Rect2:
	return store_value("mapBounds", Rect2())

## 是否靠近空床 (XZ 距离 <= 3.5)。游戏规则只在这里判定一次, 视图只渲染结果。
func near_empty_bed() -> bool:
	if not is_logged_in():
		return false
	if bool(session_value("selfSleeping", false)):
		return false
	var self_pos := local_position()
	var beds := beds()
	for bed_id in beds.keys():
		var bed: Dictionary = beds[bed_id]
		if bed.get("sleeper", null) != null:
			continue
		var dx := self_pos.x - float(bed.get("x", 0.0))
		var dz := self_pos.z - float(bed.get("z", 0.0))
		if dx * dx + dz * dz <= 12.25:  # 3.5^2
			return true
	return false
