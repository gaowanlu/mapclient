# config.gd — 常量配置

# ---- 战斗 / 移动 (与服务器 Map3DPhysicsLogic 保持确定性一致) ----
const SHOOT_DIST := 200           ## 射程 (世界单位)
const SHOOT_COOLDOWN := 140     ## 射击冷却 (ms)
const MOVE_SPEED := 7           ## 移动速度 (单位/秒, 服务器 maxSpeed=7)
const GRAVITY := 28
const JUMP_SPEED := 17          ## 起跳初速度 (与服务器一致: 可跳上 4.5 高的建筑屋顶)
const PLAYER_RADIUS := 0.8      ## 玩家碰撞半径 (与服务器 bodyRadius=0.8 一致, 保证预测确定性)
const BODY_HEIGHT := 2.0        ## 玩家碰撞体高度 (脚底到头顶, 与服务器 bodyHeight=2.0 / EYE_HEIGHT 一致)
const MAX_STEP_HEIGHT := 0.4    ## 自动上下台阶最大高度 (与服务器一致: 楼梯踏步 <= 0.4 可直接走上去)
const COLLIDE_EPS := 0.0001     ## 碰撞几何容差 (与服务器一致)
const TELEPORT_SNAP_DIST_SQ := 25 ## 位置突变检测阈值 (平方, 世界单位): 5 世界单位
const EYE_HEIGHT := 2.0         ## 视点高度

# ---- 固定步确定性预测 (与服务器 20Hz 固定 tick 对齐) ----
const TICK_MS := 50                      ## 服务器固定步长 (ms)
const TICK_DT := 0.05                    ## 固定步长 (秒)
const MAX_PREDICTION_STEPS := 4          ## 单帧最多追帧预测步数 (同服务器 MAX_INPUT_CREDIT)
const INPUT_MOVE_SCALE := 1000           ## 输入移动向量量化: 方向×1000 (模长≤1000)
const ANGLE_DATA_SCALE := 1000           ## 朝向角量化: 弧度×1000 (输入与状态同步共用, 与服务器一致)
const MAX_INPUT_HISTORY := 256           ## 未确认输入历史上限
const RECONCILE_SMOOTH_RATE := 12.0      ## 回滚校正视觉偏移指数衰减速率 (1/秒)

# ---- 相机 / 视觉手感 ----
const CAM_POS_SMOOTH := 22.0   ## 相机位置平滑 (1/秒): 越大越紧跟, 越小越拖尾
const CAM_ROT_SMOOTH := 30.0   ## 相机角度平滑 (1/秒)
const HEADBOB_FREQ := 9.0     ## 头部晃动频率 (Hz, 随移动速度缩放)
const HEADBOB_AMP := 0.045    ## 头部晃动幅度 (世界单位)
const STRAFE_TILT := 0.030    ##  strafe 倾斜角 (弧度, 随横移速度缩放)
const LAND_IMPACT := 0.12     ## 落地镜头下沉 (世界单位)
const LAND_IMPACT_DECAY := 10.0 ## 落地冲击恢复 (1/秒)
const SPEED_FOV := 6.0         ## 速度 FOV 加成 (度, 满速时)

# ---- 网络同步 (远端玩家服务器时间轴快照插值) ----
const INTERP_DELAY_MS := 120     ## 远端玩家快照插值缓冲延迟 (ms): 渲染"过去"的服务器时间
const INTERP_EXTRAP_MAX_MS := 120 ## 快照不足时最大外推时长 (ms)
const INTERP_MAX_SNAPSHOTS := 30 ## 远端玩家快照缓冲上限
const REMOTE_SNAP_DIST_SQ := 9.0 ## 远端快照跳变阈值 (平方, 世界单位): 3 世界单位 (重生/传送)
const DRIFT_GOOD_THRESHOLD := 1.0 ## 漂移仪表良好阈值 (预测误差, 世界单位)

# ---- 地图 ----
const MAP_DATA_SCALE := 1000   ## 服务器坐标缩放: 本地单位×1000
const MAP_EXTENT := 60       ## 小地图回退半宽 (世界单位, 服务器尚未下发地图内容时使用)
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
const WS_URL_PROD := "wss://mfavant.duckdns.org:20026" ## 线上服务器 WebSocket 地址
const WS_URL_LOCAL := "ws://127.0.0.1:20026"            ## 本地调试服务器 WebSocket 地址
const WS_URL_DEFAULT := WS_URL_PROD                      ## 控制台首次打开时的默认地址
const RTT_INTERVAL := 1500    ## RTT 探测间隔 (ms, 与 HTML 客户端对齐)

# ---- 调试 ----
const DEBUG_LOG := false        ## 调试日志开关 (true=输出详细日志, false=静默运行)

# ---- 协议 ----
const ERR_CLIENT_VERSION_MISMATCH := 1006
const DEFAULT_MAP_ID := 4
const CLIENT_VERSION := "1.0.0" ## 客户端发行定版版本: 登录时直接使用, 控制台仅只读显示,
## 不提供任何手动修改入口。发新版本时只改此处 (并同步 project.godot 的 config/version)。
