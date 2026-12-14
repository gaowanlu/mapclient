// ============================================================
// input.js — 键盘/鼠标/触控输入: 移动按键、视角、射击、
//           跳跃、下蹲、床交互、聊天开关、指针锁定
// 依赖链: config, libs → state → proto → net → input
// 本模块只注册 DOM 监听器 (副作用模块), 不导出游戏逻辑
// ============================================================

import { isTouch } from "./libs.js";
import { dom, store, session } from "./state.js";
import { MOUSE_SENS, LOOK_TOUCH_SENS } from "./config.js";
import { renderer } from "./scene.js";
import { isConnected } from "./net.js";
import { tryJump, onInteract } from "./player.js";
import { shoot } from "./weapons.js";
import { openChat, closeChat } from "./ui.js";

function inUi(el) {
    return !!(el && el.closest && el.closest(
        '#console, #telem, #stats, #killfeed, #hint, #hpwrap, #authority, #btnFire, #btnJump, #btnCrouch, #btnBed, #bedprompt, #blocker, #chat'));
}

/* ---------------- 进入第一人称 (指针锁定 / 触控) ---------------- */
export function enterGame() {
    if (isTouch) {
        dom.blocker.classList.add("hidden");
        dom.hint.classList.add("hide");
        session.lastTouchTime = Date.now();
    } else {
        renderer.domElement.requestPointerLock();
    }
}

dom.blocker.addEventListener("click", enterGame);
dom.blocker.addEventListener("touchstart", e => { e.preventDefault(); enterGame(); }, { passive: false });

document.addEventListener("pointerlockchange", () => {
    if (isTouch) return;
    if (document.pointerLockElement === renderer.domElement) {
        dom.blocker.classList.add("hidden");
        dom.hint.classList.add("hide");
    } else {
        // 聊天打开期间释放鼠标锁属正常, 不弹"点击进入"遮罩
        if (!session.chatOpen && isConnected()) dom.blocker.classList.remove("hidden");
        dom.hint.classList.remove("hide");
    }
});

/* ---------------- 鼠标视角 ---------------- */
document.addEventListener("mousemove", e => {
    if (document.pointerLockElement !== renderer.domElement) return;
    const sens = MOUSE_SENS;
    session.yaw -= e.movementX * sens;
    session.pitch -= e.movementY * sens;
    session.pitch = Math.max(-Math.PI / 2 + 0.05, Math.min(Math.PI / 2 - 0.05, session.pitch));
});

/* ---------------- 键盘 ---------------- */
addEventListener("keydown", e => {
    // 在任意输入框(聊天/控制台)内打字时不触发游戏按键
    if (e.target && e.target.tagName === "INPUT") return;
    store.key[e.key.toLowerCase()] = true;
    if (e.code === "Space") { e.preventDefault(); tryJump(); }
    // T 键 打开/关闭聊天 (触屏无鼠标锁定, 直接点输入框即可)
    if ((e.key === "t" || e.key === "T") && !e.repeat && !isTouch) {
        e.preventDefault();
        if (session.chatOpen) closeChat(); else openChat();
    }
});
addEventListener("keyup", e => {
    if (e.target && e.target.tagName === "INPUT") return;
    store.key[e.key.toLowerCase()] = false;
});

// E 键交互 (PC)
addEventListener("keydown", e => {
    if (e.target && e.target.tagName === "INPUT") return;
    if ((e.key === "e" || e.key === "E") && !e.repeat) {
        e.preventDefault();
        onInteract();
    }
});

/* ---------------- 鼠标射击 ---------------- */
renderer.domElement.addEventListener("mousedown", e => {
    if (isTouch && Date.now() - session.lastTouchTime < 700) return;
    if (document.pointerLockElement === renderer.domElement) shoot();
});

/* ---------------- 触屏: 左摇杆 / 右拖拽瞄准 / 开火·跳跃·下蹲 ------- */
if (isTouch) {
    document.addEventListener("touchstart", e => {
        session.lastTouchTime = Date.now();
        if (!dom.blocker.classList.contains("hidden")) return;
        for (const t of e.changedTouches) {
            if (inUi(t.target)) continue;
            if (session.joyTouchId === null && t.clientX < innerWidth * 0.5) {
                session.joyTouchId = t.identifier;
                store.joyOrigin.x = t.clientX; store.joyOrigin.y = t.clientY;
                dom.joyBase.style.left = t.clientX + "px";
                dom.joyBase.style.top = t.clientY + "px";
                dom.joyBase.classList.add("on");
                store.stick.x = 0; store.stick.y = 0;
                e.preventDefault();
            } else if (session.lookTouchId === null && t.clientX >= innerWidth * 0.5) {
                session.lookTouchId = t.identifier;
                store.lookLast = { x: t.clientX, y: t.clientY };
                e.preventDefault();
            }
        }
    }, { passive: false });

    document.addEventListener("touchmove", e => {
        let handled = false;
        for (const t of e.changedTouches) {
            if (t.identifier === session.joyTouchId) {
                const dx = t.clientX - store.joyOrigin.x, dy = t.clientY - store.joyOrigin.y;
                const R = 56, d = Math.hypot(dx, dy);
                const k = Math.min(1, d / R), ang = Math.atan2(dy, dx);
                const ox = Math.cos(ang) * Math.min(d, R);
                const oy = Math.sin(ang) * Math.min(d, R);
                dom.joyKnob.style.transform = "translate(calc(-50% + " + ox + "px), calc(-50% + " + oy + "px))";
                store.stick.x = Math.cos(ang) * k;
                store.stick.y = Math.sin(ang) * k;
                handled = true;
            } else if (t.identifier === session.lookTouchId) {
                const dx = t.clientX - store.lookLast.x, dy = t.clientY - store.lookLast.y;
                session.yaw -= dx * LOOK_TOUCH_SENS;
                session.pitch -= dy * LOOK_TOUCH_SENS;
                session.pitch = Math.max(-Math.PI / 2 + 0.05, Math.min(Math.PI / 2 - 0.05, session.pitch));
                store.lookLast = { x: t.clientX, y: t.clientY };
                handled = true;
            }
        }
        if (handled) e.preventDefault();
    }, { passive: false });

    const endTouch = e => {
        for (const t of e.changedTouches) {
            if (t.identifier === session.joyTouchId) {
                session.joyTouchId = null; store.stick.x = 0; store.stick.y = 0;
                dom.joyBase.classList.remove("on");
            }
            if (t.identifier === session.lookTouchId) session.lookTouchId = null;
        }
    };
    document.addEventListener("touchend", endTouch);
    document.addEventListener("touchcancel", endTouch);

    dom.btnFire.addEventListener("touchstart", e => { e.preventDefault(); e.stopPropagation(); session.firing = true; shoot(); }, { passive: false });
    dom.btnFire.addEventListener("touchend", e => { e.preventDefault(); e.stopPropagation(); session.firing = false; }, { passive: false });
    dom.btnFire.addEventListener("touchcancel", () => { session.firing = false; });

    dom.btnJump.addEventListener("touchstart", e => { e.preventDefault(); e.stopPropagation(); tryJump(); }, { passive: false });

    dom.btnCrouch.addEventListener("touchstart", e => {
        e.preventDefault(); e.stopPropagation();
        store.crouch.on = !store.crouch.on;
        dom.btnCrouch.classList.toggle("active", store.crouch.on);
    }, { passive: false });

    // 床交互按钮 (触屏): 上床/下床
    dom.btnBed.addEventListener("touchstart", e => {
        e.preventDefault(); e.stopPropagation();
        onInteract();
    }, { passive: false });
}