class_name HudTheme
extends RefCounted
# hud_theme.gd — HUD 调色板 (单一来源)。
# 克制的中性灰: 暖骨白文字、灰色次级信息, 状态色只在必要时出现。
# 面板脚本只引用 HudTheme 常量, 不再各自定义同名颜色。

const TEXT := Color(0.91, 0.902, 0.874)          # #e8e6df 暖骨白, 主文字
const DIM := Color(0.604, 0.604, 0.58)           # #9a9a94 次级标签
const FAINT := Color(0.42, 0.42, 0.40)           # #6b6b66 空状态/弱提示
const CHAT_TEXT := Color(0.81, 0.80, 0.77)       # #cfccc4 聊天正文
const GOOD := Color(0.56, 0.66, 0.56)            # #8fa98f 低饱和鼠尾草绿, 仅"正常"
const WARN := Color(0.788, 0.639, 0.294)         # #c9a24b 仅警告/数值强调
const BAD := Color(0.77, 0.388, 0.353)           # #c4635a 仅错误/受伤/低血
const PANEL_BG := Color(0.07, 0.07, 0.075, 0.97)
const PANEL_BORDER := Color(0.55, 0.55, 0.52, 0.35)
const FIELD_BG := Color(0.10, 0.10, 0.11, 0.9)
const FIELD_BORDER := Color(0.45, 0.45, 0.43, 0.6)
const BUTTON_BG := Color(0.13, 0.13, 0.14, 0.95)
const BUTTON_HOVER := Color(0.19, 0.19, 0.20, 0.95)

# 旧名别名, 仅供未迁移的调用方过渡, 新代码用 TEXT/DIM/GOOD/WARN/BAD。
const SIGNAL := GOOD
const AMBER := WARN
const EMBER := BAD
const STEEL := DIM
const SYS := FAINT
