# AVANT MAPSVR·3D — 服务器权威客户端 (模块化版)

`websocket_pb_3d_shooter.html` 单文件客户端的模块化重构: 行为完全一致, 仅调整结构。
纯原生 ES Module, **零构建步骤**, 任意静态服务器托管即可运行。

## 运行

```bash
# 任意静态服务器 (示例: python)
python3 -m http.server 8080
# 打开 http://localhost:8080/3d-shooter/
```

依赖加载方式:
- **three 0.159.0** — ESM, 通过 `index.html` 的 importmap 解析到 CDN
  (`three.module.min.js`); r159 起官方不再提供 UMD 构建。
- **protobufjs 7.2.5** — 无官方 ESM 浏览器构建, 仍通过 UMD `<script>` 加载,
  挂在 `window.protobuf` 上。

importmap 与 UMD `<script>` 均位于模块脚本之前, `index.html` 中已按此顺序排列。

## 目录结构

```
3d-shooter/
├── index.html          # DOM 结构/ID/类名与原版完全一致
├── css/
│   └── main.css        # 全部样式 (与原版 <style> 内容逐字节一致)
├── README.md
└── src/
    ├── config.js       # 常量 (射程/冷却/速度/重力/缩放/灵敏度…)
    ├── libs.js         # three (ESM import) / protobufjs (UMD window) 收口 + 触屏探测
    ├── state.js        # 共享可变状态: dom / conn / session / store / loc()
    ├── proto.js        # 协议源 (模板字符串) + protobufjs 运行时解析 + 编解码
    ├── net.js          # WebSocket 传输层 (叶子): connect()/send()/onMessage()
    ├── scene.js        # Three.js 场景/相机/渲染器/灯光/地面/网格/视角模型
    ├── world.js        # 地图/床: 由服务器下发配置构建
    ├── player.js       # 玩家网格/碰撞/AABB 查询/床交互
    ├── weapons.js      # 射击/曳光/墙体火花/命中特效/伤害数字/子弹实体
    ├── input.js        # 键盘/鼠标/触控输入 (副作用模块, 只注册监听器)
    ├── ui.js           # 全部 DOM UI: 遥测/控制台/聊天/漂移仪表/小地图…
    └── main.js         # 入口/orchestrator: 连接、消息路由、主循环
```

## 模块依赖Hierarchy (无环)

```
config, libs
   ↓
  state
   ↓
  proto
   ↓
   net
   ↓
scene, world, player, weapons, input, ui
   ↓
  main
```

约定:

- **会变的基本类型/布尔/字符串** 一律放进可变持有对象 `session` (state.js);
  **会变长的容器** (Map/Array) 放进 `store`; 连接对象放 `conn`; DOM 引用集中在 `dom`。
  其它模块只 import state.js, 不各自维护副本。
- `net.js` 是叶子模块: 只暴露 `connect()/send()/onMessage(cmd, handler)` 及状态回调
  (`onOpen/onClose/onError/onSent/onDecodeFail`), 从不 import world/player/ui。
- 同层模块间允许单向 import (如 `world → ui` 取 `log`, `ui → player` 取 `nearestFreeBed`),
  依赖图保证无环。

## 与原版的一致性

- 游戏逻辑逐行转写; DOM 元素 ID/类名/结构、CSS 内容、协议文本、WebSocket 地址
  默认值均与原版一致。
- 在此基础上修复了 7 处原版潜在 bug (不改变对外行为): HTML 初始 HP 文本与 JS
  状态不一致 (100→200)、死状态字段 `nearBedId`/`updateTime`、`killfeed` 未走
  DOM 缓存、两处遗留 `console.log`、three 弃用光照 API (`useLegacyLights`)。
  灯光强度已按物理光照语义迁移 (旧版等效值 ×π), 视觉输出与原版一致。