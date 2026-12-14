// ============================================================
// net.js — WebSocket 传输层 (叶子模块, 只依赖 config/libs/state/proto)
// 暴露: connect() / send() / onMessage(cmd, handler) 及状态/失败回调注册
// 不 import world/player/ui — 上层(main.js)通过回调转接
// ============================================================

import { conn } from "./state.js";
import { encode, decode } from "./proto.js";

/* ---- 回调注册表 (main.js 在启动时挂接 ui/world 等) ---- */
const msgHandlers = new Map();   // cmd -> handler
const openCbs = [];
const closeCbs = [];
const errorCbs = [];
const failCbs = [];              // 解包/分发异常 (与原版 onmessage 的 try/catch 一致)
const sentCbs = [];              // 发送成功后回调 (用于刷新 SEQ 遥测)

export function onMessage(cmd, handler) { msgHandlers.set(cmd, handler); }
export function onOpen(h) { openCbs.push(h); }
export function onClose(h) { closeCbs.push(h); }
export function onError(h) { errorCbs.push(h); }
export function onDecodeFail(h) { failCbs.push(h); }
export function onSent(h) { sentCbs.push(h); }

export function isConnected() {
    return !!conn.ws && conn.ws.readyState === 1;
}

/* ---- 连接 (与原版 btnConnect 逻辑一致: binaryType=arraybuffer) ---- */
export function connect(url) {
    const ws = new WebSocket(url);
    ws.binaryType = "arraybuffer";
    conn.ws = ws;

    ws.onopen = () => { for (const h of openCbs) h(); };
    ws.onclose = (e) => { for (const h of closeCbs) h(e); };
    ws.onerror = (e) => { for (const h of errorCbs) h(e); };

    ws.onmessage = ev => {
        try {
            const msg = decode(new Uint8Array(ev.data));
            const handler = msgHandlers.get(msg.cmd);
            if (handler) handler(msg);
        } catch (e) {
            for (const h of failCbs) h(e);
        }
    };
    return ws;
}

/* ---- 发送 (与原版 sendInner 一致: 未连接/未 OPEN 直接返回) ---- */
export function send(type, obj, cmd) {
    if (!isConnected()) return;
    const pkg = encode(cmd, type, obj);
    conn.ws.send(pkg);
    for (const h of sentCbs) h();
}