# settings.gd — 客户端本地设置: 默认值 / 持久化 (user://settings.cfg) / 钳制。
# 设置存放在 State.session["settings"] (Dictionary), 供 input_manager / player_controller 读取。
# 本脚本不依赖场景, 用 static 方法供各模块共享, 避免重复定义默认值与范围。

const Config = preload("res://scripts/map3d/config.gd")

const PATH := "user://settings.cfg"
const SECTION := "settings"

const KEY_MOUSE_SENS := "mouse_sens"       ## 鼠标灵敏度倍率 (相对 Config.MOUSE_SENS)
const KEY_TOUCH_SENS := "touch_sens"       ## 触屏灵敏度倍率 (相对 Config.LOOK_TOUCH_SENS)
const KEY_FOV := "fov"                     ## 基础 FOV (度)
const KEY_SPEED_FOV := "speed_fov"         ## 移动时 FOV 增益开关
const KEY_HEADBOB := "headbob"             ## 头部晃动开关
const KEY_INVERT_Y := "invert_y"           ## 上下视角反转
const KEY_VIEW_MODE := "view_mode"         ## 0=第一人称 1=第三人称
const KEY_SERVER_URL := "server_url"       ## 控制台上次使用的 WebSocket 地址

const SENS_MIN := 0.5
const SENS_MAX := 2.0
const FOV_MIN := 60.0
const FOV_MAX := 110.0

## 默认设置 (与 Config 中的基准值一致)。
static func defaults() -> Dictionary:
	return {
		KEY_MOUSE_SENS: 1.0,
		KEY_TOUCH_SENS: 1.0,
		KEY_FOV: 78.0,
		KEY_SPEED_FOV: true,
		KEY_HEADBOB: true,
		KEY_INVERT_Y: false,
		KEY_VIEW_MODE: 0,
		KEY_SERVER_URL: Config.WS_URL_DEFAULT,
	}

## 读取持久化设置并与默认值合并; 文件损坏/缺失时返回默认值 (不抛错)。
static func load_settings() -> Dictionary:
	var merged := defaults()
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return merged
	for key in merged.keys():
		if cfg.has_section_key(SECTION, key):
			merged[key] = _sanitize(key, cfg.get_value(SECTION, key, merged[key]))
	return merged

## 保存设置 (覆盖写整个 section)。
static func save_settings(settings: Dictionary) -> void:
	var cfg := ConfigFile.new()
	for key in defaults().keys():
		cfg.set_value(SECTION, key, _sanitize(key, settings.get(key, defaults()[key])))
	cfg.save(PATH)

## 对单个值做类型归一化与范围钳制, 防止手改 cfg / 旧版本字段导致越界。
static func _sanitize(key: String, value: Variant) -> Variant:
	match key:
		KEY_MOUSE_SENS, KEY_TOUCH_SENS:
			return clampf(float(value), SENS_MIN, SENS_MAX) if _is_number(value) else defaults()[key]
		KEY_FOV:
			return clampf(float(value), FOV_MIN, FOV_MAX) if _is_number(value) else defaults()[key]
		KEY_SPEED_FOV, KEY_HEADBOB, KEY_INVERT_Y:
			return bool(value)
		KEY_VIEW_MODE:
			return 1 if int(value) == 1 else 0
		KEY_SERVER_URL:
			return value if value is String and (value.begins_with("ws://") or value.begins_with("wss://")) else defaults()[key]
		_:
			return value

static func _is_number(value: Variant) -> bool:
	return value is int or value is float
