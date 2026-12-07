# ADR 0001: Settings files format, location and reloading

- Status: Accepted
- Date: 2026-12-08

## Context

Through roadmap steps 1–6, qbed's light and dark UI themes (`LIGHT_THEME`, `DARK_THEME`), syntax palettes (`LIGHT_SYNTAX`, `DARK_SYNTAX`), and command keymap (`WORKSPACE_COMMANDS`) lived only as compiled C3 constants. Step 7 moves them to user-editable settings files while keeping zero-configuration startup, cross-platform behavior (macOS, Linux, Windows), and resilience against malformed files.

## Decision

### Location per OS

All qbed user files live in one OS-appropriate config folder resolved via `std::os::env::get_config_dir` plus `"qbed"` (matching `layout.json` from Step 6):

| Platform | Default folder |
|---|---|
| macOS | `~/Library/Application Support/qbed/` |
| Linux | `$XDG_CONFIG_HOME/qbed/` (or `~/.config/qbed/` when unset/empty) |
| Windows | `%APPDATA%\qbed\` |

When the `QBED_CONFIG_DIR` environment variable is set and non-empty, it overrides the folder above for `themes.json`, `keymap.json`, and `layout.json`.

### Format and file split

Settings use `.json` files parsed with C3's `std::encoding::json` in `JSONC` mode (allowing `//` and `/* */` comments and trailing commas):

- `themes.json` — optional `"preset"` string naming a built-in palette pair (`"default"`, `"catppuccin"`, `"tokyo_night"`, `"gruvbox"`, `"nord"`), plus optional `"light"` and `"dark"` objects overriding any `qbui::Theme` color (`#RGB`, `#RGBA`, `#RRGGBB`, `#RRGGBBAA`), `shadow`, `space`, `radius`, `font_size`, `dark`, and nested `"syntax"` colors (`SyntaxPalette`). Picking a preset in the Settings modal applies it live and persists `"preset"` to `themes.json` when no custom `"light"`/`"dark"` overrides exist.
- `keymap.json` — optional `"commands"` object mapping canonical `CommandId` snake_case names (e.g. `"save"`, `"toggle_sidebar"`) to qbui chord strings (or `""` / `null` to unbind), plus an optional `"editor"` object mapping chord strings to `kit::EditorAction` snake_case names (or `""` / `null` to unbind).

### Defaults and error handling

- Missing files are silent: qbed starts with its built-in C3 defaults without writing files until the user runs `Settings: Open Themes File` or `Settings: Open Keymap File`.
- Missing keys keep their C3 default values, so a user file only needs to list the keys it wants to customize.
- Invalid JSON or non-object roots fall back cleanly to C3 defaults; invalid individual keys (bad hex colors, out-of-range numbers, unknown names, bad chords) keep the C3 default for that key while still applying valid sibling keys. Every problem is logged via `qbed::logging::warn`, appended to the `Output` panel, and summarized in the status bar without crashing.

### Reloading

- Saving `themes.json` or `keymap.json` from inside qbed reloads settings immediately.
- `Settings: Reload Settings` reloads on demand.
- Because qbui does not yet provide a cross-platform file-watching API (logged in `docs/qbui-gaps.md`), qbed polls file existence, size, modification time and content hash every `SETTINGS_POLL_INTERVAL` (1 s) via a qbui timer (`POLL_SETTINGS`) and skips rendering when nothing changed. Once qbui exposes file watching, the polling timer will be replaced by a watcher subscription.

## Consequences

- Zero new dependencies: `std::encoding::json` and `std::os::env::get_config_dir` come from C3's standard library, and qbed's tree-sitter JSON grammar already highlights `.json` files opened via `Open Themes File` / `Open Keymap File`.
- Users can write comments and trailing commas in `themes.json` and `keymap.json` just like Zed and VS Code, while keeping standard `.json` filenames.
- Keeping `config_dir` optional in `create_workspace` isolates unit tests from the developer's personal config folder while allowing full end-to-end headless testing against temporary directories.
