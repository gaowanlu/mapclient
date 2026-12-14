// ============================================================
// world.js — 地图/床: 由服务器下发配置构建 (PROTO_CMD_CS_MAP3D_NOTIFY_MAP_DATA)
// 墙体/建筑唯一数据源是服务器 Lua 配置 (lua/Map3D/Map3DMapConfig.lua),
// 权威碰撞(人物/子弹 vs 墙体)在服务器执行;
// 客户端用同一份盒数据渲染地图, 并做本地移动预测
// 依赖链: config, libs → state → proto → net → world
// ============================================================

import { THREE } from "./libs.js";
import { scene, ground, gridHelper, sun, sunTarget } from "./scene.js";
import { store, session } from "./state.js";
import { MAP_DATA_SCALE } from "./config.js";
import { log } from "./ui.js";

export function addBox(x, yRel, z, w, h, d, color, collide = true) {
    const m = new THREE.Mesh(new THREE.BoxGeometry(w, h, d),
        new THREE.MeshStandardMaterial({ color, roughness: 0.82, metalness: 0.05 }));
    m.position.set(x, session.GROUND_Y + yRel, z);
    m.castShadow = true; m.receiveShadow = true;
    scene.add(m);
    store.mapMeshes.push(m);
    if (collide) {
        store.obstacles.push({ mesh: m, half: new THREE.Vector3(w / 2, h / 2, d / 2) });
        store.obstacleMeshes.push(m);
    }
    return m;
}

export function buildMapFromServer(data) {
    // 清理旧地图
    for (const m of store.mapMeshes) scene.remove(m);
    store.mapMeshes = [];
    store.obstacles.length = 0;
    store.obstacleMeshes.length = 0;
    clearBeds();

    session.mapName = data.name;
    if (data.groundY) {
        session.GROUND_Y = data.groundY;      // 地面高度以服务器为准
        ground.position.y = session.GROUND_Y;
        gridHelper.position.y = session.GROUND_Y;
        sun.position.y = session.GROUND_Y + 120;
        sunTarget.position.y = session.GROUND_Y;
    }

    for (const b of data.boxes) {
        addBox(b.x / MAP_DATA_SCALE, b.y / MAP_DATA_SCALE, b.z / MAP_DATA_SCALE,
            b.w / MAP_DATA_SCALE, b.h / MAP_DATA_SCALE, b.d / MAP_DATA_SCALE,
            b.color, b.collide);
    }

    // 床 (可上床睡觉, 服务器权威占用)
    if (data.beds) {
        for (const bd of data.beds) buildBed(bd);
    }
    log("✓ 地图配置已下发: " + session.mapName + " 盒数=" + data.boxes.length +
        " 床数=" + (data.beds ? data.beds.length : 0) + " (地面Y=" + session.GROUND_Y + ")");
}

/* ---------------- 床渲染 + 交互 ---------------- */
export function clearBeds() {
    store.beds.forEach(bd => { if (bd.group) scene.remove(bd.group); });
    store.beds.clear();
}

// 建一张床的网格 (床架 + 床垫 + 枕头), 不参与碰撞
function buildBed(bd) {
    const S = MAP_DATA_SCALE;
    const w = bd.w / S, d = bd.d / S, h = bd.h / S;
    const x = bd.x / S, z = bd.z / S;
    const rotY = (bd.rotY || 0) / 1000;

    const group = new THREE.Group();
    group.position.set(x, session.GROUND_Y, z);
    group.rotation.y = rotY;

    const frameMat = new THREE.MeshStandardMaterial({ color: 0x4a3826, roughness: 0.8 });
    const mattressMat = new THREE.MeshStandardMaterial({ color: bd.color || 0x7a5c3e, roughness: 0.9 });
    const pillowMat = new THREE.MeshStandardMaterial({ color: 0xe8e0d0, roughness: 0.95 });

    // 床架 (底座)
    const frame = new THREE.Mesh(new THREE.BoxGeometry(w, 0.3, d), frameMat);
    frame.position.y = 0.15; frame.castShadow = true; frame.receiveShadow = true;
    group.add(frame);
    // 床垫 (床面在 y≈0.5, 与服务器 BED_SURFACE_Y 一致)
    const mattress = new THREE.Mesh(new THREE.BoxGeometry(w * 0.96, 0.22, d * 0.96), mattressMat);
    mattress.position.y = 0.42; mattress.castShadow = true;
    group.add(mattress);
    // 枕头 (床头一侧; rotY 决定朝向)
    const pillow = new THREE.Mesh(new THREE.BoxGeometry(w * 0.7, 0.14, d * 0.22), pillowMat);
    pillow.position.set(0, 0.56, -d * 0.32); pillow.castShadow = true;
    group.add(pillow);
    // 床头板
    const headboard = new THREE.Mesh(new THREE.BoxGeometry(w, 0.7, 0.12), frameMat);
    headboard.position.set(0, 0.55, -d / 2 + 0.06); headboard.castShadow = true;
    group.add(headboard);

    scene.add(group);
    store.mapMeshes.push(group);   // 随地图重建一起清理

    store.beds.set(String(bd.bedId), {
        id: String(bd.bedId), x, z, w, d, rotY,
        color: bd.color, sleeper: null, group,
        surfaceY: session.GROUND_Y + 0.5
    });
}

// 床占用状态更新 (sleeper: userId 或 null)
export function setBedSleeper(bedId, userId) {
    const bd = store.beds.get(String(bedId));
    if (!bd) return;
    bd.sleeper = userId;
    // 占用时床垫高亮 (被占用=琥珀色, 空床=原色)
    const mattress = bd.group.children[1];
    if (mattress) {
        mattress.material.color.setHex(userId ? 0xc8862a : (bd.color || 0x7a5c3e));
        mattress.material.emissive.setHex(userId ? 0x3a2408 : 0x000000);
    }
}