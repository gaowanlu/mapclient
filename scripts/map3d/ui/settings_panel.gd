class_name SettingsPanel
extends Control
# settings_panel.gd — 设置视图: 代码生成表单, 只做渲染与信号。
# 持久化、与 state 写入、视角模式应用由 HudRoot (协调层) 负责。

signal close_requested
signal settings_changed(settings: Dictionary)
signal reset_requested

const Settings = preload("res://scripts/map3d/settings.gd")

var _body: VBoxContainer
var _built := false
var _settings := {}
var _sliders: Dictionary = {}        ## key -> HSlider
var _slider_labels: Dictionary = {}  ## key -> Label
var _checks: Dictionary = {}         ## key -> CheckButton
var _view_option: OptionButton

func _ready() -> void:
	var vbox := get_node_or_null("Center/Panel/Margin/VBox")
	_body = get_node_or_null("Center/Panel/Margin/VBox/Scroll/SettingsBody")
	if vbox:
		var back := vbox.get_node_or_null("Head/BtnBack")
		if back:
			back.pressed.connect(func() -> void: close_requested.emit())
		var reset := vbox.get_node_or_null("Footer/BtnReset")
		if reset:
			reset.pressed.connect(func() -> void: reset_requested.emit())
		var done := vbox.get_node_or_null("Footer/BtnDone")
		if done:
			done.pressed.connect(func() -> void: close_requested.emit())
	var panel := get_node_or_null("Center/Panel")
	if panel:
		var style := StyleBoxFlat.new()
		style.bg_color = HudTheme.PANEL_BG
		style.border_color = HudTheme.PANEL_BORDER
		style.set_border_width_all(1)
		style.set_corner_radius_all(8)
		panel.add_theme_stylebox_override("panel", style)
	_build()

## 由 HudRoot 推送当前生效设置 (含 player_controller 实际视角模式)。
func show_settings(settings: Dictionary) -> void:
	_settings = settings.duplicate()
	_build()
	_refresh()

func _build() -> void:
	if _built or not _body:
		return
	_built = true
	var view := _make_section("视角")
	_body.add_child(view)
	_make_view_row(view)
	_make_slider_row(view, "视野 (FOV)", Settings.KEY_FOV, Settings.FOV_MIN, Settings.FOV_MAX, 1.0, "%.0f°")
	_make_check_row(view, "移动时 FOV 增益", "奔跑时视野略微放大", Settings.KEY_SPEED_FOV)
	_make_check_row(view, "头部晃动", "移动时镜头轻微上下晃动", Settings.KEY_HEADBOB)
	_make_check_row(view, "上下视角反转", "鼠标上移看向下 (Y 轴翻转)", Settings.KEY_INVERT_Y)

	var sens := _make_section("灵敏度")
	_body.add_child(sens)
	_make_slider_row(sens, "鼠标灵敏度", Settings.KEY_MOUSE_SENS, Settings.SENS_MIN, Settings.SENS_MAX, 0.05, "%.2f×")
	_make_slider_row(sens, "触屏灵敏度", Settings.KEY_TOUCH_SENS, Settings.SENS_MIN, Settings.SENS_MAX, 0.05, "%.2f×")

	var help := _make_section("操作帮助")
	_body.add_child(help)
	var help_text := RichTextLabel.new()
	help_text.bbcode_enabled = true
	help_text.fit_content = true
	help_text.scroll_active = false
	help_text.add_theme_font_size_override("normal_font_size", 11)
	help_text.add_theme_color_override("default_color", HudTheme.CHAT_TEXT)
	help_text.text = "[b]移动[/b]  WASD / 方向键\n[b]跳跃[/b]  空格\n[b]瞄准[/b]  鼠标\n[b]射击[/b]  鼠标左键\n[b]视角[/b]  V 切换第一 / 第三人称\n[b]聊天[/b]  T\n[b]上床 / 起床[/b]  E\n[b]返回游戏[/b]  ESC (设置页) 或点击空白处重新锁定鼠标"
	help.add_child(help_text)

func _make_section(title: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	var lbl := Label.new()
	lbl.text = title
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.add_theme_color_override("font_color", HudTheme.SIGNAL)
	box.add_child(lbl)
	box.add_child(HSeparator.new())
	return box

func _make_slider_row(parent: Control, title: String, key: String, min_v: float, max_v: float, step: float, fmt: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var lbl := Label.new()
	lbl.text = title
	lbl.custom_minimum_size = Vector2(120, 0)
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", HudTheme.CHAT_TEXT)
	row.add_child(lbl)
	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value_changed.connect(func(v: float) -> void:
		_settings[key] = v
		_update_slider_label(key, v, fmt)
		settings_changed.emit(_settings.duplicate()))
	row.add_child(slider)
	var val := Label.new()
	val.custom_minimum_size = Vector2(52, 0)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val.add_theme_font_size_override("font_size", 11)
	val.add_theme_color_override("font_color", HudTheme.AMBER)
	row.add_child(val)
	parent.add_child(row)
	_sliders[key] = slider
	_slider_labels[key] = val

func _make_check_row(parent: Control, title: String, desc: String, key: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var check := CheckButton.new()
	check.text = title
	check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	check.add_theme_font_size_override("font_size", 11)
	check.add_theme_color_override("font_color", HudTheme.CHAT_TEXT)
	check.toggled.connect(func(on: bool) -> void:
		_settings[key] = on
		settings_changed.emit(_settings.duplicate()))
	row.add_child(check)
	var d := Label.new()
	d.text = desc
	d.add_theme_font_size_override("font_size", 10)
	d.add_theme_color_override("font_color", HudTheme.STEEL)
	row.add_child(d)
	parent.add_child(row)
	_checks[key] = check

func _make_view_row(parent: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var lbl := Label.new()
	lbl.text = "视角模式"
	lbl.custom_minimum_size = Vector2(120, 0)
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", HudTheme.CHAT_TEXT)
	row.add_child(lbl)
	var option := OptionButton.new()
	option.add_item("第一人称")
	option.add_item("第三人称")
	option.item_selected.connect(func(idx: int) -> void:
		_settings[Settings.KEY_VIEW_MODE] = idx
		settings_changed.emit(_settings.duplicate()))
	row.add_child(option)
	parent.add_child(row)
	_view_option = option

func _update_slider_label(key: String, value: float, fmt: String) -> void:
	var lbl: Label = _slider_labels.get(key)
	if lbl:
		lbl.text = fmt % value

func _refresh() -> void:
	for key in _sliders.keys():
		var slider: HSlider = _sliders[key]
		slider.set_value_no_signal(float(_settings.get(key, 0.0)))
		var fmt := "%.0f°" if key == Settings.KEY_FOV else "%.2f×"
		_update_slider_label(key, slider.value, fmt)
	for key in _checks.keys():
		var check: CheckButton = _checks[key]
		check.set_pressed_no_signal(bool(_settings.get(key, false)))
	if _view_option:
		_view_option.select(int(_settings.get(Settings.KEY_VIEW_MODE, 0)))
