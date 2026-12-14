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
## FIRE 按钮触点 (mirror input.js: btnFire 的 touchstart→firing=true+shoot(),
## touchend/touchcancel→firing=false)。JS 中触点天然属于 btnFire; Godot 无触点→控件映射,
## 故记录 FIRE 触点ID, 触点释放时才清除 firing (与 JS 的 touchend 语义一致)。
var _fire_touch_id: int = -1

## 触控按钮节点路径 (mirror input.js 的 #btnFire/#btnJump/#btnCrouch/#btnBed)。
## 触点是否落在按钮上由 _button_action_at() 按全局矩形判定 (等价 inUi(t.target))。
const _TOUCH_BUTTONS := {
	"FireButton": "fire",
	"JumpButton": "jump",
	"CrouchButton": "crouch",
	"BedButton": "bed",
}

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
	# 注意: JS 只在 mousedown 时 shoot(), 没有 mouseup 处理, 也不设 firing 标志
	# (firing 标志仅由触控 FIRE 按钮设置; PC 鼠标每击一发, 无自动连发)
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			# 只在指针捕获状态下响应 (mirror input.js: document.pointerLockElement === renderer.domElement)
			if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
				if event.pressed:
					if _weapons and _weapons.has_method("shoot"):
						_weapons.shoot()
	
	# 键盘移动 (mirror input.js 的 keydown/keyup)
	# 注意: JS 用 store.key.w (嵌套对象), Godot 也必须是 store["key"]["w"] (嵌套字典)
	if event is InputEventKey:
		if _state:
			var key_name := _get_key_name(event)
			if not key_name.is_empty():
				var keys: Dictionary = _state.store.get("key", {})
				keys[key_name] = event.pressed
				_state.store["key"] = keys
	
	# E 键交互 (PC) (mirror input.js: addEventListener("keydown", e => { if (e.key === "e") onInteract() }))
	# 注意: JS 的 onInteract() 先检查 selfSleeping (下床), 再找最近空床 (上床)
	if event is InputEventKey:
		if event.pressed and not event.echo:
			if event.keycode == KEY_E and _state:
				if _player_controller and _player_controller.has_method("on_interact"):
					_player_controller.on_interact()
	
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
	
	# ESC 释放鼠标 / 关闭聊天 (mirror input.js: pointerlockchange + chatInput keydown)
	# 注意: JS 的 chatInput keydown 先捕获 ESC 关闭聊天, e.stopPropagation() 阻止冒泡
	if event is InputEventKey:
		if event.pressed and not event.echo:
			if event.keycode == KEY_ESCAPE:
				if _state and _state.session.get("chatOpen", false):
					if _ui and _ui.has_method("close_chat"):
						_ui.close_chat()
				elif Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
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
# 触屏按钮区域判定 (mirror input.js 的 inUi(t.target) + 各按钮独立监听器)
# ============================================================
## 返回触点所在按钮的动作名 ("fire"/"jump"/"crouch"/"bed"); 不在任何按钮上则返回 ""。
## mirror input.js: if (inUi(t.target)) continue; — 触点在按钮上时不当作摇杆/视角。
func _button_action_at(pos: Vector2) -> String:
	if not _ui:
		return ""
	var tc := _ui.get_node_or_null("TouchControls")
	if tc == null:
		return ""
	for node_name in _TOUCH_BUTTONS.keys():
		var btn := tc.get_node_or_null(node_name)
		if btn and btn.get_global_rect().has_point(pos):
			return String(_TOUCH_BUTTONS[node_name])
	return ""

## 按钮触点分发 (mirror input.js: dom.btnXxx 各自的 touchstart/touchend/touchcancel 监听器)。
func _handle_button_touch(idx: int, action: String, pressed: bool) -> void:
	match action:
		"fire":
			# mirror input.js: btnFire touchstart → session.firing = true + shoot();
			# touchend/touchcancel → session.firing = false
			if pressed:
				_fire_touch_id = idx
				if _state:
					_state.session["firing"] = true
				if _weapons and _weapons.has_method("shoot"):
					_weapons.shoot()
			elif _fire_touch_id == idx:
				_fire_touch_id = -1
				if _state:
					_state.session["firing"] = false
		"jump":
			# mirror input.js: btnJump touchstart → tryJump()
			if pressed:
				if _player_controller and _player_controller.has_method("try_jump"):
					_player_controller.try_jump()
		"crouch":
			# mirror input.js: btnCrouch touchstart → store.crouch.on = !store.crouch.on (toggle)
			if pressed and _state:
				var crouch: Dictionary = _state.store.get("crouch", {"on": false})
				crouch["on"] = not bool(crouch.get("on", false))
				_state.store["crouch"] = crouch
		"bed":
			# mirror input.js: btnBed touchstart → onInteract()
			if pressed:
				if _player_controller and _player_controller.has_method("on_interact"):
					_player_controller.on_interact()

# ============================================================
# 触屏: 左摇杆 / 右拖拽瞄准 / 开火·跳跃·下蹲 (mirror input.js 的 touchstart/touchmove/touchend)
# ============================================================
func _handle_touch_start(touches: Array) -> void:
	_last_touch_time = Time.get_ticks_msec()

	for t in touches:
		var idx: int = t.get("index")
		var pos: Vector2 = t.get("position")
		
		# 触点在按钮上: 分发按钮动作, 不当作摇杆/视角
		# (mirror input.js: if (inUi(t.target)) continue; — 按钮触点不进入摇杆/视角逻辑)
		var action := _button_action_at(pos)
		if not action.is_empty():
			_handle_button_touch(idx, action, true)
			continue
		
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
					var R: float = 56.0  # 摇杆半径 (mirror input.js: const R = 56)
					var d: float = sqrt(dx * dx + dy * dy)
					var k: float = min(1.0, d / R)
					# mirror input.js: store.stick.x = cos(ang) * k, store.stick.y = sin(ang) * k
					# 注意: JS 用对象 {x, y}, Godot 也用字典 (不能用 Vector2, 因为 player_controller 读 .get("x"))
					var ang: float = atan2(dy, dx)
					_state.store["stick"] = {"x": cos(ang) * k, "y": sin(ang) * k}
			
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
		
		# 触点若是 FIRE 按钮触点, 清除 firing
		# (mirror input.js: btnFire 的 touchend/touchcancel → session.firing = false;
		#  DOM 中 touchend 派发到触点起始的元素, 与释放位置无关, 故按触点ID判定)
		if _fire_touch_id != -1 and idx == _fire_touch_id:
			_handle_button_touch(idx, "fire", false)
		
		if _state:
			# 释放对应触点的职责
			if idx == _state.session.get("joyTouchId", -1):
				_joy_touch_id = -1
				_state.session["joyTouchId"] = -1
				_state.store["stick"] = {"x": 0.0, "y": 0.0}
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
