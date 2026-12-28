# AGENTS.md

Guidance for AI agents working in this repo.

## What this is

A **Godot 4.x (GDScript)** project — a 3D client for "MapSvr". There is no web, Python, or Node toolchain here; everything is Godot + GDScript.

- Engine: **Godot 4.7.2**, forward_plus renderer (GL Compatibility on mobile), 640×360 viewport integer-scaled to 1280×720.
- The Godot binary lives at `/Applications/Godot.app/Contents/MacOS/Godot` and is **not** on `PATH`.
- Main scene: `scenes/main.tscn` (shell: connection/login/HUD; gameplay is separate scenes `scenes/map2d/game.tscn` and `scenes/map3d/game.tscn`, set in `project.godot`).

## Interacting with Godot (prefer MCP)

If the `godot_ai` MCP server is currently successfully connected, **prefer using the MCP to interact with Godot** (running scenes, querying the editor, etc.) over invoking the Godot binary directly.

## Debugging the running client

To drive a running game (connect → login → enter map → play) see `docs/agent_debugging.md`
for the full playbook. Key gotchas verified in practice:

- **Mouse/keyboard injection coordinates are in window physical space** (e.g. 1852×854),
  while `get_ui_elements()` / `get_global_rect()` report **canvas space** (1280×720,
  stretch `canvas_items`). Convert with `S = win_h/720`, `OX = (win_w - 1280*S)/2`,
  `win = canvas*S + (OX, 0)` — injecting raw canvas coords clicks empty space.
- Read live state via `editor_manage` → `game_eval` (e.g. `State.session`,
  `TelemetryBar/.../ConnState` label text, `ConsolePanel/.../LogEdit.text`).
- Code mode has no `setTimeout`; create waits with repeated MCP calls.
- After entering the map the mouse is captured (`MOUSE_MODE_CAPTURED`); press `Esc`
  to release it before clicking console/panels.

## Running & verifying

There is **no CI, linter, or test runner**. Verify changes by running the project or a single scene:

```bash
GODOT=/Applications/Godot.app/Contents/MacOS/Godot

"$GODOT" --path . --editor                            # open the editor
"$GODOT" --path .                                      # run the main scene
"$GODOT" --path . scenes/map2d/game.tscn               # run one scene
"$GODOT" --headless --path . --quit-after 2              # quick headless smoke test
```

The only automated tests are the godobuf unit tests under `addons/godobuf/test/`, run from inside the editor.

## Layout & boundaries

- `scenes/map3d/` — 3D game scene `game.tscn` plus `hud/` sub-scenes (chat, console, minimap, settings, etc.); `scenes/map2d/` — 2D game scene `game.tscn`
- `scripts/map3d/` — 3D game logic, self-contained module:
  - `config.gd` / `state.gd` / `net.gd` — constants, shared state, WebSocket transport
  - `scene_builder.gd` / `world_builder.gd` / `player_controller.gd` — world & player
  - `ui_manager.gd` / `weapons.gd` / `input_manager.gd` — HUD, weapons, input
  - `proto_adapter.gd` — protobuf codec adapter over `scripts/proto_res/`
- `scripts/globals/` — global class `ProtoLog` (protocol send/recv debug logging, used by `scripts/map3d/net.gd`)
- `scripts/proto_res/` — **generated** protobuf GDScript. Do **not** hand-edit; regenerate via the godobuf addon (UI dock, or the CLI `addons/godobuf/godobuf_cmdln.gd`).
- `scenes/` — scene resources (currently only `map3d/`)
- `addons/` — two **vendored** plugins; treat as read-only:
  - `godobuf/` — protobuf → GDScript generator
  - `godot_ai/` — MCP server for AI assistants. Auto-registers the autoload `_mcp_game_helper` and starts a WebSocket MCP server. Requires Python 3.11–3.15 and `uv`.

## Conventions & gotchas

- `.gitattributes` forces `* text=auto eol=lf` and `* case-sensitive`. Keep LF line endings and match filename case exactly — macOS's default filesystem is case-insensitive, so a rename that only changes case will not be tracked by Git.
- `.gitignore` ignores `.godot/`, `/android/`, `.vscode/`. `addons/.gitignore` ignores `protobuf/`.
- Global classes (via `class_name`): `ProtoLog`, and the generated proto message classes under `scripts/proto_res/`.
