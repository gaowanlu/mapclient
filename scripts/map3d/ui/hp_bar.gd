class_name HpBar
extends Control
# hp_bar.gd — 血条 + 击杀/死亡/在线统计视图。HudRoot 推送快照。

var _hp_fill: ColorRect
var _hp_text: Label
var _stat_kills: Label
var _stat_deaths: Label
var _stat_online: Label

func _ready() -> void:
	_hp_fill = get_node_or_null("VBox/Bar/Fill")
	_hp_text = get_node_or_null("VBox/Text")
	_stat_kills = get_node_or_null("VBox/StatKills/ValKills")
	_stat_deaths = get_node_or_null("VBox/StatDeaths/ValDeaths")
	_stat_online = get_node_or_null("VBox/StatOnline/ValOnline")

func render(hp: int, max_hp: int, kills: int, deaths: int, online: int) -> void:
	if _hp_fill and _hp_fill.get_parent():
		var ratio := clampf(float(hp) / float(maxi(1, max_hp)), 0.0, 1.0)
		_hp_fill.size.x = _hp_fill.get_parent().size.x * ratio
		_hp_fill.color = HudTheme.BAD if ratio < 0.3 else (HudTheme.WARN if ratio < 0.6 else HudTheme.GOOD)
	if _hp_text:
		_hp_text.text = "HP %d / %d" % [hp, max_hp]
	if _stat_kills:
		_stat_kills.text = str(kills)
	if _stat_deaths:
		_stat_deaths.text = str(deaths)
	if _stat_online:
		_stat_online.text = str(online)
