class_name HudTheme
extends RefCounted
# hud_theme.gd — HUD 全局调色板 (单一来源)。
# 面板脚本只引用 HudTheme 常量, 不再各自定义同名颜色。

const SIGNAL := Color(0.435, 0.914, 0.690)   # #6fe9b0
const AMBER := Color(1.0, 0.784, 0.341)      # #ffc857
const EMBER := Color(1.0, 0.365, 0.365)      # #ff5d5d
const STEEL := Color(0.561, 0.651, 0.784)   # #8fa6c8
const CHAT_TEXT := Color(0.776, 0.839, 0.941)  # #c6d6f0
const SYS := Color(0.318, 0.384, 0.490)         # #51627d
const PANEL_BG := Color(0.035, 0.055, 0.102, 0.98)
const PANEL_BORDER := Color(0.435, 0.914, 0.690, 0.45)
