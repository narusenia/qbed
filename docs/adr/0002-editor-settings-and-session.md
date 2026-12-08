# ADR 0002: Editor settings (`settings.json`) and workspace session (`session.json`)

- Status: Accepted
- Date: 2026-12-08

## Context

ADR 0001 introduced `themes.json` and `keymap.json` in qbed's OS config directory, leaving editor preferences (font family, font size, tab width, soft/hard tabs, line wrapping, whitespace visualization, format-on-save, and large-file threshold) hardcoded as C3 constants. Meanwhile, only `layout.json` was persisted across launches, so reopening qbed without command-line arguments lost the active folder, open tabs, and caret positions.

## Decision

1. **`settings.json` (user-editable JSONC)**:
   - Lives in the same config folder as `themes.json` and `keymap.json` (honoring `QBED_CONFIG_DIR`).
   - Supports optional keys: `"font_family"` (string), `"font_size"` (8..36), `"line_height"` (1.0..3.0), `"tab_width"` (1..16), `"insert_spaces"` (bool), `"wrap"` (bool), `"show_whitespace"` (`"none"`, `"tabs"`, `"all"`), `"format_on_save"` (bool), and `"max_file_mb"` (1..100).
   - Missing file or missing keys silently fall back to C3 defaults; invalid keys emit non-crashing warnings to `Output`, the status bar, and error toasts, matching ADR 0001.
   - Live-reloaded by the existing `config_dir` file watcher alongside `themes.json` and `keymap.json`.

2. **`session.json` (auto-saved workspace state)**:
   - Saved on clean window exit beside `layout.json`: stores `root_dir`, `active_path`, and `tabs: [{ path, caret }]` (excluding untitled buffers).
   - Restored automatically on startup only when qbed is invoked with no command-line arguments; missing or binary files in a stale session are skipped cleanly.

## Consequences

- Theme/syntax overrides, keybindings, editor behavior, and ephemeral session state remain cleanly separated so users can version-control `themes.json`, `keymap.json`, and `settings.json` without committing churn from `layout.json` or `session.json`.
- Zero new dependencies; uses C3's `std::encoding::json` in `JSONC` mode.
