extends Node
# input_manager.gd — 键盘/鼠标/触控输入

const Config = preload("res://scripts/map3d/config.gd")
const Settings = preload("res://scripts/map3d/settings.gd")

var _state: Node
var _net: Node
var _weapons: Node
var _player_controller: Node
var _ui: Node

var _joy_touch_id: int = -1
var _look_touch_id: int = -1
var _last_touch_time: int = 0
# FIRE 按钮触点 ID: 触点按下时置位并开火, 释放该触点时才停止开火
# (Godot 无触点→控件绑定, 故手动跟踪)
var _fire_touch_id: int = -1

const _TOUCH_BUTTONS := {
	"FireButton": "fire",
	"JumpButton": "jump",
	"CrouchButton": "crouch",
	"BedButton": "bed",
	"ViewButton": "view",
}

## 当前设置 (ui_manager 写入 session["settings"]; 缺失时用默认值)。
func _settings() -> Dictionary:
	if _state == null:
		return Settings.defaults()
	var s: Variant = _state.session.get("settings", null)
	return s if s is Dictionary else Settings.defaults()

func init(state: Node, net: Node, weapons: Node, player_controller: Node, ui: Node) -> void:
	_state = state
	_net = net
	_weapons = weapons
	_player_controller = player_controller
	_ui = ui

func enter_game() -> void:
	if _is_touchscreen():
		if _state:
			_state.session["lastTouchTime"] = Time.get_ticks_msec()
		return
	if _can_capture_mouse():
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

## 是否允许锁定鼠标: 已进入地图、无全屏面板/聊天框占用、且非触屏设备。
func _can_capture_mouse() -> bool:
	if _is_touchscreen():
		return false
	if _ui and _ui.has_method("is_game_input_active"):
		return bool(_ui.is_game_input_active())
	return _state != null and bool(_state.session.get("entered_map", false))

## 鼠标视角: 相对位移 → yaw/pitch (相机为默认 YXZ 欧拉序, 先绕 Y 再绕 X)。
func _apply_mouse_look(relative: Vector2) -> void:
	if _state == null:
		return
	var s := _settings()
	var sens: float = Config.MOUSE_SENS * float(s.get(Settings.KEY_MOUSE_SENS, 1.0))
	var pitch_dir := 1.0 if bool(s.get(Settings.KEY_INVERT_Y, false)) else -1.0
	_state.session["yaw"] = float(_state.session.get("yaw", 0.0)) - relative.x * sens
	_state.session["pitch"] = clamp(
		float(_state.session.get("pitch", 0.0)) + pitch_dir * relative.y * sens,
		-PI / 2 + 0.05,
		PI / 2 - 0.05
	)

## 鼠标左键: 锁定时射击; 未锁定时点击空白处重新锁定 (点在 HUD 按钮上则交给 GUI)。
func _handle_mouse_button(event: InputEventMouseButton) -> void:
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		if event.pressed and _weapons and _weapons.has_method("shoot"):
			_weapons.shoot()
		return
	if not event.pressed or not _can_capture_mouse():
		return
	var vp := get_viewport()
	if vp and vp.gui_get_hovered_control() != null:
		return
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		if event.pressed and not event.echo:
			if event.keycode == KEY_E and _state:
				if _player_controller and _player_controller.has_method("on_interact"):
					_player_controller.on_interact()
	
	if event is InputEventKey:
		if event.pressed and not event.echo:
			if event.keycode == KEY_T and _state:
				if _state.session.get("chatOpen", false):
					if _ui and _ui.has_method("close_chat"):
						_ui.close_chat()
				else:
					if _ui and _ui.has_method("open_chat"):
						_ui.open_chat()
	
	if event is InputEventKey:
		if event.pressed and not event.echo:
			if event.keycode == KEY_ESCAPE:
				if _ui and _ui.has_method("is_settings_open") and _ui.is_settings_open():
					_ui.set_settings(false)
				elif _state and _state.session.get("chatOpen", false):
					if _ui and _ui.has_method("close_chat"):
						_ui.close_chat()
				elif Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
					Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	if event is InputEventKey:
		if event.pressed and not event.echo:
			if event.keycode == KEY_SPACE:
				if not _is_typing_in_text_input():
					if _player_controller and _player_controller.has_method("try_jump"):
						_player_controller.try_jump()

	if event is InputEventKey:
		if event.pressed and not event.echo:
			if event.keycode == KEY_V:
				if not _is_typing_in_text_input():
					if _player_controller and _player_controller.has_method("toggle_view_mode"):
						_player_controller.toggle_view_mode()

func _is_touchscreen() -> bool:
	return DisplayServer.is_touchscreen_available()

## 当前是否有文本输入框 (聊天/控制台的 LineEdit) 获得键盘焦点。
## 此时按键应视为"打字", 不驱动角色 (与 HTML 版 e.target.tagName === INPUT 守卫一致)。
func _is_typing_in_text_input() -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	var owner := vp.gui_get_focus_owner()
	if owner == null:
		return false
	return owner is LineEdit or owner is TextEdit

## 返回触点所在按钮的动作名 ("fire"/"jump"/"crouch"/"bed"); 不在任何按钮上则返回 ""。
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

func _handle_button_touch(idx: int, action: String, pressed: bool) -> void:
	match action:
		"fire":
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
			if pressed:
				if _player_controller and _player_controller.has_method("try_jump"):
					_player_controller.try_jump()
		"crouch":
			if pressed and _state:
				var crouch: Dictionary = _state.store.get("crouch", {"on": false})
				crouch["on"] = not bool(crouch.get("on", false))
				_state.store["crouch"] = crouch
		"bed":
			if pressed:
				if _player_controller and _player_controller.has_method("on_interact"):
					_player_controller.on_interact()
		"view":
			if pressed:
				if _player_controller and _player_controller.has_method("toggle_view_mode"):
					_player_controller.toggle_view_mode()

func _handle_touch_start(touches: Array) -> void:
	_last_touch_time = Time.get_ticks_msec()

	for t in touches:
		var idx: int = t.get("index")
		var pos: Vector2 = t.get("position")
		
		var action := _button_action_at(pos)
		if not action.is_empty():
			_handle_button_touch(idx, action, true)
			continue
		
		if _state:
			var screen_width: float = ProjectSettings.get_setting("display/window/size/viewport_width")
			var is_left_side := pos.x < screen_width * 0.5
			
			if is_left_side and _joy_touch_id == -1:
				_joy_touch_id = idx
				_state.session["joyTouchId"] = idx
				_state.store["joyOrigin"] = pos
				_state.store["stick"] = Vector2.ZERO
			
			elif not is_left_side and _look_touch_id == -1:
				_look_touch_id = idx
				_state.session["lookTouchId"] = idx
				_state.store["lookLast"] = pos

func _handle_touch_move(touches: Array) -> void:
	for t in touches:
		var idx: int = t.get("index")
		var pos: Vector2 = t.get("position")
		
		if _state:
			if idx == _state.session.get("joyTouchId", -1):
				if _joy_touch_id != -1:
					var origin: Vector2 = _state.store.get("joyOrigin", Vector2.ZERO)
					var dx: float = pos.x - origin.x
					var dy: float = pos.y - origin.y
					var R: float = 56.0  # 摇杆半径 (像素)
					var d: float = sqrt(dx * dx + dy * dy)
					var k: float = min(1.0, d / R)
					var ang: float = atan2(dy, dx)
					_state.store["stick"] = {"x": cos(ang) * k, "y": sin(ang) * k}
			
			elif idx == _state.session.get("lookTouchId", -1):
				if _look_touch_id != -1:
					var last: Vector2 = _state.store.get("lookLast", Vector2.ZERO)
					var delta := pos - last
					var sensitivity: float = Config.LOOK_TOUCH_SENS * float(_settings().get(Settings.KEY_TOUCH_SENS, 1.0))
					var pitch_dir := 1.0 if bool(_settings().get(Settings.KEY_INVERT_Y, false)) else -1.0
					_state.session["yaw"] -= delta.x * sensitivity
					_state.session["pitch"] += pitch_dir * delta.y * sensitivity
					_state.session["pitch"] = clamp(_state.session["pitch"], -PI/2 + 0.05, PI/2 - 0.05)
					_state.store["lookLast"] = pos

func _handle_touch_end(touches: Array) -> void:
	for t in touches:
		var idx: int = t.get("index")
		
		# 触点若是 FIRE 按钮触点, 清除 firing
		if _fire_touch_id != -1 and idx == _fire_touch_id:
			_handle_button_touch(idx, "fire", false)
		
		if _state:
			if idx == _state.session.get("joyTouchId", -1):
				_joy_touch_id = -1
				_state.session["joyTouchId"] = -1
				_state.store["stick"] = {"x": 0.0, "y": 0.0}
			elif idx == _state.session.get("lookTouchId", -1):
				_look_touch_id = -1
				_state.session["lookTouchId"] = -1
	
	if _state:
		_state.session["lastTouchTime"] = Time.get_ticks_msec()

func _input(event: InputEvent) -> void:
	# 鼠标事件先于 GUI 处理: 全屏 HUD/面板不会吞掉视角与射击输入。
	if event is InputEventMouseMotion:
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			_apply_mouse_look(event.relative)
		return

	if event is InputEventMouseButton:
		_handle_mouse_button(event)
		return

	if not _is_touchscreen():
		return
	
	if event is InputEventScreenTouch:
		if event.pressed:
			_handle_touch_start([{"index": event.get_index(), "position": event.get_position()}])
		else:
			_handle_touch_end([{"index": event.get_index(), "position": event.get_position()}])
	
	elif event is InputEventScreenDrag:
		_handle_touch_move([{"index": event.get_index(), "position": event.get_position()}])
