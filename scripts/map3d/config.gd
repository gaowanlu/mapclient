# config.gd — 常量配置

# ---- 战斗 / 移动 ----
const SHOOT_DIST := 200           ## 射程 (世界单位)
const SHOOT_COOLDOWN := 140     ## 射击冷却 (ms)
const MOVE_SPEED := 7           ## 移动速度 (单位/秒)
const GRAVITY := 28
const JUMP_SPEED := 10
const INPUT_SEND_SPEED := 2    ## 输入发送方向量化步长
const TELEPORT_SNAP_DIST_SQ := 25 ## 位置突变检测阈值 (平方, 世界单位): 5 世界单位
const EYE_HEIGHT := 2.0       ## 视点高度
const PLAYER_RADIUS := 0.6    ## 玩家碰撞半径

# ---- 移动手感 (商业级平滑) ----
const MOVE_GROUND_ACCEL := 14.0  ## 地面加速度 (1/秒): 速度向目标值指数收敛的速率
const MOVE_AIR_ACCEL := 5.0     ## 空中加速度 (1/秒): 空中控制更弱, 保留地面积累的动量
const MOVE_GROUND_FRICTION := 12.0 ## 地面摩擦 (1/秒): 松键后速度衰减的速率
const MOVE_AIR_FRICTION := 1.5    ## 空中摩擦 (1/秒): 空中几乎无摩擦, 保留动量
const CAM_POS_SMOOTH := 22.0   ## 相机位置平滑 (1/秒): 越大越紧跟, 越小越拖尾
const CAM_ROT_SMOOTH := 30.0   ## 相机角度平滑 (1/秒)
const HEADBOB_FREQ := 9.0     ## 头部晃动频率 (Hz, 随移动速度缩放)
const HEADBOB_AMP := 0.045    ## 头部晃动幅度 (世界单位)
const STRAFE_TILT := 0.030    ##  strafe 倾斜角 (弧度, 随横移速度缩放)
const LAND_IMPACT := 0.12     ## 落地镜头下沉 (世界单位)
const LAND_IMPACT_DECAY := 10.0 ## 落地冲击恢复 (1/秒)
const SPEED_FOV := 6.0         ## 速度 FOV 加成 (度, 满速时)

# ---- 网络移动平滑 ----
const CORRECTION_BLEND := 12.0  ## 服务器校正混合 (1/秒): 误差 < 阈值时平滑逼近的速率
const REMOTE_INTERP_DELAY := 0.100 ## 远端玩家固定插值延迟 (秒): 渲染"过去"的快照

# ---- 地图 ----
const MAP_DATA_SCALE := 1000   ## 服务器坐标缩放: 本地单位×1000
const MAP_EXTENT := 60       ## 小地图半宽 (世界单位)
const GROUND_Y_DEFAULT := 0   ## 地面高度默认值 (服务器未下发时使用)

# ---- 视角 / 触控 ----
const LOOK_TOUCH_SENS := 0.0045
const MOUSE_SENS := 0.0022

# ---- 视角模式 (第一/第三人称) ----
const VIEW_MODE_FIRST := 0    ## 第一人称
const VIEW_MODE_THIRD := 1   ## 第三人称 (轨道跟随)

# ---- 第三人称相机参数 ----
const TPP_DIST := 4.2          ## 轨道半径 (世界单位): 相机绕玩家的水平距离
const TPP_HEIGHT := 1.2        ## 轨道中心高于玩家位置的高度 (看向胸口)
const TPP_PITCH_MAX := 1.2    ## 第三人称轨道俯仰上限 (弧度): 限制相机轨道角度, 防止过陡
const TPP_MODE_SMOOTH := 8.0  ## 视角模式切换过渡 (1/秒): 第一/第三人称互切

# ---- 聊天 ----
const CHAT_MAX_LEN := 120
const CHAT_LINE_MAX := 60

# ---- 网络 ----
const RTT_INTERVAL := 2500    ## RTT 探测间隔 (ms)
const INPUT_SEND_INTERVAL := 80 ## 输入发送间隔 (ms)

# ---- 调试 ----
const DEBUG_LOG := false        ## 调试日志开关 (true=输出详细日志, false=静默运行)

# ---- 协议 ----
const ERR_CLIENT_VERSION_MISMATCH := 1006
const DEFAULT_MAP_ID := 4
