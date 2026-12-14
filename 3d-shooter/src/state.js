// ============================================================
// state.js — 共享可变状态 (依赖链: config, libs → state → ...)
//
// 约定 (全局一致):
//   · 会变的基本类型/布尔/字符串 一律放进可变持有对象 `session`
//   · 会变长的容器 (Map / Array / 对象) 一律放进 `store`
//   · 连接对象单独放 `conn`
//   · DOM 引用集中在 `dom`, 只缓存一次
// 其它模块只 import 本文件, 不各自维护副本。
// ============================================================

import { THREE } from "./libs.js";
import { GROUND_Y_DEFAULT } from "./config.js";

/* ---------------- DOM 引用 (缓存一次) ---------------- */
export const dom = {
    log: document.getElementById("log"),
    telemUser: document.getElementById("telemUser"),
    telemMap: document.getElementById("telemMap"),
    telemSeq: document.getElementById("telemSeq"),
    telemRtt: document.getElementById("telemRtt"),
    telemOnline: document.getElementById("telemOnline"),
    connDot: document.getElementById("connDot"),
    connState: document.getElementById("connState"),
    console: document.getElementById("console"),
    consoleTab: document.getElementById("consoleTab"),
    hint: document.getElementById("hint"),
    crosshair: document.getElementById("crosshair"),
    joyBase: document.getElementById("joyBase"),
    joyKnob: document.getElementById("joyKnob"),
    btnFire: document.getElementById("btnFire"),
    btnJump: document.getElementById("btnJump"),
    btnCrouch: document.getElementById("btnCrouch"),
    btnBed: document.getElementById("btnBed"),
    driftCanvas: document.getElementById("driftCanvas"),
    driftVal: document.getElementById("driftVal"),
    toggleOthers: document.getElementById("toggleOthers"),
    othersWrap: document.getElementById("othersWrap"),
    chat: document.getElementById("chat"),
    chatLog: document.getElementById("chatLog"),
    chatInput: document.getElementById("chatInput"),
    chatSend: document.getElementById("chatSend"),
    blocker: document.getElementById("blocker"),
    bedprompt: document.getElementById("bedprompt"),
    minimap: document.getElementById("minimap"),
    hpfill: document.getElementById("hpfill"),
    hptext: document.getElementById("hptext"),
    dmgflash: document.getElementById("dmgflash"),
    online: document.getElementById("online"),
    kills: document.getElementById("kills"),
    deaths: document.getElementById("deaths"),
    killfeed: document.getElementById("killfeed"),
    wsUrl: document.getElementById("wsUrl"),
    userId: document.getElementById("userId"),
    password: document.getElementById("password"),
    clientVersion: document.getElementById("clientVersion"),
    btnConnect: document.getElementById("btnConnect"),
    btnLogin: document.getElementById("btnLogin"),
    btnEnter: document.getElementById("btnEnter"),
    btnCreateUser: document.getElementById("btnCreateUser"),
    cpSelfId: document.getElementById("cpSelfId"),
    cpSelfLocal: document.getElementById("cpSelfLocal"),
    cpSelfServer: document.getElementById("cpSelfServer"),
    cpOthers: document.getElementById("cpOthers"),
};

/* ---------------- 连接 ---------------- */
export const conn = { ws: null };

/* ---------------- 可变标量 (会话/战斗/视角/界面) ---------------- */
export const session = {
    // 身份
    selfId: null,
    lastSeq: 0,
    // 战斗
    myHp: 200,
    myMaxHp: 200,
    kills: 0,
    deaths: 0,
    lastShootTime: 0,
    firing: false,
    // 地图
    GROUND_Y: GROUND_Y_DEFAULT,
    mapName: "",
    // 床
    selfSleeping: false,
    selfSleepBedId: null,
    // 视角 / 移动
    yaw: 0,
    pitch: 0,
    onGround: true,
    // 触控
    joyTouchId: null,
    lookTouchId: null,
    lastTouchTime: 0,
    // 界面
    chatOpen: false,
    othersOpen: false,
    // 漂移仪表
    lastDrift: 0,
    driftGood: true,
    cpAccum: 0,
    // 坐标校准
    offsetReady: false,
};

/* ---------------- 可变容器 ---------------- */
export const store = {
    // 实体
    players: new Map(),        // userId -> {group, mesh, label, prevPos, targetPos, hp, maxHp}
    bullets: new Map(),        // bulletId -> {mesh, trail, points, born}
    beds: new Map(),           // bedId -> {id, x, z, w, d, rotY, color, sleeper, group, surfaceY}
    // 地图几何
    obstacles: [],              // 参与碰撞的 AABB 盒
    obstacleMeshes: [],         // 参与射线检测的网格 (射击/遮挡)
    mapMeshes: [],              // 地图网格 (重建地图时清理)
    // 坐标校准
    coordOffset: { x: 0, z: 0 },
    // 输入
    key: {},
    stick: { x: 0, y: 0 },
    crouch: { on: false },
    joyOrigin: { x: 0, y: 0 },
    lookLast: null,
    // 位置
    localPos: new THREE.Vector3(),
    serverPos: new THREE.Vector3(),
    velY: { v: 0 },
    // 特效
    driftBuf: [],
    dmgNums: [],
};

/* ---------------- 坐标校准 ----------------
   服务器以地图中心 (500000,500000) 为绝对坐标基准; 客户端收到后平移到本地原点,
   使人物出生点落在建筑地图中心 (0,0)。仅在检测到绝对坐标时启用, 兼容本地坐标服务器。 */
export function loc(v) {
    return { x: session.offsetReady ? v.x - store.coordOffset.x : v.x, y: v.y, z: session.offsetReady ? v.z - store.coordOffset.z : v.z };
}