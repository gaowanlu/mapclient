// ============================================================
// config.js — 常量配置 (依赖链最底层, 不依赖任何其它模块)
// 所有可调参数集中在此, 便于按需修改; DOM 默认值写在 index.html 的 value 属性里。
// ============================================================

// ---- 战斗 / 移动 ----
export const SHOOT_DIST = 200;          // 射程 (单位)
export const SHOOT_COOLDOWN = 140;     // 射击冷却 (ms)
export const MOVE_SPEED = 7;           // 移动速度 (单位/秒)
export const GRAVITY = 28;            // 重力加速度
export const JUMP_SPEED = 10;        // 跳跃初速度
export const INPUT_SEND_SPEED = 2;    // 输入发送方向量化步长
export const TELEPORT_SNAP_DIST_SQ = 25; // 位置突变检测阈值 (平方, 世界单位): 5 世界单位
export const EYE_HEIGHT = 2.0;       // 视点高度
export const PLAYER_RADIUS = 0.6;    // 玩家碰撞半径

// ---- 地图 ----
export const MAP_DATA_SCALE = 1000;   // 服务器坐标缩放: 本地单位×1000
export const MAP_EXTENT = 60;       // 小地图半宽 (世界单位)
export const GROUND_Y_DEFAULT = 500000; // 地面高度默认值 (服务器未下发时使用)

// ---- 视角 / 触控 ----
export const LOOK_TOUCH_SENS = 0.0045; // 触屏瞄准灵敏度
export const MOUSE_SENS = 0.0022;     // 鼠标灵敏度

// ---- 聊天 ----
export const CHAT_MAX_LEN = 120;
export const CHAT_LINE_MAX = 60;

// ---- 网络 ----
export const RTT_INTERVAL = 2500;    // RTT 探测间隔 (ms)
export const INPUT_SEND_INTERVAL = 80; // 输入发送间隔 (ms)

// ---- 协议 ----
export const ERR_CLIENT_VERSION_MISMATCH = 1006;
export const DEFAULT_MAP_ID = 4;