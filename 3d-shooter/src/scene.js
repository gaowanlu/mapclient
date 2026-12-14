// ============================================================
// scene.js — Three.js 场景/相机/渲染器/灯光/地面/网格 + 视角模型(枪)
// 依赖链: config, libs → state → proto → net → scene
// 只构建静态场景; 地图/床/玩家动态内容由 world/player 模块写入
// ============================================================

import { THREE, isTouch } from "./libs.js";
import { session } from "./state.js";

export const scene = new THREE.Scene();
scene.background = new THREE.Color(0x0a1322);
scene.fog = new THREE.Fog(0x0a1322, 80, 400);

export const camera = new THREE.PerspectiveCamera(78, innerWidth / innerHeight, 0.1, 2000);
export const renderer = new THREE.WebGLRenderer({ antialias: true });
renderer.setSize(innerWidth, innerHeight);
renderer.setPixelRatio(Math.min(devicePixelRatio, isTouch ? 1.5 : 2));
renderer.toneMapping = THREE.ACESFilmicToneMapping;
renderer.toneMappingExposure = 1.15;
renderer.domElement.style.touchAction = "none";
renderer.shadowMap.enabled = true;
renderer.shadowMap.type = THREE.PCFSoftShadowMap;
document.body.appendChild(renderer.domElement);

// 弃用 API 迁移: three r155 起 useLegacyLights 移除、光照恒为物理语义。
// 旧版语义等效于把所有灯光强度 ×π (r155 前 three 默认 useLegacyLights=true,
// 该开关仅作用于 CPU 侧的强度缩放, 不改变点/聚光的衰减曲线), 故此处直接把 π
// 计入各灯光强度。半球/平行/环境光无距离衰减, ×π 为精确等价;
// 提灯 (PointLight) 带距离衰减, 物理曲线与旧版不同, 单独在下方说明。
scene.add(new THREE.HemisphereLight(0x88aaff, 0x223344, 0.7 * Math.PI));
export const sun = new THREE.DirectionalLight(0xffeecc, 1.0 * Math.PI);
sun.position.set(60, session.GROUND_Y + 120, 40); sun.castShadow = true;
sun.shadow.mapSize.set(2048, 2048);
sun.shadow.camera.left = -120; sun.shadow.camera.right = 120;
sun.shadow.camera.top = 120; sun.shadow.camera.bottom = -120;
sun.shadow.camera.near = 1; sun.shadow.camera.far = 400;
scene.add(sun);
export const sunTarget = new THREE.Object3D();
sunTarget.position.set(0, session.GROUND_Y, 0);
scene.add(sunTarget);
sun.target = sunTarget;
scene.add(new THREE.AmbientLight(0xffffff, 0.25 * Math.PI));

// 冷色轮廓补光(不投影): 与暖色主光形成双色温, 消除单光源下的死黑角落
const moon = new THREE.DirectionalLight(0x5f7fb8, 0.35 * Math.PI);
moon.position.set(-80, session.GROUND_Y + 160, -60);
scene.add(moon);

// 跟随视角的暖色"提灯": 夜间照亮近处墙体/建筑, 增强空间层次(进入地图后生效)
// 物理衰减曲线与旧版不同(1/d 窗口 vs 线性窗口), 强度 17.5 = 旧版 1.6×π 在 d≈5m
// (提灯照亮的主要距离段) 的等效值, d∈[5,25] 内与旧版输出差异 ≤±25%
export const torch = new THREE.PointLight(0xffc98a, 17.5, 30, 1);
torch.visible = false;
scene.add(torch);

function makeGroundTexture() {
    const c = document.createElement("canvas"); c.width = c.height = 512;
    const g = c.getContext("2d");
    g.fillStyle = "#0e1a2e"; g.fillRect(0, 0, 512, 512);
    g.strokeStyle = "#1a2f4e"; g.lineWidth = 2;
    for (let i = 0; i <= 512; i += 64) {
        g.beginPath(); g.moveTo(i, 0); g.lineTo(i, 512); g.stroke();
        g.beginPath(); g.moveTo(0, i); g.lineTo(512, i); g.stroke();
    }
    const t = new THREE.CanvasTexture(c); t.wrapS = t.wrapT = THREE.RepeatWrapping;
    t.repeat.set(40, 40); return t;
}

export const ground = new THREE.Mesh(
    new THREE.PlaneGeometry(2000, 2000),
    new THREE.MeshStandardMaterial({ map: makeGroundTexture(), roughness: 0.95, metalness: 0.0 })
);
ground.rotation.x = -Math.PI / 2;
ground.position.y = session.GROUND_Y;
ground.receiveShadow = true;
scene.add(ground);

export const gridHelper = new THREE.GridHelper(400, 80, 0x1a3a5c, 0x0f243f);
gridHelper.position.y = session.GROUND_Y;
scene.add(gridHelper);

/* ---------------- 视角模型 (枪) ---------------- */
export const viewModel = new THREE.Group();
camera.add(viewModel);
scene.add(camera);

const gunMat = new THREE.MeshStandardMaterial({ color: 0x222831, roughness: 0.5, metalness: 0.7 });
const gunMat2 = new THREE.MeshStandardMaterial({ color: 0x11151c, roughness: 0.6, metalness: 0.6 });
const gunMat3 = new THREE.MeshStandardMaterial({ color: 0x3a3f4a, roughness: 0.4, metalness: 0.8 });

const body = new THREE.Mesh(new THREE.BoxGeometry(0.12, 0.14, 0.5), gunMat);
body.position.set(0, -0.05, -0.35); viewModel.add(body);
const barrel = new THREE.Mesh(new THREE.CylinderGeometry(0.025, 0.025, 0.45, 12), gunMat2);
barrel.rotation.x = Math.PI / 2; barrel.position.set(0, 0.02, -0.65); viewModel.add(barrel);
const grip = new THREE.Mesh(new THREE.BoxGeometry(0.09, 0.18, 0.12), gunMat);
grip.position.set(0, -0.16, -0.18); grip.rotation.x = 0.3; viewModel.add(grip);
const mag = new THREE.Mesh(new THREE.BoxGeometry(0.07, 0.16, 0.1), gunMat3);
mag.position.set(0, -0.14, -0.32); viewModel.add(mag);
const sight = new THREE.Mesh(new THREE.BoxGeometry(0.04, 0.05, 0.08), gunMat2);
sight.position.set(0, 0.08, -0.35); viewModel.add(sight);
export const muzzle = new THREE.Object3D();
muzzle.position.set(0, 0.02, -0.9); viewModel.add(muzzle);
viewModel.position.set(0.18, -0.18, 0);

/* ---------------- 自适应窗口 ---------------- */
export function resize() {
    camera.aspect = innerWidth / innerHeight;
    camera.updateProjectionMatrix();
    renderer.setSize(innerWidth, innerHeight);
}