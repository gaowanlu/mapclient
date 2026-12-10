# AGENTS.md

Guidance for AI agents working in this repo.

## What this is

A **Godot 4.x (GDScript)** project — a 2D client / test harness for "MapSvr". There is no web, Python, or Node toolchain here; everything is Godot + GDScript.

- Engine: **Godot 4.7.2**, GL Compatibility renderer, 640×360 viewport integer-scaled to 1280×720.
- The Godot binary lives at `/Applications/Godot.app/Contents/MacOS/Godot` and is **not** on `PATH`.
- Main scene: `control.tscn` (set in `project.godot`). The real demo content is under `scenes/test/`.

## Interacting with Godot (prefer MCP)

If the `godot_ai` MCP server is currently successfully connected, **prefer using the MCP to interact with Godot** (running scenes, querying the editor, etc.) over invoking the Godot binary directly.

## Running & verifying

There is **no CI, linter, or test runner**. Verify changes by running the project or a single scene:

```bash
GODOT=/Applications/Godot.app/Contents/MacOS/Godot

"$GODOT" --path . --editor                            # open the editor
"$GODOT" --path .                                      # run the main scene
"$GODOT" --path . scenes/test/test_scene_default.tscn    # run one scene
"$GODOT" --headless --path . --quit-after 2              # quick headless smoke test
```

The only automated tests are the godobuf unit tests under `addons/godobuf/test/`, run from inside the editor.

## Layout & boundaries

- `scripts/` — GDScript source
  - `proto_res/` — **generated** protobuf GDScript. Do **not** hand-edit; regenerate via the godobuf addon (UI dock, or the CLI `addons/godobuf/godobuf_cmdln.gd`).
  - `globals/data_types.gd` — global `DataTypes` class
  - `networking/` — http/tcp/udp/ws demo clients (ws connects to `wss://www.mfavant.xyz:20026`)
  - `state_machine/` — `NodeStateMachine` / `NodeState` base classes
- `scenes/` — `.tscn` scenes: `test/`, `characters/`, `components/`, `houses/`, `objects/`
- `tilesets/` — TileSet resources (`.tres`)
- `assets/` — textures / sprites
- `addons/` — two **vendored** plugins; treat as read-only:
  - `godobuf/` — protobuf → GDScript generator
  - `godot_ai/` — MCP server for AI assistants. Auto-registers the autoload `_mcp_game_helper` and starts a WebSocket MCP server. Requires Python 3.11–3.15 and `uv`.

## Conventions & gotchas

- `.gitattributes` forces `* text=auto eol=lf` and `* case-sensitive`. Keep LF line endings and match filename case exactly — macOS's default filesystem is case-insensitive, so a rename that only changes case will not be tracked by Git.
- `.gitignore` ignores `.godot/`, `/android/`, `.vscode/`. `addons/.gitignore` ignores `protobuf/`.
- Global classes (via `class_name`): `DataTypes`, `GameInputEvents`, `NodeStateMachine`, `NodeState`, and the generated proto message classes.
- Physics layers (2D): `Ground`, `Player`, `Interactable`, `Tool`, `Object`, `Collectable`.
- Input actions: `walk_up` / `walk_down` / `walk_left` / `walk_right` (WASD / arrows) and `hit` (left mouse).
