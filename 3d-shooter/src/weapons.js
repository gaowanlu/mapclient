// ============================================================
// weapons.js — 射击/曳光/墙体火花/命中特效/伤害数字/子弹实体
// 依赖链: config, libs → state → proto → net → weapons
// ============================================================

import { THREE } from "./libs.js";
import { scene, camera, viewModel, muzzle } from "./scene.js";
import { store, session, dom } from "./state.js";
import { SHOOT_DIST, SHOOT_COOLDOWN } from "./config.js";
import { send } from "./net.js";
import { Cmd, T_Shoot } from "./proto.js";

/* ---------------- 射击 ---------------- */
export function shoot() {
    if (!session.selfId) return;
    const now = Date.now();
    if (now - session.lastShootTime < SHOOT_COOLDOWN) return;
    session.lastShootTime = now;
    viewModel.position.z = 0.06;

    // 准星后坐力反馈
    dom.crosshair.classList.remove("kick");
    void dom.crosshair.offsetWidth;
    dom.crosshair.classList.add("kick");

    const dir = new THREE.Vector3();
    camera.getWorldDirection(dir);
    const dirXn = Math.round(dir.x * 10000);
    const dirYn = Math.round(dir.y * 10000);
    const dirZn = Math.round(dir.z * 10000);

    send(T_Shoot, {
        shooterId: session.selfId,
        dirX: dirXn, dirY: dirYn, dirZ: dirZn,
        shootDist: SHOOT_DIST, clientTime: Date.now()
    }, Cmd.PROTO_CMD_CS_REQ_MAP3D_SHOOT);

    const ray = new THREE.Raycaster();
    ray.setFromCamera(new THREE.Vector2(0, 0), camera);
    const hit = ray.intersectObjects(store.obstacleMeshes, false);
    const muzzlePos = muzzle.getWorldPosition(new THREE.Vector3());
    if (hit.length) {
        createTracer(muzzlePos, hit[0].point);
        createWallImpact(hit[0].point.x, hit[0].point.y, hit[0].point.z);
    } else {
        const end = dir.clone().multiplyScalar(120).add(camera.getWorldPosition(new THREE.Vector3()));
        createTracer(muzzlePos, end);
    }
}

export function createTracer(a, b) {
    const g = new THREE.BufferGeometry().setFromPoints([a, b]);
    const l = new THREE.Line(g, new THREE.LineBasicMaterial({ color: 0xffee66, transparent: true, opacity: 0.8 }));
    scene.add(l);
    let t = 0;
    (function f() { t += 0.05; l.material.opacity = 0.8 - t; if (t > 0.8) { scene.remove(l); g.dispose(); l.material.dispose(); return; } requestAnimationFrame(f); })();
}

// 子弹打在墙上的火花/碎屑
export function createWallImpact(x, y, z) {
    const grp = new THREE.Group();
    for (let i = 0; i < 7; i++) {
        const p = new THREE.Mesh(new THREE.SphereGeometry(0.06, 5, 5),
            new THREE.MeshBasicMaterial({ color: 0xcfd8e4, transparent: true }));
        p.position.set(x, y, z);
        const v = new THREE.Vector3((Math.random() - 0.5), Math.random() * 0.7, (Math.random() - 0.5)).multiplyScalar(3.2);
        p.userData.v = v; grp.add(p);
    }
    scene.add(grp);
    const start = performance.now();
    (function anim() {
        const t = (performance.now() - start) / 1000;
        if (t > 0.4) {
            scene.remove(grp);
            grp.children.forEach(p => { p.geometry.dispose(); p.material.dispose(); });
            return;
        }
        grp.children.forEach(p => {
            p.position.addScaledVector(p.userData.v, 0.016);
            p.userData.v.y -= 4 * 0.016;
            p.material.opacity = 1 - t / 0.4;
        });
        requestAnimationFrame(anim);
    })();
}

/* ---------------- 命中特效 ---------------- */
export function createHitEffect(x, y, z) {
    const grp = new THREE.Group();
    for (let i = 0; i < 10; i++) {
        const p = new THREE.Mesh(new THREE.SphereGeometry(0.08, 6, 6), new THREE.MeshBasicMaterial({ color: 0xff6633, transparent: true }));
        p.position.set(x, y, z);
        const v = new THREE.Vector3((Math.random() - 0.5), Math.random(), (Math.random() - 0.5)).multiplyScalar(6);
        p.userData.v = v; grp.add(p);
    }
    const ring = new THREE.Mesh(new THREE.RingGeometry(0.3, 0.8, 16), new THREE.MeshBasicMaterial({ color: 0xff3333, side: THREE.DoubleSide, transparent: true }));
    ring.position.set(x, y, z); ring.userData.life = 1; grp.add(ring);
    scene.add(grp);
    const start = performance.now();
    (function anim() {
        const t = (performance.now() - start) / 1000;
        if (t > 0.6) {
            scene.remove(grp);
            grp.children.forEach(p => { p.geometry.dispose(); p.material.dispose(); });
            return;
        }
        grp.children.forEach(p => {
            if (p.userData.v) {
                p.position.addScaledVector(p.userData.v, 0.016);
                p.userData.v.y -= 9.8 * 0.016; p.material.opacity = 1 - t / 0.6;
            }
            if (p.userData.life) { p.scale.setScalar(1 + t * 3); p.material.opacity = 1 - t / 0.6; }
        });
        requestAnimationFrame(anim);
    })();
}

/* ---------------- 伤害数字 ---------------- */
export function showDamageNumber(x, y, z, dmg) {
    const c = document.createElement("canvas"); c.width = 128; c.height = 64;
    const g = c.getContext("2d");
    g.font = "bold 48px sans-serif"; g.fillStyle = "#ff4444";
    g.textAlign = "center"; g.fillText("-" + dmg, 64, 48);
    const sp = new THREE.Sprite(new THREE.SpriteMaterial({ map: new THREE.CanvasTexture(c), transparent: true, depthTest: false }));
    sp.position.set(x, y, z); sp.scale.set(1.5, 0.75, 1);
    sp.userData.life = 1; sp.userData.vy = 2;
    scene.add(sp); store.dmgNums.push(sp);
}

/* ---------------- 子弹实体 (其他玩家视野中的子弹球) ---------------- */
export function createBulletMesh() {
    const g = new THREE.SphereGeometry(0.18, 8, 8);
    const m = new THREE.MeshBasicMaterial({ color: 0xffee44, transparent: true });
    const mesh = new THREE.Mesh(g, m);
    const trail = new THREE.Line(new THREE.BufferGeometry(), new THREE.LineBasicMaterial({ color: 0xffaa33, transparent: true, opacity: 0.7 }));
    scene.add(mesh); scene.add(trail);
    return { mesh, trail, points: [] };
}

export function handleBullet(b) {
    let bl = store.bullets.get(b.bulletId);
    if (!bl) { bl = createBulletMesh(); store.bullets.set(b.bulletId, bl); }
    const pos = new THREE.Vector3(b.x, b.y, b.z);
    bl.mesh.position.copy(pos);
    bl.points.push(pos.clone());
    if (bl.points.length > 20) bl.points.shift();
    bl.trail.geometry.setFromPoints(bl.points);
    bl.born = performance.now();
}

export function cleanupBullet(id) {
    const bl = store.bullets.get(id); if (!bl) return;
    scene.remove(bl.mesh); scene.remove(bl.trail);
    bl.mesh.geometry.dispose(); bl.trail.geometry.dispose();
    store.bullets.delete(id);
}