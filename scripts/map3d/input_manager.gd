extends Node
# ============================================================
# input_manager.gd — 键盘/鼠标/触控输入 (镜像 3d-shooter/src/input.js)
#
# 职责: 注册输入监听器, 处理移动/视角/射击/跳跃/下蹲/床交互/聊天开关/指针锁定。
#
# 依赖注入 (D-006): orchestrator (game_main.gd) 通过 init(state, net, weapons, player_controller, ui_manager) 注入引用。
#   input_manager 不 import 其他模块 (避免循环依赖, 与 JS 的 import 共享单例等价)。
#
# 与 input.js 的差异:
#   · JS 用 DOM 事件监听器; Godot 用 _input() / _unhandled_input() 回调。
#   · JS 的 isTouch → Godot 的 DisplayServer.is_touchscreen_available()。
#   · JS 的 store.key → Godot 的 store.key (Dictionary)。
# ============================================================

const Config = preload("res://scripts/map3d/config.gd")

## 共享状态 (由 orchestrator 注入)。
var _state: Node
## 网络节点 (用于发送消息)。
var _net: Node
## 武器节点 (用于射击)。
var _weapons: Node
## 玩家控制器 (用于跳跃/床交互)。
var _player_controller: Node
## UI 管理器 (用于聊天开关)。
var _ui: Node

## 触控状态 (mirror input.js 的 session.joyTouchId / lookTouchId)。
var _joy_touch_id: int = -1
var _look_touch_id: int = -1
var _last_touch_time: int = 0

## 鼠标灵敏度 (mirror config.js: MOUSE_SENS)。
const MOUSE_SENS := 0.0022
## 触控瞄准灵敏度 (mirror config.js: LOOK_TOUCH_SENS)。
const LOOK_TOUCH_SENS := 0.0045

# ============================================================
# 初始化 (由 orchestrator 调用)
# ============================================================
func init(state: Node, net: Node, weapons: Node, player_controller: Node, ui: Node) -> void:
	_state = state
	_net = net
	_weapons = weapons
	_player_controller = player_controller
	_ui = ui

func _ready() -> void:
	# 初始指针状态 (mirror input.js: 初始不锁定)
	pass

# ============================================================
# 进入第一人称 (指针锁定 / 触控) (mirror input.js 的 enterGame)
# ============================================================
func enter_game() -> void:
	if _is_touchscreen():
		# 触屏: 隐藏提示, 记录触控时间
		if _state:
			_state.session["lastTouchTime"] = Time.get_ticks_msec()
	else:
		# PC: 请求指针锁定
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

# ============================================================
# 鼠标视角 (mirror input.js 的 mousemove)
# ============================================================
func _unhandled_input(event: InputEvent) -> void:
	# 鼠标视角 (mirror input.js: document.addEventListener("mousemove"))
	if event is InputEventMouseMotion:
		# 只在指针锁定状态下响应 (mirror input.js: document.pointerLockElement === renderer.domElement)
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			if _state:
				var sensitivity: float = MOUSE_SENS
				var yaw: float = -event.relative.x * sensitivity
				var pitch: float = -event.relative.y * sensitivity
				_state.session["yaw"] += yaw
				_state.session["pitch"] = clamp(_state.session["pitch"] + pitch, -PI/2 + 0.05, PI/2 - 0.05)
	
	# 鼠标射击 (mirror input.js: renderer.domElement.addEventListener("mousedown"))
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			# 只在指针捕获状态下响应 (mirror input.js: document.pointerLockElement === renderer.domElement)
			if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
				if event.pressed:
					if _weapons and _weapons.has_method("shoot"):
						_weapons.shoot()
				else:
					if _weapons and _weapons.has_method("set_firing"):
						_weapons.set_firing(false)
	
	# 键盘移动 (mirror input.js 的 keydown/keyup)
	if event is InputEventKey:
		if _state:
			var key_name := _get_key_name(event)
			if not key_name.is_empty():
				_state.store[key_name] = event.pressed
	
	# E 键交互 (PC) (mirror input.js: addEventListener("keydown", e => { if (e.key === "e") onInteract() }))
	if event is InputEventKey:
		if event.pressed and not event.echo:
			if event.keycode == KEY_E and _state:
				# 查找最近的空床并上床/下床 (mirror player.js 的 onInteract)
				if _player_controller and _player_controller.has_method("nearest_free_bed"):
					var bed: String = _player_controller.nearest_free_bed()
					if not bed.is_empty():
						if _player_controller.has_method("send_sleep"):
							_player_controller.send_sleep(bed, true)
				elif _state:
					# 下床
					if _player_controller.has_method("send_sleep"):
						_player_controller.send_sleep("", false)
	
	# T 键 打开/关闭聊天 (mirror input.js: addEventListener("keydown", e => { if (e.key === "t") openChat/closeChat }))
	if event is InputEventKey:
		if event.pressed and not event.echo:
			if event.keycode == KEY_T and _state:
				if _state.session.get("chatOpen", false):
					if _ui and _ui.has_method("close_chat"):
						_ui.close_chat()
				else:
					if _ui and _ui.has_method("open_chat"):
						_ui.open_chat()
	
	# ESC 释放鼠标 (mirror input.js: pointerlockchange)
	if event is InputEventKey:
		if event.pressed and not event.echo:
			if event.keycode == KEY_ESCAPE:
				if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
					Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

# ============================================================
# 触屏检测 (mirror input.js 的 isTouch)
# ============================================================
func _is_touchscreen() -> bool:
	return DisplayServer.is_touchscreen_available()

# ============================================================
# 按键名映射 (mirror input.js 的 store.key)
# ============================================================
func _get_key_name(event: InputEvent) -> String:
	if event is InputEventKey:
		# 空格
		if event.keycode == KEY_SPACE:
			return "space"
		# WASD
		if event.keycode == KEY_W:
			return "w"
		if event.keycode == KEY_A:
			return "a"
		if event.keycode == KEY_S:
			return "s"
		if event.keycode == KEY_D:
			return "d"
		# Shift (下蹲)
		if event.keycode == KEY_SHIFT:
			return "shift"
	return ""

# ============================================================
# 触屏: 左摇杆 / 右拖拽瞄准 / 开火·跳跃·下蹲 (mirror input.js 的 touchstart/touchmove/touchend)
# ============================================================
func _handle_touch_start(touches: Array) -> void:
	_last_touch_time = Time.get_ticks_msec()

	for t in touches:
		var idx: int = t.get("index")
		var pos: Vector2 = t.get("position")
		
		# 检测是否有点击在 UI 上 (需要检查节点路径)
		# mirror input.js: if (inUi(t.target)) continue;
		# 这里简化处理: 只检测视口区域
		
		if _state:
			# 判断左右区域 (mirror input.js: t.clientX < innerWidth * 0.5)
			var screen_width: float = ProjectSettings.get_setting("display/window/size/viewport_width")
			var is_left_side := pos.x < screen_width * 0.5
			
			# 左半屏: 虚拟摇杆 (mirror input.js: session.joyTouchId)
			if is_left_side and _joy_touch_id == -1:
				_joy_touch_id = idx
				_state.session["joyTouchId"] = idx
				_state.store["joyOrigin"] = pos
				_state.store["stick"] = Vector2.ZERO
			
			# 右半屏: 视角控制 (mirror input.js: session.lookTouchId)
			elif not is_left_side and _look_touch_id == -1:
				_look_touch_id = idx
				_state.session["lookTouchId"] = idx
				_state.store["lookLast"] = pos

func _handle_touch_move(touches: Array) -> void:
	for t in touches:
		var idx: int = t.get("index")
		var pos: Vector2 = t.get("position")
		
		if _state:
			# 虚拟摇杆 (mirror input.js: store.joyOrigin / store.stick)
			if idx == _state.session.get("joyTouchId", -1):
				if _joy_touch_id != -1:
					var origin: Vector2 = _state.store.get("joyOrigin", Vector2.ZERO)
					var dx: float = pos.x - origin.x
					var dy: float = pos.y - origin.y
					var radius: float = 56.0  # 摇杆半径 (mirror input.js: const R = 56)
					var k: float = min(absf(dx) / radius, 1.0)
					var dir := Vector2(dx, dy).normalized()
					_state.store["stick"] = dir * k
			
			# 视角控制 (mirror input.js: session.yaw / session.pitch)
			elif idx == _state.session.get("lookTouchId", -1):
				if _look_touch_id != -1:
					var last: Vector2 = _state.store.get("lookLast", Vector2.ZERO)
					var delta := pos - last
					var sensitivity: float = LOOK_TOUCH_SENS
					_state.session["yaw"] -= delta.x * sensitivity
					_state.session["pitch"] -= delta.y * sensitivity
					# 限制俯仰范围 (mirror input.js: Math.max(-Math.PI / 2 + 0.05, ...))
					_state.session["pitch"] = clamp(_state.session["pitch"], -PI/2 + 0.05, PI/2 - 0.05)
					_state.store["lookLast"] = pos

func _handle_touch_end(touches: Array) -> void:
	for t in touches:
		var idx: int = t.get("index")
		
		if _state:
			# 释放对应触点的职责
			if idx == _state.session.get("joyTouchId", -1):
				_joy_touch_id = -1
				_state.session["joyTouchId"] = -1
				_state.store["stick"] = Vector2.ZERO
			elif idx == _state.session.get("lookTouchId", -1):
				_look_touch_id = -1
				_state.session["lookTouchId"] = -1
	
	# 兼容旧代码: 更新lastTouchTime (用于触摸检测逻辑)
	if _state:
		_state.session["lastTouchTime"] = Time.get_ticks_msec()

func _input(event: InputEvent) -> void:
	# 只处理触屏事件
	if not _is_touchscreen():
		return
	
	# 处理触屏事件
	if event is InputEventScreenTouch:
		if event.pressed:
			_handle_touch_start([{"index": event.get_index(), "position": event.get_position()}])
		else:
			_handle_touch_end([{"index": event.get_index(), "position": event.get_position()}])
	
	elif event is InputEventScreenDrag:
		_handle_touch_move([{"index": event.get_index(), "position": event.get_position()}])
