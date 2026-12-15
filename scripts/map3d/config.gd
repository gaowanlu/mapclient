# ============================================================
# config.gd — 常量配置 (依赖链最底层, 不依赖任何其它模块)
# 所有可调参数集中在此, 便于按需修改。
# 镜像 3d-shooter/src/config.js — 全部常量逐一对齐。
#
# 用法 (无 extends 的常量模块, 只 preload 不实例化):
#   const Config = preload("res://scripts/map3d/config.gd")
#   Config.MOVE_SPEED
# ============================================================

# ---- 战斗 / 移动 ----
const SHOOT_DIST := 200           ## 射程 (单位)
const SHOOT_COOLDOWN := 140     ## 射击冷却 (ms)
const MOVE_SPEED := 7           ## 移动速度 (单位/秒)
const GRAVITY := 28            ## 重力加速度
const JUMP_SPEED := 10        ## 跳跃初速度
const INPUT_SEND_SPEED := 2    ## 输入发送方向量化步长
const TELEPORT_SNAP_DIST_SQ := 25 ## 位置突变检测阈值 (平方, 世界单位): 5 世界单位
const EYE_HEIGHT := 2.0       ## 视点高度
const PLAYER_RADIUS := 0.6    ## 玩家碰撞半径

# ---- 地图 ----
const MAP_DATA_SCALE := 1000   ## 服务器坐标缩放: 本地单位×1000
const MAP_EXTENT := 60       ## 小地图半宽 (世界单位)
const GROUND_Y_DEFAULT := 500000 ## 地面高度默认值 (服务器未下发时使用)

# ---- 视角 / 触控 ----
const LOOK_TOUCH_SENS := 0.0045 ## 触屏瞄准灵敏度
const MOUSE_SENS := 0.0022     ## 鼠标灵敏度

# ---- 聊天 ----
const CHAT_MAX_LEN := 120
const CHAT_LINE_MAX := 60

# ---- 网络 ----
const RTT_INTERVAL := 2500    ## RTT 探测间隔 (ms)
const INPUT_SEND_INTERVAL := 80 ## 输入发送间隔 (ms)

# ---- 调试 ----
const DEBUG_LOG := false       ## 调试日志开关 (true=输出详细日志, false=静默运行)

# ---- 协议 ----
const ERR_CLIENT_VERSION_MISMATCH := 1006
const DEFAULT_MAP_ID := 4