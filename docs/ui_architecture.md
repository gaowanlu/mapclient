# UI 架构 (MVVM + 信号单向流)

## 分层

```
View (scripts/map3d/ui/*_panel.gd / *_control.gd)
  └─ 只渲染 + 发信号; 不访问 Net / State / PlayerController
ViewModel (scripts/map3d/ui/hud_view_model.gd)
  └─ UI 访问 state.gd 的唯一入口; 封装 session/store 字典与派生状态
协调层 (scripts/map3d/ui/hud_root.gd, 场景 hud.tscn 根)
  └─ 面板开关/层级/鼠标模式、聊天发送、设置持久化与应用、周期刷新
外部 (game_main.gd)
  └─ 推送数据 (log / set_conn / update_*)、订阅意图信号
     (connect_requested / login_requested / enter_requested ...)
```

## 规则

1. 每个 `hud/*.tscn` 有且仅有一个同名脚本; 新增面板先建脚本再建场景。
2. 面板脚本不直接 `get_node` 跨面板路径; 只绑定自身子树。
3. 面板不读 `_state.session` / `_state.store`, 一律经 `HudViewModel`。
4. 面板不发协议; 用户意图一律 `signal`, 由 `HudRoot` 或 `game_main` 处理。
5. 颜色只在 `HudTheme` 定义; 面板不新增同名常量。
6. `HudRoot` 保留的公开 API (`log`, `set_conn`, `update_*`, `open_chat` ...)
   是外部兼容面; 新增功能优先加面板信号, 不要往 `HudRoot` 堆渲染细节。

## 验证

```bash
GODOT=/Applications/Godot.app/Contents/MacOS/Godot
"$GODOT" --headless --path . --editor --quit   # 首次: 生成 class_name 缓存
"$GODOT" --headless --path . --quit-after 120  # 主场景冒烟
"$GODOT" --headless --path . scenes/map3d/hud/hud.tscn --quit-after 30  # HUD 独立冒烟
```
