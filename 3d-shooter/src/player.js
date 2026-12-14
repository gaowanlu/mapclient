// ============================================================
// player.js — 玩家网格/标签/碰撞/AABB 查询 + 床交互
// 依赖链: config, libs → state → proto → net → player
// ============================================================

import { THREE } from "./libs.js";
import { scene } from "./scene.js";
import { store, session } from "./state.js";
import { PLAYER_RADIUS, JUMP_SPEED } from "./config.js";
import { send } from "./net.js";
import { Cmd, T_Sleep } from "./proto.js";

/* ---------------- 玩家网格 (用于其他玩家/准星) ---------------- */
export function createPlayerMesh(isSelf, id) {
    const group = new THREE.Group();
    const pBody = new THREE.Mesh(new THREE.CapsuleGeometry(0.5, 1.0, 6, 12),
        new THREE.MeshStandardMaterial({ color: isSelf ? 0x20c997 : 0x3aa0ff, emissive: isSelf ? 0x0a4d3a : 0x1a5080, emissiveIntensity: 0.25, roughness: 0.6 }));
    pBody.position.y = 1.1; pBody.castShadow = true;
    group.add(pBody);
    const head = new THREE.Mesh(new THREE.SphereGeometry(0.35, 16, 16),
        new THREE.MeshStandardMaterial({ color: 0xf0c090, roughness: 0.7 }));
    head.position.y = 2.0; head.castShadow = true;
    group.add(head);
    const eyeMat = new THREE.MeshBasicMaterial({ color: 0x111111 });
    const e1 = new THREE.Mesh(new THREE.SphereGeometry(0.05, 8, 8), eyeMat);
    e1.position.set(-0.12, 2.05, 0.3); group.add(e1);
    const e2 = e1.clone(); e2.position.x = 0.12; group.add(e2);
    const armMat = new THREE.MeshStandardMaterial({ color: isSelf ? 0x169970 : 0x2a7ad0, roughness: 0.6 });
    const larm = new THREE.Mesh(new THREE.CapsuleGeometry(0.15, 0.8, 4, 8), armMat);
    larm.position.set(-0.65, 1.2, 0); larm.castShadow = true; group.add(larm);
    const rarm = larm.clone(); rarm.position.x = 0.65; group.add(rarm);
    const legMat = new THREE.MeshStandardMaterial({ color: 0x1a2540, roughness: 0.7 });
    const lleg = new THREE.Mesh(new THREE.CapsuleGeometry(0.18, 0.7, 4, 8), legMat);
    lleg.position.set(-0.22, 0.45, 0); lleg.castShadow = true; group.add(lleg);
    const rleg = lleg.clone(); rleg.position.x = 0.22; group.add(rleg);
    const pgun = new THREE.Mesh(new THREE.BoxGeometry(0.12, 0.14, 0.5),
        new THREE.MeshStandardMaterial({ color: 0x222831, metalness: 0.6, roughness: 0.5 }));
    pgun.position.set(0.5, 1.2, -0.25); group.add(pgun);
    const label = makeLabel(id || "");
    label.position.y = 2.6; group.add(label);
    if (isSelf) group.visible = false;
    group.frustumCulled = false;
    scene.add(group);
    return { group, mesh: pBody, label, prevPos: new THREE.Vector3(), targetPos: new THREE.Vector3() };
}

function makeLabel(text) {
    const c = document.createElement("canvas"); c.width = 256; c.height = 64;
    const g = c.getContext("2d");
    g.fillStyle = "rgba(0,0,0,0.5)"; g.fillRect(0, 0, 256, 64);
    g.font = "bold 28px sans-serif"; g.fillStyle = "#ffcc44";
    g.textAlign = "center"; g.textBaseline = "middle";
    g.fillText(text, 128, 32);
    const tex = new THREE.CanvasTexture(c);
    const sp = new THREE.Sprite(new THREE.SpriteMaterial({ map: tex, transparent: true, depthTest: false }));
    sp.scale.set(2, 0.5, 1); return sp;
}

/* ---------------- AABB 碰撞解析 (最小穿透轴) ----------------
   每次把重叠按 X/Z 中穿透较浅的一轴完全移出,
   保证人物绝不进入墙体/建筑, 也不会从墙角滑穿到墙外; 贴墙时可平滑滑动。 */
export function collide(pos) {
    for (const o of store.obstacles) {
        const dx = pos.x - o.mesh.position.x, dy = pos.y - o.mesh.position.y, dz = pos.z - o.mesh.position.z;
        const hx = o.half.x + PLAYER_RADIUS, hy = o.half.y + 10, hz = o.half.z + PLAYER_RADIUS;
        if (Math.abs(dx) < hx && Math.abs(dy) < hy && Math.abs(dz) < hz) {
            const px = hx - Math.abs(dx), pz = hz - Math.abs(dz);
            if (px < pz) pos.x += dx > 0 ? px : -px;
            else pos.z += dz > 0 ? pz : -pz;
        }
    }
}

/* ---------------- 移动方向合成 ---------------- */
export function computeMove(_f, _r) {
    let mx = 0, mz = 0;
    if (store.key.w) { mx += _f.x; mz += _f.z; }
    if (store.key.s) { mx -= _f.x; mz -= _f.z; }
    if (store.key.a) { mx -= _r.x; mz -= _r.z; }
    if (store.key.d) { mx += _r.x; mz += _r.z; }
    mx += store.stick.x * _r.x + store.stick.y * _f.x;
    mz += store.stick.x * _r.z + store.stick.y * _f.z;
    const len = Math.hypot(mx, mz);
    let dx = 0, dz = 0, mag = 0;
    if (len > 0) { dx = mx / len; dz = mz / len; mag = Math.min(len, 1); }
    return { dx, dz, mag };
}

/* ---------------- 跳跃 ---------------- */
export function tryJump() {
    if (session.selfSleeping) return;        // 睡觉中不能跳
    if (session.onGround) { store.velY.v = JUMP_SPEED; session.onGround = false; }
}

/* ---------------- 床交互: E 键 上床/下床 ---------------- */
// 找最近的空床 (XZ 距离), 返回 bedId 或 null
export function nearestFreeBed() {
    let best = null, bestD = 3.5 * 3.5;   // 交互半径 3.5 (与服务器一致)
    store.beds.forEach(bd => {
        if (bd.sleeper) return;
        const dx = store.localPos.x - bd.x, dz = store.localPos.z - bd.z;
        const d2 = dx * dx + dz * dz;
        if (d2 < bestD) { bestD = d2; best = bd.id; }
    });
    return best;
}

export function sendSleep(bedId, sleep) {
    send(T_Sleep, { bedId, sleep }, Cmd.PROTO_CMD_CS_REQ_MAP3D_SLEEP);
}

export function onInteract() {
    if (!session.selfId) return;
    if (session.selfSleeping) {
        sendSleep(session.selfSleepBedId, false);   // 下床
        return;
    }
    const bedId = nearestFreeBed();
    if (bedId) sendSleep(bedId, true);      // 上床
}