// ============================================================
// ui.js — 全部 DOM UI: 日志/遥测条/控制台/漂移仪表/生命条/
//        准星/击杀播报/聊天/小地图/坐标校准面板/床交互提示/
//        拖动条/端点清单/其他玩家提示/死亡倒计时/HP上限提示
// 依赖链: config, libs → state → proto → net → ui
// ============================================================

import { dom, store, session } from "./state.js";
import { isTouch } from "./libs.js";
import { CHAT_MAX_LEN, CHAT_LINE_MAX, MAP_EXTENT } from "./config.js";
import { send, isConnected } from "./net.js";
import { Cmd, T_Chat } from "./proto.js";
import { nearestFreeBed } from "./player.js";

/* ---------------- 日志 ---------------- */
export function log(...a) {
    const msg = new Date().toLocaleTimeString() + " " + a.join(" ");
    dom.log.textContent = msg + "\n" + dom.log.textContent;
    if (dom.log.textContent.length > 3000) dom.log.textContent = "";
}

/* ---------------- 击杀播报 ---------------- */
export function killfeed(text) {
    const el = dom.killfeed;
    const d = document.createElement("div");
    d.textContent = text; el.appendChild(d);
    setTimeout(() => d.remove(), 4000);
}

/* ---------------- 连接状态指示 ---------------- */
export function setConn(state) {
    dom.connDot.className = "dot " + state;
    const txt = { offline: "离线", connecting: "连接中", online: "已连接", error: "错误" }[state] || state;
    dom.connState.textContent = txt;
    dom.connState.style.color = state === "online" ? "var(--signal)" : state === "error" ? "var(--ember)" : "var(--steel)";
}

/* ---------------- 控制台展开/收起 ---------------- */
export function setConsole(open) {
    dom.console.classList.toggle("collapsed", !open);
    dom.consoleTab.innerHTML = open ? "控制台 ▸" : "◂ 控制台";
    dom.consoleTab.setAttribute("aria-expanded", String(open));
}
dom.consoleTab.addEventListener("click", () => {
    setConsole(dom.console.classList.contains("collapsed"));
});

/* ---------------- 移动端触控提示 (仅触屏设备; PC 走鼠标/键盘路径) ------- */
if (isTouch) {
    dom.hint.textContent = "左摇杆 移动 · 右侧拖拽 瞄准 · FIRE 射击 · JUMP 跳跃";
    const bp = document.querySelector("#blocker p");
    if (bp) bp.textContent = "左半屏摇杆 移动 / 右侧拖拽 瞄准 / 开火 射击";
}

/* ---------------- 其他玩家面板 toggle ---------------- */
dom.toggleOthers.addEventListener("click", () => {
    session.othersOpen = !session.othersOpen;
    dom.othersWrap.classList.toggle("open", session.othersOpen);
});

/* ---------------- 漂移仪表 ---------------- */
function drawDrift() {
    const cw = dom.driftCanvas.width, ch = dom.driftCanvas.height;
    const ctx = dom.driftCanvas.getContext("2d");
    ctx.clearRect(0, 0, cw, ch);
    // 基线
    ctx.strokeStyle = "rgba(143,166,200,.18)";
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(0, ch - 4);
    ctx.lineTo(cw, ch - 4);
    ctx.stroke();
    if (!session.selfId || store.driftBuf.length === 0) {
        dom.driftVal.textContent = "—";
        dom.driftVal.className = "val";
        return;
    }
    const max = 20;
    const color = session.driftGood ? "#6fe9b0" : "#ffc857";
    const n = store.driftBuf.length;
    ctx.strokeStyle = color;
    ctx.lineWidth = 2;
    ctx.beginPath();
    for (let i = 0; i < n; i++) {
        const x = 2 + (i / 39) * (cw - 4);
        const y = ch - 4 - Math.min(store.driftBuf[i], max) / max * (ch - 10);
        i === 0 ? ctx.moveTo(x, y) : ctx.lineTo(x, y);
    }
    ctx.stroke();
    // 当前采样点
    const cx = 2 + ((n - 1) / 39) * (cw - 4);
    const cy = ch - 4 - Math.min(store.driftBuf[n - 1], max) / max * (ch - 10);
    ctx.beginPath();
    ctx.arc(cx, cy, 3, 0, Math.PI * 2);
    ctx.fillStyle = color;
    ctx.fill();
    dom.driftVal.textContent = session.lastDrift.toFixed(1);
    dom.driftVal.className = "val " + (session.driftGood ? "good" : "warn");
}

/* ---------------- 聊天 ---------------- */
export function addChatLine(senderId, text) {
    const line = document.createElement("div");
    line.className = "chat-line " + (senderId === session.selfId ? "self" : "other");
    const cid = document.createElement("span");
    cid.className = "cid";
    cid.textContent = senderId;
    line.appendChild(cid);
    line.appendChild(document.createTextNode(text));
    dom.chatLog.appendChild(line);
    while (dom.chatLog.children.length > CHAT_LINE_MAX) dom.chatLog.firstChild.remove();
    dom.chatLog.scrollTop = dom.chatLog.scrollHeight;
}

export function openChat() {
    if (session.chatOpen || !session.selfId) return;
    session.chatOpen = true;
    if (document.pointerLockElement) document.exitPointerLock();
    setTimeout(() => dom.chatInput.focus(), 60);
}

export function closeChat() {
    if (!session.chatOpen) return;
    session.chatOpen = false;
    dom.chatInput.value = "";
    dom.chatInput.blur();
    // 恢复第一人称锁定提示 (与 ESC 释放锁后的行为一致)
    if (isConnected()) dom.blocker.classList.remove("hidden");
    dom.hint.classList.remove("hide");
}

export function sendChat() {
    const text = dom.chatInput.value.trim();
    if (!text) return;
    send(T_Chat, { msg: text.slice(0, CHAT_MAX_LEN) }, Cmd.PROTO_CMD_CS_REQ_MAP3D_CHAT);
    dom.chatInput.value = "";
    dom.chatInput.focus();
}

dom.chatInput.addEventListener("keydown", e => {
    e.stopPropagation(); // 打字时不触发游戏按键
    if (e.key === "Enter") { e.preventDefault(); sendChat(); }
    else if (e.key === "Escape") { e.preventDefault(); closeChat(); }
});
dom.chatInput.addEventListener("blur", () => { if (session.chatOpen) closeChat(); });
// 阻止点"发送"时输入框失焦(失焦会关闭聊天并清空输入), 保证click能取到内容
dom.chatSend.addEventListener("pointerdown", e => e.preventDefault());
dom.chatSend.addEventListener("click", sendChat);

/* ---------------- 生命条 ---------------- */
export function updateHpUI() {
    const pct = Math.max(0, session.myHp / session.myMaxHp);
    dom.hpfill.style.width = (pct * 100) + "%";
    dom.hptext.textContent = `HP ${session.myHp} / ${session.myMaxHp}`;
}

export function flashDamage() {
    const f = dom.dmgflash;
    f.style.transition = "none"; f.style.opacity = "0.8";
    requestAnimationFrame(() => { f.style.transition = "opacity .5s"; f.style.opacity = "0"; });
}

/* ---------------- 床交互提示 ---------------- */
export function updateSleepUI(sleeping) {
    if (sleeping) {
        dom.bedprompt.innerHTML = "睡觉中 · 按 <b>E</b> 起床";
        dom.bedprompt.classList.remove("hidden");
        dom.hint.classList.add("hide");
    } else {
        dom.bedprompt.classList.add("hidden");
        dom.hint.classList.remove("hide");
    }
}

// 每帧: 靠近空床时显示"按E上床"提示 (睡觉中不显示)
export function updateBedPrompt() {
    if (session.selfSleeping || !session.selfId) { dom.bedprompt.classList.add("hidden"); return; }
    const bedId = nearestFreeBed();
    if (bedId) {
        dom.bedprompt.innerHTML = "按 <b>E</b> 上床睡觉";
        dom.bedprompt.classList.remove("hidden");
    } else {
        dom.bedprompt.classList.add("hidden");
    }
}

/* ---------------- 坐标校准 (服务器权威漂移监控) ---------------- */
function fmt(v) { return v.toFixed(2).padStart(8, " "); }

export function updateCoordPanel(dt) {
    session.cpAccum += dt;
    if (session.cpAccum < 0.1) return;
    session.cpAccum = 0;

    // 漂移采样: |本机预测 - 服务器权威|
    if (session.selfId) {
        session.lastDrift = Math.hypot(store.localPos.x - store.serverPos.x, store.localPos.y - store.serverPos.y, store.localPos.z - store.serverPos.z);
        session.driftGood = session.lastDrift < 3;
        store.driftBuf.push(session.lastDrift);
        if (store.driftBuf.length > 40) store.driftBuf.shift();
    }
    drawDrift();

    dom.cpSelfId.innerHTML = `<span class="lbl">我的ID:　</span> ${session.selfId ?? "--"}`;
    dom.cpSelfLocal.innerHTML = `<span class="lbl">本机(预测):</span> X${fmt(store.localPos.x)} Y${fmt(store.localPos.y)} Z${fmt(store.localPos.z)}`;
    dom.cpSelfServer.innerHTML = `<span class="lbl">服务器:　</span> X${fmt(store.serverPos.x)} Y${fmt(store.serverPos.y)} Z${fmt(store.serverPos.z)}`;
    let html = "", count = 0;
    store.players.forEach((p, id) => {
        if (id === session.selfId) return;
        count++;
        const t = p.targetPos;
        html += `<div class="cp-other"><span class="id">[${id}]</span> X${fmt(t.x)} Y${fmt(t.y)} Z${fmt(t.z)}</div>`;
    });
    dom.cpOthers.innerHTML = count ? html : `<div class="cp-empty">暂无其他玩家</div>`;
    dom.toggleOthers.textContent = `其他玩家 (${count}) ${session.othersOpen ? "▴" : "▾"}`;
}

/* ---------------- 小地图 ---------------- */
export function drawMinimap() {
    const ctx = dom.minimap.getContext("2d");
    const MM = dom.minimap.width, MM_HALF = MM / 2;
    const MM_SCALE = MM_HALF / MAP_EXTENT;
    ctx.clearRect(0, 0, MM, MM);
    // 墙体
    ctx.fillStyle = "rgba(120,150,190,.6)";
    for (const o of store.obstacles) {
        const px = MM_HALF + (o.mesh.position.x - o.half.x) * MM_SCALE;
        const py = MM_HALF + (o.mesh.position.z - o.half.z) * MM_SCALE;
        ctx.fillRect(px, py, o.half.x * 2 * MM_SCALE, o.half.z * 2 * MM_SCALE);
    }
    // 本机 (绿色 + 朝向)
    if (session.selfId) {
        const sx = MM_HALF + store.localPos.x * MM_SCALE;
        const sz = MM_HALF + store.localPos.z * MM_SCALE;
        ctx.fillStyle = "#6fe9b0";
        ctx.beginPath(); ctx.arc(sx, sz, 4, 0, Math.PI * 2); ctx.fill();
        ctx.strokeStyle = "#6fe9b0"; ctx.lineWidth = 2;
        ctx.beginPath(); ctx.moveTo(sx, sz);
        ctx.lineTo(sx + Math.sin(session.yaw) * 11, sz + Math.cos(session.yaw) * 11); ctx.stroke();
    }
    // 其他玩家 (蓝色)
    store.players.forEach((p, id) => {
        if (id === session.selfId) return;
        const px = MM_HALF + p.targetPos.x * MM_SCALE;
        const pz = MM_HALF + p.targetPos.z * MM_SCALE;
        ctx.fillStyle = "#3d9bff";
        ctx.beginPath(); ctx.arc(px, pz, 3.5, 0, Math.PI * 2); ctx.fill();
    });
    // 边界
    ctx.strokeStyle = "rgba(111,233,176,.4)";
    ctx.lineWidth = 2;
    ctx.strokeRect(MM_HALF - MAP_EXTENT * MM_SCALE, MM_HALF - MAP_EXTENT * MM_SCALE,
        MAP_EXTENT * 2 * MM_SCALE, MAP_EXTENT * 2 * MM_SCALE);
}

/* ---------------- 遥测: SEQ ---------------- */
export function markSeq() {
    dom.telemSeq.textContent = String(session.lastSeq);
}

/* ---------------- 初始 HP 显示 ---------------- */
updateHpUI();