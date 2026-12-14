// ============================================================
// main.js — 入口/orchestrator: 创建连接、注册消息处理、
//           装配 UI/场景/世界/玩家/武器/输入, 启动主循环
// 依赖链最顶层: 上面所有模块
// ============================================================

import { THREE } from "./libs.js";
import { dom, store, session, loc } from "./state.js";
import {
    MOVE_SPEED, GRAVITY, INPUT_SEND_SPEED, TELEPORT_SNAP_DIST_SQ,
    EYE_HEIGHT, SHOOT_COOLDOWN, RTT_INTERVAL, INPUT_SEND_INTERVAL, DEFAULT_MAP_ID,
} from "./config.js";
import {
    Cmd, ERR_CLIENT_VERSION_MISMATCH,
    T_Login, T_LoginR, T_Init, T_State, T_Input, T_Enter, T_EnterR,
    T_CreateU, T_Shoot, T_ShootR, T_Bullet, T_Hit, T_Hurt, T_Ping, T_Pong,
    T_MapData, T_WallHit, T_Chat, T_ChatN, T_Sleep, T_SleepN,
} from "./proto.js";
import * as net from "./net.js";
import {
    scene, camera, renderer, torch, viewModel, resize,
} from "./scene.js";
import { buildMapFromServer, setBedSleeper } from "./world.js";
import { createPlayerMesh, collide, computeMove } from "./player.js";
import {
    shoot, handleBullet, cleanupBullet, createWallImpact,
    createHitEffect, showDamageNumber,
} from "./weapons.js";
import "./input.js";
import {
    log, killfeed, setConn, setConsole, updateHpUI, flashDamage,
    updateSleepUI, updateBedPrompt, updateCoordPanel, drawMinimap,
    addChatLine, markSeq,
} from "./ui.js";

/* ---------------- 连接状态回调 ---------------- */
net.onOpen(() => { log("✓ WS 已连接"); setConn("online"); });
net.onClose(e => { log("✗ WS 断开", e.code, e.reason, e.wasClean); setConn("offline"); });
net.onError(e => { log("✗ WS 错误", e.code, e.reason, e.wasClean); setConn("error"); });
net.onDecodeFail(e => { log("✗ 解包失败:", e.message || e); });
net.onSent(() => markSeq());

/* ---------------- 消息处理 ---------------- */
net.onMessage(Cmd.PROTO_CMD_CS_RES_LOGIN, msg => {
    const r = T_LoginR.decode(msg.protocol);
    if (r.ret === 0) {
        log("✓ 登录成功, sessionId=" + (r.sessionId || "—"));
    } else if (r.ret === ERR_CLIENT_VERSION_MISMATCH) {
        log("✗ 登录失败: 客户端版本不匹配, 服务器要求版本 " + (r.serverVersion || "?"));
    } else {
        log("✗ 登录失败: ret=" + r.ret);
    }
});

net.onMessage(Cmd.PROTO_CMD_CS_MAP3D_NOTIFY_INIT_DATA, msg => {
    const d = T_Init.decode(msg.protocol);
    // 首次收到位置时检测坐标基准：服务器返回绝对坐标(约500000)则建立本地偏移。
    // 注意: 玩家可能出生在环状防重叠偏移点上(不等于地图中心), 此处只是临时锚点,
    // MAP_DATA 下发地图中心绝对坐标后会重新校准并平移已放置的位置。
    if (!session.offsetReady && (Math.abs(d.x) > 10000 || Math.abs(d.z) > 10000)) {
        store.coordOffset.x = d.x; store.coordOffset.z = d.z;
        session.offsetReady = true;
        log("✓ 坐标预校准(出生点锚点): (" + d.x + "," + d.z + ")→(0,0), 等待地图中心精确校准");
    }
    const sp = loc(d);
    session.selfId = String(d.userId);
    dom.telemUser.textContent = session.selfId;
    if (!store.players.has(session.selfId)) {
        const p = createPlayerMesh(true, session.selfId);
        store.players.set(session.selfId, p);
    }
    const me = store.players.get(session.selfId);
    me.group.position.set(sp.x, sp.y, sp.z);
    me.prevPos.set(sp.x, sp.y, sp.z);
    me.targetPos.set(sp.x, sp.y, sp.z);
    store.localPos.set(sp.x, sp.y, sp.z);
    store.serverPos.set(sp.x, sp.y, sp.z);
});

net.onMessage(Cmd.PROTO_CMD_CS_MAP3D_NOTIFY_STATE_DATA, msg => {
    const s = T_State.decode(msg.protocol);
    dom.online.textContent = s.players.length;
    dom.telemOnline.textContent = String(s.players.length);
    const seen = new Set();
    s.players.forEach(p => {
        const pId = String(p.userId);
        seen.add(pId);
        let m = store.players.get(pId);
        if (!m) {
            m = createPlayerMesh(pId === session.selfId, pId);
            store.players.set(pId, m);
        }
        const lp = loc(p);
        m.targetPos.set(lp.x, lp.y, lp.z);
        // 服务器已做权威墙体碰撞, 同步坐标不会穿墙, 直接使用
        if (pId === session.selfId) {
            store.serverPos.set(lp.x, lp.y, lp.z);
            // 从状态同步更新HP (服务器每tick下发hp/maxHp)
            const oldHp = session.myHp;
            if (p.hp !== undefined && p.maxHp !== undefined) {
                session.myHp = p.hp;
                session.myMaxHp = p.maxHp;
                updateHpUI();
                // 检测HP变化 (用于击杀/死亡计数)
                if (oldHp > 0 && session.myHp === 0) {
                    session.deaths++;
                    dom.deaths.textContent = session.deaths;
                    killfeed("你已阵亡");
                }
            }
        } else {
            // 存储其他玩家的HP信息 (用于击杀计数)
            const oldHp = m.hp;
            m.hp = p.hp;
            m.maxHp = p.maxHp;
            // 检测击杀: 其他玩家HP从>0降到0 (被击杀)
            if (oldHp !== undefined && oldHp > 0 && m.hp === 0) {
                session.kills++;
                dom.kills.textContent = session.kills;
                killfeed(`你击杀了 ${pId}`);
            }
        }
    });
    store.players.forEach((m, id) => {
        if (!seen.has(id) && id !== session.selfId) {
            scene.remove(m.group);
            store.players.delete(id);
        }
    });
});

net.onMessage(Cmd.PROTO_CMD_CS_MAP3D_ENTER_RES, msg => {
    const r = T_EnterR.decode(msg.protocol);
    if (r.ret === 0) {
        dom.telemMap.textContent = String(r.mapId);
        setConsole(false);
        dom.blocker.classList.remove("hidden");
        dom.chat.classList.remove("hidden"); // 进入房间后显示聊天
    } else {
        log("✗ 进入地图失败: ret=" + r.ret + (r.ret === 1005 ? " (地图人数已满)" : ""));
    }
});

net.onMessage(Cmd.PROTO_CMD_CS_MAP3D_NOTIFY_MAP_DATA, msg => {
    const d = T_MapData.decode(msg.protocol);
    // 用服务器下发的地图中心绝对坐标精确校准本地原点。
    // INIT_DATA 的锚点是玩家自己的出生点(环状防重叠, 可能偏离中心最多约14单位),
    // 这里重新锚定到地图中心, 并按锚点差平移所有已放置的位置(人物/子弹), 保证与服务器坐标一致。
    if (Math.abs(d.centerX) > 10000 || Math.abs(d.centerZ) > 10000) {
        const dx = d.centerX - store.coordOffset.x;
        const dz = d.centerZ - store.coordOffset.z;
        store.coordOffset.x = d.centerX; store.coordOffset.z = d.centerZ;
        session.offsetReady = true;
        if (dx !== 0 || dz !== 0) {
            const shift = (v) => { v.x -= dx; v.z -= dz; };
            shift(store.localPos); shift(store.serverPos);
            store.players.forEach(m => {
                shift(m.group.position);
                shift(m.prevPos);
                shift(m.targetPos);
            });
            store.bullets.forEach(b => {
                if (b.mesh) shift(b.mesh.position);
                if (b.points) b.points.forEach(shift);
            });
            log("✓ 坐标校准(地图中心): (" + d.centerX + "," + d.centerZ + ")→(0,0), 平移已放置位置 (" + (-dx) + "," + (-dz) + ")");
        }
    }
    buildMapFromServer(d);
});

net.onMessage(Cmd.PROTO_CMD_CS_MAP3D_NOTIFY_BULLET, msg => {
    const b = T_Bullet.decode(msg.protocol);
    // 自己的子弹: 服务器从眼睛前1m(身体半径)处生成, 第一人称下正好在准星/射线起点,
    // 渲染子弹球会在屏幕中心留一个残留黄球; 自己的射击已有曳光线+命中特效, 不再画球
    if (String(b.shooterId) === session.selfId) return;
    const lb = loc(b);
    b.x = lb.x; b.y = lb.y; b.z = lb.z;
    handleBullet(b);
});

net.onMessage(Cmd.PROTO_CMD_CS_MAP3D_NOTIFY_BULLET_WALL_HIT, msg => {
    const w = T_WallHit.decode(msg.protocol);
    if (session.offsetReady) { w.x -= store.coordOffset.x; w.z -= store.coordOffset.z; }
    // 权威碰撞点在服务器计算; 本机射击已有本地即时特效,
    // 服务器碰撞点用于其他玩家视角的墙体火花
    if (String(w.shooterId) !== session.selfId) createWallImpact(w.x, w.y, w.z);
    cleanupBullet(w.bulletId); // 服务器已判灭, 立即移除子弹球, 避免残留
});

net.onMessage(Cmd.PROTO_CMD_CS_MAP3D_NOTIFY_HIT_PLAYER, msg => {
    const h = T_Hit.decode(msg.protocol);
    if (session.offsetReady) { h.targetX -= store.coordOffset.x; h.targetZ -= store.coordOffset.z; }
    killfeed(`你被击中 → -${h.damage}HP`);
    createHitEffect(h.targetX, h.targetY, h.targetZ);
    cleanupBullet(h.bulletId); // 服务器已判灭, 立即移除子弹球, 避免残留
});

net.onMessage(Cmd.PROTO_CMD_CS_MAP3D_NOTIFY_PLAYER_HURT, msg => {
    const h = T_Hurt.decode(msg.protocol);
    if (session.offsetReady) { h.x -= store.coordOffset.x; h.z -= store.coordOffset.z; }
    const targetIdStr = String(h.targetId);
    if (targetIdStr === session.selfId) {
        session.myHp = h.hp; session.myMaxHp = h.maxHp;
        updateHpUI(); flashDamage();
        if (h.hp <= 0) {
            session.deaths++;
            dom.deaths.textContent = session.deaths;
            killfeed("你已阵亡");
            // 服务器已重生玩家 (位置重置到出生点, HP回满)
            // 下一次状态同步将显示新位置
        }
    }
    const pm = store.players.get(targetIdStr);
    if (pm) showDamageNumber(h.x, h.y + 3, h.z, h.damage);
});

net.onMessage(Cmd.PROTO_CMD_CS_RES_MAP3D_SHOOT, msg => {
    const r = T_ShootR.decode(msg.protocol);
    if (r.ret !== 0) {
        // 射击被拒绝 (开火冷却/子弹上限/睡觉中/无效距离)
        log("✗ 射击被拒绝: ret=" + r.ret);
    }
    // 注意: damage字段是子弹伤害(100), 不是击杀指示
    // 击杀需通过状态同步追踪目标HP变化来判断
});

net.onMessage(Cmd.PROTO_CMD_CS_MAP3D_NOTIFY_CHAT, msg => {
    const c = T_ChatN.decode(msg.protocol);
    addChatLine(String(c.senderId), String(c.msg));
});

net.onMessage(Cmd.PROTO_CMD_CS_MAP3D_NOTIFY_SLEEP, msg => {
    const s = T_SleepN.decode(msg.protocol);
    const bedId = String(s.bedId), uid = String(s.userId);
    // 床占用状态
    setBedSleeper(bedId, s.sleeping ? uid : null);
    if (uid === session.selfId) {
        // 本人睡觉状态: 冻结本地输入, 位置锁定在床上
        session.selfSleeping = s.sleeping;
        session.selfSleepBedId = s.sleeping ? bedId : null;
        if (s.sleeping) {
            const p = loc({ x: s.x, y: s.y, z: s.z });
            store.localPos.set(p.x, p.y, p.z);
            store.serverPos.set(p.x, p.y, p.z);
            store.velY.v = 0; session.onGround = true;
            viewModel.visible = false;   // 隐藏枪
            updateSleepUI(true);
        } else {
            viewModel.visible = true;
            updateSleepUI(false);
        }
    }
});

net.onMessage(Cmd.PROTO_CMD_CS_RES_MAP3D_PONG, msg => {
    try {
        const o = T_Pong.toObject(T_Pong.decode(msg.protocol), { longs: Number });
        const rtt = Date.now() - Number(o.clientTime);
        if (rtt >= 0 && rtt < 60000) {
            dom.telemRtt.textContent = rtt + "ms";
            dom.telemRtt.style.color = "var(--signal)";
        }
    } catch (e) { /* 服务器未实现 ping/pong 则忽略 */ }
});

/* ---------------- 控制台按钮 ---------------- */
dom.btnConnect.onclick = () => {
    if (net.isConnected()) return;
    dom.telemUser.textContent = dom.userId.value;
    setConn("connecting");
    net.connect(dom.wsUrl.value);
};
dom.btnLogin.onclick = () => {
    dom.telemUser.textContent = dom.userId.value;
    net.send(T_Login, {
        userId: dom.userId.value,
        password: dom.password.value,
        version: dom.clientVersion.value.trim()
    }, Cmd.PROTO_CMD_CS_REQ_LOGIN);
};
dom.btnEnter.onclick = () => {
    net.send(T_Enter, { mapId: DEFAULT_MAP_ID }, Cmd.PROTO_CMD_CS_MAP3D_ENTER_REQ);
};
dom.btnCreateUser.onclick = () => {
    net.send(T_CreateU, { userId: dom.userId.value, password: dom.password.value }, Cmd.PROTO_CMD_CS_REQ_CREATE_USER);
};

/* RTT 探测: 每 2.5s 发一次 3D ping (服务器未实现则显示 —) */
setInterval(() => {
    if (net.isConnected()) {
        session.lastSeq++;
        net.send(T_Ping, { clientTime: Date.now() }, Cmd.PROTO_CMD_CS_REQ_MAP3D_PING);
    }
}, RTT_INTERVAL);

/* ---------------- 输入发送 (80ms 间隔, 方向量化) ---------------- */
setInterval(() => {
    if (!session.selfId) return;
    if (session.selfSleeping) return;   // 睡觉中不发送移动输入 (服务器已冻结)
    const f = new THREE.Vector3(Math.sin(session.yaw), 0, Math.cos(session.yaw));
    const r = new THREE.Vector3(Math.cos(session.yaw), 0, -Math.sin(session.yaw));
    const mv = computeMove(f, r);
    let my = 0;
    if (!session.onGround && store.velY.v > 0) my = INPUT_SEND_SPEED;
    else if (store.key.shift || store.crouch.on) my = -INPUT_SEND_SPEED;

    // —— 本地预测方向探测 ——
    // 权威碰撞(防穿墙)在服务器执行, 客户端用服务器下发的同一份盒数据做本地预测。
    // 从本机当前位置向 X / Z 各轴独立做小步探测, 被 collide 推回 = 该轴有墙 → 该轴方向置零,
    // 只把可通行方向发给服务器, 使本机预测与服务器权威位置在贴墙时保持一致(漂移最小)。
    const PROBE = 1.0; // ≥ 服务器单帧最大位移，确保服务器不会冲过探测范围
    let dirX = mv.dx * mv.mag;
    let dirZ = mv.dz * mv.mag;

    // X 轴探测：朝该方向走 PROBE，被推回说明有墙
    if (Math.abs(dirX) > 0.001) {
        const px = new THREE.Vector3(store.localPos.x + Math.sign(dirX) * PROBE, store.localPos.y, store.localPos.z);
        const beforeX = px.x;
        collide(px);
        if (Math.abs(px.x - beforeX) > 0.001) dirX = 0;
    }
    // Z 轴探测
    if (Math.abs(dirZ) > 0.001) {
        const pz = new THREE.Vector3(store.localPos.x, store.localPos.y, store.localPos.z + Math.sign(dirZ) * PROBE);
        const beforeZ = pz.z;
        collide(pz);
        if (Math.abs(pz.z - beforeZ) > 0.001) dirZ = 0;
    }

    const sendX = Math.round(dirX * INPUT_SEND_SPEED);
    const sendZ = Math.round(dirZ * INPUT_SEND_SPEED);

    session.lastSeq++;
    net.send(T_Input, { dirX: sendX, dirY: Math.round(my), dirZ: sendZ, seq: session.lastSeq, clientTime: Date.now() }, Cmd.PROTO_CMD_CS_REQ_MAP3D_INPUT);
}, INPUT_SEND_INTERVAL);

/* ---------------- 主循环 ---------------- */
const clock = new THREE.Clock();
const _f = new THREE.Vector3();
const _r = new THREE.Vector3();
const _dir = new THREE.Vector3();
const _occ = new THREE.Vector3();
const occlusionRay = new THREE.Raycaster();

function animate() {
    requestAnimationFrame(animate);
    const dt = Math.min(clock.getDelta(), 0.05);

    if (session.selfId) {
        if (session.selfSleeping) {
            // 睡觉中: 位置锁定在床上, 忽略移动/重力/服务器校正
            camera.position.set(store.localPos.x, store.localPos.y + 1.2, store.localPos.z);
            camera.rotation.order = "YXZ";
            camera.rotation.y = session.yaw;
            camera.rotation.x = -0.35;   // 略微后仰, 躺在床上视角
            torch.position.copy(camera.position);
        } else {
            _f.set(Math.sin(session.yaw), 0, Math.cos(session.yaw));
            _r.set(Math.cos(session.yaw), 0, -Math.sin(session.yaw));
            const mv = computeMove(_f, _r);
            const s = mv.mag * MOVE_SPEED * dt;

            // 移动 + 最小穿透碰撞解析：贴墙滑动、不可穿墙
            store.localPos.x += mv.dx * s;
            store.localPos.z += mv.dz * s;
            collide(store.localPos);

            // 重力
            store.velY.v -= GRAVITY * dt;
            store.localPos.y += store.velY.v * dt;
            if (store.localPos.y <= session.GROUND_Y) {
                store.localPos.y = session.GROUND_Y;
                store.velY.v = 0;
                session.onGround = true;
            }

            // 服务器权威校正：偏差过大(重生/传送)直接瞬移, 否则限制单次幅度平滑逼近
            const dxS = store.serverPos.x - store.localPos.x, dzS = store.serverPos.z - store.localPos.z;
            if (dxS * dxS + dzS * dzS > TELEPORT_SNAP_DIST_SQ) {
                // 重生/传送: 相机直接落到服务器权威位置(含高度)并清零速度,
                // 避免"像没死一样"平滑滑向出生点
                store.localPos.x = store.serverPos.x;
                store.localPos.y = store.serverPos.y;
                store.localPos.z = store.serverPos.z;
                store.velY.v = 0;
                session.onGround = true;
            } else {
                const corr = err => Math.max(-2, Math.min(2, err)) * Math.min(1, dt * 4);
                store.localPos.x += corr(store.serverPos.x - store.localPos.x);
                store.localPos.z += corr(store.serverPos.z - store.localPos.z);
            }
            collide(store.localPos);

            camera.position.set(store.localPos.x, store.localPos.y + EYE_HEIGHT, store.localPos.z);
            camera.rotation.order = "YXZ";
            camera.rotation.y = session.yaw;
            camera.rotation.x = session.pitch;
            torch.position.copy(camera.position);
        }
    }
    torch.visible = !!session.selfId && !session.selfSleeping;

    // 床交互提示 (靠近空床显示)
    updateBedPrompt();

    viewModel.position.z += (0 - viewModel.position.z) * Math.min(1, dt * 12);
    if (session.firing && session.selfId && Date.now() - session.lastShootTime >= SHOOT_COOLDOWN) shoot();

    store.players.forEach((p, id) => {
        if (id === session.selfId) return;
        _dir.subVectors(p.targetPos, p.group.position);
        // 位置突变检测(重生/传送): 目标位置与当前位置跳跃过大说明发生了瞬移,
        // 直接同步角色模型到新位置而非插值平滑, 避免"被打死者像没死一样滑向出生点"
        if (_dir.lengthSq() > TELEPORT_SNAP_DIST_SQ) {
            p.group.position.copy(p.targetPos);
        } else {
            p.group.position.lerp(p.targetPos, dt * 12);
        }
        collide(p.group.position); // 补间逼近过程中同样做碰撞钳制，杜绝敌人穿墙闪现
        if (_dir.lengthSq() > 0.001) {
            _dir.y = 0;
            _dir.normalize();
            const targetRot = Math.atan2(_dir.x, _dir.z);
            let rotDiff = targetRot - p.group.rotation.y;
            while (rotDiff > Math.PI) rotDiff -= Math.PI * 2;
            while (rotDiff < -Math.PI) rotDiff += Math.PI * 2;
            p.group.rotation.y += rotDiff * dt * 10;
        }
        // 墙体遮挡：视线被建筑挡住时隐藏敌人，防止“隔墙透视”
        _occ.subVectors(p.group.position, camera.position);
        _occ.y += 1.8;
        const occDist = _occ.length();
        if (occDist > 0.5) {
            _occ.normalize();
            occlusionRay.set(camera.position, _occ);
            occlusionRay.far = occDist - 0.2;
            const wallHits = occlusionRay.intersectObjects(store.obstacleMeshes, false);
            p.group.visible = wallHits.length === 0;
        }
    });

    const now = performance.now();
    store.bullets.forEach((bl, id) => {
        if (now - bl.born > 2000) {
            bl.mesh.material.opacity = Math.max(0, 1 - (now - bl.born - 2000) / 500);
            if (now - bl.born > 2500) cleanupBullet(id);
        }
    });

    for (let i = store.dmgNums.length - 1; i >= 0; i--) {
        const s = store.dmgNums[i];
        s.userData.life -= dt;
        s.position.y += s.userData.vy * dt;
        s.userData.vy -= 2 * dt;
        s.material.opacity = Math.max(0, s.userData.life);
        if (s.userData.life <= 0) { scene.remove(s); store.dmgNums.splice(i, 1); }
    }

    updateCoordPanel(dt);
    drawMinimap();
    renderer.render(scene, camera);
}

addEventListener("resize", resize);
if (window.visualViewport) window.visualViewport.addEventListener("resize", resize);

log("✓ AVANT FPS 已初始化 (地面 Y=" + session.GROUND_Y + ")");
animate();