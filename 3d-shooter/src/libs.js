// ============================================================
// libs.js — 第三方库访问层 (依赖链最底层)
// three 走 ESM (index.html 的 importmap 解析到 CDN 的 ESM 构建);
// protobufjs 无官方 ESM 浏览器构建, 仍为 UMD <script> 挂 window。
// 这里统一收口, 其它模块只 import 本文件, 不直接碰 window/CDN。
// ============================================================

import * as THREE from "three";

// protobufjs (UMD: protobufjs@7.2.5/dist/protobuf.min.js)
export const protobuf = window.protobuf;

// three.js (ESM: three@0.159.0/build/three.module.min.js, 经 importmap 解析)
export { THREE };

// 运行环境探测 (触屏设备走触控路径, PC 走鼠标/键盘路径)
export const isTouch = ('ontouchstart' in window) || (navigator.maxTouchPoints > 0);
if (isTouch) document.body.classList.add("touch");